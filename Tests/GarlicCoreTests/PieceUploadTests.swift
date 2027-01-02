import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GarlicCore

/// GarlicSaves as far as an upload in pieces needs it.
private final class FakeUploadServer: @unchecked Sendable {
    private let lock = NSLock()
    private var arrived: [Int: Data] = [:], log: [String] = [], busy = 0, mostBusy = 0, started = 0
    /// What to answer instead of taking the piece.
    var trouble: (@Sendable (_ path: String, _ time: Int) -> Int?)?
    static let ids = ["550e8400-e29b-41d4-a716-446655440000", "550e8400-e29b-41d4-a716-446655440001"]

    private func with<T>(_ work: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return work() }
    var paths: [String] { with { log } }
    var highest: Int { with { mostBusy } }
    var whole: Data { with { arrived.sorted { $0.key < $1.key }.reduce(into: Data()) { $0.append($1.value) } } }
    func count(_ end: String) -> Int { paths.filter { $0.hasSuffix(end) }.count }

    @Sendable func answer(_ request: URLRequest, _ sent: TransferProgress) async throws -> GarlicSaves.Answer {
        let path = request.url!.path, body = request.httpBody ?? Data()
        let time = with { () -> Int in
            log.append(path)
            busy += 1
            mostBusy = max(mostBusy, busy)
            return log.filter { $0 == path }.count
        }
        defer { with { busy -= 1 } }
        try await Task.sleep(nanoseconds: 20_000_000)
        func reply(_ status: Int, _ text: String) -> GarlicSaves.Answer {
            GarlicSaves.Answer(status: status, body: Data(text.utf8), http: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: status == 429 ? ["Retry-After": "0"] : nil)!)
        }
        if let status = trouble?(path, time) {
            if status == 0 { throw URLError(.networkConnectionLost) }
            return reply(status, "no")
        }
        if path.hasSuffix("/init") {
            let id = with { () -> String in arrived = [:]; started += 1; return Self.ids[started - 1] }
            return reply(200, "{\"upload_id\":\"\(id)\"}")
        }
        if path.hasSuffix("/complete") { return reply(200, "{\"ok\":true,\"upload_id\":\"\(request.url!.pathComponents[3])\"}") }
        let index = Int(request.url!.lastPathComponent)!
        await sent(Int64(body.count), Int64(body.count))
        with { arrived[index] = body }
        return reply(200, "{\"ok\":true,\"index\":\(index)}")
    }
}

