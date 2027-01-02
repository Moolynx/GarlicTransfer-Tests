import Foundation

/// The keys of every version of a game somebody had a save of, by game ID. All saves of one
/// version have the same key, so one save of it is enough for good.
public enum RegionKeys {
    private static func file(_ home: URL) -> URL { home.appendingPathComponent("region-keys.json") }

    public static func load(_ home: URL) -> [String: Data] {
        let saved = (try? Data(contentsOf: file(home))).flatMap { try? JSONDecoder().decode([String: Data].self, from: $0) } ?? [:]
        return saved.filter { RegionChange.isKey($0.value) }
    }
    public static func save(_ keys: [String: Data], _ home: URL) {
        // Without the file, the app only asks for a save once more.
        try? JSONEncoder().encode(keys).write(to: file(home), options: .atomic)
        try? FileManager.default.setAttributes(Disk.unlockedOnce, ofItemAtPath: file(home).path)
    }
}
