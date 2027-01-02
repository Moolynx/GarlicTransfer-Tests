import Foundation
import SQLite3
import GarlicCore

/// An SQLite file, with the little this app needs of it.
final class SmallDatabase {
    enum Value: Equatable {
        case none
        case number(Int64)
        case fraction(Double)
        case text(String)
        case bytes(Data)

        var text: String? {
            switch self {
            case .number(let number): return String(number)
            case .text(let text): return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text.trimmingCharacters(in: .whitespacesAndNewlines)
            case .none, .fraction, .bytes: return nil
            }
        }
        var number: Int64? {
            if case .number(let number) = self { return number }
            return text.flatMap { Int64($0) }
        }
    }

    /// One line of a table, in the order of its columns.
    struct Row {
        let names: [String]
        var values: [Value]
        subscript(name: String) -> Value { names.firstIndex(of: name).map { values[$0] } ?? .none }
    }

    static let unreadable = GarlicError.told("The PS5's list of saves has an unknown format.")
    private var file: OpaquePointer?

    init(_ url: URL, change: Bool = false) throws {
        guard sqlite3_open_v2(url.path, &file, (change ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY) | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { throw Self.unreadable }
        // Nothing written into the file may run by itself.
        try run("PRAGMA trusted_schema=OFF")
    }

    deinit { sqlite3_close(file) }

    /// Runs one statement. Every `?` in it stands for one of the values.
    @discardableResult
    func run(_ question: String, _ values: [Value] = [], atMost most: Int = 10_000) throws -> [Row] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(file, question, -1, &statement, nil) == SQLITE_OK, let statement else { throw Self.unreadable }
        defer { sqlite3_finalize(statement) }
        // SQLite has to copy the values, because they are gone before the statement runs.
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1), result: Int32
            switch value {
            case .none: result = sqlite3_bind_null(statement, place)
            case .number(let number): result = sqlite3_bind_int64(statement, place, number)
            case .fraction(let number): result = sqlite3_bind_double(statement, place, number)
            case .text(let text): result = sqlite3_bind_text(statement, place, text, -1, copied)
            case .bytes(let data): result = data.withUnsafeBytes { sqlite3_bind_blob(statement, place, $0.baseAddress, Int32(data.count), copied) }
            }
            guard result == SQLITE_OK else { throw Self.unreadable }
        }
        let count = sqlite3_column_count(statement), names = (0..<count).map { sqlite3_column_name(statement, $0).map { String(cString: $0).lowercased() } ?? "" }
        var rows: [Row] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return rows
            case SQLITE_ROW where rows.count < most: rows.append(Row(names: names, values: (0..<count).map { Self.value(statement, $0) }))
            default: throw Self.unreadable
            }
        }
    }

    private static func value(_ statement: OpaquePointer, _ column: Int32) -> Value {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_INTEGER: return .number(sqlite3_column_int64(statement, column))
        case SQLITE_FLOAT: return .fraction(sqlite3_column_double(statement, column))
        case SQLITE_TEXT: return sqlite3_column_text(statement, column).map { .text(String(cString: $0)) } ?? .none
        case SQLITE_BLOB: return .bytes(sqlite3_column_blob(statement, column).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, column))) } ?? Data())
        default: return .none
        }
    }
}

/// The PS5's list of games with saves, and of the people who use it.
struct PS5List {
    let games: [PS5Game]
    let users: [PS5User]
    /// Saves may be in a folder that is called like another version of the game. By folder, the game they are from.
    let owners: [String: String]

