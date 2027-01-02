import Foundation
import UIKit
import GarlicCore

/// Saves: getting them in line, and keeping them on this iPad.
extension Model {
    // MARK: Untouched saves

    func url(of file: PS5File) -> URL { home.appendingPathComponent(file.place) }
    func manifest(of file: PS5File) -> URL { url(of: file).deletingLastPathComponent().appendingPathComponent(PS5Transfers.Manifest.name) }

    /// Can be decrypted, and nobody asked for that yet.
    var undecrypted: [PS5File] {
        let taken = Set(items.filter { $0.operation == .decrypt && $0.passing != true }.compactMap(\.source))
        return downloads.filter { !taken.contains($0.id) && $0.size > 0 && $0.size <= UInt64(GarlicSaves.largestSave) }
    }

    var canDecrypt: Bool { !lineLost }
    var startsAtOnce: Bool { switches.startAtOnce && signedIn }

    // MARK: Getting in line

    private struct NewSave {
        let item: WorkItem
        /// Moves into the folder of the save.
        let file: URL
    }

    /// The files come first, so a save never stands in line without them.
    private func add(_ saves: [NewSave], batch: UUID = UUID()) throws {
        do {
            for save in saves {
                let place = input(of: save.item)
                try Disk.makeFolder(place.deletingLastPathComponent())
                try FileManager.default.moveItem(at: save.file, to: place)
                try? FileManager.default.setAttributes(Disk.unlockedOnce, ofItemAtPath: place.path)
            }
            var next = line
            next.add(saves.map(\.item), batch: batch)
            try keep(next, anyway: false)
            if let index = errands.firstIndex(where: { $0.id == Errand.current }) { errands[index].jobs.formUnion(saves.map(\.item.id)) }
        } catch {
            for save in saves { try? FileManager.default.removeItem(at: folder(of: save.item.id)) }
            throw error
        }
    }

    /// An untouched save, copied and read once, because a damaged one would only fail later.
    private func copy(_ file: PS5File) async throws -> URL {
        let original = url(of: file), copy = try staging().appendingPathComponent(file.name)
        try await aside(.userInitiated) {
            guard FileManager.default.fileExists(atPath: original.path) else { throw GarlicError.told("The untouched copy of “\(file.name)” is missing. Import it from your PS5 again.") }
            try FileManager.default.copyItem(at: original, to: copy)
            try Disk.check(copy, size: file.size, sha256: file.sum)
        }
        return copy
    }

    /// Does something for every save. One that does not work out does not stop the others.
    /// - Parameter then: gets the results, once all of them are there.
    @discardableResult
    private func each(_ ids: [UUID], _ operation: GarlicCore.Operation, start: Bool?, then: (@MainActor (Set<UUID>) -> Void)? = nil, _ make: @escaping @MainActor (UUID) async throws -> NewSave) -> Task<(any Error)?, Never>? {
        // Somebody may tap twice.
        let ids = ids.filter { !isLocked($0) }
        guard !ids.isEmpty else { return nil }
        let going = start ?? switches.startAtOnce
        return errand(operation, Set(ids)) { [self] in
            let (made, trouble) = try await gather(ids, operation, make), all = Set(made)
            // Said at the end, because something else may go wrong meanwhile.
            defer { leftOut(trouble, ids.count - made.count) }
            defer { finish(operation, all) }
            let left = made.filter { line[$0]?.isOpen == true }
            status = left.isEmpty ? "Ready" : left.count == 1 ? "1 save is in the queue." : "\(left.count) saves are in the queue."
            guard left.isEmpty || going && signedIn else { return }
            try await through(left)
            then?(all.filter { line[$0]?.isDone == true })
        }
    }

    /// Puts every save in line. What went wrong with some of them comes back with the rest.
    /// - Parameter batch: what was asked for together.
    private func gather(_ ids: [UUID], _ operation: GarlicCore.Operation, batch: UUID = UUID(), _ make: @escaping @MainActor (UUID) async throws -> NewSave) async throws -> (made: [UUID], trouble: (any Error)?) {
        guard !ids.isEmpty else { return ([], nil) }
        status = "Preparing your saves"
        gathering += 1
        if worker == nil { workProgress.prepare(operation, total: ids.count) }
        defer {
            gathering -= 1
            if worker == nil, gathering == 0 { workProgress.end() }
        }
        return try await lane.run { [self] in
            var made: [UUID] = [], trouble: (any Error)?
            for id in ids {
                try Task.checkCancellation()
                do {
                    let save = try await make(id)
                    // The same save with older edits would only be in the way.
                    let old = items.filter { $0.state == .waiting && !queue.contains($0.id) && $0.source == save.item.source && $0.source != nil && $0.operation == operation && $0.account == save.item.account && $0.game == save.item.game && $0.passing == save.item.passing }
                    try add([save], batch: batch)
                    if !old.isEmpty { try forget(Set(old.map(\.id))) }
                    made.append(save.item.id)
                    // It was done before, so there is nothing to wait for.
                    if save.item.isDone, save.item.passing != true { await shelve(save.item) }
                } catch is CancellationError { throw CancellationError() } catch {
                    trouble = trouble ?? error
                    log(operation.topic, error.localizedDescription)
                }
            }
            return (made, trouble)
        }
    }
    /// - Parameter count: how many did not make it.
    private func leftOut(_ trouble: (any Error)?, _ count: Int) {
        guard let trouble, problem == nil else { return }
        problem = PlainProblem(title: count == 1 ? "One save was left out" : count > 1 ? "\(count) saves were left out" : "Some saves were left out", advice: trouble.localizedDescription, canRetry: false, technical: trouble.localizedDescription)
    }

