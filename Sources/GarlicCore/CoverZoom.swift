import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The covers of the games with one number of columns. Everything is measured on the page, from its top left.
public struct CoverGrid: Equatable, Sendable {
    public let items, columns: Int
    /// How wide a cover is, the room between two of them, and beside all of them.
    public let width, gap, margin: CGFloat
    /// The room for the words below a cover, and between two rows.
    public let words, rowGap: CGFloat
    /// What stands above the covers, and the room that follows them.
    public let top, end: CGFloat

    public init(items: Int, columns: Int, width: CGFloat, gap: CGFloat, margin: CGFloat, words: CGFloat, rowGap: CGFloat, top: CGFloat, end: CGFloat) {
        (self.items, self.columns) = (items, max(1, columns))
        (self.width, self.gap, self.margin, self.words, self.rowGap, self.top, self.end) = (width, gap, margin, words, rowGap, top, end)
    }
    public static let shape: CGFloat = 0.8
    public var coverHeight: CGFloat { width / Self.shape }
    /// From one row to the next one.
    public var row: CGFloat { coverHeight + words + rowGap }
    public var rows: Int { (items + columns - 1) / columns }
    /// How long the page is.
    public var length: CGFloat { top + CGFloat(rows) * row - (rows > 0 ? rowGap : 0) + end }
    public func cover(_ item: Int) -> CGRect {
        CGRect(x: margin + CGFloat(item % columns) * (width + gap), y: top + CGFloat(item / columns) * row, width: width, height: coverHeight)
    }
    /// The cover at this place, or the one closest to it.
    public func item(at place: CGPoint) -> Int {
        let column = ((place.x - margin + gap / 2) / (width + gap)).rounded(.down), line = ((place.y - top) / row).rounded(.down)
        return max(0, min(items - 1, Int(max(0, min(CGFloat(rows - 1), line))) * columns + Int(max(0, min(CGFloat(columns - 1), column)))))
    }
}

/// Two fingers on the covers. Every number of columns is a layer, and both layers around the size between the fingers
/// have covers of exactly that size. The row of the cover under the fingers is at the same height in both, and nothing
/// moves sideways, so one layer can fade into the other one without a jump.
public struct CoverZoom: Sendable {
    /// Where a layer is right now: its page is this much larger and begins here.
    public struct Layer: Sendable {
        public let index: Int
        public let scale: CGFloat
        public let origin: CGPoint
        public let opacity, words: CGFloat
    }
    /// From the largest covers to the smallest ones.
    public let grids: [CoverGrid]
    public let screen: CGSize
    /// The cover under the fingers.
    public let item: Int
    /// How far each layer is scrolled when nobody touches it.
    public let offsets: [CGFloat]
    /// What grows away from it and shrinks towards it, from the left.
    private let middle: CGFloat
    /// The height under the fingers, on each page and then on the screen.
    private let points, places: [CGFloat]

    /// - Parameters:
    ///   - now: the layer that is on the screen, scrolled this far.
    ///   - touch: where the fingers are on the screen.
    ///   - middle: for another middle than the fingers.
    public init?(grids: [CoverGrid], now: Int, offset: CGFloat, screen: CGSize, touch: CGPoint, middle: CGFloat? = nil) {
        guard grids.indices.contains(now), grids[now].items > 0, screen.width > 0, screen.height > 0 else { return nil }
        let there = CGPoint(x: touch.x, y: touch.y + offset), item = grids[now].item(at: there), cover = grids[now].cover(item)
        let down = max(0, min(1, (there.y - cover.minY) / cover.height))
        let points = grids.map { grid -> CGFloat in
            let cover = grid.cover(item)
            return cover.minY + down * cover.height
        }
        let height = points[now] - offset
        let offsets = grids.indices.map { $0 == now ? offset : max(0, min(points[$0] - height, grids[$0].length - screen.height)) }
        (self.grids, self.screen, self.item, self.points, self.offsets, self.middle) = (grids, screen, item, points, offsets, middle ?? touch.x)
        places = zip(points, offsets).map { $0 - $1 }
    }

