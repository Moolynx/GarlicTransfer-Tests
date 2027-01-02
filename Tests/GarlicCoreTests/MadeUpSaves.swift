import Foundation
import XCTest
@testable import GarlicCore

/// Saves that look real to the app but hold nothing of anybody.
enum MadeUp {
    static let account = "0123456789abcdef"

    static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("made-up-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Bytes that do not repeat soon, so a mistake in the order shows.
    static func bytes(_ count: Int, seed: Int = 1) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: ($0 &* 31 &+ seed) ^ ($0 >> 8)) }) }

    /// A `param.sfo`. Values are text, or an account.
    static func sfo(game: String = "PPSA00001", account: String? = MadeUp.account, more: [(String, String)] = []) -> Data {
        var fields: [(name: String, kind: UInt16, value: Data)] = [("TITLE_ID", 0x0204, Data(game.utf8) + Data([0]))] + more.map { ($0.0, 0x0204, Data($0.1.utf8) + Data([0])) }
        if let account { fields.append(("ACCOUNT_ID", 0x0004, Data(hexText: account)!)) }
        var names = Data(), values = Data(), index = Data()
        for field in fields {
            index += Data(little: UInt16(names.count)) + Data(little: field.kind) + Data(little: UInt32(field.value.count))
            index += Data(little: UInt32(field.value.count + 2)) + Data(little: UInt32(values.count))
            names += Data(field.name.utf8) + Data([0])
            values += field.value + Data(count: 2)
        }
        let start = UInt32(20 + index.count)
        return Data([0, 0x50, 0x53, 0x46, 1, 1, 0, 0]) + Data(little: start) + Data(little: start + UInt32(names.count)) + Data(little: UInt32(fields.count)) + index + names + values
    }

    static func notes(game: String = "PPSA00001", name: String = "sdimg_slot0", image: Int = 1_000_000) -> Data {
        Data(#"{"schema_version":1,"platform":"PS5","title_id":"\#(game)","encrypted_name":"\#(name)","original_image_size_bytes":\#(image)}"#.utf8)
    }

    /// The files of one decrypted save.
    static func save(_ home: String = "", game: String = "PPSA00001", name: String = "sdimg_slot0", image: Int = 1_000_000, data: Data = bytes(3000)) -> [(String, Data)] {
        [(home + "chives.json", notes(game: game, name: name, image: image)), (home + "data/slot.bin", data),
         (home + "sce_sys/keystone", bytes(96)), (home + "sce_sys/param.sfo", sfo(game: game))]
    }

    static func image(_ size: Int = 5000, seed: Int = 1) -> Data {
        var image = bytes(size, seed: seed)
        image[0] = 2
        image.place(Data("pfsSKKey".utf8), at: 0x800)
        return image
    }

    @discardableResult
    static func zip(_ files: [(String, Data)], at place: URL) throws -> URL {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try ZipArchive.pack(files.enumerated().map { index, file in
            let url = folder.appendingPathComponent("\(index)")
            try file.1.write(to: url)
            return ZipArchive.Item(file.0, url)
        }, to: place)
        return place
    }
}

/// A folder that goes away after each test.
class FolderCase: XCTestCase {
    private(set) var folder = URL(fileURLWithPath: "/")
    override func setUpWithError() throws { folder = try MadeUp.folder() }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }
    func place(_ name: String) -> URL { folder.appendingPathComponent(name) }
    func zip(_ files: [(String, Data)], _ name: String = UUID().uuidString + ".zip") throws -> URL { try MadeUp.zip(files, at: place(name)) }

    func assertTold(_ part: String, file: StaticString = #filePath, line: UInt = #line, _ work: () throws -> Void) {
        XCTAssertThrowsError(try work(), file: file, line: line) { error in
            XCTAssertTrue(error.localizedDescription.contains(part), "said: \(error.localizedDescription)", file: file, line: line)
        }
    }
}
