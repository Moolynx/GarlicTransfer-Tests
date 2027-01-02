import Foundation

/// The numbers PlayStation gives to games.
public enum GameID {
    /// A PS5 game, such as PPSA12345.
    public static func isPS5(_ id: String) -> Bool { id.hasPrefix("PPSA") && id.utf8.count == 9 && id.utf8.dropFirst(4).allSatisfy { (48...57).contains($0) } }

    /// The number of a PS5 or PS4 game in capitals, or nil when the text is anything else.
    public static func read(_ text: String?) -> String? {
        guard let id = text?.uppercased(), isPS5(id) || (id.hasPrefix("CUSA") && isPS5("PPSA" + id.dropFirst(4))) else { return nil }
        return id
    }
}

/// `param.sfo`, in which a game describes its save. Changes only ever replace
/// letters where they are. Nothing in the file moves, because the PS5 and the
/// game expect everything in its place.
public struct ParamSFO: Sendable {
    private struct Field {
        let name: String
        let kind: UInt16
        let value: Range<Int>
        let room: Range<Int>
    }

    public private(set) var bytes: Data
    private let fields: [Field]

    static let damaged = GarlicError.told("The game and the account of this save are unknown.")

    public init(_ data: Data) throws {
        let bytes = Data(data)
        guard bytes.count <= 32_768, bytes.starts(with: [0, 0x50, 0x53, 0x46]), let names = bytes.number(at: 8, as: UInt32.self),
              let values = bytes.number(at: 12, as: UInt32.self), let count = bytes.number(at: 16, as: UInt32.self),
              count > 0, 20 + Int(count) * 16 <= Int(names), names < values, Int(values) <= bytes.count else { throw Self.damaged }
        var fields: [Field] = []
        for place in stride(from: 20, to: 20 + Int(count) * 16, by: 16) {
            guard let name = bytes.number(at: place, as: UInt16.self), let kind = bytes.number(at: place + 2, as: UInt16.self),
                  let length = bytes.number(at: place + 4, as: UInt32.self), let room = bytes.number(at: place + 8, as: UInt32.self),
                  let start = bytes.number(at: place + 12, as: UInt32.self) else { throw Self.damaged }
            let from = Int(names) + Int(name), at = Int(values) + Int(start)
            guard from < Int(values), let end = bytes[from..<Int(values)].firstIndex(of: 0), let title = String(data: bytes[from..<end], encoding: .ascii),
                  !title.isEmpty, length <= room, at + Int(room) <= bytes.count else { throw Self.damaged }
            let field = Field(name: title, kind: kind, value: at..<(at + Int(length)), room: at..<(at + Int(room)))
            // Values that share their place could not be changed one by one.
            guard !fields.contains(where: { $0.name == title || (!$0.room.isEmpty && !field.room.isEmpty && $0.room.overlaps(field.room)) }) else { throw Self.damaged }
            fields.append(field)
        }
        self.bytes = bytes
        self.fields = fields
    }

    public init(at file: URL) throws {
        guard try Disk.size(of: file) <= 32_768 else { throw Self.damaged }
        try self.init(Data(contentsOf: file))
    }

    private func text(_ name: String) -> String? {
        fields.first { $0.name == name && $0.kind == 0x0204 }.flatMap { String(data: bytes[$0.value].prefix { $0 != 0 }, encoding: .utf8) }
    }

    /// The game, such as PPSA12345.
    public var game: String? { text("TITLE_ID").flatMap { GameID.isPS5($0) ? $0 : nil } }

    /// The account the save belongs to, the way GarlicSaves writes it. Nil when nobody owns it.
    public var account: String? {
        guard let field = fields.first(where: { $0.name == "ACCOUNT_ID" }), field.value.count == 8 else { return nil }
        let owner = Data(bytes[field.value])
        return owner.allSatisfy { $0 == 0 } ? nil : owner.hexText
    }

    /// The same save for another account.
    public func owned(by account: String) throws -> ParamSFO {
        guard let owner = Data(hexText: account), owner.count == 8 else { throw GarlicError.told("Choose the account this save is for.") }
        guard let field = fields.first(where: { $0.name == "ACCOUNT_ID" }), field.value.count == 8 else { throw Self.damaged }
        var changed = self
        changed.bytes.replaceSubrange(field.value, with: owner)
        return changed
    }

    /// The same save for another version of the game. The number of the game can
    /// stand in several values, sometimes inside a longer text.
    public func moved(to target: String) throws -> ParamSFO {
        guard GameID.isPS5(target) else { throw GarlicError.told("Type PPSA and five digits.") }
        guard let game else { throw Self.damaged }
        var changed = self
        let number = try NSRegularExpression(pattern: "(?<![0-9A-Za-z])PPSA[0-9]{5}(?![0-9A-Za-z])")
        for field in fields {
            // In this encoding every byte is one letter, so places in the text are places in the file.
            guard let text = String(data: bytes[field.value], encoding: .isoLatin1) else { continue }
            for match in number.matches(in: text, range: NSRange(location: 0, length: field.value.count)) {
                let place = field.value.lowerBound + match.range.location
                guard bytes[place..<place + 9] == Data(game.utf8) else { throw GarlicError.told("This save names two different games, so its region cannot be changed.") }
                changed.bytes.replaceSubrange(place..<place + 9, with: Data(target.utf8))
            }
        }
        return changed
    }
}
