import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GarlicCore

/// A small app around the runner, without any screens.
@MainActor private final class Host: WorkHost {
    var line = WorkLine()
    var queue: [UUID] = []
    /// The first thing that went wrong with a single save.
    var trouble: (any Error)?
    var stored: [WorkLine] = []
    let home: URL
    var limit = WorkLimits(jobs: 2)
    var groups: [UUID: String] = [:]
    var games: [UUID: String] = [:]
    var notes: [String] = []
    var steps: [WorkStep.Stage] = []
    var done: [UUID] = []
    var folders: [UUID: URL] = [:]
    var errors: [any Error] = []
    var fullDisk = false

    init(_ home: URL) { self.home = home }

    func keep(_ line: WorkLine, anyway: Bool) throws {
        if fullDisk, !anyway { throw CocoaError(.fileWriteOutOfSpace) }
        self.line = line
        stored.append(line)
    }
    func folder(of id: UUID) -> URL { home.appendingPathComponent(id.uuidString) }
    func staging() throws -> URL {
        let place = home.appendingPathComponent("staging/" + UUID().uuidString)
        try Disk.makeFolder(place)
        return place
    }
    func limits() async throws -> WorkLimits { limit }
    func group(of item: WorkItem) -> String? { groups[item.id] }
    func game(of item: WorkItem) -> String? { games[item.id] }
    func tell(_ id: UUID, _ step: WorkStep, _ words: String) { steps.append(step.stage) }
    func note(_ words: String, about id: UUID?) { notes.append(words) }
    var news: [WorkNews] = []
    var back: [UUID] = []
    func tell(_ id: UUID, _ news: WorkNews) { self.news.append(news) }
    func cameBack(_ id: UUID) { back.append(id) }
    func finished(_ ids: Set<UUID>, folders: [UUID: URL]) async {
        done += ids
        queue.removeAll(where: ids.contains)
        for (id, folder) in folders {
            let place = home.appendingPathComponent("open-" + id.uuidString)
            try? FileManager.default.moveItem(at: folder, to: place)
            self.folders[id] = place
        }
    }
    func gaveUp(_ ids: Set<UUID>, _ error: any Error) {
        queue.removeAll(where: ids.contains)
        trouble = trouble ?? error
    }
    func ended(_ id: UUID) {}
    var signedIn = true
    func failed(_ error: any Error) async -> Bool {
        errors.append(error)
        return signedIn
    }

    @discardableResult
    func add(_ operation: GarlicCore.Operation, _ name: String, _ bytes: Data, account: String = "", group: String? = nil, game: String? = nil) throws -> UUID {
        let item = WorkItem(operation, slot: name, input: name, account: account, game: game)
        try Disk.makeFolder(folder(of: item.id))
        try bytes.write(to: folder(of: item.id).appendingPathComponent(name))
        groups[item.id] = group
        line.add([item])
        return item.id
    }
    func read(_ id: UUID) throws -> Data { try Data(contentsOf: folder(of: id).appendingPathComponent(XCTUnwrap(line[id]?.output))) }
}

