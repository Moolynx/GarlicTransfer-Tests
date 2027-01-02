import Foundation
import XCTest
@testable import GarlicCore

final class SaveDatesTests: XCTestCase {
    private let saved = Date(timeIntervalSince1970: 1_798_259_460)
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func autosaves(_ count: Int, every minutes: Double, last: Date) -> [String: Date] {
        Dictionary(uniqueKeysWithValues: (0..<count).map { ("autosave\(100 + count - $0).whs", last.addingTimeInterval(-Double($0) * minutes * 60)) })
    }

    func testAnArchiveKeepsItsDates() throws {
        let file = folder.appendingPathComponent("a"), zip = folder.appendingPathComponent("a.zip")
        try Data("one".utf8).write(to: file)
        try ZipArchive.pack([ZipArchive.Item("dated", file, date: saved), ZipArchive.Item("plain", file)], to: zip)
        let files = try ZipArchive(zip).files
        XCTAssertEqual(files[0].date, saved)
        XCTAssertNil(files[1].date)
        XCTAssertEqual(SaveDates.written(in: zip), ["dated": saved])
        XCTAssertEqual(SaveDates.written(in: file), [:])
    }

    func testReadsBothKindsOfDate() throws {
        let zip = folder.appendingPathComponent("b.zip")
        try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAAAMVDmF2GphA2BQAAAAUAAAAFAAkAYS5iaW5VVAUAAdOALWtoZWxsb1BLAwQUAAAAAADFQ5hdQxF3OgUAAAAFAAAABQAAAGIuYmlud29ybGRQSwECFAMUAAAAAADFQ5hdhqYQNgUAAAAFAAAABQAJAAAAAAAAAAAApIEAAAAAYS5iaW5VVAUAAdOALWtQSwECFAMUAAAAAADFQ5hdQxF3OgUAAAAFAAAABQAAAAAAAAAAAAAApIExAAAAYi5iaW5QSwUGAAAAAAIAAgBvAAAAWQAAAAAA")).write(to: zip)
        let files = try ZipArchive(zip).files
        XCTAssertEqual(files.map(\.date), [Date(timeIntervalSince1970: 1_798_144_211), Date(timeIntervalSince1970: 1_798_101_010)])
    }

    func testRealDatesStay() {
        let found = autosaves(40, every: 7, last: saved), arrived = saved.addingTimeInterval(660), now = arrived.addingTimeInterval(60)
        XCTAssertEqual(SaveDates.real(found, saved: saved, arrived: arrived, now: now), found)
        // Also when nobody knows when the save itself was saved.
        XCTAssertEqual(SaveDates.real(found, saved: nil, arrived: arrived, now: now), found)
    }

    func testTheClockOfAnotherPlaceIsPutRight() {
        let found = autosaves(40, every: 7, last: saved), arrived = saved.addingTimeInterval(660), now = arrived.addingTimeInterval(60)
        for hours in [-8, 9.5, 11] {
            let away = found.mapValues { $0.addingTimeInterval(hours * 3600) }
            XCTAssertEqual(SaveDates.real(away, saved: saved, arrived: arrived, now: now.addingTimeInterval(43_200)), found, "\(hours) hours away")
        }
    }

    func testDatesOfUnpackingAreLeftOut() {
        let arrived = saved.addingTimeInterval(660), now = arrived.addingTimeInterval(300)
        // Unpacked after it arrived here, all at once.
        XCTAssertEqual(SaveDates.real(autosaves(40, every: 0.001, last: arrived.addingTimeInterval(90)), saved: saved, arrived: arrived, now: now), [:])
        XCTAssertEqual(SaveDates.real(["slot.bin": arrived.addingTimeInterval(90)], saved: saved, arrived: arrived, now: now), [:])
        XCTAssertEqual(SaveDates.real(["slot.bin": arrived.addingTimeInterval(90)], saved: nil, arrived: arrived, now: now), [:])
        // By a clock that is behind, so it looks older.
        XCTAssertEqual(SaveDates.real(autosaves(40, every: 0.001, last: arrived.addingTimeInterval(-9000)), saved: saved, arrived: arrived, now: now), [:])
        XCTAssertEqual(SaveDates.real(["a": Date(timeIntervalSince1970: 0)], saved: saved, arrived: arrived, now: now), [:])
        // What the PS5 needs does not count.
        XCTAssertEqual(SaveDates.real(["sce_sys/param.sfo": saved], saved: saved, arrived: arrived, now: now), [:])
    }

    func testOrders() {
        func file(_ name: String, _ bytes: Int64, _ date: Date?, _ state: SaveFile.State = .same) -> SaveFile { SaveFile(path: name, bytes: bytes, state: state, system: false, date: date) }
        let files = [file("autosave9", 5, saved), file("autosave10", 7, saved.addingTimeInterval(-60)), file("autosave11", 7, nil), file("autosave2", 1, saved.addingTimeInterval(60))]
        XCTAssertEqual(SaveOrder.name.sorted(files).map(\.path), ["autosave2", "autosave9", "autosave10", "autosave11"])
        XCTAssertEqual(SaveOrder.saved.sorted(files).map(\.path), ["autosave2", "autosave9", "autosave10", "autosave11"])
        XCTAssertEqual(SaveOrder.size.sorted(files).map(\.path), ["autosave11", "autosave10", "autosave9", "autosave2"])
        XCTAssertEqual(SaveOrder.size.sorted(files, turned: true).map(\.path), ["autosave2", "autosave9", "autosave10", "autosave11"])
        // Without any dates the highest number comes first.
        XCTAssertEqual(SaveOrder.saved.sorted(files.map { file($0.path, 1, nil) }).map(\.path), ["autosave11", "autosave10", "autosave9", "autosave2"])
    }

    func testPackingAgainKeepsTheDates() throws {
        for (name, bytes) in [("sce_sys/param.sfo", Data([1])), ("sce_sys/keystone", Data([2])), ("chives.json", Data("{}".utf8)), ("autosave1.whs", Data([3]))] {
            let place = folder.appendingPathComponent("save/" + name)
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: place)
        }
        let save = try SaveFolder.one(in: folder.appendingPathComponent("save")), dated = folder.appendingPathComponent("dated.zip"), plain = folder.appendingPathComponent("plain.zip"), once = folder.appendingPathComponent("once.zip")
        try save.pack(to: dated, dates: ["autosave1.whs": saved])
        try save.pack(to: plain)
        try save.pack(to: once)
        XCTAssertEqual(SaveDates.written(in: dated), ["autosave1.whs": saved])
        XCTAssertEqual(try Data(contentsOf: plain), try Data(contentsOf: once))
        let list = try SaveFiles.list(save.url, changes: [SaveChange(path: "autosave1.whs", kind: .changed, before: 1, after: 1)], dates: ["autosave1.whs": saved])
        // A file that was changed here was saved here.
        XCTAssertNotEqual(list.first { $0.path == "autosave1.whs" }?.date, saved)
        XCTAssertEqual(try SaveFiles.list(save.url, changes: [], dates: ["autosave1.whs": saved]).first { $0.path == "autosave1.whs" }?.date, saved)
    }
}
