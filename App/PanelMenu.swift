import SwiftUI
import GarlicCore

/// One line of a panel: what it does, or why it cannot be used right now.
struct PanelLine: Identifiable {
    /// What stands at the end of a line that can be picked.
    enum Mark {
        case tick, up, down
        fileprivate var symbol: String { self == .tick ? "checkmark" : self == .up ? "arrow.up" : "arrow.down" }
    }
    let id: String
    let title: String
    /// Only where two lines would look the same without it.
    let detail: String
    /// Lists to pick from have none.
    let symbol: String?
    /// Why it cannot be used.
    let off: String?
    /// Deletes or loses something, so it is red.
    let final: Bool
    /// A thin line above it.
    let apart: Bool
    let mark: Mark?
    /// The panel stays open, because several can be picked.
    let stays: Bool
    let action: @MainActor () -> Void
    init(_ title: String, _ detail: String = "", _ symbol: String? = nil, id: String? = nil, off: String? = nil, final: Bool = false, apart: Bool = false, mark: Mark? = nil, stays: Bool = false, _ action: @escaping @MainActor () -> Void) {
        self.id = id ?? title
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.off = off
        self.final = final
        self.apart = apart
        self.mark = mark
        self.stays = stays
        self.action = action
    }
    /// The words below the title, which make the line higher.
    fileprivate var words: String { off ?? detail }
}

/// A button whose lines hang below it, or above it further down on the page. The menus of the system
/// look different and cover their button, so every list of the app is a panel like this one.
struct PanelButton<Label: View>: View {
    let look: PadLook
    /// It is inside a window, where the panel has to stand out from.
    var inside = false
    let lines: () -> [PanelLine]
    /// Gets whether the panel is open.
    @ViewBuilder let label: (Bool) -> Label
    @State private var open = false
    /// What was tapped. It waits until the panel is gone, or its window would not come up.
    @State private var next: (@MainActor () -> Void)?
    @State private var edge = Edge.top
    /// Where the button is. Nothing is drawn again when that changes, or scrolling would suffer.
    private final class Spot { var frame = CGRect.zero }
    @State private var spot = Spot()

    /// Below the button when there is room, or else above it, or beside it.
    private func side(_ lines: [PanelLine]) -> Edge {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow else { return .top }
        let need = min(PanelLines.most, PanelLines.height(lines)) + 24, room = window.bounds.inset(by: window.safeAreaInsets), below = room.maxY - spot.frame.maxY, above = spot.frame.minY - room.minY
        if below >= need { return .top }
        if above >= need { return .bottom }
        return spot.frame.minX >= PanelLines.width + 24 ? .trailing : below >= above ? .top : .bottom
    }
    var body: some View {
        Button { edge = side(lines()); open = true } label: { label(open) }.buttonStyle(.plain).hoverEffect(.highlight)
            .onGeometryChange(for: CGRect.self) { space in space.frame(in: .global) } action: { value in spot.frame = value }
            .popover(isPresented: $open, arrowEdge: edge) {
                PanelLines(lines: lines(), look: look) { line in
                    if line.stays { line.action() } else { next = line.action; open = false }
                }
                .presentationBackground { look.raised.overlay(Color.primary.opacity(inside ? 0.07 : 0)) }.presentationCompactAdaptation(.popover)
                .onDisappear { if let go = next { next = nil; Task { go() } } }
            }
    }
}
private struct PanelLines: View {
    let lines: [PanelLine]
    let look: PadLook
    let choose: (PanelLine) -> Void
    @State private var height: CGFloat = 0
    @ScaledMetric(relativeTo: .callout) private var row: CGFloat = PanelLines.row
    @ScaledMetric(relativeTo: .callout) private var high: CGFloat = PanelLines.high
    /// A line with words below its title is higher.
    static let width: CGFloat = 248, row: CGFloat = 46, high: CGFloat = 54, most: CGFloat = 560
    static func height(_ lines: [PanelLine]) -> CGFloat { lines.reduce(0) { $0 + ($1.words.isEmpty ? row : high) + ($1.apart ? 13 : 0) } + 12 }