    private func forget(_ ids: Set<UUID>) throws {
        var next = line
        for item in next.remove(ids) { try? FileManager.default.removeItem(at: folder(of: item.id)) }
        try keep(next, anyway: false)
    }

    func decrypt(_ ids: Set<UUID>, start: Bool? = nil, then: (@MainActor (Set<UUID>) -> Void)? = nil) {
        let files = Dictionary(undecrypted.filter { ids.contains($0.id) }.map { ($0.id, $0) }) { first, _ in first }
        each(undecrypted.map(\.id).filter { files[$0] != nil }, .decrypt, start: start, then: then) { [self] id in
            guard let file = files[id] else { throw CancellationError() }
            if let before = decryptedBefore(file), let archive = result(of: before) {
                var item = WorkItem(.decrypt, slot: file.name, input: "result/save.zip", source: id)
                item.state = .done
                item.output = item.input
                item.finished = Date()
                item.owner = before.owner
                let copy = try staging().appendingPathComponent("save.zip")
                try await aside(.userInitiated) { try FileManager.default.copyItem(at: archive, to: copy) }
                log("Decrypt", "\(file.name) did not change since the last time, so it was not uploaded to GarlicSaves again.")
                return NewSave(item: item, file: copy)
            }
            return NewSave(item: WorkItem(.decrypt, slot: file.name, input: file.name, source: id), file: try await copy(file))
        }
    }

    /// Encrypts decrypted saves the way they are in their folders now.
    func encrypt(_ ids: [UUID], for account: String, start: Bool? = nil, then: (@MainActor (Set<UUID>) -> Void)? = nil) {
        encrypt(Dictionary(ids.map { ($0, account) }) { first, _ in first }, start: start, then: then)
    }
    /// - Parameter owners: who each of them is for.
    @discardableResult
    func encrypt(_ owners: [UUID: String], start: Bool? = nil, then: (@MainActor (Set<UUID>) -> Void)? = nil) -> Task<(any Error)?, Never>? {
        guard owners.values.allSatisfy({ AccountID.belongsToSomebody($0) }) else { return nil }
        // Those for the same account can share a job.
        let ids = owners.sorted { ($0.value, $0.key.uuidString) < ($1.value, $1.key.uuidString) }.map(\.key)
        return each(ids, .encrypt, start: start, then: then) { [self] id in try await packed(id, for: owners[id] ?? "", region: nil) }
    }
    /// A decrypted save as the archive GarlicSaves wants.
    /// - Parameters:
    ///   - region: another version of the game, and the key its saves have.
    ///   - from: what the result counts as a copy of, when the save was only decrypted for this.
    ///   - passing: only for one upload.
    private func packed(_ id: UUID, for account: String, region: (game: String, key: Data)?, from: UUID? = nil, passing: Bool = false) async throws -> NewSave {
        guard let source = line[id], source.isDone, source.operation == .decrypt else { throw GarlicError.told("One of these saves is not decrypted any more.") }
        let staging = try staging(), zip = staging.appendingPathComponent("save.zip"), plain = staging.appendingPathComponent("plain.zip")
        // One that was only decrypted for this has no folder in the Files app.
        let archive = source.passing == true ? result(of: source) : nil, folder = archive == nil ? try await shelves.folder(of: id) : nil
        let untouched = result(of: source), extracted = await shelves.date(of: id)
        let packed = try await aside { () -> SaveChanges.Packed? in
            let now = Date()
            // Compared later with what is in the folder, to know a real edit from a file that was only touched.
            let edits = folder.flatMap { folder in untouched.flatMap { archive in
                (try? SaveChanges.compare(archive: archive, folder: folder, extracted: extracted)).flatMap { try? SaveChanges.sum($0, in: folder) } } }
            let save = try archive.map { try SaveFolder.unpack($0, to: staging.appendingPathComponent("open")) } ?? SaveFolder.one(in: folder ?? staging)
            guard let region else {
                try save.pack(to: zip)
                return edits.map { .init(sum: $0, date: now) }
            }
            try save.pack(to: plain)
            try RegionChange.apply(region.game, key: region.key, to: plain, staging: staging.appendingPathComponent("moved"), result: zip)
            return nil
        }
        if let packed { library.recordPacked(id, packed) }
        var item = WorkItem(.encrypt, slot: source.slot, input: zip.lastPathComponent, account: account.lowercased(), source: from ?? id, game: region?.game ?? (passing ? nil : source.game))
        if passing { item.passing = true }
        // A shared save keeps its place among the user's own ones.
        if source.community == true, region == nil, source.owner?.lowercased() == item.account {
            item.community = true
            item.shared = source.shared
            item.replaces = source.replaces
            item.joins = source.joins
            item.picked = source.picked
        }
        return NewSave(item: item, file: zip)
    }

