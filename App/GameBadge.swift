import SwiftUI
import GarlicCore

extension RegionNames.Region {
    /// Asia is many countries, so it has no flag of its own.
    var hasFlag: Bool { self != .asia }
    /// For VoiceOver, where a flag says nothing.
    var versionName: String {
        switch self {
        case .us: return "American version"
        case .eu: return "European version"
        case .jp: return "Japanese version"
        case .kr: return "Korean version"
        case .asia: return "Asian version"
        }
    }
    /// "Europe"
    var placeName: String {
        switch self {
        case .us: return "America"
        case .eu: return "Europe"
        case .jp: return "Japan"
        case .asia: return "Asia"
        case .kr: return "Korea"
        }
    }
}

/// Which region a game ID belongs to. The list behind it is long, so it is read
/// away from the screen, once. The flags follow a moment after the IDs.
@MainActor final class GameRegions: ObservableObject {
    static let shared = GameRegions()
    @Published private var ready = false
    private var reading = false
    /// The saves of some games are in a folder that is called like the version of another
    /// country. By folder, the version that is on the PS5.
    @Published private var owners: [String: String] = [:]

    func learn(_ owners: [String: String]) {
        let all = self.owners.merging(owners) { $1 }
        if all != self.owners { self.owners = all }
    }
    /// Only for games whose folder has another name.
    func owner(of id: String) -> String? { owners[id] }

    func read() async {
        guard !ready, !reading else { return }
        reading = true
        await Task.detached(priority: .userInitiated) { _ = GameTitles.regions }.value
        ready = true
    }
    /// The version somebody has of a game, by the folder of its saves. Only for the flag:
    /// saves always belong to their folder. Nil when the list does not have this game.
    func region(of id: String) -> RegionNames.Region? {
        guard ready else { return nil }
        return (owners[id].flatMap { GameTitles.regions.entry(for: $0) } ?? GameTitles.regions.entry(for: id))?.region
    }
    /// For VoiceOver, such as "PPSA25357, European version".
    func words(_ id: String) -> String {
        guard GameBadge.shows(id) else { return "" }
        guard let region = region(of: id) else { return id }
        return id + ", " + region.versionName
    }
}

/// The version of a game: the flag of its region and the ID of its saves, such as PPSA25357.
/// It takes the font and colour of the line it is in, and shows nothing for
/// saves without a game ID.
struct GameBadge: View {
    let id: String
    let scale: CGFloat
    /// The flag alone, where the ID has no room.
    let short: Bool
    @ObservedObject private var regions = GameRegions.shared

    init(id: String, scale: CGFloat = 1, short: Bool = false) {
        self.id = id
        self.scale = scale
        self.short = short
    }
    /// Imported files are sometimes filed under a word instead of an ID.
    nonisolated static func shows(_ id: String) -> Bool { GameID.isPS5(id) }

    private var badge: some View {
        HStack(spacing: 6 * scale) {
            if let region = regions.region(of: id) { FlagIcon(region: region, scale: scale) }
            if !short { Text(verbatim: id).lineLimit(1) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: regions.words(id)))
        .task { await regions.read() }
    }
    var body: some View {
        if Self.shows(id) { badge }
    }
}

/// A small drawn flag, 16 by 11 points. Nothing for Asia.
struct FlagIcon: View {
    let region: RegionNames.Region
    let scale: CGFloat
    /// Grows with the text beside it.
    @ScaledMetric(relativeTo: .subheadline) private var unit: CGFloat = 1

    init(region: RegionNames.Region, scale: CGFloat = 1) {
        self.region = region
        self.scale = scale
    }
    private var width: CGFloat { 16 * scale * unit }
    private var edge: RoundedRectangle { RoundedRectangle(cornerRadius: width / 8) }

    private var picture: some View {
        let region = region
        return Canvas { (context: inout GraphicsContext, size: CGSize) in
            context.scaleBy(x: size.width / FlagDrawing.size.width, y: size.height / FlagDrawing.size.height)
            FlagDrawing.draw(region, in: &context)
        }
        .frame(width: width, height: width * FlagDrawing.size.height / FlagDrawing.size.width)
        .clipShape(edge)
        .overlay { edge.strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.5) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: region.versionName))
    }
    var body: some View {
        if region.hasFlag { picture }
    }
}

