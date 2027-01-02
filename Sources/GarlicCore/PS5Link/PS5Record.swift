import Foundation

/// The description the PS5 sends with every file and wants back in the same shape.
public enum PS5Record {
    /// A PS5 takes at most this much for one game.
    public static let largest: Int64 = 4_000_000_000
    public static func fits(_ bytes: Int64) -> Bool { bytes <= largest }

    private static let size = 32, onDisk = 240, mode = 272, path = 276, pathLength = 1024
    /// Opened, saved, changed and made, in seconds since 1970.
    private static let dates = [0xC0, 0xD0, 0xE0, 0xF8]

    /// The folder a PS5 keeps the saves of one game and user in.
    public static func folder(user: String, game: String) -> String { "/user/home/\(user)/savedata_prospero/\(game)" }

    private static func check(_ place: String, _ bytes: UInt64) throws {
        let parts = place.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 7, folder(user: parts[3], game: parts[5]) + "/" + parts[6] == place, Data(hexText: parts[3])?.count == 4, GameID.isPS5(parts[5]),
              SafeName.isName(parts[6]), parts[6].utf8.count <= 240, bytes > 0, bytes <= UInt64(largest) else { throw GarlicError.told("“\(parts.last ?? "")” cannot go to a PS5.") }
    }

    private static func fill(_ record: inout Data, entry: UInt32, _ place: String, _ bytes: UInt64) {
        record.place(Data(little: entry), at: 4)
        record.place(Data(little: bytes), at: size)
        record.place(Data(little: bytes), at: onDisk)
        record.place(Data(count: pathLength), at: path)
        record.place(Data(place.utf8), at: path)
    }

    /// For a file this PS5 has never seen. Without a date the PS5 lists it under 1970.
    public static func new(entry: UInt32, path place: String, size bytes: UInt64, saved: Date) throws -> Data {
        try check(place, bytes)
        var record = LinkFileRecord.end(of: entry)
        record[274] = 0
        // A normal file that belongs to the system.
        record.place(Data([0x80, 0x81]), at: mode)
        for date in dates { record.place(Data(little: UInt64(max(0, saved.timeIntervalSince1970))), at: date) }
        fill(&record, entry: entry, place, bytes)
        return record
    }

    /// For a file that came from this PS5 and now has other contents. Everything the
    /// PS5 wrote into it stays, also what nobody has worked out yet.
    public static func changed(_ record: Data, entry: UInt32, path place: String, size bytes: UInt64) throws -> Data {
        let old = try LinkFileRecord(record)
        guard !old.isEnd, old.path.lowercased() == place.lowercased() else { throw GarlicError.told("“\(place.split(separator: "/").last ?? "")” is not the save this record belongs to.") }
        try check(place, bytes)
        var record = record
        fill(&record, entry: entry, place, bytes)
        return record
    }

    /// Says that there are no more files.
    public static func end(of entry: UInt32) -> Data { LinkFileRecord.end(of: entry) }

    public static func isEnd(_ record: Data, of entry: UInt32) -> Bool {
        guard let record = try? LinkFileRecord(record) else { return false }
        return record.isEnd && record.entry == entry
    }

    /// When the game last saved. Nil when the PS5 sent no sensible date.
    public static func saved(_ record: Data, now: Date = Date()) -> Date? {
        guard record.count == LinkFileRecord.size, let seconds = record.number(at: dates[1], as: UInt64.self) else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))
        // The PS5 did not exist before 2020, and its clock can be a day ahead of this one.
        return date >= Date(timeIntervalSince1970: 1_577_836_800) && date <= now.addingTimeInterval(2 * 86_400) ? date : nil
    }
}
