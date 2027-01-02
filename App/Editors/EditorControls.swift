import SwiftUI
import GarlicCore

/// Where somebody is on the page of an editor, and what they looked for.
@MainActor final class EditorPlace: ObservableObject {
    /// Pages inside a group: a long list, or one row with everything in it.
    enum Stop: Hashable {
        case long(EditorSession.Table, String)
        case row(EditorSession.Table, EditorValue, String)
        var title: String { switch self { case .long(_, let title), .row(_, _, let title): return title } }
    }
    struct Order: Equatable {
        var by = "", turned = false
        /// A line to sort by. Another tap turns the order around.
        @MainActor func line(_ id: String, _ name: String, apart: Bool, set: @escaping @MainActor (Order) -> Void) -> PanelLine {
            PanelLine(name, id: id, apart: apart, mark: by != id ? nil : turned ? .up : .down) { set(by == id ? .init(by: id, turned: !turned) : .init(by: id)) }
        }
    }
    @Published var group = "" { didSet { if group != oldValue { way = .over } } }
    @Published var path: [Stop] = [] { didSet { if path.count != oldValue.count { way = path.count > oldValue.count ? .into : .back } } }
    /// Where the page on the screen came from: another group, something opened on the page before, or the way back.
    enum Way { case over, into, back }
    private(set) var way = Way.over
    @Published var search: [String: String] = [:]
    @Published var order: [String: Order] = [:]
    /// The rows of a tree that are open, by table. Nil as long as nobody touched it.
    @Published var open: [String: Set<EditorValue>] = [:]
    /// The headings of a list that are open, by list. Nil as long as nobody touched one.
    @Published var heads: [String: Set<String>] = [:]
    /// Explanations that are open.
    @Published var helps: Set<String> = []
    @Published private var ticks: [String: Bool] = [:]
    /// A box with things to choose from is open.
    @Published var picks = false
    let typing = EditorTyping()

    private func key(_ info: EditorInfo?, _ filter: EditorInfo.Filter) -> String { "editorFilter|" + (info?.name ?? "") + "|" + filter.tag }
    func shows(_ filter: EditorInfo.Filter, _ info: EditorInfo?) -> Bool {
        let key = key(info, filter)
        return ticks[key] ?? UserDefaults.standard.object(forKey: key) as? Bool ?? filter.on ?? true
    }
    /// The choice stays for the next time.
    func set(_ filter: EditorInfo.Filter, _ info: EditorInfo?, _ on: Bool) {
        ticks[key(info, filter)] = on
        UserDefaults.standard.set(on, forKey: key(info, filter))
    }
    /// The tags of everything that is not shown right now.
    func hidden(_ info: EditorInfo?) -> Set<String> { Set((info?.filters ?? []).filter { !shows($0, info) }.map(\.tag)) }
    func searching(_ key: String) -> Binding<String> { Binding(get: { self.search[key] ?? "" }, set: { self.search[key] = $0 }) }
}

/// What every part of the page needs.
struct EditorKit {
    let session: EditorSession
    let place: EditorPlace
    let look: PadLook
    /// The width of the page.
    let width: CGFloat
    let ask: (AppQuestion) -> Void
    /// Room for two values beside a name.
    var wide: Bool { width >= 1000 }
    /// How long the line below a number is. All of a column or a page are the same, so the longest number decides.
    static func box(_ numbers: [String]) -> CGFloat {
        switch numbers.map(\.count).max() ?? 0 { case ...3: return 48; case ...5: return 64; case ...7: return page; case ...9: return 96; default: return 128 }
    }
    /// What the lines on a page have at least, also those below a text.
    static let page: CGFloat = 84

