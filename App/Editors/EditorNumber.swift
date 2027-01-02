import SwiftUI
import UIKit
import GarlicCore

/// The box somebody types into. There is only one at a time.
@MainActor final class EditorTyping: ObservableObject {
    /// Something was typed that is not one of the changes yet.
    @Published private(set) var isEdited = false
    private(set) var owner: UUID?
    var frame = CGRect.zero
    private var finish: (() async -> Void)?

    func begin(_ id: UUID, _ finish: @escaping () async -> Void) { owner = id; self.finish = finish; isEdited = false }
    func edit(_ id: UUID, _ edited: Bool) { if owner == id, isEdited != edited { isEdited = edited } }
    func end(_ id: UUID) { if owner == id { owner = nil; finish = nil; frame = .zero; isEdited = false } }
    /// Takes what is typed, for example before the file is saved.
    func settle() async { await finish?() }
}

/// Closes the keyboard with a tap anywhere outside of the open box. The tap still does what it was for.
struct EditorTapAway: UIViewRepresentable {
    let typing: EditorTyping
    func makeUIView(context: Context) -> Anchor { Anchor(typing) }
    func updateUIView(_ view: Anchor, context: Context) {}
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.leave() }

    final class Anchor: UIView, UIGestureRecognizerDelegate {
        private let typing: EditorTyping
        private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(close))
        init(_ typing: EditorTyping) {
            self.typing = typing
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            tap.cancelsTouchesInView = false
            tap.delegate = self
        }
        required init?(coder: NSCoder) { nil }
        override func didMoveToWindow() { super.didMoveToWindow(); leave(); window?.addGestureRecognizer(tap) }
        func leave() { tap.view?.removeGestureRecognizer(tap) }
        @objc private func close() { window?.endEditing(true) }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            typing.owner != nil && !typing.frame.insetBy(dx: -6, dy: -6).contains(touch.location(in: nil))
        }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// What a number can be, and how far one tap goes.
struct EditorRange: Equatable {
    var least: Double?
    var most: Double?
    var step = 1.0

    init(_ limits: EditorSheet.Limits?, step: Double?) {
        least = (limits?.usual?.first ?? limits?.min)?.double
        most = (limits?.usual?.last ?? limits?.max)?.double
        if let step, step > 0 { self.step = step }
    }
    init(least: Double, most: Double?) { self.least = least; self.most = most }

    /// Beyond this, the last digits would be lost.
    private static let exact = 9_007_199_254_740_991.0
    private var digits: Int { step == step.rounded() ? 0 : min(6, Int((-log10(step)).rounded(.up))) }
    func value(_ number: Double) -> EditorValue {
        if digits == 0, number == number.rounded(), abs(number) < Self.exact { return .whole(Int64(number)) }
        return .number(Double(String(format: "%.\(max(digits, 3))f", number)) ?? number)
    }
    /// A number that was typed past the limit can come back, but does not go further.
    func can(_ up: Bool, from number: Double) -> Bool {
        guard abs(number) < Self.exact else { return false }
        return up ? most.map { number < $0 } ?? true : least.map { number > $0 } ?? true
    }
    func next(_ up: Bool, from number: Double) -> Double {
        guard can(up, from: number) else { return number }
        return up ? min(number + step, most ?? .infinity) : max(number - step, least ?? -.infinity)
    }
    /// Where a held button is after some seconds. It starts slowly and is at the end after two seconds, or earlier.
    func run(_ up: Bool, from number: Double, after seconds: Double) -> Double {
        guard can(up, from: number) else { return number }
        guard let end = up ? most : least else { return number + (up ? step : -step) * (seconds * 12).rounded(.down) }
        let part = min(1, seconds / min(2, max(0.3, abs(end - number) / step * 0.09)))
        return part >= 1 ? end : number + ((end - number) * part * part / step).rounded(.towardZero) * step
    }
}