    init(_ data: Data) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ps5-list-" + UUID().uuidString)
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try self.init(SmallDatabase(file))
    }

    init(_ list: SmallDatabase) throws {
        var people: [String: PS5User] = [:]
        for row in try list.run("SELECT * FROM user_info_tbl") {
            guard let id = Self.id(row) else { continue }
            // Not every system version has all of these.
            people[id] = PS5User(id: row["user_id"].text, name: row["user_name"].text ?? row["online_id"].text ?? "User " + id, uuid: row["uuid"].text, account: row["account_id"].text)
        }
        var games: [UInt32: PS5Game] = [:]
        // Kind 3 are PS5 saves. PS4 saves have another format.
        for row in try list.run("SELECT id, path, actual_size FROM dir_entry_info_tbl WHERE target_type = 3") {
            guard let id = row["id"].number.flatMap({ UInt32(exactly: $0) }), let path = row["path"].text, let size = row["actual_size"].number, size >= 0 else { continue }
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count == 5, Data(hexText: parts[2])?.count == 4, GameID.isPS5(parts[4]), path.hasPrefix(PS5Record.folder(user: parts[2], game: parts[4])) else { continue }
            let owner = parts[2].lowercased()
            if people[owner] == nil { people[owner] = PS5User(id: "0x" + owner, name: "User " + owner, uuid: nil, account: nil) }
            if let user = people[owner] { games[id] = PS5Game(id: id, game: parts[4], user: user, size: size, folder: path) }
        }
        self.games = games.values.sorted { $0.id < $1.id }
        // Not every PS5 has this table in the same shape, and nothing depends on it.
        let folders = (try? list.run("SELECT title_id, path_to_title_id FROM users_savedata_tbl ORDER BY title_id")) ?? []
        owners = folders.reduce(into: [:]) { owners, row in
            if let game = row["title_id"].text, let folder = row["path_to_title_id"].text, game != folder, GameID.isPS5(game), GameID.isPS5(folder) { owners[folder] = game }
        }
        users = people.values.sorted { $0.id < $1.id }
    }

    private static func id(_ row: SmallDatabase.Row) -> String? { PS5User(id: row["user_id"].text, name: nil, uuid: nil, account: nil)?.id }

    /// How much of one game goes, and how much of it are the copies the PS5 makes by itself.
    struct Load {
        let game: String
        let size: UInt64
        let spare: UInt64
    }

    /// The list an upload brings along: the PS5's own one, with nothing in it but these games and this user.
    /// - Returns: the numbers the games have in it, and the name the user signs in with.
    static func only(_ loads: [Load], of user: PS5User, in file: URL, now: Date = Date()) throws -> (entries: [UInt32], login: String) {
        let list = try SmallDatabase(file, change: true)
        // The order of the columns is the same on every PS5, but not what they are called.
        guard var person = try list.run("SELECT * FROM user_info_tbl").first(where: { id($0) == user.id }), person.values.count == 14 else {
            throw GarlicError.told("This user is not on your PS5 any more. Import a save from it to refresh its users.")
        }
        // Signed in, the main user, and saves may go both ways.
        for (column, value) in [(7, SmallDatabase.Value.text("np")), (8, .number(1)), (9, .number(1)), (10, .number(0)), (12, .number(1)), (13, .number(1))] { person.values[column] = value }

        let known = try list.run("SELECT * FROM dir_entry_info_tbl WHERE target_type = 3")
        var used = Set(known.compactMap { $0["id"].number }), rows: [(table: String, values: [SmallDatabase.Value])] = [("user_info_tbl", person.values)], entries: [UInt32] = []
        for load in loads {
            let folder = PS5Record.folder(user: user.id, game: load.game), size = SmallDatabase.Value.number(Int64(clamping: load.size))
            let old = known.first { row in row["path"].text.map { ($0.hasSuffix("/") ? String($0.dropLast()) : $0).lowercased() == folder.lowercased() } ?? false }
            var entry: SmallDatabase.Row
            if let old { entry = old } else {
                // A game this PS5 has no saves of gets a number nobody has.
                var free: Int64 = 0x10000
                while used.contains(free) { free += 1 }
                used.insert(free)
                entry = SmallDatabase.Row(names: ["id", "path", "partition", "target_type", "target_subtype", "title_id", "content_id", "actual_size", "transfer_size", "required_size", "required_zone_size"],
                                          values: [.number(free), .text(folder + "/"), .number(1), .number(3), .number(0), .text(""), .text(""), .none, .none, .none, .number(0)])
            }
            for name in ["actual_size", "transfer_size", "required_size"] {
                guard let column = entry.names.firstIndex(of: name) else { throw SmallDatabase.unreadable }
                entry.values[column] = size
            }
            let totals = try list.run("SELECT * FROM users_savedata_tbl WHERE user_id = ? AND upper(title_id) = ?", [person["user_id"], .text(load.game)]).first
            var total = totals?.values ?? [person["user_id"], .text(load.game), .text(load.game), .none, .none, .number(1), .number(1), .number(0), .number(Int64(now.timeIntervalSince1970))]
            guard total.count == 9, let number = entry["id"].number.flatMap({ UInt32(exactly: $0) }) else { throw SmallDatabase.unreadable }
            total[3] = size
            total[4] = .number(Int64(clamping: load.spare))
            rows += [("users_savedata_tbl", total), ("dir_entry_info_tbl", entry.values)]
            entries.append(number)
        }

        try list.run("BEGIN IMMEDIATE")
        for table in ["user_info_tbl", "users_savedata_tbl", "dir_entry_info_tbl", "app_info_tbl", "app_service_ac_tbl", "app_service_fgc_tbl", "capture_info_tbl"] { try list.run("DELETE FROM " + table) }
        for (table, values) in rows {
            try list.run("INSERT INTO \(table) VALUES (\(values.map { _ in "?" }.joined(separator: ", ")))", values)
        }
        try list.run("COMMIT")
        guard try list.run("PRAGMA integrity_check").first?.values == [.text("ok")] else { throw SmallDatabase.unreadable }
        return (entries, person.values[4].text ?? "")
    }
}
