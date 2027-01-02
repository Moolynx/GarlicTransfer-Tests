import Foundation
import XCTest
@testable import GarlicCore

final class PS5LinkTests: XCTestCase {
    // MARK: Bytes

    func testApprovalMatchesTheOneCapturedFromAPS5() throws {
        let captured = Data(hexText: "c6e469cc8242a4e1c3dbdaf6e206d6c67bab7d471e62dc60cae6b9596a783b7e5c843cc6d72700002c0100000200000082020000010000006e7000000000000000000000000000000000000007006013010000000700601" + "3")!
        let console = LinkConsole(address: 1, name: "", hostID: "5C843CC6D727", firmware: "13600007")
        XCTAssertEqual(try LinkApproval(user: captured.slice(0, 32), console: console, hardware: 2).bytes, captured)
        let newer = LinkConsole(address: 1, name: "", hostID: "5C843CC6D727", firmware: "14220001")
        XCTAssertEqual(try LinkApproval(user: captured.slice(0, 32), console: newer, hardware: 3).bytes.slice(44, 8).hexText, "0300000084020000")
    }

    func testIntroductionHasTheLayoutThePS5Reads() throws {
        let approval = try LinkApproval(user: Fake.user, console: Fake.console, hardware: 3)
        let four = approval.introduction(local: 0x0A09_0807, six: nil)
        XCTAssertEqual(four.count, 72)
        XCTAssertEqual(four.slice(0, 8).hexText, "0200000000010100")
        XCTAssertEqual(four.slice(8, 8).hexText, "0300000082020000")
        XCTAssertEqual(four.slice(16, 6).hexText, "010001006e70")
        XCTAssertEqual(four.slice(32, 4).hexText, "07006013")
        XCTAssertEqual(four.slice(40, 8).hexText, "0100000007006013")
        XCTAssertEqual(four.slice(48, 16).hexText, "00000000000000000000ffff0a090807")
        let six = approval.introduction(local: 0x0A09_0807, six: Data(hexText: "fe80000000000000021122fffe334455")!)
        XCTAssertEqual(six.slice(16, 4).hexText, "00000100")
        XCTAssertEqual(six.slice(40, 16).hexText, "07006013000000000100000007006013")
        XCTAssertEqual(six.slice(56, 16).hexText, "fe80000000000000021122fffe334455")
    }

    func testAnswersWhenAPS5LooksAround() {
        func text(_ question: String) -> String? {
            LinkAnswer.answer(to: question, name: "GarlicTransfer", firmware: "1360000a", local: 0x7F00_0001, commandPort: 1004).map { String(decoding: $0, as: UTF8.self) }
        }
        XCTAssertEqual(text("SRCH * HTTP/1.1\n"), "HTTP/1.1 200 Ok\nhost-id:020000000001\nhost-request-port:1004\ndevice-discovery-protocol-version:00030010\nhost-type:PS5\nhost-name:GarlicTransfer\nsystem-version:1360000A\n")
        XCTAssertEqual(text("LAUNCH4 * HTTP/1.1\n"), "HTTP/1.1 200 Ok\nhost-id:020000000001\nhost-request-port:1004\ndevice-discovery-protocol-version:00030010\nhost-network:0\nhost-address:00000000000000000000ffff7f000001\n")
        XCTAssertNil(text("WAKEUP * HTTP/1.1\n"))
    }

    func testRecordsOpenOnlyInOrder() throws {
        let key = Data(repeating: 1, count: 16), prefix = Data(repeating: 2, count: 4)
        var out = LinkCipher(key: key, prefix: prefix), into = LinkCipher(key: key, prefix: prefix)
        for size in [0, 1, 15, 16, 17, 100_000] {
            let record = try out.seal(Fake.bytes(size)), header = record.slice(0, 24)
            XCTAssertEqual(try into.size(of: header), record.count - 40)
            XCTAssertEqual(try into.open(box: into.nonce + record.dropFirst(24), header: header), Fake.bytes(size))
        }
        _ = try out.seal(Data([1]))
        let later = try out.seal(Data([2]))
        XCTAssertThrowsError(try into.size(of: later.slice(0, 24)))
        // Made with another program, to know that both mean the same.
        var known = LinkCipher(key: Data(repeating: 7, count: 16), prefix: Data([1, 2, 3, 4]))
        XCTAssertEqual(try known.seal(Data()).dropFirst(24).hexText, "6ecc31e9b1d673fef7417847769faaf2cae4e8db06a98fa67684dca952db07aa")
        known = LinkCipher(key: Data(repeating: 7, count: 16), prefix: Data([1, 2, 3, 4]))
        XCTAssertEqual(try known.seal(Data("hello".utf8)).dropFirst(24).hexText, "06a95d85ded673fef7417847769faae9d5864a390875e5ec7a3069db5bc89024")
    }