/// The line below a number or a text that can be changed: thin and grey, and gold while somebody types.
struct EditorLine: View {
    let open: Bool
    let wrong: Bool
    let look: PadLook
    var body: some View {
        Capsule().fill(wrong ? Tone.red : open ? look.accent : Color.primary.opacity(0.3)).frame(height: open || wrong ? 2 : 1).comes(open).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The number while somebody types. As long as it is fresh, the next key replaces it. A selection of the system would
/// do the same, but its handles cover a short number.
private struct EditorDigits: UIViewRepresentable {
    @Binding var text: String
    @Binding var fresh: Bool
    let name: String
    let colour: Color
    let tint: Color
    let began: (UITextField) -> Void
    let ended: () -> Void

    func makeCoordinator() -> Helper { Helper(self) }
    func makeUIView(context: Context) -> UITextField {
        let field = Field()
        field.delegate = context.coordinator
        field.text = text
        field.textAlignment = .center
        field.keyboardType = .numbersAndPunctuation
        field.returnKeyType = .done
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.adjustsFontSizeToFitWidth = true
        field.minimumFontSize = 9
        field.accessibilityLabel = name
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Helper.changed), for: .editingChanged)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Helper.touched))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        field.addGestureRecognizer(tap)
        return field
    }
    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.now = self
        if field.text != text { field.text = text }
        let size = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(context.environment.dynamicTypeSize))).pointSize
        field.font = .monospacedDigitSystemFont(ofSize: size, weight: .medium)
        field.textColor = UIColor(colour)
        field.tintColor = UIColor(tint)
    }
    func sizeThatFits(_ size: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? { CGSize(width: size.width ?? 60, height: size.height ?? 40) }

    /// Opens the keyboard as soon as it is on the page.
    private final class Field: UITextField {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { DispatchQueue.main.async { [weak self] in self?.becomeFirstResponder() } }
        }
    }
    @MainActor final class Helper: NSObject, UITextFieldDelegate, UIGestureRecognizerDelegate {
        var now: EditorDigits
        init(_ now: EditorDigits) { self.now = now }
        @objc func changed(_ field: UITextField) { now.text = field.text ?? "" }
        /// Whoever taps into the number wants to change a part of it.
        @objc func touched() { now.fresh = false }
        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            guard now.fresh else { return true }
            now.fresh = false
            field.text = string
            now.text = string
            return false
        }
        func textFieldDidBeginEditing(_ field: UITextField) { now.began(field) }
        func textFieldDidEndEditing(_ field: UITextField) { now.ended() }
        func textFieldShouldReturn(_ field: UITextField) -> Bool { field.resignFirstResponder(); return true }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// A number with a thin line below it. A tap opens the keyboard, the line turns gold, and a minus appears on the left and a plus
/// on the right. Their place is always free, so nothing moves for that.
struct EditorNumberField: View {
    let typing: EditorTyping
    let name: String
    let value: EditorValue?
    var unit: String?
    let range: EditorRange
    let changed: Bool
    /// Without a width, it fits its own number.
    var width: CGFloat?
    /// Slimmer buttons, for a list in a narrow window.
    var tight = false
    let look: PadLook
    /// Runs before the box opens, which it only does when this calls back.
    var begin: (@escaping @MainActor () -> Void) -> Void = { $0() }
    let commit: (EditorValue) async -> Bool

    @State private var id = UUID()
    @State private var open = false
    @State private var text = ""
    /// The number in the save, or what was taken last.
    @State private var base = ""
    @State private var wrong = false
    /// The whole number counts as selected, and the next key replaces it.
    @State private var fresh = false
    @State private var run: Task<Void, Never>?
    @State private var running = false
    /// The button was held, so letting it go is not a tap.
    @State private var held = false
    @State private var later: Task<Void, Never>?
    @State private var taking: Task<Bool, Never>?
    @State private var place = Place()

    /// Where the box is, without drawing it again when it moves.
    private final class Place {
        var frame = CGRect.zero
        /// The page went away, and what was typed is taken already.
        var gone = false
        weak var field: UITextField?
        /// The keyboard may leave the box right at the edge of the list, or half behind it.
        @MainActor func reveal() {
            var above = field?.superview
            while let view = above, !(view is UIScrollView) { above = view.superview }
            guard let field, let list = above as? UIScrollView else { return }
            list.scrollRectToVisible(field.convert(field.bounds, to: list).insetBy(dx: 0, dy: -44), animated: true)
        }
    }

