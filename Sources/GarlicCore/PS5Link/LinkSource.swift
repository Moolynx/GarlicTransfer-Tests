import Foundation

/// Everything the games of one upload need to go back to a PS5.
public struct LinkUpload: Sendable {
    /// All saves of one game. The PS5 asks for every game on its own.
    public struct Game: Sendable {
        /// What the game is called in messages.
        public let name: String
        public let entry: UInt32
        public let files: [LinkFile]
        /// The record that closed the list when the saves were fetched.
        public let end: Data

        public init(name: String, entry: UInt32, files: [LinkFile], end: Data) {
            self.name = name
            self.entry = entry
            self.files = files
            self.end = end
        }
    }

    /// The PS5's own list of saves, with nothing in it but these games.
    public let catalogue: Data
    public let games: [Game]
    /// The PS5 user the saves belong to, with the values that came from the PS5.
    public let userID: UInt32
    public let login: String
    public let country: Data?

    public init(catalogue: Data, games: [Game], userID: UInt32, login: String, country: Data?) {
        self.catalogue = catalogue
        self.games = games
        self.userID = userID
        self.login = login
        self.country = country
    }

    public var files: [LinkFile] { games.flatMap(\.files) }
    var size: UInt64 { files.reduce(0) { $0 + $1.size } }

    /// Looks at everything once, before the PS5 gets anything. A file that was
    /// read while it was prepared is not read a second time.
    /// - Returns: checksums to compare with while sending: by game, one list for each file.
    func check(stop: LinkStop) throws -> [UInt32: [[UInt32]]] {
        guard catalogue.starts(with: Data("SQLite format 3\0".utf8)), !games.isEmpty, Set(games.map(\.entry)).count == games.count else {
            throw LinkError.declined("These saves are not complete. Prepare the upload again.")
        }
        var sums: [UInt32: [[UInt32]]] = [:], total: UInt64 = 0
        for game in games { sums[game.entry] = try check(game, &total, stop) }
        return sums
    }

    private func check(_ game: Game, _ total: inout UInt64, _ stop: LinkStop) throws -> [[UInt32]] {
        guard !game.files.isEmpty, game.files.count <= 512 else { throw LinkError.declined("The saves of \(game.name) are not complete. Prepare the upload again.") }
        let last = try LinkFileRecord(game.end)
        guard last.isEnd, last.entry == game.entry else { throw LinkError.declined("The end of the saves of \(game.name) is missing. Import them from your PS5 again.") }
        var sums: [[UInt32]] = []
        for file in game.files {
            let record = try LinkFileRecord(file.record)
            guard !record.isEnd, record.entry == game.entry, record.path == file.path, record.fileSize == file.size, file.size > 0 else {
                throw LinkError.declined("“\(file.name)” does not match what the PS5 expects. Prepare the upload again.")
            }
            total += file.size
            guard total <= LinkDownload.largestSave else { throw LinkError.declined("These saves are more than 4 GB together. That is more than a PS5 accepts.") }
            if let blocks = file.blocks {
                let parts = (file.size + UInt64(LinkCipher.block) - 1) / UInt64(LinkCipher.block)
                guard UInt64(blocks.count) == parts, try file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(UInt64.init) == file.size else {
                    throw LinkError.declined("“\(file.name)” changed on this \(Here.device). Prepare the upload again.")
                }
                sums.append(blocks)
                continue
            }
            let found = try LinkChecksum.hash(of: file.url, stop: stop)
            guard found.size == file.size, found.sha256 == file.sha256.lowercased() else {
                throw LinkError.declined("“\(file.name)” changed on this \(Here.device). Prepare the upload again.")
            }
            sums.append(found.blocks)
        }
        return sums
    }
}

/// What goes across, once everything about it is checked.
struct LinkCargo: Sendable {
    let upload: LinkUpload
    let sums: [UInt32: [[UInt32]]]
    /// Where a PS5 that wants IPv6 can knock, and the address it does that from.
    let doors: [LinkSocket]
    let six: Data?
    let global: Data?
    let guest: LinkAddress?
}

