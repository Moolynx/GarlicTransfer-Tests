import XCTest
@testable import GarlicCore

final class CoverZoomTests: XCTestCase {
    private let screen = CGSize(width: 1194, height: 720)
    /// Three to eight columns, as on an iPad.
    private func grids(_ items: Int = 30) -> [CoverGrid] {
        (3...8).map { (columns: Int) -> CoverGrid in
            // In small steps, because Swift on a Mac takes too long for it in one line.
            let gaps = CGFloat(columns - 1) * 24, width: CGFloat = (1114 - gaps) / CGFloat(columns), small = columns > 6
            let words: CGFloat = small ? 40 : 54, rowGap: CGFloat = small ? 24 : 28
            return CoverGrid(items: items, columns: columns, width: width, gap: 24, margin: 40, words: words, rowGap: rowGap, top: 14, end: 28)
        }
    }
    private func zoom(_ now: Int, _ offset: CGFloat, _ touch: CGPoint, items: Int = 30) -> CoverZoom { CoverZoom(grids: grids(items), now: now, offset: offset, screen: screen, touch: touch)! }
    /// From one width to another in even steps.
    private func width(_ from: Double, _ times: Double, _ step: Int, of steps: Int) -> CGFloat {
        let part = Double(step) / Double(steps), factor: Double = pow(times, part)
        return CGFloat(from * factor)
    }

    func testEverySizeIsThePageItself() {
        let zoom = zoom(1, 500, CGPoint(x: 700, y: 300)), all = CGRect(origin: .zero, size: screen)
        for (index, grid) in zoom.grids.enumerated() {
            let offset = zoom.offset(grid.width, index), places = zoom.places(grid.width, index, next: index, part: 0)
            XCTAssertTrue((0...max(0, grid.length - screen.height)).contains(offset))
            var seen = Set<Int>()
            for place in places {
                guard let item = place.new else { continue }
                let cover = grid.cover(item)
                XCTAssertEqual(place.frame.minX, cover.minX, accuracy: 1e-6)
                XCTAssertEqual(place.frame.minY, cover.minY - offset, accuracy: 1e-6)
                XCTAssertEqual(place.frame.width, cover.width, accuracy: 1e-6)
                XCTAssertEqual(place.shown, 1, accuracy: 1e-6)
                XCTAssertTrue(seen.insert(item).inserted)
            }
            // The change to these columns ends with the same picture.
            for place in zoom.places(grid.width, 1, next: index, part: 1) where place.new != nil && place.new == place.old { XCTAssertEqual(place.shown, 1, accuracy: 1e-6) }
            XCTAssertEqual(Set(zoom.places(grid.width, 1, next: index, part: 1).compactMap(\.new)), seen)
            for item in 0..<30 where grid.cover(item).offsetBy(dx: 0, dy: -offset).intersects(all) { XCTAssertTrue(seen.contains(item), "\(item) in \(index)") }
        }
        XCTAssertEqual(zoom.offset(zoom.grids[1].width, 1), 500, accuracy: 1e-6)
    }
    func testCoversFollowTheFingersEvenly() {
        let zoom = zoom(2, 400, CGPoint(x: 900, y: 400), items: 80)
        var last: [Int: CGRect] = [:]
        for step in 0...600 {
            let width = zoom.reach(self.width(420, 0.22, step, of: 600)), places = zoom.places(width, 2, next: 2, part: 0)
            var now: [Int: CGRect] = [:]
            for place in places {
                // No place ever holds another cover while the fingers move.
                XCTAssertEqual(place.old, place.new)
                XCTAssertEqual(place.frame.width, width, accuracy: 1e-6)
                let id = (place.row + 100) * 100 + place.column
                now[id] = place.frame
                guard let before = last[id] else { continue }
                XCTAssertLessThan(abs(place.frame.minX - before.minX), 14)
                XCTAssertLessThan(abs(place.frame.minY - before.minY), 24)
                XCTAssertLessThan(place.frame.width, before.width)
            }
            XCTAssertFalse(now.isEmpty)
            last = now
        }
    }
    func testFewGamesStayWhereTheyAre() {
        let zoom = zoom(1, 0, CGPoint(x: 1100, y: 700), items: 2)
        XCTAssertEqual(zoom.item, 1)
        for step in 0...60 {
            let width = zoom.reach(self.width(500, 0.15, step, of: 60)), places = zoom.places(width, 1, next: 4, part: 0.5)
            XCTAssertEqual(places.map(\.old), [0, 1])
            XCTAssertEqual(places.map(\.new), [0, 1])
            XCTAssertEqual(places[0].frame.minX, 40, accuracy: 1e-6)
            XCTAssertEqual(places[0].frame.minY, 14, accuracy: 1e-6)
            XCTAssertEqual(places[1].frame.minX, 64 + width, accuracy: 1e-6)
        }
        XCTAssertEqual(zoom.nearest(1000), 0)
        XCTAssertEqual(zoom.nearest(10), 5)
        XCTAssertLessThan(zoom.reach(2 * zoom.grids[0].width), 1.3 * zoom.grids[0].width)
        XCTAssertNil(CoverZoom(grids: grids(0), now: 1, offset: 0, screen: screen, touch: .zero))
    }
    func testSpringDoesNotGoTooFar() {
        var spring = SoftSpring(place: 0.2, speed: 0, goal: 0), seconds = 0.0
        while !spring.rests, seconds < 2 {
            spring.move(1 / 120)
            seconds += 1 / 120
            XCTAssertGreaterThanOrEqual(spring.place, -1e-9)
        }
        XCTAssertLessThan(seconds, 0.5)
    }
}