    /// Whether a copy for another account can be made of this.
    func canSign(_ id: UUID) -> Bool {
        if let file = downloads.first(where: { $0.id == id }) { return file.size > 4096 && file.size <= UInt64(GarlicSaves.largestSave) && PS5Image.isSlot(file.name) }
        return line[id]?.isDone == true
    }
    /// Whose save this is now, as far as anybody knows.
    func signedFor(_ id: UUID) -> String? {
        let account: String?
        if let file = downloads.first(where: { $0.id == id }) { account = file.account ?? consoleUsers.first { $0.id == file.user }?.account }
        else if let item = line[id] { account = item.operation == .decrypt ? item.owner ?? downloads.first { $0.id == rootSave(id) }?.account : item.account } else { account = nil }
        return account.flatMap { AccountID.belongsToSomebody($0) ? $0.lowercased() : nil }
    }
    /// Makes copies of saves for another account, and with `region` for another version of their game.
    /// What they are decides the jobs: decrypted saves are encrypted, encrypted ones signed again. For another
    /// version, encrypted ones are decrypted first.
    func sign(_ ids: [UUID], for account: String, region: String? = nil, key: KeySource? = nil) {
        guard !ids.isEmpty, !ids.contains(where: isLocked), AccountID.belongsToSomebody(account) else { return }
        let account = account.lowercased(), batch = UUID()
        errand(ids.contains { line[$0]?.operation == .decrypt } || region != nil ? .encrypt : .resign, Set(ids)) { [self] in
            guard signedIn else { throw GarlicError.told("Sign in to GarlicSaves first.") }
            var trouble: (any Error)?, made: [UUID] = []
            defer { leftOut(trouble, ids.count - made.count) }
            defer { for operation in [GarlicCore.Operation.encrypt, .resign] { finish(operation, Set(made.filter { line[$0]?.operation == operation })) } }
            let open = ids.filter { line[$0]?.operation == .decrypt }, shut = ids.filter { !open.contains($0) }
            guard let region else {
                let first = try await gather(open, .encrypt, batch: batch) { [self] id in try await packed(id, for: account, region: nil) }
                let second = try await gather(shut, .resign, batch: batch) { [self] id in
                    let (file, game) = try await encrypted(id)
                    return NewSave(item: WorkItem(.resign, slot: file.lastPathComponent, input: file.lastPathComponent, account: account, source: id, game: game), file: file)
                }
                made = first.made + second.made
                trouble = first.trouble ?? second.trouble
                return try await through(made)
            }
            let key = try await needKey(key, for: region)
            // One that cannot be decrypted does not stop the others.
            do { try await openUp(shut) } catch let error { if shut.allSatisfy({ opened($0) == nil }) && open.isEmpty || error is CancellationError { throw error }; trouble = error }
            let used = Set(shut.compactMap { opened($0)?.id })
            let done = try await gather(ids, .encrypt, batch: batch) { [self] id in
                guard let source = open.contains(id) ? id : opened(id)?.id else { throw GarlicError.told("One of the saves could not be decrypted.") }
                return try await packed(source, for: account, region: (region, key), from: id)
            }
            made = done.made
            trouble = trouble ?? done.trouble
            // Its first step is done, so the second one does not wait behind the others.
            try await through(made, soon: true)
            try forget(used)
        }
    }

    // MARK: Opening saves on the way

    /// The copy of an encrypted save that was decrypted on the way to something else.
    private func opened(_ id: UUID) -> WorkItem? { items.last { $0.operation == .decrypt && $0.passing == true && $0.source == id && $0.isDone } }
    /// Decrypts encrypted saves that only have to be open for a moment. It shows up nowhere, and is deleted afterwards.
    private func openUp(_ ids: [UUID]) async throws {
        let new = ids.filter { id in opened(id) == nil && !items.contains { $0.operation == .decrypt && $0.passing == true && $0.source == id && [.accepted, .sending].contains($0.state) } }
        guard !ids.allSatisfy({ opened($0) != nil }) else { return }
        let made = try await gather(new, .decrypt) { [self] id in
            let file = try await encrypted(id).file
            var item = WorkItem(.decrypt, slot: file.lastPathComponent, input: file.lastPathComponent, source: id)
            item.passing = true
            return NewSave(item: item, file: file)
        }
        // What was sent before it was interrupted is still there.
        let there = ids.filter { !new.contains($0) }.compactMap { id in items.last { $0.operation == .decrypt && $0.passing == true && $0.source == id && $0.isOpen }?.id }
        if made.made.isEmpty, there.isEmpty, let trouble = made.trouble { throw trouble }
        try await through(there + made.made, soon: readyingNow)
    }
    /// This belongs to an upload, which goes before everything else that waits.
    private var readyingNow: Bool { errands.first { $0.id == Errand.current }?.upload == true }
    /// The key of another version of a game. When only an encrypted save has it, that one is decrypted first.
    private func needKey(_ source: KeySource?, for game: String) async throws -> Data {
        await findKey(game)
        if let key = regionKeys[game] { return key }
        let found: WorkItem?
        switch source {
        case .here(let id):
            try await openUp([id])
            found = opened(id)
        case .file(let file):
            let made = try await gather([UUID()], .decrypt) { [self] _ in
                let copy = try staging().appendingPathComponent(file.lastPathComponent)
                try await aside(.userInitiated) { try Disk.copy(file, to: copy) }
                var item = WorkItem(.decrypt, slot: copy.lastPathComponent, input: copy.lastPathComponent)
                item.passing = true
                return NewSave(item: item, file: copy)
            }
            if let trouble = made.trouble { throw trouble }
            try await through(made.made, soon: readyingNow)
            found = made.made.first.flatMap { line[$0] }
        case nil: throw GarlicError.told("Pick a save from the other region first. Without its key, the game does not load the copy.")
        }
        guard let found, let archive = result(of: found) else { throw GarlicError.told("The save for the key could not be decrypted.") }
        let sample = try await aside(.userInitiated) { try RegionChange.sample(archive, of: game) }
        learn(sample)
        try forget([found.id])
        return sample.key
    }
    /// A copy of an encrypted save, from the PS5 or a result, and the game it was made for.
    private func encrypted(_ id: UUID) async throws -> (file: URL, game: String?) {
        let file: URL, game: String?
        if let original = downloads.first(where: { $0.id == id }) {
            file = try await copy(original)
            game = nil
        } else {
            guard let item = line[id], item.operation != .decrypt, let result = result(of: item) else { throw GarlicError.told("One of these saves is not encrypted any more.") }
            file = try staging().appendingPathComponent(result.lastPathComponent)
            game = item.game
            try FileManager.default.copyItem(at: result, to: file)
        }
        guard PS5Image.isImage(file) else { throw GarlicError.told("“\(file.lastPathComponent)” is not an encrypted PS5 save.") }
        return (file, game)
    }

