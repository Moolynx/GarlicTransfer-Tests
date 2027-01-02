import Foundation

/// What this app knows about a PS5 from the last time it was connected. A save only
/// goes across when it comes with the PS5's own list, so an upload is made from this.
public struct PS5Memory: Codable, Sendable, Equatable {
    /// The list of its users and saves: an SQLite file.
    public let list: Data
    /// The country of each user, in the PS5's own words.
    public var countries: [String: Data]
    /// The games that have saves.
    public let games: [String]

    public init(list: Data, countries: [String: Data] = [:], games: [String]) {
        self.list = list
        self.countries = countries
        self.games = Array(Set(games.map { $0.uppercased() }.filter(GameID.isPS5))).sorted()
    }

    private static let largest = 64 << 20

    private static func file(_ host: String, in folder: URL) throws -> URL {
        guard Data(hexText: host)?.count == 6 else { throw GarlicError.told("This PS5 did not identify itself.") }
        return folder.appendingPathComponent(host.lowercased() + ".plist")
    }

    public static func exists(_ host: String, in folder: URL) -> Bool { (try? file(host, in: folder)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    public func keep(_ host: String, in folder: URL) throws {
        guard list.starts(with: Data("SQLite format 3\0".utf8)), list.count <= Self.largest else { throw GarlicError.told("The PS5's list of saves has an unknown format.") }
        let file = try Self.file(host, in: folder), writer = PropertyListEncoder()
        writer.outputFormat = .binary
        try Disk.makeFolder(folder)
        try writer.encode(self).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes(Disk.unlockedOnce, ofItemAtPath: file.path)
    }

    public static func load(_ host: String, in folder: URL) throws -> PS5Memory {
        let file = try file(host, in: folder)
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw GarlicError.told("The app does not have this PS5's list of saves yet. Import a save from it first. Your encrypted saves are kept.")
        }
        guard let data = try? Data(contentsOf: file), let memory = try? PropertyListDecoder().decode(PS5Memory.self, from: data) else {
            throw GarlicError.told("The list of saves this app kept of your PS5 cannot be read. Import a save from it again. Your encrypted saves are kept.")
        }
        return memory
    }
}
