import SwiftUI
import GarlicCore

/// What the app decrypts, encrypts or re-signs at the moment, or did last.
struct WorkRun: Equatable {
    let items: [UUID]
}

extension Model {
    /// Work that stands still and can go on: interrupted or never started.
    struct RestingWork: Equatable {
        /// Nil for several kinds.
        let operation: GarlicCore.Operation?
        let count: Int
        /// It ran before, so it goes on instead of starting.
        let interrupted: Bool
    }
    var restingWork: RestingWork? {
        let left = resting, kinds = Set(left.map(\.operation)), ran = Set(interrupted).union(busy ? [] : workRun?.items ?? [])
        return left.isEmpty ? nil : RestingWork(operation: kinds.count == 1 ? kinds.first : nil, count: left.count, interrupted: left.contains { $0.state != .waiting || ran.contains($0.id) })
    }
    /// What the window shows: the work that runs or ran last, or else what is waiting.
    var shownWork: WorkRun? {
        guard !busy, case let left = resting.map(\.id), !left.isEmpty, Set(workRun?.items ?? []).isDisjoint(with: left) else { return workRun }
        return WorkRun(items: left)
    }
    /// What all of it is. Nil for several kinds.
    func operation(of run: WorkRun?) -> GarlicCore.Operation? {
        let all = Set(run?.items ?? []), kinds = Set(items.filter { all.contains($0.id) }.map(\.operation))
        return kinds.count == 1 ? kinds.first : nil
    }
    /// The jobs of the upload that is being made ready, in their order.
    var readyingWork: [UUID] {
        let jobs = errands.filter(\.upload).reduce(into: Set<UUID>()) { $0.formUnion($1.jobs) }
        return items.map(\.id).filter(jobs.contains)
    }
    /// It went wrong, or nobody knows what became of it, so somebody has to decide.
    func isTroubled(_ item: WorkItem) -> Bool { [.failed, .lost].contains(item.state) || (item.state == .sending && !isLocked(item.id)) }
    /// The save a job is about, by the name it has on the pages.
    func workTitle(_ item: WorkItem) -> String {
        let root = rootSave(item.id), file = item.slot
        if UserDefaults.standard.bool(forKey: "privacyMode") { return "Save" }
        let name = library.label(root) ?? library.gameName(root) ?? SaveInfo.tidy(file)
        return SaveInfo.isBackup(file) ? name + ", PS5 Backup" : name
    }
    /// "European to American", when this job moves a save to another region.
    func regionWords(_ item: WorkItem) -> String? {
        guard item.operation == .encrypt, let to = item.game, let from = item.source.flatMap({ gameID(of: $0) }), from != to else { return nil }
        func name(_ game: String) -> String { GameTitles.regions.entry(for: game)?.region.versionName.replacingOccurrences(of: " version", with: "") ?? game }
        let words = (name(from), name(to))
        return words.0 == words.1 ? from + " to " + to : words.0 + " to " + words.1
    }
    /// Its size, the same number as on the pages.
    func workBytes(_ item: WorkItem) -> Int64 {
        if let file = download(item) { return Int64(clamping: file.size) }
        let root = rootSave(item.id), copies = librarySaves().filter { $0.root == root }
        return (copies.first { $0.kind == .original } ?? copies.last)?.bytes ?? 0
    }
}

/// The steps of one job: what is done, what runs, and why something stopped.
private struct TraceSteps: View {
    let trace: WorkTrace
    let operation: GarlicCore.Operation
    let look: PadLook
    let size: (Int64) -> String
    let shown: (String) -> String

    private func row(_ step: WorkTrace.Step) -> some View {
        let running = !trace.isOver && step.ended == nil
        return DetailRow(title: step.title(operation, running: running), facts: step.facts(running: running, size: size).map(shown), time: WorkClock.text(step.seconds(Date())),
                         state: step.trouble != nil ? .trouble : running ? .now : .done, look: look)
    }
    var body: some View { ForEach(trace.steps) { row($0) } }
}