    // MARK: For an upload

    /// Encrypts and signs everything an upload needs, in one go, before everything else that waits. What was
    /// made before stays, so it can be called again after an interruption.
    /// - Parameters:
    ///   - key: a save from the user's own region, when some saves are from another one.
    ///   - then: gets what went wrong, or nil.
    func makeReady(_ sets: [SendSet], key: KeySource? = nil, then: @escaping @MainActor ((any Error)?) -> Void) {
        let parts = sets.flatMap { set in set.toSign.map { (part: $0, game: set.moved) } }, edited = Array(sets.toEncrypt)
        guard !readying, let account = sets.accounts.first, sets.accounts.count == 1, AccountID.belongsToSomebody(account) else { return }
        let task = errand(.encrypt, Set(edited + parts.compactMap(\.part.origin)), upload: true) { [self] in
            guard signedIn else { throw GarlicError.told("Sign in to GarlicSaves first.") }
            var trouble: (any Error)?, all: [UUID] = [], resign: [UUID] = []
            let batch = UUID()
            /// What is at GarlicSaves already is not sent once more.
            @MainActor func open(_ operation: GarlicCore.Operation, _ source: UUID, _ game: String?, passing: Bool) -> UUID? {
                items.last { $0.operation == operation && $0.source == source && $0.game == game && ($0.passing == true) == passing && $0.account == account && [.accepted, .sending].contains($0.state) }?.id
            }
            @MainActor func collect(_ ids: [UUID], _ operation: GarlicCore.Operation, passing: Bool = true, _ make: @escaping @MainActor (UUID) async throws -> NewSave) async throws -> [UUID] {
                let there = ids.compactMap { open(operation, $0, nil, passing: passing) }, new = ids.filter { open(operation, $0, nil, passing: passing) == nil }
                let done = try await gather(new, operation, batch: batch, make)
                trouble = trouble ?? done.trouble
                return there + done.made
            }

            // For another version of the game, its key is needed, and encrypted saves are opened first.
            for game in Set(parts.filter { $0.part.need == .move }.compactMap(\.game)) { _ = try await needKey(key, for: game) }
            try await openUp(parts.filter { $0.part.need == .move && $0.part.state != .edited }.compactMap(\.part.origin))

            resign = try await collect(parts.filter { $0.part.need == .resign }.compactMap(\.part.origin), .resign) { [self] id in
                let file = try await encrypted(id).file
                var item = WorkItem(.resign, slot: file.lastPathComponent, input: file.lastPathComponent, account: account, source: id)
                item.passing = true
                return NewSave(item: item, file: file)
            }
            all += try await collect(parts.filter { $0.part.need == .encrypt }.compactMap(\.part.origin), .encrypt) { [self] id in try await packed(id, for: account, region: nil, passing: true) }
            all += try await collect(edited, .encrypt, passing: false) { [self] id in try await packed(id, for: account, region: nil) }
            for (part, game) in parts where part.need == .move {
                guard let game, let origin = part.origin, let source = part.state == .edited ? origin : opened(origin)?.id, let key = regionKeys[game] else { continue }
                if let there = open(.encrypt, source, game, passing: true) { all.append(there); continue }
                let done = try await gather([source], .encrypt, batch: batch) { [self] id in try await packed(id, for: account, region: (game, key), passing: true) }
                all += done.made
                trouble = trouble ?? done.trouble
            }
            // Without all of them, nothing goes to the PS5.
            if let trouble { throw trouble }
            // In the order they have in the window.
            let place = Dictionary(sets.flatMap(\.parts).enumerated().compactMap { index, part in part.origin.map { ($0, index) } }, uniquingKeysWith: { first, _ in first })
            @MainActor func rank(_ id: UUID) -> Int { line[id]?.source.map { place[$0] ?? line[$0]?.source.flatMap { place[$0] } ?? .max } ?? .max }
            try await through((all + resign).sorted { rank($0) < rank($1) }, soon: true)
        }
        Task { then(await task?.value) }
    }

    // MARK: Files from outside

    /// What becomes of files that were picked or dropped.
    enum Adding {
        case decrypt
        /// Decrypted saves, or encrypted ones, for this account.
        case encrypt(String), resign(String)
        /// Encrypted saves that go to the PS5 as they are.
        case asTheyAre(String)
    }

