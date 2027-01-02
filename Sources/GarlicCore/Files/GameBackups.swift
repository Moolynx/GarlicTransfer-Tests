import Foundation

/// A whole game the way it was at one moment. It only holds the edited saves. All others
/// are as they came from the PS5, and that copy is still here.
public struct GameBackup: Codable, Identifiable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable { case upload, person, restore }

    public struct Save: Codable, Identifiable, Equatable, Sendable {
        /// The save it was made from.
        public let id: UUID
        public let name: String
        /// How many of its files were edited, and how much they are.
        public let files: Int
        public let bytes: Int64
        let sum: String
        let folder: String
        /// Their names. Backups from before 1.7.0 only have the number.
        public var edited: [String]?
    }

    public let id: UUID
    public let game: String
    public let date: Date
    public let reason: Reason
    public let saves: [Save]
    /// Below the documents of this app.
    let path: [String]

    /// What it takes on the storage as long as the saves themselves are here, too.
    public var bytes: Int64 { saves.reduce(0) { $0 + $1.bytes } }
}

/// The Backups folder in the Files app: a folder for every backup, with normal files in it.
///
/// They share their room on the storage with the saves, so only edited files take any. The app
/// only ever deletes a backup when there are ten newer ones of the game.
public actor GameBackups {
    public static let most = 10

    /// A save as it is now, and the archive it came out of.
    public struct Source: Sendable {
        let id: UUID
        let name: String, slot: String
        let archive: URL, folder: URL
        let filled: Date?

        public init(id: UUID, name: String, slot: String, archive: URL, folder: URL, filled: Date?) {
            (self.id, self.name, self.slot) = (id, name, slot)
            (self.archive, self.folder, self.filled) = (archive, folder, filled)
        }
    }
    public enum Outcome: Equatable, Sendable {
        case made(GameBackup)
        /// There is one with exactly the same edits already.
        case known(GameBackup)
        case nothingEdited
    }

    private let documents: URL
    private let notes: URL
    private var list: [GameBackup] = []
    private let files = FileManager.default

    /// - Parameter home: a private folder, for the notes.
    public init(documents: URL, home: URL) {
        self.documents = documents.standardizedFileURL
        notes = home.appendingPathComponent("game-backups.json")
        if let data = try? Data(contentsOf: notes), let known = try? JSONDecoder().decode([GameBackup].self, from: data) { list = known }
    }

    private func url(_ backup: GameBackup) -> URL { backup.path.reduce(documents) { $0.appendingPathComponent($1, isDirectory: true) } }
    private func write() throws { try JSONEncoder().encode(list).write(to: notes, options: .atomic) }

    /// All backups that are still where the app put them, newest first.
    public func all() -> [GameBackup] {
        list.filter { files.fileExists(atPath: url($0).path) }.sorted { $0.date > $1.date }
    }

    /// Where a backup is, to show it in the Files app.
    public func place(of id: UUID) -> URL? { list.first { $0.id == id }.map(url) }

    /// The folder of one save in a backup, and what its edits have to add up to.
    public func copy(of save: UUID, in id: UUID) throws -> (folder: URL, sum: String) {
        guard let backup = list.first(where: { $0.id == id }), let one = backup.saves.first(where: { $0.id == save }) else { throw GarlicError.told("This backup no longer exists.") }
        let folder = url(backup).appendingPathComponent(one.folder, isDirectory: true)
        guard files.fileExists(atPath: folder.path) else { throw GarlicError.told("“\(one.name)” is no longer in this backup. It was moved or deleted in the Files app.") }
        return (folder, one.sum)
    }

    /// Keeps the edited saves of a game, unless there is a backup of the game with the same edits.
    /// - Parameters:
    ///   - sources: the decrypted saves that came here together.
    ///   - title: the name of the game, for its folder.
    ///   - spared: a backup that stays, however old it is.
    @discardableResult
    public func keep(_ sources: [Source], game: String, title: String, reason: GameBackup.Reason, sparing spared: UUID? = nil, at date: Date = Date()) throws -> Outcome {
        var edited: [(source: Source, save: GameBackup.Save)] = [], names = Set<String>()
        for source in sources {
            let changes = try SaveChanges.compare(archive: source.archive, folder: source.folder, extracted: source.filled)
            guard !changes.isEmpty else { continue }
            let plain = SafeName.make(source.slot.lowercased().hasPrefix("sdimg_") ? String(source.slot.dropFirst(6)) : source.slot, atMost: 120)
            var name = plain, number = 1
            while !names.insert(name.lowercased()).inserted { number += 1; name = "\(plain) \(number)" }
            edited.append((source, .init(id: source.id, name: source.name, files: changes.count, bytes: changes.reduce(0) { $0 + Int64($1.after) },
                                         sum: try SaveChanges.sum(changes, in: source.folder), folder: name,
                                         edited: changes.map { $0.path.split(separator: "/").last.map(String.init) ?? $0.path })))
        }
        guard !edited.isEmpty else { return .nothingEdited }
        let mine = all().filter { $0.game == game }, wanted = Dictionary(uniqueKeysWithValues: edited.map { ($0.source.id, $0.save.sum) })
        if let same = mine.first(where: { Dictionary($0.saves.map { ($0.id, $0.sum) }, uniquingKeysWith: { $1 }) == wanted }) { return .known(same) }

        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd HH.mm"
        let shelf = [SaveShelves.Shelf.backups.rawValue, SafeName.make(GameID.isPS5(game) ? "\(title) - \(game)" : title, atMost: 120)], name = day.string(from: date)
        let folder = shelf.reduce(documents) { $0.appendingPathComponent($1, isDirectory: true) }
        var target = name, number = 1
        while files.fileExists(atPath: folder.appendingPathComponent(target).path) { number += 1; target = "\(name) \(number)" }
        let place = folder.appendingPathComponent(target, isDirectory: true), backup = GameBackup(id: UUID(), game: game, date: date, reason: reason, saves: edited.map(\.save), path: shelf + [target])
        let old = mine.dropFirst(Self.most - 1).filter { $0.id != spared }, before = list
        do {
            try Disk.makeFolder(place)
            for (source, save) in edited {
                try Task.checkCancellation()
                // Looks at every file, because a link could lead anywhere.
                _ = try SaveFolder.parts(of: source.folder)
                try files.copyItem(at: source.folder, to: place.appendingPathComponent(save.folder, isDirectory: true))
            }
            list = list.filter { one in files.fileExists(atPath: url(one).path) && !old.contains { $0.id == one.id } } + [backup]
            try write()
        } catch {
            list = before
            try? files.removeItem(at: place)
            throw error
        }
        for one in old { try? files.removeItem(at: url(one)) }
        return .made(backup)
    }

    public func delete(_ id: UUID) throws {
        guard let backup = list.first(where: { $0.id == id }) else { return }
        let place = url(backup), folder = place.deletingLastPathComponent()
        if files.fileExists(atPath: place.path) { try files.removeItem(at: place) }
        if (try? files.contentsOfDirectory(atPath: folder.path))?.allSatisfy({ $0 == ".DS_Store" }) == true { try? files.removeItem(at: folder) }
        list.removeAll { $0.id == id }
        try write()
    }
}
