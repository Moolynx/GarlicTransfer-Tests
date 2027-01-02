import Foundation
import GarlicCore

/// Saves that did not come from the user's own PS5 may belong to somebody else. They are signed for
/// the user while an upload is prepared, never when they arrive. The copies that takes are only for
/// that upload: they show up nowhere, and are deleted afterwards.
@MainActor extension Model {
    // MARK: Whose they are

    private static func real(_ account: String?) -> String? { account.flatMap { AccountID.belongsToSomebody($0) ? $0.lowercased() : nil } }

    /// Came from this PS5 and is still the way it was there, as far as its place goes.
    func isAtHome(_ file: PS5File) -> Bool { file.cloud != true && (selectedConsole == nil || file.console == selectedConsole?.host) }
    private func owner(of file: PS5File) -> String? { Self.real(file.account) ?? (isAtHome(file) ? Self.real(consoleUsers.first { $0.id == file.user }?.account) : nil) }
    /// Every account of the user: of the PS5 and in the settings.
    private var ownAccounts: Set<String> { Set((consoleUsers.map(\.account) + accounts.accounts.map(\.accountID)).compactMap(Self.real)) }

    /// The version belongs to somebody else. Without any account to compare with, nobody can say.
    func isForeign(_ version: GameVersion) -> Bool {
        guard version.source == .console || version.source == .files, case let mine = ownAccounts, !mine.isEmpty else { return false }
        let ids = Set(version.entries.map(\.id))
        if version.source == .files {
            let known = version.entries.compactMap { entry in entry.editable.flatMap { Self.real(line[$0.id]?.owner) } }
            return !known.isEmpty && known.allSatisfy { !mine.contains($0) }
        }
        let files = downloads.filter { ids.contains($0.id) }
        return !files.isEmpty && files.allSatisfy { file in !isAtHome(file) && (owner(of: file).map { !mine.contains($0) } ?? (file.cloud == true)) }
    }
    /// Who somebody can upload saves of this game for.
    func uploadOwners(_ game: String?) -> [SharedOwner] { sharedOwners(game ?? "") }

    // MARK: What an upload needs

    /// Finds out who the saves are for and what has to be done for that. Sets that are simply the
    /// user's own stay as they are.
    /// - Parameter chosen: the account somebody picked.
    func signed(_ sets: [SendSet], for chosen: String?) -> [SendSet] {
        let files = Dictionary(downloads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func isOutside(_ set: SendSet) -> Bool {
            switch set.version.source {
            case .community: return false
            case .console: return set.version.entries.contains { files[$0.id].map { !isAtHome($0) } ?? false }
            case .files, .encrypted, .region, .account: return true
            }
        }
        let outside = sets.map(isOutside)
        guard outside.contains(true) else { return sets }
        func owner(_ part: SendSet.Part) -> String? {
            switch part.state {
            case .edited: return part.entry.editable.flatMap { Self.real(line[$0.id]?.owner) } ?? part.file.flatMap { self.owner(of: $0) }
            case .ready, .sent: return Self.real(part.result?.account)
            case .untouched: return part.file.flatMap { self.owner(of: $0) }
            }
        }
        let people = Set(uploadOwners(sets.first?.title).map(\.account))
        let sure = Set(zip(sets, outside).filter { !$0.1 }.flatMap { $0.0.accounts })
        let known = Set(zip(sets, outside).filter(\.1).flatMap { $0.0.parts.compactMap(owner) }).intersection(people)
        let target = sure.count == 1 ? sure.first : chosen ?? (known.count == 1 ? known.first : people.count == 1 ? people.first : nil)
        let copies = items.filter { $0.passing == true && $0.isDone && $0.operation != .decrypt }

        return zip(sets, outside).map { set, foreign -> SendSet in
            guard foreign else { return set }
            var set = set
            set.outside = true
            set.target = target
            // Another version of the game than the one on the PS5. The user picked it when it says "Region changed".
            if set.version.source != .region, let title = set.title, let mine = ownVersion(of: title) { set.moved = mine }
            set.parts = set.parts.map { part in
                var part = part
                let whose = owner(part)
                if whose.map({ target == nil ? !people.contains($0) : $0 != target }) ?? true { part.stranger = whose == nil && part.file?.cloud != true ? "Owner unknown" : "From another account" }
                guard let target else { return part }
                if set.moved != nil { part.need = .move } else if whose != target {
                    // A save from outside is encrypted for the user anyway, and that result is worth keeping.
                    if part.state == .edited { part.need = set.version.source == .console ? .encrypt : .none } else { part.need = .resign }
                }
                guard part.need != .none, let source = part.origin else { return part }
                part.signed = copies.last { copy in
                    copy.account == target && copy.game == set.moved && (copy.source == source || copy.source.flatMap { line[$0] }.map { $0.passing == true && $0.source == source } ?? false)
                        && (part.state != .edited || (copy.added > (part.entry.edited ?? .distantPast)))
                }
                return part
            }
            return set
        }
    }
    /// The version of a game on this PS5, when a save is for another one and it is clear which.
    private func ownVersion(of game: String) -> String? {
        let mine = Set(gamesOnPS5 + downloads.filter { isAtHome($0) }.map(\.game))
        guard !mine.contains(game) else { return nil }
        let others = GameTitles.regions.alternatives(for: game).map(\.id).filter(mine.contains)
        return others.count == 1 ? others[0] : nil
    }

    /// "Moo", or nothing when nobody gave the account a name.
    func personName(_ account: String) -> String {
        if UserDefaults.standard.bool(forKey: "privacyMode") { return "" }
        return consoleUsers.first { $0.account?.lowercased() == account }.flatMap { $0.name.isEmpty ? nil : $0.name } ?? accounts.accounts.first { $0.accountID.lowercased() == account }?.name ?? ""
    }

    // MARK: Afterwards

    /// Deletes the copies that were made for an upload.
    /// - Parameter date: only those that are older.
    func dropPassing(before date: Date = .distantFuture) {
        guard !lineLost else { return }
        // Something else may be on its way at the same time, and needs its own ones.
        let gone = Set(items.filter { $0.passing == true && $0.added < date && !isLocked($0.id) }.map(\.id))
        guard !gone.isEmpty else { return }
        var next = line
        let removed = next.remove(gone)
        do { try keep(next, anyway: false) } catch { return log("Work", error.localizedDescription, problem: true) }
        for item in removed { try? FileManager.default.removeItem(at: folder(of: item.id)) }
        log("Work", removed.count == 1 ? "Deleted a copy that was made for an upload" : "Deleted \(removed.count) copies that were made for an upload")
    }
    var passingFolders: [URL] { items.filter { $0.passing == true }.map { folder(of: $0.id) } }
}
