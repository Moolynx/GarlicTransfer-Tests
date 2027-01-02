import Foundation
import XCTest
@testable import GarlicCore

final class GameBackupsTests: FolderCase {
    private let game = "PPSA21705", title = "Kingdom Come Deliverance II"
    private var home: URL { place("home") }
    private var documents: URL { place("documents") }
    private var shelf: String { documents.path + "/Backups/Kingdom Come Deliverance II - PPSA21705" }
    private func names(_ below: String = "") -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: shelf + below)) ?? []).sorted() }
    private func moment(_ minute: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 6, minute: minute))! }

    /// Decrypted saves of one game, as the app has them.
    private struct Save { let id = UUID(), slot: String, archive: URL }
    private var shelves: SaveShelves!
    private var backups: GameBackups!
    private func saves(_ count: Int) async throws -> [Save] {
        try Disk.makeFolder(home)
        shelves = SaveShelves(documents: documents, home: home)
        backups = GameBackups(documents: documents, home: home)
        try await shelves.prepare()
        var made: [Save] = []
        for number in 0..<count {
            let save = Save(slot: "sdimg_playline\(number)", archive: try zip(MadeUp.save(data: MadeUp.bytes(3000, seed: number)) + [("data/more.bin", MadeUp.bytes(500, seed: 70 + number))]))
            try await shelves.open(save.id, save.archive, in: ["Game"], as: save.slot)
            made.append(save)
        }
        return made
    }
    private func file(_ save: Save, _ path: String = "data/slot.bin") async throws -> URL { try await shelves.folder(of: save.id).appendingPathComponent(path) }
    private func edit(_ save: Save, _ words: String) async throws { try await Data(words.utf8).write(to: file(save)) }
    private func text(_ save: Save) async throws -> String { try await String(decoding: Data(contentsOf: file(save)), as: UTF8.self) }
    private func edits(_ save: Save) async throws -> [String] {
        let date = await shelves.date(of: save.id)
        return try await SaveChanges.compare(archive: save.archive, folder: shelves.folder(of: save.id), extracted: date).map(\.path)
    }
    private func keep(_ saves: [Save], _ reason: GameBackup.Reason = .person, at minute: Int = 1) async throws -> GameBackups.Outcome {
        var sources: [GameBackups.Source] = []
        for save in saves { sources.append(.init(id: save.id, name: "Day \(save.slot.suffix(1))", slot: save.slot, archive: save.archive, folder: try await shelves.folder(of: save.id), filled: await shelves.date(of: save.id))) }
        return try await backups.keep(sources, game: game, title: title, reason: reason, at: moment(minute))
    }
    private func made(_ outcome: GameBackups.Outcome) throws -> GameBackup {
        guard case .made(let backup) = outcome else { XCTFail("not made: \(outcome)"); throw GarlicError.told("no") }
        return backup
    }
    private func restore(_ save: Save, _ backup: GameBackup) async throws {
        let copy = try await backups.copy(of: save.id, in: backup.id)
        try await shelves.restore(save.id, copyOf: copy.folder, sum: copy.sum, archive: save.archive)
    }

    func testOnlyKeepsWhatWasEdited() async throws {
        let all = try await saves(3)
        var outcome = try await keep(all)
        XCTAssertEqual(outcome, .nothingEdited)
        XCTAssertEqual(names(), [])
        try await edit(all[0], "one")
        try await edit(all[2], "two")
        try await FileManager.default.removeItem(at: file(all[2], "data/more.bin"))
        let first = try made(await keep(all, .upload, at: 32))
        XCTAssertEqual(names(), ["2026-12-26 06.32"])
        XCTAssertEqual(first.saves.map { $0.edited ?? [] }.map { $0.sorted() }, [["slot.bin"], ["more.bin", "slot.bin"]])
        XCTAssertEqual(names("/2026-12-26 06.32"), ["playline0", "playline2"])
        XCTAssertEqual(names("/2026-12-26 06.32/playline2"), ["chives.json", "data", "sce_sys"])
        XCTAssertEqual(first.saves.map(\.name), ["Day 0", "Day 2"])
        XCTAssertEqual(first.saves.map(\.files), [1, 2])
        XCTAssertEqual(first.bytes, 6, "only edited files take room")
        XCTAssertEqual(first.reason, .upload)
        // Two in one minute.
        try await edit(all[0], "three")
        _ = try made(await keep(all, at: 32))
        XCTAssertEqual(names(), ["2026-12-26 06.32", "2026-12-26 06.32 2"])
        // A new start still knows them.
        let again = GameBackups(documents: documents, home: home), known = await again.all()
        XCTAssertEqual(known.count, 2)
        XCTAssertTrue(known.contains(first))
        // One that only stays the same.
        outcome = try await keep(all, at: 40)
        guard case .known = outcome else { return XCTFail("\(outcome)") }
    }

    func testNoneIsKeptTwice() async throws {
        let all = try await saves(2)
        try await edit(all[0], "one")
        let first = try made(await keep(all, at: 1))
        try await edit(all[0], "two")
        _ = try made(await keep(all, at: 2))
        // Back to how it was in the older of the two.
        try await edit(all[0], "one")
        var outcome = try await keep(all, at: 3)
        XCTAssertEqual(outcome, .known(first))
        try await edit(all[1], "one")
        _ = try made(await keep(all, at: 4))
        // One that was thrown away does not count.
        try await shelves.restore(all[1].id, from: all[1].archive)
        try FileManager.default.removeItem(atPath: shelf + "/2026-12-26 06.01")
        outcome = try await keep(all, at: 5)
        _ = try made(outcome)
        let left = await backups.all()
        XCTAssertEqual(left.count, 3)
    }

    func testKeepsTheLastTenOfAGame() async throws {
        let all = try await saves(1)
        for number in 1...13 {
            try await edit(all[0], "\(number)")
            _ = try made(await keep(all, at: number))
        }
        let left = await backups.all()
        XCTAssertEqual(left.map { Calendar.current.component(.minute, from: $0.date) }, Array((4...13).reversed()))
        XCTAssertEqual(names().count, 10)
        for one in left { try await backups.delete(one.id) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: shelf), "nothing stays behind")
        XCTAssertTrue(FileManager.default.fileExists(atPath: documents.path + "/Backups"))
    }

    /// A backup holds edits, and they have to show as edits when it is back.
    func testBringsBackOneOrAll() async throws {
        let all = try await saves(2)
        try await edit(all[0], "one")
        try await Data("mine".utf8).write(to: file(all[0], "data/new.bin"))
        try await FileManager.default.removeItem(at: file(all[0], "data/more.bin"))
        // As long as before, so only its contents tell.
        try await MadeUp.bytes(3000, seed: 99).write(to: file(all[1]))
        let backup = try made(await keep(all))
        for save in all { try await shelves.restore(save.id, from: save.archive) }
        for save in all {
            let left = try await edits(save)
            XCTAssertEqual(left, [])
        }
        // The backup is not the folder itself.
        try await edit(all[0], "other")
        try await restore(all[0], backup)
        var words = try await text(all[0]), changed = try await edits(all[0])
        XCTAssertEqual(words, "one")
        XCTAssertEqual(changed, ["data/more.bin", "data/new.bin", "data/slot.bin"])
        changed = try await edits(all[1])
        XCTAssertEqual(changed, [], "only this one")
        try await restore(all[1], backup)
        changed = try await edits(all[1])
        XCTAssertEqual(changed, ["data/slot.bin"])
        // What came back is a copy, so the backup stays as it is.
        try await edit(all[0], "again")
        try await restore(all[0], backup)
        words = try await text(all[0])
        XCTAssertEqual(words, "one")
        let outcome = try await keep(all, at: 9)
        XCTAssertEqual(outcome, .known(backup))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: place("home/Shelving").path), [])
    }

    func testAChangedBackupIsNotUsed() async throws {
        let all = try await saves(2)
        for save in all { try await edit(save, "one") }
        let backup = try made(await keep(all))
        try Data("two".utf8).write(to: URL(fileURLWithPath: shelf + "/2026-12-26 06.01/playline0/data/slot.bin"))
        try await edit(all[0], "now")
        do { try await restore(all[0], backup); XCTFail("changed") } catch { XCTAssertTrue(error.localizedDescription.contains("changed or damaged"), error.localizedDescription) }
        let words = try await text(all[0])
        XCTAssertEqual(words, "now", "nothing happened to it")
        try FileManager.default.moveItem(atPath: shelf + "/2026-12-26 06.01/playline1", toPath: shelf + "/Before the big battle")
        do { _ = try await backups.copy(of: all[1].id, in: backup.id); XCTFail("moved") } catch { XCTAssertTrue(error.localizedDescription.contains("moved or deleted")) }
        try FileManager.default.createSymbolicLink(atPath: shelf + "/link", withDestinationPath: "/etc")
        // What the app did not make stays.
        try await backups.delete(backup.id)
        XCTAssertEqual(names(), ["Before the big battle", "link"])
    }

    func testAFolderWithALinkIsRefused() async throws {
        let all = try await saves(1)
        try await FileManager.default.createSymbolicLink(at: file(all[0], "data/link"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        try await edit(all[0], "one")
        do { _ = try await keep(all); XCTFail("a link") } catch {}
        XCTAssertEqual(names(), [])
        // Going back to the PS5's copy works all the same.
        try await shelves.restore(all[0].id, from: all[0].archive)
        let left = try await edits(all[0])
        XCTAssertEqual(left, [])
    }

    func testTwinsShareTheirRoom() throws {
        let old = place("old"), new = place("new"), bytes = MadeUp.bytes(9000)
        try bytes.write(to: old)
        try bytes.write(to: new)
        let facts = try LinkFile.read(new)
        try Disk.share(new, with: old, size: facts.size, sha256: facts.sha256)
        XCTAssertEqual(try Data(contentsOf: new), bytes)
        // Each is a file of its own.
        try Data("x".utf8).write(to: old)
        XCTAssertEqual(try Data(contentsOf: new), bytes)
        // A damaged twin never replaces a good file.
        XCTAssertThrowsError(try Disk.share(new, with: old, size: facts.size, sha256: facts.sha256))
        XCTAssertEqual(try Data(contentsOf: new), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["new", "old"])
    }
}
