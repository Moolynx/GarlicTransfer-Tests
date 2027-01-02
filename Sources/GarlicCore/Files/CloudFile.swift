import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// All saves of a game in one file, the way GarlicSaves keeps them in the cloud: a few words about
/// them, the encrypted saves one after the other, and a checksum. GarlicTransfer for Mac and PC
/// reads and writes the same files.
public enum CloudFile {
    /// GarlicSaves takes no more than this.
    public static let largest: Int64 = 25_000_000_000
    /// It takes them in parts of this size.
    public static let part = 32 * 1024 * 1024
    static let mark = Data("GS1!".utf8)
    static let longestHead = 1024 * 1024

    public struct Slot: Codable, Equatable, Sendable {
        public let name: String
        public let size: Int64
    }
    /// What is written at the start.
    public struct Head: Codable, Equatable, Sendable {
        public let title: String
        /// Not the account itself, only a fingerprint of it.
        public let owner: String
        public let files: [Slot]

        public var bytes: Int64 { files.reduce(0) { $0 + $1.size } }
        public func belongs(to account: String) -> Bool { owner == CloudFile.owner(account) }
    }
    /// A save that came out of a backup.
    public struct Save: Equatable, Sendable {
        public let name: String
        public let file: URL
        public let size: UInt64
        public let sha256: String
    }

    static func owner(_ account: String) -> String { Data(SHA256.hash(data: Data(account.lowercased().utf8))).hexText }

    private static func check(_ head: Head) throws {
        var names = Set<String>(), left = largest
        guard GameID.isPS5(head.title), (1...2048).contains(head.files.count) else { throw GarlicError.told("This is not a backup of a PS5 game.") }
        for file in head.files {
            guard PS5Image.isSlot(file.name), names.insert(file.name.lowercased()).inserted, file.size > 0, file.size <= left else { throw GarlicError.told("This backup contains saves of an unknown type.") }
            left -= file.size
        }
    }

    // MARK: Making one

    /// What the start will say. Nothing is read but the sizes.
    public static func head(_ files: [(name: String, file: URL)], game: String, account: String) throws -> Head {
        guard AccountID.belongsToSomebody(account) else { throw GarlicError.told("The account of these saves is unknown.") }
        let head = Head(title: game, owner: owner(account), files: try files.map { Slot(name: $0.name, size: Int64(try Disk.size(of: $0.file))) })
        try check(head)
        guard try size(head) <= largest else { throw GarlicError.told("This game is larger than 25 GB. A cloud backup cannot be that large.") }
        return head
    }
    /// How long the whole file is.
    public static func size(_ head: Head) throws -> Int64 { Int64(try start(head).count) + head.bytes + 32 }

    private static func start(_ head: Head) throws -> Data {
        let writer = JSONEncoder()
        writer.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let words = try writer.encode(head)
        guard words.count <= longestHead else { throw GarlicError.told("This game has too many saves for a cloud backup.") }
        return mark + withUnsafeBytes(of: UInt32(words.count).bigEndian) { Data($0) } + words
    }

    public static func partName(_ index: Int) -> String { "part-\(index)" }
    public static func parts(_ size: Int64, _ length: Int = part) -> Int { Int((size + Int64(length) - 1) / Int64(length)) }

    /// Writes the file in parts, because that is how it is sent. Each part goes as soon as it arrived.
    /// - Returns: how long all of it is.
    public static func write(_ head: Head, _ files: [URL], into folder: URL, part length: Int = part) throws -> Int64 {
        guard files.count == head.files.count else { throw GarlicError.told("This backup contains saves of an unknown type.") }
        try Disk.makeFolder(folder)
        let parts = Parts(folder, length)
        defer { parts.close() }
        var hash = SHA256()
        func add(_ bytes: Data) throws { hash.update(data: bytes); try parts.write(bytes) }
        try add(try start(head))
        for (file, slot) in zip(files, head.files) { try Disk.read(file, size: Int(slot.size)) { try add($0) } }
        try parts.write(Data(hash.finalize()))
        return parts.all
    }
    private final class Parts {
        private let folder: URL, length: Int
        private var file: FileHandle?, room = 0, index = 0
        private(set) var all: Int64 = 0