    /// Says what can go wrong, once for each file.
    @MainActor func careful(_ warning: String?, _ key: String, _ title: String, _ go: @escaping @MainActor () -> Void) {
        guard let warning, !warning.isEmpty, !session.accepted.contains(key) else { return go() }
        ask(AppQuestion(title: title, message: warning, answers: [.init(title: "Continue") { session.accepted.insert(key); go() }]))
    }
    /// The same for many at once. What is known already is not said again.
    @MainActor func careful(_ all: [(name: String, warning: String?)], _ key: String, _ title: String, _ go: @escaping @MainActor () -> Void) {
        let risky = all.filter { $0.warning != nil }
        careful(risky.isEmpty ? nil : risky.count == 1 ? risky[0].name + ": " + (risky[0].warning ?? "") : "\(risky.count) of them can cause trouble. Tap one to read why.", key, title, go)
    }
    /// An entry of a list that a filter hides.
    @MainActor func isHidden(_ entry: EditorSheet.Entry, _ list: String?, _ tags: Set<String>) -> Bool {
        if let tag = entry.tag, tags.contains(tag) { return true }
        guard let list else { return false }
        return (session.info?.filters ?? []).contains { $0.script == true && tags.contains($0.tag) && session.tagged($0.tag, list).contains(entry.value) }
    }
    /// The filters that have something to do in these entries.
    @MainActor func filters(_ entries: [EditorSheet.Entry], _ list: String?) -> [EditorInfo.Filter] {
        let tags = Set(entries.compactMap(\.tag))
        return (session.info?.filters ?? []).filter { filter in tags.contains(filter.tag) || filter.script == true && list.map { !session.tagged(filter.tag, $0).isEmpty } == true }
    }
}
struct EditorDivider: View {
    let look: PadLook
    var body: some View { Rectangle().fill(look.line).frame(height: 1) }
}
/// A line in the colour of what it means. The words say it too.
struct EditorNoteLine: View {
    let note: EditorNote
    private var colour: Color {
        switch note.tone { case "good": return Tone.green; case "warning": return Tone.orange; case "danger": return Tone.red; default: return .secondary }
    }
    var body: some View { Text(verbatim: note.text).font(.footnote).foregroundStyle(colour).fixedSize(horizontal: false, vertical: true) }
}
/// Opens an explanation below a name, and closes it again.
struct EditorHelpButton: View {
    @ObservedObject var place: EditorPlace
    let key: String
    let name: String
    private var open: Bool { place.helps.contains(key) }
    var body: some View {
        Button { withAnimation(Motion.glide) { if open { place.helps.remove(key) } else { place.helps.insert(key) } } } label: {
            Image(systemName: open ? "info.circle.fill" : "info.circle").font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(-12).accessibilityLabel(Text("About") + Text(verbatim: " " + name)).accessibilityValue(Text(open ? "Open" : "Closed"))
    }
}
struct EditorHelpText: View {
    @ObservedObject var place: EditorPlace
    let key: String
    let help: String?
    let look: PadLook
    var body: some View {
        if let help, place.helps.contains(key) {
            Text(verbatim: help).font(.footnote).foregroundStyle(Color.primary.opacity(0.85)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 9).background(RoundedRectangle(cornerRadius: Corner.small + 2).fill(look.soft)).padding(.vertical, 3)
        }
    }
}
/// A small label beside a name. With a colour it is only an outline, so nobody takes it for a button.
struct EditorBadge: View {
    let title: LocalizedStringKey
    var colour: Color?
    let look: PadLook
    var body: some View {
        Text(title).font(.caption.weight(.medium)).foregroundStyle(colour ?? .secondary).lineLimit(1).fixedSize().padding(.horizontal, 8).padding(.vertical, 2)
            .background { if let colour { Capsule().strokeBorder(colour, lineWidth: 1) } else { Capsule().fill(look.soft) } }
    }
    /// Nobody has tried this in the game yet.
    static func untested(_ look: PadLook) -> EditorBadge { EditorBadge(title: "Not Tested", colour: Tone.orange, look: look) }
}
/// What stands in the heading of a page or a list.
struct EditorTitle {
    let name: String
    var detail: String?
    var help: String?
    var note: EditorNote?
    var key = ""
    var beta = false, untested = false
}
/// The heading of a page or a list. A short list has its buttons beside it.
struct EditorHeading<Buttons: View>: View {
    let title: EditorTitle
    let place: EditorPlace
    let look: PadLook
    @ViewBuilder let buttons: Buttons
    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: title.name).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if title.help != nil { EditorHelpButton(place: place, key: title.key, name: title.name) }
                if title.beta { EditorBadge(title: "Beta", look: look) }
                if title.untested { EditorBadge.untested(look) }
            }
            if let detail = title.detail, !detail.isEmpty { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
            if let note = title.note { EditorNoteLine(note: note) }
            EditorHelpText(place: place, key: title.key, help: title.help, look: look)
        }
    }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                words.frame(minWidth: 200, idealWidth: 200, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) { buttons }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 10) { words; HStack(spacing: 8) { buttons } }
        }.padding(.top, 18).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading)
    }
}
extension EditorHeading where Buttons == EmptyView {
    init(title: EditorTitle, place: EditorPlace, look: PadLook) { self.init(title: title, place: place, look: look) { EmptyView() } }
}
/// A heading in a long list. It opens and closes what is below it, and says how much that is.
struct EditorFold: View {
    let name: String
    let count: Int
    let open: Bool
    /// During a search, everything that was found is open.
    let fixed: Bool
    let look: PadLook
    let turn: () -> Void
    /// How far the entries below it stand in.
    static let inset: CGFloat = 24
    var body: some View {
        Button(action: turn) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 14).accessibilityHidden(true)
                Text(verbatim: name).font(.callout.weight(.semibold)).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(verbatim: count.formatted()).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }.padding(.vertical, 10).frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(.plain).allowsHitTesting(!fixed).overlay(alignment: .top) { EditorDivider(look: look) }
        .accessibilityLabel(Text(verbatim: name + ", " + count.formatted())).accessibilityValue(Text(open ? "Open" : "Closed")).accessibilityAddTraits(.isHeader)
    }
}
/// A list with headings that open and close. It has them when there are at least three.
struct EditorFolds<Item: Identifiable> {
    enum Line: Identifiable {
        case head(String, Int), item(Item)
        enum Key: Hashable { case head(String), item(Item.ID) }
        var id: Key { switch self { case .head(let name, _): return .head(name); case .item(let item): return .item(item.id) } }
    }
    let lines: [Line]
    let names: [String]
    let open: Set<String>

