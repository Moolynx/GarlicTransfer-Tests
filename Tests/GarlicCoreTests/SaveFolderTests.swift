import Foundation
import XCTest
@testable import GarlicCore

final class ParamSFOTests: XCTestCase {
    func testReadsAndChangesTheOwner() throws {
        let sfo = try ParamSFO(MadeUp.sfo())
        XCTAssertEqual(sfo.game, "PPSA00001")
        XCTAssertEqual(sfo.account, MadeUp.account)
        let other = try sfo.owned(by: "FEDCBA9876543210")
        XCTAssertEqual(other.account, "fedcba9876543210")
        XCTAssertEqual(other.bytes.count, sfo.bytes.count)
        XCTAssertEqual(zip(other.bytes, sfo.bytes).filter { $0 != $1 }.count, 8, "only the account changes")
        XCTAssertNil(try ParamSFO(MadeUp.sfo(account: "0000000000000000")).account, "zeros are nobody")
        XCTAssertThrowsError(try sfo.owned(by: "123"))
        XCTAssertThrowsError(try ParamSFO(MadeUp.sfo(account: nil)).owned(by: MadeUp.account))
    }

    func testMovesToAnotherVersionOfTheGame() throws {
        let sfo = try ParamSFO(MadeUp.sfo(more: [("PARAMS", "x PPSA00001_00 y"), ("DETAIL", "PPSA000012 and XPPSA00001 stay")])), moved = try sfo.moved(to: "PPSA00002")
        XCTAssertEqual(moved.game, "PPSA00002")
        XCTAssertEqual(moved.account, sfo.account)
        XCTAssertEqual(SaveInfo.fields(moved.bytes)["PARAMS"], "x PPSA00001_00 y".replacingOccurrences(of: "00001_", with: "00002_"))
        XCTAssertEqual(SaveInfo.fields(moved.bytes)["DETAIL"], "PPSA000012 and XPPSA00001 stay")
        XCTAssertEqual(try moved.moved(to: "PPSA00001").bytes, sfo.bytes, "there and back is where it began")
        XCTAssertThrowsError(try sfo.moved(to: "CUSA00001"))
        XCTAssertThrowsError(try ParamSFO(MadeUp.sfo(more: [("OTHER", "PPSA99999")])).moved(to: "PPSA00002"))
        XCTAssertThrowsError(try ParamSFO(MadeUp.sfo(game: "nothing")).moved(to: "PPSA00002"))
    }

    func testDamagedFilesNeverCrash() {
        let good = MadeUp.sfo(more: [("DETAIL", "x")])
        for length in 0..<good.count { _ = try? ParamSFO(good.prefix(length)) }
        for place in good.indices {
            var bad = good
            bad[place] = 0xFF
            _ = try? ParamSFO(bad).moved(to: "PPSA00002").owned(by: MadeUp.account)
        }
        XCTAssertThrowsError(try ParamSFO(Data()))
    }

    func testGameNumbers() {
        XCTAssertEqual(GameID.read("ppsa12345"), "PPSA12345")
        XCTAssertEqual(GameID.read("CUSA12345"), "CUSA12345")
        for bad in [nil, "", "PPSA1234", "PPSA123456", "NPSA12345", "PPSA1234x"] as [String?] { XCTAssertNil(GameID.read(bad)) }
        XCTAssertFalse(GameID.isPS5("CUSA12345"))
    }
}

final class SaveFolderTests: FolderCase {
    private func unpacked(_ files: [(String, Data)], _ name: String = UUID().uuidString) throws -> URL {
        try ZipArchive(zip(files)).unpack(to: place(name))
        return place(name)
    }

    func testFindsSavesHoweverDeep() throws {
        let folder = try unpacked(MadeUp.save("one/sdimg_a/") + MadeUp.save("one/sdimg_b/") + [("one/readme.txt", Data([1])), ("half/chives.json", Data())])
        XCTAssertEqual(try SaveFolder.all(in: folder).map(\.url.lastPathComponent), ["sdimg_a", "sdimg_b"])
        assertTold("exactly one") { _ = try SaveFolder.one(in: folder) }
        XCTAssertEqual(try SaveFolder.one(in: unpacked(MadeUp.save())).sfo().game, "PPSA00001")
        assertTold("exactly one") { _ = try SaveFolder.one(in: unpacked(MadeUp.save("a/") + [("lost.bin", Data([1]))])) }
        assertTold("inside another") { _ = try SaveFolder.all(in: unpacked(MadeUp.save("a/") + MadeUp.save("a/data/"))) }
        assertTold("no complete save") { _ = try SaveFolder.all(in: unpacked([("x", Data([1]))])) }
    }

