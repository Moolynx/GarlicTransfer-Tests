import SwiftUI
import GarlicCore

extension CloudBackup {
    /// "With your edits, 4 saves"
    @MainActor var words: String { CloudStore.words(content, saves) }
}
extension CloudStore {
    /// "760 MB of 2.0 GB, 3.4 MB/s, about 6 minutes left"
    func figures(_ size: (Int64) -> String) -> String {
        guard let job else { return "" }
        switch job.phase {
        case .preparing: return "Preparing"
        case .moving: return line.done > 0 ? TransferWords.line(line.done, job.total, speed: line.speed, left: line.left, size) : "0 of " + size(job.total)
        case .checking: return "Checking the backup"
        case .done: return size(job.total)
        case .failed: return job.trouble ?? ""
        }
    }
    var fraction: Double {
        guard let job, job.total > 0, job.phase != .preparing else { return 0 }
        return job.phase == .moving ? min(1, Double(line.done) / Double(job.total)) : 1
    }
}
extension Model {
    /// Asked before a backup leaves GarlicSaves.
    func question(deleting backup: CloudBackup) -> AppQuestion {
        let saves = backup.saves.map { $0 == 1 ? ", 1 save" : ", \($0) saves" } ?? ""
        return AppQuestion(title: "Delete This Cloud Backup?", message: moment(backup.date) + saves + ", " + size(backup.bytes) + ".", answers: [
            .init(title: "Delete", detail: "This backup is deleted permanently. Your saves on this \(Here.device) stay.", final: true) { [weak self] in self?.cloud.delete(backup) }])
    }
    /// With Wi-Fi it begins at once.
    func bring(_ backup: CloudBackup, ask: AskAction, then: @escaping () -> Void) {
        let start = { [weak self] (mobile: Bool) in self?.cloud.bring(backup, mobile: mobile); then() }
        Task {
            guard await MobileData.isUsed() else { return start(false) }
            ask(AppQuestion(title: "Import Over Mobile Data?", message: "You are not on Wi-Fi. This downloads \(size(backup.bytes)) over mobile data.", answers: [.init(title: "Import") { start(true) }]))
        }
    }
    /// Asks what goes along, when there is a choice.
    func backUp(_ game: GameEntries, _ version: GameVersion, ask: AskAction, then: @escaping () -> Void) {
        let edited = isEdited(game, version), originals = originals(version), set = sendSet(game, version, back: [])
        func count(_ saves: Int) -> String { saves == 1 ? "1 save" : "\(saves) saves" }
        let plain = originals.reduce(Int64(0)) { $0 + Int64(clamping: $1.size) }, changed = set.parts.filter { $0.state != .untouched }.count
        Task {
            let mobile = await MobileData.isUsed(), most = max(plain, edited ? set.bytes : 0)
            let start = { [weak self] (edits: Bool) in self?.cloud.backUp(game.id, version.id, edits: edits, mobile: mobile); then() }
            let note = mobile ? "You are not on Wi-Fi. This sends \(size(most)) over mobile data." : "\(game.name), \(inside(moment(version.date), version.date))."
            var answers: [AppQuestion.Answer] = []
            if !originals.isEmpty { answers.append(.init(title: "Original from PS5", detail: "\(count(originals.count)), \(size(plain))\(edited ? ", without your edits" : "").") { start(false) }) }
            if edited || originals.isEmpty {
                let others = set.parts.count > changed ? " \(changed) edited, the others are included unchanged." : ""
                answers.append(.init(title: "With Your Edits", detail: "\(count(set.parts.count)), \(size(set.bytes)).\(others)") { start(true) })
            }
            // Nothing to choose from, so the button only says what it does.
            if answers.count == 1 { let one = answers[0]; answers = [.init(title: "Back Up", detail: one.detail, action: one.action)] }
            ask(AppQuestion(title: "Back Up to Cloud?", message: note, answers: answers))
        }
    }
    /// "Today" starts with a small letter in the middle of a sentence.
    func inside(_ text: String, _ date: Date) -> String {
        let calendar = Calendar.current
        return calendar.isDateInToday(date) || calendar.isDateInYesterday(date) ? text.prefix(1).lowercased() + text.dropFirst() : text
    }
}

/// All backups of this account, by game. It works without a single save on this device.
struct CloudImportWindow: View {
    @ObservedObject var model: Model
    @ObservedObject var cloud: CloudStore
    let look: PadLook
    let showJob: () -> Void
    let close: () -> Void
    @Environment(\.ask) private var ask
    @State private var search = ""
    @FocusState private var searching: Bool
    /// The game that is open. Nil before anybody tapped one, empty when all are closed.
    @State private var open: String?
    @State private var picked: String?

