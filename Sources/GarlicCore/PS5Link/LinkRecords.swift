import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// The PS5 side of the app, written after GarlicTransfer's Android core and
// desktop scripts by earthonion and contributors (GPL-3.0).
// Both ends talk in encrypted records. A command is one 16-byte header record,
// followed by its body in records of at most two megabytes.

/// What can go wrong between this device and the PS5.
public enum LinkError: LocalizedError, Equatable {
    /// The other side ended the connection between two records.
    case ended
    /// The connection broke in the middle of something.
    case broken(String)
    case refused
    case unreachable(String)
    case timedOut(String)
    /// The PS5 said something this app does not understand.
    case unexpected(String)
    /// The PS5, or a check in this app, said no.
    case declined(String)
    /// The PS5 wants console settings along with the saves. This app has none, and blank
    /// ones could take the place of the real ones, so nothing is answered.
    case settingsAsked(begun: Bool)

    public var errorDescription: String? {
        switch self {
        case .ended: return "The PS5 closed the connection."
        case .broken(let detail): return "The connection to the PS5 broke: \(detail)"
        case .refused: return "The PS5 is not listening yet."
        case .unreachable(let detail): return "The PS5 could not be reached: \(detail)"
        case .timedOut(let detail): return detail
        case .unexpected(let detail): return "Unexpected answer from the PS5: \(detail)"
        case .declined(let detail): return detail
        case .settingsAsked(let begun):
            return "Your PS5 asked for console settings as well. Start Data Transfer again and select only Saved Data." + (begun ? " Check the saves on your PS5 first, because some were already sent." : " Nothing was sent.")
        }
    }

    /// The other side hung up, rather than answering with something wrong.
    var hungUp: Bool {
        switch self {
        case .ended, .broken: return true
        default: return false
        }
    }
}

/// The two directions of one encrypted connection. "Caller" is the side that connected.
public struct LinkKeys: Sendable, Equatable {
    public let callerKey: Data
    public let callerNonce: Data
    public let listenerKey: Data
    public let listenerNonce: Data

    public init(callerKey: Data, callerNonce: Data, listenerKey: Data, listenerNonce: Data) throws {
        guard callerKey.count == 16, listenerKey.count == 16, callerNonce.count == 4, listenerNonce.count == 4 else {
            throw LinkError.declined("The session keys have the wrong length.")
        }
        self.callerKey = callerKey
        self.callerNonce = callerNonce
        self.listenerKey = listenerKey
        self.listenerNonce = listenerNonce
    }
}

/// Makes the keys for one connection from the 16 bytes each side sent first.
public typealias LinkKeySource = @Sendable (_ caller: Data, _ listener: Data) async throws -> LinkKeys

// MARK: - Numbers