    func testFileRecordsKeepTheirPlace() throws {
        let path = "/user/home/1a2b3c4d/savedata_prospero/PPSA12345/slot.bin"
        let record = try LinkFileRecord(Fake.record(9, path, 4321))
        XCTAssertEqual(record.path, path)
        XCTAssertEqual(record.fileSize, 4321)
        XCTAssertFalse(record.isEnd)
        XCTAssertEqual(try record.name(inside: "/user/home/1a2b3c4d/savedata_prospero/PPSA12345/"), "slot.bin")
        XCTAssertThrowsError(try record.name(inside: "/user/home/1a2b3c4d/savedata_prospero/PPSA99999"))
        for bad in ["..", "a/b", "a\\b", "a\u{1}b", ""] {
            XCTAssertThrowsError(try LinkFileRecord(Fake.record(9, "/g/" + bad, 1)).name(inside: "/g"), bad)
        }
        XCTAssertTrue(try LinkFileRecord(LinkFileRecord.end(of: 9)).isEnd)
    }

    func testAsksNeighboursNearestFirst() {
        let route = LinkRoute(interface: "en0", local: LinkNetwork.parse("192.168.1.20")!, mask: LinkNetwork.parse("255.255.255.0")!)
        let list = LinkNetwork.neighbours(of: route, first: LinkNetwork.parse("192.168.1.77"))
        XCTAssertEqual(list.count, 253)
        XCTAssertEqual(LinkNetwork.text(list[0]), "192.168.1.77")
        XCTAssertFalse(list.contains(route.local))
        XCTAssertFalse(list.contains(LinkNetwork.parse("192.168.1.255")!))
        XCTAssertFalse(list.contains(LinkNetwork.parse("192.168.1.0")!))
        let wide = LinkRoute(interface: "en0", local: LinkNetwork.parse("10.1.6.9")!, mask: LinkNetwork.parse("255.255.0.0")!)
        XCTAssertEqual(LinkNetwork.neighbours(of: wide, first: nil).count, 1023)
        XCTAssertNil(LinkNetwork.parse("1.2.3"))
        XCTAssertNil(LinkNetwork.parse("1.2.3.256"))
        XCTAssertFalse(LinkNetwork.isHome(LinkNetwork.parse("8.8.8.8")!))
        XCTAssertTrue(LinkNetwork.isHome(LinkNetwork.parse("172.20.10.2")!))
        XCTAssertFalse(LinkNetwork.isHome(LinkNetwork.parse("172.32.0.1")!))
    }

    func testReadsAPS5sAnswer() {
        let answer = "HTTP/1.1 200 Ok\r\nhost-id:5C843CC6D727\r\nhost-type:PS5\r\nhost-name:Living Room\r\nsystem-version:13600007\r\n"
        let console = LinkFinder.console(answer, at: 5)
        XCTAssertEqual(console?.name, "Living Room")
        XCTAssertEqual(console?.firmware, "13600007")
        XCTAssertEqual(try console?.commandVersion(), 0x130)
        XCTAssertNil(LinkFinder.console(answer.replacingOccurrences(of: "PS5\r", with: "PS4\r"), at: 5))
        XCTAssertNil(LinkFinder.console("HTTP/1.1 200 Ok\nhost-id:020000000001\nhost-type:PS5\n", at: 5))
        XCTAssertNil(LinkFinder.console("HTTP/1.1 200 Ok\nhost-id:1\nhost-type:PS5\nhost-name:GarlicTransfer iOS\n", at: 5))
    }

    // MARK: Fetching

    private let inside = "/user/home/1a2b3c4d/savedata_prospero/PPSA12345"

    private func download(from console: FakeSender, _ heard: Heard, hardware: UInt32 = 3) -> LinkDownload {
        LinkDownload(console: Fake.console, route: Fake.route, user: Fake.user, hardware: hardware, ports: console.ports, keys: Fake.source, news: heard.reporter)
    }

    func testFetchesSavesAndEndsTheSession() async throws {
        let console = try FakeSender(), heard = Heard(), folder = try Fake.folder()
        console.falseStarts = 1
        console.files = [(inside + "/one.bin", Fake.bytes(5_300_000)), (inside + "/two.bin", Fake.bytes(17)), (inside + "/empty", Data())]
        let side = console.run(), download = download(from: console, heard)
        let seen = Counted()
        let (list, country, result) = try await download.whileOpen { () -> (Data, Data?, (files: [LinkFile], end: Data)) in
            try await download.connect()
            let list = try await download.catalogue()
            let country = try await download.country(of: 0x1A2B_3C4D)
            let result = try await download.fetch(entry: 77, inside: self.inside, expected: 5_300_017, to: folder) { done, total in seen.add(done, total) }
            try await download.finish()
            return (list, country, result)
        }
        try await side.value
        XCTAssertEqual(list, Fake.list)
        XCTAssertEqual(country, Data("AU\0".utf8))
        XCTAssertEqual(console.approval, try LinkApproval(user: Fake.user, console: Fake.console, hardware: 3).bytes)
        XCTAssertEqual(console.asked, [77])
        XCTAssertTrue(console.finished)
        XCTAssertEqual(result.files.map(\.name), ["one.bin", "two.bin", "empty"])
        XCTAssertEqual(try Data(contentsOf: result.files[0].url), Fake.bytes(5_300_000))
        XCTAssertEqual(result.files[1].sha256, try LinkChecksum.hash(of: result.files[1].url, stop: LinkStop()).sha256)
        XCTAssertEqual(result.files[0].record, Fake.record(77, inside + "/one.bin", 5_300_000))
        XCTAssertEqual(result.end, LinkFileRecord.end(of: 77))
        XCTAssertEqual(seen.last?.0, 5_300_017)
        XCTAssertTrue(heard.heard("power button"))
    }

