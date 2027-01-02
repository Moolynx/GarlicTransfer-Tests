import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import GarlicCore

// Plays the PS5 in tests, on this very computer. Modelled on the fake console in
// the tests of GarlicTransfer's Android core.

enum Fake {
    static let home: UInt32 = 0x7F00_0001
    static let route = LinkRoute(interface: "lo", local: home, mask: 0xFF00_0000)
    static let console = LinkConsole(address: home, name: "PS5-123", hostID: "5c843cc6d727", firmware: "13600007")
    static let user = Data((0..<32).map { UInt8($0) })

    /// Both sides make the same keys from what they sent each other.
    static func keys(_ caller: Data, _ listener: Data) throws -> LinkKeys {
        let one = Data(SHA256.hash(data: caller + listener)), two = Data(SHA256.hash(data: listener + caller))
        return try LinkKeys(callerKey: one.slice(0, 16), callerNonce: one.slice(16, 4), listenerKey: two.slice(0, 16), listenerNonce: two.slice(16, 4))
    }

    static let source: LinkKeySource = { try keys($0, $1) }

    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("link-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func bytes(_ count: Int, seed: UInt8 = 7) -> Data {
        var value = UInt32(seed) &+ 1
        return Data((0..<count).map { _ in
            value = value &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: value >> 16)
        })
    }

    static func record(_ entry: UInt32, _ path: String, _ size: Int) -> Data {
        var bytes = LinkFileRecord.end(of: entry)
        bytes[274] = 0
        bytes.place(Data(little: UInt64(size)), at: 32)
        bytes.place(Data(little: UInt64(size)), at: 240)
        bytes.place(Data(path.utf8), at: 276)
        return bytes
    }

    static let list = Data("SQLite format 3\0".utf8) + bytes(5_000_000)
}

/// Collects what the transfer says.
final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [LinkNews] = []
    var all: [LinkNews] { lock.lock(); defer { lock.unlock() }; return items }
    lazy var reporter: LinkReporter = { [unowned self] news in
        self.lock.lock()
        self.items.append(news)
        self.lock.unlock()
    }
    func heard(_ text: String) -> Bool { all.contains { if case .step(let step) = $0 { return step.contains(text) } else { return false } } }
}

/// The PS5 as the one that is asked: it listens for commands and hands out saves.
final class FakeSender: @unchecked Sendable {
    let stop = LinkStop()
    let commandDoor: LinkSocket
    let dataDoor: LinkSocket
    var ports = LinkPorts()
    var files: [(path: String, bytes: Data)] = []
    var list = Fake.list
    var refusal: UInt32?
    /// Connections that end at the greeting before one works, as on a PS5 that is still switching over.
    var falseStarts = 0
    /// Hangs up in the middle of the first file.
    var breaksOff = false
    private(set) var approval = Data()
    private(set) var finished = false
    private(set) var asked: [UInt32] = []

    init() throws {
        commandDoor = try LinkSocket.listener(on: .v4(Fake.home), port: 0, stop: stop)
        dataDoor = try LinkSocket.listener(on: .v4(Fake.home), port: 0, stop: stop)
        ports.command = commandDoor.port
        ports.data = dataDoor.port
        ports.search = 9
    }

    private func welcome(_ door: LinkSocket) throws -> LinkChannel {
        while true {
            guard let (socket, _) = try LinkSocket.accept([door], LinkWait(10)) else { throw LinkError.timedOut("nobody came") }
            var wait = LinkWait(10)
            if falseStarts > 0 {
                falseStarts -= 1
                socket.close()
                continue
            }
            let mine = LinkChannel.greeting()
            try socket.write(mine, &wait)
            let theirs = try socket.read(64, &wait)
            let channel = LinkChannel(socket: socket, keys: try Fake.keys(theirs.slice(0, 16), mine.slice(0, 16)), calling: false)
            XCTAssertEqual(try channel.receive(&wait), Data())
            return channel
        }
    }

    func run() -> Task<Void, Error> {
        Task { [self] in
            try await stop.run { [self] in
                var wait = LinkWait(300)
                let command = try welcome(commandDoor)
                let ask = try command.receiveHeader(&wait)
                XCTAssertEqual(ask.command, 0x91)
                XCTAssertEqual(ask.version, 0x130)
                approval = try command.receiveBody(ask.bodySize, limit: 200, &wait)
                if let refusal {
                    try command.send(ask.answer(refusal), Data(), &wait)
                    return
                }
                try command.send(ask.answer(33), Data(), &wait)
                try command.send(ask.answer(0), Data(), &wait)
                let data = try welcome(dataDoor)
                try serve(data)
                do {
                    let end = try command.receiveHeader(&wait)
                    XCTAssertEqual(end.command, 0x94)
                    _ = try command.receiveBody(end.bodySize, limit: 200, &wait)
                    finished = true
                } catch LinkError.ended {}
            }
        }
    }

