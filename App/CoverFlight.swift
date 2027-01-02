import SwiftUI
import GarlicCore

/// The cover of a game on its way between the page with all games and the page of the game.
@MainActor final class CoverFlight: ObservableObject {
    /// Where the cover was when somebody tapped it. It only goes back there when everything still stands as it did.
    struct Origin {
        let game: String
        let place: CGRect
        let corner: CGFloat
        /// What tells whether the page is still the same: the place in the order, the number of games, and how they are shown.
        let page: Page
    }
    struct Page: Equatable {
        let index, games: Int
        let list, notices: Bool
    }
    private enum Way { case there, back }

    /// The game whose cover is in the air.
    @Published private(set) var game: String?
    @Published private(set) var place = CGRect.zero
    @Published private(set) var corner: CGFloat = 0
    private(set) var picture: URL?
    /// The size of the whole window.
    var window = CGSize.zero
    private var origin: Origin?
    private var left = CGSize.zero
    private var way: Way?
    /// Where the cover stands on the page of the game.
    private var header: (game: String, place: CGRect)?
    private var landing: Task<Void, Never>?

    /// A game was tapped.
    func leave(_ origin: Origin, picture: URL?) {
        (self.origin, self.picture, left, header) = (origin, picture, window, nil)
        guard !Motion.isReduced else { return }
        take(off: origin.game, .there, from: origin.place, origin.corner)
    }
    /// The page of the game says where its cover stands.
    func stands(_ id: String, at place: CGRect?) {
        guard let place else { if header?.game == id { header = nil }; return }
        header = (id, place)
        if way == .there, game == id { glide(to: place, Corner.small) }
    }
    /// The page of the game closes.
    func goBack(from id: String) {
        guard !Motion.isReduced, let header, header.game == id, let origin, origin.game == id, left == window else { return land() }
        take(off: id, .back, from: header.place, Corner.small)
    }
    /// The page with all games is there again.
    /// - Parameter page: how it stands now, with the place of this game.
    func arrives(_ page: (String) -> Page?) {
        guard way == .back, let origin else { return }
        if page(origin.game) == origin.page { glide(to: origin.place, origin.corner) } else { land() }
        self.origin = nil
    }

    private func take(off id: String, _ way: Way, from place: CGRect, _ corner: CGFloat) {
        (self.way, self.place, self.corner, game) = (way, place, corner, id)
        Chain.note("FLIGHT \(way) from \(place.integral)")
        // Nothing stays in the air when the other page does not come.
        land(after: 0.6)
    }
    private func glide(to place: CGRect, _ corner: CGFloat) {
        guard place != self.place else { return }
        Chain.note("FLIGHT \(self.way.map { "\($0)" } ?? "-") glides to \(place.integral)")
        withAnimation(Motion.open) { (self.place, self.corner) = (place, corner) }
        land(after: Motion.opening)
    }
    private func land(after seconds: Double = 0) {
        landing?.cancel()
        guard seconds > 0 else { (way, game) = (nil, nil); return }
        landing = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { (way, game) = (nil, nil) }
        }
    }
}
/// Lies over the pages. There is only something to see while a cover is in the air.
struct CoverFlightView: View {
    @ObservedObject var flight: CoverFlight
    let look: PadLook
    var body: some View {
        GeometryReader { space in
            let corner = space.frame(in: .global).origin
            ZStack(alignment: .topLeading) {
                Color.clear
                if let game = flight.game {
                    CoverStill(titleID: game, enabled: look.covers, picture: flight.picture).frame(width: flight.place.width, height: flight.place.height)
                        .clipShape(RoundedRectangle(cornerRadius: flight.corner)).offset(x: flight.place.minX - corner.x, y: flight.place.minY - corner.y).transition(.identity)
                }
            }.onChange(of: space.size, initial: true) { _, size in flight.window = size }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
/// The place of a cover is empty while the cover is in the air.
private struct FlightGap: ViewModifier {
    @ObservedObject var flight: CoverFlight
    let game: String
    func body(content: Content) -> some View { content.opacity(flight.game == game ? 0 : 1).transaction(value: flight.game) { $0.animation = nil } }
}
extension View {
    func flies(_ flight: CoverFlight, _ game: String) -> some View { modifier(FlightGap(flight: flight, game: game)) }
}