    /// - Parameters:
    ///   - all: everything in the list, which decides whether there are headings to close.
    ///   - shown: what a search has left.
    @MainActor init?(_ all: [Item], shown: [Item], searching: Bool, open: Set<String>?, heading: (Item) -> String?) {
        var names: [String] = [], known = Set<String>()
        for name in all.compactMap(heading) where known.insert(name).inserted { names.append(name) }
        guard names.count >= 3 else { return nil }
        // A long list starts closed, as a tree does.
        self.open = searching ? known : open ?? (all.count > 60 ? [] : known)
        self.names = names
        var below: [String: [Item]] = [:], lines: [Line] = []
        for item in shown { if let name = heading(item) { below[name, default: []].append(item) } else { lines.append(.item(item)) } }
        for name in names {
            guard let items = below[name] else { continue }
            lines.append(.head(name, items.count))
            if self.open.contains(name) { lines += items.map { .item($0) } }
        }
        self.lines = lines
    }
    func turned(_ name: String) -> Set<String> { open.symmetricDifference([name]) }
}
/// The name of something and what the editor says about it.
struct EditorWords: View {
    let name: String
    var detail = ""
    var note: EditorNote?
    /// The limits that the value right now is past.
    var alarm: EditorSheet.Limits?
    var beta = false, untested = false
    /// An explanation, with the place to remember that it is open.
    var help: (text: String, key: String, place: EditorPlace)?
    let look: PadLook
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(verbatim: name).font(.callout.weight(.medium))
                if let help { EditorHelpButton(place: help.place, key: help.key, name: name) }
                if beta { EditorBadge(title: "Beta", look: look) }
                if untested || alarm?.tried == true { EditorBadge.untested(look) }
            }
            if !detail.isEmpty { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
            if let note { EditorNoteLine(note: note) }
            if let alarm, alarm.tried != true { Text("Outside the limits of the game").font(.footnote).foregroundStyle(Tone.orange) }
            if let help { EditorHelpText(place: help.place, key: help.key, help: help.text, look: look) }
        }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}

/// One value of the save with the control for it. The same for a value of its own and for one in a row.
struct EditorValueControl: View {
    let kit: EditorKit
    @ObservedObject var session: EditorSession
    let path: [String]
    /// The row of a table it is in.
    var row: EditorValue?
    let control: EditorSheet.Control
    let value: EditorValue?
    var shown: String?
    /// In a row there is only room for the field.
    var small = false
    /// How wide a number is, so that all of them on the page are the same.
    var box: CGFloat?
    /// Choices that other rows have already, in a list in which each of them exists only once.
    var without = Set<EditorValue>()
    @State private var drag: Double?
    @State private var picking = false
    @State private var picked: EditorSheet.Entry?
    @State private var limits: EditorSheet.Limits?

