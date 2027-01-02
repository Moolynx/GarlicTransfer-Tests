import Foundation

/// What the runner needs from the app. All of it happens on the main thread, so the
/// line of work can never change in two places at once.
@MainActor public protocol WorkHost: AnyObject {
    var line: WorkLine { get }
    /// What the runner works on, in the order it was asked for. More can come at any time, and `WorkRunner.look` says so.
    var queue: [UUID] { get }
    /// Shows a new line and stores it. When it cannot be stored, it only counts with `anyway`.
    func keep(_ line: WorkLine, anyway: Bool) throws
    /// The folder of one save.
    func folder(of id: UUID) -> URL
    /// Where files may lie around while something is made from them.
    func staging() throws -> URL
    /// Asked before every step. How many jobs may run, and what speaks against a new one.
    func limits() async throws -> WorkLimits
    /// Saves from the PS5 may share a job when they came together. Nil when nothing is known.
    func group(of item: WorkItem) -> String?
    /// The game a decrypted save has to belong to, when the app knows it.
    func game(of item: WorkItem) -> String?
    /// How far a job is.
    func tell(_ id: UUID, _ step: WorkStep, _ words: String)
    /// What else is known about it, for Details.
    func tell(_ id: UUID, _ news: WorkNews)
    /// All of it came back, and is being looked at now.
    func cameBack(_ id: UUID)
    /// Something for the log.
    /// - Parameter id: the save it is about, if it is about one.
    func note(_ words: String, about id: UUID?)
    /// These have a result now and leave the queue. Decrypted saves are there as folders, too, which the host may take.
    func finished(_ ids: Set<UUID>, folders: [UUID: URL]) async
    /// Nothing more is tried with these, so they leave the queue. The others go on.
    func gaveUp(_ ids: Set<UUID>, _ error: any Error)
    /// A job is over, one way or another.
    func ended(_ id: UUID)
    /// Something went wrong.
    /// - Returns: whether GarlicSaves still knows the sign-in.
    func failed(_ error: any Error) async -> Bool
}

extension WorkHost {
    public func tell(_ id: UUID, _ news: WorkNews) {}
    public func cameBack(_ id: UUID) {}
}

public struct WorkLimits: Sendable {
    public let jobs: Int
    /// Why nothing new can be sent. What is at GarlicSaves already goes on.
    public let obstacle: String?
    /// Something else comes first. What runs is brought to an end, and the rest stays in the queue.
    public let pause: Bool
    public init(jobs: Int, obstacle: String? = nil, pause: Bool = false) {
        self.jobs = jobs
        self.obstacle = obstacle
        self.pause = pause
    }
}

/// Works through the queue, whatever its saves wait for: sends them, follows
/// the jobs, and turns what comes back into results.
@MainActor public final class WorkRunner {
    private enum Event: Sendable {
        case accepted(UUID)
        case arrived(UUID, URL)
        case notAccepted(UUID, any Error)
        case broke(UUID, any Error)
        /// Somebody called `look`.
        case called
    }

    private let garlic: GarlicSaves
    private unowned let host: any WorkHost
    private let calls: AsyncStream<Void>, call: AsyncStream<Void>.Continuation

    /// Something that would go wrong with every save. What runs is brought to an end, and nothing new begins.
    private var stop: (any Error)?
    private var failures = 0
    /// GarlicSaves asked for less at the same time.
    private var slow = false
    private var rest: TimeInterval = 0

