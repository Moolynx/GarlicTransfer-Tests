import SwiftUI
import GarlicCore

// The windows for everything the PS5 and this iPad do together. Closing one only
// hides it: the work goes on, and the line at the bottom brings it back.

/// Red, for Stop and Disconnect.
struct RedButton: View {
    let title: LocalizedStringKey
    var height: CGFloat = ButtonHeight.normal
    var sides: CGFloat = 26
    var wide = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(Color.white.opacity(enabled ? 1 : 0.6))
                .padding(.horizontal, sides).frame(maxWidth: wide ? .infinity : nil, minHeight: height)
                .background(Capsule().fill(Tone.redButton.opacity(enabled ? 1 : 0.4))).contentShape(Capsule())
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
}

/// Stop on the left, Hide on the right, below every page of a running transfer.
struct TransferFooter: View {
    @ObservedObject var model: Model
    let look: PadLook
    let hide: () -> Void
    @Environment(\.ask) private var ask

    var body: some View {
        HStack(spacing: 12) {
            RedButton(title: "Stop", height: ButtonHeight.main, wide: true) {
                ask(model.stopTransferQuestion)
            }.disabled(model.transferStopped)
            PillButton(title: "Hide", look: look, style: .soft, height: ButtonHeight.main, wide: true, action: hide)
        }
        .padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
    }
}

/// The line that opens the details, with the ways to hand on the log while they are open.
struct DetailsHead: View {
    @Binding var open: Bool
    let report: () -> String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 20) {
            Button { withAnimation(Motion.glide) { open.toggle() } } label: {
                HStack {
                    Text("Details").font(.subheadline)
                    Spacer(minLength: 8)
                }.foregroundStyle(.secondary).frame(minHeight: 48).contentShape(Rectangle())
            }.accessibilityValue(Text(LocalizedStringKey(open ? "Open" : "Closed")))
            if open {
                Group {
                    Button(copied ? "Copied" : "Copy Log") {
                        UIPasteboard.general.string = report()
                        copied = true
                        Task { try? await Task.sleep(nanoseconds: 2_000_000_000); copied = false }
                    }
                    ShareLink(item: report()) { Text("Share Log") }
                }.font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1).fixedSize().frame(minHeight: 48)
            }
            Button { withAnimation(Motion.glide) { open.toggle() } } label: {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: 20, height: 48).contentShape(Rectangle())
            }.accessibilityHidden(true)
        }.buttonStyle(.plain)
    }
}

/// How far something is: done, going on, still to come, or stopped by something.
struct StepSign: View {
    enum State { case done, now, next, trouble }
    let state: State
    let look: PadLook
    var body: some View {
        switch state {
        case .done: Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Tone.green)
        case .now: Circle().fill(look.accent).frame(width: 8, height: 8)
        case .next: Circle().fill(Color.secondary.opacity(0.4)).frame(width: 8, height: 8)
        case .trouble: Image(systemName: "exclamationmark.triangle").font(.system(size: 13, weight: .medium)).foregroundStyle(Tone.orange)
        }
    }
}

/// One line under Details: what happened, more about it, and how long it took.
struct DetailRow: View {
    let title: String
    let facts: [String]
    let time: String
    let state: StepSign.State
    let look: PadLook

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            StepMark { StepSign(state: state, look: look) }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.subheadline.weight(state == .now ? .medium : .regular))
                ForEach(Array(facts.enumerated()), id: \.offset) { _, words in
                    Text(verbatim: words).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(verbatim: time).font(.footnote).foregroundStyle(.secondary)
        }.monospacedDigit().padding(.vertical, 9).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }.accessibilityElement(children: .combine)
    }
}

