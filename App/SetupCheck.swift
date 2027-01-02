import SwiftUI
import SafariServices
import UIKit
import GarlicCore

/// One thing that has to be right before saves can go between the PS5 and this iPad.
struct SetupFact: Identifiable {
    enum Mark { case checking, good, note, bad }
    enum Fix { case permissions, signIn, pair }
    let id: String
    var title: String
    var detail = ""
    var mark = Mark.checking
    var fix: Fix?
}

/// Looks at everything a transfer needs, one after the other, and says what to do about it.
@MainActor final class SetupChecker: ObservableObject {
    @Published private(set) var facts: [SetupFact] = []
    @Published private(set) var running = false

    private func check(_ id: String, _ doing: String, _ work: () async -> SetupFact) async {
        guard !Task.isCancelled else { return }
        facts.append(SetupFact(id: id, title: doing))
        let result = await work()
        if let index = facts.firstIndex(where: { $0.id == id }) { facts[index] = result }
    }
    private func fact(_ id: String, _ mark: SetupFact.Mark, _ title: String, _ detail: String, fix: SetupFact.Fix? = nil) -> SetupFact {
        SetupFact(id: id, title: title, detail: detail, mark: mark, fix: fix)
    }

    func run(_ model: Model) async {
        guard !running else { return }
        running = true
        defer { running = false }
        facts = []
        let hidden = UserDefaults.standard.bool(forKey: "privacyMode")
        let known = model.selectedConsole?.address ?? UserDefaults.standard.string(forKey: LastPS5.address)
        let routes = LinkNetwork.routes(), route = known.flatMap(LinkNetwork.parse).flatMap { console in routes.first { $0.reaches(console) } } ?? routes.first

        await check("network", "Checking your network") {
            guard let route else { return fact("network", .bad, "This \(Here.device) is not on a home network", "Connect it to the same Wi-Fi or router as your PS5.") }
            return fact("network", .good, "This \(Here.device) is on your home network", hidden ? "" : LinkNetwork.text(route.local))
        }
        guard route != nil else { return }

        var console = model.selectedConsole
        await check("ps5", "Asking your PS5") {
            // A running transfer proves it better than a question.
            if model.transferring { return fact("ps5", .good, "Your PS5 is connected", "It is busy with this \(Here.device).") }
            var found: [NearbyPS5] = []
            if let known { found = (try? await PS5Finder.find(only: known, patience: 2)) ?? [] }
            if found.isEmpty { found = (try? await PS5Finder.find(first: known)) ?? [] }
            guard let answer = found.first(where: { $0.host == console?.host }) ?? found.first else {
                console = nil
                return fact("ps5", .bad, "No PS5 answers", "Turn your PS5 on. It has to be on the same network as this \(Here.device), not on a guest network. If it is, allow this app to use the local network.", fix: .permissions)
            }
            console = answer
            return fact("ps5", .good, "Your PS5 answers", PS5Name.shown(answer.name, privacy: hidden) + (answer.version.map { ", " + $0 } ?? ""))
        }
        if let console {
            await check("pairing", "Checking its pairing") {
                console.isPaired ? fact("pairing", .good, "Your PS5 is paired", "Pairing again is only needed if the PS5 does not recognise the user.")
                    : fact("pairing", .bad, "Your PS5 is not paired", "Pair it once with the user your saves belong to.", fix: .pair)
            }
            await check("list", "Checking its list of saves") {
                PS5Memory.exists(console.host, in: model.ps5Folder) ? fact("list", .good, "The app has the list of your PS5's saves", "The list is needed to upload saves.")
                    : fact("list", .note, "The app does not have the list of your PS5's saves yet", "Import your saves once before you upload any.")
            }
        }
        await check("six", "Checking your network's addresses") {
            route?.linkLocal == nil ? fact("six", .note, "Your network has no IPv6", "Most PS5s work without it. Some newer ones, such as the PS5 Pro, may not accept saves. Your router may have a setting to turn it on.")
                : fact("six", .good, "Newer PS5s can reach this \(Here.device) too", route?.global == nil ? "Over IPv6" : "Over IPv6, in two ways")
        }
        await check("account", "Asking GarlicSaves") {
            await model.checkAccount(force: true)
            switch model.accountState {
            case .confirmed: return fact("account", .good, "You are signed in to GarlicSaves", model.hasPriority ? "With Priority" : "Without Priority")
            case .signedOut, .refused: return fact("account", .bad, "You are not signed in to GarlicSaves", "GarlicSaves creates the keys for your PS5, and decrypts and encrypts your saves.", fix: .signIn)
            case .checking, .silent: return fact("account", .bad, "GarlicSaves does not answer", "Check your internet connection, or try again in a few minutes.")
            }
        }
        if model.signedIn {
            await check("queue", "Checking its queue") {
                await model.refreshNumbers(force: true)
                if let obstacle = model.keyObstacle { return fact("queue", .bad, "The free queue is closed", obstacle) }
                if let obstacle = model.queueObstacle { return fact("queue", .note, "The free queue is full", obstacle + " Imports from your PS5 still work.") }
                guard let numbers = model.numbers, !model.numbersFailed else { return fact("queue", .note, "GarlicSaves did not send its status", "It may still work.") }
                let words = "\(numbers.waiting) jobs waiting, \(numbers.workers) PS5s available"
                switch GarlicQueue.load(numbers, priority: model.hasPriority) {
                case .fine, nil: return fact("queue", .good, "GarlicSaves is available", words)
                case .busy: return fact("queue", .note, "GarlicSaves is busy", words + ". Connecting to your PS5 may take longer.")
                case .tooMuch: return fact("queue", .bad, "GarlicSaves is too busy", words + ". Your PS5 would not wait that long. Try again later.")
                case .nobody: return fact("queue", .bad, "No PS5 of GarlicSaves is working", "Try again later.")
                }
            }
        }
        await check("room", "Checking your storage") {
            let place = URL(fileURLWithPath: NSHomeDirectory()), free = (try? place.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
            return free < 5_000_000_000 ? fact("room", .note, "Only \(model.size(free)) free on this \(Here.device)", "The app keeps the original, the decrypted and the encrypted copy of a save. Large games need several times their size.")
                : fact("room", .good, "There is enough free storage", "\(model.size(free)) free")
        }
    }

    var words: String {
        let bad = facts.filter { $0.mark == .bad }.count, notes = facts.filter { $0.mark == .note }.count
        if bad > 0 { return bad == 1 ? "One thing needs your attention" : "\(bad) things need your attention" }
        return notes > 0 ? "Ready, with a note" : "Everything is ready"
    }
}

/// What was looked at so far, one below the other.
@MainActor private struct SetupFacts: View {
    @Environment(\.openURL) private var openURL
    @ObservedObject var checker: SetupChecker
    let look: PadLook
    let signIn: () -> Void
    let pair: () -> Void
    var inset: CGFloat = 0

