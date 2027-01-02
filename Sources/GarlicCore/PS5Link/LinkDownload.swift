import Foundation

/// Fetches saves from a PS5 that agreed to it. Reads only. The PS5 is told to
/// end Data Transfer when the user asks for it, which restarts it.
public final class LinkDownload: @unchecked Sendable {
    private let console: LinkConsole
    private let route: LinkRoute
    private let user: Data
    private let hardware: UInt32
    private let ports: LinkPorts
    private let keys: LinkKeySource
    private let news: LinkReporter
    private let stop = LinkStop()
    private let times = LinkTimes()
    private var command: LinkChannel?
    private var data: LinkChannel?

    /// Every file, and all files of a game together, have to stay below this.
    public static let largestSave: UInt64 = 4_000_000_000
    /// How long the PS5 may take to switch to Data Transfer after it agreed.
    var switching: TimeInterval = 120

    public init(console: LinkConsole, route: LinkRoute, user: Data, hardware: UInt32, ports: LinkPorts = LinkPorts(), keys: @escaping LinkKeySource, news: @escaping LinkReporter) {
        self.console = console
        self.route = route
        self.user = user
        self.hardware = hardware
        self.ports = ports
        self.keys = keys
        self.news = news
    }

    /// Runs everything of this download. Stopping the task ends all waiting at once.
    public func whileOpen<T: Sendable>(_ work: () async throws -> T) async throws -> T {
        defer {
            news(.detail("Seconds: \(times.text)."))
            close()
        }
        return try await withTaskCancellationHandler(operation: work) { stop.stop() }
    }

    private func close() {
        data?.socket.close()
        command?.socket.close()
        data = nil
        command = nil
    }

    // MARK: Connecting

    /// Asks the PS5 to agree and opens the connection the saves come through.
    public func connect() async throws {
        let version = try console.commandVersion()
        var addresses: [LinkAddress] = [.v4(console.address)]
        if let six = try await finder.prepare(console, from: route, stop: stop) { addresses.insert(six, at: 0) }
        let caller = LinkCaller(addresses: addresses, local: route.local, version: version, keys: keys, stop: stop, news: news)
        news(.step("Connecting to your PS5"))
        let command: LinkChannel
        do {
            command = try await caller.open(port: ports.command, patience: 45, greetings: 3)
        } catch LinkError.refused {
            throw LinkError.declined("Your PS5 is not listening. If it still shows Data Transfer, restart it, then connect again. You do not have to pair again.")
        }
        self.command = command
        times.mark("connected")
        try await agree(over: command)
        times.mark("agreed")
        news(.step("Your PS5 accepted. Opening its saves"))
        // The PS5 opens this door when it is ready. A refused try costs nothing.
        data = try await caller.open(port: ports.data, patience: switching, pause: 0.3)
        times.mark("opened")
    }

    private var finder: LinkFinder {
        var finder = LinkFinder()
        finder.port = ports.search
        return finder
    }

    private func agree(over command: LinkChannel) async throws {
        let approval = try LinkApproval(user: user, console: console, hardware: hardware)
        news(.step("Waiting for your PS5 to accept"))
        let (number, first) = try await stop.run { () -> (UInt8, UInt32) in
            var wait = LinkWait(310)
            let number = try command.ask(LinkCommand.approve, approval.bytes, &wait)
            return (number, try command.answer(to: LinkCommand.approve, number, limit: 4096, &wait).result)
        }
        var answer = first
        if answer == LinkResult.pressPower {
            news(.step("Hold the power button on your PS5 until it beeps, then release it"))
            answer = try await stop.run {
                var wait = LinkWait(310)
                return try command.answer(to: LinkCommand.approve, number, limit: 4096, &wait).result
            }
        }
        guard answer == LinkResult.fine else { throw LinkError.declined(Self.refusal(answer)) }
    }

