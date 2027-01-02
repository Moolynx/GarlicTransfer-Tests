import SwiftUI
import Network
import GarlicCore

/// A backup on its way to the cloud, or back. There is one at a time.
struct CloudJob: Codable, Equatable {
    enum Kind: String, Codable { case backUp, bring }
    enum Phase: String, Codable { case preparing, moving, checking, done, failed }
    let id: UUID
    let kind: Kind
    let game: String
    /// "With your edits, 4 saves"
    var about: String
    var total: Int64
    var phase = Phase.preparing
    var trouble: String?
    /// What GarlicSaves calls the backup.
    var backup: String?
    /// The version that is backed up, and whether the edits go along.
    var version: String?
    var edits = false
    /// The backup that comes back.
    var source: CloudBackup?
    /// Somebody agreed to mobile data.
    var mobile = false

    var isOver: Bool { phase == .done || phase == .failed }
}

/// The backups of whole games on GarlicSaves, and the one that is on its way.
@MainActor final class CloudStore: ObservableObject {
    struct Line: Equatable {
        var done: Int64 = 0
        var speed: Double?
        var left: Int?
    }
    /// A backup that was made, for the list of finished work.
    struct Made: Codable, Identifiable {
        let id: UUID
        let game: String
        let date: Date
        let bytes: Int64
        /// The version it was made of.
        let version: String
        let edits: Bool
        let backup: String
    }
    /// What has to be known when the app starts again in the middle.
    private struct Ticket: Codable {
        var job: CloudJob
        var places: [URL] = []
        var arrived: Set<Int> = []
    }

    /// GarlicSaves lets this account keep backups. Without that, nothing of it shows.
    @Published private(set) var allowed = false { didSet { if allowed != oldValue { model?.objectWillChange.send() } } }
    /// Nil until somebody looked.
    @Published private(set) var backups: [CloudBackup]?
    /// How full the cloud was when GarlicSaves was last asked.
    @Published private(set) var space: CloudSpace?
    /// GarlicSaves said whether this account may keep backups.
    @Published private(set) var known = false
    private var lookedAt: Date?
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    @Published private(set) var job: CloudJob?
    @Published private(set) var line = Line()
    /// The app has to stay open until it is done.
    @Published private(set) var alone = false { didSet { if alone != oldValue { model?.updateScreenLock() } } }
    @Published private(set) var made: [Made] = []

    private weak var model: Model?
    private let mover = CloudMover()
    private var ticket: Ticket?
    /// Bytes of the parts that are on their way.
    private var moving: [Int: Int64] = [:]
    private var tries: [Int: Int] = [:]
    private var speed = TransferSpeed()
    private var shown = 0.0
    private var task: Task<Void, Never>?
    private var listing: Task<Void, Never>?
    private var resuming = false
    /// The last step runs.
    private var closing = false

    private static let most = 3
    private static let allowedKey = "cloudAllowedFor", askedKey = "cloudAsked", spaceKey = "cloudSpace"
    private var ticketFile: URL? { model?.home.appendingPathComponent("cloud.json") }
    private var madeFile: URL? { model?.home.appendingPathComponent("cloud-made.json") }
    private static func folder(_ job: UUID, _ home: URL) -> URL { home.appendingPathComponent("Cloud", isDirectory: true).appendingPathComponent(job.uuidString, isDirectory: true) }
    /// The parts that still have to go, or what has come back. Nobody else may tidy it away.
    var folder: URL? { job.flatMap { job in job.isOver ? nil : model.map { Self.folder(job.id, $0.home) } } }
    var isBusy: Bool { job.map { !$0.isOver } ?? false }

    // MARK: Opening the app