    /// - Parameter then: gets the new saves.
    func addFiles(_ files: [URL], _ adding: Adding, then: @escaping @MainActor (Set<UUID>) -> Void = { _ in }) -> Task<Void, Never>? {
        guard !lineLost, !files.isEmpty else { return nil }
        // The right to read them ends when the picker is gone, unless it is asked for now.
        let open = files.filter { $0.startAccessingSecurityScopedResource() }
        return local { [self] in
            defer { open.forEach { $0.stopAccessingSecurityScopedResource() } }
            status = "Checking your files"
            localJob.begin(importJob(files))
            localJob.step(1)
            let together = UUID(), date = Date()
            var saves: [NewSave] = []
            for file in files {
                let staging = try staging()
                let copy = try await aside(.userInitiated) { try SaveImport.copy(file, to: staging) }
                let whole = await Task.detached { (try? ZipArchive(copy))?.files.reduce(Int64(0)) { $0 + Int64($1.size) } ?? 0 }.value
                localJob.step(1, bytes: whole)
                let counter = localJob.meter()
                let found = try await aside(.userInitiated) { () -> [(name: String, file: URL, game: String?)] in try Disk.$counter.withValue(counter) {
                    guard case .encrypt = adding else { return try SaveImport.images(in: copy, staging: staging).map { ($0.name, $0.file, nil) } }
                    return try SaveImport.folders(in: copy, staging: staging).map { ($0.name, $0.file, try RegionChange.sample($0.file).game) }
                } }
                for save in found {
                    var item: WorkItem
                    switch adding {
                    case .decrypt: item = WorkItem(.decrypt, slot: save.name, input: save.name)
                    case .encrypt(let account): item = WorkItem(.encrypt, slot: save.name, input: "save.zip", account: account.lowercased())
                    case .resign(let account): item = WorkItem(.resign, slot: save.name, input: save.name, account: account.lowercased())
                    case .asTheyAre(let account):
                        item = WorkItem(.resign, slot: save.name, input: "result/" + save.name, account: account.lowercased(), added: date)
                        item.cameEncrypted = true
                        item.state = .done
                        item.output = item.input
                        item.finished = date
                    }
                    item.picked = together
                    if let game = save.game { library.setGames([item.id: game]) }
                    saves.append(NewSave(item: item, file: save.file))
                }
            }
            localJob.step(2)
            try Task.checkCancellation()
            try add(saves, batch: together)
            status = saves.count == 1 ? "Added 1 save." : "Added \(saves.count) saves."
            if case .asTheyAre = adding { for save in saves { await shelve(save.item) } }
            then(Set(saves.map(\.item.id)))
        }
    }

    // MARK: Shared saves

    /// The parts of a shared save as jobs. Each knows which of the user's own saves it takes the place of.
    private func parts(of shared: SharedImport, _ operation: GarlicCore.Operation) async throws -> [NewSave] {
        let account = shared.owner?.account, own = shared.owner?.own?.files ?? [], together = UUID(), date = Date()
        let key = shared.moves ? regionKeys[shared.game] : nil
        guard !shared.moves || key != nil else { throw GarlicError.told("Pick a save from your own region first. Without its key, your game does not load this one.") }
        var saves: [NewSave] = []
        for slot in shared.slots {
            try Task.checkCancellation()
            let zip = try staging().appendingPathComponent("save.zip"), edit = operation == .decrypt
            try await aside(.userInitiated) { try SharedSaves.pack(slot, account: account, game: shared.game, key: key, whole: edit, to: zip) }
            var item = WorkItem(operation, slot: slot.fileName, input: edit ? "result/save.zip" : zip.lastPathComponent, account: edit ? "" : account ?? "", game: shared.game, added: date)
            item.picked = together
            item.community = true
            item.shared = shared.title
            if let mine = own.first(where: { SharedSaves.key($0.name) == slot.id }) { item.replaces = mine.id } else { item.joins = own.first?.id }
            if edit {
                item.owner = account
                item.state = .done
                item.output = item.input
                item.finished = date
            }
            saves.append(NewSave(item: item, file: zip))
        }
        return saves
    }
    /// The name somebody gave the save, or what the game says about each part.
    private func name(_ saves: [NewSave], from shared: SharedImport) {
        for save in saves {
            let about = shared.slots.first { $0.fileName == save.item.slot }?.about ?? ""
            library.setLabel(saves.count == 1 ? shared.title : about, for: save.item.id)
        }
    }

    /// Encrypts a shared save for its new owner. Nothing goes to the PS5 here: the results
    /// wait for the upload window.
    /// - Parameter key: a save from the user's own region, when this one is from another.
    func prepareShared(_ shared: SharedImport, key: KeySource? = nil, then: @escaping @MainActor (Set<UUID>) -> Void) {
        guard !lineLost, !shared.slots.isEmpty, shared.owner != nil else { return TempFiles.remove([shared.place]) }
        errand(.encrypt, []) { [self] in
            defer { TempFiles.remove([shared.place]) }
            guard signedIn else { throw GarlicError.told("Sign in to GarlicSaves first.") }
            if shared.moves { _ = try await needKey(key, for: shared.game) }
            status = "Preparing the save"
            let ids = try await lane.run { try await self.put(shared, .encrypt) }
            log("Community", "Encrypting a shared save", shared.title + ", " + (ids.count == 1 ? "1 part" : "\(ids.count) parts"))
            defer { finish(.encrypt, Set(ids)) }
            try await through(ids)
            then(Set(ids))
        }
    }
    /// Keeps a shared save here as a decrypted one, to be edited first.
    func keepShared(_ shared: SharedImport, key: KeySource? = nil, then: @escaping @MainActor () -> Void) {
        guard !lineLost, !shared.slots.isEmpty else { return TempFiles.remove([shared.place]) }
        @MainActor func keep() async throws {
            status = "Preparing the save"
            let ids = try await put(shared, .decrypt)
            status = ids.count == 1 ? "Added 1 save." : "Added \(ids.count) saves."
            log("Community", "Added a shared save", shared.title + ", " + (ids.count == 1 ? "1 part" : "\(ids.count) parts"))
            // The biggest one is where the progress is. Its files are shown first.
            library.chosen[shared.game] = ids.first
            refreshLibrary()
            then()
        }
        // Only the key may need GarlicSaves.
        guard let key else {
            local {
                defer { TempFiles.remove([shared.place]) }
                try await keep()
            }
            return
        }
        errand(.decrypt, []) { [self] in
            defer { TempFiles.remove([shared.place]) }
            if shared.moves { _ = try await needKey(key, for: shared.game) }
            try await lane.run { try await keep() }
        }
    }
    private func put(_ shared: SharedImport, _ operation: GarlicCore.Operation) async throws -> [UUID] {
        let saves = try await parts(of: shared, operation)
        try add(saves)
        name(saves, from: shared)
        for save in saves where save.item.isDone { await shelve(save.item) }
        return saves.map(\.item.id)
    }