/// Every save of the work, how far each one is, and what happened to it.
struct WorkPage: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    @ObservedObject var work: WorkProgressStore
    let look: PadLook
    let hide: () -> Void
    /// Only these, because the window is about nothing else.
    var only: [UUID]?
    /// Something the window around it wants to say first.
    var note: Text?
    @Environment(\.ask) private var ask
    @State private var open = false

    private enum Stage { case waiting, running(WorkStep), done, failed(String) }
    private var items: [WorkItem] {
        let ids = only ?? model.shownWork?.items ?? [], known = Dictionary(model.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { known[$0] }
    }
    private func state(_ item: WorkItem) -> Stage {
        if item.isDone { return .done }
        if model.isTroubled(item) { return .failed(model.shown(item.trouble ?? model.words(for: item), privacy: privacyMode)) }
        if let step = work.step(item.leader ?? item.id) { return .running(step) }
        return .waiting
    }

    // MARK: One save

    @ViewBuilder private func mark(_ state: Stage) -> some View {
        switch state {
        case .waiting: Text(LocalizedStringKey(model.busy ? "Waiting" : model.restingWork?.interrupted == true ? "Interrupted" : "Not started")).font(.subheadline).foregroundStyle(.secondary)
        case .running(let step): Text(verbatim: "\(Int((min(1, max(0, step.jobShare)) * 100).rounded(.down)))%").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        case .done: Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Tone.green).accessibilityLabel(Text("Done"))
        case .failed: Image(systemName: "exclamationmark.triangle").font(.system(size: 14, weight: .medium)).foregroundStyle(Tone.orange).accessibilityLabel(Text("Failed"))
        }
    }
    private func row(_ item: WorkItem) -> some View {
        let state = state(item), game = model.gameID(of: item.id) ?? "imported"
        return HStack(spacing: 14) {
            CoverPicture(titleID: game, accent: look.accent, enabled: look.covers, width: 36, height: 45, corner: Corner.small, picture: model.library.pictures[game])
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: model.workTitle(item)).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if case .failed(let words) = state { Text(verbatim: words).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                else { Text(verbatim: [purpose(item), model.regionWords(item), model.size(model.workBytes(item))].compactMap { $0 }.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if model.canSendAgain(item) {
                PillButton(title: item.state == .failed ? "Try Again" : "Upload Again", look: look, style: .plain) { model.sendAgain(item.id) }.disabled(!model.signedIn)
            }
            mark(state)
        }.padding(.vertical, 8).frame(minHeight: 64).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }

    // MARK: Changing the region and re-signing

    /// Copies are made for somewhere else, and the originals stay.
    private var makesCopy: Bool { !forUpload && !items.isEmpty && items.allSatisfy { $0.operation == .resign || $0.passing == true || model.regionWords($0) != nil } }
    private var forUpload: Bool { only != nil }
    /// "Re-signing for Moo". Only where it is not clear from the title.
    private func purpose(_ item: WorkItem) -> String? {
        guard forUpload || Set(items.map(\.operation)).count > 1 else { return nil }
        if item.operation == .decrypt { return item.isDone ? "Decrypted" : "Decrypting" }
        let name = model.personName(item.account.lowercased()), done = item.isDone
        return (item.operation == .resign ? (done ? "Re-signed" : "Re-signing") : (done ? "Encrypted" : "Encrypting")) + (name.isEmpty ? "" : " for " + name)
    }
    /// The four steps of one save.
    private func steps(_ item: WorkItem) -> some View {
        let job = item.leader ?? item.id, step = work.step(job), now: Int, end: String
        let percent = step?.fraction.map { "\(Int(($0 * 100).rounded(.down)))%" } ?? ""
        if item.isDone { (now, end) = (4, "") } else if work.traces[job]?.steps.last?.kind == .checking { (now, end) = (3, "") } else {
            switch step?.stage {
            case .preparing, .uploading: (now, end) = (0, percent)
            case .waiting, .processing: (now, end) = (1, step?.stage == .waiting ? work.brief(job) ?? "" : "")
            case .downloading: (now, end) = (2, percent)
            case nil: (now, end) = (-1, "")
            }
        }
        return ForEach(Array(["Uploading to GarlicSaves", "Processing on GarlicSaves", "Downloading from GarlicSaves", "Checking the download"].enumerated()), id: \.offset) { place, title in
            JobRow(title: title, end: place == now ? end : "", state: place < now ? .done : place == now ? .now : .next, look: look)
        }
    }

    // MARK: Details

    /// Saves that share a job have the same steps, so they are only there once.
    private var traced: [(item: WorkItem, trace: WorkTrace)] {
        items.compactMap { item in
            guard item.leader == nil || item.leader == item.id, let trace = work.traces[item.id], !trace.steps.isEmpty else { return nil }
            return (item, trace)
        }
    }
    @ViewBuilder private var details: some View {
        let traced = traced
        DetailsHead(open: $open) { model.workReport }
        if open {
            if traced.isEmpty { Text("Nothing has been uploaded yet.").font(.footnote).foregroundStyle(.secondary).padding(.bottom, 12) }
            ForEach(traced, id: \.item.id) { one in
                if items.count > 1 {
                    Text(verbatim: model.workTitle(one.item)).font(.footnote.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).padding(.top, one.item.id == traced[0].item.id ? 0 : 14).padding(.bottom, 6)
                }
                TraceSteps(trace: one.trace, operation: one.item.operation, look: look, size: { model.size($0) }, shown: { model.shown($0, privacy: privacyMode) })
            }
            Rectangle().fill(look.line).frame(height: 1).padding(.bottom, 8)
        }
    }
    /// The PS5 is not needed any more, so it can be let go from here.
    private var console: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your PS5 is still connected").font(.subheadline.weight(.medium))
                Text("The jobs carry on without it").font(.footnote).foregroundStyle(.secondary)
            }.lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            RedButton(title: "Disconnect", sides: 20) { ask(model.disconnectQuestion) }.fixedSize()
        }
        .padding(.vertical, 12).padding(.horizontal, 26)
        .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, 26) }
        .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, 26) }
    }
    // MARK: Buttons

    /// Nothing is left that could go on.
    private func stopAll() { if model.busy { model.stop() } else { Task { await model.takeOut(Set(model.resting.map(\.id))) } } }
    private var over: Bool { !forUpload && !model.busy && !items.contains(where: \.isOpen) }
    @ViewBuilder private var buttons: some View {
        if over {
            PillButton(title: "Done", look: look, style: .filled, height: ButtonHeight.main, wide: true, action: hide)
        } else {
            HStack(spacing: 12) {
                RedButton(title: "Stop", height: ButtonHeight.main, wide: true) {
                    // The note above the button says what stays.
                    if forUpload { model.stopReadying() } else if makesCopy { stopAll(); hide() } else { ask(model.stopQuestion) }
                }
                if model.busy || forUpload { PillButton(title: "Hide", look: look, style: .soft, height: ButtonHeight.main, wide: true, action: hide) } else {
                    PillButton(title: model.restingWork?.interrupted == false ? "Start" : "Resume", look: look, style: .filled, height: ButtonHeight.main, wide: true) { model.resume() }.disabled(!model.signedIn)
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let display = work.display {
                        VStack(alignment: .leading, spacing: 10) {
                            ProgressView(value: min(1, max(0, display.overall))).tint(look.accent)
                            Text(verbatim: display.figures).font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(2)
                        }.padding(.top, 4).padding(.bottom, 16)
                    }
                    if let note { note.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 2).padding(.bottom, 16) }
                    if model.busy, model.consoleBusy, work.display == nil { WindowNote(text: Text("This starts when your PS5 is done."), look: look).padding(.bottom, 16) }
                    if let problem = model.problem { WindowNote(text: Text(verbatim: problem.title + ". " + problem.advice), look: look).padding(.bottom, 16) }
                    ForEach(items) { row($0) }
                    if makesCopy, items.count == 1 { steps(items[0]) }
                    Rectangle().fill(look.line).frame(height: 1)
                    if forUpload, !over {
                        Text("Your copies on this \(Here.device) stay unchanged.").font(.footnote).foregroundStyle(.secondary).padding(.top, 14)
                    }
                    if makesCopy, !over {
                        Text(items.count == 1 ? "Stop deletes the unfinished copy. Your original stays unchanged." : "Stop deletes the unfinished copies. Your originals stay unchanged.")
                            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
                    }
                    details
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).padding(.bottom, 12)
            }
            if model.consoleWaits, !over { console }
            buttons.padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        }
        // Whoever comes here after something went wrong wants to know why.
        .onChange(of: model.problem != nil || items.contains { model.isTroubled($0) && work.traces[$0.leader ?? $0.id]?.steps.last?.trouble != nil }, initial: true) { _, wrong in if wrong { open = true } }
    }
}