    static func used(_ home: URL) -> URL? {
        (try? JSONDecoder().decode(Ticket.self, from: Data(contentsOf: home.appendingPathComponent("cloud.json")))).map { folder($0.job.id, home) }
    }
    func open(_ model: Model) {
        self.model = model
        allowed = model.signIn.map { UserDefaults.standard.string(forKey: Self.allowedKey) == $0.installation } ?? false
        known = model.signIn.map { [$0.installation, "not " + $0.installation].contains(UserDefaults.standard.string(forKey: Self.allowedKey) ?? "") } ?? false
        space = allowed ? UserDefaults.standard.data(forKey: Self.spaceKey).flatMap { try? JSONDecoder().decode(CloudSpace.self, from: $0) } : nil
        made = madeFile.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([Made].self, from: $0) } ?? []
        mover.landing = { [weak self] job in self?.landing(job) }
        mover.sent = { [weak self] job, part, bytes in self?.sent(job, part, bytes) }
        mover.received = { [weak self] job, bytes in self?.received(job, bytes) }
        mover.partOver = { [weak self] job, part, ending in self?.partOver(job, part, ending) }
        mover.fileOver = { [weak self] job, ending in self?.fileOver(job, ending) }
        guard let old = ticketFile.flatMap({ try? Data(contentsOf: $0) }).flatMap({ try? JSONDecoder().decode(Ticket.self, from: $0) }) else { return }
        guard old.job.phase == .moving || old.job.phase == .checking else {
            // The app was closed before anything was on its way.
            if let id = old.job.backup { Task { try? await model.garlic.deleteCloud(id) } }
            return forget()
        }
        ticket = old
        job = old.job
        line.done = arrivedBytes
        mover.listen()
        Task { await goOn() }
    }
    /// iPadOS woke the app because something arrived.
    func woke() async {
        mover.listen()
        // There are about 30 seconds.
        for _ in 0..<50 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if mover.told, job?.phase != .checking { return }
        }
    }

    // MARK: Who may

    /// Asks once a day whether this account may keep backups, and right away when its plan changed.
    func checkAccess(again: Bool = false) async {
        guard let model, let signIn = model.signIn, !model.signInRefused else { if allowed { allowed = false }; return }
        let known = UserDefaults.standard.string(forKey: Self.allowedKey), asked = UserDefaults.standard.object(forKey: Self.askedKey) as? Date
        allowed = known == signIn.installation
        if !again, allowed || known == "not " + signIn.installation, let asked, abs(asked.timeIntervalSinceNow) < 86_400 { return }
        await look(for: signIn)
    }
    /// How full the cloud is, for the pages that show it.
    func checkSpace(age: TimeInterval) async {
        guard let model, let signIn = model.signIn, !model.signInRefused, allowed || !known, listing == nil else { return }
        if let lookedAt, abs(lookedAt.timeIntervalSinceNow) < age { return }
        await look(for: signIn)
    }
    private func look(for signIn: SignIn) async {
        guard let model else { return }
        do {
            let shelf = try await model.garlic.cloudShelf()
            if model.signIn == signIn { keep(shelf) }
        } catch {}
    }
    private func keep(_ shelf: CloudShelf?) {
        guard let signIn = model?.signIn else { return }
        UserDefaults.standard.set((shelf == nil ? "not " : "") + signIn.installation, forKey: Self.allowedKey)
        UserDefaults.standard.set(Date(), forKey: Self.askedKey)
        lookedAt = Date()
        known = true
        allowed = shelf != nil
        backups = shelf?.backups
        space = shelf.map { CloudSpace(count: $0.count, used: $0.used) }
        UserDefaults.standard.set(space.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.spaceKey)
    }
    /// Another account signed in, or nobody any more.
    func changedAccount() { allowed = false; known = false; backups = nil; space = nil; lookedAt = nil; problem = nil }

    // MARK: The list

    func refresh() {
        guard listing == nil, let model, model.signedIn else { return }
        loading = true
        problem = nil
        listing = Task {
            do {
                let shelf = try await model.garlic.cloudShelf()
                keep(shelf)
                if shelf == nil { problem = "GarlicSaves does not keep backups for this account." }
            } catch { problem = error.localizedDescription }
            loading = false
            listing = nil
        }
    }
    func delete(_ backup: CloudBackup) {
        guard let model else { return }
        problem = nil
        Task {
            do {
                try await model.garlic.deleteCloud(backup.id)
                backups?.removeAll { $0.id == backup.id }
                lookedAt = nil
                space = space.map { CloudSpace(count: max(0, $0.count - 1), used: max(0, $0.used - backup.bytes)) }
                made.removeAll { $0.backup == backup.id }
                keepMade()
                model.log("Cloud", "Deleted a backup", GameTitles.name(backup.game) + ", " + model.size(backup.bytes))
            } catch {
                problem = "The backup is still there. " + error.localizedDescription
                model.log("Cloud", "A backup could not be deleted. " + error.localizedDescription, problem: true)
            }
        }
    }
    /// This version is in the cloud as it is now.
    func has(_ version: GameVersion, edits: Bool) -> Bool {
        let latest = version.entries.compactMap(\.edited).max() ?? .distantPast
        return made.contains { one in one.version == version.id && one.edits == edits && (!edits || one.date > latest) && backups?.contains { $0.id == one.backup } != false }
    }

    // MARK: One job

    private func begin(_ next: CloudJob, _ work: @escaping @MainActor () async throws -> Void) {
        guard !isBusy, let model else { return }
        forget()
        job = next
        line = Line()
        speed = TransferSpeed()
        (moving, tries) = ([:], [:])
        mover.start()
        ticket = Ticket(job: next)
        write()
        if model.switches.notify { FinishedNotice.requestPermission() }
        task = Task {
            do { try await work() } catch is CancellationError {} catch { if !Task.isCancelled { fail(error.localizedDescription) } }
        }
    }
    private func change(_ phase: CloudJob.Phase) {
        job?.phase = phase
        write()
    }
    private func write() {
        guard let job, var next = ticket, let file = ticketFile else { return }
        next.job = job
        ticket = next
        try? JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    /// Takes away everything that is kept for the job.
    private func forget() {
        if let file = ticketFile { try? FileManager.default.removeItem(at: file) }
        if let id = ticket?.job.id, let home = model?.home { TempFiles.remove([Self.folder(id, home)]) }
        ticket = nil
        alone = false
    }
    private func fail(_ words: String) {
        guard let model, var over = job, !over.isOver else { return }
        mover.stop()
        if over.kind == .backUp, let id = over.backup { Task { try? await model.garlic.deleteCloud(id) } }
        forget()
        over.phase = .failed
        over.backup = nil
        over.trouble = words
        job = over
        model.log("Cloud", (over.kind == .backUp ? "The backup did not work. " : "The import did not work. ") + words, problem: true)
        model.notify(over.kind == .backUp ? "Cloud Backup Stopped" : "Import from Cloud Stopped", "Open GarlicTransfer to see why.")
    }
    private func succeed() {
        guard let model, let over = job else { return }
        forget()
        job?.phase = .done
        line = Line(done: over.total)
        model.log("Cloud", over.kind == .backUp ? "Backed up to cloud" : "Imported from cloud", GameTitles.name(over.game) + ", " + model.size(over.total))
        model.notify(over.kind == .backUp ? "Backed Up to Cloud" : "Imported from Cloud", over.kind == .backUp ? "Your backup is on GarlicSaves." : "Your saves are on this \(Here.device).")
    }
    /// Ends the job. Nothing unfinished stays anywhere.
    func stop() {
        guard let model, let over = job, !over.isOver else { return }
        task?.cancel()
        mover.stop()
        if over.phase == .preparing, encrypting { model.stop(encrypting: edits) }
        if over.kind == .backUp, let id = over.backup { Task { try? await model.garlic.deleteCloud(id) } }
        forget()
        job = nil
        model.log("Cloud", over.kind == .backUp ? "Stopped a backup" : "Stopped an import", GameTitles.name(over.game))
    }
    func dismiss() { if job?.isOver == true { job = nil } }
    func again() {
        guard let old = job, old.phase == .failed else { return }
        job = nil
        if let source = old.source { bring(source, mobile: old.mobile) } else if let version = old.version { backUp(old.game, version, edits: old.edits, mobile: old.mobile) }
    }

    // MARK: Back up

    /// The edited saves that are encrypted for the backup right now.
    private var edits: Set<UUID> = []
    var encrypting: Bool { !edits.isEmpty }

    private func version(_ game: String, _ id: String) -> (game: GameEntries, version: GameVersion)? {
        guard let entries = model?.gameEntries().first(where: { $0.id == game }), let version = entries.versions.first(where: { $0.id == id }) else { return nil }
        return (entries, version)
    }
    func backUp(_ game: String, _ id: String, edits: Bool, mobile: Bool) {
        guard let (entries, version) = version(game, id), let model else { return }
        let set = model.sendSet(entries, version, back: []), count = edits ? set.parts.count : model.originals(version).count
        let content = edits ? model.cloudContent(version) : .original
        let next = CloudJob(id: UUID(), kind: .backUp, game: game, about: Self.words(content, count), total: edits ? set.bytes : model.originals(version).reduce(0) { $0 + Int64(clamping: $1.size) }, version: id, edits: edits, mobile: mobile)
        begin(next) { [self] in try await prepare(next, content) }
    }
    /// "With your edits, 4 saves"
    static func words(_ content: CloudBackup.Content?, _ saves: Int?) -> String {
        let count = saves.map { $0 == 1 ? ", 1 save" : ", \($0) saves" } ?? ""
        switch content {
        case .original: return "Original from PS5" + count
        case .edited: return "With your edits" + count
        case .shared: return "Shared save" + (saves.map { $0 == 1 ? "" : ", \($0) parts" } ?? "")
        case nil: return "Made with another app"
        }
    }

    private func prepare(_ next: CloudJob, _ content: CloudBackup.Content) async throws {
        guard let model, let id = next.version else { return }
        if next.edits { try await encrypt(next.game, id) }
        guard let (entries, version) = version(next.game, id) else { throw GarlicError.told("These saves are not on this \(Here.device) any more.") }
        let (files, account) = try model.cloudFiles(entries, version, edits: next.edits)
        let head = try CloudFile.head(files, game: next.game, account: account), size = try CloudFile.size(head)
        if let trouble = model.roomProblem(size) { throw GarlicError.told(trouble) }
        job?.total = size
        let folder = Self.folder(next.id, model.home), urls = files.map(\.file)
        // Reading several gigabytes takes a moment longer than iPadOS gives a sleeping app by itself.
        let time = UIApplication.shared.beginBackgroundTask(withName: "Cloud")
        defer { UIApplication.shared.endBackgroundTask(time) }
        _ = try await aside(.userInitiated) { try CloudFile.write(head, urls, into: folder) }
        try Task.checkCancellation()
        let plan = try await model.garlic.startCloud(CloudBackup.name(next.game, content, files.count), game: next.game, size: size)
        if Task.isCancelled {
            let garlic = model.garlic
            Task.detached { try? await garlic.deleteCloud(plan.id) }
            return
        }
        job?.backup = plan.id
        ticket?.places = plan.places
        change(.moving)
        for part in plan.places.indices { send(part) }
        model.log("Cloud", "Backing up", GameTitles.name(next.game) + ", " + model.size(size))
    }
    /// Edits go along as they are now, so they are encrypted first.
    private func encrypt(_ game: String, _ id: String) async throws {
        guard let model, let (entries, version) = version(game, id) else { return }
        var owners: [UUID: String] = [:]
        for save in model.sendSet(entries, version, back: []).toEncrypt {
            guard let account = model.originalAccount(of: [save]) else { throw GarlicError.told("The account of these saves is unknown. Encrypt them first, then back them up.") }
            owners[save] = account
        }
        guard !owners.isEmpty else { return }
        guard model.signedIn else { throw GarlicError.told("Sign in to GarlicSaves first.") }
        // Somebody else may be making them already.
        while owners.keys.contains(where: model.isLocked) { try await Task.sleep(nanoseconds: 300_000_000) }
        edits = Set(owners.keys)
        defer { edits = [] }
        var over = false, trouble: (any Error)?
        let work = model.encrypt(owners, start: true)
        Task { trouble = await work?.value; over = true }
        while !over { try await Task.sleep(nanoseconds: 300_000_000) }
        if let trouble { throw trouble }
        model.dismissFinishedWork()
        guard let (now, fresh) = self.version(game, id), model.sendSet(now, fresh, back: []).toEncrypt.isEmpty else { throw GarlicError.told("Your edits were not encrypted.") }
    }

    /// iPadOS does not carry it, so the app has to stay open.
    private func myself() {
        guard !alone else { return }
        alone = true
        model?.log("Cloud", "\(Here.system) does not do this in the background, so the app does it while it is open")
    }
    private func send(_ part: Int) {
        guard let ticket, let folder, ticket.places.indices.contains(part) else { return }
        mover.send(part, of: ticket.job.id, folder.appendingPathComponent(CloudFile.partName(part)), to: ticket.places[part], mobile: ticket.job.mobile)
    }
    private func length(_ part: Int) -> Int64 { max(0, min(Int64(CloudFile.part), (job?.total ?? 0) - Int64(part) * Int64(CloudFile.part))) }
    private var arrivedBytes: Int64 { ticket?.arrived.reduce(0) { $0 + length($1) } ?? 0 }

    private func moved(_ done: Int64) {
        let now = ProcessInfo.processInfo.systemUptime, total = job?.total ?? 0
        guard done >= line.done, now - shown > 0.3 || done >= total else { return }
        shown = now
        speed.add(bytes: done, at: now)
        line = Line(done: done, speed: speed.bytesPerSecond, left: speed.secondsRemaining(total: total))
    }
    private func sent(_ owner: UUID, _ part: Int, _ bytes: Int64) {
        guard let job, job.id == owner, job.phase == .moving else { return }
        moving[part] = min(length(part), bytes)
        moved(arrivedBytes + moving.values.reduce(0, +))
    }
    private func partOver(_ owner: UUID, _ part: Int, _ ending: CloudMover.Ending) {
        guard let job, job.id == owner, job.phase == .moving, let known = ticket, !known.arrived.contains(part) else { return }
        moving[part] = nil
        guard ending.good else {
            // It goes on when the app is opened again.
            if ending.ended { return }
            if ending.refused { myself(); return send(part) }
            tries[part, default: 0] += 1
            guard tries[part, default: 0] < Self.most else { return fail("A part of the backup did not arrive: \(ending.words).") }
            model?.log("Cloud", "Part \(part + 1) is sent again: \(ending.words).")
            return send(part)
        }
        ticket?.arrived.insert(part)
        write()
        if let folder { TempFiles.remove([folder.appendingPathComponent(CloudFile.partName(part))]) }
        moved(arrivedBytes + moving.values.reduce(0, +))
        if ticket?.arrived.count == known.places.count { complete() }
    }
    /// Everything is there. GarlicSaves puts it together.
    private func complete() {
        guard !closing, let model, let id = job?.backup else { return }
        change(.checking)
        closing = true
        task = Task {
            defer { closing = false }
            do {
                do { try await model.garlic.finishCloud(id) } catch {
                    // The answer may have been lost on the way.
                    guard try await model.garlic.cloudShelf()?.backups.contains(where: { $0.id == id }) == true else { throw error }
                }
                guard let over = job, over.backup == id else { return }
                made = (made + [Made(id: over.id, game: over.game, date: Date(), bytes: over.total, version: over.version ?? "", edits: over.edits, backup: id)]).suffix(40)
                keepMade()
                succeed()
                refresh()
            } catch is URLError {
                // Without a network it is tried again when the app comes back.
            } catch { if !Task.isCancelled { fail(error.localizedDescription) } }
        }
    }
    private func keepMade() { if let file = madeFile { try? JSONEncoder().encode(made).write(to: file, options: .atomic) } }

    // MARK: Bring back

    func bring(_ backup: CloudBackup, mobile: Bool) {
        let next = CloudJob(id: UUID(), kind: .bring, game: backup.game, about: Self.words(backup.content, backup.saves), total: backup.bytes, source: backup, mobile: mobile)
        begin(next) { [self] in try await fetch(next, backup) }
    }
    private func fetch(_ next: CloudJob, _ backup: CloudBackup) async throws {
        guard let model else { return }
        // The file, and the saves that come out of it.
        if let trouble = model.roomProblem(backup.bytes * 2) { throw GarlicError.told(trouble) }
        let place = try await model.garlic.cloudPlace(backup.id)
        try Disk.makeFolder(Self.folder(next.id, model.home))
        try Task.checkCancellation()
        ticket?.places = [place]
        change(.moving)
        mover.get(next.id, from: place, mobile: next.mobile)
        model.log("Cloud", "Importing a backup", GameTitles.name(next.game) + ", " + model.size(backup.bytes))
    }
    private func landing(_ owner: UUID) -> URL? { job?.id == owner ? folder?.appendingPathComponent("backup") : nil }
    private func received(_ owner: UUID, _ bytes: Int64) { if job?.id == owner, job?.phase == .moving { moved(bytes) } }
    private func fileOver(_ owner: UUID, _ ending: CloudMover.Ending) {
        guard let job, job.id == owner, job.phase == .moving else { return }
        guard ending.good else {
            if ending.ended { return }
            if ending.refused { myself(); return getAgain() }
            tries[0, default: 0] += 1
            guard tries[0, default: 0] < Self.most else { return fail("The backup could not be downloaded: \(ending.words).") }
            return getAgain()
        }
        change(.checking)
        takeIn()
    }
    /// An address only works for a while, so there is a new one.
    private func getAgain() {
        guard let model, let job, let source = job.source else { return }
        line = Line()
        speed = TransferSpeed()
        task = Task {
            do {
                let place = try await model.garlic.cloudPlace(source.id)
                guard self.job?.id == job.id, self.job?.phase == .moving else { return }
                mover.get(job.id, from: place, mobile: job.mobile)
            } catch { if !Task.isCancelled { fail(error.localizedDescription) } }
        }
    }
    private func takeIn() {
        guard !closing, let model, let job, let folder, let file = landing(job.id) else { return }
        closing = true
        task = Task {
            defer { closing = false }
            do {
                guard let head = try CloudFile.head(try Disk.start(of: file, 1_048_584))?.head else { throw GarlicError.told("The download is incomplete.") }
                let account = model.account(for: head), saves = folder.appendingPathComponent("saves", isDirectory: true)
                let found = try await aside(.userInitiated) { try CloudFile.unpack(file, game: job.game, into: saves) }
                try Task.checkCancellation()
                try model.takeIn(found, game: job.game, account: account)
                succeed()
            } catch { if !Task.isCancelled { fail(error.localizedDescription) } }
        }
    }

    // MARK: Going on

    /// Starts again whatever nobody does any more: the app was swiped away, or the network was gone.
    func goOn() async {
        guard let id = job?.id, isBusy, !resuming, job?.phase != .preparing else { return }
        resuming = true
        defer { resuming = false }
        // What iPadOS has to tell comes first.
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard let now = job, now.id == id, !now.isOver else { return }
        if now.phase == .checking {
            if now.kind == .backUp { complete() } else { takeIn() }
            return
        }
        let running = await mover.running(id)
        guard let job, job.id == id, job.phase == .moving, let ticket else { return }
        if job.kind == .bring { if !running.file { getAgain() }; return }
        for (part, bytes) in running.parts where !ticket.arrived.contains(part) { moving[part] = min(length(part), bytes) }
        line = Line(done: arrivedBytes + moving.values.reduce(0, +))
        let missing = ticket.places.indices.filter { !ticket.arrived.contains($0) && running.parts[$0] == nil }
        if missing.isEmpty, running.parts.isEmpty { return complete() }
        missing.forEach(send)
    }
}

