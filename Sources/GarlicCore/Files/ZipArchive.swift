import Foundation
import CZlib

/// A ZIP file on this device. Only its table of contents is in memory.
///
/// Archives come from GarlicSaves, from other people and from other apps, so
/// nothing in them is trusted: names that lead out of the folder, links, and
/// files that appear twice are refused before anything is written.
public struct ZipArchive: Sendable {
    public struct Entry: Sendable, Equatable {
        public let name: String
        public let size: Int
        public let checksum: UInt32
        public let isFolder: Bool
        /// When it was changed last, if the archive says so. The clock is that of whoever packed it.
        public let date: Date?
        fileprivate let packed: Int
        fileprivate let method: UInt16
        fileprivate let place: Int
    }

    private static let largest = 11_000_000_000
    private static let most = 10_000
    private let bytes: Data
    /// Where the table of contents starts. Every file has to end before it.
    private let table: Int
    public let entries: [Entry]
    public var files: [Entry] { entries.filter { !$0.isFolder } }
    public var isCompressed: Bool { files.contains { $0.method != 0 } }

    public init(_ file: URL) throws {
        guard (22...Self.largest).contains(try Disk.size(of: file)) else { throw Self.damaged }
        bytes = try Data(contentsOf: file, options: .alwaysMapped)
        (entries, table) = try Self.contents(of: bytes)
    }

    static let damaged = GarlicError.told("This ZIP file is damaged, or of a kind this app cannot open.")

    /// Whether a file starts like a ZIP.
    public static func isZip(_ file: URL) -> Bool { (try? Disk.start(of: file, 4)) == Data([0x50, 0x4B, 3, 4]) }

    // MARK: Table of contents

    private static func contents(of bytes: Data) throws -> ([Entry], Int) {
        // The end record is last, but a comment of up to 64 KB may follow it.
        var end: Int?
        for place in stride(from: bytes.count - 22, through: max(0, bytes.count - 22 - 65_535), by: -1) {
            guard bytes[place] == 0x50, bytes.number(at: place, as: UInt32.self) == 0x0605_4B50,
                  let comment = bytes.number(at: place + 20, as: UInt16.self), place + 22 + Int(comment) == bytes.count else { continue }
            end = place
            break
        }
        guard let end, let disks = bytes.number(at: end + 4, as: UInt32.self), disks == 0,
              let count = bytes.number(at: end + 10, as: UInt16.self), (1...most).contains(Int(count)),
              let length = bytes.number(at: end + 12, as: UInt32.self), let table = bytes.number(at: end + 16, as: UInt32.self),
              Int(table) + Int(length) == end else { throw damaged }

        var entries: [Entry] = [], known = Set<String>(), total = 0, place = Int(table)
        for _ in 0..<count {
            let (entry, next) = try self.entry(in: bytes, at: place, end: end)
            total += entry.size
            // Two names that only differ in capitals are one file on an iPad.
            guard total <= largest, known.insert(entry.name.lowercased()).inserted else { throw damaged }
            entries.append(entry)
            place = next
        }
        guard place == end else { throw damaged }
        return (entries, Int(table))
    }

    private static func entry(in bytes: Data, at place: Int, end: Int) throws -> (Entry, next: Int) {
        func short(_ offset: Int) throws -> UInt16 {
            guard let value = bytes.number(at: place + offset, as: UInt16.self) else { throw damaged }
            return value
        }
        func long(_ offset: Int) throws -> UInt32 {
            guard let value = bytes.number(at: place + offset, as: UInt32.self) else { throw damaged }
            return value
        }
        guard place + 46 <= end, try long(0) == 0x0201_4B50 else { throw damaged }
        let flags = try short(8), method = try short(10), nameLength = Int(try short(28))
        let next = place + 46 + nameLength + Int(try short(30)) + Int(try short(32))
        // Bits 0 and 6 mean that a password is needed. 0 is stored, 8 is compressed.
        guard next <= end, flags & 0x41 == 0, method == 0 || method == 8, try short(34) == 0,
              let written = String(data: bytes.slice(place + 46, nameLength), encoding: .utf8) else { throw damaged }
        let isFolder = written.hasSuffix("/"), name = isFolder ? String(written.dropLast()) : written
        // The upper half says what kind of thing it is, when it was packed on a Mac or on Linux.
        let kind = try long(38) >> 28
        guard SafeName.isPath(name), kind == 0 || kind == (isFolder ? 4 : 8) else { throw damaged }
        let more = bytes.slice(place + 46 + nameLength, Int(try short(30))), wall = Self.wall(try short(14), try short(12))
        let entry = Entry(name: name, size: Int(try long(24)), checksum: try long(16), isFolder: isFolder, date: Self.exact(more) ?? wall,
                          packed: Int(try long(20)), method: method, place: Int(try long(42)))
        guard method == 8 || entry.packed == entry.size else { throw damaged }
        return (entry, next)
    }

