import Foundation
import GarlicCore

/// A PS5 that answered on this network.
struct NearbyPS5: Identifiable, Sendable {
    /// Stays the same for as long as the PS5 exists. Addresses come and go.
    let host: String
    let address: String
    let name: String
    let firmware: String
    var id: String { address }
}

/// What the PS5 has of one game, for one of its users. It only hands that out as a whole.
struct PS5Game: Identifiable, Sendable {
    /// Its number in the PS5's list.
    let id: UInt32
    let game: String
    let user: PS5User
    let size: Int64
    /// Where it is on the PS5.
    let folder: String
    var name: String { GameTitles.name(game) }
}

/// One save out of such a folder, as it came from the PS5. The app keeps this next to the save.
struct PS5File: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let game: String
    /// Whose it was: the PS5 user, and the PSN account of that user if there is one.
    let user: String, userName: String, account: String?
    let console: String
    /// Everything that was picked together arrived in one session.
    let session: UUID, arrived: Date
    /// The folder on this iPad, inside Downloads.
    let folder: String
    let size: UInt64, sum: String
    /// The PS5's own description of the save. It has to go back with it.
    let record: Data
    /// It came back from a backup in the cloud. Then nobody knows what the PS5 said about it.
    var cloud: Bool?

    var gameName: String { GameTitles.name(game) }
    var place: String { "Downloads/\(folder)/\(id.uuidString)" }
}

/// Looks for PS5s on this network.
enum PS5Finder {
    static func find(only ip: String? = nil, first last: String? = nil, patience: TimeInterval = 3) async throws -> [NearbyPS5] {
        if UICheckSeed.active { return UICheckSeed.screen == "start" ? [] : [Chain.on ? Chain.console : UICheckSeed.console] }
        var only: UInt32?
        if let ip {
            only = LinkNetwork.parse(ip)
            guard only != nil else { throw GarlicError.told("Enter an address like 192.168.1.20.") }
        }
        return try await LinkFinder().find(only: only, first: last.flatMap(LinkNetwork.parse), patience: patience).map {
            NearbyPS5(host: $0.hostID.lowercased(), address: LinkNetwork.text($0.address), name: $0.name, firmware: $0.firmware)
        }
    }
}

/// Works out the keys for one connection. GarlicSaves does it for the app.
protocol SessionKeyMaker: Sendable {
    func sessionKeys(caller: Data, listener: Data, news: @escaping @Sendable (String) async -> Void) async throws -> LinkKeys
}

extension GarlicSaves: SessionKeyMaker {
    /// The PS5 gives up first when it takes too long.
    func sessionKeys(caller: Data, listener: Data, news: @escaping @Sendable (String) async -> Void) async throws -> LinkKeys {
        try await sessionKeys(caller: caller, listener: listener, patience: 600, news: news)
    }
}

/// Connects the app to the PS5 link: session keys from GarlicSaves, the PS5's list
/// of saves, and the folders the saves are kept in.
enum PS5Transfers {
    typealias Report = @Sendable (String) async -> Void

    /// What the PS5 shows while it looks for another PS5.
    static let uploadName = "GarlicTransfer"

    // MARK: Pairing

    static func pair(_ console: NearbyPS5, api: any SessionKeyMaker, report: @escaping Report) async throws -> Data {
        let place = try await meet(console)
        return try await following(report) { tell in
            try await LinkPairing().pair(with: place.console, from: place.route, keys: keys(api, tell), news: { tell(.news($0)) })
        }
    }

    // MARK: Getting saves

