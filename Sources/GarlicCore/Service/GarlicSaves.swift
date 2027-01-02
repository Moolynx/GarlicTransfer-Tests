import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public typealias TransferProgress = @Sendable (_ done: Int64, _ total: Int64) async -> Void

/// What this app asks GarlicSaves to do with a save.
public enum Operation: String, Codable, CaseIterable, Sendable { case decrypt, encrypt, resign }

/// The connection to garlicsaves.com. What it can do is in the files next to this one.
public final class GarlicSaves: @unchecked Sendable {
    public static let home = URL(string: "https://garlicsaves.com")!
    /// Larger files are not worth a try.
    public static let largestSave = 11_000_000_000

    struct Answer {
        let status: Int
        let body: Data
        let http: HTTPURLResponse
        var isGood: Bool { (200..<300).contains(status) }
        /// How long the server wants to be left alone, when it says so.
        var rest: TimeInterval? { http.value(forHTTPHeaderField: "Retry-After").flatMap { Rests.seconds($0) } }
    }

    let address: URL
    let signIn: SignIn?
    let session: URLSession
    let rests: Rests
    /// The first pause before something is tried again. It doubles each time.
    var pause: TimeInterval = 1
    /// How often a running job is looked at.
    var look: TimeInterval = 2
    /// The same for session keys, which only take a moment.
    var keyLook: TimeInterval = 0.5
    /// Pieces of a large save that are sent at the same time.
    public var lanes = 3

    public convenience init(signIn: SignIn? = nil) { self.init(signIn: signIn, address: Self.home, settings: .ephemeral, rests: .shared) }