/// The same in a window of its own, opened from the line at the bottom.
struct WorkWindow: View {
    @ObservedObject var model: Model
    let look: PadLook
    let close: () -> Void

    private var title: LocalizedStringKey {
        guard let run = model.shownWork, !run.items.isEmpty else { return model.busy ? "Preparing Your Saves" : "Nothing Is Running" }
        let count = run.items.count, going = model.busy || model.items.contains { run.items.contains($0.id) && $0.isOpen }, jobs = model.items.filter { run.items.contains($0.id) }
        let failed = going ? 0 : jobs.filter { !$0.isDone }.count
        if failed > 0 { return failed == 1 ? "1 Save Did Not Work" : "\(failed) Saves Did Not Work" }
        if jobs.allSatisfy({ $0.passing == true || model.regionWords($0) != nil }), jobs.contains(where: { $0.passing != true }) { return going ? "Changing the Region" : "Region Changed" }
        switch model.operation(of: run) {
        case .decrypt: return going ? (count == 1 ? "Decrypting Your Save" : "Decrypting \(count) Saves") : "Decrypting Is Done"
        case .encrypt: return going ? (count == 1 ? "Encrypting Your Save" : "Encrypting \(count) Saves") : "Encrypting Is Done"
        case .resign: return going ? (count == 1 ? "Re-signing Your Save" : "Re-signing \(count) Saves") : "Re-signing Is Done"
        case nil: return going ? "Working on \(count) Saves" : "Your Saves Are Done"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: title, close: close) { EmptyView() }
            WorkPage(model: model, work: model.workProgress, look: look, hide: close)
        }.background(look.raised.ignoresSafeArea()).modifier(WindowSize())
    }
}
