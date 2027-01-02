import SwiftUI
import UIKit
import GarlicCore

/// How the covers look right now. Apart from everything else, so that a moving finger draws only them.
@MainActor final class CoverNow: ObservableObject {
    struct State {
        var width: CGFloat = 0
        /// The layer whose columns are seen, and the one that comes, from 0 to 1.
        var index = 0, next = 0, part: CGFloat = 0
        /// What belongs to a cover of this width, such as its words, and what it had before, from 0 to 1.
        var size = CoverSize.medium, last = CoverSize.medium, fresh: CGFloat = 1
    }
    @Published fileprivate(set) var state = State()
}

/// Two fingers on the covers of the page with all games. While they move, a stage lies over the page, and every cover grows
/// or shrinks in its place. The page below gets its new columns at the end, when nothing moves any more.
@MainActor final class CoverZooming: NSObject, ObservableObject {
    /// What the page looked like when the fingers came.
    struct Stage {
        let id = UUID()
        let zoom: CoverZoom
        let size: @MainActor (CGFloat) -> CoverSize
        let faces: Faces
    }
    /// How a game looks with covers of a size, made once.
    @MainActor final class Faces {
        private let make: @MainActor (Int, CoverSize) -> GameFace
        private var made: [CoverSize: [Int: GameFace]] = [:]
        init(_ make: @escaping @MainActor (Int, CoverSize) -> GameFace) { self.make = make }
        func face(_ item: Int, _ size: CoverSize) -> GameFace {
            if let face = made[size]?[item] { return face }
            let face = make(item, size)
            made[size, default: [:]][item] = face
            return face
        }
    }
    @Published private(set) var stage: Stage?
    let live = CoverNow()

