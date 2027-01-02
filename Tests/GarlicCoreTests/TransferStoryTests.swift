import XCTest
@testable import GarlicCore

final class TransferStoryTests: XCTestCase {
    private func story(_ lines: [(Double, String)], running: Bool = true, problem: Int? = nil) -> TransferStory {
        let start = Date(timeIntervalSince1970: 1_000_000)
        return TransferStory(lines.enumerated().map { (start.addingTimeInterval($1.0), $1.1, $0 == problem) }, running: running) { $0 == "PPSA01234" ? "Some Game" : $0 }
    }
    private let connecting: [(Double, String)] = [
        (0, "[GarlicSaves] Checking the queue of GarlicSaves"), (1, "[GarlicSaves] GarlicSaves has 4 jobs waiting"), (1, "Connecting to your PS5"), (2, "[PS5] Asking for session keys"),
        (3, "[PS5] GarlicSaves works on the session keys"), (8, "Waiting for your PS5 to accept")]

    func testConnecting() {
        let events = story(connecting).events
        XCTAssertEqual(events.map(\.title), ["Checked GarlicSaves", "Secure connection ready", "Waiting for your PS5 to accept"])
        XCTAssertEqual(events.map(\.fact), ["4 jobs waiting", "GarlicSaves made the session keys", ""])
        XCTAssertEqual(events.map(\.state), [.done, .done, .now])
        XCTAssertEqual(events.map { $0.seconds(Date(timeIntervalSince1970: 1_000_032)) }, [1, 7, 24])
    }
    func testImporting() {
        let events = story(connecting + [(9, "Hold the power button on your PS5 until it beeps, then release it"), (47, "Your PS5 accepted. Opening its saves"), (48, "[PS5] Asking for session keys"),
            (55, "Reading the list of saves"), (70, "[PS5] List of saves: 18432 bytes."), (70, "[PS5] Your PS5 has saves of 14 games."), (71, "[PS5] Folders called like another version: A is of B."),
            (90, "[PS5] Importing PPSA01234, 760.2 MB.")]).events
        XCTAssertEqual(events.map(\.title), ["Checked GarlicSaves", "Secure connection ready", "Your PS5 accepted", "Opened the saves on your PS5", "List of saves received", "Importing Some Game"])
        XCTAssertEqual(events.suffix(2).map(\.fact), ["14 games", "760.2 MB"])
        XCTAssertEqual(events[2].seconds(), 39)
        XCTAssertEqual(Set(events.map(\.id)).count, events.count)
        // Afterwards nothing runs any more.
        XCTAssertEqual(story(connecting, running: false).events.last?.title, "Your PS5 accepted")
    }
    /// The queue is asked while the app already does something else.
    func testUploading() {
        let events = story([(0, "Checking your saves"), (0, "[GarlicSaves] Checking the queue of GarlicSaves"), (1, "[GarlicSaves] GarlicSaves is busy, with 61 jobs waiting. The keys may come too late"),
            (4, "[App] Prepared 4 files of 1 game, 512 bytes."), (5, "[PS5] Ready. The PS5 can come over IPv4."), (5, "Waiting for your PS5"), (40, "Your PS5 sees this iPad. Choose GarlicTransfer there"),
            (60, "Your PS5 chose this iPad. Connecting"), (61, "[PS5] Port 1004 greeted over 10.0.0.2. Asking for session keys."), (70, "Your PS5 is connected. It gets the saves next"),
            (71, "Your PS5 is getting ready. That takes about a minute"), (130, "[PS5] Saves are on their way: 7"), (150, "[PS5] The saves of Some Game are across."),
            (151, "[PS5] All 4 files sent. Waiting for the PS5 to confirm."), (155, "Uploaded to PS5")], running: false).events
        XCTAssertEqual(events.map(\.title), ["Checked GarlicSaves", "Checked your saves", "Your PS5 found this \(Here.device)", "Chosen on your PS5", "Secure connection ready", "Your PS5 is ready", "Uploaded", "Your PS5 confirmed", "Uploaded to PS5"])
        XCTAssertEqual(events[0].fact, "Busy, 61 jobs waiting")
        XCTAssertEqual(events[1].fact, "4 files of 1 game")
        XCTAssertEqual(events[6].fact, "Some Game")
        XCTAssertTrue(events.allSatisfy { $0.state == .done })
    }
    func testTrouble() {
        let stopped = story(connecting + [(20, "[App] Stopped.")], running: false).events
        XCTAssertEqual(stopped.last?.title, "Waiting for your PS5 to accept")
        XCTAssertEqual(stopped.last?.fact, "Stopped by you")
        XCTAssertEqual(stopped.last?.state, .trouble)
        let broken = story(connecting + [(20, "[App] The PS5 did not answer.")], running: false, problem: 6).events
        XCTAssertEqual(broken.last?.fact, "The PS5 did not answer.")
        XCTAssertEqual(broken.last?.state, .trouble)
        XCTAssertEqual(broken.last?.seconds(), 12)
    }
    /// A copy that was only made for the upload leaves the edits as they are, and they count as uploaded.
    func testPassedOn() {
        let day = { Date(timeIntervalSince1970: $0) }
        XCTAssertEqual(SaveNextStep.next(decrypted: day(1), edited: day(5), encrypted: nil, uploaded: nil, passed: day(6)), .done)
        XCTAssertEqual(SaveNextStep.next(decrypted: day(1), edited: day(7), encrypted: nil, uploaded: nil, passed: day(6)), .encrypt)
        XCTAssertEqual(SaveNextStep.next(decrypted: day(1), edited: day(5), encrypted: day(8), uploaded: nil, passed: day(6)), .upload)
        XCTAssertEqual(SaveNextStep.next(decrypted: day(1), edited: day(5), encrypted: nil, uploaded: nil), .encrypt)
    }
}