    func testPacksWithoutLeftovers() throws {
        let folder = try unpacked(MadeUp.save("in/"))
        for junk in ["in/.DS_Store", "in/data/._slot.bin", "__MACOSX/x"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(junk).deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent(junk))
        }
        try SaveFolder.one(in: folder).pack(to: place("p.zip"))
        XCTAssertEqual(try ZipArchive(place("p.zip")).files.map(\.name), ["chives.json", "data/slot.bin", "sce_sys/keystone", "sce_sys/param.sfo"])
        try SaveFolder.pack([("First", folder), ("Second", unpacked(MadeUp.save()))], to: place("two.zip"))
        XCTAssertEqual(try ZipArchive(place("two.zip")).files.filter { $0.name.hasSuffix("slot.bin") }.map(\.name), ["First/data/slot.bin", "Second/data/slot.bin"])
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("in/data/link"), withDestinationURL: folder)
        assertTold("normal file") { try SaveFolder(url: folder).pack(to: place("l.zip")) }
    }

    func testFilesHaveToFit() throws {
        func room(_ image: Int) throws { try SaveFolder.checkRoom(in: zip(MadeUp.save("s/", image: image, data: MadeUp.bytes(2000)))) }
        let facts = MadeUp.sfo().count + 96 + 2000
        XCTAssertNoThrow(try room(facts))
        XCTAssertThrowsError(try room(facts - 1)) { XCTAssertTrue($0 is SaveTooFull) }
        XCTAssertNoThrow(try SaveFolder.checkRoom(in: zip([("x", MadeUp.bytes(10))])), "nobody knows how big it may be")
    }

    func testSmallSavesOfOneGameTravelTogether() throws {
        let ids = (0..<5).map { _ in UUID() }
        let archives = try [(ids[0], zip(MadeUp.save(name: "sdimg_a"))), (ids[1], zip(MadeUp.save("x/", name: "sdimg_b"))), (ids[2], zip(MadeUp.save(game: "PPSA00009", name: "sdimg_c"))),
                            (ids[3], zip(MadeUp.save(name: "SDIMG_A".lowercased()))), (ids[4], zip(MadeUp.save(name: "sdimg_big", image: 70 << 20)))]
        let images = try SaveFolder.packTogether(archives.map { (id: $0.0, file: $0.1) }, staging: place("s"), to: place("t.zip"))
        XCTAssertEqual(images, [ids[0]: .init(name: "sdimg_a", size: 1_000_000), ids[1]: .init(name: "sdimg_b", size: 1_000_000)])
        XCTAssertEqual(Set(try ZipArchive(place("t.zip")).files.map { $0.name.split(separator: "/")[0] }), ["sdimg_a", "sdimg_b"])
        // The first one cannot share, so nothing is packed.
        XCTAssertEqual(try SaveFolder.packTogether([archives[4], archives[0]].map { (id: $0.0, file: $0.1) }, staging: place("u"), to: place("u.zip")), [:])
        XCTAssertEqual(try SaveFolder.packTogether([(id: ids[0], file: archives[0].1)], staging: place("v"), to: place("v.zip")), [:])
        XCTAssertFalse(FileManager.default.fileExists(atPath: place("u.zip").path))
    }

    func testPickingWhatSharesAJob() {
        func candidate(_ name: String, _ size: Int = 10_000, _ group: String = "g") -> Together.Candidate { .init(id: UUID(), group: group, name: name, size: size) }
        let all = [candidate("sdimg_a"), candidate("sdimg_b"), candidate("sdimg_c", 10_000, "other"), candidate("sdimg_a.bin"), candidate("odd name"), candidate("sdimg_large", 60 << 20), candidate("sdimg_d")]
        XCTAssertEqual(Together.pick(all[0].id, from: all), [all[0], all[1], all[5], all[6]].map(\.id))
        XCTAssertEqual(Together.pick(all[4].id, from: all), [all[4].id])
        let big = candidate("sdimg_huge", 65 << 20)
        XCTAssertEqual(Together.pick(big.id, from: all + [big]), [big.id])
        let many = (0..<30).map { candidate("sdimg_\($0)") }
        XCTAssertEqual(Together.pick(many[3].id, from: many).count, 20)
        XCTAssertNoThrow(try Together.check(["b", "a"], for: ["a", "b"]))
        for wrong in [["a"], ["a", "b", "c"], ["a", "x"], ["a", "a"]] { XCTAssertThrowsError(try Together.check(wrong, for: ["a", "b"])) }
    }
}