    /// The time some programs add in seconds since 1970, which is the same everywhere.
    private static func exact(_ more: Data) -> Date? {
        var place = 0
        while let kind = more.number(at: place, as: UInt16.self), let length = more.number(at: place + 2, as: UInt16.self) {
            if kind == 0x5455, length >= 5, place + 4 + Int(length) <= more.count, more[more.startIndex + place + 4] & 1 == 1, let seconds = more.number(at: place + 5, as: UInt32.self) {
                return Date(timeIntervalSince1970: TimeInterval(Int32(bitPattern: seconds)))
            }
            place += 4 + Int(length)
        }
        return nil
    }

    /// The time every ZIP has: a date and a clock, as if it hung in London. 1 January 1980 means that there is none.
    private static func wall(_ day: UInt16, _ time: UInt16) -> Date? {
        guard day > 0x21 else { return nil }
        var parts = DateComponents()
        parts.year = 1980 + Int(day >> 9)
        parts.month = Int(day >> 5 & 15)
        parts.day = Int(day & 31)
        parts.hour = Int(time >> 11)
        parts.minute = Int(time >> 5 & 63)
        parts.second = Int(time & 31) * 2
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard (1...12).contains(parts.month!), parts.day! > 0 else { return nil }
        return calendar.date(from: parts)
    }

    // MARK: Reading

    /// Hands over one file part by part, and checks that nothing in it changed.
    public func read(_ entry: Entry, _ use: (Data) throws -> Void) throws {
        // The table and the file itself each say how it is called. They have to agree.
        guard bytes.number(at: entry.place, as: UInt32.self) == 0x0403_4B50, bytes.number(at: entry.place + 8, as: UInt16.self) == entry.method,
              let nameLength = bytes.number(at: entry.place + 26, as: UInt16.self), let extra = bytes.number(at: entry.place + 28, as: UInt16.self) else { throw Self.damaged }
        let start = entry.place + 30 + Int(nameLength) + Int(extra)
        guard start + entry.packed <= table, bytes.slice(entry.place + 30, Int(nameLength)) == Data((entry.name + (entry.isFolder ? "/" : "")).utf8) else { throw Self.damaged }

        var count = 0, checksum: UInt32 = 0
        func pass(_ part: Data) throws {
            try Task.checkCancellation()
            count += part.count
            guard count <= entry.size else { throw Self.damaged }
            checksum = Disk.crc(part, after: checksum)
            try use(part)
        }
        if entry.method == 0 {
            for from in stride(from: start, to: start + entry.packed, by: Disk.part) { try pass(bytes.slice(from, min(Disk.part, start + entry.packed - from))) }
        } else {
            try inflate(start..<(start + entry.packed), pass)
        }
        guard count == entry.size, checksum == entry.checksum else { throw Self.damaged }
    }

    /// A small file as a whole.
    public func data(_ entry: Entry, atMost limit: Int = 1 << 20) throws -> Data {
        guard entry.size <= limit else { throw Self.damaged }
        var whole = Data(capacity: entry.size)
        try read(entry) { whole.append($0) }
        return whole
    }

