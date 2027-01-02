import Foundation
import XCTest
@testable import GarlicCore

final class SaveShelvesTests: FolderCase {
    private var documents: URL { place("Documents") }
    private func shelves() throws -> SaveShelves {
        try Disk.makeFolder(place("home"))
        return SaveShelves(documents: documents, home: place("home"))
    }
    private func names(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: documents.appendingPathComponent(path).path)) ?? []).sorted() }
    private func write(_ text: String, _ name: String) throws -> URL {
        try Data(text.utf8).write(to: place(name))
        return place(name)
    }

    func testCopiesOnceAndNeverAgain() async throws {
        let shelves = try shelves(), one = UUID(), two = UUID(), file = try write("a", "file")
        try await shelves.prepare()
        XCTAssertEqual(names(""), ["Backups", "Decrypted", "Downloads", "Encrypted"])
        for id in [one, two] { try await shelves.copy(id, file, to: .downloads, in: ["A: Game/1 - PPSA00001", "Me"], as: "sdimg_a") }
        XCTAssertEqual(names("Downloads").count, 1)
        XCTAssertFalse(names("Downloads")[0].contains("/"))
        XCTAssertEqual(names("Downloads/" + names("Downloads")[0] + "/Me"), ["sdimg_a", "sdimg_a 2"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        // The person takes one away in the Files app.
        try FileManager.default.removeItem(at: documents.appendingPathComponent("Downloads/" + names("Downloads")[0] + "/Me/sdimg_a"))
        let again = try self.shelves()
        try await again.copy(one, file, to: .downloads, in: ["A"], as: "sdimg_a")
        var gone = await again.isGone(one), other = await again.isGone(two)
        XCTAssertTrue(gone)
        XCTAssertFalse(other)
        XCTAssertEqual(names("Downloads").count, 1)

        // The app takes the other away, and then nothing is left around it.
        try await again.remove(two)
        try await again.remove(two)
        XCTAssertEqual(names("Downloads"), [])
        try await again.copy(two, file, to: .downloads, in: ["A"], as: "sdimg_a")
        XCTAssertEqual(names("Downloads"), [], "it must not come back")
        gone = await again.isGone(two)
        XCTAssertFalse(gone, "the app did that, not the person")
        await again.keepOnly([one])
        other = await again.knows(two)
        XCTAssertFalse(other)
    }

    func testDecryptedSaves() async throws {
        let shelves = try shelves(), id = UUID(), archive = try zip(MadeUp.save("deep/"))
        try await shelves.open(id, archive, in: ["Game"], as: "slot")
        XCTAssertEqual(names("Decrypted/Game/slot"), ["chives.json", "data", "sce_sys"])
        let folder = try await shelves.folder(of: id), first = await shelves.date(of: id)
        try Data("changed".utf8).write(to: folder.appendingPathComponent("data/slot.bin"))
        try Data("new".utf8).write(to: folder.appendingPathComponent("more"))
        try await shelves.restore(id, from: archive)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("data/slot.bin")), MadeUp.bytes(3000))
        XCTAssertEqual(names("Decrypted/Game/slot"), ["chives.json", "data", "sce_sys"])
        let second = await shelves.date(of: id)
        XCTAssertGreaterThan(second!, first!)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: place("home/Shelving").path), [])

        // One that is unpacked already only moves.
        let next = UUID(), ready = place("ready")
        try ZipArchive(zip(MadeUp.save())).unpack(to: ready)
        try await shelves.open(next, archive, folder: ready, in: ["Game"], as: "slot")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ready.path))
        XCTAssertEqual(names("Decrypted/Game"), ["slot", "slot 2"])
        do {
            try await shelves.open(UUID(), place("nothing"), in: ["Game"], as: "x")
            XCTFail("no archive")
        } catch {}
        XCTAssertEqual(names("Decrypted/Game"), ["slot", "slot 2"])
        do {
            _ = try await shelves.folder(of: UUID())
            XCTFail("unknown")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Files app")) }
    }

    func testALinkIsNeverFollowed() async throws {
        let shelves = try shelves(), id = UUID(), outside = place("outside")
        try await shelves.open(id, zip(MadeUp.save()), in: ["Game"], as: "slot")
        try FileManager.default.moveItem(at: documents.appendingPathComponent("Decrypted/Game"), to: outside)
        try FileManager.default.createSymbolicLink(at: documents.appendingPathComponent("Decrypted/Game"), withDestinationURL: outside)
        try await shelves.remove(id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.appendingPathComponent("slot/chives.json").path))
    }

    func testWhatIsKeptOfAPS5() throws {
        let memory = PS5Memory(list: Data("SQLite format 3\0rest".utf8), countries: ["1a2b3c4d": Data("AU\0".utf8)], games: ["ppsa00002", "PPSA00001", "PPSA00001", "CUSA00001"])
        XCTAssertEqual(memory.games, ["PPSA00001", "PPSA00002"])
        XCTAssertFalse(PS5Memory.exists("5C843CC6D727", in: place("ps5")))
        assertTold("Import a save from it first") { _ = try PS5Memory.load("5c843cc6d727", in: place("ps5")) }
        try memory.keep("5C843CC6D727", in: place("ps5"))
        XCTAssertTrue(PS5Memory.exists("5c843cc6d727", in: place("ps5")))
        XCTAssertEqual(try PS5Memory.load("5c843cc6d727", in: place("ps5")), memory)
        assertTold("did not identify itself") { try memory.keep("../../x", in: place("ps5")) }
        assertTold("unknown format") { try PS5Memory(list: Data("x".utf8), games: []).keep("5c843cc6d727", in: place("ps5")) }
        try Data("damaged".utf8).write(to: place("ps5/5c843cc6d727.plist"))
        assertTold("cannot be read") { _ = try PS5Memory.load("5c843cc6d727", in: place("ps5")) }
    }
}
