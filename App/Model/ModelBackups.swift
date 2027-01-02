import Foundation
import GarlicCore

/// Backups of whole games, and saves that do not have to go to GarlicSaves twice.
extension Model {
    // MARK: Backups

    func lookForBackups() async {
        let found = await backupShelf.all()
        if found != backups { backups = found }
    }

    /// The backups of what came here in one transfer, newest first.
    func backups(of version: GameVersion) -> [GameBackup] {
        let ids = Set(version.entries.map(\.id))
        return backups.filter { $0.saves.contains { ids.contains($0.id) } }
    }
    /// Backups that nobody can go back to when these saves are gone.
    func backups(goingWith entries: [SaveEntry]) -> [GameBackup] {
        guard !backups.isEmpty else { return [] }
        let gone = Set(entries.map(\.id)), here = Set(downloads.map(\.id)).union(items.map(\.id)).subtracting(gone)
        return backups.filter { backup in backup.saves.contains { gone.contains($0.id) } && !backup.saves.contains { here.contains($0.id) } }
    }

    /// There is something to go back to, or to keep.
    func canBackUp(_ game: GameEntries) -> Bool { cloud.allowed || game.entries.contains { $0.editable != nil } }
    /// The save was edited, or a backup has it with edits.
    func canRestore(_ entry: SaveEntry) -> Bool { entry.edited != nil || backups.contains { $0.saves.contains { $0.id == entry.id } } }

    /// Keeps the edits of a game. Everything else is in the copy from the PS5 anyway.
    /// - Parameter spared: a backup that is just being used, however old it is.
    @discardableResult
    func keepBackup(_ version: GameVersion, _ reason: GameBackup.Reason, sparing spared: UUID? = nil) async throws -> GameBackups.Outcome {
        var sources: [GameBackups.Source] = []
        for entry in version.entries {
            // Without a folder there are no edits.
            guard let copy = entry.editable, let archive = line[copy.id].flatMap({ result(of: $0) }), let folder = try? await shelves.folder(of: copy.id) else { continue }
            sources.append(.init(id: entry.id, name: entry.title, slot: entry.slot, archive: archive, folder: folder, filled: await shelves.date(of: copy.id)))
        }
        // Saves of different games can come out of one file.
        let known = GameID.isPS5(version.game)
        let outcome = try await backupShelf.keep(sources, game: known ? version.game : version.id, title: known ? GameTitles.name(version.game) : "Added Saves", reason: reason, sparing: spared)
        if case .made(let backup) = outcome {
            log("Backup", "Kept a backup with \(backup.saves.count == 1 ? "1 edited save" : "\(backup.saves.count) edited saves").")
            await lookForBackups()
        }
        return outcome
    }

    /// - Parameter then: gets what went wrong, or nil.
    func backUpNow(_ version: GameVersion, then: @escaping @MainActor (String?) -> Void) {
        local { [self] in
            status = "Making a backup…"
            do {
                switch try await keepBackup(version, .person) {
                case .made: status = "Backup made."
                case .known: status = "This backup is there already."
                case .nothingEdited: status = "Nothing was edited."
                }
                then(nil)
            } catch {
                status = "No backup was made."
                then(error.localizedDescription)
            }
        }
    }

