import SwiftUI
import GarlicCore

/// A short line in colour. The editor says what it means, and the app has the colour.
struct EditorNote: Decodable, Equatable, Hashable { let text: String; let tone: String? }

/// The groups of an editor with the values an open file has now.
struct EditorSheet: Decodable {
    struct Limits: Decodable, Equatable {
        let min, max: EditorValue?
        let usual: [EditorValue]?
        /// The usual range is only what somebody tried, not what the game allows.
        let tried: Bool?
        func isUnusual(_ value: Double) -> Bool {
            guard let usual, usual.count == 2, let least = usual[0].double, let most = usual[1].double else { return false }
            return value < least || value > most
        }
    }
    struct Entry: Decodable, Identifiable, Hashable {
        let value: EditorValue
        let name: String
        let group, detail, warning, tag: String?
        let note: EditorNote?
        let choose: Bool?
        let stats: [String: EditorValue]?
        var id: EditorValue { value }
    }
    struct Control: Decodable, Identifiable {
        let id, kind, name: String
        let detail, status, warning, off, list, unit, look, pattern, section, help: String?
        let note: EditorNote?
        let value: EditorValue?
        let limits: Limits?
        let options: [Entry]?
        /// The name of the value, when it is one of a list.
        let shown: String?
        let on: [EditorValue]?
        let count, bytes: Int?
        let step: Double?
        let columns: [Control]?
        let add, all: Bool?
        /// Each thing exists only once, so the ones that are there already are not offered.
        let once: Bool?
        /// The things that are there, also in other lists.
        let had: [EditorValue]?
        /// What Max All says instead, such as Max Level.
        let allName: String?
        /// Nobody has tried in the game what this changes.
        let untested: Bool?
        /// The same for deleting a row.
        let untestedDelete: Bool?
        /// An info that only stands at the end of the line below a name.
        let line: Bool?
        let delete: EditorValue?
        var isLong: Bool { kind == "table" || kind == "flags" }
    }
    /// More about a section of a page.
    struct Section: Decodable { let help, allName: String?; let note: EditorNote?; let all, untested: Bool? }
    struct Group: Decodable, Identifiable {
        let name: String
        let detail, area, icon, help: String?
        let note: EditorNote?
        let untested: Bool?
        let sections: [String: Section]?
        let controls: [Control]
        let changes: Int
        var id: String { name }
    }
    let groups: [Group]
    /// By filter and list, which entries have the tag in this save.
    let tagged: [String: [String: EditorValue]]
    let changes: Int
    let undo, redo: Int?
}
struct EditorRow: Decodable, Identifiable {
    let id: EditorValue
    let level: Int
    let group, tag, ask: String?
    let stays: Bool?
    let cells: [String: EditorValue]
    let names: [String: String]
    /// The number of rows inside, by column and then by tag.
    let counts: [String: [String: Int]]
    /// Empty when the button works, or why it does not.
    let buttons: [String: String]
}

/// Changes that were not saved when the app ended. They are offered when the same file is opened again.
struct EditorDraft: Codable {
    let steps: String
    let count: Int
    /// The file as it was. After any other change to it, the steps would not fit.
    let stamp: Date
    let made: Date

    private static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("GarlicTransfer/Editors/unsaved.json")
    private static func read() -> [String: EditorDraft] { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: EditorDraft].self, from: $0) } ?? [:] }
    private static func write(_ all: [String: EditorDraft]) {
        // Nobody comes back to something this old.
        let left = all.filter { $0.value.made.timeIntervalSinceNow > -30 * 86400 }
        if left.isEmpty { try? FileManager.default.removeItem(at: file); return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(left).write(to: file, options: .atomic)
    }
    static subscript(_ key: String) -> EditorDraft? {
        get { read()[key] }
        set {
            var all = read()
            guard newValue != nil || all[key] != nil else { return }
            all[key] = newValue
            write(all)
        }
    }
}

