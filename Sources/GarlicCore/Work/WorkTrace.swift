import Foundation

/// Something about a job that is not a number of bytes.
public enum WorkNews: Sendable, Equatable {
    /// So many pieces of the save arrived.
    case parts(Int, of: Int)
    /// A piece did not arrive and is sent once more.
    case again(part: Int, tries: Int, because: String)
    /// Its place in the queue of GarlicSaves.
    case place(Int, of: Int?)
    /// Why it did not go on.
    case stopped(String)
}

/// What happened to one job, step by step and with its figures, to see later what took
/// long and why something stopped.
public struct WorkTrace: Equatable, Sendable {
    public enum Kind: Sendable { case sending, queue, working, returning, checking }

    public struct Step: Equatable, Sendable, Identifiable {
        public let id: Int
        public let kind: Kind
        public let began: Date
        public fileprivate(set) var ended: Date?
        /// Bytes that moved, and how many there are.
        public fileprivate(set) var done: Int64 = 0
        public fileprivate(set) var total: Int64 = 0
        /// The bytes that were there already when an upload carried on.
        fileprivate var before: Int64?
        public fileprivate(set) var parts: (done: Int, of: Int)? {
            get { partCount > 0 ? (partsDone, partCount) : nil }
            set { partsDone = newValue?.done ?? 0; partCount = newValue?.of ?? 0 }
        }
        private var partsDone = 0
        private var partCount = 0
        /// How many pieces had to go once more, and which one was the last.
        public fileprivate(set) var again = 0
        public fileprivate(set) var lastPart: Int?
        public fileprivate(set) var tries = 0
        public fileprivate(set) var place: Int?
        public fileprivate(set) var firstPlace: Int?
        public fileprivate(set) var firstCount: Int?
        /// Set when the job ended here before it was done.
        public fileprivate(set) var trouble: String?

        fileprivate init(id: Int, kind: Kind, began: Date) {
            self.id = id
            self.kind = kind
            self.began = began
        }

        public func seconds(_ now: Date) -> Int { max(0, Int((ended ?? now).timeIntervalSince(began))) }
        /// Over the whole step.
        public func speed(_ now: Date) -> Double? {
            let time = (ended ?? now).timeIntervalSince(began), moved = done - (before ?? 0)
            return time >= 1 && moved > 0 ? Double(moved) / time : nil
        }
    }

    public private(set) var steps: [Step] = []
    public private(set) var isOver = false

    public init() {}

    private mutating func go(_ kind: Kind, _ now: Date) {
        if let last = steps.last, last.kind == kind, last.ended == nil { return }
        end(now)
        steps.append(Step(id: steps.count, kind: kind, began: now))
    }

    private mutating func end(_ now: Date) {
        guard let last = steps.indices.last, steps[last].ended == nil else { return }
        steps[last].ended = now
    }

    public mutating func tell(_ step: WorkStep, at now: Date = Date()) {
        // Reading and packing takes a moment, and the step begins with the first byte. After a break it begins once more.
        if step.stage == .preparing { isOver = false }
        guard !isOver else { return }
        switch step.stage {
        case .preparing: return
        case .uploading: go(.sending, now)
        case .waiting: go(.queue, now)
        case .processing: go(.working, now)
        case .downloading: go(.returning, now)
        }
        let last = steps.count - 1
        if step.total > 0 {
            if steps[last].before == nil { steps[last].before = step.stage == .uploading && step.done > step.total / 50 ? step.done : 0 }
            steps[last].done = max(steps[last].done, step.done)
            steps[last].total = step.total
        }
    }

    public mutating func tell(_ news: WorkNews, at now: Date = Date()) {
        guard !isOver else { return }
        switch news {
        case .parts(let done, let count):
            go(.sending, now)
            steps[steps.count - 1].parts = (done, count)
        case .again(let part, let tries, _):
            go(.sending, now)
            // Trying the same piece a third time does not make it two pieces.
            if tries < 2 || steps[steps.count - 1].lastPart != part { steps[steps.count - 1].again += 1 }
            steps[steps.count - 1].lastPart = part
            steps[steps.count - 1].tries = tries
        case .place(let place, let count):
            go(.queue, now)
            let last = steps.count - 1
            steps[last].place = place
            if steps[last].firstPlace == nil {
                steps[last].firstPlace = place
                steps[last].firstCount = count
            }
        case .stopped(let words):
            if steps.isEmpty { go(.sending, now) }
            steps[steps.count - 1].trouble = words
            end(now)
            isOver = true
        }
    }

