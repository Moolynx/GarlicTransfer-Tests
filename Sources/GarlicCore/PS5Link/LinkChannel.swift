import Foundation

/// What happens during a transfer, for the window and for the log.
public enum LinkNews: Sendable, Equatable {
    /// For people: what is going on, or what they have to do now.
    case step(String)
    /// The saves of this game are on their way. The person has nothing left to do.
    case underway(UInt32)
    /// For the log only.
    case detail(String)
}

/// Called from any thread, in the order things happen.
public typealias LinkReporter = @Sendable (LinkNews) -> Void

/// The ports of a data transfer. Tests use their own.
public struct LinkPorts: Sendable {
    public var search: UInt16 = 1006
    public var command: UInt16 = 1004
    public var data: UInt16 = 1005
    public init() {}
}

/// One open encrypted connection with the PS5.
final class LinkChannel: @unchecked Sendable {
    let socket: LinkSocket
    private var outgoing: LinkCipher
    private var incoming: LinkCipher

    init(socket: LinkSocket, keys: LinkKeys, calling: Bool) {
        self.socket = socket
        let caller = LinkCipher(key: keys.callerKey, prefix: keys.callerNonce)
        let listener = LinkCipher(key: keys.listenerKey, prefix: keys.listenerNonce)
        outgoing = calling ? caller : listener
        incoming = calling ? listener : caller
    }

    /// Each side first sends 16 bytes nobody could have guessed, filled up to 64.
    static func greeting() -> Data {
        var random = SystemRandomNumberGenerator()
        return Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &random) }) + Data(count: 48)
    }

    func send(_ content: Data, _ wait: inout LinkWait) throws {
        try socket.write(outgoing.seal(content), &wait)
    }

    /// A command or an answer with its body. The first pieces travel together.
    func send(_ header: LinkHeader, _ body: Data = Data(), _ wait: inout LinkWait) throws {
        var records = try outgoing.seal(header.bytes)
        var offset = 0
        while offset < body.count {
            let length = min(LinkCipher.block, body.count - offset)
            records.append(try outgoing.seal(body.slice(offset, length)))
            offset += length
            if records.count >= LinkCipher.block {
                try socket.write(records, &wait)
                records.removeAll(keepingCapacity: true)
            }
        }
        if !records.isEmpty { try socket.write(records, &wait) }
    }

    /// Encrypts ahead of sending. The records must be sent in this order, with nothing in between.
    func seal(_ content: Data) throws -> Data { try outgoing.seal(content) }

    func receive(_ wait: inout LinkWait) throws -> Data {
        let header = try socket.read(LinkCipher.headerSize, &wait)
        let size = try incoming.size(of: header)
        // Read straight behind the nonce, so that nothing has to be copied to decrypt it.
        var box = incoming.nonce
        let start = box.count
        box.append(Data(count: size + LinkCipher.tagSize))
        do {
            try socket.fill(&box, from: start, count: size + LinkCipher.tagSize, &wait)
        } catch LinkError.ended {
            throw LinkError.broken("a record stopped after its header")
        }
        return try incoming.open(box: box, header: header)
    }

    func receiveHeader(_ wait: inout LinkWait) throws -> LinkHeader { try LinkHeader(receive(&wait)) }

    /// The body that belongs to a header, from as many records as it takes.
    func receiveBody(_ size: UInt64, limit: Int, _ wait: inout LinkWait) throws -> Data {
        guard size <= UInt64(limit) else { throw LinkError.unexpected("an answer of \(size) bytes") }
        var body = Data()
        body.reserveCapacity(Int(size))
        while body.count < Int(size) {
            let part = try inside(body: receive(&wait))
            guard part.count <= Int(size) - body.count else { throw LinkError.unexpected("an answer longer than announced") }
            body.append(part)
        }
        return body
    }

    /// The connection may end between commands, never inside one.
    private func inside(body part: @autoclosure () throws -> Data) throws -> Data {
        do {
            let part = try part()
            guard !part.isEmpty else { throw LinkError.unexpected("an empty part of an answer") }
            return part
        } catch LinkError.ended {
            throw LinkError.broken("an answer stopped half way")
        }
    }

    // MARK: Asking the PS5

    private var number: UInt8 = 1
    var version: UInt16 = 0x130

    /// Sends a request and gives back its number, which the answer has to carry.
    func ask(_ command: UInt8, _ body: Data = Data(), _ wait: inout LinkWait) throws -> UInt8 {
        let used = number
        number &+= 1
        try send(LinkHeader(command: command, number: used, version: version, bodySize: body.count), body, &wait)
        return used
    }

    func answer(to command: UInt8, _ number: UInt8, limit: Int, _ wait: inout LinkWait) throws -> (result: UInt32, body: Data) {
        let header = try inside(body: receive(&wait))
        let answer = try LinkHeader(header)
        guard answer.command == command, answer.number == number else {
            throw LinkError.unexpected("an answer to something else (\(answer.name))")
        }
        return (answer.result, try receiveBody(answer.bodySize, limit: limit, &wait))
    }
}