    public init(_ garlic: GarlicSaves, host: any WorkHost) {
        self.garlic = garlic
        self.host = host
        (calls, call) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    /// The queue is longer now, or something else changed that it should look at.
    public func look() { call.yield() }
    private var open: [WorkItem] { host.queue.compactMap { host.line[$0] }.filter(\.isOpen) }

    /// Ends when the queue is empty, or when it has to pause. It throws what would go wrong with every save.
    public func run() async throws {
        try await withThrowingTaskGroup(of: Event.self) { group in
            // The one that waits for a call would wait for ever.
            defer { group.cancelAll() }
            var busy = Set<UUID>(), sending: UUID?, listens = false
            func watch(_ id: UUID, _ job: Job) {
                busy.insert(id)
                group.addTask { [self] in await follow(id, job) }
            }
            while true {
                try Task.checkCancellation()
                if stop == nil {
                    let limits = try await host.limits(), most = slow ? 1 : max(1, limits.jobs)
                    // Nobody knows whether this one arrived. Another one could be the same once more.
                    let unclear = open.contains { $0.state == .sending && ($0.leader ?? $0.id) != sending }
                    while !limits.pause, let step = host.line.next(host.queue, busy: busy, sending: sending != nil, most: most, maySend: limits.obstacle == nil && !unclear && rest == 0) {
                        switch step {
                        case .follow(let id, let job): watch(id, job)
                        case .send(let id):
                            sending = id
                            group.addTask { [self] in
                                do {
                                    try await send(id)
                                    return .accepted(id)
                                } catch { return .notAccepted(id, error) }
                            }
                        }
                    }
                    if busy.isEmpty, sending == nil {
                        if limits.pause { return }
                        if rest > 0 {
                            if let next = open.first(where: { $0.state == .waiting }) { host.tell(next.id, WorkStep(.waiting), "GarlicSaves asked for a short break") }
                            try await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
                            rest = 0
                            continue
                        }
                        let left = open
                        if left.contains(where: { $0.state == .sending }) { throw GarlicError.unclear("the app was closed while it was on its way") }
                        if left.contains(where: { $0.state == .waiting }), let obstacle = limits.obstacle { throw GarlicError.told(obstacle) }
                        return
                    }
                } else if busy.isEmpty, sending == nil, let stop { throw stop }

                if !listens {
                    listens = true
                    group.addTask { [calls] in
                        for await _ in calls { break }
                        return .called
                    }
                }
                guard let event = try await group.next() else { return }
                try Task.checkCancellation()
                switch event {
                case .called: listens = false
                case .accepted(let id):
                    sending = nil
                    if let job = host.line[id]?.job { watch(id, job) }
                case .arrived(let id, let file):
                    host.cameBack(id)
                    do { try await finish(id, file) } catch { tell(id, error); try await broke(id, error) }
                    busy.remove(id)
                    host.ended(id)
                case .notAccepted(let id, let error):
                    sending = nil
                    tell(id, error)
                    host.ended(id)
                    let kind = host.line[id]?.operation
                    try await refused(id, error, beside: busy.contains { host.line[$0]?.operation != kind })
                case .broke(let id, let error):
                    busy.remove(id)
                    tell(id, error)
                    host.ended(id)
                    try await broke(id, error)
                }
            }
        }
    }

    // MARK: Sending

    private struct Parcel: Sendable {
        let file: URL
        var others: [UUID] = []
        var images: [UUID: SaveFolder.Image] = [:]
    }

    private func input(_ item: WorkItem) -> URL { host.folder(of: item.id).appendingPathComponent(item.input) }

    private func send(_ id: UUID) async throws {
        guard let item = host.line[id], item.state == .waiting else { throw GarlicError.told("This save is no longer in the queue.") }
        let staging = try host.staging()
        defer { try? FileManager.default.removeItem(at: staging) }
        host.tell(id, WorkStep(.preparing), "Preparing…")
        let parcel = try await parcel(item, staging: staging)
        try Task.checkCancellation()

        var line = host.line
        line.send(id, with: parcel.others, images: parcel.images)
        try host.keep(line, anyway: false)
        if !parcel.others.isEmpty { host.note("Uploading \(parcel.others.count + 1) saves together", about: id) }
        let job: Job
        do {
            do { job = try await submit(id, item, parcel.file) } catch let error where parcel.others.isEmpty && Self.isTooLarge(error) && item.operation != .encrypt {
                // GarlicSaves has other limits for archives than for the save itself.
                let zip = staging.appendingPathComponent("save.zip"), file = parcel.file
                host.note("GarlicSaves did not take the save as it is. Uploading it as a ZIP", about: id)
                try await aside { try ZipArchive.pack([ZipArchive.Item(file.lastPathComponent, file)], to: zip) }
                job = try await submit(id, item, zip)
            } catch let error where parcel.others.isEmpty && item.operation == .encrypt && Self.isRefusal(error) && (try? ZipArchive(parcel.file).isCompressed) == true {
                host.note("GarlicSaves did not take the compressed save. Uploading it without compression", about: id)
                job = try await submit(id, item, try await loosen(parcel.file, staging))
            }
        } catch {
            // As long as GarlicSaves has no job, the saves go back in line.
            if Self.isUnclear(error) { throw error }
            var line = host.line
            let apart = !parcel.others.isEmpty && Self.isRefusal(error)
            line.putBack(id, alone: apart)
            try host.keep(line, anyway: true)
            throw apart ? Apart() : error
        }
        line = host.line
        line.accept(id, job)
        try host.keep(line, anyway: true)
        host.note("GarlicSaves accepted \(parcel.others.isEmpty ? "a save" : "\(parcel.others.count + 1) saves") to \(item.operation.rawValue)", about: id)
    }

    private func submit(_ id: UUID, _ item: WorkItem, _ file: URL) async throws -> Job {
        try await garlic.send(file, for: item.operation, account: item.account, news: { [weak self] words in await self?.host.note(words, about: id) }, tell: { [weak self] news in await self?.host.tell(id, news) }, progress: { [weak self] done, total in
            await self?.host.tell(id, WorkStep(.uploading, done: done, total: total), "")
        })
    }

    /// Puts a save, and the small ones that can go with it, into the file GarlicSaves gets.
    private func parcel(_ item: WorkItem, staging: URL) async throws -> Parcel {
        let file = input(item)
        let mates = open.filter { $0.operation == item.operation && $0.state == .waiting && !$0.alone && $0.id != item.id }
        guard item.operation != .encrypt else {
            let own = [item] + mates.filter { $0.loose != true && $0.game == nil && $0.account.lowercased() == item.account.lowercased() }
            if !item.alone, item.loose != true, item.game == nil, own.count > 1 {
                let zip = staging.appendingPathComponent("saves.zip"), archives = own.map { (id: $0.id, file: input($0)) }
                let images = try await aside { try SaveFolder.packTogether(archives, staging: staging, to: zip) }
                if images.count > 1 { return Parcel(file: zip, others: images.keys.filter { $0 != item.id }, images: images) }
            }
            try await aside { try SaveFolder.checkRoom(in: file) }
            if item.loose == true, try ZipArchive(file).isCompressed { return Parcel(file: try await loosen(file, staging)) }
            return Parcel(file: file)
        }
        guard !item.alone, let group = group(item) else { return Parcel(file: file) }
        let candidates = ([item] + mates).compactMap { other -> (Together.Candidate, URL)? in
            let file = input(other)
            guard self.group(other) == group, let size = try? Disk.size(of: file) else { return nil }
            return (Together.Candidate(id: other.id, group: group, name: other.input, size: size), file)
        }
        let ids = Together.pick(item.id, from: candidates.map(\.0))
        guard ids.count > 1 else { return Parcel(file: file) }
        let zip = staging.appendingPathComponent("saves.zip"), items = candidates.filter { ids.contains($0.0.id) }.map { ZipArchive.Item($0.0.name, $0.1) }
        try await aside { try ZipArchive.pack(items, to: zip) }
        return Parcel(file: zip, others: ids.filter { $0 != item.id })
    }

    private func loosen(_ archive: URL, _ staging: URL) async throws -> URL {
        let plain = staging.appendingPathComponent("plain/save.zip")
        try await aside {
            try Disk.makeFolder(plain.deletingLastPathComponent())
            try ZipArchive.loosen(archive, staging: staging.appendingPathComponent("loose"), to: plain)
        }
        return plain
    }

    private func group(_ item: WorkItem) -> String? { item.operation == .resign ? item.account.lowercased() : host.group(of: item) }

    // MARK: Following

    private func follow(_ id: UUID, _ job: Job) async -> Event {
        do {
            let file = try host.staging().appendingPathComponent("result.zip")
            do {
                try await garlic.follow(job, bytes: size(of: id), to: file) { [weak self] news in await self?.told(id, news) }
                return .arrived(id, file)
            } catch {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                throw error
            }
        } catch { return .broke(id, error) }
    }

    /// The most that goes one way, for how long this may take.
    private func size(of id: UUID) -> Int64 {
        guard let item = host.line[id] else { return 0 }
        return host.line.companions(of: item).reduce(0) { $0 + max(Int64((try? Disk.size(of: input($1))) ?? 0), Int64($1.image?.size ?? 0)) }
    }

    private func told(_ id: UUID, _ news: JobNews) {
        switch news {
        case .waiting(let place?, let count):
            host.tell(id, .place(place, of: count))
            host.tell(id, WorkStep(.waiting), "Place \(place)\(count.map { " of \($0)" } ?? "") in the queue")
        case .waiting: host.tell(id, WorkStep(.waiting), "In the queue")
        case .working: host.tell(id, WorkStep(.processing), "Processing…")
        case .arriving(let done, let total): host.tell(id, WorkStep(.downloading, done: done, total: total), "")
        case .said(let words): host.note(words, about: id)
        case .again(let seconds): host.note("The connection broke. Trying again in \(seconds) seconds.", about: id)
        }
    }

    // MARK: Results

    private func finish(_ id: UUID, _ file: URL) async throws {
        let staging = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: staging) }
        guard let first = host.line[id] else { return }
        let items = host.line.companions(of: first), operation = first.operation
        let wanted = items.map { WorkResult.Wanted(id: $0.id, name: $0.image?.name ?? $0.input, size: $0.image?.size ?? (operation == .resign ? try? Disk.size(of: input($0)) : nil), game: host.game(of: $0)) }
        let results = try await aside { try WorkResult.read(file, operation, wanted, staging: staging) }
        try Task.checkCancellation()

