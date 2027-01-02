import Foundation

/// What happened while a PS5 was connected, told in plain words and in the order it happened.
/// The lines of the log have ports, sizes in bytes and more that nobody needs to read here.
public struct TransferStory: Sendable, Equatable {
    public enum State: Sendable, Equatable { case done, now, trouble }
    public struct Event: Identifiable, Sendable, Equatable {
        public let id: Int
        fileprivate let kind: Kind
        /// What it says while it goes on, and afterwards.
        fileprivate var doing: String
        fileprivate var did: String
        fileprivate var note = ""
        fileprivate var result = ""
        public let began: Date
        public fileprivate(set) var ended: Date?
        public fileprivate(set) var state = State.now

        public var title: String { state == .done ? did : doing }
        public var fact: String { state == .done ? result : note }
        public func seconds(_ now: Date = Date()) -> Int { max(0, Int((ended ?? now).timeIntervalSince(began).rounded())) }
    }
    fileprivate enum Kind: Equatable { case service, secure, agree, opening, list, copying(String), files, ready, seen, getting, sending, confirming, restart, other }

    public private(set) var events: [Event] = []

    public init() {}
    /// - Parameters:
    ///   - lines: what was said, and whether something went wrong.
    ///   - running: the transfer still goes on.
    ///   - name: the name of a game.
    public init(_ lines: [(date: Date, words: String, problem: Bool)], running: Bool, name: (String) -> String = { $0 }) {
        for line in lines { hear(line.words, at: line.date, problem: line.problem, name: name) }
        guard !running, let last = lines.last?.date else { return }
        for place in events.indices where events[place].state == .now { (events[place].state, events[place].ended) = (.done, last) }
    }

    private mutating func end(_ state: State, at date: Date) {
        guard let last = events.indices.last, events[last].state == .now else { return }
        events[last].state = state
        events[last].ended = date
    }
    private mutating func begin(_ kind: Kind, _ doing: String, _ did: String, note: String = "", result: String = "", at date: Date) {
        // The same step is said more than once when the PS5 opens several connections.
        if let last = events.last, last.kind == kind, last.state == .now { return }
        end(.done, at: date)
        events.append(Event(id: events.count, kind: kind, doing: doing, did: did, note: note, result: result, began: date))
    }
    private mutating func note(_ words: String) { if let last = events.indices.last, events[last].state == .now { events[last].note = words } }
    private mutating func result(_ words: String, for kind: Kind) { if let place = events.lastIndex(where: { $0.kind == kind }) { events[place].result = words } }
    private var isRunning: Bool { events.last?.state == .now }
    private func isAt(_ kinds: Kind...) -> Bool { events.last.map { $0.state == .now && kinds.contains($0.kind) } ?? false }

