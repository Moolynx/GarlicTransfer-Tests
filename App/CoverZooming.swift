import SwiftUI
import UIKit
import GarlicCore

/// How wide the covers are right now. Apart from everything else, so that a moving finger only moves layers and draws nothing again.
@MainActor final class CoverWidth: ObservableObject {
    @Published fileprivate(set) var now: CGFloat = 0
}

/// Two fingers on the covers of the page with all games. While they move, a stage lies over the page and shows its covers
/// in two sizes that fade into each other. The page below gets its new columns at the end, when nothing moves any more.
@MainActor final class CoverZooming: NSObject, ObservableObject {
    /// What the page looked like when the fingers came.
    struct Stage {
        let id = UUID()
        let zoom: CoverZoom
        let games: [GameEntries]
        /// How one game looks with covers of a size. Made once for each layer.
        let face: @MainActor (GameEntries, CoverSize) -> GameFace
        let size: @MainActor (Int) -> CoverSize
    }
    @Published private(set) var stage: Stage?
    /// The layers that are ready. The next ones are made before they are needed.
    @Published private(set) var ready: [Int] = []
    /// The size the covers would get now.
    @Published private(set) var nearest = 0
    let width = CoverWidth()
    private var seen: [String] = [], beats: [Double] = [], came = 0.0
    private func tell(_ goal: Int) {
        let gaps = zip(beats.dropFirst(), beats).map { ($0 - $1) * 1000 }
        Chain.note(String(format: "ZOOM to %d, %d pictures in %.0f ms, longest %.0f ms, over 40 ms %d", goal, beats.count, ((beats.last ?? 0) - (beats.first ?? 0)) * 1000, gaps.max() ?? 0, gaps.filter { $0 > 40 }.count))
        Chain.note("ZOOM " + seen.joined(separator: " ")); (seen, beats) = ([], [])
    }

    private weak var pull: PullStore?
    private var keep: (@MainActor (CGFloat) -> Void)?
    private var spring: SoftSpring?
    private var link: CADisplayLink?
    private var ending: Task<Void, Never>?
    private var lastMove = Date.distantPast
    /// The width at the first touch, how far apart the fingers were then, and the last places with their times.
    private var start: (width: CGFloat, change: CGFloat)?
    private var trail: [(time: Double, place: Double)] = []

    /// Two fingers zoom, or did until just now. What they touch does not open.
    var isBusy: Bool { start != nil || Date().timeIntervalSince(lastMove) < 0.5 }
    var hasStage: Bool { stage != nil }

    /// - Parameter keep: gets the width of the covers at the end.
    private func open(_ next: Stage, _ now: Int, _ pull: PullStore, _ keep: @escaping @MainActor (CGFloat) -> Void) {
        self.pull = pull
        self.keep = keep
        // A page that still rolls stands still from now on.
        if let scroll = pull.scroll { scroll.setContentOffset(scroll.contentOffset, animated: false) }
        width.now = next.zoom.grids[now].width
        nearest = now
        // The layers beside it come with the next pictures, so the first one is not late.
        ready = [now]
        stage = next
        run()
    }
    /// Two fingers came or moved.
    /// - Parameter make: what the page looks like, with the number of its layer. Only asked for at the beginning.
    func move(_ change: CGFloat, pull: PullStore, keep: @escaping @MainActor (CGFloat) -> Void, make: () -> (Stage, Int)?) {
        lastMove = Date()
        if start == nil {
            ending?.cancel()
            defer { run() }
            if stage == nil {
                guard let (next, now) = make() else { return }
                open(next, now, pull, keep)
            }
            spring = nil
            trail = []
            // The fingers have moved a little before anybody knows that they zoom.
            start = (width.now, change)
        }
        guard let stage, let start else { return }
        let wanted = start.width * change / start.change, time = CACurrentMediaTime()
        trail = trail.filter { time - $0.time < 0.1 } + [(time, log(Double(wanted)))]
        show(stage.zoom.reach(wanted))
    }
    func letGo() {
        guard let stage, start != nil else { return start = nil }
        start = nil
        lastMove = Date()
        var speed = 0.0
        if let first = trail.first, let last = trail.last, last.time - first.time > 0.01, CACurrentMediaTime() - last.time < 0.08 { speed = (last.place - first.place) / (last.time - first.time) }
        speed = max(-6, min(6, speed))
        // A quick flick goes on to the next size.
        let goal = stage.zoom.nearest(CGFloat(exp(log(Double(width.now)) + speed * 0.12)))
        settle(goal, speed)
    }
    /// One size more or less, from a menu or a key.
    func step(_ step: Int, pull: PullStore, keep: @escaping @MainActor (CGFloat) -> Void, make: () -> (Stage, Int)?) {
        guard start == nil else { return }
        ending?.cancel()
        if stage == nil {
            guard let (next, now) = make() else { return }
            open(next, now, pull, keep)
        }
        guard let stage else { return }
        let now = spring.map { stage.zoom.nearest(CGFloat(exp($0.goal))) } ?? stage.zoom.nearest(width.now)
        settle(max(0, min(stage.zoom.grids.count - 1, now + step)), spring?.speed ?? 0)
    }
    /// The page changed its size or went away.
    func drop() {
        ending?.cancel()
        link?.invalidate()
        (link, spring, start, stage, ready) = (nil, nil, nil, nil, [])
    }

