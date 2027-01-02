import Foundation

/// The codes a PS5 shows on the TV, such as CE-108255-1.
public enum PS5ErrorCode {
    /// Reads what somebody typed. Small letters, spaces and missing dashes are fine.
    public static func read(_ text: String) -> String? {
        let all = text.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }, kind = all.prefix(2), number = all.dropFirst(2)
        guard kind.count == 2, kind.first?.isLetter == true, number.allSatisfy(\.isNumber) else { return nil }
        let parts = text.uppercased().split(whereSeparator: { !$0.isASCII || !($0.isLetter || $0.isNumber) })
        // With dashes it is clear where the last number begins. Without them, six numbers are the usual length.
        if parts.count == 3, parts[0].count == 2, (5...6).contains(parts[1].count), parts[2].count == 1 { return parts.joined(separator: "-") }
        switch number.count {
        case 5, 6: return "\(kind)-\(number)"
        case 7: return "\(kind)-\(number.prefix(6))-\(number.suffix(1))"
        default: return nil
        }
    }
    /// GarlicSaves has a page that explains them.
    public static func page(_ code: String) -> URL? {
        var page = URLComponents(string: "https://garlicsaves.com/tools/error-lookup")
        page?.queryItems = [URLQueryItem(name: "q", value: code), URLQueryItem(name: "platform", value: "all")]
        return page?.url
    }
}