    /// How wide a cover is when the fingers want this width. At the ends it only gives a little.
    public func reach(_ width: CGFloat) -> CGFloat {
        let most = grids[0].width, least = grids[grids.count - 1].width
        if width < least { return least * pow(max(0.01, width / least), 0.3) }
        return width > most ? most * pow(width / most, 0.3) : width
    }
    /// The layer whose covers are closest to this width.
    public func nearest(_ width: CGFloat) -> Int {
        grids.indices.min { abs(log(grids[$0].width / width)) < abs(log(grids[$1].width / width)) } ?? 0
    }
    /// The layer before this width and the way to the next one, from 0 to 1. Nil for the way at the ends.
    private func between(_ width: CGFloat) -> (index: Int, way: CGFloat?) {
        if width >= grids[0].width { return (0, nil) }
        for index in grids.indices.dropLast() where width > grids[index + 1].width { return (index, log(grids[index].width / width) / log(grids[index].width / grids[index + 1].width)) }
        return (grids.count - 1, nil)
    }
    /// Slow at both ends, so nothing starts or stops with a jerk.
    private static func ease(_ way: CGFloat, _ from: CGFloat = 0, _ to: CGFloat = 1) -> CGFloat {
        let part = max(0, min(1, (way - from) / (to - from)))
        return part * part * (3 - 2 * part)
    }
    /// The layers that are seen with covers this wide, one or two of them.
    public func layers(_ width: CGFloat) -> [Layer] {
        let (index, way) = between(width)
        func layer(_ index: Int, _ place: CGFloat, _ opacity: CGFloat, _ words: CGFloat) -> Layer {
            let scale = width / grids[index].width
            return Layer(index: index, scale: scale, origin: CGPoint(x: middle - scale * middle, y: place - scale * points[index]), opacity: opacity, words: words)
        }
        guard let way else { return [layer(index, places[index], 1, 1)] }
        let part = Self.ease(way), place = places[index] + (places[index + 1] - places[index]) * part
        // The one with smaller covers lies above. It is there before the other one goes, so the page never gets darker.
        // The words leave first and come last, because words over other covers cannot be read.
        return [layer(index, place, 1 - Self.ease(way, 0.5, 0.7), 1 - Self.ease(way, 0.1, 0.35)), layer(index + 1, place, Self.ease(way, 0.3, 0.5), Self.ease(way, 0.65, 0.9))].filter { $0.opacity > 0 }
    }
    /// How far the page is scrolled meanwhile, for what stands above the covers.
    public func offset(_ width: CGFloat) -> CGFloat {
        let (index, way) = between(width)
        return way.map { offsets[index] + (offsets[index + 1] - offsets[index]) * Self.ease($0) } ?? offsets[index]
    }
    /// The layers that are seen now or may be seen soon.
    public func near(_ width: CGFloat) -> ClosedRange<Int> {
        let index = between(width).index
        return max(0, index - 1)...min(grids.count - 1, index + 2)
    }
    /// The covers of a layer that can come onto the screen while it is seen.
    public func items(_ index: Int) -> Range<Int> {
        let grid = grids[index], smallest = index + 1 < grids.count ? grids[index + 1].width / grid.width : 0.6
        let heights = (max(0, index - 1)...min(grids.count - 1, index + 1)).map { places[$0] }
        let from = points[index] - (heights.max() ?? 0) / smallest, to = points[index] + (screen.height - (heights.min() ?? 0)) / smallest
        let first = max(0, Int(((from - grid.top) / grid.row).rounded(.down))), last = min(grid.rows - 1, Int(((to - grid.top) / grid.row).rounded(.down)))
        return first > last ? 0..<0 : first * grid.columns..<min(grid.items, (last + 1) * grid.columns)
    }
}

/// Comes to rest as fast as possible without going too far.
public struct SoftSpring: Sendable {
    public var place, speed, goal: Double
    private let pull: Double

    /// - Parameter pull: with 20, it is there after about 0.3 seconds.
    public init(place: Double, speed: Double, goal: Double, pull: Double = 20) { (self.place, self.speed, self.goal, self.pull) = (place, speed, goal, pull) }
    public mutating func move(_ seconds: Double) {
        let away = place - goal, push = speed + pull * away, left = exp(-pull * seconds)
        place = goal + (away + push * seconds) * left
        speed = (speed - pull * push * seconds) * left
    }
    public var rests: Bool { abs(place - goal) < 0.0008 && abs(speed) < 0.02 }
}
