import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A copy of a whole game on GarlicSaves.
public struct CloudBackup: Codable, Identifiable, Equatable, Sendable {
    /// What is in it, as its name says.
    public enum Content: String, Codable, Sendable { case original, edited, shared }
    public let id: String
    public let game: String
    public let name: String
    public let bytes: Int64
    public let date: Date

    static let ending = ".gsbackup"
    /// Such as "PPSA21705-edited-4-saves.gsbackup". The other apps only write the game.
    public static func name(_ game: String, _ content: Content, _ saves: Int) -> String { "\(game)-\(content.rawValue)-\(saves)-saves\(ending)" }
    private var parts: [Substring] { name.dropLast(Self.ending.count).split(separator: "-") }
    /// Nil when another app made it.
    public var content: Content? { parts.count == 4 ? Content(rawValue: String(parts[1])) : nil }
    public var saves: Int? { content == nil ? nil : Int(parts[2]) }

    public init(id: String, game: String, name: String, bytes: Int64, date: Date) { (self.id, self.game, self.name, self.bytes, self.date) = (id, game, name, bytes, date) }
}

/// Where the parts of a new backup go.
/// What an account keeps on GarlicSaves.
public struct CloudShelf: Equatable, Sendable {
    /// The backups of PS5 games, newest first.
    public let backups: [CloudBackup]
    /// Everything counts here, also what this app does not list, such as PS4 saves.
    public let count: Int
    public let used: Int64
    /// All plans with cloud backups have the same room.
    public static let room: Int64 = 25_000_000_000

    public init(backups: [CloudBackup], count: Int, used: Int64) {
        self.backups = backups
        self.count = count
        self.used = used
    }
}

/// How full the cloud is.
public struct CloudSpace: Codable, Equatable, Sendable {
    public let count: Int
    public let used: Int64

    public init(count: Int, used: Int64) {
        self.count = count
        self.used = used
    }
    public var left: Int64 { max(0, CloudShelf.room - used) }
    /// Between 0 and 1.
    public var share: Double { min(1, max(0, Double(used) / Double(CloudShelf.room))) }
    /// It only says 100 when nothing is left, and 0 when nothing is there.
    public var percent: Int { used <= 0 ? 0 : left == 0 ? 100 : min(99, max(1, Int((share * 100).rounded()))) }
    /// "25%", or "less than 1%" for a few small saves.
    public var inWords: String { used > 0 && share < 0.01 ? "less than 1%" : "\(percent)%" }
    public var isTight: Bool { share >= 0.8 }
}

public struct CloudPlan: Sendable {
    public let id: String
    public let places: [URL]
}

extension GarlicSaves {
    private static func isID(_ text: String) -> Bool { text.count == 32 && text.allSatisfy { $0.isHexDigit && $0.isASCII } }

    private struct List: Decodable {
        /// One that makes no sense must not hide the others.
        struct Entry: Decodable {
            let id: String?, title_id: String?, name: String?, state: String?, created_at: String?, size_bytes: Double?
        }
        struct Loose: Decodable {
            let entry: Entry?
            init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
        }
        let write: Bool?
        let backups: [Loose]?
    }

    /// "2026-12-26T12:34:56.789Z", with or without the end. It is always in UTC.
    static func cloudDate(_ text: String?) -> Date? {
        guard let text, text.count >= 19 else { return nil }
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.timeZone = TimeZone(identifier: "UTC")
        reader.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return reader.date(from: text.prefix(19).replacingOccurrences(of: " ", with: "T"))
    }

    /// Nil when this account may not have any backups.
    public func cloudShelf() async throws -> CloudShelf? {
        let answer = try await ask(request("api/v1/cloud/list"), patience: 30)
        if answer.status == 404 { return nil }
        let list = try read(List.self, from: answer)
        guard list.write == true else { return nil }
        let all = (list.backups ?? []).compactMap(\.entry).filter { $0.id != nil && $0.state != "deleted" && ($0.size_bytes ?? 0) > 0 && $0.size_bytes ?? 0 < 1e15 }
        let backups = all.compactMap { entry -> CloudBackup? in
            guard entry.state == "ready", let id = entry.id, Self.isID(id), let game = entry.title_id, GameID.isPS5(game), let name = entry.name, name.hasSuffix(CloudBackup.ending),
                  let size = entry.size_bytes, size >= 1, size <= Double(CloudFile.largest) else { return nil }
            return CloudBackup(id: id, game: game, name: name, bytes: Int64(size), date: Self.cloudDate(entry.created_at) ?? .distantPast)
        }.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        return CloudShelf(backups: backups, count: all.count, used: all.reduce(0) { $0 + Int64($1.size_bytes ?? 0) })
    }

    /// The storage is somewhere else, and gets nothing but the file. The sign-in never goes there.
    private func storage(_ text: String, _ id: String) throws -> URL {
        guard let url = URL(string: text), url.scheme == "https" || url.host == address.host, url.host?.isEmpty == false, url.user == nil, url.password == nil, url.path.contains(id) else {
            throw GarlicError.told("GarlicSaves sent an address this app does not trust.")
        }
        return url
    }

    /// Asks for room for a new backup.
    public func startCloud(_ name: String, game: String, size: Int64) async throws -> CloudPlan {
        struct Plan: Decodable { let id: String; let part_size: Int; let urls: [String] }
        let plan = try read(Plan.self, from: try await ask(request("api/v1/cloud/start", json: ["name": name, "title_id": game, "size": size]), patience: 60))
        guard Self.isID(plan.id) else { throw GarlicError.told("GarlicSaves sent an answer this app does not understand.") }
        do {
            guard plan.part_size == CloudFile.part, plan.urls.count == CloudFile.parts(size) else { throw GarlicError.told("GarlicSaves requires a backup format that this app does not support.") }
            return CloudPlan(id: plan.id, places: try plan.urls.map { try storage($0, plan.id) })
        } catch {
            try? await deleteCloud(plan.id)
            throw error
        }
    }
    /// All parts are there.
    public func finishCloud(_ id: String) async throws { try accept(try await ask(request("api/v1/cloud/finish", json: ["id": id]), patience: 60)) }
    public func deleteCloud(_ id: String) async throws { try accept(try await ask(request("api/v1/cloud/delete", json: ["id": id]), patience: 45)) }
    /// Where a backup can be downloaded, for a while.
    public func cloudPlace(_ id: String) async throws -> URL {
        struct Place: Decodable { let url: String }
        return try storage(try read(Place.self, from: try await ask(request("api/v1/cloud/download", json: ["id": id]), patience: 45)).url, id)
    }
}
