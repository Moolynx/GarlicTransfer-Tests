import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GarlicCore

/// GarlicSaves, as far as this app knows it. It answers inside this process, so no test ever reaches the real one.
final class FakeGarlic: URLProtocol {
    struct Reply {
        var status = 200
        var body = Data()
        var headers: [String: String] = [:]
        /// The connection breaks instead.
        var broken = false
        /// Never answers.
        var silent = false

        static func json(_ text: String, _ status: Int = 200, _ headers: [String: String] = [:]) -> Reply { Reply(status: status, body: Data(text.utf8), headers: headers) }
        static let cut = Reply(broken: true)
        static let nothing = Reply(silent: true)
    }

    private static let lock = NSLock()
    private static var script: (@Sendable (URLRequest, Data, Int) -> Reply)?
    private static var seen: [(request: URLRequest, body: Data)] = []

    static var requests: [(request: URLRequest, body: Data)] { lock.withLock { seen } }
    static func count(_ path: String) -> Int { requests.filter { $0.request.url!.path == path }.count }

    /// - Parameter answer: gets the request, its body, and how often this address was asked before.
    static func client(_ signIn: SignIn? = SignIn(key: "the-key", installation: "the-installation", name: "me"), rests: Rests = Rests(), _ answer: @escaping @Sendable (URLRequest, Data, Int) -> Reply) -> GarlicSaves {
        lock.withLock {
            script = answer
            seen = []
        }
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [FakeGarlic.self]
        let client = GarlicSaves(signIn: signIn, address: URL(string: "https://garlic.test")!, settings: settings, rests: rests)
        client.pause = 0.01
        client.look = 0.01
        return client
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var room = [UInt8](repeating: 0, count: 65_536)
            while case let count = stream.read(&room, maxLength: room.count), count > 0 { body += room.prefix(count) }
        }
        let request = request, sent = body
        let reply = Self.lock.withLock { () -> Reply in
            let before = Self.seen.filter { $0.request.url == request.url }.count
            Self.seen.append((request, sent))
            return Self.script!(request, sent, before)
        }
        if reply.silent { return }
        if reply.broken { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class Notes<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Value] = []
    func add(_ item: Value) { lock.withLock { items.append(item) } }
    var all: [Value] { lock.withLock { items } }
}

final class GarlicSavesTests: FolderCase {
    private let job = Job(job_id: "job_1", job_token: "token-1")