    init(signIn: SignIn?, address: URL, settings: URLSessionConfiguration, rests: Rests) {
        self.address = address
        self.signIn = signIn
        self.rests = rests
        // Nothing about the person stays behind on this device or goes along by accident.
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        settings.timeoutIntervalForRequest = 60
        settings.timeoutIntervalForResource = 8 * 3600
        session = URLSession(configuration: settings, delegate: NoDetours(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    // MARK: Asking

    /// Every request carries the sign-in. A job has a token of its own on top of it.
    func request(_ path: String, post: Bool = false, job: Job? = nil, open: Bool = false) -> URLRequest {
        var request = URLRequest(url: address.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = post ? "POST" : "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !open, let signIn {
            request.setValue(signIn.key, forHTTPHeaderField: "X-Worker-Key")
            request.setValue(signIn.installation, forHTTPHeaderField: "X-Installation-Id")
        }
        if let token = job?.job_token { request.setValue(token, forHTTPHeaderField: "X-Job-Token") }
        return request
    }

    func request(_ path: String, json: [String: Any]) throws -> URLRequest {
        var request = request(path, post: true)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: json)
        return request
    }

    /// - Parameters:
    ///   - file: sent instead of a body, straight from the storage.
    ///   - patience: seconds until the whole answer has to be there.
    func ask(_ request: URLRequest, file: URL? = nil, patience: TimeInterval? = nil, meter: Meter = Meter(), sent: TransferProgress? = nil) async throws -> Answer {
        let (body, response) = try await within(patience) { [session] () -> (Data, URLResponse) in
            try await meter.following(sent, { $0.sent }, while: {
                if let file { return try await session.upload(for: request, fromFile: file, delegate: meter) }
                return try await session.data(for: request, delegate: meter)
            })
        }
        guard let http = response as? HTTPURLResponse, body.count <= 4 << 20 else { throw GarlicError.told("GarlicSaves sent an answer this app does not understand.") }
        return Answer(status: http.statusCode, body: body, http: http)
    }

    /// Reads an answer, or throws what the server says instead.
    func read<Value: Decodable>(_ type: Value.Type, from answer: Answer) throws -> Value {
        try accept(answer)
        guard let value = try? JSONDecoder().decode(type, from: answer.body) else { throw GarlicError.told("GarlicSaves sent an answer this app does not understand.") }
        return value
    }

    func accept(_ answer: Answer) throws {
        guard !answer.isGood else { return }
        throw GarlicError.answered(answer.status, words(answer.body) ?? "It gave no reason.")
    }

    /// The server's own words, without anything that could unlock the account.
    func words(_ body: Data) -> String? {
        ServerWords.reason(body).map { String(PrivacyText.withoutKeys($0, known: [signIn?.key, signIn?.installation].compactMap { $0 }).prefix(200)) }
    }

    /// Gives up on work that takes too long.
    func within<Value: Sendable>(_ seconds: TimeInterval?, _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        guard let seconds else { return try await work() }
        guard seconds > 0 else { throw GarlicError.tooLate }
        return try await withThrowingTaskGroup(of: Value.self) { group in
            group.addTask(operation: work)
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw GarlicError.tooLate
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }
}

/// The key must never go to another address, so nobody may send this app elsewhere.
private final class NoDetours: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Follows the byte counters of one request. The short way of loading reports
/// no progress, so the counters are read while it runs.
final class Meter: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { follow(task) }
    func follow(_ task: URLSessionTask) { lock.withLock { self.task = task } }

    typealias Counts = (done: Int64, total: Int64)
    var sent: Counts? { lock.withLock { task.map { ($0.countOfBytesSent, $0.countOfBytesExpectedToSend) } } }
    /// Whether all bytes of the request have left. Nil when it never began.
    var isWhole: Bool? { sent.map { $0.total <= 0 || $0.done >= $0.total } }
    var received: Counts? { lock.withLock { task.map { ($0.countOfBytesReceived, $0.countOfBytesExpectedToReceive) } } }

    /// Reports about three times a second until the work is done.
    func following<Value>(_ progress: TransferProgress?, _ counts: @escaping @Sendable (Meter) -> Counts?, while work: () async throws -> Value) async throws -> Value {
        guard let progress else { return try await work() }
        let reader = Task {
            while !Task.isCancelled {
                if let now = counts(self), now.done > 0 { await progress(now.done, now.total) }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        defer { reader.cancel() }
        return try await work()
    }
}

/// What the server said, in its own words. Some errors are web pages.
enum ServerWords {
    static func reason(_ body: Data) -> String? {
        if let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
            for name in ["error", "message", "detail", "reason"] {
                if let text = object[name] as? String, !text.isEmpty { return text }
                if let text = (object[name] as? [String: Any])?["message"] as? String, !text.isEmpty { return text }
            }
        }
        guard var text = String(data: body.prefix(16_384), encoding: .utf8) else { return nil }
        for pattern in ["(?is)<(script|style)[^>]*>.*?</\\1>", "<[^>]{0,2000}>"] { text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression) }
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : text
    }
}

/// The rests GarlicSaves asked for. They are kept, because closing the app does not end them.
actor Rests {
    enum Kind: String { case codes, jobs, keys }
    static let shared = Rests(UserDefaults.standard)

    private let saved: UserDefaults?
    private var until: [Kind: Date] = [:]

    init(_ saved: UserDefaults? = nil) { self.saved = saved }

    private func end(_ kind: Kind) -> Date {
        max(until[kind] ?? .distantPast, saved?.object(forKey: "garlicRest." + kind.rawValue) as? Date ?? .distantPast)
    }

    /// Seconds that are left, or nil.
    func left(_ kind: Kind) -> TimeInterval? {
        let seconds = end(kind).timeIntervalSinceNow
        return seconds > 0 ? seconds : nil
    }

    func rest(_ kind: Kind, for seconds: TimeInterval) {
        let next = max(end(kind), Date().addingTimeInterval(seconds))
        until[kind] = next
        saved?.set(next, forKey: "garlicRest." + kind.rawValue)
    }

    /// "Retry-After" is either a number of seconds or a date.
    static func seconds(_ header: String, now: Date = Date()) -> TimeInterval? {
        let text = header.trimmingCharacters(in: .whitespaces)
        if let seconds = TimeInterval(text), seconds >= 0 { return max(1, seconds) }
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return reader.date(from: text).map { max(1, $0.timeIntervalSince(now)) }
    }
}
