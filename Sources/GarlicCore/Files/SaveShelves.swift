import Foundation

/// The folders of this app in the Files app.
///
/// What is in them belongs to the person, who may move, rename or delete it at any
/// time. So the app notes where it put something, and never puts it there a second
/// time. Decrypted saves are edited right in these folders. Of everything else, the
/// app keeps its own copy.
public actor SaveShelves {
    public enum Shelf: String, CaseIterable, Sendable {
        case downloads = "Downloads"
        case decrypted = "Decrypted"
        case encrypted = "Encrypted"
        /// Kept by GameBackups.
        case backups = "Backups"
    }

    private struct Place: Codable {
        /// Below the documents of this app. Empty once the app took it away.
        var path: [String]
        var date: Date
    }

    private let documents: URL
    private let notes: URL
    private let staging: URL
    private var places: [UUID: Place] = [:]
    private let files = FileManager.default

    /// - Parameter home: a private folder, for the notes and for things that are not complete yet.
    public init(documents: URL, home: URL) {
        self.documents = documents.standardizedFileURL
        notes = home.appendingPathComponent("files.json")
        staging = home.appendingPathComponent("Shelving", isDirectory: true)
        if let data = try? Data(contentsOf: notes), let known = try? JSONDecoder().decode([UUID: Place].self, from: data) { places = known }
    }

    /// Makes the folders, so the Files app shows them before there is anything in them.
    public func prepare() throws {
        try? files.removeItem(at: staging)
        for shelf in Shelf.allCases { try Disk.makeFolder(documents.appendingPathComponent(shelf.rawValue, isDirectory: true)) }
    }

    private func write() throws { try JSONEncoder().encode(places).write(to: notes, options: .atomic) }

    // MARK: Finding

    /// Whether this was put there once, no matter what happened to it since.
    public func knows(_ id: UUID) -> Bool { places[id] != nil }

    private func url(_ place: Place) -> URL? { place.path.isEmpty ? nil : place.path.reduce(documents) { $0.appendingPathComponent($1) } }

    /// Where something is now. Nil when the person moved or deleted it. A link could lead anywhere, so it does not count.
    private func found(_ id: UUID) -> URL? {
        guard let place = places[id], let url = url(place), files.fileExists(atPath: url.path) else { return nil }
        var step = documents
        for name in place.path {
            step.appendPathComponent(name)
            if (try? step.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != false { return nil }
        }
        return url
    }

    /// The folder of a decrypted save.
    public func folder(of id: UUID) throws -> URL {
        guard let url = found(id), (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            throw GarlicError.told("The folder of this save is not in the Files app any more. Put it back, or decrypt the save again.")
        }
        return url
    }

    /// It was there, and now it is not.
    public func isGone(_ id: UUID) -> Bool {
        guard let place = places[id], let url = url(place) else { return false }
        return !files.fileExists(atPath: url.path)
    }

    /// When the folder of a decrypted save was filled. Anything newer in it is a change.
    public func date(of id: UUID) -> Date? { places[id]?.date }

    // MARK: Putting there

    /// "Name", then "Name 2" and so on, because two saves can have the same name.
    private func free(_ name: String, in folder: URL) -> URL {
        var number = 1
        while true {
            let url = folder.appendingPathComponent(number == 1 ? name : "\(name) \(number)")
            if !files.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }

    private func put(_ id: UUID, _ thing: URL, on shelf: Shelf, in folders: [String], as name: String) throws {
        let folder = ([shelf.rawValue] + folders.map { SafeName.make($0) }).reduce(documents) { $0.appendingPathComponent($1, isDirectory: true) }
        try Disk.makeFolder(folder)
        let target = free(SafeName.make(name, atMost: 200), in: folder)
        try files.moveItem(at: thing, to: target)
        places[id] = Place(path: Array(target.standardizedFileURL.pathComponents.dropFirst(documents.pathComponents.count)), date: Date())
        do { try write() } catch {
            places[id] = nil
            try? files.removeItem(at: target)
            throw error
        }
    }

    private func stage() throws -> URL {
        try Disk.makeFolder(staging)
        return staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    /// Copies a file there. The storage only holds it once, until one of the two changes.
    public func copy(_ id: UUID, _ file: URL, to shelf: Shelf, in folders: [String], as name: String) throws {
        guard !knows(id) else { return }
        let copy = try stage()
        defer { try? files.removeItem(at: copy) }
        try files.copyItem(at: file, to: copy)
        try? files.setAttributes(Disk.unlockedOnce, ofItemAtPath: copy.path)
        try put(id, copy, on: shelf, in: folders, as: name)
    }

    /// Puts a decrypted save there, to be looked at and edited.
    /// - Parameter folder: the save when it is unpacked already. It moves.
    public func open(_ id: UUID, _ archive: URL, folder: URL? = nil, in folders: [String], as name: String) throws {
        guard !knows(id) else { return }
        if let folder, (try? put(id, folder, on: .decrypted, in: folders, as: name)) != nil { return }
        let fresh = try stage()
        defer { try? files.removeItem(at: fresh) }
        try put(id, SaveFolder.unpack(archive, to: fresh).url, on: .decrypted, in: folders, as: name)
    }

    /// Puts another folder in the place of a decrypted save. Only a complete one gets here.
    private func exchange(_ folder: URL, with fresh: URL) throws {
        let old = try stage()
        defer { try? files.removeItem(at: old) }
        try files.moveItem(at: folder, to: old)
        do { try files.moveItem(at: fresh, to: folder) } catch {
            try? files.moveItem(at: old, to: folder)
            throw error
        }
    }

    /// Undoes everything that was changed in a decrypted save. Only the files that were edited
    /// come out of the archive. The others go on sharing their room with the backups.
    public func restore(_ id: UUID, from archive: URL) throws {
        let folder = try folder(of: id), fresh = try stage(), staging = try stage(), filled = places[id]?.date
        defer { for one in [fresh, staging] { try? files.removeItem(at: one) } }
        do {
            _ = try SaveFolder.parts(of: folder)
            let changes = try SaveChanges.compare(archive: archive, folder: folder, extracted: filled)
            guard !changes.isEmpty else { return }
            try files.copyItem(at: folder, to: fresh)
            for change in changes { try SaveFiles.restore(change.path, in: fresh, from: archive, staging: staging) }
            guard try SaveChanges.compare(archive: archive, folder: fresh, extracted: nil).isEmpty, try SaveFolder.one(in: fresh).url == fresh else { throw GarlicError.told("Not the same") }
            try exchange(folder, with: fresh)
        } catch is CancellationError { throw CancellationError() } catch {
            // Something in the folder is in the way, so all of it is made again.
            try? files.removeItem(at: fresh)
            try exchange(folder, with: SaveFolder.unpack(archive, to: fresh).url)
        }
        places[id]?.date = Date()
        try write()
    }

    /// Brings back the copy of a decrypted save that is in a backup, with its edits.
    /// - Parameter sum: what the edits add up to. A backup that somebody changed is not used.
    public func restore(_ id: UUID, copyOf backup: URL, sum: String, archive: URL) throws {
        let folder = try folder(of: id), fresh = try stage()
        defer { try? files.removeItem(at: fresh) }
        _ = try SaveFolder.parts(of: backup)
        try files.copyItem(at: backup, to: fresh)
        let changes = try SaveChanges.compare(archive: archive, folder: fresh, extracted: nil)
        guard try SaveChanges.sum(changes, in: fresh) == sum else { throw GarlicError.told("This backup was changed or damaged in the Files app, so nothing was restored.") }
        try exchange(folder, with: fresh)
        // The edits still have to show as edits, whatever the dates of the files are.
        places[id]?.date = .distantPast
        try write()
        let now = Date()
        guard (try? Self.markAsNewer(changes, in: folder, than: now, archive: archive)) == true else { return }
        places[id]?.date = now
        try write()
    }

    /// Gives the edited files of a folder a newer date than the note about it. Then the others
    /// do not have to be read again each time somebody looks for edits.
    /// - Returns: whether it worked.
    private static func markAsNewer(_ changes: [SaveChange], in folder: URL, than date: Date, archive: URL) throws -> Bool {
        Thread.sleep(forTimeInterval: 0.03)
        let files = FileManager.default
        for change in changes where change.kind != .removed {
            let file = try SaveFiles.url(change.path, in: folder)
            // The date the file has stays. That it was written down again is what counts as new.
            guard let saved = try files.attributesOfItem(atPath: file.path)[.modificationDate] as? Date else { return false }
            try files.setAttributes([.modificationDate: saved], ofItemAtPath: file.path)
        }
        return try SaveChanges.compare(archive: archive, folder: folder, extracted: date) == changes
    }

    // MARK: Taking away

    /// Takes something away, and the folders around it when nothing else is in them.
    public func remove(_ id: UUID) throws {
        guard let place = places[id] else { return }
        if var url = found(id) {
            try files.removeItem(at: url)
            for _ in place.path.dropFirst(2) {
                url.deleteLastPathComponent()
                let left = (try? files.contentsOfDirectory(atPath: url.path)) ?? ["?"]
                guard left.allSatisfy({ $0 == ".DS_Store" }) else { break }
                try? files.removeItem(at: url)
            }
        }
        // The note stays, or the next start would put it there again if something went wrong after this.
        places[id]?.path = []
        try write()
    }

    /// Forgets everything the app does not have any more.
    public func keepOnly(_ ids: Set<UUID>) {
        guard places.keys.contains(where: { !ids.contains($0) }) else { return }
        places = places.filter { ids.contains($0.key) }
        try? write()
    }
}