    @ViewBuilder private func mark(_ mark: SetupFact.Mark) -> some View {
        switch mark {
        case .checking: ProgressView().controlSize(.small)
        case .good: Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Tone.green)
        case .note: Image(systemName: "info.circle").font(.system(size: 15)).foregroundStyle(.secondary)
        case .bad: Image(systemName: "exclamationmark.triangle").font(.system(size: 15)).foregroundStyle(Tone.orange)
        }
    }
    @ViewBuilder private func button(_ fix: SetupFact.Fix) -> some View {
        switch fix {
        case .permissions: PillButton(title: "Open This App's Permissions", look: look) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
        case .signIn: PillButton(title: "Sign In", look: look, action: signIn)
        case .pair: PillButton(title: "Go to My PS5", look: look, action: pair)
        }
    }
    private func row(_ fact: SetupFact) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            StepMark { mark(fact.mark) }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: fact.title).font(.callout).foregroundStyle(fact.mark == .checking ? Color.secondary : Color.primary)
                if !fact.detail.isEmpty { Text(verbatim: fact.detail).font(.footnote).foregroundStyle(.secondary) }
                if let fix = fact.fix { button(fix).padding(.top, 6) }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.padding(.horizontal, inset).padding(.vertical, 7).frame(minHeight: 50, alignment: .center)
            .overlay(alignment: .top) { if fact.id != checker.facts.first?.id { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, inset) } }
    }
    var body: some View { VStack(spacing: 0) { ForEach(checker.facts) { row($0) } } }
}