final class SaveImportTests: FolderCase {
    func testEncryptedSaves() throws {
        try MadeUp.image().write(to: place("sdimg_one"))
        XCTAssertEqual(try SaveImport.images(in: place("sdimg_one"), staging: place("a")).map(\.name), ["sdimg_one"])
        let two = try zip([("PS5/sdimg_a", MadeUp.image()), ("PS5/sdimg_b", MadeUp.image(9000, seed: 4)), ("__MACOSX/PS5/._sdimg_a", Data(count: 40)), (".DS_Store", Data([1]))])
        let found = try SaveImport.images(in: two, staging: place("b"))
        XCTAssertEqual(found.map(\.name), ["sdimg_a", "sdimg_b"])
        XCTAssertEqual(try Data(contentsOf: found[1].file), MadeUp.image(9000, seed: 4))
        assertTold("not an encrypted") { _ = try SaveImport.images(in: zip([("a", MadeUp.bytes(9000))]), staging: place("c")) }
        assertTold("two saves") { _ = try SaveImport.images(in: zip([("a/s", MadeUp.image()), ("b/S", MadeUp.image())]), staging: place("d")) }
        assertTold("decrypted already") { _ = try SaveImport.images(in: zip(MadeUp.save()), staging: place("e")) }
        try MadeUp.bytes(9000).write(to: place("photo.jpg"))
        assertTold("not an encrypted") { _ = try SaveImport.images(in: place("photo.jpg"), staging: place("f")) }
    }

    func testDecryptedSaves() throws {
        let one = try SaveImport.folders(in: zip(MadeUp.save("My Save/") + [("My Save/.DS_Store", Data([1]))], "download.zip"), staging: place("a"))
        XCTAssertEqual(one.map(\.name), ["My Save"])
        XCTAssertEqual(try ZipArchive(one[0].file).files.count, 4)
        XCTAssertEqual(try SaveImport.folders(in: zip(MadeUp.save(), "Trosky.zip"), staging: place("b")).map(\.name), ["Trosky"])
        XCTAssertEqual(try SaveImport.folders(in: zip(MadeUp.save("a/slot/") + MadeUp.save("b/slot/")), staging: place("c")).map(\.name), ["slot", "slot 2"])
        assertTold("belongs to none") { _ = try SaveImport.folders(in: zip(MadeUp.save("a/") + [("b.txt", Data([1]))]), staging: place("d")) }
        assertTold("no complete") { _ = try SaveImport.folders(in: zip([("a", Data([1]))]), staging: place("e")) }
        try MadeUp.image().write(to: place("sdimg_x"))
        assertTold("encrypted") { _ = try SaveImport.folders(in: place("sdimg_x"), staging: place("f")) }
    }

    func testCopiesAreTheirOwn() throws {
        try Data("one".utf8).write(to: place("x.zip"))
        let copy = try SaveImport.copy(place("x.zip"), to: place("in"))
        try Data("two".utf8).write(to: place("x.zip"))
        XCTAssertEqual(try Data(contentsOf: copy), Data("one".utf8))
        try Data().write(to: place("nothing"))
        assertTold("empty") { _ = try SaveImport.copy(place("nothing"), to: place("in2")) }
        XCTAssertThrowsError(try SaveImport.copy(place("in"), to: place("in3")), "a folder is no file")
    }

    func testImagesComeOutOfTheirArchive() throws {
        let image = MadeUp.image(20_000), out = try PS5Image.unpack(zip([("sdimg_a", image)]), to: place("o"))
        XCTAssertEqual(out.name, "sdimg_a")
        XCTAssertEqual(out.size, 20_000)
        XCTAssertEqual(try LinkFile.read(out.file).sha256, out.sha256)
        XCTAssertThrowsError(try PS5Image.unpack(zip([("a", image), ("b", image)]), to: place("p")))
        XCTAssertThrowsError(try PS5Image.unpack(zip([("a", MadeUp.bytes(20_000))]), to: place("q")))
        XCTAssertThrowsError(try PS5Image.unpack(zip([("f/a", image)]), to: place("r")))
        var ps4 = image
        ps4[0] = 1
        XCTAssertFalse(PS5Image.isImage(ps4))
        XCTAssertFalse(PS5Image.isImage(image.prefix(100)))
        for name in ["sdimg_a", "sdimg_ff7_00-1.bin"] { XCTAssertTrue(PS5Image.isSlot(name)) }
        for name in ["slot", "sdimg_", "sdimg_a/b", "sdimg_a.zip", "sdimg_.x"] { XCTAssertFalse(PS5Image.isSlot(name)) }
    }

    func testCopiesOfPS5FilesAreChecked() throws {
        try MadeUp.bytes(9000).write(to: place("f"))
        let read = try LinkFile.read(place("f"))
        XCTAssertNoThrow(try Disk.check(place("f"), size: 9000, sha256: read.sha256.uppercased()))
        XCTAssertThrowsError(try Disk.check(place("f"), size: 9001, sha256: read.sha256))
        XCTAssertThrowsError(try Disk.check(place("f"), size: 9000, sha256: String(repeating: "0", count: 64)))
    }
}

