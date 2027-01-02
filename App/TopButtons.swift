import SwiftUI
import GarlicCore

/// The buttons at the top right, the same on the page with all games and on the page of one game.
struct TopButtons: View {
    enum Console { case words, icon, none }
    @ObservedObject var model: Model
    let look: PadLook
    let actions: PadActions
    var console = Console.words
    /// Icons without their words.
    var short = false
    /// In the narrowest windows Activity and Settings are behind dots, with `lines` above them.
    var packed = false
    var lines: () -> [PanelLine] = { [] }
    /// The page of a game has its own buttons for these two.
    var own = false

    private func label(_ title: LocalizedStringKey, _ symbol: String, _ open: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: short ? 16 : 14, weight: .medium))
            if !short { Text(title).font(.subheadline.weight(.medium)).lineLimit(1) }
        }
        .foregroundStyle(Color.primary).padding(.horizontal, short ? 0 : 16).frame(minWidth: 46, minHeight: ButtonHeight.normal)
        .background(Capsule().fill(open ? Color.primary.opacity(0.18) : look.soft)).contentShape(Capsule())
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(title))
    }
    private var get: some View { PanelButton(look: look, lines: { getLines(model, actions) }) { label("Get Saves", "arrow.down.to.line", $0) }.fixedSize() }
    private var region: some View { Button { actions.region(nil) } label: { label("Region / Re-sign", "arrow.left.arrow.right", false) }.buttonStyle(.plain).hoverEffect(.highlight).fixedSize() }
    private var dots: some View {
        PanelButton(look: look, lines: {
            let first = lines()
            return first + [PanelLine("Activity", "", "clock", apart: !first.isEmpty) { actions.showActivity() }, PanelLine("Settings", "", "gearshape") { actions.go(.settings) }]
        }) { open in DotsLabel().background(Circle().fill(Color.primary.opacity(open ? 0.18 : 0))) }.accessibilityLabel(Text("More"))
    }
    var body: some View {
        HStack(spacing: 6) {
            if console != .none { DashboardButton(model: model, look: look, short: console == .icon, actions: actions) }
            if !own { get; region }
            if packed { dots } else {
                HStack(spacing: 0) {
                    ActivityButton(model: model, look: look, actions: actions)
                    IconButton(symbol: "gearshape", name: "Settings") { actions.go(.settings) }
                }
            }
        }
    }
}
