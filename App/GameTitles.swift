import Foundation
import GarlicCore

/// The names of the games. The app brings three lists along, because none of them knows every game.
enum GameTitles {
    private static func list(_ name: String, _ kind: String) -> Data { Bundle.main.url(forResource: name, withExtension: kind).flatMap { try? Data(contentsOf: $0) } ?? Data() }
    static func table(_ name: String) -> String { String(decoding: list(name, "tsv"), as: UTF8.self) }

    static let names = GameNames(table: table("PS5Names"))
    static let covers = StoreCovers.read(list("PS5Covers", "json"))
    /// The list inside the app, or a newer one from the internet.
    static var regions: RegionNames { RegionTable.shared.value }

    /// Finds any game by its name. It is made with the first search.
    static let finder = GameFinder(names: names, regions: regions)

    static func name(_ id: String) -> String { names[id] ?? covers[id]?.name ?? regions.entry(for: id)?.name ?? "Unknown Game" }
    /// Whether two IDs stand for the same game.
    static func compare(_ id: String, with other: String) -> RegionMatch { RegionMatch.compare(id, with: other, names: names, titles: covers) }
}

/// Holds the list of game versions. Pages read it from several threads.
final class RegionTable:@unchecked Sendable {
    static let shared=RegionTable()
    private let lock=NSLock()
    private var catalogue:RegionNames
    private static let buildKey="regionTableBuild"
    private static let tagKey="regionTableTag"
    private static var file:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("GarlicTransfer",isDirectory:true).appendingPathComponent("regions.tsv")
    }
    private init() {
        // An update of the app brings its own list, which may be newer.
        let same=UserDefaults.standard.string(forKey:Self.buildKey)==AppBuild.display
        let saved=same ? try? String(contentsOf:Self.file,encoding:.utf8) : nil
        catalogue=RegionNames(table:saved ?? GameTitles.table("PS5Regions"))
    }
    var value:RegionNames {lock.lock();defer{lock.unlock()};return catalogue}
    /// What the server called the list that is in use. Nil asks for all of it.
    var tag:String? {
        guard UserDefaults.standard.string(forKey:Self.buildKey)==AppBuild.display,FileManager.default.fileExists(atPath:Self.file.path) else{return nil}
        return UserDefaults.standard.string(forKey:Self.tagKey)
    }
    func use(_ table:String,tag:String?)throws {
        try table.write(to:Self.file,atomically:true,encoding:.utf8)
        UserDefaults.standard.set(tag,forKey:Self.tagKey);UserDefaults.standard.set(AppBuild.display,forKey:Self.buildKey)
        let fresh=RegionNames(table:table)
        lock.lock();catalogue=fresh;lock.unlock()
    }
}
/// Looks for a newer list of game versions, only when Change Region is opened.
@MainActor final class RegionCheck:ObservableObject {
    enum State {case checking,checked,offline}
    @Published private(set) var state:State = .checking
    private static let address=URL(string:"https://raw.githubusercontent.com/andshrew/PlayStation-Titles/main/Json/PS5_Titles.json")!
    /// Nothing about the user or the saves is sent. An unchanged list costs no download.
    func run()async {
        state = .checking
        var request=URLRequest(url:Self.address);request.timeoutInterval=20;request.cachePolicy = .reloadIgnoringLocalCacheData
        if let tag=RegionTable.shared.tag {request.setValue(tag,forHTTPHeaderField:"If-None-Match")}
        do {
            let (bytes,answer)=try await URLSession.shared.data(for:request)
            guard let http=answer as? HTTPURLResponse else{throw URLError(.badServerResponse)}
            if http.statusCode==304 {state = .checked;return}
            guard http.statusCode==200,bytes.count<=40*1024*1024 else{throw URLError(.badServerResponse)}
            let tag=http.value(forHTTPHeaderField:"ETag")
            try await Task.detached(priority:.userInitiated) {try RegionTable.shared.use(try RegionList.table(from:bytes),tag:tag)}.value
            state = .checked
        } catch {
            // The list the app already has still works.
            if !Task.isCancelled {state = .offline}
        }
    }
}
