import Foundation

/// The files of a save no longer fit in the image the PS5 made for it.
public struct SaveTooFull: LocalizedError, Sendable {
    public let files: Int64
    public let image: Int64
    public var errorDescription: String? {
        func size(_ bytes: Int64) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }
        return "The files in this save (\(size(files))) no longer fit in its PS5 save (\(size(image))). Put back smaller files, or use a larger save slot."
    }
}

/// A decrypted save: the files of the game, `sce_sys` with what the PS5 needs,
/// and `chives.json` with the notes GarlicSaves needs to encrypt it again.
public struct SaveFolder: Sendable, Equatable {
    static let facts = "sce_sys/param.sfo", key = "sce_sys/keystone", notes = "chives.json"

    public let url: URL

    struct Notes: Decodable {
        let schema_version: Int?
        let platform: String?
        let title_id: String?
        let encrypted_name: String?
        let original_image_size_bytes: Int64?
    }

    // MARK: Finding

    struct Part {
        let path: String
        let file: URL
        let size: Int
    }

    /// Finder and the Files app leave these behind. They are not part of a save.
    static func isLeftover(_ path: String) -> Bool {
        let names = path.split(separator: "/")
        return names.first == "__MACOSX" || names.last == ".DS_Store" || names.last?.hasPrefix("._") == true
    }

    /// What the files of a save have to be read for.
    public static func bytes(in folder: URL) throws -> Int64 { try parts(of: folder).reduce(0) { $0 + Int64($1.size) } }

    /// Every file below a folder. A link could lead anywhere, so it is refused.
    static func parts(of folder: URL) throws -> [Part] {
        let wanted: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        let base = folder.standardizedFileURL.path + "/"
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: wanted) else { throw GarlicError.told("The folder of this save no longer exists.") }
        var parts: [Part] = []
        for case let file as URL in walker {
            try Task.checkCancellation()
            let facts = try file.resourceValues(forKeys: Set(wanted)), place = file.standardizedFileURL.path
            guard facts.isSymbolicLink != true, facts.isDirectory == true || facts.isRegularFile == true, place.hasPrefix(base) else {
                throw GarlicError.told("“\(file.lastPathComponent)” is not a normal file, so it cannot be in a save.")
            }
            let path = String(place.dropFirst(base.count))
            if facts.isDirectory == true || isLeftover(path) { continue }
            guard parts.count < 10_000 else { throw GarlicError.told("This folder has more than 10,000 files. That is not one save.") }
            parts.append(Part(path: path, file: file, size: facts.fileSize ?? 0))
        }
        return parts.sorted { $0.path < $1.path }
    }

    /// The complete saves in a list of paths, each as the folder it is in ("" for the top).
    static func homes(in paths: [String]) throws -> [String] {
        let all = Set(paths)
        let homes = paths.filter { $0 == facts || $0.hasSuffix("/" + facts) }.map { String($0.dropLast(facts.count)) }.filter { all.contains($0 + key) && all.contains($0 + notes) }.sorted()
        for home in homes where homes.contains(where: { $0 != home && home.hasPrefix($0) }) { throw GarlicError.told("One of these saves is inside another one.") }
        return homes
    }

    /// Every complete save in a folder, however deep.
    public static func all(in folder: URL) throws -> [SaveFolder] {
        let homes = try homes(in: parts(of: folder).map(\.path))
        guard !homes.isEmpty else { throw GarlicError.told("There is no complete save here. It needs chives.json and the folder sce_sys.") }
        return homes.map { SaveFolder(url: $0.isEmpty ? folder : folder.appendingPathComponent(String($0.dropLast()), isDirectory: true)) }
    }

    /// The one save in a folder. Files next to it would be lost, so there must not be any.
    public static func one(in folder: URL) throws -> SaveFolder {
        let paths = try parts(of: folder).map(\.path), homes = try homes(in: paths)
        guard homes.count == 1, paths.allSatisfy({ $0.hasPrefix(homes[0]) }) else { throw GarlicError.told("This should be exactly one decrypted save.") }
        return SaveFolder(url: homes[0].isEmpty ? folder : folder.appendingPathComponent(String(homes[0].dropLast()), isDirectory: true))
    }

    /// Unpacks an archive that holds one save.
    public static func unpack(_ archive: URL, to folder: URL) throws -> SaveFolder {
        try ZipArchive(archive).unpack(to: folder)
        return try one(in: folder)
    }

    // MARK: What it says about itself

    public func sfo() throws -> ParamSFO { try ParamSFO(at: url.appendingPathComponent(Self.facts)) }

    private static func read(_ notes: Data) -> Notes? { try? JSONDecoder().decode(Notes.self, from: notes) }

    var written: Notes? {
        let file = url.appendingPathComponent(Self.notes)
        return (try? Disk.start(of: file, 1 << 20)).flatMap(Self.read)
    }

    /// Edits that no longer fit would only fail on the server, after the whole upload.
    /// Archives that do not say how big their save is are left alone.
    public static func checkRoom(in archive: URL) throws {
        guard let room = try room(in: archive), room.files > room.image else { return }
        throw SaveTooFull(files: room.files, image: room.image)
    }

    static func room(in archive: URL) throws -> (files: Int64, image: Int64)? {
        let zip = try ZipArchive(archive), own = zip.files.filter { $0.name == notes || $0.name.hasSuffix("/" + notes) }
        guard own.count == 1, let image = read(try zip.data(own[0]))?.original_image_size_bytes, image > 0 else { return nil }
        return (zip.files.reduce(0) { $0 + ($1.name == own[0].name ? 0 : Int64($1.size)) }, image)
    }

    // MARK: Packing

    /// The save as the archive GarlicSaves wants, with nothing above it.
    /// - Parameter dates: when its files were last saved. Without them, the same files always make the same archive.
    public func pack(to archive: URL, dates: [String: Date] = [:]) throws {
        try ZipArchive.pack(Self.parts(of: url).map { ZipArchive.Item($0.path, $0.file, date: dates[$0.path]) }, to: archive, smaller: true)
    }

    /// Several saves in one archive, each in a folder of its own.
    public static func pack(_ saves: [(name: String, folder: URL)], to archive: URL) throws {
        var items: [ZipArchive.Item] = []
        for save in saves { items += try parts(of: one(in: save.folder).url).map { ZipArchive.Item(save.name + "/" + $0.path, $0.file) } }
        try ZipArchive.pack(items, to: archive, smaller: true)
    }

    /// The encrypted file that comes back for a save.
    public struct Image: Codable, Sendable, Equatable {
        public let name: String
        public let size: Int
    }

    /// Puts small saves of one game into a single archive, so GarlicSaves can
    /// encrypt them in one go. Each has a folder called like its encrypted file.
    /// - Returns: what will come back for each save that fits. Empty when the first one has to go by itself.
    public static func packTogether(_ archives: [(id: UUID, file: URL)], staging: URL, to archive: URL) throws -> [UUID: Image] {
        var images: [UUID: Image] = [:], items: [ZipArchive.Item] = [], game: String?, left = Together.bytes
        for (id, file) in archives.prefix(Together.most) {
            try Task.checkCancellation()
            guard let save = try? unpack(file, to: staging.appendingPathComponent(id.uuidString, isDirectory: true)), let notes = save.written,
                  notes.schema_version == 1, notes.platform == "PS5", let name = notes.encrypted_name, PS5Image.isSlot(name),
                  let size = notes.original_image_size_bytes, (4097...Int64(Together.bytes)).contains(size), let its = try save.sfo().game, game == nil || game == its,
                  !images.values.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
                if images.isEmpty { return [:] }
                continue
            }
            let parts = try parts(of: save.url), files = parts.reduce(0) { $0 + ($1.path == Self.notes ? 0 : $1.size) }
            // What the archive needs for every file, on top of the file itself.
            let cost = parts.reduce(0) { $0 + $1.size + 128 + 2 * (name.utf8.count + 1 + $1.path.utf8.count) }
            guard files <= size, max(cost, Int(size)) <= left else {
                if images.isEmpty { return [:] }
                continue
            }
            left -= max(cost, Int(size))
            game = its
            images[id] = Image(name: name, size: Int(size))
            items += parts.map { ZipArchive.Item(name + "/" + $0.path, $0.file) }
        }
        guard images.count > 1 else { return [:] }
        try ZipArchive.pack(items, to: archive, smaller: true)
        return images
    }
}

