import Foundation

/// Finds the saves in something a person picked in the Files app.
public enum SaveImport {
    public struct Found: Sendable, Equatable {
        public let name: String
        public let file: URL
    }

    private static let most = 512

    /// Takes something into a folder of the app. A folder becomes a ZIP, so that from here on it is treated like one.
    public static func take(_ source: URL, to place: URL) throws -> URL {
        try Disk.makeFolder(place)
        guard try URL(fileURLWithPath: source.path).resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            let target = place.appendingPathComponent(source.lastPathComponent)
            try Disk.copy(source, to: target)
            return target
        }
        let parts = try SaveFolder.parts(of: source), target = place.appendingPathComponent(source.lastPathComponent + ".zip")
        guard !parts.isEmpty else { throw GarlicError.told("“\(source.lastPathComponent)” is empty.") }
        try ZipArchive.pack(parts.map { ZipArchive.Item($0.path, $0.file, date: (try? $0.file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate) }, to: target)
        return target
    }
    /// How much there is to copy, in a file or in a whole folder.
    public static func bytes(of source: URL) -> Int64 {
        if let size = try? Disk.size(of: source) { return Int64(size) }
        return (try? SaveFolder.bytes(in: source)) ?? 0
    }

    /// Copies what was picked, because the other app may change it or take it away.
    public static func copy(_ source: URL, to staging: URL) throws -> URL {
        guard SafeName.isName(source.lastPathComponent) else { throw GarlicError.told("A file with this name cannot be added. Rename it first.") }
        try Disk.makeFolder(staging)
        let target = staging.appendingPathComponent(source.lastPathComponent)
        guard try Disk.size(of: source) > 0 else { throw GarlicError.told("“\(source.lastPathComponent)” is empty.") }
        try Disk.copy(source, to: target)
        try FileManager.default.setAttributes(Disk.unlockedOnce, ofItemAtPath: target.path)
        return target
    }

    /// Encrypted saves: one file, or a ZIP with any number of them.
    public static func images(in source: URL, staging: URL) throws -> [Found] {
        if PS5Image.isImage(source) { return [Found(name: source.lastPathComponent, file: source)] }
        guard ZipArchive.isZip(source) else { throw GarlicError.told("“\(source.lastPathComponent)” is not an encrypted PS5 save.") }
        let zip = try ZipArchive(source), files = zip.files.filter { !SaveFolder.isLeftover($0.name) }
        guard !files.contains(where: { $0.name.hasSuffix(SaveFolder.facts) }) else { throw GarlicError.told("“\(source.lastPathComponent)” is decrypted already. Add it as a decrypted save.") }
        guard !files.isEmpty, files.count <= most else { throw GarlicError.told("“\(source.lastPathComponent)” holds no saves, or too many.") }
        let folder = staging.appendingPathComponent("images", isDirectory: true)
        try zip.unpack(to: folder)
        var known = Set<String>()
        return try files.map { entry in
            let file = folder.appendingPathComponent(entry.name), name = file.lastPathComponent
            guard PS5Image.isImage(file) else { throw GarlicError.told("“\(name)” in this ZIP is not an encrypted PS5 save.") }
            guard known.insert(name.lowercased()).inserted else { throw GarlicError.told("This ZIP has two saves called “\(name)”.") }
            return Found(name: name, file: file)
        }
    }

    /// Decrypted saves in a ZIP. Each one becomes an archive of its own.
    public static func folders(in source: URL, staging: URL) throws -> [Found] {
        guard ZipArchive.isZip(source) else {
            throw GarlicError.told(PS5Image.isImage(source) ? "“\(source.lastPathComponent)” is encrypted. Decrypt it first." : "Pick a ZIP with a whole decrypted save. To change one file, replace it inside its save.")
        }
        let zip = try ZipArchive(source), paths = zip.files.map(\.name).filter { !SaveFolder.isLeftover($0) }
        let homes = try SaveFolder.homes(in: paths)
        guard !homes.isEmpty, homes.count <= most else { throw GarlicError.told("“\(source.lastPathComponent)” has no complete decrypted save. It needs chives.json and the folder sce_sys.") }
        // A file that belongs to no save would get lost without a word.
        if let stray = paths.first(where: { path in !homes.contains { path.hasPrefix($0) } }) { throw GarlicError.told("“\(stray)” in this ZIP belongs to none of its saves.") }
        let folder = staging.appendingPathComponent("folders", isDirectory: true)
        try zip.unpack(to: folder)
        var known = Set<String>()
        return try homes.enumerated().map { index, home in
            let save = SaveFolder(url: folder.appendingPathComponent(home, isDirectory: true))
            _ = try save.sfo()
            let own = home.split(separator: "/").last.map(String.init) ?? source.deletingPathExtension().lastPathComponent
            var name = SafeName.make(own, atMost: 48)
            if !known.insert(name.lowercased()).inserted { name += " \(index + 1)" }
            let archive = staging.appendingPathComponent("save-\(index).zip")
            try save.pack(to: archive)
            return Found(name: name, file: archive)
        }
    }
}