/// One file of a save, open in the editor of its game. Nothing is written before it is saved.
@MainActor final class EditorSession: ObservableObject {
    /// Larger files are for the hex editor.
    static let largest: Int64 = 64 * 1024 * 1024
    enum State: Equatable {
        case opening, open
        /// Why the editor cannot change this file.
        case closed(String)
    }
    /// A table, or the one inside a row.
    struct Table: Hashable { let path: [String]; let outer: EditorValue? }

    @Published private(set) var state = State.opening
    @Published private(set) var sheet: EditorSheet?
    @Published private(set) var rows: [Table: [EditorRow]] = [:]
    @Published private(set) var lists: [String: [EditorSheet.Entry]] = [:]
    @Published private(set) var changes = 0
    @Published private(set) var working = false
    /// This version of the game is new to the editor.
    @Published private(set) var warning = ""
    /// What a button did, by control.
    @Published private(set) var said: [String: String] = [:]
    @Published var notice: String?
    /// Changes from an earlier time that were never saved.
    @Published private(set) var draft: EditorDraft?
    /// The limits of cells somebody has touched, by place.
    private var limits: [String: EditorSheet.Limits] = [:]
    /// What was there when the file was opened.
    private var first: [String: EditorValue] = [:]
    private var firstTags: [Table: [EditorValue: String]] = [:]
    private var firstOn: [String: Set<EditorValue>] = [:]
    private var firstCounts: [String: Int] = [:]
    private(set) var info: EditorInfo?
    /// Warnings somebody has read already.
    var accepted = Set<String>()
    private var url: URL?
    private var stamp: Date?
    private var engine: EditorEngine?
    /// The start of the engine that has this file open. Another one has to open it first.
    private var life = 0
    private var revive: (() async -> Bool)?
    /// Everything that was changed, to repeat it in an engine that had to start again.
    private var steps = ""
    private var key = ""
    /// The tables on the screen. The others are read again when they come back.
    private var needed = Set<Table>()
    private var stale = Set<Table>()
    /// Goes up with every file, so a slow answer for the last one is not shown.
    private var turn = 0
    /// The row that was added last.
    private(set) var added: EditorValue?

