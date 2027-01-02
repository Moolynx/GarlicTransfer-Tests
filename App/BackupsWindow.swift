import SwiftUI
import GarlicCore

/// One line of a list with a button, which is as wide as the others. Rows without more have room where its dots are.
struct ActionRow<Button: View, More: View>: View {
    let title: String
    let detail: String
    let look: PadLook
    var first = false
    @ViewBuilder let button: () -> Button
    @ViewBuilder let more: () -> More

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            button()
            more().frame(width: 44)
        }.padding(.vertical, 8).frame(minHeight: 64).overlay(alignment: .top) { if !first { Rectangle().fill(look.line).frame(height: 1) } }
    }
}
/// The card around such lines, with its heading.
struct ActionCard<Content: View>: View {
    let title: String
    let look: PadLook
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 20).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }.padding(.leading, 20).padding(.trailing, 8).background(RoundedRectangle(cornerRadius: Corner.card).fill(look.soft.opacity(0.6)))
        }.accessibilityElement(children: .contain)
    }
}

/// Backups of a whole game: what is here now, and everything somebody can go back to. Every line
/// says what comes back.
struct BackupsWindow: View {
    @ObservedObject var model: Model
    @ObservedObject var library: SaveLibraryStore
    @ObservedObject var cloud: CloudStore
    let game: String
    /// Opened for this save, so only it is ticked when something comes back.
    var only: UUID?
    let look: PadLook
    let showCloud: () -> Void
    let close: () -> Void
    @Environment(\.ask) private var ask
    /// Backed up since the window opened.
    @State private var kept = Set<String>()
    @State private var trouble: String?
    /// The backups on GarlicSaves are shown.
    @State private var away = false
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 128
    private func blocked(_ version: GameVersion) -> Bool { model.isLocked(version.entries) }

    // MARK: Words

    /// "Today" starts with a small letter in the middle of a sentence.
    private func inside(_ date: Date) -> String {
        let text = model.moment(date), calendar = Calendar.current
        return calendar.isDateInToday(date) || calendar.isDateInYesterday(date) ? text.prefix(1).lowercased() + text.dropFirst() : text
    }
    private func edited(_ version: GameVersion) -> Int { version.entries.filter { $0.edited != nil }.count }
    /// "5 saves, your edits in 2 of them"
    static func words(_ count: Int, edited: Int) -> String {
        let saves = count == 1 ? "1 save" : "\(count) saves"
        return saves + (edited == 0 ? ", no edits" : count == 1 ? ", with your edits" : edited == count ? ", your edits in all of them" : ", your edits in \(edited) of them")
    }
    private func words(_ backup: GameBackup) -> String {
        let reason: String
        switch backup.reason {
        case .upload: reason = "Made before an upload"
        case .person: reason = "Made by you"
        case .restore: reason = "Made before a restore"
        }
        return reason + (backup.saves.count == 1 ? ", your edits in 1 save" : ", your edits in \(backup.saves.count) saves")
    }
    private func fromPS5(_ version: GameVersion) -> Bool { version.source == .console && !version.cloud }
    private func original(_ version: GameVersion) -> String { version.source == .console ? "Original from PS5" : "Original" }

    // MARK: The lists

    private func button(_ title: LocalizedStringKey, _ style: PillButton.Style = .soft, off: Bool, _ action: @escaping () -> Void) -> some View {
        PillButton(title: title, look: look, style: style, height: ButtonHeight.row, wide: true, action: action).frame(width: width).disabled(off)
    }
    private func now(_ version: GameVersion, alone: Bool, first: Bool) -> some View {
        let edited = edited(version), done = kept.contains(version.id)
        return ActionRow(title: alone ? "Your Saves" : model.setName(version), detail: Self.words(version.entries.count, edited: edited), look: look, first: first) {
            button(done ? "Backed Up" : "Back Up", .filled, off: done || edited == 0) {
                trouble = nil
                model.backUpNow(version) { problem in
                    trouble = problem
                    if problem == nil { kept.insert(version.id) }
                }
            }
        } more: { Color.clear.frame(height: 1) }
    }
    private func back(_ version: GameVersion, alone: Bool) -> some View {
        let backups = model.backups(of: version)
        return ActionCard(title: alone ? "Go Back To" : "Go Back To, " + model.setName(version), look: look) {
            ForEach(Array(backups.enumerated()), id: \.element.id) { index, backup in
                ActionRow(title: model.moment(backup.date), detail: words(backup), look: look, first: index == 0) { button("Restore", off: blocked(version)) { put(backup, version) } } more: {
                    PanelButton(look: look, inside: true, lines: {
                        [PanelLine("Show in Files", "", "folder") { model.show(backup) },
                         PanelLine("Delete", "", "trash", final: true, apart: true) {
                             ask(AppQuestion(title: "Delete This Backup?", message: model.moment(backup.date) + ".", answers: [.init(title: "Delete", detail: "This backup is deleted permanently. Your saves stay unchanged.", final: true) { model.delete([backup]) { trouble = $0 } }]))
                         }]
                    }) { _ in DotsLabel() }.accessibilityLabel(Text("More"))
                }
            }
            ActionRow(title: original(version), detail: alone ? "Before any edits, as \(version.entries.count == 1 ? "it" : "they") came \(inside(version.date))" : "Before any edits", look: look, first: backups.isEmpty) {
                button("Restore", off: edited(version) == 0 || blocked(version)) { put(nil, version) }
            } more: { Color.clear.frame(height: 1) }
        }
    }
    /// Saves with nothing to keep and nothing to go back to only get a line.
    private func rest(_ versions: [GameVersion], all: Bool) -> String {
        if all { return versions.flatMap(\.entries).count == 1 ? "This save has no edits, so there is nothing to back up." : "These saves have no edits, so there is nothing to back up." }
        let dates = versions.count == 1 ? "from \(inside(versions[0].date))" : versions.count == 2 ? "from \(inside(versions[0].date)) and \(inside(versions[1].date))" : "of \(versions.count) other dates"
        return versions.flatMap(\.entries).count == 1 ? "The save \(dates) has no edits, so there is nothing to back up." : "The saves \(dates) have no edits, so there is nothing to back up."
    }
    private var versions: [GameVersion] {
        let all = model.gameEntries().first { $0.id == game }?.versions ?? []
        guard let only else { return all }
        return all.filter { $0.entries.contains { $0.id == only } }
    }

