import Foundation
import XCTest
@testable import GarlicCore

final class CloudTests: XCTestCase {
    private let game = "PPSA12345", account = "0102030405060708"
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func image(_ name: String, _ size: Int, _ fill: UInt8) throws -> (name: String, file: URL) {
        var bytes = Data(repeating: fill, count: size)
        bytes[0] = 2
        bytes.replaceSubrange(0x800..<0x808, with: Data("pfsSKKey".utf8))
        let file = folder.appendingPathComponent("in-" + name)
        try bytes.write(to: file)
        return (name, file)
    }
    private func whole(_ parts: URL, _ count: Int) throws -> Data { try (0..<count).reduce(into: Data()) { $0 += try Data(contentsOf: parts.appendingPathComponent(CloudFile.partName($1))) } }

    func testARoundTripInParts() throws {
        let saves = [try image("sdimg_one", 5000, 1), try image("sdimg_two", 9001, 2)], parts = folder.appendingPathComponent("parts")
        let head = try CloudFile.head(saves, game: game, account: account.uppercased()), size = try CloudFile.write(head, saves.map(\.file), into: parts, part: 4096)
        XCTAssertEqual(size, try CloudFile.size(head))
        XCTAssertEqual(CloudFile.parts(size, 4096), try FileManager.default.contentsOfDirectory(atPath: parts.path).count)
        let all = try whole(parts, CloudFile.parts(size, 4096))
        XCTAssertEqual(Int64(all.count), size)
        // Exactly what GarlicTransfer for Mac and PC expects.
        XCTAssertEqual(all.prefix(4), Data("GS1!".utf8))
        let length = all[4..<8].reduce(0) { $0 << 8 | Int($1) }, words = try JSONSerialization.jsonObject(with: all[8..<8 + length]) as? [String: Any]
        XCTAssertEqual(words?["title"] as? String, game)
        XCTAssertEqual(words?["owner"] as? String, "44b89446afe2a5bc40d74a2197be17081004f8f95d81b8446652614cd53290c5")
        XCTAssertEqual((words?["files"] as? [[String: Any]])?.map { $0["name"] as? String }, ["sdimg_one", "sdimg_two"])

        let file = folder.appendingPathComponent("all")
        try all.write(to: file)
        let back = try CloudFile.unpack(file, game: game, into: folder.appendingPathComponent("out"))
        XCTAssertEqual(back.map(\.name), ["sdimg_one", "sdimg_two"])
        for (save, before) in zip(back, saves) {
            XCTAssertEqual(try Data(contentsOf: save.file), try Data(contentsOf: before.file))
            XCTAssertEqual(save.sha256, try LinkFile.read(before.file).sha256)
        }
    }

