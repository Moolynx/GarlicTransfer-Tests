import Foundation
import Security
import GarlicCore

/// The Keychain: small secrets that never leave this iPad and cannot be read while it is locked.
struct Secrets {
    let service: String

    private func place(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name] }

    subscript(name: String) -> Data? {
        var search = place(name), found: CFTypeRef?
        search[kSecReturnData] = true
        return SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    func keep(_ secret: Data, as name: String) throws {
        var entry = place(name)
        SecItemDelete(entry as CFDictionary)
        entry[kSecValueData] = secret
        entry[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let answer = SecItemAdd(entry as CFDictionary, nil)
        guard answer == errSecSuccess else { throw GarlicError.told("The Keychain of this \(Here.device) could not save it (\(answer)).") }
    }

    func forget(_ name: String) throws {
        let answer = SecItemDelete(place(name) as CFDictionary)
        guard answer == errSecSuccess || answer == errSecItemNotFound else { throw GarlicError.told("The Keychain of this \(Here.device) could not delete it (\(answer)).") }
    }
}

/// The key to the GarlicSaves account.
enum SavedSignIn {
    private static let secrets = Secrets(service: "com.moolynx.garlictransfer.garlicsaves")

    static func load() -> SignIn? { UICheckSeed.active ? (UICheckSeed.screen == "start" ? nil : Chain.signIn) : secrets["sign-in"].flatMap { try? JSONDecoder().decode(SignIn.self, from: $0) } }
    static func keep(_ signIn: SignIn) throws { try secrets.keep(JSONEncoder().encode(signIn), as: "sign-in") }
    static func forget() throws { try secrets.forget("sign-in") }
}

/// What a PS5 gave this iPad when they were paired: 32 secret bytes for each PS5.
enum Pairings {
    private static let secrets = Secrets(service: "com.moolynx.garlictransfer.pairing")
    /// Pages ask for this every time they are drawn, so the Keychain is only asked once.
    private static let lock = NSLock()
    private static var known: [String: Data] = [:]

    static func load(_ host: String) -> Data? {
        if UICheckSeed.active { return UICheckSeed.screen == "start" ? nil : Data((0..<32).map { UInt8($0) }) }
        return lock.withLock { () -> Data? in
            let host = host.lowercased()
            if let secret = known[host] { return secret }
            guard let secret = secrets[host], secret.count == 32 else { return nil }
            known[host] = secret
            return secret
        }
    }
    static func exists(_ host: String) -> Bool { load(host) != nil }

    static func keep(_ secret: Data, for host: String) throws {
        guard secret.count == 32 else { throw GarlicError.told("Your PS5 sent a pairing answer the app doesn't understand.") }
        try secrets.keep(secret, as: host.lowercased())
        lock.withLock { known[host.lowercased()] = secret }
    }
    static func forget(_ host: String) throws {
        try secrets.forget(host.lowercased())
        lock.withLock { known[host.lowercased()] = nil }
    }
}