/// The check as a page of the settings.
@MainActor struct SetupPage: View {
    @ObservedObject var model: Model
    let look: PadLook
    let signIn: () -> Void
    let pair: () -> Void
    @StateObject private var checker = SetupChecker()

    var body: some View {
        SettingsColumn(title: "Check My Setup", look: look) {
            Text(verbatim: checker.running ? "Checking…" : checker.words).font(.title3.weight(.semibold)).padding(.horizontal, 4)
            SettingCard(look: look) { SetupFacts(checker: checker, look: look, signIn: signIn, pair: pair, inset: 18) }
            PillButton(title: "Check Again", look: look) { Task { await checker.run(model) } }.disabled(checker.running)
            ErrorCodeField(look: look).padding(.top, 10)
        }
        .task { await checker.run(model) }
    }
}

/// The same check in a window, opened from the PS5 at the top of the pages.
@MainActor struct SetupWindow: View {
    @ObservedObject var model: Model
    let look: PadLook
    let signIn: () -> Void
    let pair: () -> Void
    let close: () -> Void
    @StateObject private var checker = SetupChecker()

    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: "Check My Setup", close: close) {
                IconButton(symbol: "arrow.clockwise", name: "Check Again") { Task { await checker.run(model) } }.disabled(checker.running)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: checker.running ? "Checking…" : checker.words).font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 10)
                    Rectangle().fill(look.line).frame(height: 1)
                    SetupFacts(checker: checker, look: look, signIn: signIn, pair: pair)
                }.padding(.horizontal, 26).padding(.bottom, 12)
            }
            ErrorCodeField(look: look).padding(.horizontal, 26).padding(.top, 14)
            PillButton(title: "Done", look: look, height: ButtonHeight.main, wide: true, action: close).padding(.horizontal, 26).padding(.top, 14).padding(.bottom, 20)
        }
        .background(look.raised.ignoresSafeArea())
        .task { await checker.run(model) }
        .modifier(WindowSize())
    }
}

/// Explains the code a PS5 shows when something goes wrong. The page of GarlicSaves for it opens inside the app.
struct ErrorCodeField: View {
    let look: PadLook
    @State private var text = ""
    @State private var page: Page?
    @FocusState private var typing: Bool
    private struct Page: Identifiable { let id: URL }

    private var place: URL? { PS5ErrorCode.read(text).flatMap(PS5ErrorCode.page) }
    private func explain() {
        guard let place else { return }
        typing = false
        page = Page(id: place)
    }
    var body: some View {
        HStack(spacing: 10) {
            TextField("Error code on your PS5, such as CE-108255-1", text: $text).font(.subheadline).textInputAutocapitalization(.characters).autocorrectionDisabled().submitLabel(.go)
                .focused($typing).onSubmit(explain).padding(.horizontal, 18).frame(minHeight: ButtonHeight.normal).background(Capsule().fill(look.soft.opacity(0.7)))
                .accessibilityLabel(Text("Error code on your PS5"))
            PillButton(title: "Explain", look: look, action: explain).fixedSize().disabled(place == nil)
        }
        .sheet(item: $page) { WebPage(url: $0.id).ignoresSafeArea() }
    }
}
private struct WebPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ page: SFSafariViewController, context: Context) {}
}
