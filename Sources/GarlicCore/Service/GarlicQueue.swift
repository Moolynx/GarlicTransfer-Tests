import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The numbers GarlicSaves shows everybody: how long its queues are and how much
/// it has done. Only the queue has to be there. The rest is for the dashboard,
/// and what the server leaves out is simply not shown.
public struct GarlicNumbers: Sendable, Equatable {
    public struct Work: Sendable, Equatable, Identifiable {
        public let name: String
        public let done: Int
        public let failed: Int
        public let total: Int
        public var id: String { name }
        /// Between 0 and 1, of those that are over.
        public var success: Double? { done + failed > 0 ? Double(done) / Double(done + failed) : nil }
    }

    public let waiting: Int
    public let workers: Int
    public let date: Date

    public let freeWaiting: Int?
    public let freeRunning: Int?
    public let freeClosed: Bool?
    /// Seconds until a full free queue opens again.
    public let freeOpensIn: Int?
    public let priorityWaiting: Int?
    public let priorityRunning: Int?

    public let online: Int?
    public let users: Int?
    public let newUsersPerDay: Double?
    public let usersThisWeek: Int?
    public let jobsThisWeek: Int?
    public let all: Work?
    public let perMinute: Double?
    public let savesPerMinute: Double?
    public let keysPerMinute: Double?
    public let kinds: [Work]

    /// Numbers come as numbers or as text, depending on the server's mood.
    private static func number(_ value: Any?) -> Double? {
        guard let number = (value as? String).flatMap(Double.init) ?? (value as? NSNumber)?.doubleValue, number.isFinite, number >= 0, number < 1e15 else { return nil }
        return number
    }
    private static func count(_ value: Any?) -> Int? { number(value).flatMap { $0 == $0.rounded() ? Int($0) : nil } }

    private static func work(_ value: [String: Any], _ name: String) -> Work? {
        guard let done = count(value["done"]), let failed = count(value["failed"]), let total = count(value["total"]), done + failed <= total else { return nil }
        return Work(name: name, done: done, failed: failed, total: total)
    }

    public init(_ json: Data, now: Date = Date()) throws {
        guard let all = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any], let waiting = Self.count(all["queued"]), let workers = Self.count(all["workers_online"]) else {
            throw GarlicError.told("GarlicSaves sent numbers this app does not understand.")
        }
        self.waiting = waiting
        self.workers = workers
        date = Self.number(all["timestamp"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil } ?? now
        freeWaiting = Self.count(all["free_queued"])
        freeRunning = Self.count(all["free_running"])
        freeClosed = all["free_queue_closed"] as? Bool
        freeOpensIn = Self.count(all["free_queue_reopen_in"]).flatMap { $0 > 0 ? $0 : nil }
        priorityWaiting = Self.count(all["priority_queued"])
        priorityRunning = Self.count(all["priority_running"])
        online = Self.count(all["online_now"])
        users = Self.count(all["total_users"])
        newUsersPerDay = Self.number(all["users_per_day"])
        usersThisWeek = Self.count(all["wau"])
        jobsThisWeek = Self.count(all["weekly_jobs"])
        let totals = all["stats"] as? [String: Any] ?? [:]
        self.all = Self.work(totals, "")
        perMinute = Self.number(totals["spm"])
        savesPerMinute = Self.number(totals["save_submissions_per_min"] ?? all["save_submissions_per_min"])
        keysPerMinute = Self.number(totals["ppr_submissions_per_min"] ?? all["ppr_submissions_per_min"])
        var known = Set<String>()
        kinds = (all["op_stats"] as? [[String: Any]] ?? []).prefix(100).compactMap { row in
            guard let name = row["operation"] as? String, !name.isEmpty, name.count <= 80, known.insert(name).inserted else { return nil }
            return Self.work(row, name)
        }
    }

    /// Old numbers say nothing about now. A clock that is a minute off does no harm.
    public func isFresh(_ seconds: TimeInterval = 600, at now: Date = Date()) -> Bool { (-60...seconds).contains(now.timeIntervalSince(date)) }
}

