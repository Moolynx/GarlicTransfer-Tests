import Foundation
import CZlib

/// Files are read and written in parts, so a save of several gigabytes never has to fit in memory.
public enum Disk {
    static let part = 256 * 1024

    /// The size of a normal file. Folders and links are refused.
    public static func size(of file: URL) throws -> Int {
        // A fresh URL, because this one may still remember how the file was before.
        let facts = try URL(fileURLWithPath: file.path).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard facts.isRegularFile == true, facts.isSymbolicLink != true, let size = facts.fileSize else {
            throw GarlicError.told("“\(file.lastPathComponent)” is not a normal file.")
        }
        return size
    }

    /// The first bytes of a file. Fewer when it is shorter.
    public static func start(of file: URL, _ count: Int) throws -> Data {
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        return try reader.read(upToCount: count) ?? Data()
    }

    /// Hands over a file part by part. With `size`, it must be exactly that long.
    static func read(_ file: URL, size: Int? = nil, _ use: (Data) throws -> Void) throws {
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        var count = 0
        while true {
            try Task.checkCancellation()
            guard let bytes = try reader.read(upToCount: part), !bytes.isEmpty else { break }
            count += bytes.count
            if let size, count > size { break }
            try use(bytes)
            counter?(bytes.count)
        }
        guard size == nil || count == size else { throw GarlicError.told("“\(file.lastPathComponent)” changed while it was read.") }
    }

    /// Hears of every part that was read, unpacked or copied by the work it was set for.
    @TaskLocal public static var counter: (@Sendable (Int) -> Void)?

    /// Copies a file. On the same storage the system only notes down that there are two.
    public static func copy(_ source: URL, to target: URL) throws {
        #if canImport(Darwin)
        if clonefile(source.path, target.path, 0) == 0 { counter?((try? size(of: target)) ?? 0); return }
        #endif
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &folder), !folder.boolValue else { return try FileManager.default.copyItem(at: source, to: target) }
        try write(target) { file in try read(source) { try file.write(contentsOf: $0) } }
    }

    /// Makes a new file. Nothing stays behind when it could not be finished.
    static func write(_ file: URL, _ fill: (FileHandle) throws -> Void) throws {
        let files = FileManager.default
        guard !files.fileExists(atPath: file.path), files.createFile(atPath: file.path, contents: nil, attributes: unlockedOnce) else {
            throw GarlicError.told("This \(Here.device) could not make a new file. Check its free space.")
        }
        do {
            let writer = try FileHandle(forWritingTo: file)
            defer { try? writer.close() }
            try fill(writer)
        } catch {
            try? files.removeItem(at: file)
            throw error
        }
    }

    /// Work goes on behind the lock screen, so files are readable from the first unlock on.
    public static var unlockedOnce: [FileAttributeKey: Any] {
        #if os(iOS)
        return [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        return [:]
        #endif
    }

    public static func makeFolder(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: unlockedOnce)
    }

    /// Makes sure that a copy is byte for byte what the PS5 sent.
    public static func check(_ file: URL, size: UInt64, sha256: String) throws {
        let found = try LinkFile.read(file)
        guard found.size == size, found.sha256 == sha256.lowercased() else {
            throw GarlicError.told("The untouched copy on this \(Here.device) is damaged. Import this save from your PS5 again.")
        }
    }

    /// Lets a file share its room on the storage with another one that has the same
    /// contents. Both stay files of their own, and either can go without the other.
    public static func share(_ file: URL, with twin: URL, size: UInt64, sha256: String) throws {
        // The older one may have been damaged since. Then the new one stays as it is.
        try check(twin, size: size, sha256: sha256)
        let clone = file.deletingLastPathComponent().appendingPathComponent("clone-" + UUID().uuidString)
        try FileManager.default.copyItem(at: twin, to: clone)
        try? FileManager.default.setAttributes(unlockedOnce, ofItemAtPath: clone.path)
        // Whoever reads the file right now goes on with the old one.
        guard rename(clone.path, file.path) == 0 else {
            try? FileManager.default.removeItem(at: clone)
            throw GarlicError.told("A file could not be exchanged.")
        }
    }

    /// The checksum that ZIP files use. Give the last one to go on with it.
    static func crc(_ bytes: Data, after last: UInt32 = 0) -> UInt32 {
        bytes.withUnsafeBytes { UInt32(truncatingIfNeeded: crc32(uLong(last), $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))) }
    }
}

/// Runs slow work away from the screen. Stopping the caller stops the work too.
public func aside<Result: Sendable>(_ priority: TaskPriority = .utility, _ work: @escaping @Sendable () throws -> Result) async throws -> Result {
    let task = Task.detached(priority: priority) { try work() }
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
}