    private func inflate(_ range: Range<Int>, _ use: (Data) throws -> Void) throws {
        var stream = z_stream()
        // The minus means that there is no zlib header around it, as always in a ZIP.
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw Self.damaged }
        defer { inflateEnd(&stream) }
        var place = range.lowerBound, state = Z_OK, room = [UInt8](repeating: 0, count: Disk.part)
        while state != Z_STREAM_END {
            var input = [UInt8](bytes[bytes.startIndex + place..<bytes.startIndex + min(place + Disk.part, range.upperBound)])
            guard !input.isEmpty else { throw Self.damaged }
            let given = input.count
            try input.withUnsafeMutableBufferPointer { source in
                stream.next_in = source.baseAddress
                stream.avail_in = uInt(given)
                var full = true
                while state != Z_STREAM_END, stream.avail_in > 0 || full {
                    let produced = room.withUnsafeMutableBufferPointer { target -> Int in
                        stream.next_out = target.baseAddress
                        stream.avail_out = uInt(target.count)
                        state = CZlib.inflate(&stream, Z_NO_FLUSH)
                        return target.count - Int(stream.avail_out)
                    }
                    // "Buffer error" only says that it wants more to read.
                    guard state == Z_OK || state == Z_STREAM_END || (state == Z_BUF_ERROR && stream.avail_in == 0) else { throw Self.damaged }
                    full = stream.avail_out == 0
                    if produced > 0 { try use(Data(room.prefix(produced))) }
                }
            }
            place += given - Int(stream.avail_in)
        }
        guard place == range.upperBound else { throw Self.damaged }
    }

    /// Writes the files into an empty folder: all of them, or only the one that is called `name`.
    public func unpack(to folder: URL, only name: String? = nil) throws {
        try Disk.makeFolder(folder)
        guard try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty else { throw GarlicError.told("The folder to unpack into is not empty.") }
        for entry in files where name == nil || entry.name == name {
            try Task.checkCancellation()
            let place = folder.appendingPathComponent(entry.name)
            try Disk.makeFolder(place.deletingLastPathComponent())
            try Disk.write(place) { file in
                try read(entry) {
                    try file.write(contentsOf: $0)
                    Disk.counter?($0.count)
                }
            }
        }
    }

    // MARK: Writing

    public struct Item: Sendable {
        public let name: String
        public let file: URL
        /// Only written down when there is one.
        public let date: Date?
        public init(_ name: String, _ file: URL, date: Date? = nil) {
            self.name = name
            self.file = file
            self.date = date
        }
    }

    /// What stands in front of a file, and once more in the table of contents.
    private struct Member {
        let name: Data
        let size: UInt32
        let place: UInt32
        let method: UInt16
        /// Clock and day, the way a ZIP writes them.
        let stamp: Data
        var packed: UInt32
        var checksum: UInt32 = 0

        /// 1 January 1980. Without a real date, the same files always make the same archive.
        static let noDate = Data([0, 0, 0x21, 0])
        static func stamp(_ date: Date?) -> Data {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            guard let date, case let now = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date), (1981...2107).contains(now.year!) else { return noDate }
            return Data(little: UInt16(now.hour! << 11 | now.minute! << 5 | now.second! / 2)) + Data(little: UInt16((now.year! - 1980) << 9 | now.month! << 5 | now.day!))
        }
        /// Version 2.0, names in UTF-8.
        private var facts: Data {
            Data([20, 0, 0, 8]) + Data(little: method) + stamp + Data(little: checksum) + Data(little: packed) + Data(little: size) + Data(little: UInt16(name.count)) + Data(count: 2)
        }
        var header: Data { Data(little: UInt32(0x0403_4B50)) + facts + name }
        var line: Data { Data(little: UInt32(0x0201_4B50)) + Data([20, 0]) + facts + Data(count: 10) + Data(little: place) + name }
    }

    /// - Parameter smaller: compresses whatever gets smaller by it, which takes a moment and
    ///   makes the way to GarlicSaves shorter. Encrypted saves never get smaller.
    public static func pack(_ items: [Item], to archive: URL, smaller: Bool = false, atMost limit: Int = Int(UInt32.max) - 1) throws {
        // Larger archives would need a newer kind of ZIP, which GarlicSaves may not know.
        let limit = min(limit, Int(UInt32.max) - 1), tooBig = GarlicError.told("These files are too large for one ZIP.")
        guard (1..<most).contains(items.count) else { throw GarlicError.told("There is nothing to pack, or too much of it.") }
        try Disk.write(archive) { file in
            var members: [Member] = [], known = Set<String>(), place = 0
            for item in items {
                guard SafeName.isPath(item.name), known.insert(item.name.lowercased()).inserted else { throw GarlicError.told("“\(item.name)” cannot go into a ZIP.") }
                let name = Data(item.name.utf8), size = try Disk.size(of: item.file), squeezed = smaller ? try Squeezer.helps(item.file, size: size) : false
                guard size < Int(UInt32.max), squeezed || place + 30 + name.count + size <= limit else { throw tooBig }
                var member = Member(name: name, size: UInt32(size), place: UInt32(place), method: squeezed ? 8 : 0, stamp: Member.stamp(item.date), packed: UInt32(size))
                try file.write(contentsOf: member.header)
                let squeezer = squeezed ? try Squeezer() : nil
                try Disk.read(item.file, size: size) { part in
                    member.checksum = Disk.crc(part, after: member.checksum)
                    if let squeezer { try squeezer.add(part) { try file.write(contentsOf: $0) } } else { try file.write(contentsOf: part) }
                }
                try squeezer?.finish { try file.write(contentsOf: $0) }
                let end = Int(try file.seekToEnd())
                guard end <= limit else { throw tooBig }
                member.packed = UInt32(end - place - 30 - name.count)
                // Now that the checksum is known, the header is written once more.
                try file.seek(toOffset: UInt64(place))
                try file.write(contentsOf: member.header)
                try file.seekToEnd()
                place = end
                members.append(member)
            }
            let table = members.reduce(into: Data()) { $0 += $1.line }
            guard place + table.count + 22 <= limit else { throw tooBig }
            let count = Data(little: UInt16(members.count))
            try file.write(contentsOf: table + Data(little: UInt32(0x0605_4B50)) + Data(count: 4) + count + count + Data(little: UInt32(table.count)) + Data(little: UInt32(place)) + Data(count: 2))
        }
    }
}