    private func view(_ line: PanelLine) -> some View {
        let off = line.off != nil, words = line.words
        return Button { choose(line) } label: {
            HStack(spacing: 12) {
                if let symbol = line.symbol { Image(systemName: symbol).font(.system(size: 17)).frame(width: 24).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: line.title).font(.callout.weight(.medium))
                    if !words.isEmpty { Text(verbatim: words).font(.footnote).foregroundStyle(.secondary) }
                }.lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if let mark = line.mark { Image(systemName: mark.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(look.accent).accessibilityHidden(true) }
            }.foregroundStyle(off ? Color.secondary : line.final ? Tone.red : Color.primary)
                .padding(.horizontal, line.symbol == nil ? 12 : 10).frame(minHeight: words.isEmpty ? row : high).contentShape(RoundedRectangle(cornerRadius: Corner.row))
        }.buttonStyle(.plain).hoverEffect(.highlight).disabled(off).accessibilityAddTraits(line.mark != nil ? .isSelected : [])
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(lines) { line in
                    if line.apart { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 6) }
                    view(line)
                }
            }.padding(6).onGeometryChange(for: CGFloat.self) { space in space.size.height } action: { value in height = value }
        }
        .scrollBounceBehavior(.basedOnSize).defaultScrollAnchor(.top)
        .frame(width: Self.width, height: min(Self.most, height > 0 ? height : Self.height(lines)))
    }
}
/// The button of a list to pick from: a word, and an arrow that points to where the list comes up.
struct PickLabel: View {
    let title: String
    var open = false
    /// Without a background it is grey, such as above a list.
    var filled = true
    let look: PadLook
    var height: CGFloat = ButtonHeight.normal
    var symbol: String?
    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .medium)) }
            Text(verbatim: title).font(filled ? .subheadline.weight(.medium) : .footnote).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
        }
        .foregroundStyle(filled ? Color.primary : Color.secondary).padding(.horizontal, filled ? 16 : 8).frame(minHeight: height)
        .background { if filled { Capsule().fill(open ? Color.primary.opacity(0.18) : look.soft) } }.contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: title))
    }
}
/// The same lines in a menu of the system, where somebody holds a finger on something.
struct PanelMenuLines: View {
    let lines: [PanelLine]
    var body: some View {
        ForEach(lines) { line in
            if line.apart { Divider() }
            MenuLine(LocalizedStringKey(line.title), (line.off ?? line.detail).isEmpty ? nil : Text(verbatim: line.off ?? line.detail), symbol: line.symbol ?? "circle", role: line.final ? .destructive : nil) { line.action() }.disabled(line.off != nil)
        }
    }
}

// MARK: Why something cannot be used

@MainActor extension Model {
    /// Somebody has to wait for the jobs of these saves. Other saves do not matter.
    func lockedWords(_ entries: [SaveEntry]) -> String? { isLocked(entries) ? "Wait until its job is done" : nil }
    /// Why nothing can be imported from the PS5 right now. While it does something else, the import can wait in the queue.
    var importObstacle: String? {
        if transferring { return transferKind == .pair ? "Wait until your PS5 is paired" : nil }
        if canDownload { return nil }
        if !signedIn { return "Sign in to GarlicSaves first" }
        if searching { return "Searching for your PS5" }
        guard let console = selectedConsole else { return "Your PS5 was not found" }
        return console.isPaired ? "Your PS5 is not ready" : "Pair your PS5 in Settings first"
    }
    func decryptObstacle(_ entry: SaveEntry?) -> String? {
        if let blocked = entry?.original?.blocked { return blocked.hasSuffix(".") ? String(blocked.dropLast()) : blocked }
        if !signedIn { return "Sign in to GarlicSaves first" }
        return canDecrypt ? entry.flatMap { lockedWords([$0]) } : "The list of your saves could not be read"
    }
}

// MARK: The panels