final class RegionChangeTests: FolderCase {
    func testAFolderIsTakenLikeAZIP() throws {
        let source = place("My Save")
        for (path, data) in MadeUp.save("slot/") + [("slot/.DS_Store", Data([1]))] {
            let file = source.appendingPathComponent(path)
            try Disk.makeFolder(file.deletingLastPathComponent())
            try data.write(to: file)
        }
        XCTAssertGreaterThan(SaveImport.bytes(of: source), 3000)
        let taken = try SaveImport.take(source, to: place("in"))
        XCTAssertEqual(taken.lastPathComponent, "My Save.zip")
        XCTAssertEqual(try SaveImport.folders(in: taken, staging: place("a")).map(\.name), ["slot"])
        XCTAssertEqual(try RegionChange.sample(taken, of: "PPSA00001").key, MadeUp.bytes(96))
        // A file stays as it is.
        try MadeUp.image().write(to: place("sdimg_one"))
        XCTAssertEqual(try Data(contentsOf: SaveImport.take(place("sdimg_one"), to: place("in"))), MadeUp.image())
        XCTAssertEqual(SaveImport.bytes(of: place("sdimg_one")), 5000)
        try Disk.makeFolder(place("nothing"))
        assertTold("empty") { _ = try SaveImport.take(place("nothing"), to: place("in")) }
    }
    /// One save is enough for its key, whatever else is in the archive.
    func testFindsTheKeyOfARegion() throws {
        let both = try zip(MadeUp.save("a/") + MadeUp.save("b/", game: "PPSA00002").filter { !$0.0.hasSuffix("chives.json") })
        XCTAssertEqual(try RegionChange.sample(both, of: "PPSA00002"), .init(game: "PPSA00002", key: MadeUp.bytes(96)))
        assertTold("has to be from PPSA00003") { _ = try RegionChange.sample(both, of: "PPSA00003") }
        assertTold("no save") { _ = try RegionChange.sample(zip([("a", Data([1]))]), of: "PPSA00001") }
        assertTold("damaged") { _ = try RegionChange.sample(zip(MadeUp.save().map { ($0.0, $0.0.hasSuffix("keystone") ? Data([1]) : $0.1) }), of: "PPSA00001") }
    }
    func testRemembersTheKeys() throws {
        XCTAssertEqual(RegionKeys.load(folder), [:])
        RegionKeys.save(["PPSA00001": MadeUp.bytes(96), "PPSA00002": MadeUp.bytes(1024), "PPSA00003": Data([1])], folder)
        XCTAssertEqual(RegionKeys.load(folder), ["PPSA00001": MadeUp.bytes(96), "PPSA00002": MadeUp.bytes(1024)])
    }
    func testMovesASaveToAnotherRegion() throws {
        let archive = try zip(MadeUp.save("slot/") + [("slot/PS5KEY", Data([1])), ("slot/backup/param.sfo", MadeUp.sfo())]), key = MadeUp.bytes(1024, seed: 9)
        XCTAssertEqual(try RegionChange.sample(archive), .init(game: "PPSA00001", key: MadeUp.bytes(96)))
        try RegionChange.apply("PPSA00002", key: key, to: archive, staging: place("s"), result: place("r.zip"))
        let made = try ZipArchive(place("r.zip"))
        XCTAssertEqual(made.files.map(\.name), ["backup/param.sfo", "chives.json", "data/slot.bin", "sce_sys/keystone", "sce_sys/param.sfo"])
        XCTAssertEqual(try RegionChange.sample(place("r.zip")), .init(game: "PPSA00002", key: key))
        XCTAssertEqual(try ParamSFO(made.data(made.files[0])).game, "PPSA00002")
        XCTAssertTrue(String(decoding: try made.data(made.files[1]), as: UTF8.self).contains("PPSA00002"))
        XCTAssertEqual(try made.data(made.files[2]), MadeUp.bytes(3000), "the game's own files stay as they are")
        try RegionChange.apply("PPSA00002", key: nil, to: archive, staging: place("t"), result: place("u.zip"))
        XCTAssertEqual(try RegionChange.sample(place("u.zip")).key, MadeUp.bytes(96))
        assertTold("already") { try RegionChange.apply("PPSA00001", key: nil, to: archive, staging: place("v"), result: place("v.zip")) }
        XCTAssertThrowsError(try RegionChange.apply("PPSA00002", key: Data(count: 5), to: archive, staging: place("w"), result: place("w.zip")))
        XCTAssertThrowsError(try RegionChange.sample(zip([("a", Data([1]))])))
    }

    private func zip(_ files: [(String, Data)]) throws -> URL { try MadeUp.zip(files, at: place(UUID().uuidString)) }
}