    /// Without the marks between the thousands, so it is easy to change.
    private static func plain(_ value: EditorValue?) -> String {
        switch value {
        case .whole(let number): return String(number)
        case .number(let number): return number.formatted(.number.grouping(.never).precision(.fractionLength(0...6)))
        default: return value?.words ?? ""
        }
    }
    /// 12,450 and 12.450 are the same number, whatever the iPad uses.
    static func read(_ text: String) -> EditorValue? {
        let point = Locale.current.decimalSeparator ?? "."
        var clean = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: Locale.current.groupingSeparator ?? ",", with: "").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: "\u{A0}", with: "")
        if point != "." { clean = clean.replacingOccurrences(of: point, with: ".") }
        if let whole = Int64(clean) { return .whole(whole) }
        guard let number = Double(clean), number.isFinite else { return nil }
        return clean.contains(".") || clean.lowercased().contains("e") ? .number(number) : .text(clean)
    }
    private var words: String { (value?.words ?? "–") + (unit.map { " " + $0 } ?? "") }
    private var now: Double { Self.read(text)?.double ?? value?.double ?? 0 }
    private var edited: Bool { text != base }

    // MARK: Typing

    private func enter() {
        guard !open else { return }
        begin {
            text = Self.plain(value)
            base = text
            wrong = false
            open = true
            fresh = true
            place.gone = false
            typing.begin(id) { halt(); await take() }
            typing.frame = place.frame
        }
    }
    /// Makes it one of the changes. False when the save cannot hold it.
    @discardableResult private func take() async -> Bool {
        later?.cancel()
        if let taking { _ = await taking.value }
        guard open, edited, !place.gone else { return true }
        guard let value = Self.read(text) else { wrong = true; return false }
        let words = text, work = Task { await commit(value) }
        taking = work
        let done = await work.value
        taking = nil
        if done { base = words; typing.edit(id, edited) } else { wrong = true }
        return done
    }
    private func leave() {
        halt()
        guard open else { return }
        // What does not fit is not kept.
        Task { if !wrong { await take() }; open = false; wrong = false; typing.end(id) }
    }

    /// Another page was opened with the box still open.
    private func vanish() {
        halt()
        guard open else { return }
        later?.cancel()
        if edited, !wrong, !place.gone, taking == nil, let value = Self.read(text) { Task { await commit(value) } }
        place.gone = true
        open = false
        typing.end(id)
    }

    // MARK: Minus and plus

    private func show(_ number: Double) { text = Self.plain(range.value(number)); wrong = false; fresh = false }
    private func tap(_ up: Bool) {
        later?.cancel()
        show(range.next(up, from: now))
        // Several quick taps are one change.
        later = Task { try? await Task.sleep(nanoseconds: 400_000_000); if !Task.isCancelled { await take() } }
    }
    private func hold(_ up: Bool, _ down: Bool) {
        guard down else { return halt() }
        run?.cancel()
        held = false
        run = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, range.can(up, from: now) else { return }
            later?.cancel()
            held = true
            running = true
            let start = Date(), from = now
            while !Task.isCancelled {
                let number = range.run(up, from: from, after: Date().timeIntervalSince(start))
                show(number)
                if !range.can(up, from: number) { break }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            running = false
            await take()
        }
    }
    /// The value stays where it is when the button is let go.
    private func halt() { run?.cancel(); run = nil }
    private func side(_ up: Bool) -> some View {
        Button { if !held { tap(up) } } label: {
            Image(systemName: up ? "plus" : "minus").font(.system(size: 14, weight: .semibold)).frame(width: tight ? 32 : 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(HoldStyle { hold(up, $0) }).disabled(!range.can(up, from: now)).accessibilityLabel(Text(up ? "Increase" : "Decrease"))
    }
    private struct HoldStyle: ButtonStyle {
        let change: (Bool) -> Void
        @Environment(\.isEnabled) private var enabled
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.foregroundStyle(Color.primary.opacity(!enabled ? 0.25 : 1))
                .background { if configuration.isPressed { RoundedRectangle(cornerRadius: Corner.small).fill(Color.primary.opacity(0.14)).padding(3) } }
                .onChange(of: configuration.isPressed) { _, now in change(now) }
        }
    }

    // MARK: The field

    /// The place of a minus or a plus, and the gap between it and the number.
    static let spot: CGFloat = 40, gap: CGFloat = 4
    /// How much a list has to keep free for the minus and the plus.
    static func room(_ tight: Bool) -> CGFloat { tight ? 64 : 2 * (spot + gap) }
    /// The minus and the plus come out of the number, and go back into it.
    private func spot(_ up: Bool) -> some View {
        ZStack {
            if open { side(up).transition(Motion.isReduced ? .opacity : .offset(x: up ? -14 : 14).combined(with: .scale(scale: 0.8)).combined(with: .opacity)) }
        }.frame(width: tight ? 32 : Self.spot, height: 40).comes(open).allowsHitTesting(open)
    }
    private var wide: CGFloat { width ?? EditorKit.box([words]) }
    private var box: some View {
        ZStack {
            if open {
                EditorDigits(text: $text, fresh: $fresh, name: name, colour: wrong ? Tone.red : edited || changed ? look.accent : .primary, tint: look.accent, began: { field in
                    place.field = field
                    DispatchQueue.main.async { place.reveal() }
                }, ended: leave)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background { if fresh { Text(verbatim: text).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.clear).padding(.horizontal, 3).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: Corner.small / 2).fill(look.accent.opacity(0.4))).accessibilityHidden(true) } }
            } else {
                Text(verbatim: words).foregroundStyle(changed ? look.accent : Color.primary).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 6)
            }
        }
        .font(.subheadline.weight(.medium)).monospacedDigit().frame(width: wide, height: 32)
        .overlay(alignment: .bottom) { EditorLine(open: open, wrong: wrong, look: look) }
        // Easier to hit than it looks.
        .padding(.vertical, 6).contentShape(Rectangle())
        .onTapGesture(perform: enter)
    }
    var body: some View {
        HStack(spacing: tight ? 0 : Self.gap) { spot(false); box; spot(true) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in place.frame = frame; if open { typing.frame = frame } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in if open { place.reveal() } }
        .onChange(of: text) { _, _ in wrong = false; typing.edit(id, open && edited) }
        // Undo while the box is open.
        .onChange(of: value) { _, now in
            let still = !edited && !running
            base = Self.plain(now)
            if open, still { text = base }
        }
        .onDisappear(perform: vanish)
        .accessibilityElement(children: open ? .contain : .ignore).accessibilityLabel(Text(verbatim: name)).accessibilityValue(Text(verbatim: open ? "" : words)).accessibilityAddTraits(open ? [] : .isButton)
        .accessibilityAdjustableAction { way in
            guard !open, let number = value?.double else { return }
            let next = range.next(way == .increment, from: number)
            if next != number { Task { await commit(range.value(next)) } }
        }
    }
}
