import XCTest
@testable import GarlicCore

final class SaveTicksTests:XCTestCase {
    private let a=UUID(),b=UUID(),c=UUID(),queued=UUID()
    private var available:Set<UUID> {[a,b,c]}
    private var game:Set<UUID> {[a,b,c,queued]}

    func testParentShowsOffPartialAndOn() {
        XCTAssertEqual(SaveTicks.state(game,ticked:[],available:available),.off)
        XCTAssertEqual(SaveTicks.state(game,ticked:[a],available:available),.partial)
        // A queued save cannot be ticked and must not hold the parent at partial.
        XCTAssertEqual(SaveTicks.state(game,ticked:[a,b,c],available:available),.on)
    }
    func testParentWithNothingToChooseIsUnavailable() {
        XCTAssertEqual(SaveTicks.state([queued],ticked:[],available:available),.unavailable)
        XCTAssertEqual(SaveTicks.state([],ticked:[a],available:available),.unavailable)
        XCTAssertEqual(SaveTicks.toggled([queued],ticked:[a],available:available),[a])
    }
    func testTogglingParentFillsThenClears() {
        let filled=SaveTicks.toggled(game,ticked:[b],available:available)
        XCTAssertEqual(filled,[a,b,c])
        XCTAssertFalse(filled.contains(queued))
        XCTAssertEqual(SaveTicks.toggled(game,ticked:filled,available:available),[])
    }
    func testTogglingOneChildLeavesOthersAlone() {
        XCTAssertEqual(SaveTicks.toggled([a],ticked:[b],available:available),[a,b])
        XCTAssertEqual(SaveTicks.toggled([b],ticked:[a,b],available:available),[a])
    }
    func testSaveThatStopsBeingAvailableNoLongerCounts() {
        XCTAssertEqual(SaveTicks.state([a,b],ticked:[a,b],available:[b]),.on)
        XCTAssertEqual(SaveTicks.state([a],ticked:[a],available:[b]),.unavailable)
    }
    func testFilesOfASave() {
        let all=["1","2","3"]
        var picks=GamePicks()
        picks.turn(["1"],of:a,all:all)
        XCTAssertEqual(picks.files,[a:["1"]])
        XCTAssertEqual(picks.state([a]),.partial)
        XCTAssertEqual(picks.state([a,b]),.partial)
        XCTAssertEqual(picks.state([b]),.off)
        XCTAssertEqual(picks.state(all,of:a),.partial)
        XCTAssertEqual(picks.state(["2"],of:a),.off)
        // The circle above the files takes all of them, and then it is the save.
        picks.turn(all,of:a,all:all)
        XCTAssertEqual(picks.saves,[a])
        XCTAssertEqual(picks.count,0)
        XCTAssertEqual(picks.state(all,of:a),.on)
        XCTAssertTrue(picks.has("2",of:a))
        // Without one of its files it is not the whole save any more.
        picks.turn(["2"],of:a,all:all)
        XCTAssertEqual(picks.saves,[])
        XCTAssertEqual(picks.files,[a:["1","3"]])
        picks.turn(["1"],of:b,all:["1","2"])
        XCTAssertEqual(picks.count,3)
        // A search found two of them, and one is ticked: both.
        picks.turn(["1","2"],of:b,all:["1","2","3"])
        XCTAssertEqual(picks.files[b],["1","2"])
        picks.turn(["1","2"],of:b,all:["1","2","3"])
        XCTAssertNil(picks.files[b])
        XCTAssertEqual(picks.state([],of:b),.unavailable)
    }
    func testAWholeSaveTakesThePlaceOfItsFiles() {
        var picks=GamePicks()
        picks.turn(["1"],of:a,all:["1","2"])
        picks.turn([a,b])
        XCTAssertEqual(picks.saves,[a,b])
        XCTAssertEqual(picks.files,[:])
        picks.turn(["1"],of:a,all:["1","2"])
        XCTAssertEqual(picks.state([a,b]),.partial)
        picks.turn([a,b])
        XCTAssertEqual(picks.saves,[a,b])
        picks.turn([a,b])
        XCTAssertEqual(picks,GamePicks())
        // A file that is gone meanwhile does not count.
        picks.turn(["1","2"],of:a,all:["1","2","3"])
        picks.turn(["3"],of:a,all:["1","3"])
        XCTAssertEqual(picks.saves,[a])
    }
}