final class PieceUploadTests: XCTestCase {
    private let content = Data((0..<1050).map { UInt8($0 % 251) })
    private var folder = URL(fileURLWithPath: "/")
    private var file: URL { folder.appendingPathComponent("save.zip") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try content.write(to: file)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func upload(_ server: FakeUploadServer, progress: @escaping TransferProgress = { _, _ in }) -> PieceUpload {
        var upload = PieceUpload(ask: server.answer, accept: { if !$0.isGood { throw GarlicError.answered($0.status, "no") } },
                                 request: { var r = URLRequest(url: URL(string: "https://example.com/\($0)")!); r.httpMethod = "POST"; return r },
                                 report: { _ in }, progress: progress)
        upload.pieceSize = 100
        upload.rest = 0.01
        return upload
    }
    private var hasNotes: Bool { FileManager.default.fileExists(atPath: PieceUpload.notes(for: file).path) }

    func testSendsSeveralPiecesAtATime() async throws {
        let server = FakeUploadServer(), seen = Amounts()
        let id = try await upload(server) { done, total in seen.add(done); XCTAssertEqual(total, 1050) }.send(file, size: 1050)
        XCTAssertEqual(id, FakeUploadServer.ids[0])
        XCTAssertEqual(server.whole, content)
        XCTAssertEqual(server.highest, 3)
        XCTAssertEqual(server.paths.count, 13)
        XCTAssertEqual(server.paths.last, "/api/upload/\(id)/complete")
        // Three pieces report at the same time, so one amount can overtake another by a
        // moment. The app never lets its bar go back, see TransferCounter and WorkProgressStore.
        XCTAssertEqual(seen.all.max(), 1050)
        XCTAssertFalse(hasNotes)
    }

    func testGoesOnePieceAtATimeWhenTheServerIsBusy() async throws {
        let server = FakeUploadServer()
        server.trouble = { path, time in path.hasSuffix("/chunk/0") && time == 1 ? 503 : path.hasSuffix("/chunk/1") && time == 1 ? 429 : nil }
        _ = try await upload(server).send(file, size: 1050)
        XCTAssertEqual(server.whole, content)
        XCTAssertEqual(server.count("/chunk/0"), 2)
        XCTAssertEqual(server.count("/chunk/1"), 2)
        // Everything after the first three went alone, so it arrived in order.
        let rest = server.paths.compactMap { $0.contains("/chunk/") ? Int($0.split(separator: "/").last!) : nil }.filter { $0 > 2 }
        XCTAssertEqual(rest, rest.sorted())
    }

    func testSaysWhichPieceWentAgainAndWhy() async throws {
        let server = FakeUploadServer(), heard = HeardWork()
        server.trouble = { path, time in path.hasSuffix("/chunk/4") && time < 3 ? 503 : nil }
        var one = upload(server)
        one.tell = { await heard.add($0) }
        _ = try await one.send(file, size: 1050)
        let news = await heard.all
        XCTAssertEqual(news.filter { if case .again = $0 { return true }; return false }, [.again(part: 5, tries: 1, because: "GarlicSaves answered 503"), .again(part: 5, tries: 2, because: "GarlicSaves answered 503")])
        XCTAssertEqual(news.first, .parts(0, of: 11))
        XCTAssertEqual(news.last, .parts(11, of: 11))

        let broken = FakeUploadServer(), last = HeardWork()
        broken.trouble = { path, _ in path.hasSuffix("/chunk/2") ? 503 : nil }
        one = upload(broken)
        one.tell = { await last.add($0) }
        do { _ = try await one.send(file, size: 1050); XCTFail("should stop") } catch {}
        let end = await last.all.last { if case .again = $0 { return true }; return false }
        XCTAssertEqual(end, .again(part: 3, tries: 5, because: "GarlicSaves answered 503"))
    }

    func testCarriesOnWhereItStopped() async throws {
        let server = FakeUploadServer()
        server.trouble = { path, _ in path.hasSuffix("/chunk/6") ? 0 : nil }
        do { _ = try await upload(server).send(file, size: 1050); XCTFail("should stop") } catch is URLError {}
        XCTAssertTrue(hasNotes)
        let before = server.paths.count, first = Set((0..<11).filter { server.count("/chunk/\($0)") > 0 })
        XCTAssertGreaterThanOrEqual(first.count, 6)
        server.trouble = nil
        let id = try await upload(server).send(file, size: 1050)
        XCTAssertEqual(id, FakeUploadServer.ids[0])
        XCTAssertEqual(server.whole, content)
        XCTAssertEqual(server.count("/init"), 1)
        XCTAssertLessThan(server.paths.count - before, 9)
        XCTAssertFalse(hasNotes)
    }

    func testStartsOverWhenTheServerForgot() async throws {
        let server = FakeUploadServer()
        server.trouble = { path, _ in path.hasSuffix("/chunk/6") ? 0 : nil }
        do { _ = try await upload(server).send(file, size: 1050); XCTFail("should stop") } catch is URLError {}
        server.trouble = { path, _ in path.contains(FakeUploadServer.ids[0]) ? 404 : nil }
        let id = try await upload(server).send(file, size: 1050)
        XCTAssertEqual(id, FakeUploadServer.ids[1])
        XCTAssertEqual(server.whole, content)
    }

    func testAChangedFileStartsOver() async throws {
        let server = FakeUploadServer()
        server.trouble = { path, _ in path.hasSuffix("/chunk/6") ? 0 : nil }
        do { _ = try await upload(server).send(file, size: 1050); XCTFail("should stop") } catch is URLError {}
        server.trouble = nil
        try Data(content.reversed()).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: file.path)
        let id = try await upload(server).send(file, size: 1050)
        XCTAssertEqual(id, FakeUploadServer.ids[1])
        XCTAssertEqual(server.whole, Data(content.reversed()))
    }

    func testARefusalOfANewUploadIsPassedOn() async throws {
        let server = FakeUploadServer()
        server.trouble = { path, _ in path.contains("/chunk/") ? 400 : nil }
        do { _ = try await upload(server).send(file, size: 1050); XCTFail("refused") } catch GarlicError.answered(let status, _) { XCTAssertEqual(status, 400) }
        XCTAssertEqual(server.count("/init"), 1)
    }
}

private final class Amounts: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Int64] = []
    func add(_ value: Int64) { lock.lock(); items.append(value); lock.unlock() }
    var all: [Int64] { lock.lock(); defer { lock.unlock() }; return items }
}

private actor HeardWork {
    private(set) var all: [WorkNews] = []
    func add(_ news: WorkNews) { all.append(news) }
}