        // The files first. A save without its result would be worse than a file nobody needs.
        var line = host.line
        for result in results {
            let output = try result.move(to: host.folder(of: result.id))
            line.finish(result.id, output: output, owner: result.owner, game: result.game)
        }
        try host.keep(line, anyway: false)
        for item in items where !(line[item.id]?.output == item.input) { try? FileManager.default.removeItem(at: input(item)) }
        failures = 0
        await host.finished(Set(items.map(\.id)), folders: Dictionary(uniqueKeysWithValues: results.compactMap { result in result.folder.map { (result.id, $0) } }))
    }

    // MARK: Trouble

    /// Why a job stopped, unless somebody stopped it.
    private func tell(_ id: UUID, _ error: any Error) {
        switch error {
        case is CancellationError, is Apart: return
        case GarlicError.notSent(let why): host.tell(id, .stopped(why))
        case GarlicError.unclear(let what): host.tell(id, .stopped("It is unknown whether GarlicSaves has it: " + what))
        case GarlicError.slowDown(let seconds): host.tell(id, .stopped("GarlicSaves asked for a pause of \(Int(seconds.rounded(.up))) seconds"))
        default: host.tell(id, .stopped(error.localizedDescription))
        }
    }

    /// Saves that shared a job were refused. One of them may be the reason, so they go one at a time now.
    private struct Apart: Error {}

    /// Nobody knows whether GarlicSaves has it.
    private static func isUnclear(_ error: any Error) -> Bool {
        if case .unclear? = error as? GarlicError { return true }
        return false
    }

    /// It is about this save, and another one may work.
    static func isRefusal(_ error: any Error) -> Bool {
        if error is SaveTooFull { return true }
        switch error as? GarlicError {
        case .told: return true
        case .answered(let status, let words)?, .turnedAway(let status, let words)?:
            return (400..<500).contains(status) && ![401, 403, 408, 429].contains(status) && !GarlicQueue.isDailyLimit(words) && !GarlicQueue.isClosed(words)
        default: return false
        }
    }

    static func isTooLarge(_ error: any Error) -> Bool {
        switch error as? GarlicError {
        case .answered(let status, let words)?, .turnedAway(let status, let words)?: return status == 413 || words.lowercased().contains("too large") || PlainProblem.largest(words) != nil
        default: return false
        }
    }

    /// - Parameter beside: another kind of job is running.
    private func refused(_ id: UUID, _ error: any Error, beside: Bool) async throws {
        if error is CancellationError { throw error }
        if error is Apart {
            host.note("GarlicSaves did not take saves that were uploaded together. Uploading them one at a time", about: nil)
            return
        }
        _ = await host.failed(error)
        if case .slowDown(let seconds)? = error as? GarlicError, seconds <= 120, !slow {
            slow = true
            rest = seconds
        } else if Self.isRefusal(error), beside, !slow {
            // It may only work on one kind of job at a time. Nothing was counted, so this one is next when it is alone.
            slow = true
            host.note("GarlicSaves did not take another kind of job beside the first. One after the other from now on: " + error.localizedDescription, about: id)
        } else if Self.isRefusal(error) {
            var line = host.line
            line.fail(id, because: error.localizedDescription)
            try host.keep(line, anyway: true)
            host.note("A save was refused: " + error.localizedDescription, about: id)
            host.gaveUp([id], error)
        } else { stop = stop ?? error }
    }

    private func broke(_ id: UUID, _ error: any Error) async throws {
        if error is CancellationError { throw error }
        let known = await host.failed(error)
        var line = host.line
        let all = line.companions(of: id)
        switch error as? GarlicError {
        case .failed(let words):
            line.fail(id, because: words)
            failures += 1
        case .answered(let status, _) where status == 404 || status == 410 || (status == 403 && known):
            line.lose(id)
            failures += 1
        case .told:
            // GarlicSaves still has the result, so a newer version of this app may understand it.
            host.gaveUp(all, error)
            return
        default:
            stop = stop ?? error
            return
        }
        try host.keep(line, anyway: true)
        host.note("GarlicSaves could not process a save: " + error.localizedDescription, about: id)
        host.gaveUp(all, error)
        // Once can be the save. Twice in a row is probably not.
        if failures > 1 { stop = stop ?? error }
    }
}