    // MARK: Moving

    private func show(_ now: CGFloat) {
        guard let stage else { return }
        let next = stage.zoom.nearest(now)
        // With Reduce Motion, there is nothing between two sizes.
        let goal = Motion.isReduced ? stage.zoom.grids[next].width : now
        // Fast fingers can be ahead of the layers. What is to be seen now cannot wait for the next picture.
        let late = stage.zoom.layers(goal).map(\.index).filter { !ready.contains($0) }
        if !late.isEmpty { ready = (ready + late).sorted() }
        width.now = goal
        if next != nearest { nearest = next }
        if seen.isEmpty { came = CACurrentMediaTime() }
        seen.append(String(format: "%.0f:%.1f", (CACurrentMediaTime() - came) * 1000, width.now) + "[" + stage.zoom.layers(width.now).map { String(format: "%d*%.2f@%.2f", $0.index, $0.scale * stage.zoom.grids[$0.index].width, $0.opacity) }.joined(separator: "+") + "]")
    }
    private func settle(_ index: Int, _ speed: Double) {
        guard let stage else { return }
        if Motion.isReduced { show(stage.zoom.grids[index].width); return finish(index) }
        spring = SoftSpring(place: log(Double(width.now)), speed: speed, goal: log(Double(stage.zoom.grids[index].width)), pull: 18)
        run()
    }
    private func run() {
        guard link == nil else { return }
        let new = CADisplayLink(target: self, selector: #selector(tick))
        new.add(to: .main, forMode: .common)
        link = new
    }
    @objc private func tick(_ link: CADisplayLink) {
        guard let stage else { return drop() }
        beats.append(link.timestamp)
        let near = Array(stage.zoom.near(width.now))
        // One layer for each picture. The closest ones come first.
        if let missing = near.filter({ !ready.contains($0) }).min(by: { abs($0 - nearest) < abs($1 - nearest) }) { ready = (ready.filter(near.contains) + [missing]).sorted() }
        if var moving = spring {
            moving.move(min(1 / 30, max(1 / 240, link.targetTimestamp - link.timestamp)))
            guard moving.rests else { spring = moving; return show(CGFloat(exp(moving.place))) }
            let goal = stage.zoom.nearest(CGFloat(exp(moving.goal)))
            spring = nil
            show(stage.zoom.grids[goal].width)
            finish(goal)
        }
    }
    /// The page below takes over. It is covered until it has its new columns and stands at the same place.
    private func finish(_ index: Int) {
        guard let stage else { return }
        link?.invalidate()
        link = nil
        tell(index)
        let grid = stage.zoom.grids[index], offset = stage.zoom.offsets[index]
        keep?(grid.width)
        ending = Task {
            func wait(_ pictures: UInt64) async { try? await Task.sleep(nanoseconds: pictures * 16_000_000) }
            await wait(2)
            for _ in 0..<30 { if Task.isCancelled { return }; if let scroll = pull?.scroll, abs(scroll.contentSize.height - grid.length) < 3 { break }; await wait(1) }
            for _ in 0..<2 {
                guard !Task.isCancelled else { return }
                if let scroll = pull?.scroll {
                    let last = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height, goal = max(-scroll.adjustedContentInset.top, min(last, offset - scroll.adjustedContentInset.top))
                    if abs(scroll.contentOffset.y - goal) > 0.5 { scroll.contentOffset.y = goal }
                }
                await wait(3)
            }
            guard !Task.isCancelled else { return }
            Chain.note("ZOOM done, page \(Int(pull?.scroll?.contentOffset.y ?? -1)), wanted \(Int(offset)), length \(Int(pull?.scroll?.contentSize.height ?? 0)) of \(Int(grid.length))")
            self.stage = nil
            ready = []
        }
    }
}

/// Lies over the page while the covers change their size.
struct CoverStage<Above: View>: View {
    @ObservedObject var zooming: CoverZooming
    let ground: Color
    /// What stands above the covers, and how far down it begins.
    let aboveTop: CGFloat
    @ViewBuilder let above: () -> Above

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let stage = zooming.stage {
                ground
                CoverLayers(width: zooming.width, stage: stage, ready: zooming.ready)
                CoverSlide(width: zooming.width, zoom: stage.zoom, top: aboveTop, content: above())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
        .allowsHitTesting(false).accessibilityHidden(true)
        .sensoryFeedback(trigger: zooming.nearest) { _, _ in zooming.hasStage ? .selection : nil }
    }
}
/// What stands above the covers only goes up and down with the page.
private struct CoverSlide<Content: View>: View {
    @ObservedObject var width: CoverWidth
    let zoom: CoverZoom
    let top: CGFloat
    let content: Content
    var body: some View { content.offset(y: top - zoom.offset(width.now)) }
}
/// Moves and fades the layers. What is on them stays as it was drawn.
private struct CoverLayers: View {
    @ObservedObject var width: CoverWidth
    let stage: CoverZooming.Stage
    let ready: [Int]
    var body: some View {
        let shown = Dictionary(stage.zoom.layers(width.now).map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        ZStack(alignment: .topLeading) {
            ForEach(ready, id: \.self) { index in
                let layer = shown[index]
                ZStack(alignment: .topLeading) {
                    CoverSheet(stage: stage, id: stage.id, index: index, words: false).equatable()
                    CoverSheet(stage: stage, id: stage.id, index: index, words: true).equatable().opacity(Double(layer?.words ?? 0))
                }
                .scaleEffect(layer?.scale ?? 1, anchor: .topLeading).offset(x: layer?.origin.x ?? 0, y: layer?.origin.y ?? 0)
                .opacity(Double(layer?.opacity ?? 0)).zIndex(Double(index))
            }
        }
    }
}
/// The covers of one layer, or the words below them, each at its place.
private struct CoverSheet: View, Equatable {
    let stage: CoverZooming.Stage
    let id: UUID
    let index: Int
    let words: Bool
    nonisolated static func == (one: Self, other: Self) -> Bool { one.id == other.id && one.index == other.index && one.words == other.words }

    var body: some View {
        let grid = stage.zoom.grids[index], size = stage.size(index)
        ZStack(alignment: .topLeading) {
            ForEach(Array(stage.zoom.items(index)), id: \.self) { item in
                let place = grid.cover(item), face = stage.face(stage.games[item], size)
                Group {
                    if words { GameWords(face: face).frame(width: place.width, height: grid.words, alignment: .top).offset(x: place.minX, y: place.maxY) }
                    else { GameCoverFace(face: face, still: true).frame(width: place.width, height: place.height).offset(x: place.minX, y: place.minY) }
                }
            }
        }
    }
}
/// Fingers that zoom do not scroll.
struct CoverLock: ViewModifier {
    @ObservedObject var zooming: CoverZooming
    func body(content: Content) -> some View { content.scrollDisabled(zooming.hasStage) }
}
