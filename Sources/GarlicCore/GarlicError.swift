import Foundation

/// Everything that can go wrong, with a text that a person can read.
public enum GarlicError: LocalizedError, Equatable {
    /// Something this app noticed.
    case told(String)
    /// GarlicSaves said no: its status number and its own words.
    case answered(Int, String)
    /// GarlicSaves turned a file away before it started. Nothing was used up, so it can be sent again.
    case turnedAway(Int, String)
    /// The connection broke before GarlicSaves had the whole save. It can be sent again.
    case notSent(String)
    /// It was sent, but nobody knows whether it arrived. Never send it again without looking.
    case unclear(String)
    /// GarlicSaves tried and could not do it.
    case failed(String)
    /// GarlicSaves wants a rest of this many seconds before the next save.
    case slowDown(TimeInterval)
    case tooLate

    public var errorDescription: String? {
        switch self {
        case .told(let text), .failed(let text): return text
        case .answered(let status, let words), .turnedAway(let status, let words): return "GarlicSaves answered \(status): \(words)"
        case .notSent(let why): return "The save did not get to GarlicSaves. \(why)"
        case .unclear(let what): return "GarlicSaves may already have this save (\(what)). Check your GarlicSaves dashboard before you upload it again."
        case .slowDown: return "GarlicSaves asks for a short pause. What it already accepted is kept."
        case .tooLate: return "GarlicSaves took too long. It keeps what it accepted, so you can continue later."
        }
    }
}