extension Model {
    /// The copies from the PS5 a version is made of.
    func originals(_ version: GameVersion) -> [PS5File] {
        let ids = Set(version.entries.map(\.id))
        return downloads.filter { ids.contains($0.id) }
    }
    /// There is something the PS5 did not make.
    func isEdited(_ game: GameEntries, _ version: GameVersion) -> Bool { sendSet(game, version, back: []).parts.contains { $0.state != .untouched } }
    func cloudContent(_ version: GameVersion) -> CloudBackup.Content {
        version.source == .community && !version.entries.contains { $0.edited != nil } ? .shared : .edited
    }
    /// The encrypted saves for a backup, with the names they have on the PS5, and whose they are.
    func cloudFiles(_ game: GameEntries, _ version: GameVersion, edits: Bool) throws -> (files: [(name: String, file: URL)], account: String) {
        let files: [(name: String, file: URL)], accounts: Set<String>
        if edits {
            let set = sendSet(game, version, back: [])
            guard set.toEncrypt.isEmpty else { throw GarlicError.told("Some saves are not encrypted yet.") }
            files = try set.parts.map { part in
                if part.state == .untouched, let file = part.file { return (file.name, url(of: file)) }
                guard let item = part.result, let result = result(of: item) else { throw GarlicError.told("The encrypted copy of \(part.entry.title) is missing.") }
                return (part.file?.name ?? result.lastPathComponent, result)
            }
            accounts = set.accounts
        } else {
            let originals = originals(version)
            files = originals.map { ($0.name, url(of: $0)) }
            accounts = Set(originals.compactMap { file in (file.account ?? consoleUsers.first { $0.id == file.user }?.account)?.lowercased() })
        }
        guard accounts.count == 1, let account = accounts.first, AccountID.belongsToSomebody(account) else { throw GarlicError.told("The PSN account of these saves is unknown.") }
        return (files, account)
    }

