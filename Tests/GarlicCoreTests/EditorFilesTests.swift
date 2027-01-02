import XCTest
@testable import GarlicCore

final class EditorFilesTests: XCTestCase {
    private func entry(_ name: String, sha: String = String(repeating: "a", count: 40), type: String = "file", size: Int = 100) -> String {
        "{\"name\":\"\(name)\",\"sha\":\"\(sha)\",\"type\":\"\(type)\",\"size\":\(size),\"path\":\"Editors/\(name)\"}"
    }
    func testOnlyEditorsAreTakenFromTheFolder() throws {
        let list = "[" + [entry("PPSA00001 Example Quest.js"), entry("Editor Guide.md"), entry("PPSA00002 Folder.js", type: "dir"), entry("PPSA00003.js"), entry("PPSA00004 Large.js", size: 30_000_000), entry("PPSA00005 Odd.js", sha: "../../x")].joined(separator: ",") + "]"
        XCTAssertEqual(try EditorFile.list(Data(list.utf8)).map(\.game), ["PPSA00001"])
        XCTAssertThrowsError(try EditorFile.list(Data("{\"message\":\"Not Found\"}".utf8)))
    }
    func testContentIsComparedTheWayGitDoes() {
        // "git hash-object" of a file with "hello" and a line break.
        let file = EditorFile(game: "PPSA00001", name: "PPSA00001 Example Quest.js", sha: "ce013625030ba8dba906f756967f9e9ca394464a")
        XCTAssertTrue(file.isContent(Data("hello\n".utf8)))
        XCTAssertFalse(file.isContent(Data("hello".utf8)))
    }
    func testNamesFitTheirPattern() {
        XCTAssertTrue(EditorFile.fits("autosave171.whs", "*.whs"))
        XCTAssertTrue(EditorFile.fits("SLOT1.SAV", "slot?.sav"))
        XCTAssertFalse(EditorFile.fits("slot10.sav", "slot?.sav"))
        XCTAssertFalse(EditorFile.fits("slot1xsav", "slot?.sav"))
        XCTAssertTrue(EditorFile.fits("a+b(1).dat", "a+b(*).dat"))
        XCTAssertTrue(EditorFile.fits("save1.dat.dat", "*1*.dat"))
        XCTAssertTrue(EditorFile.fits("slot", "slot*"))
        XCTAssertFalse(EditorFile.fits("slot", "slot?"))
        XCTAssertFalse(EditorFile.fits("slot.sav.bak", "slot*.sav"))
    }
}
