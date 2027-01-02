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

/// Two fingers on the covers. There is one set of places, and it grows evenly from the left edge. With the width of a
/// number of columns, every place is exactly where the page has it, so nothing slides at the end. Meanwhile each cover
/// keeps its place. Another number of columns only changes which cover is in a place, once, when the fingers let go.
public struct CoverZoom: Sendable {
    /// One place on the screen, with the cover that is in it and the one that comes.
    public struct Place: Identifiable, Equatable, Sendable {
        /// The row, counted from the one under the fingers, and the column.
        public let row, column: Int
        public let old, new: Int?
        /// Only the cover, without its words.
        public let frame: CGRect
        /// From 0 to 1, for a column that the page did not have. It comes in from the right as there is more room for it.
        public let shown: CGFloat
        public var id: [Int] { [row, column] }
    }
    /// From the largest covers to the smallest ones.
    public let grids: [CoverGrid]
    public let screen: CGSize
    /// The layer that was on the screen when the fingers came, and the cover under them.
    public let now, item: Int
    /// How far down in that cover the fingers are, and where that is on the screen.
    private let down, height: CGFloat
    /// The page may go this far past its ends.
    private let before, after: CGFloat

    /// - Parameters:
    ///   - now: the layer that is on the screen, scrolled this far.
    ///   - touch: where the fingers are on the screen.
    public init?(grids: [CoverGrid], now: Int, offset: CGFloat, screen: CGSize, touch: CGPoint) {
        guard grids.indices.contains(now), grids[now].items > 0, screen.width > 0, screen.height > 0 else { return nil }
        let grid = grids[now], there = CGPoint(x: touch.x, y: touch.y + offset), item = grid.item(at: there), cover = grid.cover(item)
        (self.grids, self.now, self.screen, self.item) = (grids, now, screen, item)
        down = max(0, min(1, (there.y - cover.minY) / cover.height))
        height = cover.minY + down * cover.height - offset
        before = min(0, offset)
        after = max(0, offset - max(0, grid.length - screen.height))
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
    /// From one row to the next one, with covers this wide.
    private func row(_ width: CGFloat) -> CGFloat {
        func below(_ grid: CoverGrid) -> CGFloat { grid.words + grid.rowGap }
        var extra = below(grids[grids.count - 1])
        if width >= grids[0].width { extra = below(grids[0]) }
        else if let next = grids.indices.dropFirst().first(where: { width > grids[$0].width }) {
            let large = grids[next - 1], little = grids[next], way = log(large.width / width) / log(large.width / little.width)
            extra = below(large) + (below(little) - below(large)) * way
        }
        return width / CoverGrid.shape + extra
    }
    /// How far the page is scrolled with covers this wide and the columns of a layer. What is under the fingers keeps its height,
    /// as long as the page is long enough.
    public func offset(_ width: CGFloat, _ index: Int) -> CGFloat {
        let grid = grids[index], row = row(width), wanted = grid.top + CGFloat(item / grid.columns) * row + down * width / CoverGrid.shape - height
        let length = grid.top + CGFloat(grid.rows) * row - grid.rowGap + grid.end
        return max(before, min(max(0, length - screen.height) + after, wanted))
    }
    /// What is on the screen with covers this wide. It has the columns of one layer, and with a part from 0 to 1 already those of the next one.
    public func places(_ width: CGFloat, _ index: Int, next: Int, part: CGFloat) -> [Place] {
        let old = grids[index], new = grids[next], row = row(width), step = width + old.gap
        /// Where the row under the fingers begins.
        func line(_ index: Int) -> CGFloat { grids[index].top + CGFloat(item / grids[index].columns) * row - offset(width, index) }
        let top = line(index) + (line(next) - line(index)) * part, oldLine = item / old.columns, newLine = item / new.columns
        let first = Int((-top / row).rounded(.down)), last = Int(((screen.height - top) / row).rounded(.down)), columns = Int(((screen.width - old.margin) / step).rounded(.up))
        guard first <= last, columns > 0 else { return [] }
        func there(_ item: Int, _ line: Int) -> Int? { line >= 0 && item < old.items ? item : nil }
        let edge = screen.width - old.margin + old.gap
        var places: [Place] = []
        for line in first...last {
            for column in 0..<columns {
                let was = there((oldLine + line) * old.columns + column, oldLine + line)
                var comes = was
                if next != index { comes = column < new.columns ? there((newLine + line) * new.columns + column, newLine + line) : nil }
                let left = old.margin + CGFloat(column) * step, shown = column < old.columns ? 1 : max(0, min(1, (edge - left) / step))
                guard was != nil && shown > 0 || comes != nil && part > 0 else { continue }
                let frame = CGRect(x: left, y: top + CGFloat(line) * row, width: width, height: width / CoverGrid.shape)
                places.append(Place(row: line, column: column, old: was, new: comes, frame: frame, shown: shown))
            }
        }
        return places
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
