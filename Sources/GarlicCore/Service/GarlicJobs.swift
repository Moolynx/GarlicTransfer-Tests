import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The receipt for something GarlicSaves accepted.
public struct Job: Codable, Hashable, Sendable {
    public let job_id: String
    public let job_token: String?

    public init(job_id: String, job_token: String?) {
        self.job_id = job_id
        self.job_token = job_token
    }
}

/// What happens to a job, as it happens.
public enum JobNews: Sendable, Equatable {
    case waiting(place: Int?, of: Int?)
    case working
    case arriving(Int64, Int64)
    /// What the PS5 at the other end is doing.
    case said(String)
    /// The connection broke for a moment. Nothing is lost.
    case again(in: Int)
}

struct JobStatus: Decodable {
    struct Line: Decodable { let msg: String? }
    let status: String
    let queue_position: Int?
    let queue_total: Int?
    let error: String?
    let logs: [Line]?

    var place: Int? { queue_position.flatMap { $0 > 0 ? $0 : nil } }
    /// A running job can still carry an old place in the queue.
    var news: JobNews { status == "running" ? .working : .waiting(place: place, of: place == nil ? nil : queue_total) }
}

/// Fields and files in one request, the way a web form sends them.
struct Form {
    private let line = "GarlicTransfer-" + UUID().uuidString
    private var body = Data()
    var type: String { "multipart/form-data; boundary=" + line }