    init(kit: EditorKit, path: [String], row: EditorValue? = nil, control: EditorSheet.Control, value: EditorValue?, shown: String? = nil, small: Bool = false, box: CGFloat? = nil, without: Set<EditorValue> = []) {
        self.kit = kit
        session = kit.session
        self.path = path
        self.row = row
        self.control = control
        self.value = value
        self.shown = shown
        self.small = small
        self.box = box
        self.without = without
    }
    private var look: PadLook { kit.look }
    private var changed: Bool { session.isChanged(path, row, value) }
    private func set(_ value: EditorValue) { kit.careful(control.warning, path.joined(separator: "/"), control.name) { Task { await session.change("set", path, row: row, value: value) } } }

    // MARK: Number

    private var key: String { path.joined(separator: "/") }
    private var range: EditorRange { EditorRange(control.limits ?? limits, step: control.step) }
    /// A slider is only there when the editor asks for one.
    private var slider: ClosedRange<Double>? {
        guard !small, control.look == "slider", let now = value?.double, let least = range.least, let most = range.most, most > least, now >= least, now <= most else { return nil }
        return least...most
    }
    /// The limits of a cell can depend on its row, so they come when the box opens.
    private func begin(_ go: @escaping @MainActor () -> Void) {
        kit.careful(control.warning, key, control.name) {
            if control.limits == nil, let row { Task { limits = await session.cell(path, row)?.limits } }
            go()
        }
    }
    private var number: some View {
        HStack(spacing: 14) {
            if let slider {
                Slider(value: Binding(get: { min(max(drag ?? value?.double ?? slider.lowerBound, slider.lowerBound), slider.upperBound) }, set: { drag = $0 }), in: slider, step: min(range.step, slider.upperBound - slider.lowerBound)) { moving in
                    guard !moving, let to = drag else { return }
                    kit.careful(control.warning, key, control.name) { Task { await session.change("set", path, row: row, value: range.value(to)); drag = nil } }
                }.tint(look.button).frame(minWidth: 90).accessibilityLabel(Text(verbatim: control.name))
            }
            EditorNumberField(typing: kit.place.typing, name: control.name, value: drag.map(range.value) ?? value, unit: control.unit, range: range, changed: changed || drag != nil, width: box, tight: small && kit.width < 500, look: look, begin: begin) { await session.change("set", path, row: row, value: $0) }
        }
    }

    // MARK: Choice