    // MARK: In the Files app

    private func shelf(_ id: UUID) -> String { gameID(of: id).map { "\(GameTitles.name($0)) - \($0)" } ?? "Added Saves" }

    func shelve(_ file: PS5File) async {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd HH.mm"
        let folders = ["\(file.gameName) - \(file.game)", file.userName, day.string(from: file.arrived)]
        do { try await shelves.copy(file.id, url(of: file), to: .downloads, in: folders, as: file.name) } catch { log("Files", error.localizedDescription, problem: true) }
    }

    /// - Parameter folder: a decrypted save that is unpacked already.
    func shelve(_ item: WorkItem, folder: URL? = nil) async {
        guard item.isDone, let result = result(of: item) else { return }
        do {
            if item.operation == .decrypt { try await shelves.open(item.id, result, folder: folder, in: [shelf(item.id)], as: item.slot) } else {
                try await shelves.copy(item.id, result, to: .encrypted, in: [shelf(item.id)], as: result.lastPathComponent)
            }
        } catch { log("Files", error.localizedDescription, problem: true) }
    }

    /// Puts everything into the Files app that never was there. What somebody deleted there stays deleted.
    func fillShelves() {
        guard !shelving else { return }
        shelving = true
        Task {
            defer { shelving = false }
            // One by one, so that whatever somebody asks for meanwhile gets its turn.
            for file in downloads { try? await lane.run { [self] in if downloads.contains(where: { $0.id == file.id }) { await shelve(file) } } }
            for item in items where item.passing != true { try? await lane.run { [self] in if let item = line[item.id] { await shelve(item) } } }
        }
    }

    /// The Files app opens folders through this link. Apple does not promise that it always will.
    func openInFiles(_ folder: URL) async -> Bool {
        let path = folder.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? folder.path
        guard let link = URL(string: "shareddocuments://" + path) else { return false }
        return await UIApplication.shared.open(link)
    }

    func showInFiles(_ ids: Set<UUID>) {
        Task {
            do {
                var folders: [URL] = []
                for id in ids { folders.append(try await shelves.folder(of: id)) }
                guard let first = folders.first else { return }
                let folder = folders.count == 1 ? first : first.deletingLastPathComponent()
                if await openInFiles(folder) { return }
                fileNotice = FileNotice(title: "Open the Files app", message: "Decrypted saves are in On My \(Here.device), GarlicTransfer, Decrypted.")
            } catch { fileNotice = FileNotice(title: "Folder unavailable", message: error.localizedDescription) }
        }
    }

    // MARK: Changing a decrypted save

    /// Changes one file of a decrypted save, then looks at the save again.
    private func change(_ id: UUID, _ doing: String, _ done: String, _ work: @escaping @Sendable (_ folder: URL, _ archive: URL, _ staging: URL) throws -> Void) {
        guard !isLocked(id), let item = line[id], item.isDone, item.operation == .decrypt, let archive = result(of: item) else { return }
        local { [self] in
            status = doing
            let folder = try await shelves.folder(of: id), staging = try staging()
            try await aside(.userInitiated) { try work(folder, archive, staging) }
            status = done
            refreshLibrary()
        }
    }
    /// The file keeps its name, because that is how the game finds it.
    func replaceFile(_ path: String, of id: UUID, with source: URL) {
        let open = source.startAccessingSecurityScopedResource()
        change(id, "Replacing the file…", "File replaced.") { folder, _, staging in
            defer { if open { source.stopAccessingSecurityScopedResource() } }
            try SaveFiles.replace(path, in: folder, with: source, staging: staging)
        }
    }
    /// Adds a file to a decrypted save. Asks first where it goes, when there are several folders,
    /// and before another file is replaced.
    func addNewFile(_ file: URL, to id: UUID, ask: @escaping @MainActor (AppQuestion) -> Void) {
        let known = library.present(id), folders = SaveFiles.folders(library.files[id] ?? []), name = file.lastPathComponent
        // The picked copy is a temporary file, and somebody may take a while to answer.
        pickingFiles = true
        let over: () -> Void = { [weak self] in self?.pickingFiles = false }
        let add = { [weak self] (home: String) in
            self?.change(id, "Adding the file…", "File added.") { folder, _, staging in try SaveFiles.add(file, to: home, in: folder, staging: staging) }
            over()
        }
        let check = { (home: String) in
            let path = SaveFiles.path(name, in: home)
            guard known.contains(where: { $0.path.lowercased() == path.lowercased() }) else { return add(home) }
            ask(AppQuestion(title: "Replace \(name)?", message: "This save has a file with that name.", answers: [.init(title: "Replace", detail: "Undo Changes brings the old one back.") { add(home) }], cancelled: over))
        }
        guard folders.count > 1 else { return check(folders[0]) }
        ask(AppQuestion(title: "Which Folder?", message: "\(name) can go to several folders of this save.", choices: folders.map { .init(id: $0.isEmpty ? "/" : $0, title: $0.isEmpty ? "The Save Itself" : $0) },
                        go: { check($0 == "/" ? "" : $0) }, cancelled: over))
    }
    func undoFile(_ path: String, of id: UUID) {
        change(id, "Putting the file back…", "File put back.") { folder, archive, staging in try SaveFiles.restore(path, in: folder, from: archive, staging: staging) }
    }
    func deleteFile(_ path: String, of id: UUID) {
        change(id, "Deleting the file…", "File deleted.") { folder, _, _ in try FileManager.default.removeItem(at: SaveFiles.url(path, in: folder)) }
    }
    /// Several files, by decrypted copy, and then whole saves.
    func deleteFiles(_ files: [UUID: Set<String>], and saves: Set<UUID>, _ lost: [GameBackup]) {
        guard !files.keys.contains(where: isLocked) else { return }
        local { [self] in
            status = "Deleting the files…"
            defer { refreshLibrary() }
            for (id, paths) in files {
                let folder = try await shelves.folder(of: id)
                try await aside(.userInitiated) { for path in paths { try FileManager.default.removeItem(at: SaveFiles.url(path, in: folder)) } }
            }
            status = "Files deleted."
            if !saves.isEmpty { try await deleteNow(saves, and: lost) }
        }
    }