/// What GarlicSaves sent back, sorted by the saves it belongs to.
struct WorkResult: Sendable {
    struct Wanted: Sendable {
        let id: UUID
        /// The name of the encrypted file.
        let name: String
        let size: Int?
        let game: String?
    }

    let id: UUID
    /// The archive of a decrypted save, or the encrypted file itself.
    let file: URL
    let name: String
    var folder: URL?
    var owner: String?
    var game: String?

    /// Puts the result next to what it was made from.
    func move(to home: URL) throws -> String {
        let place = home.appendingPathComponent("result", isDirectory: true)
        try? FileManager.default.removeItem(at: place)
        try Disk.makeFolder(place)
        let target = place.appendingPathComponent(name)
        try FileManager.default.moveItem(at: file, to: target)
        try? FileManager.default.setAttributes(Disk.unlockedOnce, ofItemAtPath: target.path)
        return "result/" + name
    }

    static let archive = "save.zip"

    static func read(_ file: URL, _ operation: Operation, _ wanted: [Wanted], staging: URL) throws -> [WorkResult] {
        let place = staging.appendingPathComponent("unpacked", isDirectory: true)
        guard operation != .decrypt else { return try folders(file, wanted, staging: staging, place: place) }
        if wanted.count == 1, let one = wanted.first {
            let image = try PS5Image.unpack(file, to: place)
            return [WorkResult(id: one.id, file: image.file, name: image.name)]
        }
        let zip = try ZipArchive(file)
        try Together.check(zip.files.map(\.name), for: wanted.map(\.name))
        try zip.unpack(to: place)
        return try wanted.map {
            let image = place.appendingPathComponent($0.name)
            guard PS5Image.isImage(image), try $0.size == nil || Disk.size(of: image) == $0.size else { throw GarlicError.told("GarlicSaves sent back something that is not a PS5 save. Your saves are unchanged.") }
            return WorkResult(id: $0.id, file: image, name: $0.name)
        }
    }