/// The flags on a field of 20 by 14, with only what can be seen when they are small.
private enum FlagDrawing {
    static let size = CGSize(width: 20, height: 14)
    private static let middle = CGPoint(x: 10, y: 7)
    private static let red = Color(red: 0.784, green: 0.224, blue: 0.247)
    private static let white = Color(red: 0.957, green: 0.957, blue: 0.949)

    static func draw(_ region: RegionNames.Region, in context: inout GraphicsContext) {
        switch region {
        case .us: america(&context)
        case .eu: europe(&context)
        case .jp: japan(&context)
        case .kr: korea(&context)
        case .asia: break
        }
    }
    private static func field(_ color: Color, _ context: inout GraphicsContext) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
    }
    private static func disc(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private static func america(_ context: inout GraphicsContext) {
        field(red, &context)
        for stripe in 0..<3 {
            let top = CGFloat(stripe) * 4 + 2
            context.fill(Path(CGRect(x: 0, y: top, width: 20, height: 2)), with: .color(white))
        }
        context.fill(Path(CGRect(x: 0, y: 0, width: 9, height: 8)), with: .color(Color(red: 0.184, green: 0.290, blue: 0.549)))
        var stars = Path()
        for row in 0..<3 {
            let even = row % 2 == 0
            for column in 0..<(even ? 3 : 2) {
                let x = CGFloat(column) * 2.5 + (even ? 2 : 3.25)
                stars.addPath(disc(CGPoint(x: x, y: CGFloat(row) * 2 + 2), 0.55))
            }
        }
        context.fill(stars, with: .color(white))
    }

    private static func europe(_ context: inout GraphicsContext) {
        field(Color(red: 0.141, green: 0.282, blue: 0.659), &context)
        var stars = Path()
        for star in 0..<12 {
            let angle = CGFloat(star) * .pi / 6
            stars.addPath(disc(CGPoint(x: middle.x + cos(angle) * 4.4, y: middle.y + sin(angle) * 4.4), 0.72))
        }
        context.fill(stars, with: .color(Color(red: 1, green: 0.824, blue: 0.247)))
    }

    private static func japan(_ context: inout GraphicsContext) {
        field(white, &context)
        context.fill(disc(middle, 4), with: .color(red))
    }

    /// The disc leans along the line from the top left to the bottom right corner.
    private static func korea(_ context: inout GraphicsContext) {
        field(white, &context)
        let blue = Color(red: 0.110, green: 0.255, blue: 0.592)
        let radius: CGFloat = 3.6
        var tilted = context
        tilted.translateBy(x: middle.x, y: middle.y)
        tilted.rotate(by: .degrees(33.7))
        var lower = tilted
        lower.clip(to: Path(CGRect(x: -radius, y: 0, width: radius * 2, height: radius)))
        tilted.fill(disc(.zero, radius), with: .color(red))
        lower.fill(disc(.zero, radius), with: .color(blue))
        tilted.fill(disc(CGPoint(x: -radius / 2, y: 0), radius / 2), with: .color(red))
        tilted.fill(disc(CGPoint(x: radius / 2, y: 0), radius / 2), with: .color(blue))

        // Two bars instead of three in every corner. More would run into each other.
        var bars = Path()
        for corner in [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)] {
            let along = CGVector(dx: CGFloat(corner.0) * 0.832, dy: CGFloat(corner.1) * 0.555)
            for distance: CGFloat in [6.3, 7.9] {
                let center = CGPoint(x: middle.x + along.dx * distance, y: middle.y + along.dy * distance)
                bars.move(to: CGPoint(x: center.x - along.dy * 1.5, y: center.y + along.dx * 1.5))
                bars.addLine(to: CGPoint(x: center.x + along.dy * 1.5, y: center.y - along.dx * 1.5))
            }
        }
        context.stroke(bars, with: .color(Color(white: 0.13)), lineWidth: 0.85)
    }
}