        init(_ folder: URL, _ length: Int) { (self.folder, self.length) = (folder, length) }
        func close() { try? file?.close(); file = nil }
        func write(_ bytes: Data) throws {
            var rest = bytes[...]
            while !rest.isEmpty {
                if room == 0 {
                    close()
                    let place = folder.appendingPathComponent(CloudFile.partName(index))
                    guard FileManager.default.createFile(atPath: place.path, contents: nil, attributes: Disk.unlockedOnce) else { throw GarlicError.told("This \(Here.device) could not make a new file. Check its free space.") }
                    file = try FileHandle(forWritingTo: place)
                    (room, index) = (length, index + 1)
                }
                let piece = rest.prefix(room)
                try file?.write(contentsOf: piece)
                room -= piece.count
                all += Int64(piece.count)
                rest = rest.dropFirst(piece.count)
            }
        }
    }

    // MARK: Reading one

    /// Reads the start.
    /// - Returns: nil when more bytes are needed.
    public static func head(_ bytes: Data) throws -> (head: Head, length: Int)? {
        let bytes = Data(bytes)
        guard bytes.count >= 8 else { return nil }
        guard bytes.prefix(4) == mark else { throw GarlicError.told("This is not a backup that GarlicTransfer can read.") }
        let count = bytes[4..<8].reduce(0) { $0 << 8 | Int($1) }
        guard (1...longestHead).contains(count) else { throw GarlicError.told("This is not a backup that GarlicTransfer can read.") }
        guard bytes.count >= 8 + count else { return nil }
        guard let head = try? JSONDecoder().decode(Head.self, from: bytes[8..<8 + count]) else { throw GarlicError.told("This is not a backup that GarlicTransfer can read.") }
        try check(head)
        return (head, 8 + count)
    }

    /// Takes the saves out and compares the checksum. Nothing stays when something is wrong.
    public static func unpack(_ file: URL, game: String, into folder: URL) throws -> [Save] {
        let size = try Disk.size(of: file)
        guard let (head, length) = try head(try Disk.start(of: file, 8 + longestHead)) else { throw GarlicError.told("The download is incomplete.") }
        guard head.title == game else { throw GarlicError.told("This backup is from another game.") }
        guard Int64(length) + head.bytes + 32 == Int64(size) else { throw GarlicError.told("The download is incomplete.") }
        try Disk.makeFolder(folder)
        do {
            let reader = try FileHandle(forReadingFrom: file)
            defer { try? reader.close() }
            var hash = SHA256()
            hash.update(data: try reader.read(upToCount: length) ?? Data())
            let saves = try head.files.map { slot -> Save in
                let place = folder.appendingPathComponent(slot.name)
                var own = SHA256(), left = Int(slot.size)
                try Disk.write(place) { target in
                    while left > 0 {
                        try Task.checkCancellation()
                        guard let bytes = try reader.read(upToCount: min(left, Disk.part)), !bytes.isEmpty else { throw GarlicError.told("The download is incomplete.") }
                        hash.update(data: bytes)
                        own.update(data: bytes)
                        try target.write(contentsOf: bytes)
                        left -= bytes.count
                        Disk.counter?(bytes.count)
                    }
                }
                guard PS5Image.isImage(place) else { throw GarlicError.told("This backup contains saves of an unknown type.") }
                return Save(name: slot.name, file: place, size: UInt64(slot.size), sha256: Data(own.finalize()).hexText)
            }
            guard try reader.read(upToCount: 33) == Data(hash.finalize()) else { throw GarlicError.told("The download is damaged. Import it again.") }
            return saves
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}
