import Foundation
import GarlicCore

/// The PSN accounts saves can be made for.
extension Model {
    func openAccounts() {
        guard FileManager.default.fileExists(atPath: accountsFile.path) else { return }
        do {
            accounts = try JSONDecoder().decode(AccountBook.self, from: Data(contentsOf: accountsFile))
            if let standard = accounts.defaultID { accounts.select(standard) }
        } catch { accountsProblem = "Your accounts could not be read. Nothing was deleted." }
    }

    func openUsers() {
        guard let data = try? Data(contentsOf: usersFile), let users = try? JSONDecoder().decode([PS5User].self, from: data) else { return }
        consoleUsers = users
    }
    /// They stay here, so they can be looked up without the PS5.
    func remember(_ users: [PS5User]) {
        guard users != consoleUsers else { return }
        consoleUsers = users
        if users.isEmpty { try? FileManager.default.removeItem(at: usersFile) }
        else { try? JSONEncoder().encode(users).write(to: usersFile, options: [.atomic, .completeFileProtection]) }
    }

    var canSaveAccounts: Bool { !(accounts.accounts.isEmpty && accountsProblem != nil) }

    private func change(_ work: (inout AccountBook) throws -> Void) throws {
        guard canSaveAccounts else { throw GarlicError.told(accountsProblem ?? "Wait until the work is done, then save the account.") }
        var next = accounts
        try work(&next)
        try JSONEncoder().encode(next).write(to: accountsFile, options: [.atomic, .completeFileProtection])
        accounts = next
        accountsProblem = nil
    }
    private func tryToChange(_ work: (inout AccountBook) -> Void) {
        do { try change(work) } catch { accountsProblem = error.localizedDescription }
    }

    func saveAccount(id: UUID?, name: String, accountID: String) throws { try change { try $0.save(id: id, name: name, accountID: accountID) } }
    func setDefaultAccount(_ id: UUID) { tryToChange { $0.setDefault(id) } }
    func removeAccount(_ id: UUID) { tryToChange { $0.remove(id) } }

    /// What to call an account on the screen.
    func name(of account: PSNAccount, privacy: Bool) -> String {
        privacy ? "Account \((accounts.accounts.firstIndex { $0.id == account.id } ?? 0) + 1)" : account.name
    }
}