    private mutating func hear(_ line: String, at date: Date, problem: Bool, name: (String) -> String) {
        var words = line, topic = ""
        if words.hasPrefix("["), let close = words.firstIndex(of: "]") {
            topic = String(words[words.index(after: words.startIndex)..<close])
            words = String(words[words.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        }
        func starts(_ text: String) -> Bool { words.hasPrefix(text) }
        /// "12 files of 1 game", without the full stop.
        func after(_ text: String) -> String { String(words.dropFirst(text.count)).trimmingCharacters(in: CharacterSet(charactersIn: " .")) }

        if problem || starts("Stopped") {
            let reason = problem ? words : "Stopped by you"
            if events.last?.state == .now { note(reason); return end(.trouble, at: date) }
            begin(.other, reason, reason, at: date)
            return end(.trouble, at: date)
        }
        switch topic {
        case "GarlicSaves":
            // This happens beside the rest, so it does not end what goes on.
            if !events.contains(where: { $0.kind == .service }) {
                events.insert(Event(id: events.count, kind: .service, doing: "Checking GarlicSaves", did: "Checked GarlicSaves", began: date), at: isRunning ? events.count - 1 : events.count)
            }
            guard starts("GarlicSaves "), let place = events.firstIndex(where: { $0.kind == .service && $0.state == .now }) else { break }
            events[place].result = starts("GarlicSaves has ") ? after("GarlicSaves has ") : starts("GarlicSaves is busy, with ") ? "Busy, " + after("GarlicSaves is busy, with ").prefix { $0 != "." } : ""
            (events[place].state, events[place].ended) = (.done, date)
        case "App":
            if starts("Prepared ") { result(String(after("Prepared ").prefix { $0 != "," }), for: .files) }
        case "PS5":
            if starts("Asking for session keys") || starts("GarlicSaves works on the session keys") || starts("A PS5 is working out") {
                // Every connection needs keys, but while the saves are opened that is only a part of it.
                if !isAt(.opening, .secure, .agree, .getting) { begin(.secure, "Setting up a secure connection", "Secure connection ready", result: "GarlicSaves made the session keys", at: date) }
                note(starts("Asking") ? "Asking for the session keys" : "GarlicSaves makes the session keys")
            } else if starts("Your PS5 has saves of ") { result(String(after("Your PS5 has saves of ")), for: .list) }
            else if starts("Importing ") {
                let parts = after("Importing ").components(separatedBy: ", "), game = parts.first ?? ""
                let size = parts.dropFirst().joined(separator: ", ")
                begin(.copying(game), "Importing " + name(game), "Imported " + name(game), note: size, result: size, at: date)
            } else if starts("Ready. The PS5 can come") { begin(.ready, "Waiting for your PS5", "Your PS5 found this \(Here.device)", at: date) }
            else if starts("Saves are on their way") { begin(.sending, "Uploading", "Uploaded", at: date) }
            else if starts("The saves of "), let end = words.range(of: " are across") {
                let game = String(words[words.index(words.startIndex, offsetBy: 13)..<end.lowerBound]), before = events.last { $0.kind == .sending }?.result ?? ""
                result(before.isEmpty ? game : before + ", " + game, for: .sending)
            } else if starts("All "), words.contains(" files sent") { begin(.confirming, "Waiting for your PS5 to confirm", "Your PS5 confirmed", at: date) }
        default:
            if starts("Place ") || starts("Waiting for GarlicSaves") || starts("A PS5 is working out") || starts("The connection broke") { note(words) }
            else if starts("Connecting to your PS5") || (starts("Your PS5 chose") && words.contains("Connecting")) { begin(.secure, "Setting up a secure connection", "Secure connection ready", result: "GarlicSaves made the session keys", at: date) }
            else if starts("Waiting for your PS5 to accept") { begin(.agree, "Waiting for your PS5 to accept", "Your PS5 accepted", at: date) }
            else if starts("Hold the power button") {
                begin(.agree, "Waiting for your PS5 to accept", "Your PS5 accepted", at: date)
                note(words)
            } else if starts("Your PS5 accepted") { begin(.opening, "Opening the saves on your PS5", "Opened the saves on your PS5", at: date) }
            else if starts("Reading the list of saves") { begin(.list, "Reading the list of saves", "List of saves received", at: date) }
            else if starts("Checking your saves") { begin(.files, "Checking your saves", "Checked your saves", at: date) }
            else if words == "Waiting for your PS5" || starts("On your PS5, open") { begin(.ready, "Waiting for your PS5", "Your PS5 found this \(Here.device)", at: date) }
            else if starts("Your PS5 sees this") { begin(.seen, "Waiting to be chosen on your PS5", "Chosen on your PS5", at: date) }
            else if starts("Your PS5 is connected") || starts("Your PS5 is getting ready") {
                begin(.getting, "Your PS5 is getting ready", "Your PS5 is ready", at: date)
                note(starts("Your PS5 is getting ready") ? "That takes about a minute" : "")
            } else if starts("Your PS5 has been quiet") {
                // It goes on with what it did, once somebody has looked.
                note("Your PS5 has been quiet for a while. Check its screen")
            } else if starts("Your PS5 is restarting") {
                begin(.restart, "Your PS5 is restarting", "Disconnected, your PS5 is restarting", at: date)
                end(.done, at: date)
            } else if starts("Uploaded to PS5") || starts("Your PS5 is paired") {
                begin(.other, words, words, at: date)
                end(.done, at: date)
            } else { begin(.other, words, words, at: date) }
        }
    }
}