    private weak var pull: PullStore?
    private var keep: (@MainActor (CGFloat) -> Void)?
    private var spring: SoftSpring?
    /// For how long the new columns have been coming.
    private var turning: Double?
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
        let width = next.zoom.grids[now].width, size = next.size(width)
        live.state = .init(width: width, index: now, next: now, size: size, last: size)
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
            start = (live.state.width, change)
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
        let goal = stage.zoom.nearest(CGFloat(exp(log(Double(live.state.width)) + speed * 0.12)))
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
        let now = spring.map { stage.zoom.nearest(CGFloat(exp($0.goal))) } ?? stage.zoom.nearest(live.state.width)
        settle(max(0, min(stage.zoom.grids.count - 1, now + step)), spring?.speed ?? 0)
    }
    /// The page changed its size or went away.
    func drop() {
        ending?.cancel()
        link?.invalidate()
        (link, spring, turning, start, stage) = (nil, nil, nil, nil, nil)
    }

    // MARK: Moving

    private func show(_ width: CGFloat) {
        guard let stage else { return }
        var state = live.state
        state.width = width
        // With Reduce Motion, there is nothing between two sizes.
        if Motion.isReduced {
            let index = stage.zoom.nearest(width)
            (state.width, state.index, state.next, state.part) = (stage.zoom.grids[index].width, index, index, 0)
        }
        let size = stage.size(state.width)
        if size != state.size { (state.last, state.size, state.fresh) = (state.size, size, Motion.isReduced ? 1 : 0) }
        live.state = state
    }
    private func settle(_ index: Int, _ speed: Double) {
        guard let stage else { return }
        if Motion.isReduced { show(stage.zoom.grids[index].width); return finish(index) }
        if live.state.next != index {
            // What was on its way to other columns is there, or never left.
            if live.state.part >= 0.5 { live.state.index = live.state.next }
            (live.state.next, live.state.part) = (index, 0)
            turning = live.state.index == index ? nil : 0
        }
        spring = SoftSpring(place: log(Double(live.state.width)), speed: speed, goal: log(Double(stage.zoom.grids[index].width)), pull: 18)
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
        let seconds = min(1 / 30, max(1 / 240, link.targetTimestamp - link.timestamp))
        if live.state.fresh < 1 { live.state.fresh = min(1, live.state.fresh + CGFloat(seconds / 0.15)) }
        if let time = turning {
            let way = CGFloat(min(1, (time + seconds) / 0.28))
            turning = way < 1 ? time + seconds : nil
            if way < 1 { live.state.part = way * way * (3 - 2 * way) } else { (live.state.index, live.state.part) = (live.state.next, 0) }
        }
        guard var moving = spring else { return }
        moving.move(seconds)
        spring = moving
        guard moving.rests, turning == nil, live.state.fresh == 1 else { return show(CGFloat(exp(moving.place))) }
        let goal = stage.zoom.nearest(CGFloat(exp(moving.goal)))
        spring = nil
        show(stage.zoom.grids[goal].width)
        finish(goal)
    }
    /// The page below takes over. It is covered until it has its new columns and stands at the same place.
    private func finish(_ index: Int) {
        guard let stage else { return }
        link?.invalidate()
        link = nil
        let grid = stage.zoom.grids[index], offset = stage.zoom.offset(grid.width, index)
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
            self.stage = nil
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
                CoverPlaces(live: zooming.live, stage: stage)
                CoverSlide(live: zooming.live, zoom: stage.zoom, top: aboveTop, content: above())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
/// What stands above the covers only goes up and down with the page.
private struct CoverSlide<Content: View>: View {
    @ObservedObject var live: CoverNow
    let zoom: CoverZoom
    let top: CGFloat
    let content: Content
    var body: some View {
        let state = live.state, old = zoom.offset(state.width, state.index), new = zoom.offset(state.width, state.next)
        content.offset(y: top - old - (new - old) * state.part)
    }
}
/// Every cover in its place.
private struct CoverPlaces: View {
    @ObservedObject var live: CoverNow
    let stage: CoverZooming.Stage
    var body: some View {
        let state = live.state, room = stage.zoom.grids.map(\.words).max() ?? 0
        ZStack(alignment: .topLeading) {
            ForEach(stage.zoom.places(state.width, state.index, next: state.next, part: state.part)) { place in
                let stays = place.old == place.new
                ZStack(alignment: .topLeading) {
                    // The old one stays below until the new one covers it, so nothing gets darker on the way.
                    if let old = place.old { game(old, place.frame.size, cover: place.shown * (place.new == nil ? 1 - state.part : 1), words: place.shown * (stays ? 1 : max(0, 1 - 2 * state.part))) }
                    if !stays, let new = place.new { game(new, place.frame.size, cover: state.part, words: max(0, 2 * state.part - 1)) }
                }
                .frame(width: place.frame.width, height: place.frame.height + room, alignment: .topLeading)
                .offset(x: place.frame.minX, y: place.frame.minY)
            }
        }
    }
    private func game(_ item: Int, _ size: CGSize, cover: CGFloat, words: CGFloat) -> some View {
        let state = live.state
        return ZStack(alignment: .topLeading) {
            if state.fresh < 1 { face(item, state.last, size, cover, words * (1 - state.fresh)) }
            face(item, state.size, size, cover * state.fresh, words * state.fresh)
        }
    }
    private func face(_ item: Int, _ kind: CoverSize, _ size: CGSize, _ cover: CGFloat, _ words: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CoverPart(stage: stage, item: item, kind: kind, words: false).equatable().frame(width: size.width, height: size.height).opacity(Double(cover))
            CoverPart(stage: stage, item: item, kind: kind, words: true).equatable().frame(width: size.width).opacity(Double(words))
        }
    }
}
/// The cover of a game, or the words below it. Only its width changes while the fingers move.
private struct CoverPart: View, Equatable {
    let stage: CoverZooming.Stage
    let item: Int
    let kind: CoverSize
    let words: Bool
    nonisolated static func == (one: Self, other: Self) -> Bool { one.stage.id == other.stage.id && one.item == other.item && one.kind == other.kind && one.words == other.words }

    @ViewBuilder var body: some View {
        let face = stage.faces.face(item, kind)
        if words { GameWords(face: face) } else { GameCoverFace(face: face, still: true) }
    }
}
/// Fingers that zoom do not scroll.
struct CoverLock: ViewModifier {
    @ObservedObject var zooming: CoverZooming
    func body(content: Content) -> some View { content.scrollDisabled(zooming.hasStage) }
}