/// What the numbers mean for somebody who wants to do something.
public enum GarlicQueue {
    /// Only counts when the server does not say by itself that the free queue is closed.
    static let most = 500

    public enum Free: Equatable, Sendable { case open, full, closed }
    /// Nil when the numbers are old or do not say it.
    public static func free(_ numbers: GarlicNumbers?, at now: Date = Date()) -> Free? {
        guard let numbers, numbers.isFresh(60, at: now) else { return nil }
        if numbers.freeClosed == true { return numbers.freeWaiting == 0 && numbers.freeOpensIn == nil ? .closed : .full }
        return numbers.freeWaiting.map { $0 >= most && numbers.freeClosed == nil ? .full : .open }
    }

    public static let fullText = "The free queue is full. Wait until there is space, or use Priority. Your saves are kept."
    public static let closedText = "GarlicSaves has closed its free queue for now. Only Priority works at the moment. Your saves are kept."

    /// The free queue takes nothing more, in words. Nil when it does, or when nobody knows.
    public static func obstacle(_ numbers: GarlicNumbers?, priority: Bool, at now: Date = Date()) -> String? {
        guard !priority else { return nil }
        switch free(numbers, at: now) {
        case .full: return fullText
        case .closed: return closedText
        case .open, nil: return nil
        }
    }

    /// The same for the keys of a PS5. They have an allowance of their own and do not go
    /// through the queue of the free saves, so it does not matter when that is full.
    public static func keyObstacle(_ numbers: GarlicNumbers?, priority: Bool, at now: Date = Date()) -> String? {
        !priority && free(numbers, at: now) == .closed ? closedText : nil
    }

    public enum Load: Equatable, Sendable { case fine, busy, tooMuch, nobody }
    /// Whether session keys would arrive while the PS5 still waits for them.
    public static func load(_ numbers: GarlicNumbers?, priority: Bool, at now: Date = Date()) -> Load? {
        guard let numbers, numbers.isFresh(60, at: now) else { return nil }
        if numbers.workers == 0 { return .nobody }
        if priority || numbers.waiting < 100 { return .fine }
        // Free saves have a queue of their own.
        return numbers.waiting - (numbers.freeWaiting ?? 0) < 300 ? .busy : .tooMuch
    }

    /// Many saves wait for each PS5. It takes less to stay crowded than to become it,
    /// so the dashboard does not flicker between the two.
    public static func isCrowded(_ numbers: GarlicNumbers, before: Bool) -> Bool {
        numbers.workers == 0 || Double(numbers.waiting) / Double(numbers.workers) >= (before ? 0.25 : 0.5)
    }

    // MARK: What the server says when it takes nothing

    static func isDailyLimit(_ words: String) -> Bool {
        let time = "(daily|per[- ]day|today|24 ?h(ours)?)", limit = "(limit|quota|jobs?)"
        return words.range(of: "(?i)\\b\(time)\\b[^\\n]{0,60}\\b\(limit)\\b|\\b\(limit)\\b[^\\n]{0,60}\\b\(time)\\b", options: .regularExpression) != nil
    }

    /// The keys for PS5 connections that a free account gets within 12 hours are used up.
    static func isKeyLimit(_ words: String) -> Bool {
        ["Free PPR limit of ", "Free PPR derivations are temporarily disabled", "The free pairing allowance on this network has been used"].contains { words.contains($0) }
    }

    static func isClosed(_ words: String) -> Bool {
        words.range(of: "(?i)\\bsuspend(ed|s)?\\b|until further notice|free (queue|tier|jobs|submissions)[^.]{0,40}\\b(paused|disabled|unavailable|not available|stopped|closed)\\b|(priority|supporters?|paid|subscribers?)( members)? only|only (for )?(priority|supporters?|paid|subscribers?)", options: .regularExpression) != nil
    }
}

extension GarlicSaves {
    /// Everybody may ask for the numbers, so the sign-in does not go along.
    public func numbers(patience: TimeInterval = 12) async throws -> GarlicNumbers {
        let answer = try await ask(request("api/v1/stats", open: true), patience: patience)
        try accept(answer)
        return try GarlicNumbers(answer.body)
    }
}
