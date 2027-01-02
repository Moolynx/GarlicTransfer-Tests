import Foundation

/// The names of PS5 games. The table has a line for each: its number, a tab, its name.
public struct GameNames: Sendable {
    let names: [String: String]

    public init(table: String) {
        var names: [String: String] = [:]
        for line in table.split(separator: "\n") {
            let columns = line.split(separator: "\t", maxSplits: 1)
            if columns.count == 2, GameID.isPS5(String(columns[0])) { names[String(columns[0])] = String(columns[1]) }
        }
        self.names = names
    }

    public subscript(id: String) -> String? { names[id] }
}

/// Finds words in any order, whatever their capitals and accents are.
public enum WordSearch {
    public static func finds(_ search: String, in texts: [String]) -> Bool {
        let all = texts.joined(separator: "\n")
        return search.split(separator: " ").allSatisfy { all.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

/// Finds any PS5 game by its name, among all the names the app knows. Made once,
/// because taking the capitals and accents out of so many names takes a moment.
public struct GameFinder: Sendable {
    public struct Game: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
    }
    private struct Line: Sendable {
        let game: Game
        let words: String
        let region: Int
    }
    private let lines: [Line]

    static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    public init(names: GameNames, regions: RegionNames) {
        var all = names.names
        for (id, entry) in regions.entries where all[id] == nil { all[id] = entry.name }
        lines = all.compactMap { id, name in
            // Music and art books have a number like a game, but no saves.
            guard name.range(of: RegionMatch.extras, options: .regularExpression) == nil else { return nil }
            let region = regions.entries[id].flatMap { RegionNames.Region.allCases.firstIndex(of: $0.region) } ?? RegionNames.Region.allCases.count
            return Line(game: Game(id: id, name: name), words: Self.plain(name) + " " + id.lowercased(), region: region)
        }
    }

    /// The games with all of these words, those that begin with them first. Versions of
    /// the same game stand together.
    /// - Parameter without: games that are shown already.
    public func find(_ text: String, without: Set<String> = [], limit: Int = 60) -> [Game] {
        let search = Self.plain(text).trimmingCharacters(in: .whitespacesAndNewlines), words = search.split(separator: " ")
        guard search.count >= 2 else { return [] }
        let found = lines.filter { line in !without.contains(line.game.id) && words.allSatisfy { line.words.contains($0) } }
        return found.map { (line: $0, first: $0.words.hasPrefix(search) ? 0 : 1) }.sorted { a, b in
            if a.first != b.first { return a.first < b.first }
            if a.line.game.name != b.line.game.name { return a.line.game.name.localizedStandardCompare(b.line.game.name) == .orderedAscending }
            return (a.line.region, a.line.game.id) < (b.line.region, b.line.game.id)
        }.prefix(limit).map(\.line.game)
    }
}

/// Which games are the same one, made for other parts of the world. The store
/// gives them one number together, the concept. It is a good hint, but no proof
/// that a save works in both.
public struct RegionNames: Sendable {
    public enum Region: String, CaseIterable, Sendable, Comparable {
        case us = "US", eu = "EU", jp = "JP", asia = "AS", kr = "KR"
        private var order: Int { Self.allCases.firstIndex(of: self)! }
        public static func < (a: Region, b: Region) -> Bool { a.order < b.order }
    }

    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: String
        public let concept: Int
        public let region: Region
        public let name: String
    }

    let entries: [String: Entry]
    private let families: [Int: [Entry]]

    /// - Parameter table: number, concept, region and name in each line, with tabs between them.
    public init(table: String) {
        var entries: [String: Entry] = [:], unclear = Set<String>()
        for line in table.split(separator: "\n") {
            let columns = line.split(separator: "\t", maxSplits: 3).map(String.init)
            guard columns.count == 4, GameID.isPS5(columns[0]), let concept = Int(columns[1]), concept > 0, let region = Region(rawValue: columns[2]) else { continue }
            let entry = Entry(id: columns[0], concept: concept, region: region, name: columns[3])
            if let other = entries.updateValue(entry, forKey: entry.id), other != entry { unclear.insert(entry.id) }
        }
        // Two different answers for one game are worth as much as none.
        for id in unclear { entries[id] = nil }
        self.entries = entries
        families = Dictionary(grouping: entries.values, by: \.concept)
    }

    public func entry(for id: String) -> Entry? { entries[id.uppercased()] }

    /// The other versions of a game, by region.
    public func alternatives(for id: String) -> [Entry] {
        guard let own = entry(for: id) else { return [] }
        return (families[own.concept] ?? []).filter { $0.id != own.id }.sorted { ($0.region, $0.id) < ($1.region, $1.id) }
    }
}

/// Where the store has the cover of each game.
public enum StoreCovers {
    public struct Title: Codable, Sendable, Equatable {
        public let concept: String
        public let name: String
        /// The language the store page is asked for.
        public let locale: String
        let cover: String?
        /// The cover the list knows, in case the store does not answer.
        public var fallback: URL? { cover.flatMap(StoreCovers.picture) }
    }