    /// Everything came back. Reading it is the last thing that can go wrong.
    public mutating func check(at now: Date = Date()) {
        guard !isOver else { return }
        go(.checking, now)
    }

    public mutating func finish(at now: Date = Date()) {
        end(now)
        // Nobody has to know about a step that takes no time.
        if let last = steps.last, last.kind == .checking, last.trouble == nil, last.seconds(now) < 2 { steps.removeLast() }
        isOver = true
    }

    /// The person paused it, or the time in the background was over.
    public mutating func pause(at now: Date = Date()) {
        end(now)
        isOver = true
    }
}

extension WorkTrace.Step {
    /// What it is called while it runs, afterwards, and when it stopped.
    public func title(_ operation: Operation, running: Bool) -> String {
        let doing: String, did: String, fail: String
        switch operation {
        case .decrypt: (doing, did, fail) = ("Decrypting", "Decrypted", "decrypt")
        case .encrypt: (doing, did, fail) = ("Encrypting", "Encrypted", "encrypt")
        case .resign: (doing, did, fail) = ("Re-signing", "Re-signed", "re-sign")
        }
        switch kind {
        case .sending: return trouble != nil ? "Upload to GarlicSaves stopped" : running ? "Uploading to GarlicSaves" : "Uploaded to GarlicSaves"
        case .queue: return trouble != nil ? "Waiting in the queue stopped" : running ? "Waiting in the queue" : "Waited in the queue"
        case .working: return trouble != nil ? "GarlicSaves could not \(fail) this save" : running ? "\(doing) on GarlicSaves" : "\(did) on GarlicSaves"
        case .returning: return trouble != nil ? "Download from GarlicSaves stopped" : running ? "Downloading from GarlicSaves" : "Downloaded from GarlicSaves"
        case .checking: return trouble != nil ? "The download could not be used" : running ? "Checking the download" : "Checked the download"
        }
    }

    /// The figures, one line each. What went wrong comes first.
    public func facts(running: Bool, now: Date = Date(), size: (Int64) -> String) -> [String] {
        let twice = again == 0 ? nil : again == 1 ? "1 part sent twice" : "\(again) parts sent twice"
        let pace = speed(now).map { size(Int64($0)) + "/s" }
        if let trouble {
            var place: [String] = []
            if total > 0 { place.append("After " + Self.amount(done, total, size)) }
            if let lastPart, let parts { place.append("at part \(lastPart) of \(parts.of)") } else if let parts, parts.done < parts.of { place.append("at part \(parts.done + 1) of \(parts.of)") }
            if tries > 1 { place.append("tried \(tries) times") }
            let line = place.joined(separator: ", ")
            return [trouble] + (line.isEmpty ? [] : [line.prefix(1).uppercased() + line.dropFirst()])
        }
        let line: [String?]
        switch kind {
        case .sending, .returning: line = [total > 0 ? (running ? Self.amount(done, total, size) : size(total)) : nil, pace, twice]
        case .queue:
            let from = firstPlace.map { "place \($0)" + (firstCount.map { " of \($0)" } ?? "") }
            line = running ? [place.map { "Place \($0)" }, place != firstPlace ? from.map { "began at " + $0 } : nil] : [from.map { "From " + $0 }]
        case .working, .checking: line = []
        }
        let words = line.compactMap { $0 }.joined(separator: ", ")
        return words.isEmpty ? [] : [words]
    }

    /// "309 of 498 MB", or "980 KB of 2 MB".
    public static func amount(_ done: Int64, _ total: Int64, _ size: (Int64) -> String) -> String {
        let a = size(done), b = size(total)
        if let gap = a.lastIndex(where: \.isWhitespace), let other = b.lastIndex(where: \.isWhitespace), a[gap...] == b[other...] { return a[..<gap] + " of " + b }
        return a + " of " + b
    }
}