    private func expect(_ wanted: GarlicError, file: StaticString = #filePath, line: UInt = #line, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("should fail", file: file, line: line)
        } catch { XCTAssertEqual(error as? GarlicError, wanted, "\(error)", file: file, line: line) }
    }

    // MARK: Signing in

    func testSignsInWithACode() async throws {
        let garlic = FakeGarlic.client(nil) { request, body, before in
            if request.url!.path.hasSuffix("/code") { return .json(#"{"device_code":"dev","user_code":"AB-CD","verification_uri":"https://garlic.test/device","expires_in":600,"interval":1}"#) }
            XCTAssertEqual(try? JSONSerialization.jsonObject(with: body) as? [String: String], ["device_code": "dev"])
            return before == 0 ? .json(#"{"status":"authorization_pending"}"#, 202) : .json(#"{"status":"authorized","worker_key":"k","installation_id":"i","username":"me"}"#)
        }
        let code = try await garlic.signInCode()
        XCTAssertEqual(code.code, "AB-CD")
        XCTAssertEqual(code.page.absoluteString, "https://garlic.test/device")
        XCTAssertEqual(code.every, 3, "never more often than every three seconds")
        let quick = SignInCode(code: code.code, page: code.page, device: "dev", every: 0.02, ends: Date().addingTimeInterval(5))
        let signIn = try await garlic.signIn(with: quick)
        XCTAssertEqual(signIn, SignIn(key: "k", installation: "i", name: "me"))
        XCTAssertNil(FakeGarlic.requests[0].request.value(forHTTPHeaderField: "X-Worker-Key"))
    }

    /// The person is on the website while the app waits, so iPadOS may cut its connections.
    func testSigningInSurvivesAPause() async throws {
        let garlic = FakeGarlic.client(nil) { _, _, before in
            switch before {
            case 0: return .cut
            case 1: return .json("<html>busy</html>", 502)
            case 2: return .json(#"{"status":"authorization_pending"}"#)
            default: return .json(#"{"status":"authorized","worker_key":"k","installation_id":"i"}"#)
            }
        }
        let signIn = try await garlic.signIn(with: SignInCode(code: "A", page: GarlicSaves.home, device: "d", every: 0.01, ends: Date().addingTimeInterval(20)))
        XCTAssertEqual(signIn.key, "k")
        XCTAssertTrue(GarlicSaves.isPassing(NSError(domain: NSPOSIXErrorDomain, code: Int(ECONNABORTED))))
        XCTAssertFalse(GarlicSaves.isPassing(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))))
    }

    func testRefusedAndOldCodes() async throws {
        let code = SignInCode(code: "A", page: GarlicSaves.home, device: "d", every: 0.01, ends: Date().addingTimeInterval(5))
        for (status, part) in [(403, "declined the sign-in"), (404, "no longer valid"), (410, "no longer valid")] {
            let garlic = FakeGarlic.client(nil) { _, _, _ in .json("{}", status) }
            do { _ = try await garlic.signIn(with: code); XCTFail("refused") } catch { XCTAssertTrue(error.localizedDescription.contains(part)) }
        }
        let late = SignInCode(code: "A", page: GarlicSaves.home, device: "d", every: 0.01, ends: Date().addingTimeInterval(0.1))
        let garlic = FakeGarlic.client(nil) { _, _, _ in .json("{}", 202) }
        do { _ = try await garlic.signIn(with: late); XCTFail("over") } catch { XCTAssertTrue(error.localizedDescription.contains("no longer valid")) }
        // A page that is not GarlicSaves must never open.
        let other = FakeGarlic.client(nil) { _, _, _ in .json(#"{"device_code":"dev","user_code":"X","verification_uri":"https://garlic.test.evil.com/device"}"#) }
        do { _ = try await other.signInCode(); XCTFail("wrong page") } catch { XCTAssertTrue(error.localizedDescription.contains("does not trust")) }
    }

    func testTooManyCodesAreNotAskedForAgain() async {
        let rests = Rests(), garlic = FakeGarlic.client(nil, rests: rests) { _, _, _ in .json("{}", 429, ["Retry-After": "1800"]) }
        for _ in 0..<3 { do { _ = try await garlic.signInCode(); XCTFail("no more") } catch { XCTAssertTrue(error.localizedDescription.contains("Too many codes")) } }
        XCTAssertEqual(FakeGarlic.requests.count, 1)
        let left = await rests.left(.codes)
        XCTAssertEqual(left ?? 0, 1800, accuracy: 5)
    }

    func testAccounts() async throws {
        let garlic = FakeGarlic.client { _, _, _ in .json(#"{"username":"me","supporter":true,"supporter_until":"2030-01-01T00:00:00.5Z","auto_renew":true,"extra":1}"#) }
        let account = try await garlic.account()
        XCTAssertEqual(account.name, "me")
        XCTAssertEqual(account.renews, true)
        XCTAssertTrue(account.hasPriority(at: Date(timeIntervalSince1970: 1_800_000_000)))
        XCTAssertFalse(account.hasPriority(at: Date(timeIntervalSince1970: 1_900_000_000)))
        XCTAssertTrue(GarlicAccount(name: "a", isSupporter: true).hasPriority())
        XCTAssertFalse(GarlicAccount(name: "a", isSupporter: false).hasPriority())
        let request = FakeGarlic.requests[0].request
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Worker-Key"), "the-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Installation-Id"), "the-installation")
        let out = FakeGarlic.client { _, _, _ in .json(#"{"error":"revoked key the-key"}"#, 401) }
        do { _ = try await out.account(); XCTFail("signed out") } catch {
            XCTAssertTrue(GarlicSaves.isSignedOut(error))
            XCTAssertFalse(error.localizedDescription.contains("the-key"), "the key must not get into a message")
        }
    }

    func testPlans() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000), day = 86_400.0
        func account(_ kind: String, _ days: Double, _ more: String = "") async throws -> GarlicAccount {
            let end = ISO8601DateFormatter().string(from: now.addingTimeInterval(days * day))
            return try await FakeGarlic.client { _, _, _ in .json("{\"username\":\"me\",\"supporter\":\(days > 0),\"subscription_type\":\"\(kind)\",\"supporter_until\":\"\(end)\"\(more)}") }.account()
        }
        let long = try await account("supporter", 27.2)
        XCTAssertEqual([long.plan, .other], [.supporter, .other])
        XCTAssertEqual(long.daysLeft(at: now), 28)
        XCTAssertEqual(long.renews, false, "it is paid once")
        XCTAssertFalse(long.endsSoon(at: now))
        let short = try await account("one-time", 7)
        XCTAssertEqual(short.plan, .thirtyDays)
        XCTAssertTrue(short.endsSoon(at: now))
        let monthly = try await account("monthly", 3, #","auto_renew":true"#), silent = try await account("monthly", 3)
        XCTAssertEqual(monthly.daysLeft(at: now), 3)
        XCTAssertFalse(monthly.endsSoon(at: now), "it goes on without anybody doing something")
        XCTAssertNil(silent.renews)
        XCTAssertTrue(silent.endsSoon(at: now))
        let over = try await account("supporter", -2)
        XCTAssertTrue(over.hadPriority(at: now))
        XCTAssertNil(over.daysLeft(at: now))
        XCTAssertFalse(GarlicAccount(name: "a", isSupporter: false).hadPriority(at: now))
        let pack = try await account("50 jobs", 90, #","limits":{"single_use_job_limit":50,"single_use_jobs_used":50,"single_use_jobs_remaining":0}"#)
        XCTAssertEqual(pack.plan, .jobs)
        XCTAssertFalse(pack.hasPriority(at: now))
        XCTAssertTrue(pack.hadPriority(at: now))
        let old = try await account("monthly", 20, #","limits":{"single_use_job_limit":50,"single_use_jobs_used":50,"single_use_jobs_remaining":0}"#)
        XCTAssertTrue(old.hasPriority(at: now), "old numbers do not end a plan that runs by the day")
        XCTAssertEqual(["Supporter 120 days", "annual", "day-pass", "20_jobs", "gold"].map(PriorityPlan.init), [.fourMonths, .year, .day, .jobs, .other])
    }

    // MARK: Sending

    private func small(_ size: Int = 5000) throws -> URL {
        try MadeUp.image(size).write(to: place("sdimg_a"))
        return place("sdimg_a")
    }

    func testSendsASmallSaveInOneForm() async throws {
        let garlic = FakeGarlic.client { _, _, _ in .json(#"{"job_id":"job_1","job_token":"token-1"}"#, 201) }
        let sent = try await garlic.send(small(), for: .decrypt, account: "")
        XCTAssertEqual(sent, job)
        let (request, body) = FakeGarlic.requests[0]
        XCTAssertEqual(request.url!.path, "/api/v1/jobs")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type")!.hasPrefix("multipart/form-data; boundary=GarlicTransfer-"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["sdimg_a"], "the form is gone")
        // Not every system shows a test what comes from a file. The form has a test of its own below.
        let text = String(decoding: body, as: UTF8.self)
        for part in ["decrypt", "ps5", "include_sce_sys"] where !body.isEmpty { XCTAssertTrue(text.contains(part)) }
        _ = try await garlic.send(small(), for: .encrypt, account: "0123456789ABCDEF")
        do { _ = try await garlic.send(small(), for: .resign, account: "1"); XCTFail("no account") } catch {}
        XCTAssertEqual(FakeGarlic.requests.count, 2)
    }

    func testTheFormIsWhatABrowserWouldSend() throws {
        var form = Form()
        form.add("operation", "encrypt")
        form.add("account_id", "0123456789abcdef")
        try form.write(with: small(), to: place("form"))
        let body = try Data(contentsOf: place("form")), line = form.type.replacingOccurrences(of: "multipart/form-data; boundary=", with: "")
        let before = "--\(line)\r\nContent-Disposition: form-data; name=\"operation\"\r\n\r\nencrypt\r\n--\(line)\r\nContent-Disposition: form-data; name=\"account_id\"\r\n\r\n0123456789abcdef\r\n"
        let head = before + "--\(line)\r\nContent-Disposition: form-data; name=\"files\"; filename=\"sdimg_a\"\r\nContent-Type: application/octet-stream\r\n\r\n"
        XCTAssertEqual(body, Data(head.utf8) + MadeUp.image(5000) + Data("\r\n--\(line)--\r\n".utf8))
        XCTAssertEqual(form.data, Data((before + "--\(line)--\r\n").utf8))
    }

    func testSendsALargeSaveInPieces() async throws {
        let file = try small(PieceUpload.piece * 2 + 5), id = "550e8400-e29b-41d4-a716-446655440000"
        let garlic = FakeGarlic.client { request, _, _ in
            let path = request.url!.path
            if path.hasSuffix("/init") { return .json(#"{"upload_id":"\#(id)"}"#) }
            if path.contains("/chunk/") { return .json(#"{"ok":true,"index":\#(request.url!.lastPathComponent)}"#) }
            if path.hasSuffix("/complete") { return .json(#"{"ok":true,"upload_id":"\#(id)"}"#) }
            return .json(#"{"job_id":"job_1"}"#)
        }
        let sent = try await garlic.send(file, for: .decrypt, account: "")
        XCTAssertEqual(sent, Job(job_id: "job_1", job_token: nil))
        XCTAssertEqual(FakeGarlic.requests.count, 6)
        XCTAssertTrue(String(decoding: FakeGarlic.requests[5].body, as: UTF8.self).contains("name=\"upload_ids\"\r\n\r\n[\"\(id)\"]\r\n"))
        XCTAssertEqual(FakeGarlic.requests[1...3].reduce(0) { $0 + $1.body.count }, PieceUpload.piece * 2 + 5)
    }

    func testWhatGoesWrongBeforeAJobExists() async throws {
        let file = try small(PieceUpload.piece + 5)
        var garlic = FakeGarlic.client { _, _, _ in .json(#"{"error":"File too large: max is 64MB"}"#, 413) }
        await expect(.turnedAway(413, "File too large: max is 64MB")) { _ = try await garlic.send(file, for: .decrypt, account: "") }
        garlic = FakeGarlic.client { _, _, _ in .cut }
        do { _ = try await garlic.send(file, for: .decrypt, account: ""); XCTFail("cut") } catch { guard case .notSent? = error as? GarlicError else { return XCTFail("\(error)") } }
        garlic = FakeGarlic.client { _, _, _ in .json(#"{"error":"who are you"}"#, 401) }
        await expect(.answered(401, "who are you")) { _ = try await garlic.send(file, for: .decrypt, account: "") }
        XCTAssertEqual(FakeGarlic.count("/api/v1/jobs"), 0)
    }

    func testAJobIsNeverStartedTwice() async throws {
        let file = try small()
        for reply in [FakeGarlic.Reply.cut, .json("bad gateway", 502), .json("{}", 408), .json("{}", 200), .json(#"{"job_id":"../etc"}"#)] {
            let garlic = FakeGarlic.client { _, _, _ in reply }
            do { _ = try await garlic.send(file, for: .decrypt, account: ""); XCTFail("unclear") } catch { guard case .unclear? = error as? GarlicError else { return XCTFail("\(error)") } }
            XCTAssertEqual(FakeGarlic.requests.count, 1)
        }
    }

    func testRestsWhenAsked() async throws {
        let file = try small(), rests = Rests(), garlic = FakeGarlic.client(rests: rests) { _, _, _ in .json("{}", 429, ["Retry-After": "90"]) }
        await expect(.slowDown(90)) { _ = try await garlic.send(file, for: .decrypt, account: "") }
        do { _ = try await garlic.send(file, for: .decrypt, account: ""); XCTFail("resting") } catch { guard case .slowDown(let left)? = error as? GarlicError else { return XCTFail() }; XCTAssertEqual(left, 90, accuracy: 5) }
        XCTAssertEqual(FakeGarlic.requests.count, 1)
        do { try await garlic.checkSessionKeys(); XCTFail("resting") } catch {}
        // The free saves of a day are something else. Waiting a minute would not help.
        let daily = FakeGarlic.client { _, _, _ in .json(#"{"error":"Daily limit of 50 jobs reached"}"#, 429) }
        await expect(.answered(429, "Daily limit of 50 jobs reached")) { _ = try await daily.send(file, for: .decrypt, account: "") }
        await expect(.answered(429, "Daily limit of 50 jobs reached")) { _ = try await daily.send(file, for: .decrypt, account: "") }
    }

    // MARK: Following

    func testFollowsAJobToItsResult() async throws {
        let result = try Data(contentsOf: zip([("sdimg_a", MadeUp.image())])), news = Notes<JobNews>()
        let garlic = FakeGarlic.client { request, _, before in
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Job-Token"), "token-1")
            if request.url!.path.hasSuffix("/result") { return before == 0 ? .json("busy", 503) : .init(body: result) }
            switch before {
            case 0: return .json(#"{"status":"queued","queue_position":3,"queue_total":9,"logs":[]}"#)
            case 1: return .cut
            case 2, 3: return .json(#"{"status":"queued","queue_position":2,"queue_total":9}"#)
            case 4: return .json(#"{"status":"running","queue_position":0,"queue_total":0,"logs":[{"msg":"mounting"},{"other":1}]}"#)
            default: return .json(#"{"status":"done","logs":[{"msg":"mounting"},{"other":1},{"msg":"finished"}]}"#)
            }
        }
        try await garlic.follow(job, to: place("r.zip")) { news.add($0) }
        XCTAssertEqual(try Data(contentsOf: place("r.zip")), result)
        let steps = news.all.filter { if case .again = $0 { return false }; if case .arriving = $0 { return false }; return true }
        XCTAssertEqual(steps, [.waiting(place: 3, of: 9), .waiting(place: 2, of: 9), .said("mounting"), .working, .said("finished")])
        XCTAssertEqual(news.all.filter { if case .again = $0 { return true }; return false }.count, 2)
    }

    func testFailedAndForgottenJobs() async throws {
        var garlic = FakeGarlic.client { _, _, _ in .json(#"{"status":"failed","error":"cannot mount job_1 with the-key"}"#) }
        await expect(.failed("cannot mount [hidden] with [hidden]")) { try await garlic.follow(self.job, to: self.place("r")) { _ in } }
        garlic = FakeGarlic.client { _, _, _ in .json(#"{"error":"no such job"}"#, 404) }
        await expect(.answered(404, "no such job")) { try await garlic.follow(self.job, to: self.place("r")) { _ in } }
        XCTAssertEqual(FakeGarlic.requests.count, 1)
        garlic = FakeGarlic.client { _, _, _ in .cut }
        do { try await garlic.follow(job, to: place("r")) { _ in }; XCTFail("cut") } catch is URLError {}
        XCTAssertEqual(FakeGarlic.requests.count, 8, "a few times, but not for ever")
        garlic = FakeGarlic.client { request, _, _ in request.url!.path.hasSuffix("/result") ? .json("<html>sorry</html>") : .json(#"{"status":"done"}"#) }
        do { try await garlic.follow(job, to: place("r")) { _ in }; XCTFail("no save") } catch { XCTAssertTrue(error.localizedDescription.contains("not a save")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: place("r").path))
    }

    func testStoppingEndsTheWait() async throws {
        let garlic = FakeGarlic.client { _, _, _ in .json(#"{"status":"queued"}"#) }, started = Date(), job = job, place = place("r")
        let work = Task { try await garlic.follow(job, to: place) { _ in } }
        try await Task.sleep(nanoseconds: 100_000_000)
        work.cancel()
        do { try await work.value; XCTFail("stopped") } catch is CancellationError {} catch let error as URLError { XCTAssertEqual(error.code, .cancelled) }
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    func testLargeSavesGetMoreTime() {
        XCTAssertEqual(GarlicSaves.patience(for: 0), 3600)
        XCTAssertEqual(GarlicSaves.patience(for: 1 << 30), 5 * 3600)
    }

    // MARK: Session keys

    private static let keys = #"{"key1":"000102030405060708090a0b0c0d0e0f","key2":"101112131415161718191a1b1c1d1e1f","nonce1":"a0a1a2a3","nonce2":"b0b1b2b3"}"#

    func testGetsSessionKeys() async throws {
        let news = Notes<String>(), garlic = FakeGarlic.client { request, body, before in
            if request.httpMethod == "POST" {
                let text = String(decoding: body, as: UTF8.self)
                XCTAssertTrue(text.contains("name=\"operation\"\r\n\r\nppr_derive\r\n"))
                XCTAssertTrue(text.contains("name=\"client_value\"\r\n\r\n" + String(repeating: "01", count: 16)))
                XCTAssertTrue(text.contains("name=\"server_value\"\r\n\r\n" + String(repeating: "02", count: 16)))
                return .json(#"{"job_id":"j"}"#)
            }
            if request.url!.path.hasSuffix("/result") { return .json(Self.keys) }
            return before == 0 ? .json(#"{"status":"queued","queue_position":1,"queue_total":4}"#) : .json(#"{"status":"done"}"#)
        }
        let made = try await garlic.sessionKeys(caller: Data(repeating: 1, count: 16), listener: Data(repeating: 2, count: 16)) { news.add($0) }
        XCTAssertEqual(made.callerKey.hexText, "000102030405060708090a0b0c0d0e0f")
        XCTAssertEqual(made.listenerKey.hexText, "101112131415161718191a1b1c1d1e1f")
        XCTAssertEqual(made.callerNonce.hexText, "a0a1a2a3")
        XCTAssertEqual(made.listenerNonce.hexText, "b0b1b2b3")
        XCTAssertTrue(news.all.contains("Place 1 of 4 in the queue"))
    }

    func testUsedUpKeysAreNotAskedForAgain() async throws {
        let words = "Free PPR limit of 15 derivations per 12 hours reached. Try again when earlier derivations expire."
        let rests = Rests(), garlic = FakeGarlic.client(rests: rests) { _, _, _ in .json("{\"error\":\"\(words)\"}", 429, ["Retry-After": "9000"]) }, key = Data(count: 16)
        await expect(.answered(429, words)) { _ = try await garlic.sessionKeys(caller: key, listener: key) { _ in } }
        XCTAssertEqual(FakeGarlic.requests.count, 1)
        let jobs = await rests.left(.jobs)
        XCTAssertNil(jobs, "saves have nothing to do with it")
        let problem = PlainProblem.transfer(GarlicError.answered(429, words))
        XCTAssertEqual(problem.title, "The free transfer keys are used up")
        XCTAssertTrue(problem.advice.hasPrefix("Free accounts get 15 of them in 12 hours."))
        XCTAssertTrue(problem.priorityHelps)
        for other in ["Free PPR derivations are temporarily disabled.", "The free pairing allowance on this network has been used. Keep your existing account and try again later."] {
            XCTAssertTrue(PlainProblem.transfer(GarlicError.answered(429, other)).priorityHelps, other)
        }
        XCTAssertFalse(PlainProblem.transfer(GarlicError.answered(429, "Priority accounts are limited to 15 jobs per minute.")).priorityHelps)
    }

    func testLostRequestsForKeysMakeTheNextOneWait() async throws {
        let rests = Rests(), garlic = FakeGarlic.client(rests: rests) { _, _, _ in .cut }, key = Data(count: 16)
        do { _ = try await garlic.sessionKeys(caller: key, listener: key) { _ in }; XCTFail("cut") } catch { guard case .unclear? = error as? GarlicError else { return XCTFail("\(error)") } }
        do { _ = try await garlic.sessionKeys(caller: key, listener: key) { _ in }; XCTFail("waits") } catch { XCTAssertTrue(error.localizedDescription.contains("was not confirmed")) }
        XCTAssertEqual(FakeGarlic.requests.count, 1)
        // Saves may still go.
        let jobs = await rests.left(.jobs)
        XCTAssertNil(jobs)
    }

    func testKeysThatComeTooLate() async throws {
        let garlic = FakeGarlic.client { request, _, _ in request.httpMethod == "POST" ? .json(#"{"job_id":"j"}"#) : .json(#"{"status":"queued","queue_position":2}"#) }, key = Data(count: 16)
        await expect(.tooLate) { _ = try await garlic.sessionKeys(caller: key, listener: key, patience: 0.2) { _ in } }
        let odd = FakeGarlic.client { request, _, _ in
            request.httpMethod == "POST" ? .json(#"{"job_id":"j"}"#) : request.url!.path.hasSuffix("/result") ? .json(#"{"key1":"00","key2":"00","nonce1":"","nonce2":""}"#) : .json(#"{"status":"done"}"#)
        }
        do { _ = try await odd.sessionKeys(caller: key, listener: key) { _ in }; XCTFail("odd") } catch { XCTAssertTrue(error.localizedDescription.contains("does not understand")) }
    }

    func testAnswersThatNeverCome() async {
        let garlic = FakeGarlic.client { _, _, _ in .nothing }
        await expect(.tooLate) { _ = try await garlic.numbers(patience: 0.2) }
    }

    // MARK: Small things

    func testRests() async {
        XCTAssertEqual(Rests.seconds("120"), 120)
        XCTAssertEqual(Rests.seconds("0"), 1)
        XCTAssertNil(Rests.seconds("soon"))
        XCTAssertEqual(Rests.seconds("Thu, 01 Jan 1970 00:01:00 GMT", now: Date(timeIntervalSince1970: 0)), 60)
        let saved = UserDefaults(suiteName: "rests-" + UUID().uuidString)!, rests = Rests(saved)
        await rests.rest(.jobs, for: 50)
        await rests.rest(.jobs, for: 10)
        let later = await Rests(saved).left(.jobs), other = await rests.left(.keys)
        XCTAssertEqual(later ?? 0, 50, accuracy: 2, "the longer one counts, also after a new start")
        XCTAssertNil(other)
    }

    func testServerWords() {
        XCTAssertEqual(ServerWords.reason(Data(#"{"error":"no"}"#.utf8)), "no")
        XCTAssertEqual(ServerWords.reason(Data(#"{"error":{"message":"deep"}}"#.utf8)), "deep")
        XCTAssertEqual(ServerWords.reason(Data("<html><style>x{}</style><h1>502 Bad  Gateway</h1></html>".utf8)), "502 Bad Gateway")
        XCTAssertNil(ServerWords.reason(Data()))
    }
}

final class GarlicQueueTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func numbers(_ more: String = "", at date: Double = 1_800_000_000) throws -> GarlicNumbers { try GarlicNumbers(Data("{\"queued\":120,\"workers_online\":\"40\",\"timestamp\":\(date)\(more)}".utf8)) }

    func testReadsWhateverIsThere() throws {
        let all = try numbers(#","free_queued":10,"priority_running":3,"users_per_day":4.5,"stats":{"done":"90","failed":10,"total":120,"spm":2},"ppr_submissions_per_min":7,"op_stats":[{"operation":"decrypt","done":"5","failed":"1","total":"6"},{"operation":"decrypt","done":1,"failed":0,"total":1},{"operation":"bad","done":9,"failed":9,"total":3}]"#)
        XCTAssertEqual(all.waiting, 120)
        XCTAssertEqual(all.workers, 40)
        XCTAssertEqual(all.freeWaiting, 10)
        XCTAssertEqual(all.all?.success, 0.9)
        XCTAssertEqual(all.keysPerMinute, 7)
        XCTAssertEqual(all.kinds.map(\.name), ["decrypt"])
        XCTAssertNil(all.users)
        for bad in ["", "[]", "{}", #"{"queued":-1,"workers_online":3}"#, #"{"queued":1}"#] { XCTAssertThrowsError(try GarlicNumbers(Data(bad.utf8))) }
    }

    func testTheFreeQueue() throws {
        XCTAssertEqual(GarlicQueue.free(try numbers(#","free_queued":499"#), at: now), .open)
        XCTAssertEqual(GarlicQueue.free(try numbers(#","free_queued":500"#), at: now), .full)
        XCTAssertEqual(GarlicQueue.free(try numbers(#","free_queued":500,"free_queue_closed":false"#), at: now), .open, "the server knows better")
        XCTAssertEqual(GarlicQueue.free(try numbers(#","free_queued":0,"free_queue_closed":true"#), at: now), .closed)
        XCTAssertEqual(GarlicQueue.free(try numbers(#","free_queued":0,"free_queue_closed":true,"free_queue_reopen_in":60"#), at: now), .full)
        XCTAssertNil(GarlicQueue.free(try numbers(), at: now))
        XCTAssertNil(GarlicQueue.free(try numbers(#","free_queued":500"#), at: now.addingTimeInterval(61)), "old numbers stop nobody")
        XCTAssertNil(GarlicQueue.obstacle(try numbers(#","free_queued":500"#), priority: true, at: now))
        XCTAssertEqual(GarlicQueue.obstacle(try numbers(#","free_queued":500"#), priority: false, at: now), GarlicQueue.fullText)
        XCTAssertNil(GarlicQueue.keyObstacle(try numbers(#","free_queued":500"#), priority: false, at: now), "keys do not wait behind saves")
        XCTAssertEqual(GarlicQueue.keyObstacle(try numbers(#","free_queued":0,"free_queue_closed":true"#), priority: false, at: now), GarlicQueue.closedText)
        XCTAssertNil(GarlicQueue.keyObstacle(try numbers(#","free_queued":0,"free_queue_closed":true"#), priority: true, at: now))
        XCTAssertNil(GarlicQueue.obstacle(nil, priority: false))
    }

    func testWhetherKeysWouldComeInTime() throws {
        func load(_ waiting: Int, _ workers: Int = 9, priority: Bool = false) throws -> GarlicQueue.Load? {
            GarlicQueue.load(try GarlicNumbers(Data("{\"queued\":\(waiting),\"workers_online\":\(workers),\"timestamp\":1800000000}".utf8)), priority: priority, at: now)
        }
        XCTAssertEqual(try load(99), .fine)
        XCTAssertEqual(try load(100), .busy)
        XCTAssertEqual(try load(300), .tooMuch)
        XCTAssertEqual(try load(300, priority: true), .fine)
        XCTAssertEqual(GarlicQueue.load(try GarlicNumbers(Data(#"{"queued":520,"free_queued":500,"workers_online":9,"timestamp":1800000000}"#.utf8)), priority: false, at: now), .busy, "free saves have a queue of their own")
        XCTAssertEqual(try load(0, 0, priority: true), .nobody)
        XCTAssertTrue(GarlicQueue.isCrowded(try numbers(), before: false))
        let calm = try GarlicNumbers(Data(#"{"queued":30,"workers_online":100}"#.utf8))
        XCTAssertFalse(GarlicQueue.isCrowded(calm, before: false))
        XCTAssertTrue(GarlicQueue.isCrowded(calm, before: true))
    }

    func testWhatTheServerSays() {
        for text in ["Daily limit reached", "You have used your 50 jobs per day", "limit for today", "quota exceeded: 50 jobs / 24 hours"] { XCTAssertTrue(GarlicQueue.isDailyLimit(text), text) }
        for text in ["The free queue is suspended until further notice", "Free jobs are currently paused", "Priority members only"] { XCTAssertTrue(GarlicQueue.isClosed(text), text) }
        for text in ["File too large, max is 64MB", "Too many requests", ""] {
            XCTAssertFalse(GarlicQueue.isDailyLimit(text), text)
            XCTAssertFalse(GarlicQueue.isClosed(text), text)
        }
        XCTAssertEqual(PlainProblem.explain(GarlicError.answered(429, "Daily limit of 50 jobs reached")).title, "You have reached a limit at GarlicSaves")
        XCTAssertEqual(PlainProblem.explain(GarlicError.told(GarlicQueue.fullText)).title, "The free queue is full")
        XCTAssertEqual(PlainProblem.transfer(GarlicError.told(GarlicQueue.fullText)).title, "The free queue is full")
        XCTAssertEqual(PlainProblem.transfer(GarlicError.tooLate).title, "GarlicSaves was too slow")
    }

    func testRemembersPriority() {
        let until = now.addingTimeInterval(1000), answer = GarlicAccount(name: "me", isSupporter: true, supporterUntil: until)
        let kept = RememberedPriority(answer, account: "a", now: now)
        XCTAssertEqual(kept?.active(for: "a", at: now), true)
        XCTAssertEqual(kept?.active(for: "b", at: now), false)
        XCTAssertEqual(kept?.active(for: "a", at: until.addingTimeInterval(1)), false)
        XCTAssertNil(RememberedPriority(GarlicAccount(name: "me", isSupporter: false), account: "a", now: now))
    }
}
