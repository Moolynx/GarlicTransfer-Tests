import Foundation
import XCTest
@testable import GarlicCore

final class GamesTests: XCTestCase {
    func testNamesAndSearch() {
        let names = GameNames(table: "PPSA00001\tGame A\nbad\tline\nPPSA00002\nPPSA00003\tPokémon: The Game\n")
        XCTAssertEqual(names["PPSA00001"], "Game A")
        XCTAssertNil(names["PPSA00002"])
        XCTAssertTrue(WordSearch.finds("game pokemon", in: [names["PPSA00003"]!, "PPSA00003"]))
        XCTAssertTrue(WordSearch.finds("", in: ["x"]))
        XCTAssertFalse(WordSearch.finds("game b", in: ["Game A"]))
    }

    func testVersionsOfAGame() {
        let table = ["PPSA00003\t7\tJP\tゲーム", "PPSA00001\t7\tUS\tGame", "PPSA00002\t7\tEU\tGame", "PPSA00009\t8\tUS\tOther", "PPSA00004\t7\tUS\tGame", "PPSA00004\t9\tUS\tGame", "x\ty"].joined(separator: "\n")
        let catalog = RegionNames(table: table)
        XCTAssertEqual(catalog.alternatives(for: "ppsa00001").map(\.id), ["PPSA00002", "PPSA00003"])
        XCTAssertEqual(catalog.entry(for: "PPSA00003")?.region, .jp)
        XCTAssertNil(catalog.entry(for: "PPSA00004"), "two answers are none")
        XCTAssertEqual(catalog.alternatives(for: "PPSA99999"), [])
    }

    func testMakesTheTableFromThePublicList() throws {
        let list = [("PPSA00001_00", 7, "US", "Game", "UP1-PPSA00001_00-GAME"), ("PPSA00002_00", 7, "EP", "Game", "EP1-PPSA00002_00-GAME"), ("PPSA00003_00", 7, "JP", "Game Soundtrack", "JP-X-Y"), ("PPSA00004_00", 8, "US", "Alone", "UP-X-Y"), ("PPSA00005_00", 7, "HP", "Game", "HP-X-GAMEDEMO")]
        let json = try JSONSerialization.data(withJSONObject: list.map { ["titleId": $0.0, "conceptId": $0.1, "region": $0.2, "name": $0.3, "contentId": $0.4] as [String: Any] } + [["titleId": 5]])
        XCTAssertEqual(try RegionList.table(from: json, fewest: 1), "PPSA00001\t7\tUS\tGame\nPPSA00002\t7\tEU\tGame\n")
        XCTAssertThrowsError(try RegionList.table(from: json, fewest: 3))
    }