    /// Brings saves back to how they were in a backup. What is there now gets a backup of its own first.
    /// - Parameters:
    ///   - backup: nil for how they came. Saves that were not edited in the backup are like that, too.
    ///   - saves: only these. The others stay as they are.
    ///   - then: gets what went wrong, or nil.
    func restore(_ backup: GameBackup?, to version: GameVersion, _ saves: Set<UUID>, then: @escaping @MainActor (String?) -> Void) {
        guard !version.entries.contains(where: { saves.contains($0.id) && isLocked([$0]) }) else { return then("Wait until the job of these saves is done.") }
        restoring(then) { [self] in
            let entries = version.entries.filter { saves.contains($0.id) }
            guard !entries.isEmpty else { throw GarlicError.told("These saves are not on this \(Here.device) any more.") }
            var ready: [(copy: UUID, archive: URL, folder: URL, sum: String)] = []
            for one in backup?.saves ?? [] {
                guard let backup, let entry = entries.first(where: { $0.id == one.id }) else { continue }
                guard let copy = entry.editable, let archive = line[copy.id].flatMap({ result(of: $0) }) else { throw GarlicError.told("“\(entry.title)” is not decrypted any more. Decrypt it, then restore it again.") }
                _ = try await shelves.folder(of: copy.id)
                let place = try await backupShelf.copy(of: one.id, in: backup.id)
                ready.append((copy.id, archive, place.folder, place.sum))
            }
            try await keepBackup(version, .restore, sparing: backup?.id)
            for one in ready { try await shelves.restore(one.copy, copyOf: one.folder, sum: one.sum, archive: one.archive) }
            let done = Set(ready.map(\.copy))
            for entry in entries {
                guard let copy = entry.editable, !done.contains(copy.id), let archive = line[copy.id].flatMap({ result(of: $0) }), await !shelves.isGone(copy.id) else { continue }
                try await shelves.restore(copy.id, from: archive)
            }
        }
    }
    private func restoring(_ then: @escaping @MainActor (String?) -> Void, _ work: @escaping @MainActor () async throws -> Void) {
        local { [self] in
            defer { refreshLibrary() }
            status = "Restoring…"
            do {
                try await work()
                status = "Restored."
                then(nil)
            } catch {
                status = "Not everything was restored."
                then(error is CancellationError ? "This was stopped." : error.localizedDescription)
            }
        }
    }
    func show(_ backup: GameBackup) {
        Task {
            guard let folder = await backupShelf.place(of: backup.id) else { return }
            if await openInFiles(folder) { return }
            fileNotice = FileNotice(title: "Open the Files app", message: "Backups are in On My \(Here.device), GarlicTransfer, Backups.")
        }
    }

    /// - Parameter then: gets what went wrong, or nil.
    func delete(_ gone: [GameBackup], then: @escaping @MainActor (String?) -> Void = { _ in }) {
        Task {
            var trouble: String?
            for backup in gone { do { try await backupShelf.delete(backup.id) } catch { trouble = error.localizedDescription } }
            await lookForBackups()
            then(trouble)
        }
    }

    // MARK: Earlier copies

    /// Copies from the PS5 that are not the newest any more. A backup only holds the edited
    /// saves, so the copy with all the others has to stay as long as there is one.
    func earlierCopies(_ game: GameEntries) -> (free: [SaveEntry], needed: [GameVersion]) {
        let needed = game.earlier.filter { !backups(of: $0).isEmpty }, ids = Set(needed.map(\.id))
        return (game.earlier.filter { !ids.contains($0.id) }.flatMap(\.entries), needed)
    }
    /// What these versions take on the storage, with everything that was made from them.
    func room(of versions: [GameVersion]) -> Int64 {
        let ids = Set(versions.flatMap(\.entries).flatMap(\.copies).map(\.id))
        return library.parts.reduce(Int64(0)) { $0 + (ids.contains($1.id) ? $1.bytes : 0) }
    }

    // MARK: The same save again

    /// An earlier decrypted copy of exactly this file. Its edits do not count: what comes
    /// back is the save as the PS5 had it.
    func decryptedBefore(_ file: PS5File) -> WorkItem? {
        let same = Set(downloads.filter { $0.id != file.id && $0.sum == file.sum && $0.size == file.size }.map(\.id))
        guard !same.isEmpty else { return nil }
        return items.last { item in
            item.operation == .decrypt && item.isDone && item.passing != true && item.source.map(same.contains) == true && result(of: item).map { (try? ZipArchive($0)) != nil } == true
        }
    }

    /// A save the PS5 did not change since the last time shares its room with the older copy.
    func shareRoom(_ file: PS5File) async {
        guard let twin = downloads.first(where: { $0.id != file.id && $0.sum == file.sum && $0.size == file.size }) else { return }
        let new = url(of: file), old = url(of: twin)
        do {
            try await aside { try Disk.share(new, with: old, size: file.size, sha256: file.sum) }
            log("Files", "\(file.name) is the same as the copy from \(twin.arrived.formatted(date: .abbreviated, time: .shortened)). Both share their storage.")
        } catch { log("Files", "\(file.name) keeps its own storage. " + error.localizedDescription) }
    }
}