    /// Every PSN account this app has seen.
    var knownAccounts: Set<String> {
        let all = downloads.compactMap(\.account) + consoleUsers.compactMap(\.account) + accounts.accounts.map(\.accountID) + items.map(\.account) + items.compactMap(\.owner)
        return Set(all.map { $0.lowercased() }.filter(AccountID.belongsToSomebody))
    }
    /// A backup only says who it belongs to in a way that has to be compared.
    /// Nil for the account of somebody the app does not know. An upload signs it for the user.
    func account(for head: CloudFile.Head) -> String? { knownAccounts.first(where: head.belongs) }
    /// Saves from the cloud become a version of their own, like a copy from the PS5.
    func takeIn(_ saves: [CloudFile.Save], game: String, account: String?) throws {
        let user = account.flatMap { account in consoleUsers.first { $0.account?.lowercased() == account } }, session = UUID(), now = Date()
        let folder = downloadsFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try Disk.makeFolder(folder)
        do {
            let files = try saves.map { save -> PS5File in
                let file = PS5File(id: UUID(), name: save.name, game: game, user: user?.id ?? "", userName: user?.name ?? "Cloud", account: account, console: "", session: session, arrived: now,
                                   folder: folder.lastPathComponent, size: save.size, sum: save.sha256, record: Data(), cloud: true)
                try FileManager.default.moveItem(at: save.file, to: folder.appendingPathComponent(file.id.uuidString))
                return file
            }
            try JSONEncoder().encode(PS5Transfers.Manifest(saves: files, end: Data())).write(to: folder.appendingPathComponent(PS5Transfers.Manifest.name), options: .atomic)
            downloads.append(contentsOf: files)
            Task {
                for file in files {
                    await shareRoom(file)
                    await shelve(file)
                }
                measureStorage()
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}

/// Whether the network costs somebody money, such as mobile data or the hotspot of a phone.
enum MobileData {
    static func isUsed() async -> Bool {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        return await withCheckedContinuation { answer in
            let once = Once()
            monitor.pathUpdateHandler = { path in if once.first { answer.resume(returning: path.status == .satisfied && path.isExpensive) } }
            monitor.start(queue: DispatchQueue(label: "mobile data"))
        }
    }
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        var first: Bool { lock.withLock { defer { used = true }; return !used } }
    }
}
