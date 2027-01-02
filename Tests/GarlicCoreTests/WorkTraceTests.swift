import Foundation
import XCTest
@testable import GarlicCore

final class WorkTraceTests: XCTestCase {
    private let begin = Date(timeIntervalSince1970: 1_798_000_000)
    private func at(_ seconds: Double) -> Date { begin.addingTimeInterval(seconds) }
    private func size(_ bytes: Int64) -> String { bytes < 1_000_000 ? "\(bytes / 1000) KB" : "\(bytes / 1_000_000) MB" }
    private let whole: Int64 = 498_000_000

    private func told(_ trace: WorkTrace, _ now: Date) -> [String] {
        trace.steps.map { step in
            let running = !trace.isOver && step.ended == nil
            return ([step.title(.decrypt, running: running), WorkClock.text(step.seconds(now))] + step.facts(running: running, now: now, size: size)).joined(separator: " | ")
        }
    }

    func testAWholeJob() {
        var trace = WorkTrace()
        trace.tell(WorkStep(.preparing), at: at(0))
        XCTAssertTrue(trace.steps.isEmpty)
        trace.tell(.parts(0, of: 50), at: at(1))
        trace.tell(WorkStep(.uploading, done: 0, total: whole), at: at(1))
        trace.tell(WorkStep(.uploading, done: 210_000_000, total: whole), at: at(31))
        trace.tell(.again(part: 22, tries: 1, because: "GarlicSaves answered 503"), at: at(31))
        trace.tell(.again(part: 22, tries: 2, because: "GarlicSaves answered 503"), at: at(33))
        XCTAssertEqual(told(trace, at(41)), ["Uploading to GarlicSaves | 0:40 | 210 of 498 MB, 5 MB/s, 1 part sent twice"])
        trace.tell(WorkStep(.uploading, done: whole, total: whole), at: at(70))
        trace.tell(.place(3, of: 9), at: at(72))
        trace.tell(WorkStep(.waiting), at: at(72))
        trace.tell(.place(1, of: 7), at: at(80))
        XCTAssertEqual(told(trace, at(82)).last, "Waiting in the queue | 0:10 | Place 1, began at place 3 of 9")
        trace.tell(WorkStep(.processing), at: at(84))
        XCTAssertEqual(told(trace, at(90)).last, "Decrypting on GarlicSaves | 0:06")
        trace.tell(WorkStep(.downloading), at: at(125))
        trace.tell(WorkStep(.downloading, done: 309_000_000, total: whole), at: at(169))
        XCTAssertEqual(told(trace, at(169)), ["Uploaded to GarlicSaves | 1:11 | 498 MB, 7 MB/s, 1 part sent twice", "Waited in the queue | 0:12 | From place 3 of 9", "Decrypted on GarlicSaves | 0:41",
                                              "Downloading from GarlicSaves | 0:44 | 309 of 498 MB, 7 MB/s"])
        trace.tell(WorkStep(.downloading, done: whole, total: whole), at: at(195))
        trace.check(at: at(196))
        trace.finish(at: at(197))
        XCTAssertEqual(told(trace, at(500)).last, "Downloaded from GarlicSaves | 1:11 | 498 MB, 7 MB/s")
        trace.tell(WorkStep(.uploading, done: 5, total: 9), at: at(600))
        XCTAssertEqual(trace.steps.count, 4)
    }

    func testWhyItStopped() {
        var trace = WorkTrace()
        trace.tell(.parts(0, of: 50), at: at(0))
        trace.tell(WorkStep(.uploading, done: 210_000_000, total: whole), at: at(30))
        trace.tell(.parts(21, of: 50), at: at(30))
        for tries in 1...5 { trace.tell(.again(part: 22, tries: tries, because: "GarlicSaves answered 503"), at: at(30 + Double(tries))) }
        trace.tell(.stopped("GarlicSaves answered 503: Service Unavailable"), at: at(38))
        XCTAssertEqual(told(trace, at(99)), ["Upload to GarlicSaves stopped | 0:38 | GarlicSaves answered 503: Service Unavailable | After 210 of 498 MB, at part 22 of 50, tried 5 times"])

        // GarlicSaves asked for a break, and then it went on.
        trace.tell(WorkStep(.preparing), at: at(100))
        trace.tell(WorkStep(.uploading, done: whole, total: whole), at: at(100))
        XCTAssertEqual(told(trace, at(110)).last, "Uploading to GarlicSaves | 0:10 | 498 of 498 MB")

        var other = WorkTrace()
        other.tell(WorkStep(.uploading, done: 1, total: 1), at: at(0))
        other.tell(WorkStep(.processing), at: at(5))
        other.tell(.stopped("Could not mount the save"), at: at(20))
        XCTAssertEqual(told(other, at(99)).last, "GarlicSaves could not decrypt this save | 0:15 | Could not mount the save")

        var third = WorkTrace()
        third.tell(WorkStep(.downloading, done: 9, total: 9), at: at(0))
        third.check(at: at(1))
        third.tell(.stopped("GarlicSaves sent back a save of another game."), at: at(1))
        XCTAssertEqual(told(third, at(99)).last, "The download could not be used | 0:00 | GarlicSaves sent back a save of another game.")
    }

    /// An upload that carries on has not sent the first half in one second.
    func testSpeedAfterCarryingOn() {
        var trace = WorkTrace()
        trace.tell(.parts(25, of: 50), at: at(0))
        trace.tell(WorkStep(.uploading, done: 250_000_000, total: whole), at: at(0))
        trace.tell(WorkStep(.uploading, done: 300_000_000, total: whole), at: at(10))
        XCTAssertEqual(trace.steps[0].speed(at(10)), 5_000_000)
        trace.pause(at: at(10))
        XCTAssertTrue(trace.isOver)
    }

    func testAmounts() {
        XCTAssertEqual(WorkTrace.Step.amount(980_000, 2_000_000, size), "980 KB of 2 MB")
        XCTAssertEqual(WorkTrace.Step.amount(1_000_000, 2_000_000, size), "1 of 2 MB")
    }
}
