import XCTest
@testable import GarlicCore

final class WorkProgressTests:XCTestCase {
    func testStepClampsBytesAndHidesUnknownTotals() {
        XCTAssertEqual(WorkStep(.uploading,done:50,total:200).fraction,0.25)
        XCTAssertEqual(WorkStep(.uploading,done:500,total:200).fraction,1)
        XCTAssertEqual(WorkStep(.uploading,done:-5,total:200).done,0)
        XCTAssertNil(WorkStep(.downloading,done:50,total:0).fraction)
        XCTAssertNil(WorkStep(.downloading,done:50,total:-1).fraction)
    }
    func testJobShareNeverGoesBackwardsThroughTheStages() {
        let steps=[WorkStep(.preparing),WorkStep(.uploading,done:0,total:10),WorkStep(.uploading,done:5,total:10),
                   WorkStep(.uploading,done:10,total:10),WorkStep(.waiting),WorkStep(.processing),
                   WorkStep(.downloading),WorkStep(.downloading,done:5,total:10),WorkStep(.downloading,done:10,total:10)]
        let shares=steps.map(\.jobShare)
        XCTAssertEqual(shares,shares.sorted())
        XCTAssertEqual(shares.first,0)
        XCTAssertEqual(shares.last ?? 0,1,accuracy:0.0001)
    }
    func testOneSaveMovesTheBarBeforeItFinishes() {
        // The old display stayed at 0 of 1 until the only save was done.
        XCTAssertEqual(WorkOverall.fraction(finished:0,total:1,shares:[0.45]),0.45,accuracy:0.0001)
        XCTAssertEqual(WorkOverall.fraction(finished:1,total:4,shares:[0.5,0.5]),0.5,accuracy:0.0001)
        // One server job holding three of the four saves, half done.
        XCTAssertEqual(WorkOverall.fraction(finished:1,total:4,shares:[1.5]),0.625,accuracy:0.0001)
        XCTAssertEqual(WorkOverall.fraction(finished:4,total:4,shares:[]),1)
        XCTAssertEqual(WorkOverall.fraction(finished:3,total:3,shares:[1]),1)
        XCTAssertEqual(WorkOverall.fraction(finished:0,total:0,shares:[1]),0)
    }
    func testSpeedAndTimeLeft() {
        var speed=TransferSpeed(window:8)
        speed.add(bytes:0,at:0)
        XCTAssertNil(speed.bytesPerSecond)
        speed.add(bytes:20,at:2)
        XCTAssertEqual(speed.bytesPerSecond ?? 0,10,accuracy:0.0001)
        XCTAssertEqual(speed.secondsRemaining(total:120),10)
        XCTAssertNil(speed.secondsRemaining(total:20))
    }
    func testSpeedFollowsRecentSamplesAndRestarts() {
        var speed=TransferSpeed(window:4)
        for second in 0...20 {speed.add(bytes:Int64(second)*100,at:Double(second))}
        for second in 21...30 {speed.add(bytes:2000+Int64(second-20)*10,at:Double(second))}
        XCTAssertEqual(speed.bytesPerSecond ?? 0,10,accuracy:0.0001)
        speed.add(bytes:0,at:31)
        XCTAssertNil(speed.bytesPerSecond)
    }
    func testStalledTransferHasNoEstimate() {
        var speed=TransferSpeed(window:4)
        for second in 0...10 {speed.add(bytes:500,at:Double(second))}
        XCTAssertNil(speed.bytesPerSecond)
        XCTAssertNil(speed.secondsRemaining(total:1000))
    }
    func testClock() {
        XCTAssertEqual(WorkClock.text(-1),"0:00")
        XCTAssertEqual(WorkClock.text(45),"0:45")
        XCTAssertEqual(WorkClock.text(725),"12:05")
        XCTAssertEqual(WorkClock.text(3723),"1:02:03")
    }
}
