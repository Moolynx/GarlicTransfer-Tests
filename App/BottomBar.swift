import SwiftUI
import GarlicCore

/// The one line along the bottom of every page: what the PS5 does with this iPad, and what
/// the app decrypts or encrypts. Tapping it shows more.
struct BottomBar: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    @ObservedObject var work: WorkProgressStore
    @ObservedObject var local: LocalJobStore
    @ObservedObject var cloud: CloudStore
    @ObservedObject var counter: TransferCounter
    let look: PadLook
    let showWork: () -> Void
    let showTransfer: () -> Void
    /// The PS5 status, where it can be disconnected.
    let showStatus: () -> Void
    let showLocal: () -> Void
    let showCloud: () -> Void
    let showGame: (String) -> Void
    let ask: (AppQuestion) -> Void

    // MARK: Words

    /// "Decrypting 1 save, 309 of 498 MB, 7 MB/s, about 30 seconds left"
    private var going: String? {
        guard let display = work.display else { return nil }
        return "\(display.short + (display.count == 1 ? " 1 save" : "")), \(display.brief.prefix(1).lowercased() + display.brief.dropFirst())"
    }
    private func detail(_ bar: TransferBarText) -> String {
        if model.transferKind == .get, model.consoleWaits || model.getPhase == .closing, let going { return going }
        guard let now = counter.now, now.done > 0 else { return bar.detail }
        return [privacyMode ? "" : bar.detail, TransferCounter.words(now)].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    private func words(_ rest: Model.RestingWork) -> String {
        let count = rest.count == 1 ? "1 save" : "\(rest.count) saves"
        switch rest.operation {
        case .decrypt: return count + " to decrypt"
        case .encrypt: return count + " to encrypt"
        case .resign: return count + " to re-sign"
        case nil: return count
        }
    }

    // MARK: Parts

    private func text(_ title: String, _ detail: String, calls: Bool = false) -> some View {
        HStack(spacing: 12) {
            if calls { Circle().fill(look.accent).frame(width: 8, height: 8).accessibilityHidden(true) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(verbatim: title).font(.subheadline.weight(.medium))
                    Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.subheadline.weight(.medium))
                    Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
            }.lineLimit(1).truncationMode(.middle)
        }
    }
    private func line<Content: View>(share: Double, @ViewBuilder _ content: () -> Content) -> some View {
        content().foregroundStyle(Color.primary).padding(.horizontal, 32).frame(maxWidth: .infinity)
            .background(.bar, ignoresSafeAreaEdges: [.horizontal, .bottom])
            .overlay(alignment: .top) {
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Color.primary.opacity(0.1)
                        look.accent.frame(width: space.size.width * min(1, max(0, share)))
                    }
                }.frame(height: 2)
            }
    }
    private func tapped(_ action: @escaping () -> Void, @ViewBuilder _ label: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 12) { label(); Spacer(minLength: 0) }.frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
    private func button(_ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.subheadline.weight(.medium)).lineLimit(1).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).hoverEffect(.highlight).fixedSize()
    }

    /// "Show", with an arrow to where it comes up.
    private func show(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text("Show").font(.subheadline.weight(.medium))
                Image(systemName: "chevron.up").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).fixedSize()
    }
    private func stop(_ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View { RedButton(title: title, height: ButtonHeight.normal, sides: 20, action: action).fixedSize() }
    private var stopWork: some View {
        let operation = model.operation(of: model.workRun)
        return stop(operation == .encrypt ? "Stop Encrypting" : operation == .resign ? "Stop Re-signing" : operation == .decrypt ? "Stop Decrypting" : "Stop") { ask(model.stopQuestion) }
    }
    /// What it says and its buttons, side by side or below each other.
    private func row<Buttons: View>(share: Double, _ title: String, _ detail: String, calls: Bool = false, tap: @escaping () -> Void, @ViewBuilder _ buttons: () -> Buttons) -> some View {
        let buttons = HStack(spacing: 22) { buttons() }
        return line(share: share) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { tapped(tap) { text(title, detail, calls: calls) }; buttons.fixedSize() }.padding(.vertical, 5)
                VStack(alignment: .leading, spacing: 0) {
                    tapped(tap) { text(title, detail, calls: calls) }
                    HStack(spacing: 0) { Spacer(minLength: 0); buttons.fixedSize() }.padding(.bottom, 10)
                }
            }
        }
    }

    // MARK: The kinds

    /// The PS5 waits, so it can get more games or be let go. The app may work meanwhile.
    private func connected(_ bar: TransferBarText) -> some View {
        let works = work.display != nil
        return row(share: work.display?.overall ?? 0, bar.title, works ? detail(bar) : "To play, tap Show and disconnect it", calls: true, tap: works ? showWork : showStatus) {
            show(works ? showWork : showStatus)
            button(model.getGames.isEmpty ? "Pick Games" : "More Games", showTransfer)
            if works { stopWork }
        }
    }
    private func transfer(_ bar: TransferBarText) -> some View {
        let restarting = model.getPhase == .closing && model.transferKind == .get, works = restarting && work.display != nil
        return row(share: restarting ? work.display?.overall ?? 0 : counter.now?.fraction ?? 0, bar.title, detail(bar), calls: bar.calls, tap: works ? showWork : showTransfer) {
            show(works ? showWork : showTransfer)
            if works { stopWork } else if model.transferring, !restarting {
                stop(model.transferKind == .send ? "Stop Upload" : model.transferKind == .pair ? "Stop Pairing" : "Stop Import") { ask(model.stopTransferQuestion) }.disabled(model.transferStopped)
            }
            if bar.over { IconButton(symbol: "xmark", name: "Dismiss") { model.dismissTransfer() }.padding(.trailing, -12) }
        }
    }

    private func cloudRow(_ job: CloudJob) -> some View {
        let out = job.kind == .backUp, title: String
        switch job.phase {
        case .done: title = out ? "Backed up to cloud" : "Imported from cloud"
        case .failed: title = out ? "The cloud backup stopped" : "The import from cloud stopped"
        default: title = out ? "Backing up to cloud" : "Importing from cloud"
        }
        let name = privacyMode ? "" : GameTitles.name(job.game), figures = cloud.figures { model.size($0) }
        let open = { if job.phase == .done { cloud.dismiss(); showGame(job.game) } else { showCloud() } }
        // Why it stopped can be a long story, and the bar is one line.
        let more = job.phase == .failed ? "tap to see why" : job.phase == .moving || job.phase == .done ? figures : figures.prefix(1).lowercased() + figures.dropFirst()
        return row(share: job.isOver ? 0 : cloud.fraction, title, [name, more].filter { !$0.isEmpty }.joined(separator: ", "), calls: true, tap: open) {
            if job.phase == .done { button("Show the Game", open) } else { show(showCloud) }
            if job.isOver { IconButton(symbol: "xmark", name: "Dismiss") { cloud.dismiss() }.padding(.trailing, -12) } else { stop(out ? "Stop Backing Up" : "Stop Importing") { cloud.stop() } }
        }
    }

    private var shown: Bool { local.job != nil && local.isLong || model.transferBar != nil || work.display != nil || cloud.job != nil || model.restingWork != nil }
    /// It slides in from the edge, and out again when there is nothing to say any more.
    var body: some View { VStack(spacing: 0) { if shown { bar.transition(Motion.bar) } }.comes(shown) }
    @ViewBuilder private var bar: some View {
        if let job = local.job, local.isLong {
            row(share: job.fraction, job.short + ", " + job.name, job.figures { model.size($0) }, tap: showLocal) {
                show(showLocal)
                stop(job.kind == .exporting ? "Stop Exporting" : "Stop Importing") { model.stopLocalJob() }
            }
        } else if let bar = model.transferBar {
            if model.consoleWaits, model.transferProblem == nil { connected(bar) } else { transfer(bar) }
        } else if let job = cloud.job, job.phase == .preparing {
            // Its edits may be encrypted meanwhile. That belongs to it.
            cloudRow(job)
        } else if let display = work.display {
            row(share: display.current ?? display.overall, display.short, display.brief, tap: showWork) {
                show(showWork)
                stopWork
            }
        } else if let job = cloud.job {
            cloudRow(job)
        } else if let rest = model.restingWork {
            row(share: 0, rest.interrupted ? "Interrupted" : "Waiting", words(rest), tap: showWork) {
                button("Cancel") { let left = Set(model.resting.map(\.id)); Task { await model.takeOut(left) } }
                button(rest.interrupted ? "Resume" : "Start") { model.resume() }.disabled(!model.signedIn)
            }
        }
    }
}