    /// - Parameters:
    ///   - choose: asks which games to get. An empty answer ends it.
    ///   - arrived: called after every game.
    ///   - finish: whether the PS5 should leave Data Transfer, which restarts it.
    static func getSaves(from console: NearbyPS5, at known: Place? = nil, approval: Data, hardware: UInt32, into root: URL, memory: URL, api: any SessionKeyMaker,
                         report: @escaping Report, progress: @escaping TransferProgress,
                         choose: @escaping @Sendable ([PS5Game], [PS5User]) async throws -> [UInt32],
                         arrived: @escaping @Sendable ([PS5File]) async -> Void,
                         finish: @escaping @Sendable () async throws -> Bool) async throws {
        let place: Place
        if let known { place = known } else { place = try await meet(console) }
        let host = place.console.hostID.lowercased()
        try await following(report, progress) { tell in
            let download = LinkDownload(console: place.console, route: place.route, user: approval, hardware: hardware, ports: place.ports, keys: keys(api, tell), news: { tell(.news($0)) })
            try await download.whileOpen {
                try await download.connect()
                let file = try await download.catalogue(), list = try PS5List(file)
                // An upload needs this list too. Keep it even when the PS5 does not tell the rest.
                var known = PS5Memory(list: file, games: list.games.map(\.game))
                try known.keep(host, in: memory)
                for owner in Set(list.games.map(\.user.id)).sorted() {
                    if let user = UInt32(owner, radix: 16), let country = try await download.country(of: user) { known.countries[owner] = country }
                }
                try known.keep(host, in: memory)
                tell(.news(.detail("Your PS5 has saves of \(list.games.count == 1 ? "1 game" : "\(list.games.count) games")\(list.users.count > 1 ? ", for \(list.users.count) users" : "").")))
                if !list.owners.isEmpty { tell(.news(.detail("Folders called like another version: " + list.owners.sorted { $0.key < $1.key }.map { "\($0.key) is of \($0.value)" }.joined(separator: ", ") + "."))) }
                var left = list.games
                while true {
                    let chosen = Set(try await choose(left, list.users))
                    if chosen.isEmpty { break }
                    guard chosen.isSubset(of: Set(left.map(\.id))) else { throw GarlicError.told("The PS5 does not have these saves any more.") }
                    let session = UUID(), now = Date()
                    for game in left where chosen.contains(game.id) {
                        await arrived(try await get(game, over: download, into: root, tell: tell) { save, folder in
                            PS5File(id: UUID(), name: save.name, game: game.game, user: game.user.id, userName: game.user.name, account: game.user.account, console: host,
                                    session: session, arrived: now, folder: folder, size: save.size, sum: save.sha256, record: save.record)
                        })
                    }
                    left.removeAll { chosen.contains($0.id) }
                }
                download.closeData()
                if try await finish() {
                    tell(.news(.step("Your PS5 is restarting")))
                    try await download.finish()
                }
            }
        }
    }

    /// The list that lies next to the saves of one game. The folder only counts with it.
    struct Manifest: Codable {
        static let name = "saves.json"
        let saves: [PS5File]
        /// What the PS5 said last. Nothing needs it, but it cannot be got again.
        let end: Data
    }