@MainActor func getLines(_ model: Model, _ actions: PadActions) -> [PanelLine] {
    var lines = [PanelLine("Import from PS5", "", "gamecontroller", off: model.importObstacle) { actions.download() },
                 PanelLine("Import from Files", "", "folder") { actions.pickFiles() }]
    if model.cloud.allowed { lines.append(PanelLine("Import from Cloud", "", "cloud") { actions.showCloud() }) }
    lines.append(PanelLine("Import from Community", "", "person.2") { actions.go(.community) })
    return lines
}
/// What can be done with all saves of a game at once.
/// - Parameter select: on the page of the game, which has a button for the upload.
@MainActor func gameLines(_ model: Model, _ game: GameEntries, _ actions: PadActions, select: (() -> Void)? = nil) -> [PanelLine] {
    var lines: [PanelLine] = []
    if let select { lines.append(PanelLine("Select Saves", "", "checkmark.circle") { select() }) }
    else { lines.append(PanelLine("Upload to PS5", "", "arrow.up.to.line") { actions.send(SendChoice(game.id)) }) }
    if model.canBackUp(game) { lines.append(PanelLine("Backup / Restore", "", "clock.arrow.circlepath") { actions.backups(game.id, nil) }) }
    lines.append(PanelLine("Region / Re-sign", "", "arrow.left.arrow.right") { actions.region(game.id) })
    lines.append(PanelLine("Delete", "", "trash", off: model.canDelete(game.entries) ? nil : "Wait until its job is done", final: true, apart: true) { actions.ask(model.question(deletingAllOf: game)) })
    return lines
}
/// What can be done with the saves of one date.
@MainActor func dayLines(_ model: Model, _ version: GameVersion, _ actions: PadActions) -> [PanelLine] {
    let locked = Set(version.entries.filter { $0.step == .decrypt }.compactMap(\.original).filter { $0.blocked == nil }.map(\.id))
    var lines = [PanelLine("Upload to PS5", "", "arrow.up.to.line") { actions.send(SendChoice(version)) }]
    if !locked.isEmpty { lines.append(PanelLine("Decrypt All", "", "lock.open", off: model.decryptObstacle(nil)) { model.decrypt(locked) }) }
    lines.append(PanelLine("Export", "", "square.and.arrow.up") { actions.ask(model.exportQuestion(version, actions)) })
    lines.append(PanelLine("Delete", "", "trash", off: model.canDelete(version.entries) ? nil : "Wait until its job is done", final: true, apart: true) { actions.ask(model.question(deleting: version)) })
    return lines
}
/// What can be done with a save while something is done with it, or while it waits for that.
@MainActor func workLines(_ model: Model, _ entry: SaveEntry, _ work: EntryWork, _ actions: PadActions) -> [PanelLine] {
    var lines: [PanelLine] = []
    if work.running { lines.append(PanelLine("Show Progress", "", "list.bullet.rectangle") { actions.showWork() }) } else {
        lines.append(PanelLine(model.restingWork?.interrupted == true ? "Resume" : "Start", "", "play", off: model.signedIn ? nil : "Sign in to GarlicSaves first") { model.resume() })
    }
    if let job = model.waitingJob(of: entry) { lines.append(PanelLine("Cancel", "", "xmark", off: model.canTakeOut(job) ? nil : "Something else was made from it") { model.drop(job.id) }) }
    return lines
}
/// What can be done with one save. A tap on it opens the editor, so that is not in here.
/// - Parameter files: opens its files. Nil where they are on the page already.
@MainActor func saveLines(_ model: Model, _ entry: SaveEntry, _ version: GameVersion?, _ actions: PadActions, files: (() -> Void)?) -> [PanelLine] {
    var lines: [PanelLine] = []
    if let copy = entry.editable?.id {
        if let files { lines.append(PanelLine("Files", "", "folder") { files() }) } else { lines.append(PanelLine("Show in Files", "", "folder") { model.showInFiles([copy]) }) }
    } else if entry.step == .decrypt {
        lines.append(PanelLine("Decrypt", "", "lock.open", off: model.decryptObstacle(entry)) { if let id = entry.original?.id { model.decrypt([id]) } })
    }
    if let version { lines.append(PanelLine("Upload to PS5", "", "arrow.up.to.line") { actions.send(model.sending(entry, version)) }) }
    if entry.editable != nil { lines.append(PanelLine("Restore", "", "clock.arrow.circlepath", off: model.canRestore(entry) ? nil : "No edits and no backups") { actions.backups(entry.gameID, entry.id) }) }
    // Above its files there is a button for that.
    if files != nil || entry.editable == nil { lines.append(PanelLine("Export", "", "square.and.arrow.up") { actions.ask(model.exportQuestion(entry, actions)) }) }
    if files == nil || entry.editable == nil { lines.append(PanelLine("Details", "", "info.circle") { actions.details(entry) }) }
    lines.append(PanelLine("Delete", "", "trash", off: model.canDelete([entry]) ? nil : "Wait until its job is done", final: true, apart: true) { actions.ask(model.question(deleting: entry)) })
    return lines
}
@MainActor extension Model {
    /// The upload of one save. Only its edits go. The others of its date go as the PS5 made them.
    func sending(_ entry: SaveEntry, _ version: GameVersion) -> SendChoice {
        var choice = SendChoice(version)
        choice.ticked[version.game] = [entry.id]
        if let game = gameEntries().first(where: { $0.id == version.game }) { choice.back[version.game] = left(game, version, [entry.id]) }
        return choice
    }
    /// The kinds of files a save can be exported as.
    func exportQuestion(_ entry: SaveEntry, _ actions: PadActions) -> AppQuestion { exportQuestion(entry) { actions.exportEncrypted($0) } }
    /// - Parameter encrypted: exports the encrypted save, and makes it first when there is none.
    func exportQuestion(_ entry: SaveEntry, encrypted: @escaping @MainActor (SaveEntry) -> Void) -> AppQuestion {
        var answers: [AppQuestion.Answer] = []
        if entry.original != nil { answers.append(.init(title: "Original from PS5", detail: "Encrypted, as your PS5 made it") { [weak self] in self?.export(entry, .original) }) }
        if entry.editable != nil { answers.append(.init(title: "Decrypted Files", detail: "With your edits, to open them on a computer") { [weak self] in self?.export(entry, .decrypted) }) }
        if entry.result != nil || entry.editable != nil { answers.append(.init(title: "Encrypted Save", detail: "With your edits, for a PS5") { encrypted(entry) }) }
        return AppQuestion(title: "Export \(entry.title)", answers: answers)
    }
    /// The same for all saves of a date.
    func exportQuestion(_ version: GameVersion, _ actions: PadActions) -> AppQuestion {
        if version.entries.count == 1 { return exportQuestion(version.entries[0], actions) }
        let originals = Set(version.entries.compactMap { $0.original?.id }), open = version.entries.compactMap { $0.editable?.id }, made = version.entries.filter { $0.step != .encrypt }.compactMap { $0.result?.id }
        let name = GameTitles.name(version.game), all = version.entries.count
        func count(_ number: Int) -> String { number == all ? "All \(all) saves" : number == 1 ? "1 of \(all) saves" : "\(number) of \(all) saves" }
        var answers: [AppQuestion.Answer] = []
        if !originals.isEmpty { answers.append(.init(title: "Originals from PS5", detail: count(originals.count) + ", encrypted, as your PS5 made them") { [weak self] in self?.exportOriginals(originals, name: name) }) }
        if !open.isEmpty { answers.append(.init(title: "Decrypted Files", detail: count(open.count) + ", with your edits, to open them on a computer") { [weak self] in self?.exportDecrypted(open, name: name) }) }
        if !made.isEmpty { answers.append(.init(title: "Encrypted Saves", detail: count(made.count) + ", ready for a PS5") { [weak self] in self?.exportResults(made, name: name) }) }
        return AppQuestion(title: "Export the Saves from \(when(version.date, inside: true))", answers: answers)
    }
}