/// What happened with the PS5 so far, in plain words. The technical lines are in the log.
struct TransferDetails: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook
    @State private var open = false

    private func row(_ event: TransferStory.Event, _ now: Date) -> some View {
        DetailRow(title: model.shown(event.title, privacy: privacyMode), facts: event.fact.isEmpty ? [] : [model.shown(event.fact, privacy: privacyMode)], time: WorkClock.text(event.seconds(now)),
                  state: event.state == .done ? .done : event.state == .now ? .now : .trouble, look: look)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DetailsHead(open: $open) { model.transferReport }
            if open {
                let story = model.transferStory
                if story.events.isEmpty { Text("Nothing has happened yet.").font(.footnote).foregroundStyle(.secondary).padding(.bottom, 12) }
                // Only what goes on needs the clock.
                ForEach(story.events) { event in
                    if event.state == .now { TimelineView(.periodic(from: event.began, by: 1)) { clock in row(event, clock.date) } } else { row(event, event.began) }
                }
                Rectangle().fill(look.line).frame(height: 1).padding(.bottom, 8)
            }
        }
    }
}
extension Model {
    var transferStory: TransferStory {
        TransferStory(transferLines.map { ($0.date, $0.words, $0.problem == true) }, running: transferring) { GameTitles.name($0) }
    }
}

/// One line of a list of steps: done, going on, or still to come.
struct TransferStep: View {
    typealias State = StepSign.State
    let title: LocalizedStringKey
    var detail: Text?
    let state: State
    let look: PadLook

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            StepMark { StepSign(state: state, look: look) }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(state == .now ? .medium : .regular)).foregroundStyle(state == .next ? Color.secondary : Color.primary)
                if let detail, state == .now { detail.font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9).frame(minHeight: 48).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}

/// The thin line and the numbers of a running transfer.
struct CounterMeter: View {
    @ObservedObject var counter: TransferCounter
    let look: PadLook

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProgressView(value: counter.now?.fraction ?? 0).tint(look.accent)
            Text(verbatim: counter.now.map { TransferCounter.words($0) } ?? " ").font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(2)
        }
    }
}

/// Where a free account cannot go on. This is the only place outside the settings that names it.
struct GetPriority: View {
    let look: PadLook

    var body: some View {
        Link(destination: GarlicPages.plans) {
            HStack(spacing: 7) {
                Text("Get Priority").font(.subheadline.weight(.medium))
                Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
            }.foregroundStyle(look.accent).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityHint(Text("Opens the GarlicSaves website"))
    }
}

/// What went wrong last time, and what to do about it.
struct TransferTrouble: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook

    var body: some View {
        if let problem = model.transferProblem {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 15)).foregroundStyle(Tone.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: problem.title).font(.callout.weight(.medium))
                    Text(verbatim: model.shown(problem.advice, privacy: privacyMode)).font(.subheadline).foregroundStyle(.secondary)
                    if problem.priorityHelps { GetPriority(look: look) }
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.padding(16).background(RoundedRectangle(cornerRadius: Corner.row).fill(look.soft))
        } else if model.transferStopped {
            WindowNote(text: Text("Stopped. If your PS5 still shows Data Transfer, restart it before you try again."), look: look)
        }
    }
}