    private struct Game: Identifiable {
        let id: String
        let name: String
        let backups: [CloudBackup]
        var bytes: Int64 { backups.reduce(0) { $0 + $1.bytes } }
    }
    private var games: [Game] {
        let words = search.trimmingCharacters(in: .whitespaces)
        return Dictionary(grouping: cloud.backups ?? [], by: \.game).map { Game(id: $0.key, name: GameTitles.name($0.key), backups: $0.value) }
            .filter { words.isEmpty || $0.name.localizedStandardContains(words) || $0.id.localizedStandardContains(words) }
            // The game with the newest backup is first.
            .sorted { ($0.backups[0].date, $1.id) > ($1.backups[0].date, $0.id) }
    }
    private var line: some View { Rectangle().fill(look.line).frame(height: 1) }

    private func row(_ backup: CloudBackup, _ on: Bool) -> some View {
        Button { picked = backup.id } label: {
            HStack(spacing: 14) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 21)).foregroundStyle(on ? look.accent : Color.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: model.moment(backup.date)).font(.subheadline)
                    Text(verbatim: backup.words).font(.footnote).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer(minLength: 0)
                Text(verbatim: model.size(backup.bytes)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }.padding(.horizontal, 12).frame(minHeight: 58).background(RoundedRectangle(cornerRadius: Corner.row).fill(on ? look.soft : Color.clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func tile(_ game: Game, _ shown: Bool, _ chosen: String?) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(Motion.glide) {
                    open = shown ? "" : game.id
                    picked = shown ? nil : game.backups[0].id
                }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(shown ? 90 : 0)).frame(width: 14).accessibilityHidden(true)
                    CoverPicture(titleID: game.id, accent: look.accent, enabled: look.covers, width: 36, height: 45, picture: model.library.pictures[game.id])
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: game.name).font(.callout.weight(.medium))
                        Text(game.backups.count == 1 ? "1 backup" : "\(game.backups.count) backups").font(.footnote).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                    Text(verbatim: model.size(game.bytes)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }.padding(.trailing, 12).frame(minHeight: 66).contentShape(Rectangle())
            }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityValue(Text(shown ? "Open" : "Closed"))
            if shown {
                VStack(spacing: 0) { ForEach(game.backups) { row($0, $0.id == chosen) } }
                    .padding(.leading, 8).overlay(alignment: .leading) { Color.primary.opacity(0.16).frame(width: 1) }.padding(.leading, 46).padding(.bottom, 10)
            }
        }.overlay(alignment: .top) { line }
    }
    @ViewBuilder private func list(_ games: [Game], _ shown: String?, _ chosen: String?) -> some View {
        if let problem = cloud.problem {
            VStack(alignment: .leading, spacing: 12) {
                WindowNote(text: Text(verbatim: problem), look: look)
                PillButton(title: "Try Again", look: look) { cloud.refresh() }.fixedSize()
            }.padding(.bottom, 14)
        }
        if cloud.backups == nil, cloud.loading { ProgressView().frame(maxWidth: .infinity, minHeight: 200) }
        else if games.isEmpty, cloud.problem == nil {
            Text(search.isEmpty ? "No backups yet. To create one, open a game and choose Backup / Restore." : "No backups match your search.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 200)
        }
        ForEach(games) { tile($0, $0.id == shown, chosen) }
    }

    var body: some View {
        let games = games, shown = open ?? games.first?.id, all = cloud.backups ?? []
        // The newest one is picked from the start.
        let chosen = picked ?? (open == nil ? games.first?.backups.first?.id : nil), backup = games.first { $0.id == shown }?.backups.first { $0.id == chosen }
        VStack(spacing: 0) {
            WindowTitle(title: "Import from Cloud", close: close) { if cloud.loading, cloud.backups != nil { ProgressView().controlSize(.small).padding(.trailing, 10) } }
            SearchField(text: $search, focus: $searching, look: look, hint: "Search", height: 44).padding(.horizontal, 26).padding(.bottom, 14)
            ScrollView { VStack(alignment: .leading, spacing: 0) { list(games, shown, chosen) }.padding(.horizontal, 26) }.scrollBounceBehavior(.basedOnSize)
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: (all.isEmpty ? "" : (all.count == 1 ? "1 backup" : "\(all.count) backups") + ", " + model.size(all.reduce(Int64(0)) { $0 + $1.bytes }) + ". ") + (cloud.isBusy ? "Another cloud backup is running." : "Nothing on this \(Here.device) is replaced."))
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let backup {
                    HStack(spacing: 12) {
                        Button { ask(model.question(deleting: backup)) } label: {
                            Text("Delete").font(.subheadline.weight(.semibold)).foregroundStyle(Tone.red).frame(maxWidth: .infinity, minHeight: ButtonHeight.main).background(Capsule().fill(look.soft)).contentShape(Capsule())
                        }.buttonStyle(.plain).hoverEffect(.highlight)
                        PillButton(title: "Import", look: look, style: .filled, height: ButtonHeight.main, wide: true) { model.bring(backup, ask: ask, then: showJob) }.disabled(cloud.isBusy)
                    }
                }
            }.padding(.horizontal, 26).padding(.top, 14).padding(.bottom, 22).frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .top) { line.padding(.horizontal, 26) }
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize())
        .onChange(of: search) { _, _ in (open, picked) = (nil, nil) }
        .onAppear { cloud.refresh() }
    }
}

