import Foundation

/// A failure in everyday words. The original text is kept for the log and for reports.
public struct PlainProblem: Equatable, Sendable {
    public let title: String
    public let advice: String
    public let canRetry: Bool
    public let technical: String
    /// It would not happen with Priority.
    public let priorityHelps: Bool

    public init(title: String, advice: String, canRetry: Bool, technical: String, priorityHelps: Bool = false) {
        self.title = title
        self.advice = advice
        self.canRetry = canRetry
        self.technical = technical
        self.priorityHelps = priorityHelps
    }

    /// For anything that has nothing to do with GarlicSaves, such as an import. These
    /// messages come from the app and already say what to do.
    public static func general(_ error: Error) -> PlainProblem {
        PlainProblem(title: "Something went wrong", advice: error.localizedDescription, canRetry: false, technical: error.localizedDescription)
    }

    /// For everything between this device and the PS5.
    public static func transfer(_ error: Error) -> PlainProblem {
        let text = error.localizedDescription
        func problem(_ title: String, _ advice: String) -> PlainProblem { PlainProblem(title: title, advice: advice, canRetry: true, technical: text) }
        switch error {
        case LinkError.unreachable: return problem("Your PS5 was not found", text)
        case LinkError.refused: return problem("Your PS5 is not listening", "If it still shows Data Transfer, restart it, then try again.")
        case LinkError.ended, LinkError.broken: return problem("The connection to your PS5 broke", text)
        case LinkError.timedOut: return problem("Your PS5 did not answer in time", text)
        case LinkError.unexpected: return problem("Your PS5 answered something unknown", text)
        case LinkError.declined: return problem("The transfer stopped", text)
        case LinkError.settingsAsked: return problem("The upload was stopped", text)
        case GarlicError.unclear, GarlicError.failed, GarlicError.tooLate:
            return problem("GarlicSaves was too slow", "Your PS5 only waits a short while for the keys of a transfer. Restart it if it still shows Data Transfer, then try again.")
        case GarlicError.told(let words) where ![GarlicQueue.fullText, GarlicQueue.closedText].contains(words): return problem("The transfer stopped", words)
        default: return explain(error)
        }
    }

    /// For everything GarlicSaves does with a save.
    public static func explain(_ error: Error) -> PlainProblem {
        let text = error.localizedDescription
        func problem(_ title: String, _ advice: String, retry: Bool = true) -> PlainProblem { PlainProblem(title: title, advice: advice, canRetry: retry, technical: text) }
        func limit(_ title: String, _ advice: String) -> PlainProblem { PlainProblem(title: title, advice: advice, canRetry: true, technical: text, priorityHelps: true) }
        let unreachable = problem("GarlicSaves could not be reached", "Check your connection, then try again. Your place in the queue is kept.")
        switch error {
        case is SaveTooFull: return problem("This save is too large", text, retry: false)
        case let error as URLError where [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(error.code):
            return problem("You are offline", "Reconnect, then try again. Your place in the queue is kept.")
        case is URLError, GarlicError.notSent: return unreachable
        case GarlicError.tooLate: return problem("GarlicSaves took too long", "It keeps what it accepted, so you can continue later.")
        case GarlicError.slowDown: return problem("GarlicSaves is asking you to slow down", "Wait a minute, then try again.")
        case GarlicError.unclear: return problem("GarlicSaves may already have this save", "Check your GarlicSaves dashboard before you upload it again.", retry: false)
        case GarlicError.failed(let words): return problem("GarlicSaves could not process this save", words)
        case GarlicError.told(GarlicQueue.fullText): return limit("The free queue is full", "Try again when there is space.")
        case GarlicError.told(GarlicQueue.closedText): return limit("The free queue is closed", GarlicQueue.closedText)
        case GarlicError.told(let words): return problem("Something went wrong", words)
        case GarlicError.answered(let status, let words), GarlicError.turnedAway(let status, let words): return answer(status, words, problem, limit)
        default: return problem("Something went wrong", "Your saves are kept. The details are below.")
        }
    }

    private static func answer(_ status: Int, _ words: String, _ problem: (String, String, Bool) -> PlainProblem, _ limit: (String, String) -> PlainProblem) -> PlainProblem {
        // What the server says comes before its number, because the same number can mean many things.
        if GarlicQueue.isKeyLimit(words) { return keyLimit(words, limit) }
        if GarlicQueue.isDailyLimit(words) { return limit("You have reached a limit at GarlicSaves", "Your GarlicSaves page shows the details. Your saves are kept.") }
        if GarlicQueue.isClosed(words) { return limit("The free queue is closed", GarlicQueue.closedText) }
        if status == 413 || words.lowercased().contains("too large") {
            return problem("This save is too large for GarlicSaves at the moment", largest(words).map { "GarlicSaves is only accepting files up to \($0) MB. Your save is kept, so you can try again later." } ?? "Your save is kept, so you can try again later.", true)
        }
        switch status {
        case 401, 403: return problem("GarlicSaves needs you to sign in again", "Open Settings, then GarlicSaves, and authorize this app again.", false)
        case 429: return problem("GarlicSaves is asking you to slow down", "Wait a minute, then try again.", true)
        case 500...: return problem("GarlicSaves has a problem", "The problem is at GarlicSaves. Try again in a few minutes.", true)
        default: return problem("GarlicSaves did not accept this save", words, true)
        }
    }

    /// "Free PPR limit of 15 derivations per 12 hours reached." Each connection to a PS5 needs a key.
    private static func keyLimit(_ words: String, _ limit: (String, String) -> PlainProblem) -> PlainProblem {
        let title = "The free transfer keys are used up"
        if words.contains("disabled") { return limit("Free transfer keys are not available", "GarlicSaves has paused them for now. Try again later, or use Priority.") }
        if words.contains("network") { return limit(title, "GarlicSaves counts them for your whole network. Try again later, or use Priority.") }
        let numbers = words.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init)
        guard numbers.count >= 2 else { return limit(title, "Try again in a few hours, or use Priority.") }
        return limit(title, "Free accounts get \(numbers[0]) of them in \(numbers[1]) hours. Try again later, or use Priority.")
    }

    /// "… is 507MB, max is 64MB"
    static func largest(_ words: String) -> Int? {
        guard let range = words.range(of: #"max(?:imum)?(?: is)? ?([0-9]{1,6}) ?MB"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return Int(words[range].filter(\.isNumber))
    }
}