/// Getting saves from the PS5, from connecting to picking what to decrypt.
struct GetWindow: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @AppStorage("pickGamesAsList") private var asList = true
    @ObservedObject var model: Model
    @ObservedObject var library: SaveLibraryStore
    let look: PadLook
    let close: () -> Void
    @State private var picked: Set<UInt32> = []
    @State private var search = ""
    @State private var user = ""
    @Environment(\.ask) private var ask
    @State private var ticked: Set<UUID> = []
    @State private var width: CGFloat = 800
    @FocusState private var searching: Bool
    private var narrow: Bool { width < 520 }

    private var title: LocalizedStringKey {
        switch model.getPhase {
        case .start, .connecting: return "Import from PS5"
        case .choosing: return "Pick Your Games"
        case .copying: return "Importing Your Saves"
        case .closing: return "Your PS5 Is Restarting"
        case .arrived:
            let count = arrived.count
            return count == 1 ? "1 Save Imported" : "\(count) Saves Imported"
        case .ended: return "Import Finished"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: title, close: close) { extras }
            page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(look.raised.ignoresSafeArea())
        .onGeometryChange(for: CGFloat.self) { space in space.size.width } action: { value in width = value }
        .onChange(of: model.downloadEntries.map(\.id), initial: true) { _, ids in entriesChanged(ids) }
        .onChange(of: model.getPhase, initial: true) { _, phase in if phase == .arrived { tickFirst() } }
        .modifier(WindowSize())
        .task { if UICheckSeed.active, !Chain.on { asList = UICheckSeed.screen != "pickcovers"; try? await Task.sleep(nanoseconds: 1_000_000_000); if picked.isEmpty, UICheckSeed.screen != "pick" { picked = [1, 2] } } }
        .onAppear { model.lookNow() }
        .task { await model.followNumbers() }
    }

    @ViewBuilder private var page: some View {
        switch model.getPhase {
        case .start: startPage
        case .connecting: connectPage
        case .choosing: choosePage
        case .copying: copyPage
        case .closing, .ended: restartPage
        case .arrived: arrivedPage
        }
    }
    private func inside<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView { VStack(alignment: .leading, spacing: 0) { content() }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).padding(.bottom, 12) }
    }

    // MARK: Connecting

    private var reason: LocalizedStringKey? {
        if !model.signedIn { return "Sign in to GarlicSaves first." }
        if model.selectedConsole == nil { return model.searching ? "Searching for your PS5…" : "Your PS5 was not found on this network." }
        if !model.isPaired { return "Pair your PS5 first." }
        if let obstacle = model.keyObstacle { return LocalizedStringKey(obstacle) }
        return nil
    }
    private var startPage: some View {
        VStack(spacing: 0) {
            inside {
                Text("Nothing on your PS5 is changed.").font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 16)
                TransferTrouble(model: model, look: look).padding(.bottom, 16)
                Text("Close your game on the PS5 first. The PS5 restarts when you disconnect it.").font(.callout).fixedSize(horizontal: false, vertical: true)
                if model.busy, reason == nil { Text("It starts as soon as the job that is running is done. The other jobs wait until your PS5 is done.").font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 14) }
                if let reason { Text(reason).font(.subheadline).foregroundStyle(Tone.orange).padding(.top, 14) }
                if model.signedIn, model.keyObstacle != nil { GetPriority(look: look) }
                if !model.transferLines.isEmpty { TransferDetails(model: model, look: look).padding(.top, 12) }
            }
            PillButton(title: model.transferProblem == nil ? "Connect" : "Try Again", look: look, style: .filled, height: ButtonHeight.main, wide: true) { model.startGetting() }
                .disabled(!model.canTransfer || model.keyObstacle != nil).padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        }
    }
    private func state(_ step: Int) -> TransferStep.State { model.getStep > step ? .done : model.getStep == step ? .now : .next }
    /// While the PS5 waits, what the app itself is waiting for.
    private var waiting: Text? {
        let step = model.transferStep
        return step.isEmpty || step.hasPrefix("Connecting") ? nil : Text(verbatim: model.shown(step, privacy: privacyMode))
    }
    private var connectPage: some View {
        VStack(spacing: 0) {
            inside {
                Text("Nothing on your PS5 is changed.").font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 16)
                TransferStep(title: "Connect to your PS5", detail: waiting, state: state(0), look: look)
                TransferStep(title: model.getWantsPower ? "Press the power button on your PS5" : "Waiting for your PS5 to accept",
                             detail: model.getWantsPower ? Text("Hold it until it beeps, then release it.") : Text("If asked, hold its power button until it beeps, then release it."), state: state(1), look: look)
                TransferStep(title: "Read its list of saves", detail: waiting, state: state(2), look: look)
                Rectangle().fill(look.line).frame(height: 1)
                TransferDetails(model: model, look: look)
            }
            TransferFooter(model: model, look: look, hide: close)
        }
    }

    // MARK: Picking games

    private var owners: [String] { Array(Set(model.downloadEntries.map(\.user.id))).sorted() }
    private func name(of owner: String) -> String {
        if privacyMode { return "User \((owners.firstIndex(of: owner) ?? 0) + 1)" }
        return model.downloadEntries.first { $0.user.id == owner }?.user.name ?? owner
    }
    private var visible: [PS5Game] {
        model.downloadEntries.filter { entry in
            (user.isEmpty || entry.user.id == user) && WordSearch.finds(search, in: [entry.name, entry.game, entry.user.name, entry.user.id])
        }
    }
    private func entriesChanged(_ ids: [UInt32]) {
        picked.formIntersection(ids)
        if !owners.contains(user) { user = "" }
    }
    private var viewToggle: some View {
        HStack(spacing: 0) {
            half("Covers", "square.grid.2x2", false)
            half("List", "list.bullet", true)
        }.padding(3).background(Capsule().fill(look.ground.opacity(0.6))).fixedSize()
    }
    private func half(_ name: LocalizedStringKey, _ symbol: String, _ list: Bool) -> some View {
        Button { asList = list } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(asList == list ? Color.primary : Color.secondary)
                .frame(width: 42, height: 34).background { if asList == list { Capsule().fill(look.soft) } }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(Text(name)).accessibilityAddTraits(asList == list ? .isSelected : [])
    }
    private var users: [PanelLine] {
        [PanelLine("All Users", mark: user.isEmpty ? .tick : nil) { user = "" }]
            + owners.enumerated().map { index, owner in PanelLine(name(of: owner), id: owner, apart: index == 0, mark: user == owner ? .tick : nil) { user = owner } }
    }
    @ViewBuilder private var extras: some View {
        if model.getPhase == .choosing {
            viewToggle
            if owners.count > 1 {
                PanelButton(look: look, inside: true, lines: { users }) { open in PickLabel(title: user.isEmpty ? "All Users" : name(of: user), open: open, filled: false, look: look) }
            }
        }
    }
    private var allTick: PickAllTick { PickAllTick(ids: Set(visible.filter { PS5Record.fits($0.size) && !model.importedEntries.contains($0.id) }.map(\.id)), picked: $picked, look: look) }
    private func toggle(_ entry: PS5Game) { if model.importedEntries.contains(entry.id) { return }; if picked.remove(entry.id) == nil { picked.insert(entry.id) } }
    private var pickedText: Text {
        let games = model.downloadEntries.filter { picked.contains($0.id) }
        guard !games.isEmpty else { return model.getGames.isEmpty ? Text("Tick the games you want") : Text("Your saves are imported") }
        let count = games.count == 1 ? Text("1 game") : Text("\(games.count) games")
        return count + Text(verbatim: ", " + model.size(games.reduce(0) { $0 + $1.size }))
    }
    private var pickedWords: some View {
        VStack(alignment: .leading, spacing: 3) {
            pickedText.font(.callout.weight(.medium))
            Text("Disconnecting restarts your PS5").font(.footnote).foregroundStyle(.secondary)
        }.lineLimit(1).minimumScaleFactor(0.8)
    }
    @ViewBuilder private var chooseButtons: some View {
        RedButton(title: "Disconnect", wide: true) { ask(model.disconnectQuestion) }
        PillButton(title: "Import", look: look, style: .filled, height: ButtonHeight.normal, wide: true) {
            let bytes = model.downloadEntries.filter { picked.contains($0.id) }.reduce(Int64(0)) { $0 + $1.size }
            if let trouble = model.roomProblem(bytes) { return ask(.notice("Not Enough Free Space", trouble)) }
            model.getGames(picked); picked = []
        }.disabled(picked.isEmpty)
    }
    private var choosePage: some View {
        let shown = visible
        return VStack(spacing: 0) {
            if !model.downloadEntries.isEmpty {
                SearchField(text: $search, focus: $searching, look: PadLook(ground: look.ground, raised: look.soft, accent: look.accent, button: look.button, onButton: look.onButton, covers: look.covers))
                    .padding(.horizontal, 26).padding(.bottom, 10)
            }
            if model.downloadEntries.isEmpty {
                Text("These are all saves on this PS5.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if asList {
                ConsoleGameList(model: model, library: library, entries: shown, user: owners.count > 1 && user.isEmpty ? { name(of: $0) } : nil, picked: picked, look: look, all: allTick, toggle: toggle)
            } else {
                HStack(spacing: 4) { allTick; Text("All Games").font(.footnote).foregroundStyle(.secondary); Spacer(minLength: 0) }.padding(.horizontal, 26)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 20, alignment: .top)], alignment: .leading, spacing: 22) {
                        ForEach(shown) { entry in
                            ConsoleGameTile(model: model, entry: entry, user: owners.count > 1 && user.isEmpty ? name(of: entry.user.id) : nil, on: picked.contains(entry.id), look: look) { toggle(entry) }
                        }
                    }.padding(.horizontal, 26).padding(.vertical, 12)
                }
            }
            Rectangle().fill(look.line).frame(height: 1)
            Group {
                if narrow { VStack(alignment: .leading, spacing: 12) { pickedWords; HStack(spacing: 12) { chooseButtons } } }
                else { HStack(spacing: 12) { pickedWords; Spacer(minLength: 8); EvenRow { chooseButtons }.fixedSize() } }
            }.padding(.horizontal, 26).padding(.vertical, 14)
        }
    }

    // MARK: Copying

    private func copyRow(_ game: GetGame) -> some View {
        HStack(spacing: 14) {
            CoverPicture(titleID: game.titleID, accent: look.accent, enabled: look.covers, width: 34, height: 43, corner: Corner.small, picture: library.pictures[game.titleID])
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: GameTitles.name(game.titleID)).font(.callout.weight(.medium)).lineLimit(1)
                Text(verbatim: model.size(game.size)).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            switch game.state {
            case .done: Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Tone.green).accessibilityLabel(Text("Done"))
            case .copying: GamePercent(counter: model.transferCounter, before: model.gotBefore, size: game.size)
            case .next: Text("Next").font(.subheadline).foregroundStyle(.secondary)
            }
        }.frame(minHeight: 60).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }
    private var copyPage: some View {
        VStack(spacing: 0) {
            inside {
                CounterMeter(counter: model.transferCounter, look: look).padding(.top, 4).padding(.bottom, 16)
                ForEach(model.getGames) { copyRow($0) }
                Rectangle().fill(look.line).frame(height: 1)
                TransferDetails(model: model, look: look)
                Text("You can hide this and keep using the app.").font(.footnote).foregroundStyle(.secondary)
            }
            TransferFooter(model: model, look: look, hide: close)
        }
    }
    private var restartPage: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                if model.getPhase == .closing { ProgressView() }
                else { Image(systemName: "checkmark").font(.system(size: 30, weight: .medium)).foregroundStyle(Tone.green).accessibilityHidden(true) }
                Text("Wait for the home screen of your PS5 before you connect again.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.padding(.horizontal, 40).frame(maxHeight: .infinity)
            PillButton(title: model.getPhase == .closing ? "Hide" : "Done", look: look, style: .soft, height: ButtonHeight.main, wide: true) {
                if model.getPhase == .ended { model.dismissTransfer() }
                close()
            }.padding(.horizontal, 26).padding(.bottom, 22)
        }
    }

    // MARK: What to decrypt

    private var arrived: [LibrarySave] {
        let ready = model.sessionDownloadsToDecrypt
        return model.librarySaves().filter { ready.contains($0.id) }
    }
    /// The save that was played last is most likely the one to work on.
    private func tickFirst() {
        guard ticked.isEmpty || ticked.isDisjoint(with: model.sessionDownloadsToDecrypt) else { return }
        ticked = Set(arrived.filter { !$0.isBackup }.max { ($0.saved ?? .distantPast) < ($1.saved ?? .distantPast) }.map { [$0.id] } ?? [])
    }
    private func saveRow(_ save: LibrarySave) -> some View {
        let on = ticked.contains(save.id)
        return Button { if on { ticked.remove(save.id) } else { ticked.insert(save.id) } } label: {
            HStack(spacing: 12) {
                TickMark(state: on ? .on : .off, look: look, size: 24).accessibilityHidden(true)
                Text(verbatim: model.title(of: save)).font(.callout).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
                if save.isBackup { BackupTag(look: look) }
                Spacer(minLength: 8)
                Text(verbatim: model.size(save.bytes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }.frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }.accessibilityAddTraits(on ? .isSelected : [])
    }
    private func arrivedGame(_ id: String, _ saves: [LibrarySave]) -> some View {
        let ids = Set(saves.map(\.id)), all = ids.isSubset(of: ticked)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                CoverPicture(titleID: id, accent: look.accent, enabled: look.covers, width: 34, height: 43, corner: Corner.small, picture: library.pictures[id])
                Text(verbatim: GameTitles.name(id)).font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 8)
                PillButton(title: all ? "None" : "All", look: look, style: .plain) { if all { ticked.subtract(ids) } else { ticked.formUnion(ids) } }
            }.frame(minHeight: 58)
            ForEach(saves) { saveRow($0) }
        }.padding(.bottom, 14)
    }
    private var arrivedPage: some View {
        let saves = arrived, games = Dictionary(grouping: saves, by: \.gameID).sorted { (GameTitles.name($0.key), $0.key) < (GameTitles.name($1.key), $1.key) }
        let chosen = ticked.intersection(saves.map(\.id))
        return VStack(spacing: 0) {
            inside {
                TransferTrouble(model: model, look: look).padding(.bottom, 14)
                Text("Pick what to decrypt now. The whole game stays here as your backup.").font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                if games.count > 1 {
                    let ids = Set(saves.map(\.id)), all = ids.isSubset(of: ticked)
                    HStack(spacing: 12) {
                        Text(verbatim: "\(games.count) games, \(saves.count) saves, " + model.size(saves.reduce(Int64(0)) { $0 + $1.bytes })).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 8)
                        PillButton(title: all ? "Select None" : "Select All Games", look: look, style: .plain) { ticked = all ? ticked.subtracting(ids) : ticked.union(ids) }
                    }
                }
                ForEach(games, id: \.key) { game in arrivedGame(game.key, game.value.sorted { (model.title(of: $0), $0.isBackup ? 1 : 0) < (model.title(of: $1), $1.isBackup ? 1 : 0) }) }
            }
            HStack(spacing: 12) {
                PillButton(title: "Later", look: look, style: .plain, height: ButtonHeight.main, wide: true) { model.dismissTransfer(); close() }
                PillButton(title: chosen.count == 1 ? "Decrypt 1 Save" : "Decrypt \(chosen.count) Saves", look: look, style: .filled, height: ButtonHeight.main, wide: true) {
                    model.decrypt(chosen, start: true)
                    model.dismissTransfer()
                    close()
                }.disabled(chosen.isEmpty || !model.canDecrypt)
            }.padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        }
    }
}