    public static func read(_ json: Data) -> [String: Title] {
        (try? JSONDecoder().decode([String: Title].self, from: json))?.filter { GameID.isPS5($0.key) && $0.value.concept.allSatisfy(\.isNumber) } ?? [:]
    }

    /// Pictures only ever come from the server PlayStation keeps them on.
    public static func picture(_ address: String) -> URL? {
        guard let url = URL(string: address), url.scheme == "https", url.host == "image.api.playstation.com", url.port == nil, url.user == nil, url.path.hasPrefix("/vulcan/") else { return nil }
        return url
    }

    /// The covers in a store page, best first: the tall one, then the square one.
    /// Screenshots and backgrounds are no covers.
    public static func covers(inStorePage json: Data, concept: String) -> [URL] {
        struct Page: Decodable {
            struct Content: Decodable { let conceptRetrieve: Concept? }
            struct Concept: Decodable {
                let id: String?
                let media: [Picture]?
            }
            struct Picture: Decodable {
                let role: String?
                let type: String?
                let url: String?
            }
            let data: Content?
        }
        guard let found = (try? JSONDecoder().decode(Page.self, from: json))?.data?.conceptRetrieve, found.id == nil || found.id == concept else { return [] }
        var covers: [URL] = []
        for role in ["PORTRAIT_BANNER", "MASTER"] {
            for item in found.media ?? [] where item.role == role && item.type ?? "IMAGE" == "IMAGE" {
                if let cover = item.url.flatMap(picture), !covers.contains(cover) { covers.append(cover) }
            }
        }
        return covers
    }
}

/// How sure the app can be that two numbers are the same game.
public enum RegionMatch: Sendable, Equatable {
    /// Same game. No question needed.
    case matching
    /// Nobody can say. The person has to know.
    case unsure
    case differentGame

    /// Things in the store that have no saves of the game itself.
    static let extras = #"(?i)\b(soundtrack|art\s*book|bonus\s*content|demo|trial)\b|サウンドトラック|アートブック|ボーナスコンテンツ|体験版|原声带|试玩版|美术设定集"#

    public static func compare(_ target: String, with source: String, names: GameNames, titles: [String: StoreCovers.Title]) -> RegionMatch {
        if let name = names[target], name.range(of: extras, options: .regularExpression) != nil { return .differentGame }
        let sameName = names[target].flatMap { other in names[source].map { $0.compare(other, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame } } ?? false
        // Games that are called differently in another language still share their concept.
        guard let one = titles[source]?.concept, let other = titles[target]?.concept else { return sameName ? .matching : .unsure }
        if one == other { return sameName ? .matching : .unsure }
        return sameName ? .unsure : .differentGame
    }
}
