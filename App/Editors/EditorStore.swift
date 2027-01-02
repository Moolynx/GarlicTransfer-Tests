import SwiftUI
import GarlicCore

/// What an editor says about itself, before a save is open.
struct EditorInfo: Codable, Equatable {
    struct Pattern: Codable, Equatable { let match, name: String }
    struct Filter: Codable, Equatable, Identifiable {
        let tag, name: String
        let on, script: Bool?
        var id: String { tag }
    }
    struct Stat: Codable, Equatable, Identifiable { let id, name: String; let low: Bool? }
    let name, version, status: String
    let filters: [Filter]
    let stats: [Stat]
    /// It can tell what a file is about, such as the quest.
    let summary: Bool
    let files: [Pattern]
    func fits(_ name: String) -> Bool { files.contains { EditorFile.fits(name, $0.match) } }
    /// "Editor 1.0, beta"
    var words: String { "Editor " + version + (status == "tested" ? "" : ", beta") }
}
/// What a file of a save is about: the quest, the play time, and its place in the order the game saved.
struct FileSummary: Codable, Equatable {
    let name, detail: String
    let order: Double?
    /// When the game saved it, in a form that sorts by itself.
    let saved: String?
}
extension FileSummary {
    /// An editor can also say the date as seconds since 1970, in UTC.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        name = try box.decode(String.self, forKey: .name)
        detail = try box.decode(String.self, forKey: .detail)
        order = try box.decodeIfPresent(Double.self, forKey: .order)
        if let seconds = try? box.decodeIfPresent(Double.self, forKey: .saved) { saved = Date(timeIntervalSince1970: seconds).formatted(.iso8601) } else { saved = try box.decodeIfPresent(String.self, forKey: .saved) }
    }
}

/// The editors of the folder "Editors" on GitHub. What was used once stays here, for a time without internet.
@MainActor final class EditorStore: ObservableObject {
    private struct Kept: Codable {
        var tag: String?
        var list: [EditorFile] = []
        /// The files that are here, by the ID in their name.
        var here: [String: EditorFile] = [:]
        /// By content.
        var infos: [String: EditorInfo] = [:]
    }
    @Published private var kept = Kept()
    /// By file. An empty name stands for a file the editor does not know.
    @Published private var summaries: [String: FileSummary] = [:]
    let engine = EditorEngine()
    /// The editor the engine has read.
    private var loaded = "", life = 0
    /// The last one it was given, also when it had to start again.
    private var used: EditorFile?
    /// A save is open. Its editor only changes when its page says so.
    private var held = false
    /// Came from GitHub while a save is open.
    @Published private(set) var newer: EditorFile?
    private var refreshing = Set<String>()
    private var checked = Date.distantPast
    private var checking: Task<Void, Never>?
    private var preparing: [String: Task<EditorInfo?, Never>] = [:]
    private var games: [String: String?] = [:]
    private var queue: [Wanted] = []
    private var reading: Task<Void, Never>?
    /// It still finds out what some files are about.
    @Published private(set) var isReading = false
    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("GarlicTransfer/Editors", isDirectory: true)
    private let notes = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("summaries.json")

