import Foundation
import XCTest
import SQLite3
@testable import GarlicCore

final class RoundTripTests: XCTestCase {
    static func database(_ statements: [String]) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var db: OpaquePointer?
        sqlite3_open(url.path, &db)
        for text in statements { XCTAssertEqual(sqlite3_exec(db, text, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db))) }
        sqlite3_close(db)
        return try Data(contentsOf: url)
    }
    static let uid = 0x1A2B3C4D
    static func ps5List() throws -> Data {
        try database([
            "CREATE TABLE user_info_tbl(user_id INTEGER,user_name TEXT,online_id TEXT,uuid TEXT,login TEXT,account_id INTEGER,a,b,c,d,e,f,g,h)",
            "INSERT INTO user_info_tbl VALUES(\(uid),'Moo','moo_online','','moo@login',1311768467463790320,0,0,0,0,0,0,0,0)",
            "INSERT INTO user_info_tbl VALUES(-5,'Other','x','','y',0,0,0,0,0,0,0,0,0)",
            "CREATE TABLE dir_entry_info_tbl(id INTEGER,path TEXT,x,target_type INTEGER,y,z,w,actual_size INTEGER,transfer_size INTEGER,required_size INTEGER,v)",
            "INSERT INTO dir_entry_info_tbl VALUES(44,'/user/home/1a2b3c4d/savedata_prospero/PPSA12345/',1,3,0,'','',4700300,1,1,0)",
            "INSERT INTO dir_entry_info_tbl VALUES(45,'/user/home/1a2b3c4d/savedata_prospero/PPSA99999',1,3,0,'','',10,1,1,0)",
            "INSERT INTO dir_entry_info_tbl VALUES(46,'/user/home/1a2b3c4d/savedata/CUSA99999',1,2,0,'','',10,1,1,0)",
            "INSERT INTO dir_entry_info_tbl VALUES(47,'/user/home/../../etc/PPSA99999',1,3,0,'','',10,1,1,0)",
            "CREATE TABLE users_savedata_tbl(user_id,title_id,t2,size,bu_size,a,b,c,d)",
            "INSERT INTO users_savedata_tbl VALUES(\(uid),'PPSA12345','PPSA12345',1,1,1,1,0,1)",
            "CREATE TABLE app_info_tbl(a)", "CREATE TABLE app_service_ac_tbl(a)", "CREATE TABLE app_service_fgc_tbl(a)", "CREATE TABLE capture_info_tbl(a)"])
    }

    func testListReading() throws {
        let list = try PS5List(Self.ps5List())
        XCTAssertEqual(list.games.map(\.id), [44, 45])
        XCTAssertEqual(list.games[0].size, 4_700_300)
        XCTAssertEqual(list.games[0].user.id, "1a2b3c4d")
        XCTAssertEqual(list.games[0].user.name, "Moo")
        XCTAssertEqual(list.games[0].game, "PPSA12345")
        XCTAssertEqual(list.users.map(\.id), ["1a2b3c4d", "fffffffb"])
        XCTAssertEqual(list.users[0].account, "f0debc9a78563412")
        XCTAssertNil(list.users[1].account)
        XCTAssertThrowsError(try PS5List(Data("SQLite format 3\0nonsense".utf8)))
    }

    /// Stands in for GarlicSaves.
    private struct Keys: SessionKeyMaker {
        func sessionKeys(caller: Data, listener: Data, news: @escaping @Sendable (String) async -> Void) async throws -> LinkKeys { try Fake.keys(caller, listener) }
    }
    private func api() -> Keys { Keys() }
    private final class Box: @unchecked Sendable { var files: [PS5File] = []; var lines: [String] = []; var moved: [Int64] = []; var round = 0 }

    func testThereAndBack() async throws {
        let root = try Fake.folder(), downloads = root.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let ps5 = try FakeSender()
        ps5.list = try Self.ps5List()
        let inside = "/user/home/1a2b3c4d/savedata_prospero/PPSA12345"
        ps5.files = [(inside + "/sdimg_SAVE0", Fake.bytes(4_700_000, seed: 1)), (inside + "/sdimg_sce_bu_SAVE0", Fake.bytes(300, seed: 2))]
        let side = ps5.run(), box = Box()
        let located = NearbyPS5(host: "5c843cc6d727", address: "127.0.0.1", name: "PS5", firmware: "13600007")
        try await PS5Transfers.getSaves(from: located, at: .init(console: Fake.console, route: Fake.route, ports: ps5.ports), approval: Fake.user, hardware: 3, into: downloads, memory: root.appendingPathComponent("ps5"), api: api(),
            report: { box.lines.append($0) }, progress: { done, _ in box.moved.append(done) },
            choose: { entries, users in
                box.round += 1
                XCTAssertEqual(users.count, 2)
                XCTAssertEqual(entries.map(\.id), box.round == 1 ? [44, 45] : [45])
                return box.round == 1 ? [44] : []
            }, arrived: { box.files += $0 }, finish: { true })
        try await side.value
        XCTAssertTrue(ps5.finished)
        XCTAssertEqual(box.files.map(\.name), ["sdimg_SAVE0", "sdimg_sce_bu_SAVE0"])
        XCTAssertEqual(box.files[0].userName, "Moo")
        XCTAssertEqual(box.files[0].user, "1a2b3c4d")
        XCTAssertEqual(box.files[0].console, "5c843cc6d727")
        XCTAssertEqual(box.moved.last, 4_700_300)
        print(box.lines.joined(separator: "\n"))
        for (file, original) in zip(box.files, ps5.files) { XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(file.place)), original.bytes) }
        let manifest = root.appendingPathComponent(box.files[0].place).deletingLastPathComponent().appendingPathComponent(PS5Transfers.Manifest.name)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: manifest.deletingLastPathComponent().path).count, 3)

        // And back, unchanged.
        let memory = try PS5Memory.load("5c843cc6d727", in: root.appendingPathComponent("ps5"))
        XCTAssertEqual(memory.countries["1a2b3c4d"], Data("AU\0".utf8))
        XCTAssertEqual(memory.games, ["PPSA12345", "PPSA99999"])
        let package = try UploadPackage.make([UploadGame(id: "PPSA12345", saves: box.files.map { UploadSave(file: root.appendingPathComponent($0.place), original: $0, untouched: true) }, end: JSONDecoder().decode(PS5Transfers.Manifest.self, from: Data(contentsOf: manifest)).end)],
                                             account: box.files[0].account, memory: memory, in: root.appendingPathComponent("Staging"))
        XCTAssertEqual(package.user, "Moo")
        XCTAssertEqual(package.upload.files.map(\.size), [4_700_000, 300])
        XCTAssertEqual(package.upload.login, "moo@login")
        for (file, original) in zip(package.upload.files, box.files) { XCTAssertEqual(file.record, original.record, "an untouched save goes back as it came") }
        var ports = LinkPorts()
        ports.command = try freePort(); ports.data = try freePort(); ports.search = try freePort(datagram: true)
        let console = FakeReceiver(ports), log = Box(), place = PS5Transfers.Place(console: Fake.console, route: Fake.route, ports: ports), client = api()
        let work = Task { try await PS5Transfers.sendSaves({ package }, to: located, at: place, approval: Fake.user, api: client, report: { log.lines.append($0) }, progress: { done, _ in log.moved.append(done) }) }
        let sent = ps5.files, records = box.files.map(\.record)
        try await console.stop.run {
            var wait = LinkWait(20)
            let command = try console.call(console.ports.command)
            try console.approve(command)
            let data = try console.call(console.ports.data)
            let ask = try data.ask(0xB2, Data(little: UInt32(1)) + Data(little: UInt32(1)), &wait)
            let list = try PS5List(try data.answer(to: 0xB2, ask, limit: 10_000_000, &wait).body)
            XCTAssertEqual(list.games.map(\.id), [44])
            let result = try console.fetch(44, over: data)
            XCTAssertEqual(result.files, Dictionary(uniqueKeysWithValues: sent.map { ($0.path, $0.bytes) }))
            _ = records
            let end = try data.ask(0xB3, Data(), &wait)
            XCTAssertEqual(try data.answer(to: 0xB3, end, limit: 0, &wait).result, 0)
        }
        try await work.value
        print(log.lines.joined(separator: "\n"))
        XCTAssertEqual(log.moved.last, 4_700_300)
    }

    func testABrokenGameLeavesNothingBehind() async throws {
        let root = try Fake.folder(), ps5 = try FakeSender()
        ps5.list = try Self.ps5List(); ps5.breaksOff = true
        ps5.files = [("/user/home/1a2b3c4d/savedata_prospero/PPSA12345/a", Fake.bytes(4_700_000))]
        let side = ps5.run()
        let located = NearbyPS5(host: "5c843cc6d727", address: "127.0.0.1", name: "PS5", firmware: "13600007")
        do {
            try await PS5Transfers.getSaves(from: located, at: .init(console: Fake.console, route: Fake.route, ports: ps5.ports), approval: Fake.user, hardware: 3, into: root, memory: root.appendingPathComponent("ps5"), api: api(),
                report: { _ in }, progress: { _, _ in }, choose: { _, _ in [44] }, arrived: { _ in XCTFail("nothing arrived") }, finish: { false })
            XCTFail("broke")
        } catch let error as LinkError { XCTAssertTrue(error.hungUp) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["ps5"])
        ps5.stop.stop(); _ = try? await side.value
    }

    private func original(_ name: String, _ bytes: Data, entry: UInt32 = 44) throws -> PS5File {
        PS5File(id: UUID(), name: name, game: "PPSA12345", user: "1a2b3c4d", userName: "Moo", account: nil, console: "5c843cc6d727", session: UUID(), arrived: Date(), folder: "", size: UInt64(bytes.count), sum: "",
                record: try PS5Record.new(entry: entry, path: "/user/home/1a2b3c4d/savedata_prospero/PPSA12345/" + name, size: UInt64(bytes.count), saved: Date(timeIntervalSince1970: 1_700_000_000)))
    }
    private func image(_ seed: Int, _ size: Int = 5000) -> Data {
        var bytes = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* seed) })
        bytes[0] = 2
        bytes.replaceSubrange(0x800..<0x808, with: Data("pfsSKKey".utf8))
        return bytes
    }
    private let account = "f0debc9a78563412"

    func testChangedNewAndForeignSaves() throws {
        let root = try Fake.folder(), memory = PS5Memory(list: try Self.ps5List(), games: ["PPSA12345"])
        func file(_ name: String, _ bytes: Data) throws -> URL {
            let place = root.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try bytes.write(to: place.appendingPathComponent(name))
            return place.appendingPathComponent(name)
        }
        let staging = root.appendingPathComponent("Staging")
        // The entry had another number when the save was fetched.
        let old = try original("sdimg_SAVE0", image(3), entry: 9)
        let package = try UploadPackage.make([UploadGame(id: "PPSA12345", saves: [UploadSave(file: file("sdimg_save0", image(5, 6000)), original: old), UploadSave(file: file("sdimg_sce_bu_NEW", image(7)), original: nil)])], account: account.uppercased(), memory: memory, in: staging)
        XCTAssertEqual(package.upload.games.map(\.entry), [44])
        XCTAssertEqual(package.upload.files.map(\.name), ["sdimg_SAVE0", "sdimg_sce_bu_NEW"])
        XCTAssertTrue(PS5Record.isEnd(package.upload.games[0].end, of: 44))
        XCTAssertEqual(PS5Record.saved(package.upload.files[0].record), Date(timeIntervalSince1970: 1_700_000_000))
        let place = root.appendingPathComponent("look")
        try package.upload.catalogue.write(to: place)
        let list = try SmallDatabase(place)
        XCTAssertEqual(try list.run("SELECT size, bu_size FROM users_savedata_tbl").map(\.values), [[.number(11_000), .number(5000)]])
        XCTAssertEqual(try list.run("SELECT id, actual_size, transfer_size, required_size FROM dir_entry_info_tbl").map(\.values), [[.number(44), .number(11_000), .number(11_000), .number(11_000)]])
        let person = try list.run("SELECT * FROM user_info_tbl")
        XCTAssertEqual(person.count, 1)
        XCTAssertEqual(Array(person[0].values[4...13]), [.text("moo@login"), .number(1_311_768_467_463_790_320), .number(0), .text("np"), .number(1), .number(1), .number(0), .number(0), .number(1), .number(1)])

        // A game this PS5 has no saves of.
        let far = try UploadPackage.make([UploadGame(id: "PPSA00777", saves: [UploadSave(file: file("sdimg_x", image(3)), original: nil)])], account: account, memory: memory, in: staging)
        XCTAssertEqual(far.upload.games.map(\.entry), [0x10000])
        XCTAssertEqual(try PS5List(far.upload.catalogue).games.map(\.folder), ["/user/home/1a2b3c4d/savedata_prospero/PPSA00777/"])
        XCTAssertEqual(far.upload.files[0].path, "/user/home/1a2b3c4d/savedata_prospero/PPSA00777/sdimg_x")

        // Three games at once: one the PS5 knows, two it does not. Every one keeps its own number, sizes and folder.
        let some = try [UploadGame(id: "PPSA00777", saves: [UploadSave(file: file("sdimg_x", image(3)), original: nil)]), UploadGame(id: "PPSA12345", saves: [UploadSave(file: file("sdimg_SAVE0", image(5, 6000)), original: old)]),
                        UploadGame(id: "PPSA00888", saves: [UploadSave(file: file("sdimg_x", image(3, 7000)), original: nil), UploadSave(file: file("sdimg_sce_bu_x", image(3)), original: nil)])]
        let three = try UploadPackage.make(some, account: account, memory: memory, in: staging)
        XCTAssertEqual(three.upload.games.map(\.entry), [0x10000, 44, 0x10001])
        XCTAssertEqual(three.upload.games.map(\.files.count), [1, 1, 2])
        XCTAssertEqual(three.upload.games.map(\.name), ["Game PPSA00777", "Game PPSA12345", "Game PPSA00888"])
        XCTAssertTrue(three.upload.games.allSatisfy { game in PS5Record.isEnd(game.end, of: game.entry) && game.files.allSatisfy { (try? LinkFileRecord($0.record).entry) == game.entry } })
        let seen = try PS5List(three.upload.catalogue)
        XCTAssertEqual(seen.games.map(\.id), [44, 0x10000, 0x10001])
        XCTAssertEqual(seen.games.map(\.size), [6000, 5000, 12_000])
        XCTAssertEqual(seen.users.count, 1)
        let third = root.appendingPathComponent("three")
        try three.upload.catalogue.write(to: third)
        XCTAssertEqual(try SmallDatabase(third).run("SELECT title_id, size, bu_size FROM users_savedata_tbl ORDER BY title_id").map(\.values), [[.text("PPSA00777"), .number(5000), .number(0)], [.text("PPSA00888"), .number(12_000), .number(5000)], [.text("PPSA12345"), .number(6000), .number(0)]])

        let before = try FileManager.default.contentsOfDirectory(atPath: staging.path).count
        XCTAssertThrowsError(try UploadPackage.make([some[0], some[0]], account: account, memory: memory, in: staging))
        let wrong: [([UploadSave], String?, String)] = [
            ([UploadSave(file: try file("sdimg_other", image(3)), original: old)], account, "does not belong"),
            ([UploadSave(file: try file("sdimg_SAVE0", image(3)), original: old, untouched: true)], nil, "damaged"),
            ([UploadSave(file: try file("sdimg_SAVE0", Data(count: 5000)), original: old)], account, "does not belong"),
            ([UploadSave(file: try file("sdimg_SAVE0", image(3)), original: old)], nil, "Choose the account"),
            ([UploadSave(file: try file("sdimg_SAVE0", image(3)), original: old)], "0000000000000001", "another account"),
            ([UploadSave(file: try file("sdimg_x", image(3)), original: nil)], "0000000000000001", "No user of this PS5"),
            ([UploadSave(file: try file("sdimg_x", image(3)), original: nil), UploadSave(file: try file("sdimg_X", image(3)), original: nil)], account, "same place"),
            ([UploadSave(file: try file("x.zip", image(3)), original: nil)], account, "not an encrypted"),
        ]
        for (saves, account, part) in wrong {
            XCTAssertThrowsError(try UploadPackage.make([UploadGame(id: "PPSA12345", saves: saves)], account: account, memory: memory, in: staging)) { XCTAssertTrue($0.localizedDescription.contains(part), $0.localizedDescription) }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path).count, before, "nothing stays behind")
    }
}
