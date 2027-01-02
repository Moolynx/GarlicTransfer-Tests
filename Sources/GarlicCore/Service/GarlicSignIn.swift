import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The key that lets this device use somebody's GarlicSaves account.
public struct SignIn: Codable, Equatable, Sendable {
    public let key: String
    public let installation: String
    public let name: String?

    public init(key: String, installation: String, name: String?) {
        self.key = key
        self.installation = installation
        self.name = name
    }
}

/// A code the person types on the GarlicSaves page to let this app in.
public struct SignInCode: Sendable, Equatable {
    public let code: String
    public let page: URL
    let device: String
    let every: TimeInterval
    public let ends: Date
}

public struct GarlicAccount: Decodable, Sendable, Equatable {
    public let name: String
    public let isSupporter: Bool
    public let supporterUntil: Date?
    public let plan: PriorityPlan
    /// Nil when GarlicSaves does not say it.
    public let renews: Bool?
    public let nextRenewal: Date?
    /// What is left of a plan that is sold by the job.
    public let jobsLeft: Int?

    private enum Key: String, CodingKey { case username, supporter, supporter_until, subscription_type, auto_renew, next_renewal, limits }
    private struct Limits: Decodable { let single_use_job_limit: Int?, single_use_jobs_used: Int?, single_use_jobs_remaining: Int? }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        func date(_ key: Key) throws -> Date? { try values.decodeIfPresent(String.self, forKey: key).flatMap(Self.date) }
        name = try values.decode(String.self, forKey: .username)
        isSupporter = try values.decodeIfPresent(Bool.self, forKey: .supporter) ?? false
        supporterUntil = try date(.supporter_until)
        plan = PriorityPlan(try values.decodeIfPresent(String.self, forKey: .subscription_type) ?? "")
        renews = plan.isPaidOnce ? false : try? values.decodeIfPresent(Bool.self, forKey: .auto_renew)
        nextRenewal = try date(.next_renewal)
        // Only counts when the three numbers fit together. Old ones must not end a plan that runs by the day.
        let limits = plan.countsJobs ? try? values.decodeIfPresent(Limits.self, forKey: .limits) : nil
        jobsLeft = limits.flatMap { all in
            guard let most = all.single_use_job_limit, let used = all.single_use_jobs_used, let left = all.single_use_jobs_remaining, most > 0, used >= 0, left >= 0, used + left == most else { return nil }
            return left
        }
    }

    public init(name: String, isSupporter: Bool, supporterUntil: Date? = nil, plan: PriorityPlan = .other, renews: Bool? = nil, nextRenewal: Date? = nil, jobsLeft: Int? = nil) {
        self.name = name
        self.isSupporter = isSupporter
        self.supporterUntil = supporterUntil
        self.plan = plan
        self.renews = renews
        self.nextRenewal = nextRenewal
        self.jobsLeft = jobsLeft
    }

    static func date(_ text: String) -> Date? {
        let reader = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [.withInternetDateTime, [.withInternetDateTime, .withFractionalSeconds]] {
            reader.formatOptions = options
            if let date = reader.date(from: text) { return date }
        }
        return nil
    }

    /// Whether its saves go into the Priority Queue. Without an end date it lasts for ever.
    public func hasPriority(at now: Date = Date()) -> Bool { isSupporter && jobsLeft != 0 && (supporterUntil.map { $0 > now } ?? true) }

    /// Priority that is over, and not one that was never there.
    public func hadPriority(at now: Date = Date()) -> Bool { !hasPriority(at: now) && (jobsLeft == 0 || supporterUntil.map { $0 <= now } ?? false) }

    /// A day that has begun counts. Nil when there is no Priority, or no end.
    public func daysLeft(at now: Date = Date()) -> Int? {
        guard hasPriority(at: now), let end = renews == true ? nextRenewal ?? supporterUntil : supporterUntil, end > now else { return nil }
        return Int((end.timeIntervalSince(now) / 86_400).rounded(.up))
    }

    /// Time to renew it by hand.
    public func endsSoon(at now: Date = Date()) -> Bool { renews != true && daysLeft(at: now).map { $0 <= 7 } ?? false }
}

/// The plans of GarlicSaves. It calls the longer ones by one name, so only the end date says how long they run.
public enum PriorityPlan: String, Sendable, Equatable {
    case monthly, thirtyDays, day, supporter, fourMonths, year, jobs, other

    init(_ words: String) {
        let name = words.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
        switch name {
        case "monthly": self = .monthly
        case "one_time", "onetime", "one_off", "oneoff": self = .thirtyDays
        case "day_pass", "daypass", "24h", "24_hour", "24_hour_pass", "pass_24h": self = .day
        case "supporter", "supporter_65", "supporter_65_days": self = .supporter
        case "single", "single_use", "pack", "job_pack", "jobs_pack": self = .jobs
        case _ where ["120", "four_month", "4_month"].contains { name.contains($0) }: self = .fourMonths
        case _ where ["365", "annual", "year"].contains { name.contains($0) }: self = .year
        case _ where name.range(of: "^[0-9]+_jobs?$", options: .regularExpression) != nil: self = .jobs
        default: self = .other
        }
    }