/// What has happened so far, shared by the connections of one upload.
final class LinkSendState: @unchecked Sendable {
    private let lock = NSLock()
    private var approved = false
    /// The games the PS5 asked for, and those it has all files of.
    private var asked: Set<UInt32> = [], done: Set<UInt32> = []
    private var dataEnded = false, commandEnded = false
    private var filesSent = 0, waitingForKeys = 0
    private var betweenGames: TimeInterval?
    private var lastSign: TimeInterval?, warned = false, readying = false
    private var cargo: LinkCargo?, seen = false
    private var offered: TimeInterval?, missed = 0, way = 0, reached = false

    /// The saves are checked. From now on the PS5 may have them.
    func load(_ value: LinkCargo) { locked { cargo = value } }
    var loaded: LinkCargo? { locked { cargo } }
    /// The PS5 found this device in its search.
    func see() { locked { seen = true } }
    var isSeen: Bool { locked { seen } }

    /// Some PS5s never find the first address they are given. Then they get another one
    /// the next time they ask, until they come. After that it stays the same.
    /// - Returns: which of the `count` ways this PS5 should be told.
    func offer(of count: Int) -> Int {
        locked {
            guard !reached else { return min(way, count - 1) }
            // Two questions in a row are normal. An answer that led nowhere is not.
            if let offered, LinkWait.now - offered > patience { missed += 1 }
            offered = LinkWait.now
            way = missed < 2 ? 0 : (missed - 1) % count
            return way
        }
    }
    /// How long a PS5 has to come before an address counts as useless.
    var patience: TimeInterval = 8
    /// The PS5 came for the saves.
    func arrive() { locked { reached = true } }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    func approve() { locked { approved = true } }
    var isApproved: Bool { locked { approved } }
    /// False when the PS5 asks for the saves of a game a second time.
    func begin(_ entry: UInt32) -> Bool {
        locked {
            betweenGames = nil
            return asked.insert(entry).inserted
        }
    }
    var hasBegun: Bool { locked { !asked.isEmpty } }
    func fileSent() { locked { filesSent += 1 } }
    var sent: Int { locked { filesSent } }
    func finish(_ entry: UInt32) {
        locked {
            done.insert(entry)
            betweenGames = LinkWait.now
        }
    }
    func has(_ entry: UInt32) -> Bool { locked { done.contains(entry) } }
    var isAllSent: Bool { locked { cargo.map { done.count == $0.upload.games.count } ?? false } }
    /// The PS5 has every file it began with. The next game may come over another connection.
    var isBetweenGames: Bool { locked { !asked.isEmpty && asked == done } }
    /// How long the PS5 did not ask for the next game.
    var pause: TimeInterval { locked { betweenGames.map { LinkWait.now - $0 } ?? 0 } }
    func endData() { locked { dataEnded = true } }
    func endCommand() { locked { commandEnded = true } }
    var hasDataEnded: Bool { locked { dataEnded } }
    var hasCommandEnded: Bool { locked { commandEnded } }

    func sign() { locked { lastSign = LinkWait.now; warned = false } }
    /// Somebody pressed the button on the PS5. Now it needs a minute for itself.
    func getReady() { locked { readying = true } }
    func keys(wanted: Bool) {
        locked {
            waitingForKeys += wanted ? 1 : -1
            if waitingForKeys == 0 { lastSign = LinkWait.now; warned = false }
        }
    }

    enum Silence { case none, long, tooLong }
    /// The PS5 made contact, but then nothing more came from it. Waiting for keys does not count.
    var silence: Silence {
        locked {
            guard asked.isEmpty, waitingForKeys == 0, let lastSign else { return .none }
            let seconds = LinkWait.now - lastSign
            if seconds >= 360 { return .tooLong }
            if seconds >= (readying ? 180 : 60), !warned {
                warned = true
                return .long
            }
            return .none
        }
    }
}

/// Sends saves back. This device plays the old PS5 that a new one fetches its
/// saves from, so the PS5 does all the asking. It shows up on the PS5 at once,
/// while the saves are still being prepared. Until they are, the PS5 has to wait.
public final class LinkSource: @unchecked Sendable {
    static let hostID = "020000000001"

