import Foundation

/// A save the way the PS5 keeps it: one encrypted file.
public enum PS5Image {
    /// Enough to see what a file is.
    static let headerSize = 0x860

    public static func isImage(_ start: Data) -> Bool {
        // PS4 saves start with 1. The PS5 marks its key 2048 bytes into the file.
        start.count >= headerSize && start.first != 1 && start.slice(0x800, 8) == Data("pfsSKKey".utf8)
    }

    public static func isImage(_ file: URL) -> Bool { (try? Disk.start(of: file, headerSize)).map(isImage) ?? false }

    /// The names the PS5 gives to its saves, such as sdimg_slot1.
    public static func isSlot(_ name: String) -> Bool {
        name.range(of: "^sdimg_[A-Za-z0-9_-][A-Za-z0-9_.-]{0,119}$", options: .regularExpression) != nil && !name.lowercased().hasSuffix(".zip")
    }

    public struct Unpacked: Sendable {
        public let name: String
        public let file: URL
        public let size: UInt64
        public let sha256: String
        /// Small checksums of its parts, so nobody has to read it a second time.
        public let blocks: [UInt32]
    }

    /// The only image in an archive, as GarlicSaves sends it back.
    static func entry(in zip: ZipArchive) throws -> ZipArchive.Entry {
        guard zip.entries.count == 1, let entry = zip.files.first, !entry.name.contains("/") else { throw GarlicError.told("GarlicSaves did not send back one encrypted save.") }
        return entry
    }

    /// Takes the image out of its archive and reads it once.
    public static func unpack(_ archive: URL, to folder: URL) throws -> Unpacked {
        let zip = try ZipArchive(archive), entry = try entry(in: zip)
        try zip.unpack(to: folder)
        let file = folder.appendingPathComponent(entry.name)
        guard isImage(file) else { throw GarlicError.told("GarlicSaves did not send back a PS5 save.") }
        let read = try LinkFile.read(file)
        return Unpacked(name: entry.name, file: file, size: read.size, sha256: read.sha256, blocks: read.blocks)
    }
}
