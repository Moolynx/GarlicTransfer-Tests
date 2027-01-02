import Foundation

/// The number of a PSN account, as 16 digits from 0 to f.
///
/// There are two ways to write it. Saves and GarlicSaves have its bytes in the
/// order they are in memory. The PS5 and most websites have them the other way round.
public enum AccountID {
    public static func valid(_ text: String) -> Bool { Data(hexText: text)?.count == 8 }

    /// An account that somebody really has. The PS5 uses zeros for "nobody".
    public static func belongsToSomebody(_ text: String) -> Bool { valid(text) && text.contains { $0 != "0" } }

    public static func reversed(_ text: String) -> String? {
        guard let bytes = Data(hexText: text), bytes.count == 8 else { return nil }
        return Data(bytes.reversed()).hexText
    }
}

/// An account the person saved under a name.
public struct PSNAccount: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var accountID: String
}

/// All saved accounts. New encrypted saves go to the standard one, unless the person says otherwise.
public struct AccountBook: Codable, Equatable, Sendable {
    public private(set) var accounts: [PSNAccount] = []
    private var standard: UUID?
    /// The one that is chosen on the pages at the moment. Nil means a number was typed.
    public private(set) var selectedID: UUID?

    private enum CodingKeys: String, CodingKey { case accounts, standard }

    public init() {}

    public var defaultID: UUID? { accounts.contains { $0.id == standard } ? standard : accounts.first?.id }

    public subscript(id: UUID?) -> PSNAccount? { accounts.first { $0.id == id } }

    /// Adds an account, or changes the one with this ID.
    public mutating func save(id: UUID? = nil, name: String, accountID: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines), number = accountID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (1...80).contains(name.count) else { throw GarlicError.told("Give the account a name of up to 80 letters.") }
        guard AccountID.valid(number) else { throw GarlicError.told("An Account ID has exactly 16 digits, from 0 to 9 and a to f.") }
        for other in accounts where other.id != id {
            guard other.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame else { throw GarlicError.told("There is an account with this name already.") }
            guard other.accountID != number else { throw GarlicError.told("This Account ID is saved already, as “\(other.name)”.") }
        }
        if let index = accounts.firstIndex(where: { $0.id == id }) {
            accounts[index].name = name
            accounts[index].accountID = number
        } else {
            accounts.append(PSNAccount(id: UUID(), name: name, accountID: number))
            if accounts.count == 1 { selectedID = accounts[0].id }
        }
    }

    public mutating func select(_ id: UUID?) { selectedID = self[id]?.id }

    public mutating func setDefault(_ id: UUID) {
        guard self[id] != nil else { return }
        standard = id
        selectedID = id
    }

    public mutating func remove(_ id: UUID) {
        accounts.removeAll { $0.id == id }
        if selectedID == id { selectedID = defaultID }
    }

    /// The account to use: the chosen one, or the number that was typed.
    public func target(typed: String) throws -> String {
        let number = self[selectedID]?.accountID ?? typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard AccountID.valid(number) else { throw GarlicError.told("Choose an account, or type an Account ID with 16 digits.") }
        return number
    }
}

/// A user in the PS5's own list. Depending on the system version, their numbers
/// are written as decimal numbers, with or without a minus, or as text.
public struct PS5User: Codable, Sendable, Equatable {
    /// Eight digits, as in the folder names of the PS5.
    public let id: String
    public let name: String
    /// The PSN account, the way GarlicSaves writes it. Nil for users without one.
    public let account: String?

    public init?(id: String?, name: String?, uuid: String?, account: String?) {
        guard let number = id.flatMap(Self.number), number <= UInt64(UInt32.max) || number >= UInt64(bitPattern: Int64(Int32.min)) else { return nil }
        self.id = String(format: "%08x", UInt32(truncatingIfNeeded: number))
        self.name = name ?? ""
        let own = uuid.flatMap { AccountID.belongsToSomebody($0) ? $0 : nil } ?? account.flatMap(Self.number).flatMap { $0 == 0 ? nil : String(format: "%016llx", $0) }
        self.account = own.flatMap(AccountID.reversed)
    }

    private static func number(_ text: String) -> UInt64? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if let number = Int64(text) { return UInt64(bitPattern: number) }
        return UInt64(text) ?? UInt64(text.lowercased().hasPrefix("0x") ? String(text.dropFirst(2)) : text, radix: 16)
    }

    /// The one user an account belongs to. More than one would be a guess.
    public static func owner(of account: String, in users: [PS5User]) throws -> PS5User {
        guard AccountID.belongsToSomebody(account) else { throw GarlicError.told("Choose the account these saves are for.") }
        let owners = users.filter { $0.account == account.lowercased() }
        guard let owner = owners.first else { throw GarlicError.told("No user of this PS5 has this account. Import a save from this PS5 to refresh its users, or encrypt the saves for another account.") }
        guard owners.count == 1, !owner.name.isEmpty else { throw GarlicError.told("Two users on this PS5 use this account, so the app cannot tell whose saves these are.") }
        return owner
    }

    /// Everything that goes across together has to be for the same account.
    public static func common(_ accounts: [String]) throws -> String {
        guard let first = accounts.first?.lowercased(), AccountID.belongsToSomebody(first) else { throw GarlicError.told("Choose the account these saves are for.") }
        guard accounts.allSatisfy({ $0.lowercased() == first }) else { throw GarlicError.told("These saves are for different accounts. Upload them one account at a time.") }
        return first
    }
}

/// The name of a PS5 on the screen.
public enum PS5Name {
    /// In Privacy Mode, only a name that nobody gave stays: PS5, or PS5-123.
    public static func shown(_ name: String, privacy: Bool) -> String {
        privacy && name.range(of: "(?i)^\\s*PS5([-_ ]*[0-9]+)?\\s*$", options: .regularExpression) == nil ? "PS5" : name
    }
}