    private var choice: some View {
        Button { picking = true } label: {
            HStack(spacing: 8) {
                Text(verbatim: shown ?? control.shown ?? "Unknown" + (value.map { ", " + $0.words } ?? "")).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8).truncationMode(.tail).foregroundStyle(changed ? look.accent : Color.primary)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }.frame(maxWidth: small ? .infinity : nil, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverEffect(.highlight).accessibilityLabel(Text(verbatim: control.name)).accessibilityValue(Text(verbatim: shown ?? control.shown ?? ""))
        .popover(isPresented: $picking) {
            EditorPicker(kit: kit, title: control.name, list: control.list, options: control.options, now: value, without: without, load: row.map { row in { await session.cell(path, row)?.options } }) { entry in picked = entry; picking = false }
                .onDisappear {
                    guard let entry = picked else { return }
                    picked = nil
                    kit.careful(entry.warning, path.joined(separator: "/") + "|" + entry.value.words, entry.name) { set(entry.value) }
                }
        }
    }

    // MARK: Text and time

    /// How many of its unit are a second.
    private var ticks: Double { switch control.unit { case "milliseconds": return 1000; case "minutes": return 1.0 / 60; case "frames": return 60; default: return 1 } }
    private var time: some View {
        let seconds = Int(((value?.double ?? 0) / ticks).rounded(.down)), most = range.most.map { $0 / ticks }
        func part(_ unit: String, _ name: String, _ now: Int, _ most: Double?, _ make: @escaping (Int) -> Int) -> some View {
            EditorNumberField(typing: kit.place.typing, name: control.name + ", " + name, value: .whole(Int64(now)), unit: unit, range: EditorRange(least: 0, most: most), changed: changed, width: unit == "min" ? 58 : now < 100 ? 48 : 64, look: look, begin: begin) { value in
                guard let number = value.double, number >= 0, number == number.rounded(), number < 1_000_000 else { return false }
                let all = Double(make(Int(number))) * ticks
                return await session.change("set", path, row: row, value: .whole(Int64(all.rounded())))
            }
        }
        // Only one of them is open, so the plus of the hours and the minus of the minutes share a place.
        return HStack(spacing: -EditorNumberField.spot) {
            part("h", "hours", seconds / 3600, most.map { ($0 / 3600).rounded(.down) }) { $0 * 3600 + seconds % 3600 }
            part("min", "minutes", seconds % 3600 / 60, 59) { seconds / 3600 * 3600 + $0 * 60 + seconds % 60 }
        }.fixedSize()
    }

    var body: some View {
        switch control.kind {
        case "switch":
            Toggle(isOn: Binding(get: { value?.isOn ?? false }, set: { set(.yes($0)) })) { Text(verbatim: control.name) }.labelsHidden().tint(look.button)
        case "number": number
        case "choice": choice
        case "text": EditorTextField(typing: kit.place.typing, control: control, value: value?.words ?? "", changed: changed, look: look, most: small ? 168 : 260) { text in await session.change("set", path, row: row, value: .text(text)) }
            // Its line ends where those of the numbers do.
            .padding(.trailing, small ? 0 : EditorNumberField.spot + EditorNumberField.gap)
        case "time": time
        case "info": Text(verbatim: value?.words ?? "–").font(.subheadline).monospacedDigit().foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing).textSelection(.enabled)
        default: Text("Needs a newer version of the app").font(.footnote).foregroundStyle(.secondary)
        }
    }
}
/// A text in the middle of its line, which grows with it.
struct EditorTextField: View {
    let typing: EditorTyping
    let control: EditorSheet.Control
    let value: String
    let changed: Bool
    let look: PadLook
    /// Longer than this, the text moves inside its line.
    let most: CGFloat
    let commit: (String) async -> Bool
    @State private var id = UUID()
    @State private var text = ""
    @State private var wrong = false
    @State private var place = Place()
    @FocusState private var focus: Bool
    private final class Place {
        var frame = CGRect.zero
        /// The text in the save, or what was taken last.
        var base = ""
    }
    private func fits(_ text: String) -> Bool {
        if let bytes = control.bytes, text.utf8.count > bytes { return false }
        return control.pattern.map { text.range(of: "^(?:" + $0 + ")$", options: .regularExpression) != nil } ?? true
    }
    private func take() async {
        guard text != place.base else { return }
        guard fits(text) else { wrong = true; return }
        place.base = text
        wrong = !(await commit(text))
    }
    var body: some View {
        // As wide as the text, with a little room for the next letter.
        Text(verbatim: text.isEmpty ? control.name : text).lineLimit(1).opacity(0).accessibilityHidden(true).padding(.horizontal, 12).frame(minWidth: EditorKit.page, maxWidth: most).fixedSize(horizontal: true, vertical: false).frame(height: 32)
            .overlay {
                TextField(text: $text) { Text(verbatim: control.name) }.focused($focus).multilineTextAlignment(.center).autocorrectionDisabled().submitLabel(.done)
                    .foregroundStyle(wrong ? Tone.red : changed ? look.accent : Color.primary).padding(.horizontal, 4)
            }
            .font(.subheadline.weight(.medium)).overlay(alignment: .bottom) { EditorLine(open: focus, wrong: wrong, look: look) }
            // Easier to hit than it looks. All of it is selected, as in a number.
            .padding(.vertical, 6).contentShape(Rectangle()).onTapGesture { focus = true }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                guard let field = note.object as? UITextField, place.frame.intersects(field.convert(field.bounds, to: nil)) else { return }
                DispatchQueue.main.async { field.selectAll(nil) }
            }
            .onAppear { text = value; place.base = value }.onChange(of: value) { _, now in text = now; place.base = now; wrong = false }.onChange(of: text) { _, _ in wrong = false; if focus { typing.edit(id, text != place.base) } }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { now in place.frame = now; if focus { typing.frame = now } }
            .onChange(of: focus) { _, now in
                guard !now else { typing.begin(id) { await take() }; typing.frame = place.frame; return }
                // What does not fit is not kept.
                Task { if !wrong { await take() }; if wrong { text = value; place.base = value; wrong = false }; typing.end(id) }
            }
            // Another page was opened while the keyboard was still there.
            .onDisappear { if typing.owner == id { if fits(text) { Task { await take() } }; typing.end(id) } }
    }
}