/// How far a backup is, on its way to the cloud or back.
struct CloudJobWindow: View {
    @ObservedObject var model: Model
    @ObservedObject var cloud: CloudStore
    @ObservedObject var work: WorkProgressStore
    let look: PadLook
    let openGame: (String) -> Void
    let close: () -> Void

    private var line: some View { Rectangle().fill(look.line).frame(height: 1) }
    private func title(_ job: CloudJob) -> LocalizedStringKey {
        let out = job.kind == .backUp
        switch job.phase {
        case .done: return out ? "Backed Up to Cloud" : "Imported from Cloud"
        case .failed: return out ? "The Backup Stopped" : "The Import Stopped"
        default: return out ? "Backing Up to Cloud" : "Importing from Cloud"
        }
    }
    private func head(_ job: CloudJob) -> some View {
        HStack(spacing: 14) {
            CoverPicture(titleID: job.game, accent: look.accent, enabled: look.covers, width: 36, height: 45, picture: model.library.pictures[job.game])
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: GameTitles.name(job.game)).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(verbatim: job.about + ", " + model.size(job.total)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 10).overlay(alignment: .top) { line }.accessibilityElement(children: .combine)
    }
    private func steps(_ job: CloudJob) -> some View {
        let names = job.kind == .backUp ? ["Preparing", "Uploading to GarlicSaves", "Checking the backup"] : ["Preparing", "Downloading from GarlicSaves", "Checking the download"]
        let now: Int
        switch job.phase {
        case .preparing, .failed: now = 0
        case .moving: now = 1
        case .checking: now = 2
        case .done: now = 3
        }
        return ForEach(Array(names.enumerated()), id: \.offset) { place, name in
            JobRow(title: name, end: place == 1 && now == 1 ? "\(Int((cloud.fraction * 100).rounded(.down)))%" : "", state: place < now ? .done : place == now ? .now : .next, look: look)
        }
    }
    /// Edits are encrypted first. That has figures of its own.
    private var figures: String {
        if cloud.job?.phase == .preparing, cloud.encrypting, let display = work.display { return "Encrypting, " + display.brief.prefix(1).lowercased() + display.brief.dropFirst() }
        return cloud.figures { model.size($0) }
    }
    private func notes(_ job: CloudJob) -> [LocalizedStringKey] {
        let out = job.kind == .backUp
        let away: LocalizedStringKey = job.phase == .preparing ? (out ? "Keep the app open until the upload starts." : "Keep the app open until the download starts.")
            : cloud.alone ? (out ? "Keep the app open until the upload is done." : "Keep the app open until the download is done.")
            : out ? "You can use other apps or lock the \(Here.device). The upload continues. It only stops if you close GarlicTransfer in the app switcher, and resumes when you open it again."
            : "You can use other apps or lock the \(Here.device). The download continues. It only stops if you close GarlicTransfer in the app switcher, and resumes when you open it again."
        return [away, out ? "Stop deletes the unfinished backup from the cloud. Your saves stay unchanged." : "Stop deletes what was downloaded so far. The backup stays in the cloud."]
    }
    @ViewBuilder private func content(_ job: CloudJob) -> some View {
        if job.phase == .failed { WindowNote(text: Text(verbatim: job.trouble ?? ""), look: look).padding(.bottom, 16) } else if job.phase != .done {
            VStack(alignment: .leading, spacing: 10) {
                ProgressView(value: cloud.fraction).tint(look.accent)
                Text(verbatim: figures).font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }.padding(.top, 4).padding(.bottom, 16)
        }
        head(job)
        if job.phase != .failed { steps(job); line }
        if !job.isOver {
            ForEach(Array(notes(job).enumerated()), id: \.offset) { _, note in Text(note).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
        } else if job.phase == .done {
            Text(job.kind == .backUp ? "It stays available if this \(Here.device) is lost or the app is deleted." : "It is a version of its own. Nothing on this \(Here.device) was replaced.").font(.footnote).foregroundStyle(.secondary).padding(.top, 14)
        }
    }
    @ViewBuilder private func buttons(_ job: CloudJob) -> some View {
        HStack(spacing: 12) {
            switch job.phase {
            case .done:
                if job.kind == .bring {
                    PillButton(title: "Close", look: look, height: ButtonHeight.main, wide: true) { close(); cloud.dismiss() }
                    PillButton(title: "Show the Game", look: look, style: .filled, height: ButtonHeight.main, wide: true) { close(); cloud.dismiss(); openGame(job.game) }
                } else { PillButton(title: "Done", look: look, style: .filled, height: ButtonHeight.main, wide: true) { close(); cloud.dismiss() } }
            case .failed:
                PillButton(title: "Close", look: look, height: ButtonHeight.main, wide: true) { close(); cloud.dismiss() }
                PillButton(title: "Try Again", look: look, style: .filled, height: ButtonHeight.main, wide: true) { cloud.again() }.disabled(!model.signedIn)
            default:
                RedButton(title: "Stop", height: ButtonHeight.main, wide: true) { cloud.stop(); close() }
                PillButton(title: "Hide", look: look, height: ButtonHeight.main, wide: true, action: close)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let job = cloud.job {
                WindowTitle(title: title(job), close: close) { EmptyView() }
                ScrollView { VStack(alignment: .leading, spacing: 0) { content(job) }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).padding(.bottom, 12) }.scrollBounceBehavior(.basedOnSize)
                buttons(job).padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
            } else {
                WindowTitle(title: "Nothing Is Running", close: close) { EmptyView() }
                Spacer(minLength: 0)
            }
        }.background(look.raised.ignoresSafeArea()).modifier(WindowSize())
    }
}

/// "In the Cloud" in the window with the backups of a game.
struct CloudTab: View {
    @ObservedObject var model: Model
    @ObservedObject var cloud: CloudStore
    let game: String
    let look: PadLook
    let showJob: () -> Void
    @Environment(\.ask) private var ask

    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 164