    /// Why a PS5 says no, as found out by the GarlicTransfer project.
    static func refusal(_ answer: UInt32) -> String {
        switch answer {
        case 0x06: return "Your PS5 refused the connection. Sign in to PSN on the PS5 with the paired user, then try again."
        case 0x11: return "Your PS5 no longer recognises the paired user. Pair it again."
        case 0x17: return "Your PS5 is another model than expected. Choose the other PS5 model in Settings, then try again."
        default: return "Your PS5 refused (0x\(String(answer, radix: 16))). Pair it again, or restart it and try once more."
        }
    }

    // MARK: Reading

    private func open() throws -> LinkChannel {
        guard let data else { throw LinkError.broken("the transfer was already closed") }
        return data
    }

    /// The PS5's list of everything it can send, as an SQLite file.
    public func catalogue() async throws -> Data {
        let data = try open()
        news(.step("Reading the list of saves"))
        let list = try await stop.run { () -> Data in
            var wait = LinkWait(600)
            let first = try data.ask(LinkCommand.prepare, Data(little: UInt64(11)), &wait)
            while true {
                let answer = try data.answer(to: LinkCommand.prepare, first, limit: 1 << 20, &wait)
                if answer.result == LinkResult.fine { break }
                guard answer.result == LinkResult.busy else { throw LinkError.declined("Your PS5 could not list its saves (0x\(String(answer.result, radix: 16))).") }
            }
            let second = try data.ask(LinkCommand.fetch, Data(little: UInt32(1)) + Data(little: UInt32(1)), &wait)
            let answer = try data.answer(to: LinkCommand.fetch, second, limit: 64 << 20, &wait)
            guard answer.result == LinkResult.fine else { throw LinkError.declined("Your PS5 did not send its list of saves.") }
            return answer.body
        }
        guard list.starts(with: Data("SQLite format 3\0".utf8)) else { throw LinkError.unexpected("the list of saves") }
        times.mark("listed")
        news(.detail("List of saves: \(list.count) bytes."))
        return list
    }

    /// The country of a PS5 user. It has to go back with an upload. Nil when the PS5 does not tell.
    public func country(of user: UInt32) async throws -> Data? {
        let data = try open()
        return try await stop.run { () -> Data? in
            var wait = LinkWait(15)
            let key: UInt32 = 0x8C0, kind: UInt32 = 1
            let question = Data(little: user) + Data(little: key) + Data(little: kind) + Data(little: UInt32(0)) + Data(little: UInt64(3))
            let number = try data.ask(LinkCommand.userValue, question, &wait)
            guard try data.answer(to: LinkCommand.userValue, number, limit: 0, &wait).result == LinkResult.fine else { return nil }
            let label = try data.receive(&wait)
            guard label.count == 24, label.slice(0, 4) == Data("GUR5".utf8), label.slice(4, 12) == question.slice(0, 12), let size = label.number(at: 16, as: UInt64.self) else {
                throw LinkError.unexpected("a value of the PS5 user")
            }
            let value = try data.receiveBody(size, limit: 4096, &wait)
            let letters = value.prefix { $0 != 0 }
            let isCountry = value.count == 3 && letters.count == 2 && letters.allSatisfy { (65...90).contains($0) || (97...122).contains($0) }
            return isCountry ? value : nil
        }
    }

    /// All saves of one game. The PS5 cannot send fewer.
    /// - Parameters:
    ///   - inside: the game's folder on the PS5. Anything from elsewhere is refused.
    ///   - folder: an empty folder on this device.
    /// - Returns: the files, and the record that closed the list. An upload sends both back.
    public func fetch(entry: UInt32, inside: String, expected: UInt64, to folder: URL, progress: @escaping LinkProgress) async throws -> (files: [LinkFile], end: Data) {
        let data = try open()
        guard expected <= Self.largestSave else { throw LinkError.declined("The saves of this game are more than 4 GB together. That is more than a PS5 accepts.") }
        let counter = LinkCounter(total: expected)
        return try await counter.reporting(to: progress) { [stop] in
            try await stop.run {
                var wait = LinkWait(900)
                let number = try data.ask(LinkCommand.fetch, Data(little: UInt32(2)) + Data(little: entry), &wait)
                guard try data.answer(to: LinkCommand.fetch, number, limit: 1 << 20, &wait).result == LinkResult.fine else {
                    throw LinkError.declined("Your PS5 did not send this game's saves.")
                }
                return try Self.receive(entry, inside, folder, from: data, stop: stop, counter: counter)
            }
        }
    }

