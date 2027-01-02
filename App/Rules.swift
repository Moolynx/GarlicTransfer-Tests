import SwiftUI
import UIKit

// The design rules. Every page takes its colours, corners and button heights from here.

/// Colours that mean something. Gold is the accent of the theme: the main button, and
/// what is picked, edited or shared.
enum Tone {
    /// Needs attention.
    static let orange = both(0xFFB04D, 0xA34F00)
    /// Deleting or losing something, Stop, Disconnect, and points below zero.
    static let red = both(0xFF6961, 0xC0281E)
    /// Done.
    static let green = both(0x5BD67A, 0x1D7A36)
    /// Behind the white words of a red button.
    static let redButton = Color(code: 0xB0453B)

    /// Light pages need darker colours, or small words cannot be read on them.
    private static func both(_ dark: ColourCode, _ light: ColourCode) -> Color {
        let dark = UIColor(Color(code: dark)), light = UIColor(Color(code: light))
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? light : dark })
    }
}

/// How round something is. Buttons are always capsules.
enum Corner {
    /// Covers and small fields.
    static let small: CGFloat = 9
    /// Rows and answers.
    static let row: CGFloat = 14
    /// Cards and windows.
    static let card: CGFloat = 22
}

/// How high a button is.
enum ButtonHeight {
    /// Inside a row.
    static let row: CGFloat = 36
    static let normal: CGFloat = 46
    /// The main button of a window.
    static let main: CGFloat = 50
}

/// How things move. Everything of one kind moves the same way. With Reduce Motion, windows,
/// bars and pages only fade, and rows open at once.
@MainActor enum Motion {
    static var isReduced: Bool { UIAccessibility.isReduceMotionEnabled }
    /// A question, a card, a bar or a frame comes, and goes again a little faster.
    static let come = Animation.easeOut(duration: 0.2)
    static let go = Animation.easeOut(duration: 0.15)
    /// Rows open and close, a row is added or deleted, covers find their place.
    static var glide: Animation? { isReduced ? nil : .snappy(duration: 0.25) }
    /// One page of the editor makes way for the next one.
    static let turn = Animation.easeOut(duration: 0.25)
    /// A game opens or closes: its cover glides to its new place, and the pages fade.
    static let opening = 0.3
    static var open: Animation { isReduced ? .easeOut(duration: 0.2) : .timingCurve(0.22, 0.8, 0.3, 1, duration: opening) }
    /// How small a question is when it comes, before it has grown.
    static let small: CGFloat = 0.94

    /// Something above or below the saves.
    static var card: AnyTransition { isReduced ? .opacity : .asymmetric(insertion: .scale(scale: small).combined(with: .opacity), removal: .opacity) }
    /// A bar at the lower edge.
    static var bar: AnyTransition { isReduced ? .opacity : .move(edge: .bottom).combined(with: .opacity) }
}

extension View {
    /// What this view shows or hides fades in and out. The page around it stays as it is.
    func comes(_ shown: Bool) -> some View { animation(shown ? Motion.come : Motion.go, value: shown) }
}