/// Waits for session keys without missing that the PS5 hangs up in the meantime.
enum LinkKeyWait {
    static func keys(for socket: LinkSocket, caller: Data, listener: Data, within seconds: TimeInterval, from source: @escaping LinkKeySource) async throws -> LinkKeys {
        try await withThrowingTaskGroup(of: LinkKeys?.self) { group in
            defer { group.cancelAll() }
            group.addTask { try await source(caller, listener) }
            group.addTask {
                let wait = LinkWait(seconds)
                while !wait.over {
                    try await Task.sleep(nanoseconds: 500_000_000)
                    if socket.hungUp {
                        throw LinkError.broken("the PS5 stopped waiting for the session keys")
                    }
                }
                throw LinkError.timedOut("The session keys did not arrive in time.")
            }
            guard let keys = try await group.next() ?? nil else { throw CancellationError() }
            if socket.hungUp { throw LinkError.broken("the PS5 stopped waiting for the session keys") }
            return keys
        }
    }
}

/// Opens connections from this device to the PS5.
struct LinkCaller: Sendable {
    let addresses: [LinkAddress]
    let local: UInt32
    let version: UInt16
    let keys: LinkKeySource
    let stop: LinkStop
    let news: LinkReporter

    /// Tries until the PS5 greets back. Only then keys are asked for, so trying again costs nothing.
    /// - Parameter patience: how long the PS5 may take to start listening.
    func open(port: UInt16, patience: TimeInterval, greetings: Int = .max, pause: TimeInterval = 1) async throws -> LinkChannel {
        let started = LinkWait(patience)
        var problem: LinkError = .refused, tries = 0, said = 0
        repeat {
            for address in addresses {
                try Task.checkCancellation()
                do {
                    let socket = try await stop.run { try LinkSocket.connect(to: address, port: port, from: local, within: 8, stop: stop) }
                    tries += 1
                    do {
                        return try await greet(socket, address, port)
                    } catch let failure as GreetingFailed {
                        problem = failure.reason
                        said += 1
                        if said <= 5 { news(.detail("Port \(port) over \(address) ended at the greeting: \(problem.localizedDescription)")) }
                    }
                    if tries >= greetings { throw problem }
                } catch LinkError.refused {
                    problem = .refused
                } catch LinkError.unreachable(let why) {
                    problem = .unreachable(why)
                }
            }
            if started.over { break }
            try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
        } while !started.over
        news(.detail("Port \(port) gave up: \(problem.localizedDescription)"))
        throw problem
    }

    private struct GreetingFailed: Error { let reason: LinkError }

    private func greet(_ socket: LinkSocket, _ address: LinkAddress, _ port: UInt16) async throws -> LinkChannel {
        let mine = LinkChannel.greeting()
        let theirs: Data
        do {
            theirs = try await stop.run {
                var wait = LinkWait(10)
                try socket.write(mine, &wait)
                return try socket.read(64, &wait)
            }
        } catch let error as LinkError {
            throw GreetingFailed(reason: error)
        }
        news(.detail("Port \(port) greeted over \(address). Asking for session keys."))
        let asked = LinkWait.now
        let made = try await LinkKeyWait.keys(for: socket, caller: Data(mine.prefix(16)), listener: Data(theirs.prefix(16)), within: 3600, from: keys)
        news(.detail("Session keys for port \(port) after \(Int(LinkWait.now - asked)) s."))
        let channel = LinkChannel(socket: socket, keys: made, calling: true)
        channel.version = version
        try await stop.run {
            var wait = LinkWait(30)
            // An empty record shows the PS5 that the keys fit.
            try channel.send(Data(), &wait)
        }
        return channel
    }
}