    private static func receive(_ entry: UInt32, _ inside: String, _ folder: URL, from data: LinkChannel, stop: LinkStop, counter: LinkCounter) throws -> (files: [LinkFile], end: Data) {
        var wait = LinkWait(6 * 3600, quiet: 60), files: [LinkFile] = [], total: UInt64 = 0
        while true {
            let bytes = try data.receive(&wait), record = try LinkFileRecord(bytes)
            guard record.entry == entry else { throw LinkError.unexpected("a file of another game") }
            if record.isEnd {
                guard !files.isEmpty else { throw LinkError.declined("Your PS5 sent no saves for this game.") }
                return (files, bytes)
            }
            let name = try record.name(inside: inside)
            guard files.count < 512, !files.contains(where: { $0.path == record.path }), record.fileSize <= largestSave - total else {
                throw LinkError.unexpected("more than this game's saves")
            }
            let url = folder.appendingPathComponent(UUID().uuidString), writer = try LinkFileWriter(url)
            defer { writer.close() }
            var left = record.fileSize
            while left > 0 {
                let part = try data.receive(&wait)
                guard !part.isEmpty, UInt64(part.count) <= left else { throw LinkError.unexpected("a file longer than announced") }
                try writer.write(part)
                left -= UInt64(part.count)
                counter.add(part.count)
            }
            files.append(LinkFile(path: record.path, name: name, size: record.fileSize, sha256: try writer.finish(), record: bytes, url: url))
            total += record.fileSize
        }
    }

    // MARK: Ending

    /// No more saves. The PS5 stays in Data Transfer until it is told otherwise.
    public func closeData() {
        data?.socket.close()
        data = nil
    }

    /// Ends Data Transfer. The PS5 restarts, often before it can answer.
    public func finish() async throws {
        closeData()
        guard let command else { return }
        let answer = try await stop.run { () -> UInt32? in
            var wait = LinkWait(20)
            do {
                let number = try command.ask(LinkCommand.finish, Data(little: UInt64(0)), &wait)
                return try command.answer(to: LinkCommand.finish, number, limit: 4096, &wait).result
            } catch let error as LinkError {
                if case .unexpected = error { throw error }
                return nil
            }
        }
        if let answer, answer != LinkResult.fine {
            throw LinkError.declined("Your PS5 did not end Data Transfer. Restart it.")
        }
    }
}

public typealias LinkProgress = @Sendable (_ done: UInt64, _ total: UInt64) -> Void

/// Counts bytes on the thread that moves them and reports a few times a second.
final class LinkCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var done: UInt64 = 0, expected: UInt64

    init(total: UInt64 = 0) { expected = total }

    func add(_ count: Int) {
        lock.lock()
        done += UInt64(count)
        lock.unlock()
    }

    /// Set later when it is not known from the start.
    var total: UInt64 {
        get {
            lock.lock()
            defer { lock.unlock() }
            return expected
        }
        set {
            lock.lock()
            expected = newValue
            lock.unlock()
        }
    }

    private var now: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return done
    }

    func reporting<T: Sendable>(to progress: @escaping LinkProgress, while work: @escaping @Sendable () async throws -> T) async throws -> T {
        let teller = Task { [self] in
            var last: UInt64 = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                let done = now
                if done != last {
                    last = done
                    progress(done, max(total, done))
                }
            }
        }
        defer { teller.cancel() }
        let result = try await work()
        progress(now, max(total, now))
        return result
    }
}