/// How far the game that is on its way right now is.
private struct GamePercent: View {
    @ObservedObject var counter: TransferCounter
    let before: Int64
    let size: Int64

    var body: some View {
        let done = max(0, (counter.now?.done ?? 0) - before), percent = size > 0 ? min(100, Int(done * 100 / size)) : 0
        Text(verbatim: "\(percent)%").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
    }
}

/// The PS5's games as a list, with when each was last copied here.
/// Ticks every game that is shown, or none of them.
private struct PickAllTick: View {
    let ids: Set<UInt32>
    @Binding var picked: Set<UInt32>
    let look: PadLook
    var body: some View {
        let full = !ids.isEmpty && picked.isSuperset(of: ids)
        Button { if full { picked.subtract(ids) } else { picked.formUnion(ids) } } label: {
            TickMark(state: full ? .on : picked.isDisjoint(with: ids) ? .off : .partial, look: look, size: 24).frame(minHeight: 36).contentShape(Rectangle().inset(by: -8))
        }.buttonStyle(.plain).disabled(ids.isEmpty).accessibilityLabel(Text(full ? "Select None" : "Select All"))
    }
}
private struct ConsoleGameList: View {
    private enum Order: String { case name, copied, size }
    @ObservedObject var model: Model
    @ObservedObject var library: SaveLibraryStore
    let entries: [PS5Game]
    /// Names the PS5 user, when games of several are shown.
    let user: ((String) -> String)?
    let picked: Set<UInt32>
    let look: PadLook
    /// Takes every game that is shown, or none.
    let all: PickAllTick
    let toggle: (PS5Game) -> Void
    @AppStorage("pickGamesOrder") private var order = Order.name
    @AppStorage("pickGamesTurned") private var turned = false
    @State private var width: CGFloat = 800