// MARK: Lists

/// Ticks for what a list shows besides the usual.
struct EditorFilterMenu: View {
    let filters: [EditorInfo.Filter]
    let info: EditorInfo?
    @ObservedObject var place: EditorPlace
    let look: PadLook
    var body: some View {
        if !filters.isEmpty {
            // It stays open, because several can be picked.
            PanelButton(look: look, inside: true, lines: {
                filters.map { filter in
                    let on = place.shows(filter, info)
                    return PanelLine(filter.name, id: filter.tag, mark: on ? .tick : nil, stays: true) { place.set(filter, info, !on) }
                }
            }) { open in EditorTool(name: "Filters", open: open, look: look) }
        }
    }
}
struct EditorTool: View {
    let name: LocalizedStringKey
    var open = false
    let look: PadLook
    var body: some View {
        HStack(spacing: 7) {
            Text(name).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.secondary).accessibilityHidden(true)
        }.lineLimit(1).fixedSize().padding(.horizontal, 14).frame(minHeight: 40).background(Capsule().fill(open ? Color.primary.opacity(0.18) : look.soft)).contentShape(Capsule())
    }
}
/// Max All, or what the editor calls it. It stands above the numbers it raises and is as wide as their line.
struct EditorAllButton: View {
    let name: String?
    /// The line below the numbers.
    let box: CGFloat
    /// What is free for the minus and the plus beside the number.
    let room: CGFloat
    let look: PadLook
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Text(verbatim: name ?? "Max All").font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(enabled ? Color.primary : Color.secondary)
                .padding(.horizontal, 8).frame(minWidth: max(box, EditorKit.page), minHeight: 36).background(Capsule().fill(look.soft)).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).frame(width: box + room)
    }
}
/// A search field inside a card.
struct EditorSearch: View {
    let hint: LocalizedStringKey
    @Binding var text: String
    let look: PadLook
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(hint, text: $text).font(.subheadline).textInputAutocapitalization(.never).autocorrectionDisabled()
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel(Text("Clear search")) }
        }.padding(.horizontal, 14).frame(minWidth: 100, minHeight: 40).background(Capsule().fill(look.soft))
    }
}
/// The search and the buttons above a list. Without room, the search is a line of its own.
struct EditorTools<Buttons: View>: View {
    let search: Binding<String>?
    let look: PadLook
    @ViewBuilder let buttons: Buttons
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                if let search { EditorSearch(hint: "Search", text: search, look: look).frame(minWidth: 150, idealWidth: 150, maxWidth: .infinity) } else { Spacer(minLength: 0) }
                buttons.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                if let search { EditorSearch(hint: "Search", text: search, look: look) }
                HStack(spacing: 8) { buttons }
            }
        }.padding(.vertical, 8)
    }
}
/// Picks one entry of a list, with a search field when it is long.
struct EditorPicker: View {
    let kit: EditorKit
    let title: String
    let list: String?
    let options: [EditorSheet.Entry]?
    let now: EditorValue?
    /// What is there already and exists only once. It is not offered.
    var without = Set<EditorValue>()
    /// Gets everything the list shows, where each thing exists only once.
    var addAll: (([EditorSheet.Entry]) -> Void)?
    /// Choices that depend on the row come later.
    var load: (() async -> [EditorSheet.Entry]?)?
    let choose: (EditorSheet.Entry) -> Void
    @ObservedObject private var place: EditorPlace
    @State private var search = ""
    @State private var loaded: [EditorSheet.Entry]?
    @State private var order = EditorPlace.Order()