/// Small saves can share one job. A large one goes alone, so that a refusal of
/// it never takes the small ones with it.
public enum Together {
    public static let most = 20
    public static let bytes = 64 * 1024 * 1024

    public struct Candidate: Sendable {
        public let id: UUID
        /// Only saves of the same group may share a job.
        public let group: String
        public let name: String
        public let size: Int
        public init(id: UUID, group: String, name: String, size: Int) {
            self.id = id
            self.group = group
            self.name = name
            self.size = size
        }
        fileprivate var fits: Bool { PS5Image.isSlot(name) && size > 4096 }
    }

    /// The save `first` and whatever can travel with it, in order.
    public static func pick(_ first: UUID, from all: [Candidate]) -> [UUID] {
        guard let leader = all.first(where: { $0.id == first }), leader.fits, leader.size < bytes else { return [first] }
        // GarlicSaves unpacks every save into a folder. "slot" and "slot.bin" would end up in the same one.
        func folder(_ name: String) -> String { name.lowercased().hasSuffix(".bin") ? String(name.lowercased().dropLast(4)) : name.lowercased() }
        var picked = [first], folders: Set = [folder(leader.name)], left = bytes - leader.size - 1024
        for other in all where other.id != first && other.group == leader.group && other.fits {
            guard picked.count < most, other.size + 1024 <= left, folders.insert(folder(other.name)).inserted else { continue }
            picked.append(other.id)
            left -= other.size + 1024
        }
        return picked
    }

    /// Exactly the names that were sent have to come back.
    public static func check(_ came: [String], for sent: [String]) throws {
        guard came.sorted() == sent.sorted(), Set(sent).count == sent.count else { throw GarlicError.told("GarlicSaves returned other saves than it received. Your saves are unchanged.") }
    }
}
