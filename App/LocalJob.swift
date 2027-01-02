import Combine
import SwiftUI
import GarlicCore

/// A longer job on this device alone: exporting saves, or taking them in from the Files app.
struct LocalJob: Equatable {
    enum Kind { case exporting, importing }
    struct Row: Identifiable, Equatable {
        let id: Int
        let title: String
        var bytes: Int64 = 0
    }
    let kind: Kind
    let name: String
    let about: String
    /// For the cover. Nil shows a folder.
    var game: String?
    var rows: [Row]
    /// The row that runs, and how much of it is done.
    var at = 0
    var done: Int64 = 0
    /// Bytes in a second, and the seconds that are left.
    var speed: Double?
    var left: Int?

    private var share: Double { rows.indices.contains(at) && rows[at].bytes > 0 ? min(1, Double(done) / Double(rows[at].bytes)) : 0 }
    var percent: Int { Int((share * 100).rounded(.down)) }
    private var before: Int64 { rows.prefix(at).reduce(0) { $0 + $1.bytes } }
    var total: Int64 { rows.reduce(0) { $0 + $1.bytes } }
    var fraction: Double {
        // Saves are as long as they are big. The steps of an import have nothing in common.
        guard kind == .exporting else { return (Double(at) + share) / Double(max(1, rows.count)) }
        return total > 0 ? min(1, Double(before + done) / Double(total)) : 0
    }
    func figures(_ size: (Int64) -> String) -> String {
        guard kind == .exporting else {
            guard rows.indices.contains(at), rows[at].bytes > 0 else { return "Step \(min(at + 1, rows.count)) of \(rows.count)" }
            return TransferWords.line(done, rows[at].bytes, speed: speed, left: left, size)
        }
        return TransferWords.line(before + done, total, speed: speed, left: left, size)
    }
    /// For the bar at the bottom.
    var short: String { kind == .exporting ? "Exporting" : "Importing" }
}

/// The job that runs. Separate from the model, so that only its window and the bar are drawn again.
@MainActor final class LocalJobStore: ObservableObject {
    @Published private(set) var job: LocalJob?
    /// It takes longer, so it is worth a window.
    @Published private(set) var isLong = false
    /// Said once for each job. A published value says it again whenever a page is drawn, and a hidden window would come back.
    let becameLong = PassthroughSubject<Void, Never>()
    private var number = 0
    private var speed = TransferSpeed()

    func begin(_ next: LocalJob) {
        number += 1
        job = next
        isLong = false
        speed = TransferSpeed()
        let mine = number
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, number == mine, job != nil else { return }
            isLong = true
            becameLong.send()
        }
    }
    func end() {
        job = nil
        isLong = false
        number += 1
    }
    /// The next step of an import.
    func step(_ index: Int, bytes: Int64 = 0) {
        guard var next = job, next.rows.indices.contains(index) else { return }
        next.at = index
        (next.done, next.speed, next.left) = (0, nil, nil)
        speed = TransferSpeed()
        next.rows[index].bytes = bytes
        job = next
    }
    /// - Parameter all: of the step, or of the whole export.
    fileprivate func moved(_ all: Int64) {
        guard var next = job else { return }
        var left = all
        if next.kind == .exporting {
            next.at = 0
            while next.at < next.rows.count - 1, left >= next.rows[next.at].bytes { left -= next.rows[next.at].bytes; next.at += 1 }
        }
        next.done = left
        speed.add(bytes: all, at: ProcessInfo.processInfo.systemUptime)
        next.speed = speed.bytesPerSecond
        next.left = speed.secondsRemaining(total: next.kind == .exporting ? next.total : next.rows[next.at].bytes)
        if next != job { job = next }
    }
    /// Counts the bytes some work reads. It shows them a few times a second.
    func meter() -> @Sendable (Int) -> Void {
        let meter = JobMeter(), mine = number
        return { count in
            guard let all = meter.add(count) else { return }
            Task { @MainActor [weak self] in if let self, number == mine { moved(all) } }
        }
    }
}
private final class JobMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var all: Int64 = 0, told = 0.0

    func add(_ count: Int) -> Int64? {
        lock.withLock {
            all += Int64(count)
            let now = ProcessInfo.processInfo.systemUptime
            guard now - told > 0.2 else { return nil }
            told = now
            return all
        }
    }
}

/// How far an export or an import is.
struct LocalJobWindow: View {
    @ObservedObject var model: Model
    @ObservedObject var store: LocalJobStore
    let look: PadLook
    let close: () -> Void

    private var title: LocalizedStringKey { store.job?.kind == .importing ? "Importing from Files" : "Exporting Your Saves" }
    private var note: LocalizedStringKey {
        store.job?.kind == .importing ? "Stop deletes what was copied so far. The file in Files stays." : "Stop deletes the unfinished export. Your saves stay unchanged."
    }
    private var line: some View { Rectangle().fill(look.line).frame(height: 1) }
    private func head(_ job: LocalJob) -> some View {
        HStack(spacing: 14) {
            if let game = job.game { CoverPicture(titleID: game, accent: look.accent, enabled: look.covers, width: 36, height: 45, picture: model.library.pictures[game]) } else {
                Image(systemName: "folder").font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 36, height: 45).background(RoundedRectangle(cornerRadius: Corner.small).fill(look.soft))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: job.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(verbatim: job.about).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 10).overlay(alignment: .top) { line }.accessibilityElement(children: .combine)
    }
    private func end(_ row: LocalJob.Row, _ job: LocalJob) -> String {
        guard row.bytes > 0 else { return "" }
        if row.id == job.at { return job.kind == .exporting ? "\(job.percent)% of \(model.size(row.bytes))" : "\(job.percent)%" }
        return job.kind == .exporting ? model.size(row.bytes) : ""
    }

    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: title, close: close) { EmptyView() }
            ScrollView {
                if let job = store.job {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 10) {
                            ProgressView(value: job.fraction).tint(look.accent)
                            Text(verbatim: job.figures { model.size($0) }).font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        }.padding(.top, 4).padding(.bottom, 16)
                        head(job)
                        ForEach(job.rows) { row in JobRow(title: row.title, end: end(row, job), state: row.id < job.at ? .done : row.id == job.at ? .now : .next, look: look) }
                        line
                        Text(note).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
                    }.padding(.horizontal, 26).padding(.bottom, 12)
                }
            }
            HStack(spacing: 12) {
                RedButton(title: "Stop", height: ButtonHeight.main, wide: true) { model.stopLocalJob(); close() }
                PillButton(title: "Hide", look: look, height: ButtonHeight.main, wide: true, action: close)
            }.padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        }.background(look.raised.ignoresSafeArea()).modifier(WindowSize())
    }
}

/// One line of a job: done, running, or still to come.
struct JobRow: View {
    let title: String
    let end: String
    let state: TransferStep.State
    let look: PadLook

    var body: some View {
        HStack(spacing: 14) {
            StepSign(state: state, look: look).frame(width: 20).accessibilityHidden(true)
            Text(verbatim: title).font(.subheadline.weight(state == .now ? .medium : .regular)).foregroundStyle(state == .next ? Color.secondary : Color.primary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(verbatim: end).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
        }
        .frame(minHeight: 48).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
        .accessibilityElement(children: .combine).accessibilityValue(Text(LocalizedStringKey(state == .done ? "Done" : state == .now ? "Running" : "Waiting")))
    }
}