    mutating func add(_ name: String, _ value: String) { body += Data("--\(line)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8) }

    var end: Data { Data("--\(line)--\r\n".utf8) }
    var data: Data { body + end }

    /// Writes the form with a file in it, so the file is never in memory as a whole.
    func write(with file: URL, to place: URL) throws {
        let name = file.lastPathComponent.replacingOccurrences(of: "\"", with: "_")
        try Disk.write(place) { out in
            try out.write(contentsOf: body + Data("--\(line)\r\nContent-Disposition: form-data; name=\"files\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
            try Disk.read(file, size: Disk.size(of: file)) { try out.write(contentsOf: $0) }
            try out.write(contentsOf: Data("\r\n".utf8) + end)
        }
    }
}

extension GarlicSaves {
    // MARK: Sending a save

    /// Sends a save and returns the receipt. Whatever goes wrong before GarlicSaves
    /// has the whole save is safe to try again. After that, nobody knows.
    public func send(_ file: URL, for operation: Operation, account: String, news: @escaping @Sendable (String) async -> Void = { _ in }, tell: @escaping @Sendable (WorkNews) async -> Void = { _ in }, progress: @escaping TransferProgress = { _, _ in }) async throws -> Job {
        if let left = await rests.left(.jobs) { throw GarlicError.slowDown(left) }
        let size = try Disk.size(of: file)
        guard size > 0, size <= Self.largestSave else { throw GarlicError.told("This save is too large for GarlicSaves.") }
        var form = Form()
        form.add("operation", operation.rawValue)
        form.add("platform", "ps5")
        if operation == .decrypt { form.add("include_sce_sys", "true") } else {
            guard AccountID.valid(account) else { throw GarlicError.told("Choose the account this save is for.") }
            form.add("account_id", account.lowercased())
        }
        var request = request("api/v1/jobs", post: true)
        request.setValue(form.type, forHTTPHeaderField: "Content-Type")

        if size > PieceUpload.piece {
            form.add("upload_ids", "[\"\(try await pieces(of: file, size: size, news: news, tell: tell, progress: progress))\"]")
            request.httpBody = form.data
            await news("Submitting to GarlicSaves…")
            return try await submit(request)
        }
        await news("Preparing save upload…")
        let whole = file.deletingLastPathComponent().appendingPathComponent(".form-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: whole) }
        let form2 = form
        try await aside { try form2.write(with: file, to: whole) }
        await news("Submitting to GarlicSaves…")
        return try await submit(request, file: whole, progress)
    }

    private func pieces(of file: URL, size: Int, news: @escaping @Sendable (String) async -> Void, tell: @escaping @Sendable (WorkNews) async -> Void, progress: @escaping TransferProgress) async throws -> String {
        var upload = PieceUpload(ask: { [self] in try await ask($0, sent: $1) }, accept: { [self] in try accept($0) }, request: { [self] in request($0, post: true) }, report: news, tell: tell, progress: progress)
        upload.rest = pause
        upload.lanes = lanes
        do { return try await upload.send(file, size: size) } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            // GarlicSaves has nothing it could work with yet, so this is no job.
            if case .answered(let status, let words)? = error as? GarlicError, !Self.isSignedOut(error) { throw GarlicError.turnedAway(status, words) }
            throw Self.isPassing(error) ? GarlicError.notSent(error.localizedDescription) : error
        }
    }

    /// The one request that starts a job. It is never sent twice.
    private func submit(_ request: URLRequest, file: URL? = nil, _ progress: TransferProgress? = nil) async throws -> Job {
        try Task.checkCancellation()
        let answer: Answer, meter = Meter()
        let work = Task { try await ask(request, file: file, meter: meter, sent: progress) }
        do {
            answer = try await withTaskCancellationHandler { try await work.value } onCancel: {
                // Once everything is there, the receipt is only a moment away. Without it nobody would know.
                guard meter.isWhole == true else { return work.cancel() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 15) { work.cancel() }
            }
        } catch {
            // Half a request starts nothing, so this one can go again.
            if meter.isWhole == false || [.cannotConnectToHost, .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed].contains((error as? URLError)?.code) {
                throw Task.isCancelled ? CancellationError() : GarlicError.notSent(error.localizedDescription)
            }
            throw GarlicError.unclear(Task.isCancelled ? "it was stopped while it was on its way" : "the connection broke")
        }
        let reason = words(answer.body) ?? ""
        // Asking again would not help for hours. Other jobs may still go.
        guard !GarlicQueue.isKeyLimit(reason) else { throw GarlicError.answered(answer.status, reason) }
        if answer.status == 429, !GarlicQueue.isDailyLimit(reason) {
            let rest = answer.rest ?? 60
            await rests.rest(.jobs, for: rest)
            throw GarlicError.slowDown(rest)
        }
        guard answer.status < 500, answer.status != 408 else { throw GarlicError.unclear("status \(answer.status)") }
        try accept(answer)
        guard let job = try? JSONDecoder().decode(Job.self, from: answer.body), Self.isJob(job.job_id) else { throw GarlicError.unclear("its answer had no receipt") }
        return job
    }

    /// The number of a job becomes part of an address, so it has to look like one.
    static func isJob(_ id: String) -> Bool { id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil }

    // MARK: Following a job

    /// An hour, and one more for each 256 MB that goes there and comes back.
    static func patience(for bytes: Int64) -> TimeInterval { 3600 * TimeInterval(1 + max(0, bytes) / (256 << 20)) }

    /// Waits until a job is done and stores what comes back. It can be called again
    /// for the same job, for example after the app was closed.
    public func follow(_ job: Job, bytes: Int64 = 0, to file: URL, news: @escaping @Sendable (JobNews) async -> Void) async throws {
        let end = Date().addingTimeInterval(Self.patience(for: bytes))
        try await wait(for: job, look: look, most: look * 5, until: { _ in end }, news: news)
        await news(.arriving(0, 0))
        let request = request("api/v1/jobs/\(job.job_id)/result", job: job)
        try await patiently(until: end, news) { [self] in
            let meter = Meter()
            let (loaded, response) = try await meter.following({ await news(.arriving($0, $1)) }, { $0.received }, while: { try await session.download(for: request, delegate: meter) })
            defer { try? FileManager.default.removeItem(at: loaded) }
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            let answer = Answer(status: http.statusCode, body: http.statusCode < 300 ? Data() : (try? Disk.start(of: loaded, 65_536)) ?? Data(), http: http)
            guard answer.isGood else { return answer }
            guard ZipArchive.isZip(loaded) else { throw GarlicError.told("GarlicSaves sent back something that is not a save.") }
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: loaded, to: file)
            try? FileManager.default.setAttributes(Disk.unlockedOnce, ofItemAtPath: file.path)
            return answer
        }
    }

    /// Looks at a job until it is done.
    /// - Parameters:
    ///   - look: how often to ask.
    ///   - most: how often at least, while nothing moves in a long queue.
    private func wait(for job: Job, look: TimeInterval, most: TimeInterval, until end: (JobStatus) -> Date, news: @escaping @Sendable (JobNews) async -> Void) async throws {
        guard Self.isJob(job.job_id) else { throw GarlicError.told("This receipt is damaged.") }
        let request = request("api/v1/jobs/\(job.job_id)", job: job)
        var limit = Date().addingTimeInterval(60), last: JobNews?, lines = 0, wait = look
        while true {
            let answer = try await patiently(until: limit, news) { [self] in try await ask(request, patience: 60) }
            let status = try read(JobStatus.self, from: answer), now = status.news
            for line in (status.logs ?? []).dropFirst(lines) { if let text = line.msg, !text.isEmpty { await news(.said(text)) } }
            lines = max(lines, status.logs?.count ?? 0)
            switch status.status {
            case "done": return
            case "failed": throw GarlicError.failed(status.error.map { PrivacyText.withoutKeys($0, known: [signIn?.key, job.job_id, job.job_token].compactMap { $0 }) } ?? "GarlicSaves could not do it.")
            case "queued", "running": if now != last { await news(now) }
            default: throw GarlicError.told("GarlicSaves sent an answer this app does not understand.")
            }
            // Nothing moves in a long queue, so there is no need to ask so often.
            wait = now == last && status.status == "queued" ? min(wait * 2, most) : look
            last = now
            limit = end(status)
            guard Date().addingTimeInterval(wait) < limit else { throw GarlicError.tooLate }
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    /// Tries again when the network or the server stumbles. Only for questions that change nothing.
    @discardableResult
    private func patiently(until end: Date, _ news: @escaping @Sendable (JobNews) async -> Void, _ work: () async throws -> Answer) async throws -> Answer {
        var tries = 0
        while true {
            try Task.checkCancellation()
            guard Date() < end else { throw GarlicError.tooLate }
            tries += 1
            var rest = min(30, pause * pow(2, Double(tries - 1)))
            do {
                let answer = try await work()
                if answer.isGood { return answer }
                guard Self.isPassing(answer.status), tries < 8 else {
                    try accept(answer)
                    return answer
                }
                if let asked = answer.rest {
                    guard asked <= 120 else { throw GarlicError.slowDown(asked) }
                    rest = max(rest, asked)
                }
            } catch let error where Self.isPassing(error) && tries < 8 && !Task.isCancelled {}
            guard Date().addingTimeInterval(rest) < end else { throw GarlicError.tooLate }
            await news(.again(in: Int(rest.rounded(.up))))
            try await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
        }
    }

    // MARK: Session keys

    /// Has the keys for one connection with a PS5 worked out by a PS5 of GarlicSaves.
    ///
    /// A connection needs them only once and soon, so an old request is worth nothing. When
    /// nobody knows whether one arrived, the next has to wait, or the queue fills up with them.
    public func sessionKeys(caller: Data, listener: Data, patience: TimeInterval = 600, news: @escaping @Sendable (String) async -> Void) async throws -> LinkKeys {
        try await checkSessionKeys()
        var form = Form()
        form.add("operation", "ppr_derive")
        form.add("client_value", caller.hexText)
        form.add("server_value", listener.hexText)
        var request = request("api/v1/jobs", post: true)
        request.setValue(form.type, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.data
        await news("Asking for session keys")
        let started = Date(), job: Job
        do { job = try await submit(request) } catch {
            if case .unclear? = error as? GarlicError { await rests.rest(.keys, for: 120) }
            throw error
        }
        await news("GarlicSaves works on the session keys")
        // Every connection of the PS5 waits for this, so it is asked for more often than other work.
        let often = min(look, keyLook)
        try await wait(for: job, look: often, most: often * 8, until: { status in
            // The PS5 waits longer than one would think. In a long queue that is worth a try.
            started.addingTimeInterval(patience * ((status.place ?? 0) >= 50 ? 2 : (status.place ?? 0) >= 25 ? 1.5 : 1))
        }, news: { step in
            switch step {
            case .waiting(let place?, let count): await news("Place \(place)\(count.map { " of \($0)" } ?? "") in the queue")
            case .working: await news("A PS5 is working out the session keys")
            case .said(let line): await news(line)
            case .again(let seconds): await news("The connection broke. Trying again in \(seconds) s")
            case .waiting, .arriving: break
            }
        })
        struct Reply: Decodable {
            let key1: String
            let key2: String
            let nonce1: String
            let nonce2: String
        }
        let answer = try await patiently(until: Date().addingTimeInterval(60), { _ in }) { [self] in try await ask(self.request("api/v1/jobs/\(job.job_id)/result", job: job), patience: 30) }
        let reply = try read(Reply.self, from: answer), parts = [reply.key1, reply.key2, reply.nonce1, reply.nonce2].map { Data(hexText: $0) ?? Data() }
        guard parts.map(\.count) == [16, 16, 4, 4] else { throw GarlicError.told("GarlicSaves sent session keys this app does not understand.") }
        return try LinkKeys(callerKey: parts[0], callerNonce: parts[2], listenerKey: parts[1], listenerNonce: parts[3])
    }

    /// Throws when a request for session keys would only be turned away. Better to know before the PS5 is asked.
    public func checkSessionKeys() async throws {
        if let left = await rests.left(.jobs) { throw GarlicError.slowDown(left) }
        if let left = await rests.left(.keys) { throw GarlicError.told("The last request for session keys was not confirmed. Wait \(Int(left.rounded(.up))) seconds, then try again.") }
    }
}