    init() {
        if let data = try? Data(contentsOf: folder.appendingPathComponent("list.json")), let value = try? JSONDecoder().decode(Kept.self, from: data) { kept = value }
        if let data = try? Data(contentsOf: notes), let value = try? JSONDecoder().decode([String: FileSummary].self, from: data) { summaries = value }
        // Editors that were replaced since the app started last time.
        let names = Set(kept.here.values.map { $0.sha + ".js" })
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "js" && !names.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }
    private func write() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(kept).write(to: folder.appendingPathComponent("list.json"), options: .atomic)
    }
    private func place(_ file: EditorFile) -> URL { folder.appendingPathComponent(file.sha + ".js") }

    // MARK: Which editor

    /// The file for a game. One is enough for all regions.
    private func file(for game: String) -> EditorFile? {
        if let known = games[game] { return known.flatMap { id in kept.list.first { $0.game == id } } }
        let found = kept.list.first { $0.game == game } ?? kept.list.first { file in
            if let one = GameTitles.regions.entry(for: file.game)?.concept, let other = GameTitles.regions.entry(for: game)?.concept { return one == other }
            return GameTitles.compare(game, with: file.game) == .matching
        }
        games[game] = .some(found?.game)
        return found
    }
    /// The one that is used right now. GitHub may have a newer one already.
    private func current(_ game: String) -> EditorFile? { file(for: game).map { kept.here[$0.game] ?? $0 } }
    /// What is known about the editor of a game. Nil without one.
    func info(for game: String) -> EditorInfo? { current(game).flatMap { kept.infos[$0.sha] } }

    // MARK: Asking GitHub

    /// A test can bring its own folder.
    private var source: String {
        #if DEBUG
        if let own = UserDefaults.standard.string(forKey: "editorSource") { return own }
        #endif
        return "https://api.github.com/repos/Moolynx/GarlicTransfer"
    }
    private func ask(_ path: String, kind: String, tag: String? = nil, wait: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: source + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = wait
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(kind, forHTTPHeaderField: "Accept")
        if let tag { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let (data, answer) = try await URLSession.shared.data(for: request)
        guard let answer = answer as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, answer)
    }
    /// Looks what is in the folder, at most once a minute. Nothing about the user or the saves is sent.
    private func check(wait: TimeInterval = 5) async {
        if let checking { return await checking.value }
        guard Date().timeIntervalSince(checked) > 60 else { return }
        let work = Task {
            guard let (data, answer) = try? await ask("/contents/Editors", kind: "application/vnd.github+json", tag: kept.list.isEmpty ? nil : kept.tag, wait: wait) else { return }
            if answer.statusCode == 304 { checked = Date(); return }
            guard answer.statusCode == 200, let list = try? EditorFile.list(data) else { return }
            checked = Date()
            guard list != kept.list || kept.tag == nil else { return }
            kept.list = list
            kept.tag = answer.value(forHTTPHeaderField: "ETag")
            games = [:]
            let old = kept.here.values.filter { file in !list.contains { $0.game == file.game } }
            for file in old { kept.here[file.game] = nil; kept.infos[file.sha] = nil }
            write()
        }
        checking = work
        await work.value
        checking = nil
    }
    private func isHere(_ file: EditorFile) -> Bool { FileManager.default.fileExists(atPath: place(file).path) }
    private func fetch(_ file: EditorFile) async -> Bool {
        if isHere(file) { return true }
        guard let (data, answer) = try? await ask("/git/blobs/" + file.sha, kind: "application/vnd.github.raw+json", wait: 20), answer.statusCode == 200, file.isContent(data) else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? data.write(to: place(file), options: .atomic)) != nil
    }
    /// From now on this is the editor of its game. The file of the last one goes when the app starts again, because something may still read it.
    private func take(_ file: EditorFile) {
        guard kept.here[file.game] != file else { return }
        if let old = kept.here[file.game] { kept.infos[old.sha] = nil }
        kept.here[file.game] = file
        write()
    }
    /// Looks for a newer editor while the one that is here works already.
    private func refresh(_ game: String) {
        guard refreshing.insert(game).inserted else { return }
        Task {
            defer { refreshing.remove(game) }
            // Nobody waits for this one, so a slow connection gets its time.
            await check(wait: 30)
            guard let file = file(for: game), kept.here[file.game] != file, await fetch(file) else { return }
            if held { newer = file } else { take(file); _ = await prepare(game) }
        }
    }

    // MARK: While a save is open

    /// Reads the editor of a game for a save that opens now. It stays the same until the page takes a newer one or closes.
    func open(_ game: String) async -> EditorInfo? {
        let info = await prepare(game)
        if info == nil { used = nil }
        if !Task.isCancelled { held = true }
        return info
    }
    /// Nothing was changed yet, so the page can go on with the newer one.
    func takeNewer() {
        guard let file = newer else { return }
        newer = nil
        take(file)
        used = file
    }
    func close() {
        held = false
        guard let file = newer else { return }
        newer = nil
        take(file)
        Task { _ = await prepare(file.game) }
    }

    /// Reads the editor of a game. One that is here is used at once, and GitHub is asked meanwhile.
    /// Nil when the game has none, or none that this app can read.
    func prepare(_ game: String) async -> EditorInfo? {
        if let running = preparing[game] { return await running.value }
        let work = Task { () -> EditorInfo? in
            if held {
                guard let used else { return nil }
                return await load(used)
            }
            if let file = current(game), isHere(file), let info = await load(file) { take(file); refresh(game); return info }
            // As far as anybody knows, there is none.
            if !kept.list.isEmpty, file(for: game) == nil { refresh(game); return nil }
            await check()
            guard let file = file(for: game), await fetch(file) else {
                // A slow answer does not hold up the save. The page changes to the editor when it is here.
                refresh(game)
                return nil
            }
            take(file)
            return await load(file)
        }
        preparing[game] = work
        let info = await work.value
        preparing[game] = nil
        return info
    }
    private func load(_ file: EditorFile) async -> EditorInfo? {
        if loaded == file.sha, engine.running, engine.life == life, let known = kept.infos[file.sha] { return known }
        loaded = ""
        used = file
        do {
            let info: EditorInfo = try await engine.ask("load", try await engine.offer(place(file), editor: true))
            loaded = file.sha
            life = engine.life
            if kept.infos[file.sha] != info { kept.infos[file.sha] = info; write() }
            return info
        } catch {
            kept.infos[file.sha] = nil
            return nil
        }
    }

    // MARK: What the files are about

    struct Wanted: Equatable { let key: String; let copy: UUID; let path: String }
    /// The same file in a later copy of the save has the same key, so it is read once.
    private func key(_ file: SaveFile, _ entry: SaveEntry) -> String {
        let place = file.date.map { String(Int64($0.timeIntervalSince1970 * 1000)) } ?? entry.id.uuidString
        return [current(entry.gameID)?.sha ?? "", entry.slot, file.path, String(file.bytes), place].joined(separator: "|")
    }
    func summary(_ file: SaveFile, of entry: SaveEntry) -> FileSummary? { summaries[key(file, entry)].flatMap { $0.name.isEmpty ? nil : $0 } }

    private struct Newest { let files: [SaveFile]; let editor: String; let known: Int; let file: SaveFile? }
    private var newest: [UUID: Newest] = [:]
    /// The newest file of a save: the one the game saved last, among those the editor knows. The page asks
    /// again whenever something on it changes, so the answer is kept.
    func newest(_ files: [SaveFile], of entry: SaveEntry) -> SaveFile? {
        // An editor that is known but not read yet cannot say which files are its own.
        let editor = info(for: entry.gameID) == nil ? "" : current(entry.gameID)?.sha ?? ""
        if let last = newest[entry.id], last.known == summaries.count, last.editor == editor, last.files == files { return last.file }
        let file = findNewest(files, of: entry)
        newest[entry.id] = Newest(files: files, editor: editor, known: summaries.count, file: file)
        return file
    }
    private func findNewest(_ files: [SaveFile], of entry: SaveEntry) -> SaveFile? {
        let info = info(for: entry.gameID), fitting = files.filter { info?.fits($0.name) == true }
        guard fitting.isEmpty else { return ordered(fitting, of: entry).first }
        // Without an editor, the largest of the newest files is most likely the save itself.
        let last = files.compactMap(\.date).max()
        return files.filter { $0.date == last }.max { $0.bytes < $1.bytes } ?? files.max { $0.bytes < $1.bytes }
    }
    /// The newest first. The order of the game counts more than the dates, when all of them are known.
    func ordered(_ files: [SaveFile], of entry: SaveEntry) -> [SaveFile] {
        let list = SaveOrder.saved.sorted(files), known = list.map { summary($0, of: entry) }
        if !known.contains(where: { $0?.order == nil }) { return zip(list, known).sorted { ($0.1?.order ?? 0) > ($1.1?.order ?? 0) }.map(\.0) }
        if !known.contains(where: { $0?.saved == nil }) { return zip(list, known).sorted { ($0.1?.saved ?? "") > ($1.1?.saved ?? "") }.map(\.0) }
        return list
    }
    /// Reads what these files are about, one after the other. What is asked for last comes first.
    func look(_ files: [(file: SaveFile, entry: SaveEntry)], model: Model) {
        guard let game = files.first?.entry.gameID, let info = info(for: game), info.summary else { return }
        let new = files.compactMap { one -> Wanted? in
            guard let copy = one.entry.editable?.id, info.fits(one.file.name), one.file.bytes <= EditorSession.largest else { return nil }
            let wanted = Wanted(key: key(one.file, one.entry), copy: copy, path: one.file.path)
            return summaries[wanted.key] == nil ? wanted : nil
        }
        guard !new.isEmpty else { return }
        queue = new + queue.filter { !new.contains($0) }
        guard reading == nil else { return }
        isReading = true
        reading = Task {
            var tired = 0
            while !queue.isEmpty, tired < 3 {
                let part = Array(queue.prefix(4))
                queue.removeFirst(part.count)
                guard await prepare(game) != nil else { break }
                if !(await read(part, model)) { tired += 1 }
            }
            queue = []
            reading = nil
            isReading = false
            if summaries.count > 4000 { summaries = [:] }
            try? JSONEncoder().encode(summaries).write(to: notes, options: .atomic)
        }
    }
    private func read(_ part: [Wanted], _ model: Model) async -> Bool {
        var asked: [[String: String]] = [], keys: [String] = []
        for one in part where summaries[one.key] == nil {
            guard let folder = try? await model.shelves.folder(of: one.copy), let url = try? SaveFiles.url(one.path, in: folder), let address = try? await engine.offer(url) else { continue }
            asked.append(["url": address, "name": url.lastPathComponent])
            keys.append(one.key)
        }
        guard !asked.isEmpty else { return true }
        guard let found: [FileSummary?] = try? await engine.ask("summaries", asked), found.count == keys.count else { return false }
        for (key, summary) in zip(keys, found) { summaries[key] = summary ?? FileSummary(name: "", detail: "", order: nil, saved: nil) }
        return true
    }
}
