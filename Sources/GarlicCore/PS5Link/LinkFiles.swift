import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// The 1304 bytes the PS5 puts in front of every file, and once more at the end.
struct LinkFileRecord {
    static let size = 1304
    private static let mark = Data("GFP5".utf8)
    private static let pathRange = (start: 276, length: 1024)

    let entry: UInt32
    let isEnd: Bool
    let path: String
    let fileSize: UInt64

    init(_ bytes: Data) throws {
        guard bytes.count == Self.size, bytes.slice(0, 4) == Self.mark, let entry = bytes.number(at: 4, as: UInt32.self),
              let size = bytes.number(at: 240, as: UInt64.self) else { throw LinkError.unexpected("something other than a file") }
        self.entry = entry
        isEnd = bytes[bytes.startIndex + 274] != 0
        fileSize = size
        let text = bytes.slice(Self.pathRange.start, Self.pathRange.length).prefix { $0 != 0 }
        guard let path = String(bytes: text, encoding: .utf8) else { throw LinkError.unexpected("a file name that cannot be read") }
        self.path = path
    }

    /// Says that there is nothing (more) for this entry.
    static func end(of entry: UInt32) -> Data {
        var bytes = Data(count: size)
        bytes.place(mark, at: 0)
        bytes.place(Data(little: entry), at: 4)
        bytes[274] = 1
        return bytes
    }

    /// The last part of the path, when it is safe to use as a name on this device.
    func name(inside folder: String) throws -> String {
        let folder = folder.hasSuffix("/") ? folder : folder + "/"
        let name = path.dropFirst(folder.count)
        guard path.hasPrefix(folder), !name.isEmpty, name != ".", name != "..", name.utf8.count <= 240, !name.contains("/"), !name.contains("\\"),
              !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw LinkError.unexpected("a file outside this game's saves")
        }
        return String(name)
    }
}

/// A file as it came from the PS5, or as it goes back.
public struct LinkFile: Sendable, Equatable {
    public let path: String
    public let name: String
    public let size: UInt64
    public let sha256: String
    /// The record the PS5 sent with it. It has to go back unchanged.
    public let record: Data
    public let url: URL
    /// Small checksums of its parts, when somebody already read the whole file.
    public let blocks: [UInt32]?

    public init(path: String, name: String, size: UInt64, sha256: String, record: Data, url: URL, blocks: [UInt32]? = nil) {
        self.path = path
        self.name = name
        self.size = size
        self.sha256 = sha256
        self.record = record
        self.url = url
        self.blocks = blocks
    }

    /// Reads a file once: its checksum, and the small ones that are compared again while it is sent.
    public static func read(_ url: URL) throws -> (sha256: String, blocks: [UInt32], size: UInt64) {
        try LinkChecksum.hash(of: url) { try Task.checkCancellation() }
    }
}

/// The system ends the app when a semaphore goes away with less room than it was made
/// with, as after a transfer that broke off. So it is made without any, and gets some.
private func roomFor(_ parts: Int) -> DispatchSemaphore {
    let room = DispatchSemaphore(value: 0)
    for _ in 0..<parts { room.signal() }
    return room
}

/// Writes and checks a file on its own thread while the next part already
/// arrives. The network never waits for the storage, except when it is far ahead.
final class LinkFileWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ps5.link.file", qos: .userInitiated)
    private let room = roomFor(6)
    private let file: FileHandle
    private var hash = SHA256()
    private var problem: Error?
    private let lock = NSLock()

    init(_ url: URL) throws {
        var attributes: [FileAttributeKey: Any] = [:]
        #if canImport(Darwin)
        // Must stay writable when the screen locks during a long transfer.
        attributes[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: attributes) else {
            throw LinkError.declined("There is not enough space for this save on this \(Here.device).")
        }
        file = try FileHandle(forWritingTo: url)
    }

    private var failure: Error? {
        lock.lock()
        defer { lock.unlock() }
        return problem
    }

    func write(_ part: Data) throws {
        room.wait()
        if let failure {
            room.signal()
            throw failure
        }
        queue.async { [self] in
            defer { room.signal() }
            guard failure == nil else { return }
            do {
                try file.write(contentsOf: part)
                hash.update(data: part)
            } catch {
                lock.lock()
                problem = error
                lock.unlock()
            }
        }
    }

    /// Everything is on the storage. Gives back the checksum.
    func finish() throws -> String {
        try queue.sync {
            if let failure { throw failure }
            try file.synchronize()
            return Data(hash.finalize()).hexText
        }
    }

    func close() { queue.sync { try? file.close() } }
}

/// Reads, checks and encrypts the next parts of a file while the last one is still being sent.
final class LinkFileReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ps5.link.read", qos: .userInitiated)
    private let filled = DispatchSemaphore(value: 0)
    private let room = roomFor(3)
    private let lock = NSLock()
    private var parts: [Result<(record: Data, count: Int), Error>] = []
    private var stopped = false

    /// - Parameter seal: called once for each part, in order, on the reader's own thread.
    init(_ url: URL, blocks: [UInt32], size: UInt64, seal: @escaping (Data) throws -> Data) throws {
        let file = try FileHandle(forReadingFrom: url)
        queue.async { [self] in
            defer { try? file.close() }
            var left = size
            for block in blocks {
                room.wait()
                lock.lock()
                let quit = stopped
                lock.unlock()
                if quit { return }
                let part = Result { () throws -> (record: Data, count: Int) in
                    let count = Int(min(UInt64(LinkCipher.block), left))
                    guard let data = try file.read(upToCount: count), data.count == count, LinkChecksum.quick(data) == block else {
                        throw LinkError.declined("A save changed on this \(Here.device) while it was being sent.")
                    }
                    left -= UInt64(count)
                    return (try seal(data), count)
                }
                lock.lock()
                parts.append(part)
                lock.unlock()
                filled.signal()
                if case .failure = part { return }
            }
        }
    }

    func next() throws -> (record: Data, count: Int) {
        filled.wait()
        lock.lock()
        let part = parts.removeFirst()
        lock.unlock()
        room.signal()
        return try part.get()
    }

    /// Call always, or the reader waits for ever.
    func finish() {
        lock.lock()
        stopped = true
        lock.unlock()
        room.signal()
        queue.sync {}
    }
}