extension ZipArchive {
    /// The same files in an archive without any compression.
    /// - Parameter staging: a folder that does not exist yet.
    public static func loosen(_ archive: URL, staging: URL, to plain: URL) throws {
        let zip = try ZipArchive(archive)
        try zip.unpack(to: staging)
        defer { try? FileManager.default.removeItem(at: staging) }
        try pack(zip.files.map { Item($0.name, staging.appendingPathComponent($0.name)) }, to: plain)
    }
}

/// Makes a stream of bytes smaller, the way every ZIP program can read it.
private final class Squeezer {
    /// The fastest kind. Slower ones hardly save more with game saves.
    private static let level: Int32 = 1
    // zlib wants its notes to stay at one place in memory.
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    private var room = [UInt8](repeating: 0, count: Disk.part)

    init() throws {
        stream.initialize(to: z_stream())
        guard deflateInit2_(stream, Self.level, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw GarlicError.told("This \(Here.device) does not have enough memory to pack your save.")
        }
    }

    deinit {
        deflateEnd(stream)
        stream.deinitialize(count: 1)
        stream.deallocate()
    }

    func add(_ part: Data, _ use: (Data) throws -> Void) throws { try run(part, Z_NO_FLUSH, use) }
    func finish(_ use: (Data) throws -> Void) throws { try run(Data(), Z_FINISH, use) }

    private func run(_ part: Data, _ flush: Int32, _ use: (Data) throws -> Void) throws {
        var input = [UInt8](part)
        try input.withUnsafeMutableBufferPointer { source in
            stream.pointee.next_in = source.baseAddress
            stream.pointee.avail_in = uInt(source.count)
            var full = true
            while full {
                let made = room.withUnsafeMutableBufferPointer { target -> Int in
                    stream.pointee.next_out = target.baseAddress
                    stream.pointee.avail_out = uInt(target.count)
                    _ = deflate(stream, flush)
                    return target.count - Int(stream.pointee.avail_out)
                }
                full = stream.pointee.avail_out == 0
                if made > 0 { try use(Data(room.prefix(made))) }
            }
        }
    }

    /// Tries it with the beginning, the middle and the end of a file.
    static func helps(_ file: URL, size: Int) throws -> Bool {
        guard size > 64 else { return false }
        let sample = 128 * 1024, reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        let squeezer = try Squeezer()
        var before = 0, after = 0
        for place in Set([0, max(0, size / 2 - sample / 2), max(0, size - sample)]).sorted() where place >= before || place == 0 {
            try reader.seek(toOffset: UInt64(place))
            guard let part = try reader.read(upToCount: sample), !part.isEmpty else { continue }
            before += part.count
            try squeezer.add(part) { after += $0.count }
        }
        try squeezer.finish { after += $0.count }
        return after < before * 9 / 10
    }
}

/// Names that are safe to use on this device, wherever they come from.
public enum SafeName {
    /// One file or folder name.
    public static func isName(_ name: some StringProtocol) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 255
            && !name.unicodeScalars.contains { $0.value < 32 || $0.value == 127 || $0 == "/" || $0 == "\\" || $0 == ":" }
    }

    /// Names with slashes between them, that never lead upwards.
    public static func isPath(_ path: String) -> Bool {
        path.utf8.count <= 1024 && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { isName($0) }
    }

    /// Any text as a name for a file.
    public static func make(_ text: String, atMost length: Int = 72) -> String {
        let parts = text.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters))
        let name = String(parts.joined(separator: "_").trimmingCharacters(in: .whitespaces).prefix(length))
        return isName(name) ? name : "Save"
    }
}
