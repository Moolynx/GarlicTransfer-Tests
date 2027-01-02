import Foundation

/// Takes out of a text what must not leave this device, or not be seen by others.
public enum PrivacyText {
    static let hidden = "[hidden]"

    private static func hide(_ pattern: String, in text: inout String) { text = text.replacingOccurrences(of: pattern, with: hidden, options: .regularExpression) }

    /// Without anything that unlocks an account. This happens to every text the app keeps.
    public static func withoutKeys(_ text: String, known: [String] = []) -> String {
        var text = text
        // The longest first, or a piece of it would stay behind.
        for key in known.sorted(by: { $0.count > $1.count }) where key.count > 3 { text = text.replacingOccurrences(of: key, with: hidden, options: .caseInsensitive) }
        // "X-Worker-Key: abc", "job_token=abc", "authorization: Bearer abc"
        hide(#"(?i)\b[\w-]*(authorization|worker[_ -]?key|job[_ -]?token|installation[_ -]?id|device[_ -]?code|user[_ -]?code|password)["']?\s*[:=]\s*(bearer |basic |token )?("[^"]*"|'[^']*'|[^\s,;&}"']+)"#, in: &text)
        hide(#"(?i)\b(bearer|basic)\s+[\w.~+/=-]{8,}"#, in: &text)
        return text
    }

    /// Without anything that says who somebody is either: accounts, addresses, names, and folders on this device.
    public static func withoutPeople(_ text: String, names: [String] = [], known: [String] = []) -> String {
        var text = withoutKeys(text, known: known)
        hide(#"(?i)[\w.+-]+@[\w-]+(\.[\w-]+)+"#, in: &text)
        // Names everybody has say nothing about anybody.
        let common: Set = ["ps5", "ps4", "console", "user", "playstation", "garlictransfer"]
        for name in Set(names).sorted(by: { $0.count > $1.count }) where name.count > 2 && !common.contains(name.lowercased()) {
            hide("(?i)(?<![\\p{L}\\p{N}_])" + NSRegularExpression.escapedPattern(for: name) + "(?![\\p{L}\\p{N}_])", in: &text)
        }
        // Accounts, consoles and jobs: 12 or at least 16 digits, or the usual groups of 8-4-4-4-12.
        hide(#"(?i)\b([a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}|[a-f0-9]{16,}|[a-f0-9]{12})\b"#, in: &text)
        hide(#"\b(\d{1,3}\.){3}\d{1,3}(:\d+)?\b"#, in: &text)
// IPv6. Three colons at least, or two in a row, because a time has two as well.
        hide(#"(?i)(?<![\w:])(([0-9a-f]{0,4}:){3,7}[0-9a-f]{0,4}|[0-9a-f:]*::[0-9a-f:]*)(%\w+)?(?![\w:])"#, in: &text)
        hide(#"(file://)?/(private/)?var/mobile/[^\r\n,;]+"#, in: &text)
        return text
    }
}