    func testWhatIsWrongIsRefused() throws {
        let saves = [try image("sdimg_one", 5000, 1)], parts = folder.appendingPathComponent("parts")
        let head = try CloudFile.head(saves, game: game, account: account)
        _ = try CloudFile.write(head, saves.map(\.file), into: parts)
        let good = try whole(parts, 1), file = folder.appendingPathComponent("all"), out = folder.appendingPathComponent("out")
        func refuse(_ bytes: Data, game: String? = nil, line: UInt = #line) throws {
            try? FileManager.default.removeItem(at: file)
            try bytes.write(to: file)
            XCTAssertThrowsError(try CloudFile.unpack(file, game: game ?? self.game, into: out), line: line)
            XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), line: line)
        }
        var turned = good
        turned[good.count - 100] ^= 1
        try refuse(turned)
        try refuse(good.dropLast())
        try refuse(good + Data([0]))
        try refuse(Data("PK".utf8) + good)
        try refuse(good, game: "PPSA99999")
        XCTAssertTrue(head.belongs(to: account))
        XCTAssertFalse(head.belongs(to: "1111111111111111"))
        XCTAssertThrowsError(try CloudFile.head(saves, game: "CUSA12345", account: account))
        XCTAssertThrowsError(try CloudFile.head([("../one", saves[0].file)], game: game, account: account))
        XCTAssertThrowsError(try CloudFile.head(saves + saves, game: game, account: account))
        XCTAssertNil(try CloudFile.head(good.prefix(20)))
    }

    func testTheListOfBackups() async throws {
        let id = String(repeating: "a", count: 32), other = String(repeating: "b", count: 32)
        let client = FakeGarlic.client { _, _, _ in .json("""
        {"write": true, "backups": [
          {"id": "\(id)", "title_id": "PPSA12345", "name": "PPSA12345-edited-4-saves.gsbackup", "size_bytes": 2000000000, "state": "ready", "created_at": "2026-12-28T10:41:00.123Z"},
          {"id": "\(other)", "title_id": "PPSA12345", "name": "PPSA12345.gsbackup", "size_bytes": 5, "state": "ready", "created_at": "2026-12-29T10:41:00+00:00"},
          {"id": "\(id)", "title_id": "CUSA12345", "name": "CUSA12345.gsbackup", "size_bytes": 5, "state": "ready", "created_at": "2026-12-29T10:41:00Z"},
          {"id": "\(id)", "title_id": "PPSA12345", "name": "a.zip", "size_bytes": 5, "state": "ready", "created_at": "2026-12-29T10:41:00Z"},
          {"id": "\(id)", "title_id": "PPSA12345", "name": "PPSA12345.gsbackup", "size_bytes": 5, "state": "uploading", "created_at": "2026-12-29T10:41:00Z"},
          {"id": 7}, "nothing"]}
        """) }
        let shelf = try await client.cloudShelf(), list = shelf?.backups
        XCTAssertEqual(shelf?.used, 2_000_000_020, "what is not listed takes room too")
        XCTAssertEqual(shelf?.count, 5)
        XCTAssertEqual(list?.map(\.id), [other, id])
        XCTAssertEqual(list?.map(\.content), [nil, .edited])
        XCTAssertEqual(list?.map(\.saves), [nil, 4])
        XCTAssertEqual(list?.last?.date, ISO8601DateFormatter().date(from: "2026-12-28T10:41:00Z"))
        XCTAssertEqual(CloudBackup.name("PPSA12345", .edited, 4), list?.last?.name)
        XCTAssertEqual(FakeGarlic.requests[0].request.value(forHTTPHeaderField: "X-Worker-Key"), "the-key")

        let nobody = try await FakeGarlic.client { _, _, _ in .json(#"{"write": false, "backups": []}"#) }.cloudShelf()
        XCTAssertNil(nobody)
        let unknown = try await FakeGarlic.client { _, _, _ in .json("{}", 404) }.cloudShelf()
        XCTAssertNil(unknown)
    }

    func testHowFullTheCloudIs() {
        func space(_ used: Int64) -> CloudSpace { CloudSpace(count: 1, used: used) }
        XCTAssertEqual(space(6_200_000_000).left, 18_800_000_000)
        XCTAssertEqual(space(6_200_000_000).percent, 25)
        XCTAssertFalse(space(19_999_999_999).isTight)
        XCTAssertTrue(space(20_000_000_000).isTight)
        XCTAssertEqual([0, 5, 24_999_999_999, 25_000_000_000, 26_000_000_000].map { space($0).percent }, [0, 1, 99, 100, 100])
        XCTAssertEqual(space(26_000_000_000).left, 0)
        XCTAssertEqual([0, 5, 250_000_000, 6_200_000_000].map { space($0).inWords }, ["0%", "less than 1%", "1%", "25%"])
    }

    func testANewBackup() async throws {
        let id = String(repeating: "c", count: 32), size = Int64(CloudFile.part) + 1
        let good = FakeGarlic.client { request, body, _ in
            guard request.url!.path == "/api/v1/cloud/start" else { return .json("{\"ok\": true}") }
            let asked = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
            XCTAssertEqual(asked?["title_id"] as? String, "PPSA12345")
            XCTAssertEqual(asked?["size"] as? Int, Int(size))
            return .json("{\"id\": \"\(id)\", \"part_size\": 33554432, \"urls\": [\"https://storage.test/pilot/\(id)?n=1\", \"https://storage.test/pilot/\(id)?n=2\"]}")
        }
        let plan = try await good.startCloud("PPSA12345-edited-4-saves.gsbackup", game: "PPSA12345", size: size)
        XCTAssertEqual(plan.id, id)
        XCTAssertEqual(plan.places.map(\.query), ["n=1", "n=2"])
        try await good.finishCloud(id)
        XCTAssertEqual(FakeGarlic.count("/api/v1/cloud/finish"), 1)

        // Nothing goes to an address without encryption, and the unfinished backup is deleted again.
        for wrong in ["http://storage.test/pilot/\(id)", "https://me@storage.test/pilot/\(id)", "https://storage.test/other"] {
            let bad = FakeGarlic.client { request, _, _ in request.url!.path == "/api/v1/cloud/start" ? .json("{\"id\": \"\(id)\", \"part_size\": 33554432, \"urls\": [\"\(wrong)\", \"\(wrong)\"]}") : .json("{\"ok\": true}") }
            do { _ = try await bad.startCloud("a.gsbackup", game: "PPSA12345", size: size); XCTFail(wrong) } catch {}
            XCTAssertEqual(FakeGarlic.count("/api/v1/cloud/delete"), 1)
        }
    }

    func testTheLineOfATransfer() {
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary) }
        XCTAssertEqual(TransferWords.left(1), "about 1 second left")
        XCTAssertEqual(TransferWords.left(7), "about 7 seconds left")
        XCTAssertEqual(TransferWords.left(28), "about 30 seconds left")
        XCTAssertEqual(TransferWords.left(89), "about 90 seconds left")
        XCTAssertEqual(TransferWords.left(95), "about 2 minutes left")
        XCTAssertEqual(TransferWords.left(360), "about 6 minutes left")
        XCTAssertEqual(TransferWords.left(7200), "about 2 hours left")
        XCTAssertEqual(TransferWords.line(309 << 20, 498 << 20, speed: 7 * 1_048_576, left: 28, size), "309 of 498 MB, 7 MB/s, about 30 seconds left")
        XCTAssertEqual([1, 7, 28, 89, 95, 7200].map { TransferWords.left($0, short: true) }, ["1 s left", "7 s left", "30 s left", "90 s left", "2 min left", "2 h left"])
        XCTAssertEqual(TransferWords.line(309 << 20, 498 << 20, speed: 7 * 1_048_576, left: 28, short: true, size), "309 of 498 MB, 7 MB/s, 30 s left")
        XCTAssertEqual(TransferWords.line(0, 498 << 20, speed: nil, left: nil, { "\($0 >> 20) MB" }), "0 of 498 MB")
    }
}