    private func here(_ entries: GameEntries, _ version: GameVersion, _ first: Bool) -> some View {
        let edited = version.entries.filter { $0.edited != nil }.count, there = cloud.has(version, edits: model.isEdited(entries, version))
        return ActionRow(title: model.setName(version), detail: BackupsWindow.words(version.entries.count, edited: edited) + ", " + model.size(version.bytes), look: look, first: first) {
            PillButton(title: there ? "Backed Up" : "Back Up to Cloud", look: look, style: first ? .filled : .soft, height: ButtonHeight.row, wide: true) { model.backUp(entries, version, ask: ask, then: showJob) }
                .frame(width: width).disabled(there || cloud.isBusy)
        } more: { Color.clear.frame(height: 1) }
    }
    private func there(_ backup: CloudBackup, _ first: Bool) -> some View {
        ActionRow(title: model.moment(backup.date), detail: backup.words + ", " + model.size(backup.bytes), look: look, first: first) {
            PillButton(title: "Import", look: look, height: ButtonHeight.row, wide: true) { model.bring(backup, ask: ask, then: showJob) }.frame(width: width).disabled(cloud.isBusy)
        } more: {
            PanelButton(look: look, inside: true, lines: { [PanelLine("Delete", "", "trash", final: true) { ask(model.question(deleting: backup)) }] }) { _ in DotsLabel() }.accessibilityLabel(Text("More"))
        }
    }

    var body: some View {
        let entries = model.gameEntries().first { $0.id == game }, backups = cloud.backups?.filter { $0.game == game } ?? []
        VStack(alignment: .leading, spacing: 18) {
            if cloud.isBusy { WindowNote(text: Text("Another cloud backup is running. The next one can start after it."), look: look) }
            if let entries, !entries.versions.isEmpty {
                ActionCard(title: "Now", look: look) { ForEach(Array(entries.versions.enumerated()), id: \.element.id) { index, version in here(entries, version, index == 0) } }
            }
            if let problem = cloud.problem {
                WindowNote(text: Text(verbatim: problem), look: look)
                PillButton(title: "Try Again", look: look) { cloud.refresh() }.fixedSize()
            } else {
                ActionCard(title: "Backups in the Cloud", look: look) {
                    ForEach(Array(backups.enumerated()), id: \.element.id) { index, backup in there(backup, index == 0) }
                    if backups.isEmpty {
                        if cloud.loading { ProgressView().frame(maxWidth: .infinity, minHeight: 64) } else { Text("There is no backup of this game yet.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading) }
                    }
                }
                if !backups.isEmpty { Text("Import adds a backup to your saves as a version of its own. It replaces nothing on this \(Here.device).").font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20) }
            }
        }.onAppear { cloud.refresh() }
    }
}