    init(kit: EditorKit, title: String, list: String?, options: [EditorSheet.Entry]?, now: EditorValue?, without: Set<EditorValue> = [], addAll: (([EditorSheet.Entry]) -> Void)? = nil, load: (() async -> [EditorSheet.Entry]?)? = nil, choose: @escaping (EditorSheet.Entry) -> Void) {
        self.kit = kit
        self.title = title
        self.list = list
        self.options = options
        self.now = now
        self.without = without
        self.addAll = addAll
        self.load = load
        self.choose = choose
        place = kit.place
    }
    private var all: [EditorSheet.Entry]? { (options ?? list.flatMap { kit.session.lists[$0] } ?? loaded)?.filter { $0.choose != false && ($0.value == now || !without.contains($0.value)) } }
    private func shown(_ all: [EditorSheet.Entry]) -> [EditorSheet.Entry] {
        let tags = kit.place.hidden(kit.session.info), words = search.trimmingCharacters(in: .whitespaces)
        let found = all.filter { entry in !kit.isHidden(entry, list, tags) && (words.isEmpty || WordSearch.finds(words, in: [entry.name, entry.group ?? "", entry.detail ?? ""])) }
        guard let stat = kit.session.info?.stats.first(where: { $0.id == order.by }) else { return found }
        let up = (stat.low == true) != order.turned
        return found.filter { $0.stats?[stat.id]?.double != nil }.sorted { a, b in
            let x = a.stats?[stat.id]?.double ?? 0, y = b.stats?[stat.id]?.double ?? 0
            return x == y ? a.name < b.name : up ? x < y : x > y
        }
    }
    private func row(_ entry: EditorSheet.Entry) -> some View {
        Button { choose(entry) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: entry.name).font(.callout.weight(.medium)).foregroundStyle(Color.primary)
                    if let detail = entry.detail { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if let value = entry.stats?[order.by] { Text(verbatim: value.words).font(.subheadline).monospacedDigit().foregroundStyle(.secondary) }
                if entry.value == now { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(kit.look.accent) }
            }.frame(minHeight: 50).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(entry.value == now ? .isSelected : [])
    }
    var body: some View {
        let entries = all, shown = entries.map(shown) ?? [], filters = entries.map { kit.filters($0, list) } ?? []
        let stats = (kit.session.info?.stats ?? []).filter { stat in (entries ?? []).contains { $0.stats?[stat.id] != nil } }
        VStack(spacing: 0) {
            Text(verbatim: title).font(.headline).padding(.top, 18).padding(.bottom, 10)
            // A filter can hide the last ones, so it has to be there.
            if (entries?.count ?? 0) > 12 || !filters.isEmpty {
                HStack(spacing: 8) {
                    EditorSearch(hint: "Search", text: $search, look: kit.look)
                    if !stats.isEmpty {
                        PanelButton(look: kit.look, inside: true, lines: {
                            [PanelLine("Usual Order", id: "", mark: order.by.isEmpty ? .tick : nil) { order = .init() }]
                                + stats.enumerated().map { index, stat in order.line(stat.id, stat.name, apart: index == 0) { order = $0 } }
                        }) { open in EditorTool(name: "Sort By", open: open, look: kit.look) }
                    }
                    EditorFilterMenu(filters: filters, info: kit.session.info, place: place, look: kit.look)
                }.padding(.horizontal, 16).padding(.bottom, 10)
            }
            if entries == nil { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if shown.isEmpty { Text(entries?.isEmpty == true && !without.isEmpty ? "Everything is here already" : "Nothing found").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                ScrollViewReader { scroll in
                    List {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                            VStack(alignment: .leading, spacing: 0) {
                                if order.by.isEmpty, let group = entry.group, index == 0 || shown[index - 1].group != group { Text(verbatim: group).font(.footnote).foregroundStyle(.secondary).padding(.top, 14).padding(.bottom, 4) }
                                row(entry)
                            }.plainRow(20).id(entry.id)
                        }
                    }.modifier(PlainRows()).id(order.by + (order.turned ? "-" : "+")).onAppear { if let now, shown.count > 12, order.by.isEmpty { scroll.scrollTo(now, anchor: .center) } }
                }
                if let addAll, shown.count > 1 {
                    PillButton(title: "Add All \(shown.count)", look: kit.look, style: .filled, height: ButtonHeight.main, wide: true) { addAll(shown) }.padding(.horizontal, 16).padding(.vertical, 12)
                        .overlay(alignment: .top) { EditorDivider(look: kit.look) }
                }
            }
        }
        .frame(minWidth: 320, idealWidth: 460, minHeight: 200, idealHeight: min(600, CGFloat((entries?.count ?? 6) * 54 + (addAll == nil ? 80 : 154))))
        .presentationBackground(kit.look.raised).presentationDetents([.medium, .large])
        .task { if options == nil, list == nil, let load { loaded = await load() ?? [] } }
        .onAppear { place.picks = true }.onDisappear { place.picks = false }
    }
}
