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
    /// Where a cover of a layer is on the screen.
    private func shown(_ layer: CoverZoom.Layer, _ zoom: CoverZoom, _ item: Int) -> CGRect {
        let cover = zoom.grids[layer.index].cover(item)
        let x: CGFloat = layer.origin.x + layer.scale * cover.minX, y: CGFloat = layer.origin.y + layer.scale * cover.minY
        return CGRect(x: x, y: y, width: layer.scale * cover.width, height: layer.scale * cover.height)
    }
    /// From one width to another in even steps.
    private func width(_ from: Double, _ times: Double, _ step: Int, of steps: Int) -> CGFloat {
        let part = Double(step) / Double(steps), factor: Double = pow(times, part)
        return CGFloat(from * factor)
    }

    func testEveryLayerRestsWhereThePageIs() {
        let zoom = zoom(1, 500, CGPoint(x: 700, y: 300))
        for index in zoom.grids.indices {
            let layers = zoom.layers(zoom.grids[index].width).filter { $0.opacity > 0.999 }
            XCTAssertEqual(layers.count, 1)
            XCTAssertEqual(layers[0].index, index)
            XCTAssertEqual(layers[0].scale, 1, accuracy: 1e-6)
            XCTAssertEqual(layers[0].origin.x, 0, accuracy: 1e-6)
            XCTAssertEqual(layers[0].origin.y, -zoom.offsets[index], accuracy: 1e-6)
            XCTAssertEqual(layers[0].words, 1, accuracy: 1e-6)
            XCTAssertTrue((0...max(0, zoom.grids[index].length - screen.height)).contains(zoom.offsets[index]))
        }
        XCTAssertEqual(zoom.offsets[1], 500)
    }
    func testCoversFollowTheFingersEvenly() {
        let zoom = zoom(2, 400, CGPoint(x: 900, y: 400))
        var last: (CGRect, CGFloat)?
        for step in 0...600 {
            let width = zoom.reach(self.width(420, 0.22, step, of: 600)), layers = zoom.layers(width)
            for layer in layers { XCTAssertEqual(layer.origin.x + layer.scale * 900, 900, accuracy: 1e-6) }
            // Both layers show the cover between the fingers at the same height, in the same size.
            let places = layers.map { shown($0, zoom, zoom.item) }
            for place in places {
                XCTAssertEqual(place.width, width, accuracy: 1e-6)
                XCTAssertEqual(place.minY, places[0].minY, accuracy: 1e-6)
            }
            XCTAssertGreaterThan(layers.map(\.opacity).max() ?? 0, 0.999)
            if let last {
                XCTAssertLessThan(width, last.1)
                XCTAssertLessThan(abs(places[0].midY - last.0.midY), 10)
            }
            last = (places[0], width)
            XCTAssertTrue(layers.allSatisfy { zoom.near(width).contains($0.index) })
        }
    }
    func testEverythingOnTheScreenIsDrawn() {
        for (offset, touch) in [(0, CGPoint(x: 100, y: 60)), (600, CGPoint(x: 1000, y: 650))] as [(CGFloat, CGPoint)] {
            let zoom = zoom(1, offset, touch, items: 80), all = CGRect(origin: .zero, size: screen)
            for step in 0...80 {
                let wide = zoom.reach(width(500, 0.12, step, of: 80))
                for layer in zoom.layers(wide) {
                    let drawn = zoom.items(layer.index)
                    for item in 0..<80 where shown(layer, zoom, item).intersects(all) { XCTAssertTrue(drawn.contains(item), "\(item) in \(layer.index)") }
                }
            }
        }
    }
    func testFewGamesAndTheEnds() {
        let zoom = zoom(1, 0, CGPoint(x: 1100, y: 700), items: 2)
        XCTAssertEqual(zoom.item, 1)
        XCTAssertEqual(zoom.offsets, Array(repeating: 0, count: 6))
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