    private struct Row: Identifiable {
        let entry: PS5Game
        let copied: Date?
        var id: UInt32 { entry.id }
    }
    private var narrow: Bool { width < 560 }
    private var rows: [Row] {
        let rows = entries.map { Row(entry: $0, copied: model.lastCopied($0)) }
        func byName(_ a: Row, _ b: Row) -> Bool {
            let result = a.entry.name.localizedStandardCompare(b.entry.name)
            return result == .orderedSame ? a.id < b.id : result == .orderedAscending
        }
        let sorted = rows.sorted { (a: Row, b: Row) -> Bool in
            switch order {
            case .name: return byName(a, b)
            case .copied:
                let x = a.copied ?? .distantPast, y = b.copied ?? .distantPast
                return x == y ? byName(a, b) : x > y
            case .size: return a.entry.size == b.entry.size ? byName(a, b) : a.entry.size > b.entry.size
            }
        }
        return turned ? sorted.reversed() : sorted
    }
    private func head(_ title: LocalizedStringKey, _ value: Order) -> some View {
        Button { if order == value { turned.toggle() } else { order = value; turned = false } } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(.footnote, weight: order == value ? .medium : .regular))
                if order == value { Image(systemName: turned ? "arrow.up" : "arrow.down").font(.system(size: 10, weight: .semibold)) }
            }.foregroundStyle(order == value ? Color.primary : Color.secondary).frame(minHeight: 36).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func copied(_ date: Date?) -> Text { date.map { Text(verbatim: model.when($0)) } ?? Text("Never") }
    private func row(_ row: Row) -> some View {
        let entry = row.entry, on = picked.contains(entry.id), fits = PS5Record.fits(entry.size), done = model.importedEntries.contains(entry.id)
        return Button { toggle(entry) } label: {
            HStack(spacing: 14) {
                Group { if done { DoneMark(look: look, size: 24) } else { TickMark(state: on ? .on : .off, look: look, size: 24) } }.accessibilityHidden(true)
                CoverPicture(titleID: entry.game, accent: look.accent, enabled: look.covers, width: 34, height: 43, corner: Corner.small, picture: library.pictures[entry.game])
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: entry.name).font(.callout.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                    HStack(spacing: 8) {
                        if done { Text("Imported just now").font(.footnote).foregroundStyle(Tone.green).lineLimit(1).layoutPriority(1) }
                        else { GameBadge(id: entry.game).font(.footnote).foregroundStyle(.secondary).layoutPriority(1) }
                        if let user { Text(verbatim: user(entry.user.id)).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                        if narrow, !done, user == nil, row.copied != nil { copied(row.copied).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                Spacer(minLength: 8)
                if !narrow { copied(row.copied).font(.subheadline).foregroundStyle(done ? Color.primary : Color.secondary).lineLimit(1).frame(width: 170, alignment: .leading) }
                (fits ? Text(verbatim: model.size(entry.size)) : Text("Too Large")).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().frame(width: 78, alignment: .trailing)
            }.frame(minHeight: 62).contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverEffect(.highlight).disabled(!fits || done).opacity(fits ? 1 : 0.45)
        .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }.accessibilityAddTraits(on ? .isSelected : [])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                all
                head("Name", .name).padding(.leading, 48)
                Spacer(minLength: 8)
                if !narrow { head("Last Copied", .copied).frame(width: 170, alignment: .leading) }
                head("Size", .size).frame(width: 78, alignment: .trailing)
            }.padding(.horizontal, 26)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row($0) }
                    if entries.isEmpty { Text("Nothing here.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120) }
                }.padding(.horizontal, 26).padding(.bottom, 12)
            }
        }.onGeometryChange(for: CGFloat.self) { space in space.size.width } action: { value in width = value }
    }
}