/// Makes a save for another region of its game.
public enum RegionChange {
    /// What a save has to say about its region: its game, and the key the game checks.
    public struct Sample: Sendable, Equatable {
        public let game: String
        public let key: Data
    }

    public static func isKey(_ key: Data) -> Bool { key.count == 96 || key.count == 1024 }
    /// What an encrypted file leaves in a decrypted save. It does not fit another version.
    static let leftovers = ["PS5IMAGE", "PS5PARAM", "PS5KEY", "PS5PARAM_SIZE"]

    /// Looks into an archive without unpacking it.
    public static func sample(_ archive: URL) throws -> Sample {
        let zip = try ZipArchive(archive), homes = try SaveFolder.homes(in: zip.files.map(\.name))
        guard homes.count == 1, let facts = zip.files.first(where: { $0.name == homes[0] + SaveFolder.facts }), let key = zip.files.first(where: { $0.name == homes[0] + SaveFolder.key }),
              let game = try ParamSFO(zip.data(facts)).game else { throw GarlicError.told("Pick a ZIP with one decrypted PS5 save.") }
        let bytes = try zip.data(key)
        guard isKey(bytes) else { throw GarlicError.told("The key of this save is damaged.") }
        return Sample(game: game, key: bytes)
    }

    /// The same from any archive that somebody picked for its key. It may hold several saves, and
    /// they do not have to be complete.
    /// - Parameter wanted: the version of the game the key is needed for.
    public static func sample(_ archive: URL, of wanted: String) throws -> Sample {
        let zip = try ZipArchive(archive), files = Dictionary(zip.files.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var other: String?
        for file in zip.files where file.name == SaveFolder.facts || file.name.hasSuffix("/" + SaveFolder.facts) {
            guard let key = files[file.name.dropLast(SaveFolder.facts.count) + SaveFolder.key], let game = try? ParamSFO(zip.data(file)).game else { continue }
            guard game == wanted else { other = other ?? game; continue }
            let bytes = try zip.data(key)
            guard isKey(bytes) else { throw GarlicError.told("The key of this save is damaged.") }
            return Sample(game: game, key: bytes)
        }
        throw GarlicError.told(other.map { "This save is from \($0), and it has to be from \(wanted)." } ?? "There is no save in this file that can be used.")
    }

    /// - Parameter key: the key of a save that this game made in the new region. Without it the
    ///   save keeps its own key, which many games accept.
    public static func apply(_ target: String, key: Data?, to archive: URL, staging: URL, result: URL) throws {
        let save = try SaveFolder.unpack(archive, to: staging)
        guard let game = try save.sfo().game else { throw ParamSFO.damaged }
        guard game != target else { throw GarlicError.told("This save is for that version already.") }
        let files = FileManager.default
        // Every description in the save names the game, not only the main one.
        for part in try SaveFolder.parts(of: save.url) where part.path.lowercased().hasSuffix("param.sfo") {
            let old = try ParamSFO(at: part.file)
            guard old.game == game else { throw GarlicError.told("This save names two different games, so its region cannot be changed.") }
            try old.moved(to: target).bytes.write(to: part.file)
        }
        let notes = save.url.appendingPathComponent(SaveFolder.notes)
        guard var facts = try JSONSerialization.jsonObject(with: Data(contentsOf: notes)) as? [String: Any], facts["title_id"] as? String == game else {
            throw GarlicError.told("The notes of this save are for another game.")
        }
        facts["title_id"] = target
        try JSONSerialization.data(withJSONObject: facts, options: .sortedKeys).write(to: notes)
        if let key {
            guard isKey(key) else { throw GarlicError.told("The key of the other save is damaged.") }
            try key.write(to: save.url.appendingPathComponent(SaveFolder.key))
        }
        // These belong to the old encrypted file. GarlicSaves makes new ones.
        for name in leftovers { try? files.removeItem(at: save.url.appendingPathComponent(name)) }
        try save.pack(to: result)
    }
}