    /// Every save in these folders whose file is still there.
    static func downloads(in root: URL) -> [PS5File] {
        let disk = FileManager.default
        return ((try? disk.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).flatMap { folder -> [PS5File] in
            let list = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: folder.appendingPathComponent(Manifest.name)))
            return (list?.saves ?? []).filter { $0.folder == folder.lastPathComponent && disk.fileExists(atPath: folder.appendingPathComponent($0.id.uuidString).path) }
        }
    }

    /// Gets one game into a folder of its own, which only stays when all of it arrived.
    private static func get(_ game: PS5Game, over download: LinkDownload, into root: URL, tell: @escaping Teller, describe: (LinkFile, String) -> PS5File) async throws -> [PS5File] {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: Disk.unlockedOnce)
        do {
            tell(.news(.detail("Importing \(game.game), \(ByteCountFormatter.string(fromByteCount: Int64(game.size), countStyle: .file)).")))
            let got = try await download.fetch(entry: game.id, inside: game.folder, expected: UInt64(max(0, game.size)), to: folder) { tell(.moved($0, $1)) }
            let saves = got.files.map { ($0.url, describe($0, folder.lastPathComponent)) }
            for (file, save) in saves { try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent(save.id.uuidString)) }
            try JSONEncoder().encode(Manifest(saves: saves.map(\.1), end: got.end)).write(to: folder.appendingPathComponent(Manifest.name), options: .atomic)
            return saves.map(\.1)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    // MARK: Sending saves

    /// Doors that are open for a PS5 before there is anything to fetch.
    struct Porch: Sendable {
        let place: Place
        let doors: LinkPorch
        /// This iPad still has the same address, so the PS5 does not have to be asked once more.
        /// On its Data Transfer screen it might not even answer.
        var stands: Bool { Chain.on || (try? LinkNetwork.route(to: place.console.address)) == place.route }
    }
    static func openPorch(for console: NearbyPS5) async throws -> Porch {
        let place = try await Chain.on ? Chain.sending() : meet(console), doors = LinkPorch(console: place.console, route: place.route, name: uploadName, ports: place.ports)
        do {
            try Task.checkCancellation()
            try doors.open()
        } catch {
            await doors.shut()
            throw error
        }
        return Porch(place: place, doors: doors)
    }

    /// - Parameters:
    ///   - prepare: packs and checks the saves. The PS5 can find this iPad while it runs.
    ///   - porch: the doors, when they are open already.
    static func sendSaves(_ prepare: @escaping @Sendable () async throws -> UploadPackage, to console: NearbyPS5, at known: Place? = nil, through porch: Porch? = nil, approval: Data, api: any SessionKeyMaker,
                          report: @escaping Report, progress: @escaping TransferProgress) async throws {
        let place: Place
        do {
            if let known { place = known } else if let porch, porch.stands { place = porch.place } else if Chain.on { place = try Chain.sending() } else { place = try await meet(console) }
        } catch {
            await porch?.doors.shut()
            throw error
        }
        // The network may have changed since they were opened.
        var doors = porch?.doors
        if let porch, porch.place.route != place.route || porch.place.console.address != place.console.address {
            await porch.doors.shut()
            doors = nil
        }
        let open = doors
        try await following(report, progress) { tell in
            try await LinkSource(console: place.console, route: place.route, user: approval, upload: { try await prepare().upload }, name: uploadName, ports: place.ports, porch: open, keys: keys(api, tell),
                                 news: { tell(.news($0)) }, progress: { tell(.moved($0, $1)) }).run()
        }
    }

    // MARK: Shared

    /// Where the PS5 is, and how this iPad gets there.
    struct Place: Sendable {
        let console: LinkConsole
        let route: LinkRoute
        var ports = LinkPorts()
    }

    /// The PS5 must still be the one that was paired, also when its address went to another one.
    static func meet(_ console: NearbyPS5) async throws -> Place {
        if Chain.on { return try Chain.getting() }
        guard let address = LinkNetwork.parse(console.address) else { throw GarlicError.told("Your PS5 was not found on the network.") }
        let route = try LinkNetwork.route(to: address)
        guard let found = try await LinkFinder().find(only: address).first else { throw GarlicError.told("Your PS5 does not answer. Check that it is on and on the same network.") }
        guard found.hostID.lowercased() == console.host else { throw GarlicError.told("Another PS5 has this address now. Search for your PS5 again.") }
        return Place(console: found, route: route)
    }

    private static func keys(_ api: any SessionKeyMaker, _ tell: @escaping Teller) -> LinkKeySource {
        { caller, listener in
            tell(.news(.step("Waiting for GarlicSaves")))
            return try await api.sessionKeys(caller: caller, listener: listener) { message in
                tell(.news(message.hasPrefix("Place ") ? .step(message) : .detail(message)))
            }
        }
    }

    private enum Event: Sendable {
        case news(LinkNews)
        case moved(UInt64, UInt64)
    }
    private typealias Teller = @Sendable (Event) -> Void

    /// The link reports from many threads. Here everything gets into one line, in the
    /// order it happened, before the app hears of it.
    private static func following<T: Sendable>(_ report: @escaping Report, _ progress: @escaping TransferProgress = { _, _ in }, _ work: (@escaping Teller) async throws -> T) async throws -> T {
        let (events, line) = AsyncStream<Event>.makeStream()
        let reader = Task {
            for await event in events {
                switch event {
                case .news(.step(let words)): await report(words)
                case .news(.detail(let words)): await report("[PS5] " + words)
                case .news(.underway(let entry)): await report("[PS5] Saves are on their way: \(entry)")
                case .moved(let done, let total): await progress(Int64(clamping: done), Int64(clamping: total))
                }
            }
        }
        do {
            let result = try await work { line.yield($0) }
            line.finish()
            await reader.value
            return result
        } catch {
            line.finish()
            await reader.value
            throw error
        }
    }
}