    private let console: LinkConsole
    private let route: LinkRoute
    private let user: Data
    private let upload: @Sendable () async throws -> LinkUpload
    private let ports: LinkPorts
    private let name: String
    private let keys: LinkKeySource
    private let news: LinkReporter
    private let progress: LinkProgress
    private let porch: LinkPorch
    private let stop: LinkStop
    private let state = LinkSendState()
    private let times = LinkTimes()
    private let counter = LinkCounter()

    /// How long the person has to pick this device on the PS5.
    var patience: TimeInterval = 900
    /// An old PS5 waits for a press of its power button here. One second later it goes on.
    var powerPause: TimeInterval = 1
    /// How long the PS5 may take before it asks for the next game.
    var breather: TimeInterval = 300
    /// After the last file, the PS5 may still need a moment to say goodbye.
    var farewell: TimeInterval = 20

    /// How long a PS5 has to come before it gets another address.
    var addressPatience: TimeInterval {
        get { state.patience }
        set { state.patience = newValue }
    }

    /// - Parameters:
    ///   - upload: prepares the saves. The PS5 can already find this device in the meantime.
    ///   - porch: the doors, when they are open already. They are closed at the end.
    public init(console: LinkConsole, route: LinkRoute, user: Data, upload: @escaping @Sendable () async throws -> LinkUpload, name: String, ports: LinkPorts = LinkPorts(), porch: LinkPorch? = nil, keys: @escaping LinkKeySource, news: @escaping LinkReporter, progress: @escaping LinkProgress) {
        self.console = console
        self.route = route
        self.user = user
        self.upload = upload
        self.name = name
        self.ports = ports
        self.keys = keys
        self.news = news
        self.progress = progress
        self.porch = porch ?? LinkPorch(console: console, route: route, name: name, ports: ports)
        stop = self.porch.stop
    }

    private enum Finish { case answering, commandOver, delivered, cleanEnd, roughEnd }

    /// Returns once the PS5 has confirmed that it has everything.
    public func run() async throws {
        try await withTaskCancellationHandler { try await serve() } onCancel: { stop.stop() }
    }

    private func serve() async throws {
        do {
            try porch.open()
            guard let commandDoor = porch.commandDoor, let dataDoor = porch.dataDoor else { throw LinkError.broken("the ports are closed") }
            news(.detail(String(format: "Your PS5 can find this \(Here.device) on \(route.interface), for %.1f s already.", porch.age)))
            porch.attend({ [self] what, when in met(what, when) }, detail: { [news] in news(.detail($0)) })
            try await counter.reporting(to: progress) { [self] in try await answer(commandDoor, dataDoor) }
        } catch {
            await end()
            throw error
        }
        await end()
    }

    private func end() async {
        await porch.shut()
        state.loaded?.doors.forEach { $0.close() }
        news(.detail("Seconds: \(times.text)."))
    }

    /// The PS5 found this device, or it even chose it.
    private func met(_ what: LinkPorch.News, _ when: String) {
        let first = !state.isSeen
        state.see()
        switch what {
        case .seen:
            times.mark("seen")
            if first { news(.step("Your PS5 sees this \(Here.device). Choose \(name) there")) }
        case .chosen:
            times.mark("chosen")
            if !state.isApproved { news(.step("Your PS5 chose this \(Here.device). Connecting")) }
        }
    }

    /// Checks the saves and asks the PS5 how it wants to come, both at once.
    private func load() async throws {
        async let visitor = visit()
        let upload = try await upload()
        news(.detail("Checking \(upload.files.count) files, \(upload.size) bytes."))
        let sums = try await stop.run { [stop] in try upload.check(stop: stop) }
        counter.total = upload.size
        let guest = await visitor
        var doors: [LinkSocket] = [], six: Data?, global: Data?
        if guest != nil {
            for (address, scope) in [(route.linkLocal, route.scope), (route.global, 0)] {
                guard let address else { continue }
                do {
                    doors.append(try LinkSocket.listener(on: .v6(address, scope), port: ports.data, stop: stop))
                    if scope == 0 { global = address } else { six = address }
                } catch { news(.detail("One IPv6 address cannot be used: \(error.localizedDescription)")) }
            }
        }
        do { try Task.checkCancellation() } catch {
            doors.forEach { $0.close() }
            throw error
        }
        state.load(LinkCargo(upload: upload, sums: sums, doors: doors, six: six, global: global, guest: guest))
        times.mark("ready")
        news(.detail("Ready. The PS5 can come over IPv4\(six == nil ? "" : ", IPv6")\(global == nil ? "" : ", global IPv6")."))
        if !state.isSeen { news(.step("Waiting for your PS5")) }
    }

