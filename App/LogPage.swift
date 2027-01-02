import SwiftUI
import GarlicCore

/// A line of the log in plain words. The log itself keeps every line as it was said, because
/// that helps when it is shared.
struct LogEvent: Identifiable {
    let id: UUID
    let date: Date
    let area: String
    let title: String
    let detail: String
    let problem: Bool

    /// How a technical line begins, and what it means.
    private static let meanings: [(start: String, title: String)] = [
        ("List of saves:", "List of saves received"), ("Commands:", "Your PS5 sent a command"), ("Seconds:", "Time each step took"),
        ("Ready. The PS5 can come", "Ready for your PS5"), ("Your PS5 asked after", "Your PS5 is looking for this \(Here.device)"),
        ("Your PS5 can find this", "Your PS5 can find this \(Here.device)"), ("One IPv6 address", "One network address cannot be used"),
        ("Prepared ", "Your saves are ready to upload"), ("Saves are on their way:", "Your PS5 is taking the saves")
    ]
    private static let port: [(part: String, title: String)] = [
        ("greeted over", "Setting up a secure connection"), ("Session keys for port", "Secure connection ready"), ("ended at the greeting", "A connection attempt ended"), ("gave up", "A connection attempt ended")
    ]

    init(_ line: LogLine) {
        id = line.id
        date = line.date
        area = line.topic == "Work" ? "App" : line.topic
        var words = line.words, title = "", detail = line.detail ?? ""
        // "[App] Stopped."
        if words.hasPrefix("["), let end = words.firstIndex(of: "]") { words = String(words[words.index(after: end)...]).trimmingCharacters(in: .whitespaces) }
        if words == "Stopped." { title = "Stopped by you" }
        else if let known = Self.meanings.first(where: { words.hasPrefix($0.start) }) { title = known.title; detail = words }
        else if words.contains("port "), let known = Self.port.first(where: { words.contains($0.part) }) { title = known.title; detail = words }
        else { title = words }
        self.title = title.hasSuffix(".") && title.filter({ $0 == "." }).count == 1 ? String(title.dropLast()) : title
        self.detail = detail.hasSuffix(".") ? String(detail.dropLast()) : detail
        problem = line.problem == true
    }
}

/// Everything the app did in the last three hours.
@MainActor struct LogPage: View {
    enum Filter: CaseIterable { case all, problems, console }
    enum Order { case time, area, event }
    @ObservedObject var model: Model
    let look: PadLook
    let back: () -> Void
    @Environment(\.ask) private var ask
    @State private var filter = Filter.all
    @State private var order = Order.time
    @State private var turned = false
    @State private var width: CGFloat = 1000
    @ScaledMetric(relativeTo: .subheadline) private var timeWidth: CGFloat = 80
    @ScaledMetric(relativeTo: .subheadline) private var areaWidth: CGFloat = 106
    private var narrow: Bool { width < 700 }
    private var side: CGFloat { narrow ? 20 : 40 }

    private var events: [LogEvent] {
        // Newest first.
        let all = model.logLines.reversed().map(LogEvent.init).filter { filter == .all || (filter == .problems ? $0.problem : $0.area == "PS5") }
        let sorted: [LogEvent]
        switch order {
        case .time: sorted = all
        case .area: sorted = all.enumerated().sorted { ($0.element.area, $0.offset) < ($1.element.area, $1.offset) }.map(\.element)
        case .event: sorted = all.enumerated().sorted {
            let result = $0.element.title.localizedStandardCompare($1.element.title)
            return result == .orderedSame ? $0.offset < $1.offset : result == .orderedAscending
        }.map(\.element)
        }
        return Array((turned ? sorted.reversed() : sorted).prefix(500))
    }

    private func head(_ title: LocalizedStringKey, _ value: Order) -> some View {
        Button { if order == value { turned.toggle() } else { order = value; turned = false } } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(.footnote, weight: order == value ? .medium : .regular))
                if order == value { Image(systemName: turned ? "arrow.up" : "arrow.down").font(.system(size: 10, weight: .semibold)) }
            }.foregroundStyle(order == value ? Color.primary : Color.secondary).lineLimit(1).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(order == value ? .isSelected : [])
    }
    private func pill(_ title: LocalizedStringKey, _ value: Filter) -> some View {
        Button { filter = value } label: {
            Text(title).font(.footnote.weight(.medium)).lineLimit(1).foregroundStyle(filter == value ? Color.primary : Color.secondary)
                .padding(.horizontal, 14).frame(minHeight: 32).background { if filter == value { Capsule().fill(look.soft) } }.contentShape(Capsule().inset(by: -6))
        }.buttonStyle(.plain).accessibilityAddTraits(filter == value ? .isSelected : [])
    }
    private var pills: some View { HStack(spacing: 0) { pill("Everything", .all); pill("Problems", .problems); pill("PS5", .console) }.fixedSize() }
    private func row(_ event: LogEvent) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(verbatim: event.date.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary).monospacedDigit().frame(width: timeWidth, alignment: .leading)
            Text(verbatim: event.area).foregroundStyle(.secondary).minimumScaleFactor(0.8).frame(width: areaWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: event.title).foregroundStyle(event.problem ? Tone.orange : Color.primary)
                if !event.detail.isEmpty { Text(verbatim: event.detail).font(.footnote).foregroundStyle(.secondary) }
            }.textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.font(.subheadline).lineLimit(nil).padding(.vertical, 10).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }.accessibilityElement(children: .combine)
    }
    private func clear() {
        ask(AppQuestion(title: "Clear the Log?", message: "Your saves and the Finished list stay.", answers: [.init(title: "Clear Log", detail: "The log is deleted permanently.", final: true) { model.clearLog() }]))
    }

    var body: some View {
        let events = events
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: back) {
                    HStack(spacing: 7) {
                        Image(systemName: "chevron.left").font(.system(size: 15, weight: .medium))
                        Text("Games").font(.callout)
                    }.foregroundStyle(.secondary).padding(.trailing, 12).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[", modifiers: .command)
                HStack(spacing: 24) {
                    Text("Log").font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Group {
                        PillButton(title: "Clear Log", look: look, style: .plain, action: clear)
                        PillButton(title: "Share", look: look, style: .plain) { model.shareLog() }
                    }.disabled(model.logLines.isEmpty)
                }.padding(.bottom, 8)
                if narrow { pills.padding(.leading, -2) }
                HStack(spacing: 14) {
                    head("Time", .time).frame(width: timeWidth, alignment: .leading)
                    head("Area", .area).frame(width: areaWidth, alignment: .leading)
                    head("Event", .event)
                    Spacer(minLength: 0)
                    if !narrow { pills }
                }
            }.padding(.horizontal, side).padding(.top, 14)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(events) { row($0) }
                    if events.isEmpty {
                        Text(filter == .problems ? "No problems in the last three hours." : "Nothing in the last three hours.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 160)
                    } else {
                        Text("The log goes back three hours. Check it before you share it, it may contain names.").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 20)
                    }
                }.padding(.horizontal, side)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { space in space.size.width } action: { value in width = value }
    }
}

extension Model {
    /// Opens the share window with the log as a text file, without what is private in it.
    func shareLog() {
        do {
            let folder = try SaveExportFiles.makeFolder(), file = folder.appendingPathComponent("GarlicTransfer Log.txt")
            try logText.write(to: file, atomically: true, encoding: .utf8)
            readyExports.append(SaveExportRequest(file: file, folder: folder))
        } catch { fileNotice = FileNotice(title: "Export Failed", message: error.localizedDescription) }
    }
}