final class SmallThingsTests: XCTestCase {
    func testErrorCodes() {
        for text in ["CE-108255-1", "ce-108255-1", " ce1082551 ", "CE 108255 1"] { XCTAssertEqual(PS5ErrorCode.read(text), "CE-108255-1", text) }
        XCTAssertEqual(PS5ErrorCode.read("nw-102264"), "NW-102264")
        XCTAssertEqual(PS5ErrorCode.read("NP-34957-8"), "NP-34957-8")
        for text in ["", "CE", "1082551", "CE-10", "CE-108255-11", "hello"] { XCTAssertNil(PS5ErrorCode.read(text), text) }
        XCTAssertEqual(PS5ErrorCode.page("CE-108255-1")?.absoluteString, "https://garlicsaves.com/tools/error-lookup?q=CE-108255-1&platform=all")
    }
    func testANewFileInASave() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("add-" + UUID().uuidString), save = root.appendingPathComponent("save"), files = FileManager.default
        defer { try? files.removeItem(at: root) }
        for path in ["one.dat", "data/slot.bin", "sce_sys/param.sfo"] {
            let file = save.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("old".utf8).write(to: file)
        }
        XCTAssertEqual(SaveFiles.folders(try SaveFiles.list(save, changes: [])), ["", "data"])
        let new = root.appendingPathComponent("two.dat"), staging = root.appendingPathComponent("staging")
        try Data("new".utf8).write(to: new)
        try SaveFiles.add(new, to: "data", in: save, staging: staging)
        XCTAssertEqual(try String(contentsOf: save.appendingPathComponent("data/two.dat"), encoding: .utf8), "new")
        try SaveFiles.add(new, to: "", in: save, staging: staging)
        XCTAssertTrue(files.fileExists(atPath: save.appendingPathComponent("two.dat").path))
        XCTAssertTrue(files.fileExists(atPath: new.path))
        XCTAssertThrowsError(try SaveFiles.add(new, to: "sce_sys", in: save, staging: staging))
        XCTAssertThrowsError(try SaveFiles.add(new, to: "../out", in: save, staging: staging))
        XCTAssertThrowsError(try SaveFiles.add(save, to: "", in: save, staging: staging))
    }
}