    private static func date(_ url: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
    private func forget() {
        sheet = nil; rows = [:]; lists = [:]; changes = 0; said = [:]; limits = [:]; first = [:]; firstTags = [:]; firstOn = [:]; firstCounts = [:]
        warning = ""; accepted = []; steps = ""; draft = nil; stale = []
    }
    /// One after the other, however fast somebody taps.
    private func alone<Answer>(_ work: () async throws -> Answer) async rethrows -> Answer {
        while working { try? await Task.sleep(nanoseconds: 20_000_000) }
        working = true
        defer { working = false }
        return try await work()
    }

    // MARK: Opening and saving

    private struct Opened: Decodable { let no, warning: String? }
    private struct Changed: Decodable { let said, error, steps: String?; let row: EditorValue?; let changes: Int }
    private static let elsewhere = "This file was changed somewhere else. Close the editor and open it again."

    /// - Parameter revive: starts the engine again with the same editor.
    func open(_ url: URL, key: String, info: EditorInfo, engine: EditorEngine, revive: @escaping () async -> Bool) async {
        turn += 1
        let mine = turn
        self.engine = engine
        self.info = info
        self.url = url
        self.key = key
        self.revive = revive
        forget()
        state = .opening
        do {
            let size = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            guard size <= Self.largest else { throw EditorTrouble(words: "This file is too large for the editor.") }
            stamp = Self.date(url)
            let answer: Opened = try await engine.ask("open", try await engine.offer(url), url.lastPathComponent)
            guard mine == turn else { return }
            life = engine.life
            if let no = answer.no { state = .closed(no); return }
            warning = answer.warning ?? ""
            try await look(mine)
            guard mine == turn else { return }
            state = .open
            if let old = EditorDraft[key] { if old.stamp == stamp, old.count > 0 { draft = old } else { EditorDraft[key] = nil } }
        } catch { if mine == turn { state = .closed(error.localizedDescription) } }
    }
    func shut(_ words: String) { turn += 1; forget(); state = .closed(words) }

    /// iPadOS can end the web view to free memory. Then the file is opened again, with everything that was changed.
    private func ensure() async throws {
        guard let engine, let url else { throw EditorTrouble(words: "The editor stopped.") }
        guard stopped else { return }
        guard await revive?() == true else { throw EditorTrouble(words: "The editor stopped.") }
        guard Self.date(url) == stamp else { throw EditorTrouble(words: Self.elsewhere) }
        let answer: Opened = try await engine.ask("open", try await engine.offer(url), url.lastPathComponent)
        if let no = answer.no { throw EditorTrouble(words: no) }
        if !steps.isEmpty {
            let done: Changed = try await engine.ask("resume", steps)
            if let error = done.error { throw EditorTrouble(words: error) }
        }
        life = engine.life
    }
    private func keep(_ answer: Changed) {
        guard answer.changes > 0 else { return drop() }
        guard let now = answer.steps else { return }
        steps = now
        EditorDraft[key] = stamp.map { EditorDraft(steps: now, count: answer.changes, stamp: $0, made: Date()) }
    }
    /// Brings back what was not saved last time, or leaves it.
    func takeDraft(_ yes: Bool) async {
        guard let old = draft else { return }
        draft = nil
        guard yes else { EditorDraft[key] = nil; return }
        let mine = turn
        await alone {
            do {
                try await ensure()
                guard let engine else { return }
                let done: Changed = try await engine.ask("resume", old.steps)
                guard mine == turn else { return }
                if let error = done.error { EditorDraft[key] = nil; notice = "The changes could not be restored. " + error } else { keep(done) }
                try await look(mine)
            } catch { if mine == turn { notice = error.localizedDescription } }
        }
    }
    /// Somebody leaves without saving.
    func drop() { steps = ""; if !key.isEmpty { EditorDraft[key] = nil } }

    /// Reads the page again, with the tables that are on it.
    private func look(_ mine: Int) async throws {
        guard let engine else { return }
        let sheet: EditorSheet = try await engine.ask("page")
        for name in Set(sheet.groups.flatMap(\.controls).flatMap { [$0.list] + ($0.columns ?? []).map(\.list) }.compactMap { $0 }) where lists[name] == nil {
            let list: [EditorSheet.Entry] = try await engine.ask("list", name)
            guard mine == turn else { return }
            lists[name] = list
        }
        guard mine == turn else { return }
        for control in sheet.groups.flatMap(\.controls) {
            if let value = control.value, first[control.id] == nil { first[control.id] = value }
            if let on = control.on, firstOn[control.id] == nil { firstOn[control.id] = Set(on) }
            if let count = control.count, firstCounts[control.id] == nil { firstCounts[control.id] = count }
        }
        // Cells somebody has typed in count before saving, on every page.
        let typed = rows.keys.filter { table in let start = table.path.joined(separator: "/") + "/"; return limits.keys.contains { $0.hasPrefix(start) } }
        stale = Set(rows.keys).subtracting(needed).subtracting(typed)
        for table in needed.union(typed) { try await read(table, mine) }
        guard mine == turn else { return }
        self.sheet = sheet
        changes = sheet.changes
    }
    private func read(_ table: Table, _ mine: Int) async throws {
        guard let engine else { return }
        let list: [EditorRow] = try await engine.ask("rows", table.path, table.outer?.plain ?? NSNull())
        guard mine == turn else { return }
        for row in list { for (column, value) in row.cells where first[place(table.path + [column], row.id)] == nil { first[place(table.path + [column], row.id)] = value } }
        if firstTags[table] == nil { firstTags[table] = Dictionary(list.map { ($0.id, $0.tag ?? "") }, uniquingKeysWith: { one, _ in one }) }
        // A row that was added or deleted makes room for itself.
        let same = rows[table].map { $0.map(\.id) == list.map(\.id) } ?? true
        withAnimation(same ? nil : Motion.glide) { rows[table] = list }
        stale.remove(table)
    }
    /// The tables that are on the page now.
    func need(_ tables: Set<Table>) {
        needed = tables
        let new = tables.filter { rows[$0] == nil || stale.contains($0) }
        guard !new.isEmpty else { return }
        let mine = turn
        Task {
            await alone {
                do { try await ensure(); for table in new { try await read(table, mine) } } catch { if mine == turn { notice = error.localizedDescription } }
            }
        }
    }
    private func place(_ path: [String], _ row: EditorValue?) -> String { path.joined(separator: "/") + "|" + (row?.words ?? "") }
    /// Whether a value is another one than in the file.
    func isChanged(_ path: [String], _ row: EditorValue?, _ value: EditorValue?) -> Bool {
        guard let value else { return false }
        return (row == nil ? first[path[0]] : first[place(path, row)]).map { $0 != value } ?? false
    }
    /// Whether something in a long list was on when the file was opened. It stays in sight when it is turned off.
    func wasOn(_ control: String, _ value: EditorValue) -> Bool { firstOn[control]?.contains(value) == true }
    /// A list of a few rows. It stays one when rows are added.
    func isShort(_ control: EditorSheet.Control) -> Bool {
        control.kind == "flags" ? (control.list.flatMap { lists[$0]?.count } ?? 99) <= 8 : (firstCounts[control.id] ?? control.count ?? 99) <= 8
    }
    /// Rows that got their tag through a change stay until the file is opened again.
    func isHidden(_ row: EditorRow, in table: Table, _ tags: Set<String>) -> Bool {
        guard let tag = row.tag, tags.contains(tag) else { return false }
        return firstTags[table]?[row.id] == tag
    }
    /// Entries of a list that a filter hides in this save.
    func tagged(_ tag: String, _ list: String) -> Set<EditorValue> {
        if case .list(let values)? = sheet?.tagged[tag]?[list] { return Set(values) }
        return []
    }

    // MARK: Changing

    /// One step. The engine refuses what does not fit in the save.
    /// - Parameters:
    ///   - ids: the controls of a section, for Max All.
    ///   - rows: the rows of a column, for Max All.
    @discardableResult func change(_ what: String, _ path: [String], row: EditorValue? = nil, value: EditorValue? = nil, on: Bool? = nil, values: [EditorValue]? = nil, outer: EditorValue? = nil, ids: [String]? = nil, rows: [EditorValue]? = nil) async -> Bool {
        let mine = turn
        return await alone {
            guard state == .open, mine == turn else { return false }
            var step: [String: Any] = ["do": what, "path": path, "value": value?.plain ?? NSNull()]
            if let row { step["row"] = row.plain }
            if let on { step["on"] = on }
            if let values { step["values"] = values.map(\.plain) }
            if let outer { step["outer"] = outer.plain }
            if let ids { step["ids"] = ids }
            if let rows { step["rows"] = rows.map(\.plain) }
            return await tell("change", step, mine) { [self] answer in
                added = answer.row
                if let error = answer.error { notice = error }
                else if what == "max" || what == "adds", let words = answer.said, !words.isEmpty { notice = words + "." }
                else { said = answer.said.flatMap { $0.isEmpty ? nil : [place(path, row): $0] } ?? [:] }
            }
        }
    }
    /// One change back, or forward again.
    func undo(forward: Bool = false) async {
        let mine = turn
        _ = await alone { await tell("back", forward, mine) { [self] _ in said = [:] } }
    }
    private var stopped: Bool { engine.map { !$0.running || $0.life != life } ?? true }
    private func tell(_ function: String, _ value: Any, _ mine: Int, _ then: (Changed) -> Void) async -> Bool {
        do {
            try await ensure()
            guard let engine else { return false }
            let answer: Changed = try await engine.ask(function, value)
            guard mine == turn else { return false }
            keep(answer)
            then(answer)
            try await look(mine)
            return answer.error == nil
        } catch {
            guard mine == turn else { return false }
            await recover(error, mine)
            return false
        }
    }
    /// The engine ended in the middle of a step. Everything before it is still known.
    private func recover(_ error: Error, _ mine: Int) async {
        let stopped = stopped
        do {
            try await ensure()
            try await look(mine)
            notice = error.localizedDescription + (stopped ? " It started again. The last step is missing, and your other changes are still there." : "")
        } catch {
            guard mine == turn else { return }
            turn += 1
            let words = error.localizedDescription, kept = url.flatMap(Self.date) == stamp && EditorDraft[key] != nil
            forget()
            state = .closed(kept ? words + " Your changes are offered when you open the file again." : words)
        }
    }
    func words(after path: [String], _ row: EditorValue? = nil) -> String? { said[place(path, row)] }
    struct Cell: Decodable { let limits: EditorSheet.Limits?; let options: [EditorSheet.Entry]? }
    /// What one cell can be.
    func cell(_ path: [String], _ row: EditorValue) async -> Cell? {
        await alone {
            guard (try? await ensure()) != nil, let engine, let cell: Cell = try? await engine.ask("cell", path, row.plain) else { return nil }
            if let found = cell.limits { limits[place(path, row)] = found }
            return cell
        }
    }
    /// The limits that somebody went past, because the game itself does not allow the value or nobody has tried it.
    func alarm(_ path: [String], _ row: EditorValue?, _ control: EditorSheet.Control, _ value: EditorValue?) -> EditorSheet.Limits? {
        guard isChanged(path, row, value), let number = value?.double, let limits = control.limits ?? limits[place(path, row)], limits.isUnusual(number) else { return nil }
        return limits
    }
    /// How many of them there are, to ask once before saving.
    var alarms: Int {
        let own = (sheet?.groups.flatMap(\.controls) ?? []).filter { alarm([$0.id], nil, $0, $0.value) != nil }.count
        let cells = rows.reduce(0) { count, table in
            count + table.value.reduce(0) { count, row in
                count + row.cells.filter { id, value in
                    let path = table.key.path + [id]
                    guard let known = limits[place(path, row.id)], let number = value.double else { return false }
                    return known.isUnusual(number) && isChanged(path, row.id, value)
                }.count
            }
        }
        return own + cells
    }

    private struct Finished: Decodable { let error: String?; let size: Int?; let changes: Int? }
    /// Writes the file. The engine has opened the result again and compared every value before that.
    func save(_ model: Model) async -> Bool {
        let mine = turn
        return await alone {
            guard let url, state == .open, mine == turn else { return false }
            guard changes > 0 else { return true }
            do {
                try await ensure()
                guard let engine else { return false }
                guard Self.date(url) == stamp else { throw EditorTrouble(words: Self.elsewhere) }
                let done: Finished = try await engine.ask("finish")
                if let error = done.error { notice = error; try await look(mine); return false }
                guard let size = done.size, size > 0 else { throw EditorTrouble(words: "The editor returned no file.") }
                var bytes = Data(capacity: size)
                // Three bytes are four letters, so the parts can be put together.
                while bytes.count < size {
                    let answer = try await engine.call("part", [bytes.count, 3 * 1024 * 1024])
                    guard let part = Data(base64Encoded: answer), !part.isEmpty else { throw EditorTrouble(words: "The editor returned no file.") }
                    bytes.append(part)
                }
                guard bytes.count == size else { throw EditorTrouble(words: "The editor returned an incomplete file.") }
                guard Self.date(url) == stamp else { throw EditorTrouble(words: Self.elsewhere) }
                let ready = bytes
                try await aside(.userInitiated) { try ready.write(to: url, options: .atomic) }
                stamp = Self.date(url)
                drop()
                model.refreshLibrary()
                first = [:]; said = [:]; limits = [:]; firstTags = [:]; firstOn = [:]
                _ = try await engine.call("kept", [])
                try await look(mine)
                return true
            } catch {
                notice = error.localizedDescription
                return false
            }
        }
    }
}
