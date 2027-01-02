import Foundation

/// What can be turned on and off in the settings.
struct Switches: Codable, Equatable {
    /// The screen stays on while something runs.
    var keepAwake = true
    /// Work goes on while another app is in front.
    var inBackground = true
    /// Decrypting begins without another tap.
    var startAtOnce = true
    /// A message when something is done while another app is in front.
    var notify = true
    /// Work that a lost connection or iPadOS stopped goes on by itself.
    var carryOn = true
    /// The app looks for its PS5 while it is open.
    var findPS5 = true

    private static let key = "switches"

    static func load() -> Switches { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Switches.self, from: $0) } ?? Switches() }
    func keep() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }

    init() {}
    /// A switch an older version did not have is on.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read(_ key: CodingKeys) throws -> Bool { try values.decodeIfPresent(Bool.self, forKey: key) ?? true }
        keepAwake = try read(.keepAwake)
        inBackground = try read(.inBackground)
        startAtOnce = try read(.startAtOnce)
        notify = try read(.notify)
        carryOn = try read(.carryOn)
        findPS5 = try read(.findPS5)
    }
}