    func testSaysWhyThePS5Refused() async throws {
        let console = try FakeSender(), heard = Heard()
        console.refusal = 0x17
        let side = console.run(), download = download(from: console, heard)
        do {
            try await download.whileOpen { try await download.connect() }
            XCTFail("should not connect")
        } catch LinkError.declined(let why) { XCTAssertTrue(why.contains("model")) }
        _ = try? await side.value
    }

    func testAFileFromElsewhereIsRefused() async throws {
        let console = try FakeSender(), heard = Heard(), folder = try Fake.folder()
        console.files = [("/user/home/1a2b3c4d/savedata_prospero/PPSA00000/x", Fake.bytes(10))]
        let side = console.run(), download = download(from: console, heard)
        do {
            try await download.whileOpen {
                try await download.connect()
                _ = try await download.fetch(entry: 1, inside: self.inside, expected: 10, to: folder) { _, _ in }
            }
            XCTFail("should be refused")
        } catch LinkError.unexpected {}
        _ = try? await side.value
    }

    func testABrokenDownloadIsAnError() async throws {
        let console = try FakeSender(), heard = Heard(), folder = try Fake.folder()
        console.files = [(inside + "/one.bin", Fake.bytes(4_000_000))]
        console.breaksOff = true
        let side = console.run(), download = download(from: console, heard)
        do {
            try await download.whileOpen {
                try await download.connect()
                _ = try await download.fetch(entry: 1, inside: self.inside, expected: 4_000_000, to: folder) { _, _ in }
            }
            XCTFail("should break")
        } catch let error as LinkError { XCTAssertTrue(error.hungUp, error.localizedDescription) }
        _ = try? await side.value
    }