    // MARK: Exporting

    /// The steps of an export, for its window.
    private func exportJob(_ rows: [(save: UUID, folder: URL, paths: Set<String>?)], and locked: [UUID]) async throws -> LocalJob {
        let folders = rows.map { ($0.folder, $0.paths) }
        let sizes = try await aside(.userInitiated) {
            try folders.map { folder, paths in
                guard let paths else { return try SaveFolder.bytes(in: folder) }
                return try paths.reduce(Int64(0)) { $0 + Int64(try SaveFiles.url($1, in: folder).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
            }
        }
        let known = Dictionary(librarySaves().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var all = zip(rows.map(\.save), sizes).map { $0 }
        all += locked.map { id in (id, known[id]?.bytes ?? 0) }
        let games = Set(all.compactMap { known[$0.0]?.gameID }), total = all.reduce(Int64(0)) { $0 + $1.1 }
        return LocalJob(kind: .exporting, name: games.count == 1 ? GameTitles.name(games.first!) : "\(games.count) games", about: (all.count == 1 ? "1 save, " : "\(all.count) saves, ") + size(total), game: games.count == 1 ? games.first : nil,
                        rows: all.enumerated().map { place, one in .init(id: place, title: known[one.0].map { title(of: $0) } ?? "Save", bytes: one.1) })
    }
    func offer(_ make: @escaping @MainActor (_ folder: URL) async throws -> URL) async {
        offering += 1
        defer { offering -= 1 }
        do {
            let folder = try SaveExportFiles.makeFolder()
            do { readyExports.append(SaveExportRequest(file: try await make(folder), folder: folder)) } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        } catch is CancellationError {} catch { fileNotice = FileNotice(title: "Export Failed", message: error.localizedDescription) }
    }

    func exportOriginals(_ ids: Set<UUID>, name: String) {
        let sources = downloads.filter { ids.contains($0.id) }.map { file in
            SaveExportFiles.Source(url: url(of: file), name: file.name, group: file.userName + " - " + file.arrived.formatted(date: .abbreviated, time: .shortened))
        }
        guard !sources.isEmpty else { return }
        Task { await offer { folder in try await aside(.userInitiated) { try SaveExportFiles.copyOriginals(sources, title: name, into: folder) } } }
    }

    /// Encrypted saves that were made here.
    func exportResults(_ ids: [UUID], name: String) {
        let sources = ids.compactMap { id in resultFile(id).map { SaveExportFiles.Source(url: $0, name: $0.lastPathComponent, group: "") } }
        guard !sources.isEmpty else { return }
        Task { await offer { folder in try await aside(.userInitiated) { try SaveExportFiles.copyOriginals(sources, title: name, into: folder) } } }
    }

    /// Decrypted saves in one ZIP, each in a folder of its own.
    func exportDecrypted(_ ids: [UUID], name: String) {
        guard !ids.isEmpty else { return }
        offering += 1
        local { [self] in
            defer { offering -= 1 }
            status = "Packing your saves"
            await offer { [self] folder in
                var saves: [(name: String, folder: URL)] = [], names = Set<String>()
                for id in ids {
                    let place = try await shelves.folder(of: id), slot = SafeName.make(line[id]?.slot ?? "Save")
                    var own = slot, number = 1
                    while !names.insert(own.lowercased()).inserted {
                        number += 1
                        own = "\(slot) \(number)"
                    }
                    saves.append((own, place))
                }
                let zip = folder.appendingPathComponent(SaveExportFiles.name(name) + ".zip"), all = saves
                localJob.begin(try await exportJob(Swift.zip(ids, saves).map { ($0, $1.folder, nil) }, and: []))
                let counter = localJob.meter()
                try await aside(.userInitiated) { try Disk.$counter.withValue(counter) { if all.count == 1 { try SaveFolder.one(in: all[0].folder).pack(to: zip) } else { try SaveFolder.pack(all, to: zip) } } }
                return zip
            }
            status = "Ready"
        }
    }

    /// One file of a decrypted save, for another app.
    func exportFile(_ path: String, of id: UUID) {
        Task {
            await offer { [self] folder in
                let source = try SaveFiles.url(path, in: try await shelves.folder(of: id)), file = folder.appendingPathComponent(source.lastPathComponent)
                try await aside(.userInitiated) { try FileManager.default.copyItem(at: source, to: file) }
                return file
            }
        }
    }

    /// Some files of decrypted saves in one ZIP, and whole saves with them.
    /// - Parameter files: by decrypted copy. Nil takes all files of it.
    func exportFiles(_ files: [(copy: UUID, paths: Set<String>?)], and originals: [UUID], name: String) {
        if originals.isEmpty, files.count == 1, let paths = files[0].paths, paths.count == 1 { return exportFile(paths.first!, of: files[0].copy) }
        offering += 1
        local { [self] in
            defer { offering -= 1 }
            status = "Packing your files"
            await offer { [self] folder in
                var parts: [(shelf: String, folder: URL, paths: Set<String>?)] = [], names = Set<String>()
                func own(_ name: String) -> String {
                    let plain = SafeName.make(name)
                    var own = plain, number = 1
                    while !names.insert(own.lowercased()).inserted { number += 1; own = "\(plain) \(number)" }
                    return own
                }
                for (copy, paths) in files { parts.append((own(line[copy]?.slot ?? "Save") + "/", try await shelves.folder(of: copy), paths)) }
                if parts.count == 1, originals.isEmpty { parts[0].shelf = "" }
                let locked = downloads.filter { originals.contains($0.id) }.map { (own($0.name), url(of: $0)) }, zip = folder.appendingPathComponent(SaveExportFiles.name(name) + ".zip"), all = parts
                localJob.begin(try await exportJob(Swift.zip(files, parts).map { ($0.copy, $1.folder, $0.paths) }, and: originals))
                let counter = localJob.meter()
                try await aside(.userInitiated) { try Disk.$counter.withValue(counter) { try SaveFiles.pack(all, and: locked, to: zip) } }
                return zip
            }
            status = "Ready"
        }
    }

    func finishExport(_ request: SaveExportRequest, done: Bool) {
        saveExport = nil
        try? FileManager.default.removeItem(at: request.folder)
    }

    // MARK: Deleting

    var canManageSaves: Bool { !lineLost }

    /// Everything that can go. Not the ones a job is about or may still need.
    var deletable: Set<UUID> {
        let shared = Set(items.filter { $0.leader != nil && $0.isOpen }.compactMap(\.source))
        return Set(downloads.map(\.id)).subtracting(shared).union(items.filter(\.isDone).map(\.id)).filter { !isLocked($0) }
    }

    /// Deletes saves with everything that was made from them. Nothing on the PS5 changes.
    /// - Parameter lost: backups that are of no use without them.
    func delete(_ ids: Set<UUID>, and lost: [GameBackup] = []) async { await local { [self] in try await deleteNow(ids, and: lost) }.value }
    private func deleteNow(_ ids: Set<UUID>, and lost: [GameBackup]) async throws {
        guard canManageSaves, !ids.isEmpty, ids.isSubset(of: deletable) else { return }
        let all = ids.union(line.made(from: ids)), originals = downloads.filter { all.contains($0.id) }
        do {
            // The copies in the Files app go first. If one of them does not go, the save is still in the app and can be deleted again.
            for id in all { try await shelves.remove(id) }
            var next = line
            let gone = next.remove(all)
            if !gone.isEmpty { try keep(next, anyway: false) }
            library.prune(Set(items.map(\.id)).union(downloads.map(\.id)).subtracting(all))
            for item in gone { try? FileManager.default.removeItem(at: folder(of: item.id)) }
            for file in originals {
                try FileManager.default.removeItem(at: url(of: file))
                downloads.removeAll { $0.id == file.id }
                let batch = url(of: file).deletingLastPathComponent()
                if (try? FileManager.default.contentsOfDirectory(atPath: batch.path)) == [PS5Transfers.Manifest.name] { try? FileManager.default.removeItem(at: batch) }
            }
            status = all.count == 1 ? "Deleted 1 save." : "Deleted \(all.count) saves."
            if !lost.isEmpty { delete(lost) }
            measureStorage()
        } catch {
            status = "Not everything could be deleted: " + error.localizedDescription
            fileNotice = FileNotice(title: "Not everything was deleted", message: error.localizedDescription)
        }
    }

    /// A folder that was deleted in the Files app is deleted here too. The untouched copy
    /// from the PS5 stays, and so does everything that was made later.
    func forgetRemovedFolders() async {
        // Results first, and then what they were made from.
        for _ in 0..<2 {
            guard canManageSaves, !busy, filing == 0, !shelving else { return }
            var gone = Set<UUID>()
            for item in items where item.isDone && item.passing != true && (item.operation == .decrypt || library.uploaded(item.id) == nil) && line.made(from: [item.id]).isEmpty {
                if await shelves.isGone(item.id) { gone.insert(item.id) }
            }
            guard !gone.isEmpty, canManageSaves, !busy, filing == 0, gone.isSubset(of: deletable) else { return }
            log("Files", gone.count == 1 ? "A folder was deleted in the Files app." : "\(gone.count) folders were deleted in the Files app.")
            await delete(gone)
        }
    }

    /// Pulling a page down: look at the Files folders, the saves and the PS5 again.
    func lookAgain() async {
        await forgetRemovedFolders()
        refreshLibrary()
        measureStorage()
        if canManageConsoles, selectedConsole == nil { search(.again) }
        await refreshNumbers()
        try? await Task.sleep(nanoseconds: 400_000_000)
    }
}