    private static func folders(_ file: URL, _ wanted: [Wanted], staging: URL, place: URL) throws -> [WorkResult] {
        func result(_ save: SaveFolder, _ wanted: Wanted, _ file: URL) throws -> WorkResult {
            let facts = try save.sfo()
            if let game = wanted.game, facts.game != game { throw GarlicError.told("GarlicSaves sent back a save of another game. Your saves are unchanged.") }
            return WorkResult(id: wanted.id, file: file, name: archive, folder: save.url, owner: facts.account, game: facts.game)
        }
        if wanted.count == 1, let one = wanted.first {
            let save = try SaveFolder.unpack(file, to: place)
            if save.url.standardizedFileURL == place.standardizedFileURL { return [try result(save, one, file)] }
            // The archive is compared with the folder later, so both have to begin at the same place.
            let packed = staging.appendingPathComponent("one.zip"), base = place.standardizedFileURL.path + "/", home = save.url.standardizedFileURL.path
            try save.pack(to: packed, dates: dates(file, below: home.hasPrefix(base) ? home.dropFirst(base.count) + "/" : ""))
            return [try result(save, one, packed)]
        }
        try ZipArchive(file).unpack(to: place)
        let saves = try SaveFolder.all(in: place)
        guard saves.allSatisfy({ $0.url.deletingLastPathComponent().standardizedFileURL == place.standardizedFileURL }) else { throw GarlicError.told("GarlicSaves returned other saves than it received. Your saves are unchanged.") }
        try Together.check(saves.map(\.url.lastPathComponent), for: wanted.map(\.name))
        return try wanted.enumerated().map { index, one in
            let save = SaveFolder(url: place.appendingPathComponent(one.name, isDirectory: true)), packed = staging.appendingPathComponent("save-\(index).zip")
            try save.pack(to: packed, dates: dates(file, below: one.name + "/"))
            return try result(save, one, packed)
        }
    }

    /// Packing again must not lose when the files were saved.
    private static func dates(_ archive: URL, below home: String) -> [String: Date] {
        Dictionary(SaveDates.written(in: archive).compactMap { path, date in path.hasPrefix(home) ? (String(path.dropFirst(home.count)), date) : nil }, uniquingKeysWith: { first, _ in first })
    }
}