    func testHowSureTheAppIs() {
        let names = GameNames(table: "PPSA00001\tGame\nPPSA00002\tgame\nPPSA00003\tゲーム\nPPSA00004\tOther\nPPSA00005\tGame Demo")
        let titles = StoreCovers.read(Data(#"{"PPSA00001":{"concept":"7","name":"Game","locale":"en-US"},"PPSA00003":{"concept":"7","name":"x","locale":"ja-JP"},"PPSA00004":{"concept":"8","name":"Other","locale":"en-US"},"x":{"concept":"1","name":"","locale":""}}"#.utf8))
        XCTAssertEqual(titles.count, 3)
        func match(_ id: String) -> RegionMatch { .compare(id, with: "PPSA00001", names: names, titles: titles) }
        XCTAssertEqual(match("PPSA00002"), .matching)
        XCTAssertEqual(match("PPSA00003"), .unsure, "same number in the store, another name")
        XCTAssertEqual(match("PPSA00004"), .differentGame)
        XCTAssertEqual(match("PPSA00005"), .differentGame)
        XCTAssertEqual(match("PPSA00006"), .unsure)
    }

    func testCovers() {
        let good = "https://image.api.playstation.com/vulcan/a.png"
        XCTAssertNotNil(StoreCovers.picture(good))
        for bad in ["http://image.api.playstation.com/vulcan/a.png", "https://image.api.playstation.com.evil.com/vulcan/a", "https://image.api.playstation.com/other", "https://a@image.api.playstation.com/vulcan/a", "https://image.api.playstation.com:8443/vulcan/a"] { XCTAssertNil(StoreCovers.picture(bad), bad) }
        func page(_ id: String) -> Data {
            Data(#"{"data":{"conceptRetrieve":{"id":"\#(id)","media":[{"role":"SCREENSHOT","type":"IMAGE","url":"\#(good)?s"},{"role":"MASTER","type":"IMAGE","url":"\#(good)?m"},{"role":"PORTRAIT_BANNER","url":"\#(good)?p"},{"role":"MASTER","type":"VIDEO","url":"\#(good)?v"}]}}}"#.utf8)
        }
        XCTAssertEqual(StoreCovers.covers(inStorePage: page("7"), concept: "7").map(\.query), ["p", "m"])
        XCTAssertEqual(StoreCovers.covers(inStorePage: page("8"), concept: "7"), [])
        XCTAssertEqual(StoreCovers.covers(inStorePage: Data(), concept: "7"), [])
    }
}

final class AccountsTests: XCTestCase {
    func testAccountNumbers() {
        XCTAssertTrue(AccountID.valid("0123456789abcDEF"))
        for bad in ["", "0123456789abcde", "0123456789abcdef0", "0123456789abcdeg"] { XCTAssertFalse(AccountID.valid(bad)) }
        XCTAssertEqual(AccountID.reversed("0123456789ABCDEF"), "efcdab8967452301")
        XCTAssertFalse(AccountID.belongsToSomebody("0000000000000000"))
    }

    func testSavedAccounts() throws {
        var saved = AccountBook()
        try saved.save(name: " Anna ", accountID: "0123456789ABCDEF ")
        try saved.save(name: "Ben", accountID: "1111111111111111")
        let anna = saved.accounts[0], ben = saved.accounts[1]
        XCTAssertEqual(anna.name, "Anna")
        XCTAssertEqual(try saved.target(typed: "x"), "0123456789abcdef", "the first one is chosen")
        XCTAssertThrowsError(try saved.save(name: "ánna", accountID: "2222222222222222"))
        XCTAssertThrowsError(try saved.save(name: "Cleo", accountID: "1111111111111111"))
        XCTAssertThrowsError(try saved.save(name: "", accountID: "2222222222222222"))
        XCTAssertThrowsError(try saved.save(name: "Cleo", accountID: "22"))
        try saved.save(id: ben.id, name: "Benno", accountID: ben.accountID)
        XCTAssertEqual(saved.accounts.map(\.name), ["Anna", "Benno"])
        saved.setDefault(ben.id)
        XCTAssertEqual(saved.defaultID, ben.id)
        saved.select(nil)
        XCTAssertThrowsError(try saved.target(typed: "x"))
        XCTAssertEqual(try saved.target(typed: " 3333333333333333"), "3333333333333333")
        let read = try JSONDecoder().decode(AccountBook.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(read.defaultID, ben.id)
        saved.select(ben.id)
        saved.remove(ben.id)
        XCTAssertEqual(saved.selectedID, anna.id)
        XCTAssertEqual(saved.defaultID, anna.id)
    }

    func testUsersOfAPS5() throws {
        // 0x0123456789abcdef in every way the PS5 writes it.
        for user in [PS5User(id: "305419896", name: "Anna", uuid: "0123456789ABCDEF", account: nil), PS5User(id: "0x12345678", name: "Anna", uuid: "", account: "81985529216486895"), PS5User(id: "305419896", name: "Anna", uuid: "0000000000000000", account: "0123456789abcdef")] {
            XCTAssertEqual(user?.id, "12345678")
            XCTAssertEqual(user?.account, "efcdab8967452301")
        }
        XCTAssertEqual(PS5User(id: "-1", name: nil, uuid: nil, account: "-2")?.id, "ffffffff")
        XCTAssertEqual(PS5User(id: "-1", name: nil, uuid: nil, account: "-2")?.account, "feffffffffffffff")
        XCTAssertNil(PS5User(id: "1", name: "x", uuid: nil, account: "0")?.account)
        XCTAssertNil(PS5User(id: "x y", name: "x", uuid: nil, account: nil))
        let anna = PS5User(id: "1", name: "Anna", uuid: "0123456789abcdef", account: nil)!, ben = PS5User(id: "2", name: "Ben", uuid: nil, account: "5")!
        XCTAssertEqual(try PS5User.owner(of: "EFCDAB8967452301", in: [anna, ben]).name, "Anna")
        XCTAssertThrowsError(try PS5User.owner(of: "efcdab8967452301", in: [ben]))
        XCTAssertThrowsError(try PS5User.owner(of: "efcdab8967452301", in: [anna, anna]))
        XCTAssertThrowsError(try PS5User.owner(of: "0000000000000000", in: [anna]))
        XCTAssertEqual(try PS5User.common(["ABCDEF0123456789", "abcdef0123456789"]), "abcdef0123456789")
        XCTAssertThrowsError(try PS5User.common(["abcdef0123456789", "bbcdef0123456789"]))
        XCTAssertThrowsError(try PS5User.common([]))
    }

    func testConsoleNames() {
        XCTAssertEqual(PS5Name.shown("Anna's PS5", privacy: true), "PS5")
        XCTAssertEqual(PS5Name.shown("PS5-123", privacy: true), "PS5-123")
        XCTAssertEqual(PS5Name.shown("Anna's PS5", privacy: false), "Anna's PS5")
    }
}

final class PrivacyTextTests: XCTestCase {
    func testKeysNeverStay() {
        let hidden = PrivacyText.hidden
        XCTAssertEqual(PrivacyText.withoutKeys("sent abc-123-xyz twice: ABC-123-XYZ", known: ["abc", "abc-123-xyz", ""]), "sent \(hidden) twice: \(hidden)")
        for text in ["X-Worker-Key: s3cret", "{\"job_token\":\"s3cret\"}", "authorization=Bearer s3cret", "installation-id = 's3cret'", "Bearer s3cretlongenough", "?device_code=s3cret&x=1", "Password: s3cret"] {
            XCTAssertFalse(PrivacyText.withoutKeys(text).contains("s3cret"), text)
        }
        XCTAssertEqual(PrivacyText.withoutKeys("Uploading 3 of 5"), "Uploading 3 of 5")
    }

    func testPeopleNeverStayEither() {
        let text = PrivacyText.withoutPeople("Anna (anna@example.com) at 192.168.1.20:997 and fe80::1%en0, account 0123456789abcdef, PS5 5C843CC6D727, file /private/var/mobile/x/y z, console 12:05:33", names: ["Anna", "PS5", "x"])
        for part in ["Anna", "example", "192.168", "fe80", "0123", "5C84", "/var/"] { XCTAssertFalse(text.contains(part), part + " in " + text) }
        for part in ["PS5", "console"] { XCTAssertTrue(text.contains(part), part) }
        XCTAssertEqual(PrivacyText.withoutPeople("09:41:00 Saving 1.2 GB, 5 of 12 (abc)"), "09:41:00 Saving 1.2 GB, 5 of 12 (abc)")
    }
}

final class PS5RecordTests: XCTestCase {
    private let path = PS5Record.folder(user: "1a2b3c4d", game: "PPSA00001") + "/sdimg_a"

    func testNewRecords() throws {
        let day = Date(timeIntervalSince1970: 1_798_000_000), record = try PS5Record.new(entry: 9, path: path, size: 9000, saved: day), read = try LinkFileRecord(record)
        XCTAssertEqual(record.count, 1304)
        XCTAssertEqual(read.path, path)
        XCTAssertEqual(read.fileSize, 9000)
        XCTAssertEqual(read.entry, 9)
        XCTAssertFalse(read.isEnd)
        XCTAssertEqual(record.slice(272, 2), Data([0x80, 0x81]))
        XCTAssertEqual(record.number(at: 32, as: UInt64.self), 9000)
        XCTAssertEqual(PS5Record.saved(record, now: day), day)
        XCTAssertNil(PS5Record.saved(record, now: day.addingTimeInterval(-900_000)), "that would be the future")
        XCTAssertNil(PS5Record.saved(Data(count: 20)))
        XCTAssertNil(PS5Record.saved(PS5Record.end(of: 9)))
        for bad in ["/etc/x", "/user/home/1a2b3c4d/savedata_prospero/PPSA00001/..", "/user/home/zz/savedata_prospero/PPSA00001/a", "/user/home/1a2b3c4d/savedata_prospero/CUSA00001/a", path + "/b"] {
            XCTAssertThrowsError(try PS5Record.new(entry: 9, path: bad, size: 1, saved: day), bad)
        }
        XCTAssertThrowsError(try PS5Record.new(entry: 9, path: path, size: 0, saved: day))
        XCTAssertThrowsError(try PS5Record.new(entry: 9, path: path, size: 4_000_000_001, saved: day))
        XCTAssertTrue(PS5Record.fits(4_000_000_000))
        XCTAssertFalse(PS5Record.fits(4_000_000_001))
    }

    func testChangedRecordsKeepWhatThePS5Wrote() throws {
        var old = Fake.record(9, path, 100)
        old[1303] = 7
        old[60] = 5
        let new = try PS5Record.changed(old, entry: 12, path: path, size: 200), read = try LinkFileRecord(new)
        XCTAssertEqual(read.fileSize, 200)
        XCTAssertEqual(read.entry, 12)
        XCTAssertEqual(new[1303], 7)
        XCTAssertEqual(new[60], 5)
        XCTAssertThrowsError(try PS5Record.changed(old, entry: 9, path: path + "b", size: 200))
        XCTAssertThrowsError(try PS5Record.changed(PS5Record.end(of: 9), entry: 9, path: path, size: 200))
        XCTAssertTrue(PS5Record.isEnd(PS5Record.end(of: 9), of: 9))
        XCTAssertFalse(PS5Record.isEnd(PS5Record.end(of: 9), of: 8))
        XCTAssertFalse(PS5Record.isEnd(old, of: 9))
    }
}