/// What the pretend server does with its jobs, in the order they come in.
private final class Jobs: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Data], count = 0
    var refuse: [Int: FakeGarlic.Reply] = [:]
    var fails: Set<Int> = [], unknown: Set<Int> = []
    var silent = false
    init(_ results: [Data]) { self.results = results }
    var made: Int { lock.withLock { count } }

    func answer(_ request: URLRequest, _ body: Data, _ before: Int) -> FakeGarlic.Reply {
        let path = request.url!.path, parts = path.split(separator: "/")
        if path == "/api/v1/jobs" {
            if let no = refuse[before] { return no }
            let number = lock.withLock { () -> Int in count += 1; return count - 1 }
            return .json(#"{"job_id":"job_\#(number)","job_token":"t"}"#)
        }
        let number = Int(parts[3].dropFirst(4))!
        if parts.count == 5 { return FakeGarlic.Reply(body: lock.withLock { results[number] }) }
        if silent { return .nothing }
        if unknown.contains(number) { return .json(#"{"error":"no such job"}"#, 404) }
        if fails.contains(number) { return .json(#"{"status":"failed","error":"mount error"}"#) }
        return before == 0 ? .json(#"{"status":"queued","queue_position":3,"queue_total":9}"#) : before == 1 ? .json(#"{"status":"running"}"#) : .json(#"{"status":"done"}"#)
    }
}

final class WorkRunnerTests: FolderCase {
    private func bytes(_ files: [(String, Data)]) throws -> Data { try Data(contentsOf: zip(files)) }

    @MainActor private func run(_ host: Host, _ operation: GarlicCore.Operation, _ jobs: Jobs) async throws {
        host.queue = host.line.open.filter { $0.operation == operation }.map(\.id)
        host.trouble = nil
        try await WorkRunner(FakeGarlic.client { jobs.answer($0, $1, $2) }, host: host).run()
        if let trouble = host.trouble { throw trouble }
    }
    @MainActor private func fails(_ host: Host, _ operation: GarlicCore.Operation, _ jobs: Jobs, file: StaticString = #filePath, line: UInt = #line) async -> any Error {
        do {
            try await run(host, operation, jobs)
            XCTFail("should stop", file: file, line: line)
            return CancellationError()
        } catch { return error }
    }

    @MainActor func testDecryptsSavesThatCameTogetherInOneJob() async throws {
        let host = Host(folder), names = ["sdimg_one", "sdimg_two", "sdimg_three"]
        let ids = try names.map { try host.add(.decrypt, $0, MadeUp.image(5000), group: "a") }
        ids.forEach { host.games[$0] = "PPSA00001" }
        let result = try bytes(names.flatMap { name in MadeUp.save(name + "/", name: name, data: Data(name.utf8)) })
        let jobs = Jobs([result])
        try await run(host, .decrypt, jobs)
        XCTAssertEqual(jobs.made, 1)
        XCTAssertEqual(Set(host.done), Set(ids))
        for (id, name) in Swift.zip(ids, names) {
            let item = try XCTUnwrap(host.line[id])
            XCTAssertEqual(item.state, .done)
            XCTAssertEqual(item.owner, MadeUp.account)
            XCTAssertNil(item.leader)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: host.folder(of: id).path), ["result"], "what it was made from is gone")
            let archive = try ZipArchive(host.folder(of: id).appendingPathComponent("result/save.zip"))
            XCTAssertEqual(try archive.data(XCTUnwrap(archive.files.first { $0.name == "data/slot.bin" })), Data(name.utf8))
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(host.folders[id]).appendingPathComponent("data/slot.bin")), Data(name.utf8))
        }
        XCTAssertTrue(host.stored[0].items.allSatisfy { $0.state == .sending }, "written down before the first byte left")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("staging").path), [])
        for stage in [WorkStep.Stage.preparing, .waiting, .processing, .downloading] { XCTAssertTrue(host.steps.contains(stage)) }
    }

    @MainActor func testSavesWithoutAGroupGoAlone() async throws {
        let host = Host(folder), ids = try ["sdimg_one", "sdimg_two"].map { try host.add(.decrypt, $0, MadeUp.image()) }
        let jobs = Jobs([try bytes(MadeUp.save()), try bytes(MadeUp.save("sdimg_two/"))])
        try await run(host, .decrypt, jobs)
        XCTAssertEqual(jobs.made, 2)
        XCTAssertTrue(ids.allSatisfy { host.line[$0]?.state == .done && host.line[$0]?.game == "PPSA00001" })
        // The folder starts where the save starts, however deep it was.
        XCTAssertTrue(host.folders.values.allSatisfy { FileManager.default.fileExists(atPath: $0.appendingPathComponent("chives.json").path) })
    }

    @MainActor func testEncryptsAndResigns() async throws {
        let host = Host(folder)
        let one = try host.add(.encrypt, "save.zip", bytes(MadeUp.save(name: "sdimg_one", image: 6000)), account: MadeUp.account)
        let two = try host.add(.encrypt, "save.zip", bytes(MadeUp.save(name: "sdimg_two", image: 7000)), account: MadeUp.account.uppercased())
        let far = try host.add(.encrypt, "save.zip", bytes(MadeUp.save(name: "sdimg_two", image: 7000)), account: MadeUp.account, game: "PPSA00002")
        let jobs = Jobs([try bytes([("sdimg_two", MadeUp.image(7000, seed: 2)), ("sdimg_one", MadeUp.image(6000))]), try bytes([("sdimg_two", MadeUp.image(7000, seed: 3))])])
        host.limit = WorkLimits(jobs: 1)
        try await run(host, .encrypt, jobs)
        XCTAssertEqual(jobs.made, 2, "another version of the game goes by itself")
        XCTAssertEqual([one, two, far].map { host.line[$0]?.output }, ["result/sdimg_one", "result/sdimg_two", "result/sdimg_two"])
        XCTAssertEqual(try host.read(two), MadeUp.image(7000, seed: 2))
        XCTAssertEqual(try host.read(far), MadeUp.image(7000, seed: 3))

        let again = try host.add(.resign, "sdimg_one", MadeUp.image(6000), account: MadeUp.account)
        try await run(host, .resign, Jobs([try bytes([("sdimg_one", MadeUp.image(6000, seed: 9))])]))
        XCTAssertEqual(try host.read(again), MadeUp.image(6000, seed: 9))
    }

    @MainActor func testResultsThatDoNotFitAreNotTaken() async throws {
        let wrongGame = try bytes(MadeUp.save(game: "PPSA00009")), others = try bytes(["sdimg_one", "sdimg_x"].flatMap { MadeUp.save($0 + "/") })
        for (names, result, part) in [(["sdimg_one"], wrongGame, "another game"), (["sdimg_one", "sdimg_two"], others, "other saves"), (["sdimg_one"], Data("no zip".utf8), "not a save")] {
            let host = Host(folder), ids = try names.map { try host.add(.decrypt, $0, MadeUp.image(), group: "a") }
            ids.forEach { host.games[$0] = "PPSA00001" }
            let error = await fails(host, .decrypt, Jobs([result]))
            XCTAssertTrue(error.localizedDescription.contains(part), error.localizedDescription)
            XCTAssertTrue(ids.allSatisfy { host.line[$0]?.state == .accepted }, "GarlicSaves still has it")
            XCTAssertTrue(host.done.isEmpty)
        }
    }

    @MainActor func testRefusedTogetherGoesOneAtATime() async throws {
        let host = Host(folder), names = ["sdimg_one", "sdimg_two"], ids = try names.map { try host.add(.decrypt, $0, MadeUp.image(), group: "a") }
        let jobs = Jobs([try bytes(MadeUp.save())])
        jobs.refuse = [0: .json(#"{"error":"bad save"}"#, 400), 1: .json(#"{"error":"bad save"}"#, 400)]
        let error = await fails(host, .decrypt, jobs)
        XCTAssertEqual(error as? GarlicError, .answered(400, "bad save"))
        XCTAssertEqual(ids.map { host.line[$0]?.state }, [.failed, .done], "the good one got through")
        XCTAssertEqual(FakeGarlic.count("/api/v1/jobs"), 3)
    }

    @MainActor func testALargeSaveIsTriedAsAnArchive() async throws {
        let host = Host(folder), id = try host.add(.decrypt, "sdimg_one", MadeUp.image())
        let jobs = Jobs([try bytes(MadeUp.save())])
        jobs.refuse = [0: .json(#"{"error":"file is 507MB, max is 64MB"}"#, 400)]
        try await run(host, .decrypt, jobs)
        XCTAssertEqual(host.line[id]?.state, .done)
        XCTAssertEqual(FakeGarlic.count("/api/v1/jobs"), 2)
        jobs.refuse = [0: .json("{}", 413), 1: .json("{}", 413)]
        let other = try host.add(.decrypt, "sdimg_two", MadeUp.image())
        _ = await fails(host, .decrypt, jobs)
        XCTAssertEqual(host.line[other]?.state, .failed)
    }

    /// Smaller archives are quicker, but if one does not work, the same save goes the old way.
    @MainActor func testACompressedSaveThatIsRefusedGoesUncompressed() async throws {
        let text = Data(String(repeating: "gold=2500;", count: 4000).utf8), staging = place("make")
        let small = place("small.zip")
        try SaveFolder.unpack(zip(MadeUp.save(name: "sdimg_one", image: 60_000, data: text)), to: staging).pack(to: small)
        XCTAssertTrue(try ZipArchive(small).isCompressed)
        func sizes() -> [Int] { FakeGarlic.requests.filter { $0.request.url!.path == "/api/v1/jobs" }.map(\.body.count) }

        let host = Host(folder), id = try host.add(.encrypt, "save.zip", Data(contentsOf: small), account: MadeUp.account)
        let jobs = Jobs([try bytes([("sdimg_one", MadeUp.image(60_000))])])
        jobs.refuse = [0: .json(#"{"error":"cannot open this archive"}"#, 400)]
        try await run(host, .encrypt, jobs)
        XCTAssertEqual(host.line[id]?.state, .done)
        XCTAssertEqual(sizes().count, 2)
        XCTAssertLessThan(sizes()[0], 10_000)
        XCTAssertGreaterThan(sizes()[1], text.count)

        // GarlicSaves took it, but could not work with it. Trying again takes the plain one.
        let other = try host.add(.encrypt, "save.zip", Data(contentsOf: small), account: MadeUp.account), broken = Jobs([Data(), try bytes([("sdimg_one", MadeUp.image(60_000))])])
        broken.fails = [0]
        _ = await fails(host, .encrypt, broken)
        XCTAssertEqual(host.line[other]?.state, .failed)
        var line = host.line
        line.sendAgain(other)
        host.line = line
        let again = Jobs([try bytes([("sdimg_one", MadeUp.image(60_000))])])
        try await run(host, .encrypt, again)
        XCTAssertEqual(host.line[other]?.state, .done)
        XCTAssertEqual(sizes().count, 1)
        XCTAssertGreaterThan(sizes()[0], text.count)
    }

    @MainActor func testNothingIsSentTwice() async throws {
        let host = Host(folder), id = try host.add(.decrypt, "sdimg_one", MadeUp.image())
        let jobs = Jobs([])
        jobs.refuse = [0: .json("{}", 502)]
        let error = await fails(host, .decrypt, jobs)
        guard case .unclear? = error as? GarlicError else { return XCTFail("\(error)") }
        XCTAssertEqual(host.line[id]?.state, .sending)
        // Not by starting again, and not because something new comes in.
        try host.add(.decrypt, "sdimg_two", MadeUp.image())
        let next = await fails(host, .decrypt, Jobs([]))
        guard case .unclear? = next as? GarlicError else { return XCTFail("\(next)") }
        XCTAssertEqual(FakeGarlic.requests.count, 0)
        // Only when somebody says so.
        var line = host.line
        line.sendAgain(id)
        try host.keep(line, anyway: false)
        try await run(host, .decrypt, Jobs([try bytes(MadeUp.save()), try bytes(MadeUp.save())]))
        XCTAssertTrue(host.line.items.allSatisfy(\.isDone))
    }

    @MainActor func testAcceptedJobsAreFollowedAfterAStart() async throws {
        let host = Host(folder), id = try host.add(.decrypt, "sdimg_one", MadeUp.image()), next = try host.add(.decrypt, "sdimg_two", MadeUp.image())
        host.line.send(id)
        host.line.accept(id, Job(job_id: "job_0", job_token: "t"))
        host.limit = WorkLimits(jobs: 1, obstacle: GarlicQueue.fullText)
        let error = await fails(host, .decrypt, Jobs([try bytes(MadeUp.save())]))
        XCTAssertEqual(error as? GarlicError, .told(GarlicQueue.fullText))
        XCTAssertEqual(host.line[id]?.state, .done)
        XCTAssertEqual(host.line[next]?.state, .waiting)
        XCTAssertEqual(FakeGarlic.count("/api/v1/jobs"), 0)
    }

    @MainActor func testJobsThatFail() async throws {
        let host = Host(folder), ids = try (0..<4).map { try host.add(.decrypt, "sdimg_\($0)", MadeUp.image()) }
        host.limit = WorkLimits(jobs: 1)
        let good = try bytes(MadeUp.save()), jobs = Jobs([good, good, good, good])
        jobs.fails = [0, 2]
        jobs.unknown = [3]
        let error = await fails(host, .decrypt, jobs)
        XCTAssertEqual(host.trouble as? GarlicError, .failed("mount error"))
        XCTAssertEqual(error as? GarlicError, .answered(404, "no such job"), "the second one in a row ends it")
        XCTAssertEqual(ids.map { host.line[$0]?.state }, [.failed, .done, .failed, .lost])
        XCTAssertEqual(host.errors.count, 3)
        XCTAssertEqual(host.line[ids[0]]?.trouble, "mount error")
        XCTAssertEqual(host.news.filter { $0 == .stopped("mount error") }.count, 2)
        XCTAssertEqual(host.back, [ids[1]])
    }

    @MainActor func testTwoFailuresInARowEndIt() async throws {
        let host = Host(folder), ids = try (0..<4).map { try host.add(.decrypt, "sdimg_\($0)", MadeUp.image()) }
        host.limit = WorkLimits(jobs: 1)
        let jobs = Jobs([])
        jobs.fails = [0, 1, 2, 3]
        _ = await fails(host, .decrypt, jobs)
        XCTAssertEqual(ids.map { host.line[$0]?.state }, [.failed, .failed, .waiting, .waiting])
    }

    @MainActor func testShortBreaksAreTakenAndLongOnesAreNot() async throws {
        let host = Host(folder), id = try host.add(.decrypt, "sdimg_one", MadeUp.image())
        let jobs = Jobs([try bytes(MadeUp.save())])
        jobs.refuse = [0: .json("{}", 429, ["Retry-After": "1"])]
        try await run(host, .decrypt, jobs)
        XCTAssertEqual(host.line[id]?.state, .done)
        let other = try host.add(.decrypt, "sdimg_two", MadeUp.image())
        jobs.refuse = [0: .json("{}", 429, ["Retry-After": "900"])]
        let error = await fails(host, .decrypt, jobs)
        guard case .slowDown? = error as? GarlicError else { return XCTFail("\(error)") }
        XCTAssertEqual(host.line[other]?.state, .waiting)
        jobs.refuse = [0: .json(#"{"error":"Daily limit of 50 jobs reached"}"#, 429)]
        let limit = await fails(host, .decrypt, jobs)
        XCTAssertEqual(PlainProblem.explain(limit).title, "You have reached a limit at GarlicSaves")
        XCTAssertEqual(host.line[other]?.state, .waiting)
    }

    @MainActor func testAFullDiskStopsBeforeAnythingIsSent() async throws {
        let host = Host(folder), id = try host.add(.decrypt, "sdimg_one", MadeUp.image())
        host.fullDisk = true
        let error = await fails(host, .decrypt, Jobs([]))
        XCTAssertTrue(error is CocoaError)
        XCTAssertEqual(host.line[id]?.state, .waiting)
        XCTAssertEqual(FakeGarlic.requests.count, 0)
    }

    @MainActor func testStoppingKeepsWhatWasAccepted() async throws {
        let host = Host(folder), id = try host.add(.decrypt, "sdimg_one", MadeUp.image()), jobs = Jobs([])
        jobs.silent = true
        let work = Task { try await run(host, .decrypt, jobs) }
        while host.line[id]?.state != .accepted { try await Task.sleep(nanoseconds: 5_000_000) }
        work.cancel()
        do {
            try await work.value
            XCTFail("stopped")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertEqual(host.line[id]?.state, .accepted)
        XCTAssertNotNil(host.line[id]?.job)
    }

    func testTooBigEditsAreNotSent() async throws {
        let archive = try bytes(MadeUp.save(image: 2000))
        try await MainActor.run {}
        let host = await Host(folder), id = try await MainActor.run { try host.add(.encrypt, "save.zip", archive, account: MadeUp.account) }
        let error = await fails(host, .encrypt, Jobs([]))
        XCTAssertTrue(error is SaveTooFull)
        let state = await host.line[id]?.state
        XCTAssertEqual(state, .failed)
        XCTAssertEqual(FakeGarlic.requests.count, 0)
    }

    // MARK: Several kinds of job

    /// What GarlicSaves was asked for, in this order.
    private func asked() -> [String] {
        FakeGarlic.requests.filter { $0.request.url!.path == "/api/v1/jobs" }.map { request in
            let words = String(decoding: request.body.prefix(600), as: UTF8.self)
            return ["decrypt", "encrypt", "resign"].first { words.contains("\r\n" + $0 + "\r\n") } ?? "?"
        }
    }
    @MainActor private func mixed(_ host: Host) throws -> [UUID] {
        [try host.add(.decrypt, "sdimg_one", MadeUp.image()), try host.add(.encrypt, "save.zip", bytes(MadeUp.save(name: "sdimg_one", image: 6000)), account: MadeUp.account), try host.add(.decrypt, "sdimg_two", MadeUp.image())]
    }
    private func results() throws -> [Data] { [try bytes(MadeUp.save()), try bytes([("sdimg_one", MadeUp.image(6000))]), try bytes(MadeUp.save("sdimg_two/"))] }

    @MainActor func testTheQueueGoesInTheOrderItWasAskedFor() async throws {
        let host = Host(folder), ids = try mixed(host), jobs = Jobs(try results())
        host.limit = WorkLimits(jobs: 1)
        host.queue = ids
        try await WorkRunner(FakeGarlic.client { jobs.answer($0, $1, $2) }, host: host).run()
        XCTAssertEqual(host.done, ids)
        XCTAssertEqual(asked(), ["decrypt", "encrypt", "decrypt"])
        XCTAssertTrue(host.queue.isEmpty)
        XCTAssertNil(host.trouble)
    }

    /// Nobody knows whether GarlicSaves works on two kinds at once. When it says no, they go one after the other.
    @MainActor func testAnotherKindThatIsRefusedWaitsUntilItIsAlone() async throws {
        let host = Host(folder), ids = try mixed(host), all = try results(), jobs = Jobs(all)
        jobs.refuse = [1: .json(#"{"error":"one job at a time"}"#, 409)]
        host.queue = ids
        try await WorkRunner(FakeGarlic.client { jobs.answer($0, $1, $2) }, host: host).run()
        XCTAssertEqual(host.done, ids)
        XCTAssertEqual(asked(), ["decrypt", "encrypt", "encrypt", "decrypt"])
        XCTAssertNil(host.trouble)
    }

    @MainActor func testWhatComesInLaterIsNotForgotten() async throws {
        let host = Host(folder), ids = try mixed(host), jobs = Jobs(try results()), runner = WorkRunner(FakeGarlic.client { jobs.answer($0, $1, $2) }, host: host)
        host.queue = [ids[0]]
        let work = Task { try await runner.run() }
        while host.line[ids[0]]?.state != .accepted { try await Task.sleep(nanoseconds: 2_000_000) }
        host.queue.append(ids[1])
        runner.look()
        while host.line[ids[1]]?.state == .waiting { try await Task.sleep(nanoseconds: 2_000_000) }
        host.queue.append(ids[2])
        runner.look()
        try await work.value
        XCTAssertEqual(Set(host.done), Set(ids))
    }

    @MainActor func testAPauseFinishesWhatRunsAndKeepsTheRest() async throws {
        let host = Host(folder), ids = try mixed(host), jobs = Jobs(try results()), runner = WorkRunner(FakeGarlic.client { jobs.answer($0, $1, $2) }, host: host)
        host.limit = WorkLimits(jobs: 1)
        host.queue = ids
        let work = Task { try await runner.run() }
        while host.line[ids[0]]?.state != .accepted { try await Task.sleep(nanoseconds: 2_000_000) }
        host.limit = WorkLimits(jobs: 1, pause: true)
        runner.look()
        try await work.value
        XCTAssertEqual(ids.map { host.line[$0]?.state }, [.done, .waiting, .waiting])
        XCTAssertEqual(host.queue, Array(ids.dropFirst()))
        host.limit = WorkLimits(jobs: 1)
        try await WorkRunner(FakeGarlic.client { jobs.answer($0, $1, $2 == 0 ? 1 : $2) }, host: host).run()
        XCTAssertTrue(host.line.items.allSatisfy(\.isDone))
    }
}