    var isPaidOnce: Bool { ![.monthly, .other].contains(self) }
    var countsJobs: Bool { [.jobs, .day].contains(self) }
}

extension GarlicSaves {
    /// Asks for a code. GarlicSaves only gives out a few of them each hour.
    public func signInCode() async throws -> SignInCode {
        let tooMany = GarlicError.told("Too many codes were requested from GarlicSaves. Try again in an hour.")
        guard await rests.left(.codes) == nil else { throw tooMany }
        let asked = Date(), answer = try await ask(request("api/v1/device/code", json: ["name": "GarlicTransfer"]), patience: 20)
        if answer.status == 429 {
            await rests.rest(.codes, for: answer.rest ?? 3600)
            throw tooMany
        }
        struct Reply: Decodable {
            let device_code: String
            let user_code: String
            let verification_uri: URL
            let expires_in: Double?
            let interval: Double?
        }
        let reply = try read(Reply.self, from: answer)
        // The page opens in Safari, so it has to be GarlicSaves and nothing else.
        guard reply.verification_uri.scheme == address.scheme, reply.verification_uri.host == address.host, reply.verification_uri.port == address.port, reply.verification_uri.user == nil,
              !reply.user_code.isEmpty, !reply.device_code.isEmpty else { throw GarlicError.told("GarlicSaves sent a sign-in page this app does not trust.") }
        return SignInCode(code: reply.user_code, page: reply.verification_uri, device: reply.device_code, every: max(3, reply.interval ?? 3), ends: asked.addingTimeInterval(min(600, reply.expires_in ?? 600)))
    }

    /// Returns once the person typed the code on the page.
    public func signIn(with code: SignInCode) async throws -> SignIn {
        let over = GarlicError.told("This code is no longer valid. Ask for a new one."), request = try request("api/v1/device/token", json: ["device_code": code.device])
        var wait = code.every
        while Date().addingTimeInterval(wait) < code.ends {
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            let answer: Answer
            do { answer = try await ask(request, patience: 15) } catch {
                // The person is on the website now, and iPadOS may cut the connection of an app
                // that is not in front. As long as the code counts, it is worth asking again.
                try Task.checkCancellation()
                wait = code.every
                continue
            }
            switch answer.status {
            case 200 where (try? JSONSerialization.jsonObject(with: answer.body) as? [String: Any])?["worker_key"] == nil && String(decoding: answer.body, as: UTF8.self).contains("pending"):
                wait = code.every
            case 200:
                struct Reply: Decodable {
                    let worker_key: String
                    let installation_id: String
                    let username: String?
                }
                let reply = try read(Reply.self, from: answer)
                // Both go into the header of every request from now on.
                guard [reply.worker_key, reply.installation_id].allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (33...126).contains($0) } }) else {
                    throw GarlicError.told("GarlicSaves sent an answer this app does not understand.")
                }
                return SignIn(key: reply.worker_key, installation: reply.installation_id, name: reply.username)
            case 202: wait = code.every
            case 429, 500...599: wait = max(code.every, min(60, answer.rest ?? 10))
            case 403: throw GarlicError.told("GarlicSaves declined the sign-in. Request a new code to try again.")
            case 404, 410: throw over
            default: try accept(answer)
            }
        }
        throw over
    }

    /// Who is signed in, and whether they have Priority.
    public func account() async throws -> GarlicAccount { try read(GarlicAccount.self, from: await ask(request("api/v1/account"), patience: 12)) }

    /// The server does not accept this sign-in any more.
    public static func isSignedOut(_ error: Error) -> Bool {
        if case .answered(let status, _)? = error as? GarlicError { return status == 401 || status == 403 }
        return false
    }

    /// Something that may work a moment later.
    static func isPassing(_ error: Error) -> Bool {
        guard let error = error as? URLError else {
            // An app that was asleep finds its connections cut. Sometimes the system says so in its own words.
            let system = error as NSError
            if system.domain == NSPOSIXErrorDomain { return [ECONNABORTED, ECONNRESET, ENOTCONN, ETIMEDOUT, EPIPE, ENETDOWN, ENETUNREACH, EHOSTUNREACH].contains(Int32(system.code)) }
            return error as? GarlicError == .tooLate
        }
        return [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff].contains(error.code)
    }

    static func isPassing(_ status: Int) -> Bool { [408, 429, 500, 502, 503, 504].contains(status) || (520...524).contains(status) }
}