    private func visit() async -> LinkAddress? {
        guard route.linkLocal != nil else { return nil }
        var finder = LinkFinder()
        finder.port = ports.search
        return try? await finder.prepare(console, from: route, stop: stop)
    }

    /// The PS5 may be quicker than this device. Then it waits, as it would for the power button.
    private func cargo() async throws -> LinkCargo {
        if let cargo = state.loaded { return cargo }
        news(.step("Your PS5 is connected. It waits until your saves are checked"))
        state.keys(wanted: true)
        defer { state.keys(wanted: false) }
        while true {
            if let cargo = state.loaded { return cargo }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func answer(_ commandDoor: LinkSocket, _ dataDoor: LinkSocket) async throws {
        try await withThrowingTaskGroup(of: Finish.self) { group in
            defer {
                stop.stop()
                group.cancelAll()
            }
            group.addTask { [self] in
                try await load()
                return .answering
            }
            group.addTask { [self] in try await watch() }
            group.addTask { [self] in try await commands(at: commandDoor) }
            group.addTask { [self] in try await saves(at: dataDoor) }
            while let finish = try await group.next() {
                switch finish {
                case .answering, .commandOver: continue
                case .delivered: return
                case .cleanEnd, .roughEnd:
                    // Some PS5s end the saves' connection without a word and say goodbye
                    // on the other one. Without a goodbye nobody knows what they kept.
                    let wait = LinkWait(farewell)
                    while finish == .cleanEnd, !wait.over, !state.hasCommandEnded { try await Task.sleep(nanoseconds: 100_000_000) }
                    if finish == .cleanEnd, state.hasCommandEnded { return }
                    throw LinkError.broken("everything was sent, but your PS5 did not confirm it. Check the saves on your PS5 before you upload them again")
                }
            }
            throw LinkError.broken("the upload ended early")
        }
    }

    /// Notices when the person never picks this device, or the PS5 falls silent.
    private func watch() async throws -> Finish {
        let wait = LinkWait(patience)
        while !state.hasBegun {
            guard !wait.over else { throw LinkError.timedOut("Your PS5 did not ask for the saves. Nothing was sent.") }
            try await Task.sleep(nanoseconds: 500_000_000)
            switch state.silence {
            case .none: break
            case .long: news(.step("Your PS5 has been quiet for a while. Check its screen"))
            case .tooLong: throw LinkError.timedOut("Your PS5 stopped answering before anything was sent. Check its screen, then try again.")
            }
        }
        // Between two games it needs a moment, but not for ever.
        while !state.isAllSent {
            try await Task.sleep(nanoseconds: 500_000_000)
            if state.pause >= breather, !state.isAllSent, let cargo = state.loaded { throw LinkError.timedOut(refusal(cargo.upload)) }
        }
        return .answering
    }

    // MARK: Connections

    /// Greets a connection from the PS5 and waits for its keys.
    private func welcome(_ socket: LinkSocket, first: Bool, _ label: String) async throws -> LinkChannel {
        let mine = LinkChannel.greeting()
        let theirs = try await stop.run { () -> Data in
            var wait = LinkWait(12)
            if first { try socket.write(mine, &wait) }
            let theirs = try socket.read(64, &wait)
            if !first { try socket.write(mine, &wait) }
            return theirs
        }
        news(.detail("\(label): greeted, asking for session keys."))
        let asked = LinkWait.now
        state.keys(wanted: true)
        defer { state.keys(wanted: false) }
        let made = try await LinkKeyWait.keys(for: socket, caller: Data(theirs.prefix(16)), listener: Data(mine.prefix(16)), within: 3600, from: keys)
        news(.detail(String(format: "\(label): session keys after %.1f s.", LinkWait.now - asked)))
        let channel = LinkChannel(socket: socket, keys: made, calling: false)
        try await stop.run {
            var wait = LinkWait(60)
            guard try channel.receive(&wait).isEmpty else { throw LinkError.unexpected("the start of a connection") }
        }
        return channel
    }

    private func commands(at door: LinkSocket) async throws -> Finish {
        var lost = 0
        while !state.hasDataEnded {
            guard let (socket, from) = try await stop.run({ try LinkSocket.accept([door], LinkWait(3600)) }) else { continue }
            defer { socket.close() }
            guard from == .v4(console.address) else { continue }
            state.sign()
            times.mark("connected")
            do {
                let channel = try await welcome(socket, first: true, "Commands")
                try await converse(channel)
                lost = 0
            } catch let error as LinkError where error.hungUp {
                news(.detail("Commands: \(error.localizedDescription)"))
                if state.hasBegun { return .commandOver }
                lost += 1
                if lost > 5 { throw error }
            }
            if state.hasCommandEnded { return .commandOver }
        }
        return .commandOver
    }

    /// One connection for commands. Most of them only want to hear "fine".
    private func converse(_ channel: LinkChannel) async throws {
        while true {
            let (header, body) = try await stop.run { () -> (LinkHeader, Data) in
                var wait = LinkWait(6 * 3600)
                let header = try channel.receiveHeader(&wait)
                // The speed test announces four million bytes and never sends them.
                if header.command == LinkCommand.echo && header.bodySize == 4_000_000 || header.command == LinkCommand.systemValue { return (header, Data()) }
                return (header, try channel.receiveBody(header.bodySize, limit: LinkCipher.largest, &wait))
            }
            state.sign()
            news(.detail("Commands: \(header.name), \(header.bodySize) bytes."))
            guard header.command != LinkCommand.systemValue else { throw LinkError.settingsAsked(begun: state.hasBegun) }
            switch header.command {
            case LinkCommand.approve, LinkCommand.identify:
                let approval = try LinkApproval(body)
                guard approval.hostID == console.hostID.lowercased() else { throw LinkError.declined("Another PS5 asked for these saves. Nothing was sent.") }
                guard approval.user == user else { throw LinkError.declined("This PS5 user is not the one you paired with. Switch the user on the PS5, or pair again.") }
                if header.command == LinkCommand.approve {
                    try await reply(channel, header.answer(LinkResult.pressPower))
                    try await Task.sleep(nanoseconds: UInt64(powerPause * 1_000_000_000))
                }
                let cargo = try await cargo()
                let card = approval.introduction(local: route.local, six: address(for: approval, cargo))
                state.approve()
                times.mark("agreed")
                try await reply(channel, header.answer(LinkResult.fine, bodySize: card.count), card)
                news(.step("Your PS5 is connected. It gets the saves next"))
            case LinkCommand.echo:
                try await reply(channel, header.answer(LinkResult.fine, bodySize: body.count), body)
                return
            case LinkCommand.limits:
                try await reply(channel, header.answer(LinkResult.fine))
                try await stop.run {
                    var wait = LinkWait(60)
                    try channel.send(Data(little: UInt32(1000)), &wait)
                }
            case LinkCommand.endSession:
                guard state.isApproved else { throw LinkError.declined("The PS5 ended the transfer before it began.") }
                try await reply(channel, header.answer(LinkResult.fine))
                state.endCommand()
                return
            case LinkCommand.start:
                try await reply(channel, header.answer(LinkResult.fine))
                times.mark("started")
                state.getReady()
                news(.step("Your PS5 is getting ready. That takes about a minute"))
                return
            case LinkCommand.finish, LinkCommand.ready:
                try await reply(channel, header.answer(LinkResult.fine))
                return
            default:
                try await reply(channel, header.answer(LinkResult.unknownCommand))
                return
            }
        }
    }

    /// Where this PS5 is told to fetch the saves. Only the newer models read an IPv6
    /// address, and nearly all of them reach the first one. Nil stands for IPv4.
    private func address(for approval: LinkApproval, _ cargo: LinkCargo) -> Data? {
        guard approval.hardware == 3, let six = cargo.six else { return nil }
        let global: [(Data?, String)] = cargo.global.map { [($0, "its global IPv6 address")] } ?? [], four: [(Data?, String)] = [(nil, "IPv4")]
        let ways = [(six, "IPv6")] + (approval.asksForSix ? global + four : four + global)
        let (address, name) = ways[state.offer(of: ways.count)]
        news(.detail("This PS5 \(approval.asksForSix ? "asks" : "does not ask") for IPv6. It is told to come over \(name)."))
        return address
    }

    private func reply(_ channel: LinkChannel, _ header: LinkHeader, _ body: Data = Data()) async throws {
        try await stop.run {
            var wait = LinkWait(60)
            try channel.send(header, body, &wait)
        }
    }

    private func saves(at door: LinkSocket) async throws -> Finish {
        var lost = 0
        while true {
            // The other doors open a little later.
            let doors = [door] + (state.loaded?.doors ?? []), patience: TimeInterval = state.loaded == nil ? 0.5 : 3600
            guard let (socket, from) = try await stop.run({ try LinkSocket.accept(doors, LinkWait(patience)) }) else { continue }
            defer { socket.close() }
            guard from == .v4(console.address) || isGuest(from) else { continue }
            state.sign()
            state.arrive()
            times.mark("came for the saves")
            do {
                let channel = try await welcome(socket, first: false, "Saves")
                if try await stop.run({ [self] in try hand(over: channel) }) { return .delivered }
                lost = 0
            } catch let error as LinkError where error.hungUp {
                news(.detail("Saves: \(error.localizedDescription)"))
                if state.isAllSent { return error == .ended ? .cleanEnd : .roughEnd }
                if state.isBetweenGames { continue }
                if state.hasBegun {
                    throw LinkError.broken("at most \(state.sent) of \(state.loaded?.upload.files.count ?? 0) saves were uploaded. Check your PS5 before you try again")
                }
                lost += 1
                if lost > 5 { throw error }
            }
        }
    }

    /// The PS5 said goodbye without taking everything.
    private func refusal(_ upload: LinkUpload) -> String {
        let left = upload.games.filter { !state.has($0.entry) }.map(\.name)
        guard left.count < upload.games.count else {
            return "Your PS5 did not accept the saves. It may already have them. Delete the saves of \(upload.games.count == 1 ? "this game" : "these games") on the PS5, then send them again."
        }
        return "Your PS5 accepted everything except the saves of \(left.joined(separator: " and ")). It may already have them. Delete them on the PS5, then send only \(left.count == 1 ? "that game" : "those games") again."
    }

    /// Over IPv6 the PS5 either has the address it told, or one of the same home network.
    private func isGuest(_ from: LinkAddress) -> Bool {
        guard case .v6(let address, _) = from, let cargo = state.loaded else { return false }
        if case .v6(let expected, _)? = cargo.guest, address == expected { return true }
        return LinkNetwork.isGlobal(address) && cargo.global.map { $0.prefix(8) == address.prefix(8) } == true
    }

    /// One connection for data. The PS5 asks for the list, some values, then the saves.
    /// - Returns: true when the PS5 confirmed that it has everything.
    private func hand(over channel: LinkChannel) throws -> Bool {
        while true {
            // After the last file the PS5 only has to say goodbye.
            var wait = LinkWait(6 * 3600, quiet: state.isAllSent ? 60 : nil)
            let header: LinkHeader
            do { header = try channel.receiveHeader(&wait) } catch LinkError.timedOut where state.isAllSent { throw LinkError.broken("the end was not confirmed") }
            state.sign()
            news(.detail("Saves: \(header.name), \(header.bodySize) bytes."))
            guard header.command != LinkCommand.systemValue else { throw LinkError.settingsAsked(begun: state.hasBegun) }
            wait = LinkWait(6 * 3600, quiet: 60)
            if header.command == LinkCommand.echo {
                try echo(header, over: channel, &wait)
                return false
            }
            let body = try channel.receiveBody(header.bodySize, limit: LinkCipher.largest, &wait)
            // Nobody is approved before the saves are ready.
            guard state.isApproved, let cargo = state.loaded else { throw LinkError.declined("The PS5 asked for saves before it was approved.") }
            switch header.command {
            case LinkCommand.prepare:
                // A real PS5 needs a while to collect its list, and says so.
                for step in 0..<7 { try channel.send(header.answer(step < 6 ? LinkResult.busy : LinkResult.fine), Data(), &wait) }
            case LinkCommand.fetch:
                try serve(request: body, header, of: cargo, over: channel, &wait)
            case LinkCommand.userValue:
                try serve(userValue: body, header, of: cargo.upload, over: channel, &wait)
            case LinkCommand.ready:
                try channel.send(header.answer(LinkResult.fine), Data(), &wait)
            case LinkCommand.endSession:
                try channel.send(header.answer(LinkResult.fine), Data(), &wait)
                state.endData()
                if state.isAllSent { return true }
                throw LinkError.declined(refusal(cargo.upload))
            default:
                throw LinkError.unexpected("a request the app does not know (\(header.name))")
            }
        }
    }

    private func echo(_ header: LinkHeader, over channel: LinkChannel, _ wait: inout LinkWait) throws {
        var answer = header.answer(LinkResult.fine)
        answer.bodySize = header.bodySize
        try channel.send(answer, Data(), &wait)
        var left = header.bodySize
        while left > 0 {
            let part = try channel.receive(&wait)
            guard !part.isEmpty, UInt64(part.count) <= left else { throw LinkError.unexpected("a speed test") }
            try channel.send(part, &wait)
            left -= UInt64(part.count)
        }
    }

    private func serve(request: Data, _ header: LinkHeader, of cargo: LinkCargo, over channel: LinkChannel, _ wait: inout LinkWait) throws {
        let upload = cargo.upload
        guard let kind = request.number(at: 0, as: UInt32.self), let entry = request.number(at: 4, as: UInt32.self) else { throw LinkError.unexpected("a request for files") }
        if kind == 1 {
            try channel.send(header.answer(LinkResult.fine, bodySize: upload.catalogue.count), upload.catalogue, &wait)
            return
        }
        // Kind 2 wants the files, kind 3 only their names and sizes.
        let wantsFiles = kind == 2, game = wantsFiles || kind == 3 ? upload.games.first { $0.entry == entry } : nil
        if game != nil, wantsFiles {
            if !state.hasBegun { times.mark("first save") }
            guard state.begin(entry) else { throw LinkError.declined("Your PS5 asked for the saves twice. Check them on the PS5 before you try again.") }
            news(.underway(entry))
        }
        try channel.send(header.answer(LinkResult.fine), Data(), &wait)
        guard let game else {
            try channel.send(LinkFileRecord.end(of: entry), &wait)
            return
        }
        for (file, blocks) in zip(game.files, cargo.sums[entry] ?? []) {
            try channel.send(file.record, &wait)
            guard wantsFiles else { continue }
            let reader = try LinkFileReader(file.url, blocks: blocks, size: file.size) { try channel.seal($0) }
            defer { reader.finish() }
            for _ in blocks {
                let part = try reader.next()
                try channel.socket.write(part.record, &wait)
                counter.add(part.count)
            }
            state.fileSent()
        }
        try channel.send(game.end, &wait)
        guard wantsFiles else { return }
        state.finish(entry)
        guard state.isAllSent else { return news(.detail("The saves of \(game.name) are across.")) }
        times.mark("all sent")
        news(.detail("All \(upload.files.count) files sent. Waiting for the PS5 to confirm."))
    }

    /// Values of the PS5 user. Only what came from this very PS5 goes back to it.
    private func serve(userValue question: Data, _ header: LinkHeader, of upload: LinkUpload, over channel: LinkChannel, _ wait: inout LinkWait) throws {
        guard question.count >= 24, let user = question.number(at: 0, as: UInt32.self), let key = question.number(at: 4, as: UInt32.self),
              let kind = question.number(at: 8, as: UInt32.self), let size = question.number(at: 16, as: UInt64.self), size <= UInt64(LinkCipher.block) else {
            throw LinkError.unexpected("a request for a value of the PS5 user")
        }
        var value = Data(count: Int(size))
        if user == upload.userID, kind == 1 {
            var known = Data()
            if key == 0x101, !upload.login.isEmpty { known = Data(upload.login.utf8) + Data([0]) }
            if key == 0x8C0, let country = upload.country { known = country }
            value.place(known.prefix(value.count), at: 0)
        }
        try channel.send(header.answer(LinkResult.fine), Data(), &wait)
        try channel.send(Data("GUR5".utf8) + question.slice(0, 12) + question.slice(16, 8), &wait)
        try channel.send(value, &wait)
    }
}
