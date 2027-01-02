import SwiftUI
import UIKit

/// A colour as one number: 0xRRGGBB.
typealias ColourCode = UInt32

extension Color {
    init(code: ColourCode) {
        func part(_ shift: ColourCode) -> Double { Double(code >> shift & 0xFF) / 255 }
        self.init(red: part(16), green: part(8), blue: part(0))
    }

    /// What this colour looks like on a light or a dark page.
    func code(on scheme: ColorScheme) -> ColourCode {
        let shown = UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .light ? .light : .dark))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        shown.getRed(&red, green: &green, blue: &blue, alpha: nil)
        return [red, green, blue].reduce(0) { $0 << 8 | ColourCode((max(0, min(1, $1)) * 255).rounded()) }
    }

    /// Black or white, whichever is easier to read on this colour.
    func words(on scheme: ColorScheme) -> Color {
        let code = code(on: scheme)
        // How bright a colour looks, the way the web's rules for contrast count it.
        let bright = zip([16, 8, 0] as [ColourCode], [0.2126, 0.7152, 0.0722]).reduce(0.0) { sum, part in
            let value = Double(code >> part.0 & 0xFF) / 255
            return sum + part.1 * (value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4))
        }
        return bright > 0.179 ? .black : .white
    }
}

/// The ready-made themes, named by their colour. The words behind them are older and stay,
/// so that a theme somebody picked is still picked.
enum Theme: String, Codable, CaseIterable {
    case gold = "golden", blue = "classic", red = "spicy", teal = "chill", purple = "evil", green, white = "onion", neon

    var name: String {
        switch self {
        case .gold: return "Gold"
        case .blue: return "Blue"
        case .red: return "Red"
        case .teal: return "Teal"
        case .purple: return "Purple"
        case .green: return "Green"
        case .white: return "White"
        case .neon: return "Neon"
        }
    }

    /// The page, the cards on it, and the colour for everything one can tap.
    private var colours: [ColourCode] {
        switch self {
        case .gold: return [0x131417, 0x1B1D21, 0xE6BE63]
        case .blue: return [0x0B0F14, 0x161D27, 0x4A90D9]
        case .red: return [0x0A1117, 0x16242E, 0xAD5260]
        case .teal: return [0x101316, 0x1B2328, 0x64D2E0]
        case .purple: return [0x17101E, 0x281B34, 0xC28AFF]
        case .green: return [0x101811, 0x18291D, 0x8ADE72]
        case .white: return [0xFAFAFA, 0xF0F3F7, 0x246CA8]
        case .neon: return [0x000000, 0x101410, 0x39FF14]
        }
    }

    /// Most themes were made for the dark. On the other side they only bring their accent along.
    private var home: ColorScheme { self == .white ? .light : .dark }
    func ground(_ scheme: ColorScheme) -> Color {
        scheme == home ? Color(code: colours[0]) : scheme == .light ? Color(uiColor: .systemGroupedBackground) : Color(code: Theme.blue.colours[0])
    }
    func card(_ scheme: ColorScheme) -> Color {
        scheme == home ? Color(code: colours[1]) : scheme == .light ? Color(uiColor: .secondarySystemGroupedBackground) : Color(code: Theme.blue.colours[1])
    }
    var button: Color { Color(code: colours[2]) }
    /// The same colour for words and symbols. Yellow ones cannot be read on white.
    func accent(_ scheme: ColorScheme) -> Color { self == .gold && scheme == .light ? Color(code: 0x8F6300) : button }
}

/// How the app looks: a theme, and one's own colours on top of it.
struct Looks: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case automatic = "Automatic", light = "Light", dark = "Dark"
        var scheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil }
    }
    enum Part: String, Codable { case accent, button, card, ground }

    private(set) var mode = Mode.automatic
    private(set) var theme = Theme.gold
    private var own: [String: ColourCode] = [:]
    /// What was chosen before a theme brought its own light or dark along.
    private var before: Mode?

    var isOwn: Bool { !own.isEmpty }
    var name: String { isOwn ? "Custom Theme" : theme.name }

    mutating func use(_ next: Theme) {
        theme = next
        own = [:]
        // White is made for light pages, and it would not be neon on them. The next theme gets the old mode back.
        if next == .neon || next == .white {
            before = before ?? mode
            mode = next == .neon ? .dark : .light
        } else if let earlier = before {
            mode = earlier
            before = nil
        }
    }
    mutating func choose(_ next: Mode) {
        mode = next
        before = nil
    }
    mutating func use(_ colour: Color, for part: Part, on scheme: ColorScheme) { own[part.rawValue] = colour.code(on: scheme) }
    private func own(_ part: Part) -> Color? { own[part.rawValue].map { Color(code: $0) } }

    func colours(_ scheme: ColorScheme, covers: Bool) -> PadLook {
        let button = own(.button) ?? theme.button
        return PadLook(ground: own(.ground) ?? theme.ground(scheme), raised: own(.card) ?? theme.card(scheme), accent: own(.accent) ?? theme.accent(scheme),
                       button: button, onButton: button.words(on: scheme), covers: covers)
    }

    private static let key = "looks"
    static func load() -> Looks { if ProcessInfo.processInfo.arguments.contains("-light") { var light = Looks(); light.choose(.light); return light }; return UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Looks.self, from: $0) } ?? Looks() }
    func keep() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// The filled button of a page. The system would write white on yellow.
struct MainButton: ViewModifier {
    let color: Color
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content.buttonStyle(.borderedProminent).tint(color).foregroundStyle(enabled ? color.words(on: scheme) : Color.secondary)
    }
}

/// Things next to each other, or below each other where there is little room.
struct RoomStack<Content: View>: View {
    let narrow: Bool
    var below: CGFloat?
    var beside: CGFloat?
    @ViewBuilder let content: () -> Content

    var body: some View {
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: below)) : AnyLayout(HStackLayout(spacing: beside))
        layout { content() }
    }
}