    private func serve(_ data: LinkChannel) throws {
        while true {
            var wait = LinkWait(300)
            let header: LinkHeader
            do { header = try data.receiveHeader(&wait) } catch LinkError.ended { return }
            let body = try data.receiveBody(header.bodySize, limit: 1000, &wait)
            switch header.command {
            case 0xA0:
                XCTAssertEqual(body, Data(little: UInt64(11)))
                for step in 0..<4 { try data.send(header.answer(step < 3 ? 0x23 : 0), Data(), &wait) }
            case 0xB5:
                try data.send(header.answer(0), Data(), &wait)
                try data.send(Data("GUR5".utf8) + body.slice(0, 12) + Data(little: UInt64(3)), &wait)
                try data.send(Data("AU\0".utf8), &wait)
            case 0xB2 where body.number(at: 0, as: UInt32.self) == 1:
                try data.send(header.answer(0, bodySize: list.count), list, &wait)
            case 0xB2:
                let entry = body.number(at: 4, as: UInt32.self)!
                asked.append(entry)
                try data.send(header.answer(0), Data(), &wait)
                for file in files where file.path.contains(entry == 45 ? "PPSA99999" : "PPSA12345") {
                    try data.send(Fake.record(entry, file.path, file.bytes.count), &wait)
                    var offset = 0
                    while offset < file.bytes.count {
                        let size = min(1_500_000, file.bytes.count - offset)
                        try data.send(file.bytes.slice(offset, size), &wait)
                        offset += size
                        if breaksOff {
                            data.socket.close()
                            return
                        }
                    }
                }
                try data.send(LinkFileRecord.end(of: entry), &wait)
            default: XCTFail("unexpected command \(header.name)")
            }
        }
    }
}

/// The PS5 as the one that asks: it finds this app and fetches the saves from it.
final class FakeReceiver: @unchecked Sendable {
    let stop = LinkStop()
    let ports: LinkPorts
    var user = Fake.user
    init(_ ports: LinkPorts) { self.ports = ports }

    func call(_ port: UInt16) throws -> LinkChannel {
        let limit = LinkWait(60)
        while true {
            do {
                let socket = try LinkSocket.connect(to: .v4(Fake.home), port: port, from: Fake.home, within: 2, stop: stop)
                var wait = LinkWait(300)
                let mine = LinkChannel.greeting()
                try socket.write(mine, &wait)
                let theirs = try socket.read(64, &wait)
                let channel = LinkChannel(socket: socket, keys: try Fake.keys(mine.slice(0, 16), theirs.slice(0, 16)), calling: true)
                try channel.send(Data(), &wait)
                return channel
            } catch LinkError.refused where !limit.over { usleep(20_000) }
        }
    }

    func search(_ question: String) throws -> String? {
        let box = try LinkSocket.mailbox(on: Fake.home, port: 0, stop: stop)
        defer { box.close() }
        for _ in 0..<50 {
            box.post(Data("\(question) * HTTP/1.1\n".utf8), to: .v4(Fake.home), port: ports.search)
            if let answer = try box.message(LinkWait(0.1)) { return answer.text }
        }
        return nil
    }

    var approval: Data { get throws { try LinkApproval(user: user, console: Fake.console, hardware: 3).bytes } }

    /// The usual start: approve, wait for the "power button", get to know each other.
    @discardableResult
    func approve(_ command: LinkChannel) throws -> Data {
        var wait = LinkWait(300)
        let number = try command.ask(0x91, approval, &wait)
        let first = try command.answer(to: 0x91, number, limit: 100, &wait)
        XCTAssertEqual(first.result, 33)
        let answer = try command.answer(to: 0x91, number, limit: 100, &wait)
        XCTAssertEqual(answer.result, 0)
        return answer.body
    }

    /// Fetches an entry and gives back the files, by path.
    func fetch(_ entry: UInt32, kind: UInt32 = 2, over data: LinkChannel, stopAfter: Int = .max) throws -> (files: [String: Data], end: Data) {
        var wait = LinkWait(300), files: [String: Data] = [:]
        let number = try data.ask(0xB2, Data(little: kind) + Data(little: entry), &wait)
        let begin = try data.answer(to: 0xB2, number, limit: 0, &wait)
        XCTAssertEqual(begin.result, 0)
        while true {
            let bytes = try data.receive(&wait), record = try LinkFileRecord(bytes)
            if record.isEnd { return (files, bytes) }
            var file = Data()
            while kind == 2, file.count < Int(record.fileSize) {
                file.append(try data.receive(&wait))
                if file.count >= stopAfter { return (files, Data()) }
            }
            files[record.path] = file
        }
    }
}

func freePort(datagram: Bool = false) throws -> UInt16 {
    let stop = LinkStop()
    let socket = datagram ? try LinkSocket.mailbox(on: Fake.home, port: 0, stop: stop) : try LinkSocket.listener(on: .v4(Fake.home), port: 0, stop: stop)
    defer { socket.close() }
    return socket.port
}