    func testStoppingEndsAllWaitingAtOnce() async throws {
        // Nobody listens, so this would try for 45 seconds.
        var ports = LinkPorts()
        ports.command = try freePort()
        ports.search = try freePort(datagram: true)
        let heard = Heard(), download = LinkDownload(console: Fake.console, route: Fake.route, user: Fake.user, hardware: 3, ports: ports, keys: Fake.source, news: heard.reporter)
        let started = Date()
        let work = Task { try await download.whileOpen { try await download.connect() } }
        try await Task.sleep(nanoseconds: 300_000_000)
        work.cancel()
        do { try await work.value; XCTFail("should stop") } catch is CancellationError {}
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    func testNoticesAPS5ThatHangsUpWhileTheKeysAreMade() async throws {
        let stop = LinkStop(), door = try LinkSocket.listener(on: .v4(Fake.home), port: 0, stop: stop)
        var ports = LinkPorts()
        ports.command = door.port
        ports.search = 9
        let side = Task { try await stop.run {
            let (socket, _) = try XCTUnwrap(LinkSocket.accept([door], LinkWait(10)))
            var wait = LinkWait(5)
            try socket.write(LinkChannel.greeting(), &wait)
            _ = try socket.read(64, &wait)
            socket.close()
        } }
        let slow: LinkKeySource = { caller, listener in
            try await Task.sleep(nanoseconds: 20_000_000_000)
            return try Fake.keys(caller, listener)
        }
        let heard = Heard(), started = Date()
        let download = LinkDownload(console: Fake.console, route: Fake.route, user: Fake.user, hardware: 3, ports: ports, keys: slow, news: heard.reporter)
        do { try await download.whileOpen { try await download.connect() }; XCTFail("should notice") } catch let error as LinkError { XCTAssertTrue(error.hungUp) }
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
        try await side.value
    }

    // MARK: Sending back

    private struct Setup {
        let source: LinkSource
        let console: FakeReceiver
        let heard: Heard
        let files: [String: Data]
        let seen: Counted
        let urls: [URL]
        let ready: @Sendable () async throws -> LinkUpload
    }

    private func setup(sizes: [Int] = [4_700_000, 300], second: [Int] = [], user: Data = Fake.user, preparing: TimeInterval = 0, known: Bool = false) throws -> Setup {
        let folder = try Fake.folder(), heard = Heard(), seen = Counted()
        var ports = LinkPorts()
        ports.command = try freePort()
        ports.data = try freePort()
        ports.search = try freePort(datagram: true)
        var games: [LinkUpload.Game] = [], contents: [String: Data] = [:]
        for (entry, name, sizes) in [(44, "One", sizes), (45, "Two", second)] as [(UInt32, String, [Int])] where !sizes.isEmpty {
            var files: [LinkFile] = []
            for (index, size) in sizes.enumerated() {
                let bytes = Fake.bytes(size, seed: UInt8(index) + UInt8(entry - 44) * 9), url = folder.appendingPathComponent("\(entry)-\(index)"), path = inside + (entry == 44 ? "" : "2") + "/save\(index)"
                try bytes.write(to: url)
                let read = try LinkFile.read(url)
                files.append(LinkFile(path: path, name: "save\(index)", size: UInt64(size), sha256: read.sha256, record: Fake.record(entry, path, size), url: url, blocks: known ? read.blocks : nil))
                contents[path] = bytes
            }
            games.append(LinkUpload.Game(name: name, entry: entry, files: files, end: LinkFileRecord.end(of: entry)))
        }
        let upload = LinkUpload(catalogue: Fake.list, games: games, userID: 0x1A2B_3C4D, login: "me", country: Data("AU\0".utf8))
        let ready: @Sendable () async throws -> LinkUpload = {
            try await Task.sleep(nanoseconds: UInt64(preparing * 1_000_000_000))
            return upload
        }
        let source = LinkSource(console: Fake.console, route: Fake.route, user: user, upload: ready, name: "GarlicTransfer", ports: ports, keys: Fake.source, news: heard.reporter) { done, total in seen.add(done, total) }
        source.powerPause = 0.05
        source.farewell = 1
        // When something goes wrong, the test says so instead of waiting for a quarter of an hour.
        source.patience = 60
        return Setup(source: source, console: FakeReceiver(ports), heard: heard, files: contents, seen: seen, urls: upload.files.map(\.url), ready: ready)
    }

    func testAPS5FetchesEverything() async throws {
        let setup = try setup(), console = setup.console
        let work = Task { try await setup.source.run() }
        try await console.stop.run {
            XCTAssertTrue(try XCTUnwrap(console.search("SRCH")).contains("host-name:GarlicTransfer\n"))
            XCTAssertTrue(try XCTUnwrap(console.search("LAUNCH4")).contains("host-address:00000000000000000000ffff7f000001"))
            var wait = LinkWait(20)
            // A speed test comes first, on connections of its own.
            let test = try console.call(console.ports.command)
            let number = try test.ask(0x92, Data("HELLO".utf8), &wait)
            XCTAssertEqual(try test.answer(to: 0x92, number, limit: 10, &wait).body, Data("HELLO".utf8))
            let command = try console.call(console.ports.command)
            let card = try console.approve(command)
            XCTAssertEqual(card.slice(48, 16).hexText, "00000000000000000000ffff7f000001")
            let limits = try command.ask(0xA1, Data(), &wait)
            XCTAssertEqual(try command.answer(to: 0xA1, limits, limit: 0, &wait).result, 0)
            XCTAssertEqual(try command.receive(&wait), Data(little: UInt32(1000)))

            let data = try console.call(console.ports.data)
            let prepare = try data.ask(0xA0, Data(little: UInt64(11)), &wait)
            for step in 0..<7 { XCTAssertEqual(try data.answer(to: 0xA0, prepare, limit: 0, &wait).result, step < 6 ? 0x23 : 0) }
            let list = try data.ask(0xB2, Data(little: UInt32(1)) + Data(little: UInt32(1)), &wait)
            XCTAssertEqual(try data.answer(to: 0xB2, list, limit: 10_000_000, &wait).body, Fake.list)

            for (user, key, expected) in [(0x1A2B_3C4D, 0x101, "6d650000000000000000"), (0x1A2B_3C4D, 0x8C0, "41550000000000000000"), (0x1111_1111, 0x8C0, "00000000000000000000"), (0x1A2B_3C4D, 0x999, "00000000000000000000")] as [(UInt32, UInt32, String)] {
                let question = Data(little: user) + Data(little: key) + Data(little: UInt32(1)) + Data(little: UInt32(0)) + Data(little: UInt64(10))
                let value = try data.ask(0xB5, question, &wait)
                XCTAssertEqual(try data.answer(to: 0xB5, value, limit: 0, &wait).result, 0)
                XCTAssertEqual(try data.receive(&wait), Data("GUR5".utf8) + question.slice(0, 12) + question.slice(16, 8))
                XCTAssertEqual(try data.receive(&wait).hexText, expected)
            }
            XCTAssertTrue(try console.fetch(3, over: data).files.isEmpty)
            XCTAssertEqual(try console.fetch(44, kind: 3, over: data).files.keys.count, 2)
            XCTAssertFalse(setup.heard.all.contains(.underway(44)))
            let result = try console.fetch(44, over: data)
            XCTAssertEqual(result.files, setup.files)
            XCTAssertEqual(result.end, LinkFileRecord.end(of: 44))
            let end = try data.ask(0xB3, Data(), &wait)
            XCTAssertEqual(try data.answer(to: 0xB3, end, limit: 0, &wait).result, 0)
        }
        try await work.value
        XCTAssertEqual(setup.seen.last?.0, 4_700_300)
        XCTAssertTrue(setup.heard.all.contains(.underway(44)))
    }

    /// Two games go in one transfer. The PS5 asks for each of them, over one connection or two.
    func testTwoGamesGoTogether() async throws {
        for again in [false, true] {
            let setup = try setup(second: [2_300_000, 40, 7], known: true), console = setup.console
            let work = Task { try await setup.source.run() }
            try await console.stop.run {
                let command = try console.call(console.ports.command)
                try console.approve(command)
                var data = try console.call(console.ports.data), wait = LinkWait(5)
                let second = try console.fetch(45, over: data)
                XCTAssertEqual(second.end, LinkFileRecord.end(of: 45))
                if again {
                    data.socket.close()
                    data = try console.call(console.ports.data)
                }
                let first = try console.fetch(44, over: data)
                XCTAssertEqual(first.files.count, 2)
                XCTAssertEqual(first.files.merging(second.files) { one, _ in one }, setup.files)
                let end = try data.ask(0xB3, Data(), &wait)
                XCTAssertEqual(try data.answer(to: 0xB3, end, limit: 0, &wait).result, 0)
            }
            try await work.value
            XCTAssertEqual(setup.seen.last?.0, 7_000_347)
        }
    }

    /// Blank console settings could take the place of the real ones. So the upload ends on both
    /// connections before anything is answered, whichever one the PS5 asks on.
    func testConsoleSettingsEndTheUpload() async throws {
        for (onCommand, late) in [(true, false), (false, false), (false, true)] {
            let setup = try setup(second: [40]), console = setup.console, answered = Counted()
            let work = Task { try await setup.source.run() }
            _ = try? await console.stop.run {
                let command = try console.call(console.ports.command)
                try console.approve(command)
                let data = try console.call(console.ports.data)
                if late { _ = try console.fetch(44, over: data) }
                var wait = LinkWait(5)
                let asked = onCommand ? command : data, other = onCommand ? data : command
                _ = try asked.ask(0xB4, Data(hexText: "00000202" + "07000000" + "0400000000000000")!, &wait)
                if (try? asked.receive(&wait)) != nil { answered.add(1, 1) }
                if (try? other.receive(&wait)) != nil { answered.add(1, 1) }
            }
            do { try await work.value; XCTFail("settings were asked for") } catch {
                XCTAssertEqual(error as? LinkError, .settingsAsked(begun: late))
                let problem = PlainProblem.transfer(error)
                XCTAssertEqual(problem.title, "The upload was stopped")
                XCTAssertTrue(problem.advice.contains("select only Saved Data"))
                XCTAssertEqual(problem.advice.contains("Nothing was sent"), !late)
            }
            XCTAssertNil(answered.last, "nothing may be answered")
        }
    }

    /// The PS5 already has the saves of one game, so it only takes the other one.
    func testSaysWhichGameThePS5DidNotTake() async throws {
        let setup = try setup(second: [40]), console = setup.console
        let work = Task { try await setup.source.run() }
        _ = try? await console.stop.run {
            let command = try console.call(console.ports.command)
            try console.approve(command)
            let data = try console.call(console.ports.data)
            _ = try console.fetch(44, over: data)
            var wait = LinkWait(5)
            let end = try data.ask(0xB3, Data(), &wait)
            _ = try data.answer(to: 0xB3, end, limit: 0, &wait)
        }
        do { try await work.value; XCTFail("one is missing") } catch LinkError.declined(let why) { XCTAssertTrue(why.contains("everything except the saves of Two"), why) }
    }

    /// The PS5 finds this device at once and may even choose it. It gets nothing before the saves are ready.
    func testShowsUpWhileTheSavesAreStillPrepared() async throws {
        let setup = try setup(preparing: 3, known: true), console = setup.console, started = Date()
        let work = Task { try await setup.source.run() }
        try await console.stop.run {
            XCTAssertTrue(try XCTUnwrap(console.search("SRCH")).contains("host-name:GarlicTransfer\n"))
            XCTAssertLessThan(Date().timeIntervalSince(started), 2.5)
            let command = try console.call(console.ports.command)
            try console.approve(command)
            XCTAssertGreaterThan(Date().timeIntervalSince(started), 2.9)
            let data = try console.call(console.ports.data)
            XCTAssertEqual(try console.fetch(44, over: data).files, setup.files)
            var wait = LinkWait(5)
            let end = try data.ask(0xB3, Data(), &wait)
            XCTAssertEqual(try data.answer(to: 0xB3, end, limit: 0, &wait).result, 0)
        }
        try await work.value
        XCTAssertEqual(setup.seen.last?.0, 4_700_300)
        let steps = setup.heard.all.compactMap { news -> String? in if case .step(let words) = news { return words } else { return nil } }
        XCTAssertTrue(steps.contains { $0.hasPrefix("Your PS5 is connected. It waits") })
        XCTAssertFalse(steps.contains("Waiting for your PS5"), "it was there already")
    }

    func testSavesThatCannotBePreparedEndTheUpload() async throws {
        let setup = try setup()
        let source = LinkSource(console: Fake.console, route: Fake.route, user: Fake.user, upload: { throw LinkError.declined("nothing to send") }, name: "GarlicTransfer", ports: setup.console.ports, keys: Fake.source, news: { _ in }, progress: { _, _ in })
        do { try await source.run(); XCTFail("nothing to send") } catch LinkError.declined(let why) { XCTAssertEqual(why, "nothing to send") }
    }

    /// A file that was read while it was prepared is not read again, but its parts are still compared.
    func testAFileThatChangedAfterItWasReadIsNotSent() async throws {
        let setup = try setup(known: true), console = setup.console
        try Fake.bytes(4_700_000, seed: 99).write(to: setup.urls[0])
        let work = Task { try await setup.source.run() }
        _ = try? await console.stop.run {
            let command = try console.call(console.ports.command)
            try console.approve(command)
            _ = try console.fetch(44, over: console.call(console.ports.data))
        }
        do { try await work.value; XCTFail("changed file") } catch LinkError.declined(let why) { XCTAssertTrue(why.contains("changed")) }
        let shorter = try self.setup(known: true)
        try Fake.bytes(4_000, seed: 0).write(to: shorter.urls[0])
        do { try await shorter.source.run(); XCTFail("shorter file") } catch LinkError.declined(let why) { XCTAssertTrue(why.contains("changed")) }
    }

    /// Sends everything, then ends the way `goodbye` says.
    private func finish(_ setup: Setup, goodbye: @escaping @Sendable (_ command: LinkChannel, _ data: LinkChannel) throws -> Void) async throws {
        let console = setup.console
        let work = Task { try await setup.source.run() }
        try await console.stop.run {
            let command = try console.call(console.ports.command)
            try console.approve(command)
            let data = try console.call(console.ports.data)
            XCTAssertEqual(try console.fetch(44, over: data).files.count, setup.files.count)
            try goodbye(command, data)
        }
        try await work.value
    }

    func testAGoodbyeOnTheOtherConnectionCounts() async throws {
        try await finish(try setup()) { command, data in
            data.socket.close()
            var wait = LinkWait(5)
            let end = try command.ask(0xB3, Data(), &wait)
            XCTAssertEqual(try command.answer(to: 0xB3, end, limit: 0, &wait).result, 0)
        }
    }

    func testNoGoodbyeIsNotASuccess() async throws {
        do {
            try await finish(try setup()) { command, data in
                data.socket.close()
                command.socket.close()
            }
            XCTFail("nobody confirmed it")
        } catch LinkError.broken(let why) { XCTAssertTrue(why.contains("did not confirm")) }
    }

    func testAnotherPS5UserGetsNothing() async throws {
        let setup = try setup(), console = setup.console
        console.user = Data(repeating: 9, count: 32)
        let work = Task { try await setup.source.run() }
        _ = try? await console.stop.run { try console.approve(console.call(console.ports.command)) }
        do { try await work.value; XCTFail("wrong user") } catch LinkError.declined(let why) { XCTAssertTrue(why.contains("not the one you paired with")) }
    }

    func testNothingIsSentWithoutApproval() async throws {
        let setup = try setup(), console = setup.console
        let work = Task { try await setup.source.run() }
        _ = try? await console.stop.run { _ = try console.fetch(44, over: console.call(console.ports.data)) }
        do { try await work.value; XCTFail("not approved") } catch LinkError.declined {}
        XCTAssertFalse(setup.heard.all.contains(.underway(44)))
    }

    func testABreakInTheMiddleIsAnError() async throws {
        let setup = try setup(sizes: [24_000_000, 300]), console = setup.console
        let work = Task { try await setup.source.run() }
        try await console.stop.run {
            let command = try console.call(console.ports.command)
            try console.approve(command)
            let data = try console.call(console.ports.data)
            _ = try console.fetch(44, over: data, stopAfter: 1)
            data.socket.close()
        }
        do { try await work.value; XCTFail("broke off") } catch let error as LinkError {
            XCTAssertTrue(error.hungUp)
            XCTAssertTrue(error.localizedDescription.contains("at most 0 of 2"), error.localizedDescription)
        }
    }

    func testReadingCanStopAnywhere() throws {
        let url = try Fake.folder().appendingPathComponent("a"), size = 9 * LinkCipher.block + 5
        try Fake.bytes(size).write(to: url)
        let blocks = try LinkChecksum.hash(of: url, stop: LinkStop()).blocks
        for taken in 0...blocks.count {
            let reader = try LinkFileReader(url, blocks: blocks, size: UInt64(size)) { $0 }
            for _ in 0..<taken { _ = try reader.next() }
            reader.finish()
        }
    }

    func testAChangedFileIsNeverSent() async throws {
        let setup = try setup()
        try Fake.bytes(4_700_000, seed: 99).write(to: setup.urls[0])
        do { try await setup.source.run(); XCTFail("changed file") } catch LinkError.declined(let why) { XCTAssertTrue(why.contains("changed")) }
    }

    func testAFileThatChangesWhileSendingStopsTheUpload() async throws {
        let setup = try setup(), console = setup.console
        let work = Task { try await setup.source.run() }
        _ = try? await console.stop.run {
            let command = try console.call(console.ports.command)
            try console.approve(command)
            try Fake.bytes(4_700_000, seed: 99).write(to: setup.urls[0])
            _ = try console.fetch(44, over: console.call(console.ports.data))
        }
        do { try await work.value; XCTFail("changed file") } catch LinkError.declined(let why) { XCTAssertTrue(why.contains("changed")) }
    }

    func testLostConnectionsBeforeTheSavesDoNoHarm() async throws {
        let setup = try setup(sizes: [10])
        try await finish(setup) { _, data in
            var wait = LinkWait(5)
            let end = try data.ask(0xB3, Data(), &wait)
            XCTAssertEqual(try data.answer(to: 0xB3, end, limit: 0, &wait).result, 0)
        }
    }

    func testStoppingAnUploadReturnsQuickly() async throws {
        let setup = try setup()
        let work = Task { try await setup.source.run() }
        try await Task.sleep(nanoseconds: 500_000_000)
        let started = Date()
        work.cancel()
        do { try await work.value; XCTFail("should stop") } catch is CancellationError {}
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        // The ports are free again at once.
        let again = try LinkSocket.listener(on: .v4(Fake.home), port: setup.console.ports.command, stop: LinkStop())
        again.close()
    }

    // MARK: Pairing

    func testPairingKeepsTheRequestUntilTheKeysArrive() async throws {
        var ports = LinkPorts()
        ports.command = try freePort()
        ports.search = try freePort(datagram: true)
        var pairing = LinkPairing()
        pairing.ports = ports
        let console = FakeReceiver(ports), heard = Heard(), ready = pairing
        // The PS5 has already hung up when the keys arrive.
        let slow: LinkKeySource = { caller, listener in
            try await Task.sleep(nanoseconds: 700_000_000)
            return try Fake.keys(caller, listener)
        }
        let work = Task { try await ready.pair(with: Fake.console, from: Fake.route, keys: slow, news: heard.reporter) }
        try await console.stop.run {
            XCTAssertTrue(try XCTUnwrap(console.search("SRCH")).contains("host-name:GarlicTransfer Pairing\n"))
            let command = try console.call(console.ports.command)
            var wait = LinkWait(5)
            _ = try command.ask(0x91, console.approval, &wait)
            command.socket.close()
        }
        let user = try await work.value
        XCTAssertEqual(user, Fake.user)
        XCTAssertTrue(heard.heard("Choose GarlicTransfer Pairing there"))
    }

    func testPairingRefusesAnotherPS5() async throws {
        var ports = LinkPorts()
        ports.command = try freePort()
        ports.search = try freePort(datagram: true)
        var pairing = LinkPairing()
        pairing.ports = ports
        let console = FakeReceiver(ports), ready = pairing, heard = Heard()
        let other = LinkConsole(address: Fake.home, name: "", hostID: "000000000001", firmware: "13600007")
        let work = Task { try await ready.pair(with: other, from: Fake.route, keys: Fake.source, news: heard.reporter) }
        try await console.stop.run {
            let command = try console.call(console.ports.command)
            var wait = LinkWait(5)
            _ = try command.ask(0x91, console.approval, &wait)
        }
        do { _ = try await work.value; XCTFail("another PS5") } catch LinkError.declined {}
    }

    // MARK: Being found

    /// A PS5 that is told twice shows two entries, so there is one answer to each question and nothing else.
    func testAnswersOnlyWhenAsked() async throws {
        let ps5 = try LinkSocket.mailbox(on: Fake.home, port: 0, stop: LinkStop()), heard = Heard()
        defer { ps5.close() }
        var ports = LinkPorts()
        ports.command = try freePort()
        ports.data = try freePort()
        ports.search = try freePort(datagram: true)
        let porch = LinkPorch(console: Fake.console, route: Fake.route, name: "GarlicTransfer", ports: ports)
        try porch.open()
        for _ in 0..<2 {
            let early = try await porch.stop.run { try ps5.message(LinkWait(0.5)) }
            XCTAssertNil(early, "nobody asked")
            ps5.post(Data("SRCH * HTTP/1.1\n".utf8), to: .v4(Fake.home), port: ports.search)
            let words = try await porch.stop.run { try ps5.message(LinkWait(2)) }
            XCTAssertTrue(try XCTUnwrap(words).text.contains("host-name:GarlicTransfer\n"))
        }
        // Whoever comes later hears of it, too.
        porch.attend({ news, _ in heard.reporter(.detail("\(news)")) })
        XCTAssertEqual(heard.all, [.detail("seen")])
        await porch.shut()
    }

    func testAPorchThatWasOpenBeforeIsTakenOver() async throws {
        let setup = try setup(preparing: 0.5, known: true), console = setup.console
        let porch = LinkPorch(console: Fake.console, route: Fake.route, name: "GarlicTransfer", ports: console.ports)
        try porch.open()
        try await console.stop.run { XCTAssertNotNil(try console.search("SRCH")); XCTAssertNotNil(try console.search("LAUNCH4")) }
        // The PS5 comes before anybody pressed the button. It has to wait.
        let early = Task { try await console.stop.run { try console.call(console.ports.command) } }
        try await Task.sleep(nanoseconds: 300_000_000)
        let source = LinkSource(console: Fake.console, route: Fake.route, user: Fake.user, upload: setup.ready, name: "GarlicTransfer", ports: console.ports, porch: porch, keys: Fake.source, news: setup.heard.reporter) { _, _ in }
        source.powerPause = 0.05
        source.farewell = 1
        let work = Task { try await source.run() }, command = try await early.value
        try await console.stop.run {
            try console.approve(command)
            let data = try console.call(console.ports.data)
            XCTAssertEqual(try console.fetch(44, over: data).files, setup.files)
            var wait = LinkWait(5)
            let end = try data.ask(0xB3, Data(), &wait)
            XCTAssertEqual(try data.answer(to: 0xB3, end, limit: 0, &wait).result, 0)
        }
        try await work.value
        XCTAssertTrue(setup.heard.heard("Your PS5 chose this \(Here.device)"))
        XCTAssertTrue(setup.heard.all.contains { if case .detail(let words) = $0 { return words.hasPrefix("Seconds: ") && words.contains("agreed") && words.contains("all sent") } else { return false } })
        // The ports are free again at once.
        try LinkSocket.listener(on: .v4(Fake.home), port: console.ports.data, stop: LinkStop()).close()
    }

    /// Some PS5s never come over the first address they are given.
    func testAPS5ThatDoesNotComeGetsAnotherAddress() throws {
        let state = LinkSendState()
        state.patience = 0.01
        func ask() -> Int { usleep(20_000); return state.offer(of: 3) }
        XCTAssertEqual([ask(), ask(), ask(), ask(), ask(), ask()], [0, 0, 1, 2, 0, 1])
        state.arrive()
        XCTAssertEqual([ask(), ask()], [1, 1], "it came, so this is the one")
        let quick = LinkSendState()
        XCTAssertEqual((0..<5).map { _ in quick.offer(of: 3) }, [0, 0, 0, 0, 0], "asking twice in a row is normal")
    }

    func testKnowsAddressesOfTheInternet() {
        XCTAssertTrue(LinkNetwork.isGlobal(Data(hexText: "20010db8000000000000000000000001")!))
        for other in ["fe80000000000000021122fffe334455", "fd120000000000000000000000000001", "00000000000000000000000000000001"] { XCTAssertFalse(LinkNetwork.isGlobal(Data(hexText: other)!)) }
    }

    // MARK: Finding

    func testTheFinderReadsTheIPv6AddressOfThePS5() async throws {
        let stop = LinkStop(), box = try LinkSocket.mailbox(on: Fake.home, port: 0, stop: stop)
        var finder = LinkFinder()
        finder.port = box.port
        let side = Task { try await stop.run {
            let question = try XCTUnwrap(box.message(LinkWait(5)))
            XCTAssertTrue(question.text.hasPrefix("LAUNCH4 * HTTP/1.1\n"))
            box.post(Data("HTTP/1.1 200 Ok\nhost-id:1\nhost-address:fe80000400000000021122fffe334455\n".utf8), to: .v4(question.from), port: question.port)
        } }
        let route = LinkRoute(interface: "en0", local: Fake.home, mask: 0xFF00_0000, linkLocal: Data(count: 16), scope: 4)
        let address = try await finder.prepare(Fake.console, from: route, stop: stop)
        XCTAssertEqual(address, .v6(Data(hexText: "fe80000000000000021122fffe334455")!, 4))
        try await side.value
    }
}

final class Counted: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(UInt64, UInt64)] = []
    func add(_ done: UInt64, _ total: UInt64) { lock.lock(); items.append((done, total)); lock.unlock() }
    var last: (UInt64, UInt64)? { lock.lock(); defer { lock.unlock() }; return items.last }
}