extension Data {
    init(little value: UInt16) { self = Swift.withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    init(little value: UInt32) { self = Swift.withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    init(little value: UInt64) { self = Swift.withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    /// Text such as "0a1b" as bytes, or nil when it is anything else.
    public init?(hexText: String) {
        let digits = Array(hexText.utf8)
        guard digits.count.isMultiple(of: 2) else { return nil }
        func value(_ digit: UInt8) -> UInt8? {
            switch digit {
            case 48...57: return digit - 48
            case 65...70: return digit - 55
            case 97...102: return digit - 87
            default: return nil
            }
        }
        var bytes = Data(capacity: digits.count / 2)
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = value(digits[index]), let low = value(digits[index + 1]) else { return nil }
            bytes.append(high << 4 | low)
        }
        self = bytes
    }

    var hexText: String { map { String(format: "%02x", Int($0)) }.joined() }

    /// Reads a little-endian number counted from the first byte, whatever slice this is.
    func number<T: FixedWidthInteger & UnsignedInteger>(at offset: Int, as type: T.Type = T.self) -> T? {
        let size = MemoryLayout<T>.size
        guard offset >= 0, count >= size, offset <= count - size else { return nil }
        var value: T = 0
        let start = startIndex + offset
        for index in 0..<size { value |= T(self[start + index]) << T(8 * index) }
        return value
    }

    func slice(_ offset: Int, _ length: Int) -> Data {
        let start = startIndex + offset
        return Data(self[start..<(start + length)])
    }

    mutating func place(_ bytes: Data, at offset: Int) {
        let start = startIndex + offset
        replaceSubrange(start..<(start + bytes.count), with: bytes)
    }
}

// MARK: - Commands

/// The commands of a data transfer, as far as this app needs them.
enum LinkCommand {
    static let approve: UInt8 = 0x91
    static let echo: UInt8 = 0x92
    static let identify: UInt8 = 0x93
    static let finish: UInt8 = 0x94
    static let prepare: UInt8 = 0xA0
    static let limits: UInt8 = 0xA1
    static let start: UInt8 = 0xB0
    static let ready: UInt8 = 0xB1
    static let fetch: UInt8 = 0xB2
    static let endSession: UInt8 = 0xB3
    /// A console setting. Only asked for when the person also selected the settings of the console.
    static let systemValue: UInt8 = 0xB4
    static let userValue: UInt8 = 0xB5
}

/// Answers other than "fine" that are part of the normal course.
enum LinkResult {
    static let fine: UInt32 = 0
    static let unknownCommand: UInt32 = 2
    /// The PS5 waits for a press of its power button.
    static let pressPower: UInt32 = 33
    /// Still working on it. The same request is answered again later.
    static let busy: UInt32 = 0x23
}

struct LinkHeader: Equatable {
    static let size = 16
    var command: UInt8
    var number: UInt8
    var version: UInt16
    var result: UInt32
    var bodySize: UInt64

    var bytes: Data {
        Data([command, number]) + Data(little: version) + Data(little: result) + Data(little: bodySize)
    }

    init(command: UInt8, number: UInt8, version: UInt16, result: UInt32 = 0, bodySize: Int = 0) {
        self.command = command
        self.number = number
        self.version = version
        self.result = result
        self.bodySize = UInt64(bodySize)
    }

    init(_ bytes: Data) throws {
        guard bytes.count == Self.size, let version = bytes.number(at: 2, as: UInt16.self),
              let result = bytes.number(at: 4, as: UInt32.self), let size = bytes.number(at: 8, as: UInt64.self) else {
            throw LinkError.unexpected("a command of \(bytes.count) bytes")
        }
        command = bytes[bytes.startIndex]
        number = bytes[bytes.startIndex + 1]
        self.version = version
        self.result = result
        bodySize = size
    }

    func answer(_ result: UInt32, bodySize: Int = 0) -> LinkHeader {
        LinkHeader(command: command, number: number, version: version, result: result, bodySize: bodySize)
    }

    var name: String { String(format: "0x%02x", Int(command)) }
}

// MARK: - Records

/// One direction of an encrypted connection. Records are numbered, so they only
/// open in the order they were made.
struct LinkCipher {
    static let headerSize = 24
    static let tagSize = 16
    /// The most one record may hold, and the most this app puts in one.
    static let largest = 0x400000
    static let block = 0x200000

    private let key: SymmetricKey
    private let prefix: Data
    private(set) var next: UInt64 = 0

    init(key: Data, prefix: Data) {
        self.key = SymmetricKey(data: key)
        self.prefix = prefix
    }

    /// The whole record, ready to send.
    mutating func seal(_ content: Data) throws -> Data {
        let record = try Self.seal(content, key: key, prefix: prefix, number: next)
        next += 1
        return record
    }

    private static func seal(_ content: Data, key: SymmetricKey, prefix: Data, number: UInt64) throws -> Data {
        guard content.count < largest else { throw LinkError.declined("A record would be too large.") }
        // Always padded up to a full 16 bytes. The last byte says by how much.
        let padding = 16 - content.count % 16
        var padded = Data(capacity: content.count + padding)
        padded.append(content)
        padded.append(Data(count: padding - 1))
        padded.append(UInt8(padding))
        let header = Data(little: UInt64(8)) + Data(little: number) + Data(little: UInt64(padded.count))
        let nonce = try AES.GCM.Nonce(data: prefix + Data(little: number))
        let box = try AES.GCM.seal(padded, using: key, nonce: nonce, authenticating: header)
        var record = Data(capacity: headerSize + padded.count + tagSize)
        record.append(header)
        record.append(box.ciphertext)
        record.append(box.tag)
        return record
    }

    /// How many bytes follow a record header, without the tag.
    func size(of header: Data) throws -> Int {
        guard header.count == Self.headerSize, header.number(at: 0, as: UInt64.self) == 8,
              header.number(at: 8, as: UInt64.self) == next, let size = header.number(at: 16, as: UInt64.self),
              size >= 16, size <= UInt64(Self.largest), size.isMultiple(of: 16) else {
            throw LinkError.unexpected("a record out of order")
        }
        return Int(size)
    }

    /// The first bytes of the box to read a record into. The encrypted part goes behind them.
    var nonce: Data { prefix + Data(little: next) }

    /// `box` is the nonce, then the encrypted bytes, then the tag.
    mutating func open(box: Data, header: Data) throws -> Data {
        let plain: Data
        do {
            plain = try AES.GCM.open(AES.GCM.SealedBox(combined: box), using: key, authenticating: header)
        } catch {
            throw LinkError.unexpected("a record that does not fit the session keys")
        }
        guard let padding = plain.last, padding >= 1, padding <= 16, Int(padding) <= plain.count else {
            throw LinkError.unexpected("a record with wrong padding")
        }
        next += 1
        return plain.prefix(plain.count - Int(padding))
    }
}

/// Checks that a file is still what it was, block by block, without reading it an extra time.
enum LinkChecksum {
    static func hash(of url: URL, stop: LinkStop) throws -> (sha256: String, blocks: [UInt32], size: UInt64) { try hash(of: url) { try stop.check() } }

    static func hash(of url: URL, checking: () throws -> Void) throws -> (sha256: String, blocks: [UInt32], size: UInt64) {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var whole = SHA256(), blocks: [UInt32] = [], size: UInt64 = 0
        while true {
            try checking()
            guard let block = try file.read(upToCount: LinkCipher.block), !block.isEmpty else { break }
            whole.update(data: block)
            blocks.append(quick(block))
            size += UInt64(block.count)
        }
        return (Data(whole.finalize()).hexText, blocks, size)
    }

    static func quick(_ block: Data) -> UInt32 { UInt32(truncatingIfNeeded: linkCRC(block)) }
}