    private func tab(_ title: LocalizedStringKey, _ on: Bool, _ value: Bool) -> some View {
        Button { away = value } label: {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(on ? Color.primary : Color.secondary).frame(maxWidth: .infinity, minHeight: 38).background(Capsule().fill(on ? look.soft : Color.clear)).contentShape(Capsule())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var tabs: some View {
        HStack(spacing: 0) { tab("On This \(Here.device)", !away, false); tab("In the Cloud", away, true) }.padding(4).background(Capsule().fill(look.soft.opacity(0.6)))
    }

    // MARK: The question

    /// How a save will be after that.
    private func choice(_ entry: SaveEntry, _ backup: GameBackup?, _ version: GameVersion) -> AppQuestion.Choice {
        let id = entry.id.uuidString
        guard let save = backup?.saves.first(where: { $0.id == entry.id }) else {
            return .init(id: id, title: entry.title, detail: fromPS5(version) ? "As it came from your PS5" : "As it came, without your edits")
        }
        return .init(id: id, title: entry.title, detail: "With your edits in " + Self.files(save.edited ?? [], of: save.files), gold: true)
    }
    /// "exit.whs and save141.whs", or how many there are.
    static func files(_ names: [String], of count: Int) -> String {
        switch names.count {
        case 1: return names[0]
        case 2: return names[0] + " and " + names[1]
        case 3: return names[0] + ", " + names[1] + " and " + names[2]
        default: return names.count < 3 ? (count == 1 ? "1 file" : "\(count) files") : names[0] + ", " + names[1] + " and \(names.count - 2) more"
        }
    }
    /// Everything comes back, or only what has a tick. The window goes when it is done. If something went wrong, it says what.
    private func put(_ backup: GameBackup?, _ version: GameVersion) {
        let entries = version.entries, all = Set(entries.map(\.id))
        let words = [entries.count > 1 ? "Saves without a tick stay as they are now." : "", edited(version) > 0 ? "Your current saves are backed up first." : ""].filter { !$0.isEmpty }
        ask(AppQuestion(title: backup.map { "Go Back to \(model.moment($0.date))?" } ?? "Go Back to the \(original(version))?", message: words.joined(separator: " "),
                        ticks: .init(list: entries.map { choice($0, backup, version) }, on: Set((only.map { [$0] } ?? all).map(\.uuidString)), button: { $0 == 1 ? "Restore 1 Save" : "Restore \($0) Saves" }) { on in
            trouble = nil
            model.restore(backup, to: version, all.filter { on.contains($0.uuidString) }) { problem in if let problem { trouble = problem } else { close() } }
        }))
    }

    var body: some View {
        let versions = versions, shown = versions.filter { edited($0) > 0 || !model.backups(of: $0).isEmpty }, others = versions.filter { version in !shown.contains { $0.id == version.id } }, alone = shown.count == 1
        VStack(spacing: 0) {
            WindowTitle(title: "Backup / Restore", close: close) { if model.filing > 0 { ProgressView().controlSize(.small).padding(.trailing, 10) } }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: GameTitles.name(game)).font(.body.weight(.medium))
                        Text(away ? "A copy of the whole game on GarlicSaves. It stays available if this \(Here.device) is lost or the app is deleted." : "Go back to an earlier moment of this game. Your PS5 only changes when you upload.")
                            .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if cloud.allowed { tabs }
                    if away { CloudTab(model: model, cloud: cloud, game: game, look: look, showJob: showCloud) } else {
                        if let trouble { WindowNote(text: Text(verbatim: trouble), look: look) }
                        if !shown.isEmpty {
                            ActionCard(title: "Now", look: look) { ForEach(Array(shown.enumerated()), id: \.element.id) { index, version in now(version, alone: alone, first: index == 0) } }
                            ForEach(shown) { back($0, alone: alone) }
                        }
                        if versions.isEmpty { Text("This game has no saves here any more.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 160) }
                        else if !others.isEmpty { Text(verbatim: rest(others, all: shown.isEmpty)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20) }
                    }
                }.padding(.horizontal, 26).padding(.top, 8).padding(.bottom, 26)
            }
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize())
        .task { await model.lookForBackups() }
    }
}
extension Model {
    /// "From Your PS5 Today at 7:04 am": tells saves apart that came here at different times.
    func setName(_ version: GameVersion) -> String {
        let from: String
        if isForeign(version) { from = "From Another Account" } else if version.cloud { from = "From the Cloud" } else {
            switch version.source {
            case .console: from = "From Your PS5"
            case .files, .encrypted: from = "From Files"
            case .community: from = "From Community"
            case .region: from = "For Another Region"
            case .account: from = "For Another Account"
            }
        }
        return from + " " + moment(version.date)
    }
}
