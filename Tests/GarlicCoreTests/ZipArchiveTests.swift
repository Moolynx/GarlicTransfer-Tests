import Foundation
import XCTest
@testable import GarlicCore

final class ZipArchiveTests: FolderCase {
    /// The windows for exporting and importing show how far it is.
    func testCounting() throws {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("counting-" + UUID().uuidString)
        try Disk.makeFolder(place)
        defer { try? FileManager.default.removeItem(at: place) }
        final class Sum: @unchecked Sendable { var bytes = 0 }
        let file = place.appendingPathComponent("a.bin"), zip = place.appendingPathComponent("a.zip"), sum = Sum()
        try Data(repeating: 7, count: 300_000).write(to: file)
        try Disk.$counter.withValue({ sum.bytes += $0 }) { try ZipArchive.pack([.init("a.bin", file)], to: zip, smaller: true) }
        XCTAssertEqual(sum.bytes, 300_000)
        sum.bytes = 0
        try Disk.$counter.withValue({ sum.bytes += $0 }) { try ZipArchive(zip).unpack(to: place.appendingPathComponent("out")) }
        XCTAssertGreaterThanOrEqual(sum.bytes, 300_000)
        sum.bytes = 0
        try Disk.$counter.withValue({ sum.bytes += $0 }) { try Disk.copy(file, to: place.appendingPathComponent("b.bin")) }
        XCTAssertEqual(sum.bytes, 300_000)
        // Nobody listens any more.
        try Disk.copy(file, to: place.appendingPathComponent("c.bin"))
        XCTAssertEqual(sum.bytes, 300_000)
    }
    func testWhatIsPackedComesOutAgain() throws {
        let big = MadeUp.bytes(700_000), files = [("a.txt", Data("hello".utf8)), ("deep/er/ü.bin", big), ("empty", Data())]
        let zip = try ZipArchive(zip(files))
        XCTAssertEqual(zip.files.map(\.name), files.map(\.0))
        XCTAssertEqual(zip.files.map(\.size), [5, 700_000, 0])
        for (entry, file) in Swift.zip(zip.files, files) { XCTAssertEqual(try zip.data(entry, atMost: 1 << 20), file.1) }
        let out = place("out")
        try zip.unpack(to: out)
        for file in files { XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent(file.0)), file.1) }
        assertTold("not empty") { try zip.unpack(to: out) }
        try zip.unpack(to: place("one"), only: "a.txt")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: place("one").path), ["a.txt"])
    }

    /// Made with Python, which compresses, and with folders of their own.
    func testMakesOnlySmallerWhatGetsSmaller() throws {
        var noise = Data(count: 900_000), value: UInt32 = 7
        for index in noise.indices { value = value &* 1_664_525 &+ 1_013_904_223; noise[index] = UInt8(truncatingIfNeeded: value >> 16) }
        let text = Data(String(repeating: "health=100;gold=2500;", count: 60_000).utf8), files = [("empty", Data()), ("noise.bin", noise), ("text.xml", text), ("tiny", Data("a".utf8))]
        let items = try files.map { file -> ZipArchive.Item in
            try file.1.write(to: place(file.0))
            return ZipArchive.Item(file.0, place(file.0))
        }
        try ZipArchive.pack(items, to: place("small.zip"), smaller: true)
        try ZipArchive.pack(items, to: place("same.zip"), smaller: true)
        XCTAssertLessThan(try Disk.size(of: place("small.zip")), noise.count + text.count / 20)
        XCTAssertEqual(try Data(contentsOf: place("small.zip")), try Data(contentsOf: place("same.zip")), "the same files make the same archive")
        let zip = try ZipArchive(place("small.zip"))
        XCTAssertEqual(zip.files.map(\.size), files.map(\.1.count))
        for (entry, file) in Swift.zip(zip.files, files) { XCTAssertEqual(try zip.data(entry, atMost: 4 << 20), file.1) }
    }

    func testReadsCompressedArchivesFromOtherPrograms() throws {
        let url = place("python.zip")
        try Self.compressed.write(to: url)
        let zip = try ZipArchive(url)
        XCTAssertEqual(zip.entries.map(\.isFolder), [true, false])
        XCTAssertEqual(try zip.data(zip.files[0], atMost: 1 << 20), Data(String(repeating: "abcdefghijklmnopqrstuvwxyz", count: 20_000).utf8))
    }

    func testAnyDamageIsNoticed() throws {
        let good = try Data(contentsOf: zip([("a.bin", MadeUp.bytes(400)), ("b.bin", MadeUp.bytes(60))])), url = place("bad.zip")
        // Whatever byte is wrong: it is refused, or the right contents come out. Never anything else, and never a crash.
        for place in good.indices {
            var bad = good
            bad[place] ^= 0x41
            try bad.write(to: url)
            guard let zip = try? ZipArchive(url) else { continue }
            for entry in zip.files { if let data = try? zip.data(entry) { XCTAssertTrue([MadeUp.bytes(400), MadeUp.bytes(60)].contains(data), "byte \(place)") } }
        }
        for length in stride(from: 0, to: good.count, by: 7) {
            try good.prefix(length).write(to: url)
            XCTAssertThrowsError(try ZipArchive(url))
        }
    }

    func testNamesThatLeadElsewhereAreRefused() throws {
        for name in ["../a", "a/../../b", "/etc/passwd", "a//b", "a\\b", "c:x", "", ".", "a\u{0}b"] {
            XCTAssertFalse(SafeName.isPath(name), name)
            XCTAssertThrowsError(try zip([(name, Data([1]))]), name)
        }
        XCTAssertThrowsError(try zip([("a", Data()), ("A", Data())]))
        // Somebody else's program may still write such an archive.
        var evil = try Data(contentsOf: zip([("aa/bb", Data([1]))]))
        while let range = evil.range(of: Data("aa/bb".utf8)) { evil.replaceSubrange(range, with: Data("../bb".utf8)) }
        try evil.write(to: place("evil.zip"))
        XCTAssertThrowsError(try ZipArchive(place("evil.zip")))
    }

    func testLinksAndLimits() throws {
        try FileManager.default.createSymbolicLink(at: place("link"), withDestinationURL: place("target"))
        XCTAssertThrowsError(try ZipArchive.pack([.init("link", place("link"))], to: place("l.zip")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: place("l.zip").path), "half an archive must not stay")
        try MadeUp.bytes(5000).write(to: place("five"))
        XCTAssertThrowsError(try ZipArchive.pack([.init("five", place("five"))], to: place("s.zip"), atMost: 5000))
        XCTAssertThrowsError(try ZipArchive.pack([], to: place("n.zip")))
    }

    func testStoppingWorks() async throws {
        let archive = try zip([("a", MadeUp.bytes(3_000_000))]), out = place("out")
        let work = Task { try await aside { while true { _ = try ZipArchive(archive).data(ZipArchive(archive).files[0], atMost: 1 << 24); try? FileManager.default.removeItem(at: out) } } as Void }
        try await Task.sleep(nanoseconds: 50_000_000)
        work.cancel()
        do { try await work.value; XCTFail("should stop") } catch is CancellationError {}
    }

    func testNamesForFiles() {
        XCTAssertEqual(SafeName.make("Kingdom Come: Deliverance"), "Kingdom Come_ Deliverance")
        XCTAssertEqual(SafeName.make(" .. "), "Save")
        XCTAssertEqual(SafeName.make(String(repeating: "x", count: 300)).count, 72)
    }

    /// zipfile.ZipFile(..., ZIP_DEFLATED) with the folder "d/" and "d/x.txt", 20,000 times the alphabet.
    static let compressed = Data(base64Encoded: "UEsDBBQAAAAAAAAAIQAAAAAAAAAAAAAAAAACAAAAZC9QSwMEFAAAAAgAJquZXeoCrtoWBQAAQO8HAAcAAABkL3gudHh07cm3AYAgAACwW7F3EezX+4VTsiYUZVU3bdcP4zQva9xS3o/zup83GGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHmp/kAUEsBAhQDFAAAAAAAAAAhAAAAAAAAAAAAAAAAAAIAAAAAAAAAAAAAAIABAAAAAGQvUEsBAhQDFAAAAAgAJquZXeoCrtoWBQAAQO8HAAcAAAAAAAAAAAAAAIABIAAAAGQveC50eHRQSwUGAAAAAAIAAgBlAAAAWwUAAAAA")!
}
