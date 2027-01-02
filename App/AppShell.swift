import SwiftUI
import GarlicCore

@main struct GarlicTransferApp: App {
    @UIApplicationDelegateAdaptor(UICheckDelegate.self) private var uiCheckDelegate
    @StateObject private var model = Model()

    var body: some Scene {
        WindowGroup {
            AppShell(model: model, library: model.library).modifier(OwnTextSize()).preferredColorScheme(model.looks.mode.scheme)
        }
        // iPadOS brought something to the cloud, or back, while the app was asleep.
        .backgroundTask(.urlSession(CloudMover.name)) { await wake() }
    }
    @MainActor private func wake() async { await model.cloud.woke() }
}

/// The text size of the settings, on top of the one of iPadOS.
private struct OwnTextSize: ViewModifier {
    @AppStorage("ipadTextScale") private var offset = 0.0
    @Environment(\.dynamicTypeSize) private var system

    func body(content: Content) -> some View {
        let sizes = DynamicTypeSize.allCases, base = sizes.firstIndex(of: system) ?? 3
        content.dynamicTypeSize(sizes[max(0, min(sizes.count - 1, base + Int(offset.rounded())))])
    }
}

/// The windows that open over the pages. There is one at a time; the next one waits
/// until the last one is gone.
private enum AppWindow: Identifiable {
    case get, send, work, setup, local, status, activity, cloud, cloudJob
    /// With what happens once the saves are ready.
    case account(HandoffDraft, (@MainActor (Set<UUID>) -> Void)?)
    /// Starts with this game, or with any.
    case region(String?)
    /// A shared save of another region needs the key of the user's own one.
    case key(SharedImport, edit: Bool)
    /// With a save, only that one is ticked when something comes back.
    case facts(SaveEntry), backups(String, UUID?)
    case pickFiles
    case replace(UUID, SaveFile), newFiles(UUID)

    var id: String {
        switch self {
        case .get: return "get"
        case .send: return "send"
        case .region: return "region"
        case .work: return "work"
        case .setup: return "setup"
        case .local: return "local"
        case .status: return "status"
        case .activity: return "activity"
        case .cloud: return "cloud"
        case .cloudJob: return "cloud job"
        case .account(let draft, _): return "account" + draft.id.uuidString
        case .key(let shared, _): return "key" + shared.place.path
        case .facts(let entry): return "facts" + entry.id.uuidString
        case .backups(let game, let save): return "backups" + game + (save?.uuidString ?? "")
        case .pickFiles: return "pick"
        case .replace(let copy, let file): return copy.uuidString + file.path
        case .newFiles(let copy): return "new" + copy.uuidString
        }
    }
}

/// The app: its pages, its windows, and what happens after one job is done.
@MainActor private struct AppShell: View {
    @ObservedObject var model: Model
    @ObservedObject var library: SaveLibraryStore
    @AppStorage("downloadGameCovers") private var covers = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    @StateObject private var community = CommunityStore()
    @StateObject private var editors = EditorStore()
    @State private var page = PadPage.games
    @State private var settingsPage = SettingsPage.appearance
    @State private var settingsPath: [SettingsPage] = []
    /// Another page led to one page of the settings, so a narrow window starts with it.
    @State private var settingsDirect = false
    @State private var window: AppWindow?
    @State private var nextWindow: AppWindow?
    /// The next window was not asked for by a tap, but because the PS5 needs somebody.
    @State private var nextCalled = false
    /// A window is on the screen, also while it still goes away.
    @State private var shown = false
    @State private var editing: EditorRequest?
    @State private var question: AppQuestion?
    /// The PS5 status and the activity are not windows of their own. They hang below their buttons.
    @State private var dashboard = false
    @State private var activity = false
    @State private var width: CGFloat = 1000
    /// The cover that glides when a game opens or closes. The shell does not watch it.
    @State private var flight = CoverFlight()

    // MARK: Colours

    private var look: PadLook { model.looks.colours(scheme, covers: covers) }
    private var style: LibraryStyle { LibraryStyle(accent: look.accent, button: look.button, surface: look.raised, background: look.ground, covers: covers) }

    // MARK: Windows

    /// Something else is in front that the next window has to wait for.
    private var covered: Bool {
        window != nil || dashboard || activity || editing != nil || question != nil || model.importQuestion != nil || model.saveExport != nil || model.fileNotice != nil
    }
    private func open(_ next: AppWindow) {
        guard covered else { window = next; return }
        nextCalled = false
        nextWindow = next
        window = nil
        dashboard = false
        activity = false
        openWaiting()
    }
    /// The share window comes once the window of the export is gone.
    private func offerExport() {
        guard !covered, !model.readyExports.isEmpty else { return }
        model.saveExport = model.readyExports.removeFirst()
    }
    /// The PS5 status, below its button where there is one.
    private func showStatus() {
        switch page {
        case .games, .game, .community: if width >= 700, window == nil { dashboard = true } else { open(.status) }
        case .log, .settings, .console, .storage: open(.status)
        }
    }
    /// The last window needs a moment to go. The system drops a window that comes too early.
    private func openWaiting() {
        Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            // When much else runs, the last one needs longer.
            for _ in 0..<15 where shown && window == nil { try? await Task.sleep(nanoseconds: 200_000_000) }
            closed()
        }
    }
    private func closed() {
        // The upload window forgets its games only when nothing is on its way.
        if window == nil, !model.transferring, !model.readying, model.transferProblem == nil, !comeBack, nextWindow == nil { choice = SendChoice() }
        offerExport()
        guard !covered else { return }
        guard let next = nextWindow else { return nextTransfer() }
        nextWindow = nil
        // By now the PS5 may be done without help.
        if !nextCalled || model.transferring || model.transferProblem != nil { window = next }
    }
    /// A transfer needs somebody. Other windows are finished first, the editor always.
    private func called() {
        let next = lastKind == .send ? AppWindow.send : lastKind == .get ? .get : nil
        if lastKind == .pair { if !covered { openSettings(.console) }; return }
        guard let next, window?.id != next.id else { return }
        // The upload window has a window of its own for looking at the PS5.
        if case .send = window, lastKind == .get { return }
        guard covered else { window = next; return }
        nextCalled = true
        nextWindow = next
        dashboard = false
        activity = false
    }
    @State private var lastKind: TransferKind?
    private func showTransfer() {
        if model.transferKind == .pair || (model.transferProblem != nil && lastKind == .pair) { openSettings(.console) } else { open(lastKind == .send ? .send : .get) }
    }

    /// What was asked for while the PS5 did something else. Its window asks before anything starts.
    private func nextTransfer() {
        guard !covered, !comeBack, nextWindow == nil, !model.transferring, !model.readying, model.transferProblem == nil, !model.nextTransfers.isEmpty else { return }
        switch model.nextTransfers.removeFirst().kind {
        case .get: importFromPS5()
        case .send(let choice): send(choice)
        }
    }
    /// The PS5 does one thing at a time.
    private func later(_ next: NextTransfer.Kind) -> AppQuestion {
        let now = model.transferKind == .get ? "the Import" : model.transferKind == .pair ? "Pairing" : "the Upload", title: String
        switch next {
        case .get: title = "Import After \(now)?"
        case .send: title = model.transferKind == .get || model.transferKind == .pair ? "Upload After \(now)?" : "Upload These Next?"
        }
        return AppQuestion(title: title, message: "Your PS5 does one thing at a time. The app asks you again before it starts.", answers: [
            .init(title: "Add to the Queue", detail: "Activity shows what comes next") { model.queue(next) }])
    }

    // MARK: Encrypting, and what comes after it

    /// The upload window was hidden while its saves were being made ready.
    @State private var comeBack = false
    @State private var choice = SendChoice()

    /// Encrypts for the account each save came from. Without a known one, it asks who they are for.
    private func encryptForOwners(_ ids: Set<UUID>, then: @escaping @MainActor (Set<UUID>) -> Void) {
        let owners = ids.reduce(into: [UUID: String]()) { all, id in all[id] = model.originalAccount(of: [id]) }
        guard owners.count == ids.count else { return open(.account(HandoffDraft(saves: ids), then)) }
        model.encrypt(owners, start: true, then: then)
    }
    /// The page stays where it is, and the save is encrypted first when it has to be.
    private func exportEncrypted(_ entry: SaveEntry) {
        if let ready = entry.result, entry.step != .encrypt { return model.exportResult(ready.id) }
        guard let copy = entry.editable, model.canDecrypt else { return }
        encryptForOwners([copy.id]) { ready in if let one = ready.first { model.exportResult(one) } }
    }

    // MARK: Uploading

    private func importFromPS5() {
        if model.transferring, model.transferKind != .get { question = later(.get); return }
        model.dismissTransfer()
        open(.get)
    }
    private func send(_ next: SendChoice) {
        if model.transferring || model.readying {
            // The same games again: that is the upload that is on its way.
            if model.transferKind == nil || model.transferKind == .send, next.games == choice.games { open(.send) } else { question = later(.send(next)) }
            return
        }
        if model.sendPhase == .sent { model.dismissTransfer() }
        choice = next
        open(.send)
    }
    /// The upload window, with saves that are ready for it now.
    private func send(ready: Set<UUID>) {
        guard let version = model.version(with: ready) else { return }
        // A shared save is a save of its game now.
        if page == .community { page = .game(version.game) }
        send(SendChoice(version))
    }
    // MARK: Pages

    private func openSettings(_ next: SettingsPage) {
        settingsPath = []
        settingsPage = next
        settingsDirect = true
        page = .settings
    }
    private func go(_ next: PadPage) {
        switch next {
        case .console: openSettings(.console)
        case .storage: openSettings(.storage)
        default:
            settingsDirect = false
            switch (page, next) {
            case (.games, .game): withAnimation(Motion.open) { page = next }
            case (.game(let id), .games):
                flight.goBack(from: id)
                withAnimation(Motion.open) { page = next }
            default: page = next
            }
        }
    }
    /// A shared save on its way into the app. One of another region needs a key first, when the app knows none.
    private func bring(_ shared: SharedImport, edit: Bool) {
        guard shared.moves, model.regionKeys[shared.game] == nil else { return take(shared, edit: edit, nil) }
        // Its files are temporary ones, and somebody may look for a save for a while.
        model.pickingFiles = true
        Task {
            await model.findKey(shared.game)
            if model.regionKeys[shared.game] != nil { take(shared, edit: edit, nil) } else { open(.key(shared, edit: edit)) }
        }
    }
    private func take(_ shared: SharedImport, edit: Bool, _ key: KeySource?) {
        if edit { model.keepShared(shared, key: key) { page = .game(shared.game) } } else { model.prepareShared(shared, key: key) { send(ready: $0) } }
        model.pickingFiles = false
    }
    // MARK: Opening a save

    /// The upload window comes once the editor is gone.
    private func leaveEditor(upload next: SendChoice) {
        editing = nil
        if model.transferring || model.readying {
            Task { try? await Task.sleep(nanoseconds: 700_000_000); send(next) }
            return
        }
        if model.sendPhase == .sent { model.dismissTransfer() }
        choice = next
        nextCalled = false
        nextWindow = .send
    }
    /// An encrypted save that is there already needs nothing from the pages.
    private func leaveEditor(export entry: SaveEntry) {
        if let ready = entry.result, entry.step != .encrypt { return model.exportResult(ready.id) }
        editing = nil
        Task { try? await Task.sleep(nanoseconds: 700_000_000); exportEncrypted(entry) }
    }
    /// Opens as soon as it is decrypted, if somebody still waits for it.
    @State private var openAfter: UUID?
    private func edit(_ copy: UUID, _ file: SaveFile) {
        guard let game = model.librarySaves().first(where: { $0.id == copy })?.gameID else { return }
        editing = EditorRequest(game: game, copy: copy, path: file.path)
    }
    private func openSave(_ entry: SaveEntry, _ path: String?) {
        if let copy = entry.editable { editing = EditorRequest(game: entry.gameID, copy: copy.id, path: path); return }
        if model.entryWork()[entry.id] != nil { open(.work); return }
        guard entry.step == .decrypt, let original = entry.original else {
            question = .notice("This Save Is Encrypted", "The app cannot open it. An upload signs it for your account if needed.")
            return
        }
        if let obstacle = model.decryptObstacle(entry) {
            question = .notice("This Save Is Encrypted", "It has to be decrypted before it can be opened. " + obstacle + ".")
            return
        }
        question = AppQuestion(title: "This Save Is Encrypted", message: "Decrypt \(entry.title) now? It opens as soon as it is ready. The original from your PS5 stays as it is.", answers: [
            .init(title: "Decrypt and Open") { openAfter = entry.id; model.decrypt([original.id], start: true) }])
    }
    /// Only opens by itself when nobody went somewhere else. Otherwise the page offers it.
    private func opened(_ work: FinishedWork) {
        guard let wanted = openAfter, let entry = model.gameEntries().flatMap(\.entries).first(where: { $0.id == wanted }), let copy = entry.editable, work.saves.contains(copy.id) else { return }
        openAfter = nil
        guard page == .game(entry.gameID), !covered || window?.id == AppWindow.work.id else { return }
        model.dismissFinishedWork()
        if window == nil { openSave(entry, nil) } else {
            window = nil
            Task { try? await Task.sleep(nanoseconds: 700_000_000); if !covered { openSave(entry, nil) } }
        }
    }
    private var actions: PadActions {
        PadActions(download: { importFromPS5() }, go: { go($0) }, region: { open(.region($0)) }, bring: { bring($0, edit: $1) }, signIn: { openSettings(.garlicSaves) }, dashboard: $dashboard, activity: $activity, showActivity: { open(.activity) }, showCloud: { open(.cloud) }, showCloudJob: { open(.cloudJob) }, checkSetup: { open(.setup) }, showTransfer: { showTransfer() }, showWork: { open(.work) },
                   pickFiles: { open(.pickFiles) },
                   send: { send($0) }, exportEncrypted: { exportEncrypted($0) },
                   open: { openSave($0, $1) }, edit: { edit($0, $1) }, replace: { open(.replace($0, $1)) }, newFiles: { open(.newFiles($0)) }, details: { open(.facts($0)) }, backups: { open(.backups($0, $1)) }, ask: { question = $0 })
    }
    @ViewBuilder private func content(_ page: PadPage) -> some View {
        switch page {
        case .games: GamesPage(model: model, library: library, look: look, style: style, actions: actions, flight: flight)
        case .game(let id): GamePage(model: model, library: library, editors: editors, gameID: id, look: look, style: style, actions: actions, flight: flight)
        case .community: CommunityPage(model: model, library: library, store: community, look: look, style: style, actions: actions)
        case .log: LogPage(model: model, look: look) { self.page = .games }
        case .settings, .console, .storage: settings
        }
    }
    private var settings: some View {
        SettingsView(model: model, look: look, page: $settingsPage, path: $settingsPath, showsPage: settingsDirect, back: { page = .games },
                     storage: { AnyView(StoragePage(model: model, library: library, look: look) { model.fillShelves() }) })
    }

    @ViewBuilder private func view(of window: AppWindow) -> some View {
        switch window {
        case .get: GetWindow(model: model, library: library, look: look) { self.window = nil }
        case .send:
            UploadWindow(model: model, look: look, choice: $choice, askWho: { ids in open(.account(HandoffDraft(saves: ids, thenUpload: true)) { send(ready: $0) }) }, hidWhilePreparing: { comeBack = true })
        case .work: WorkWindow(model: model, look: look) { self.window = nil }
        case .local: LocalJobWindow(model: model, store: model.localJob, look: look) { self.window = nil }
        case .status:
            DashboardWindow(model: model, look: look, hangs: false, pair: { openSettings(.console) }, signIn: { openSettings(.garlicSaves) }, check: { open(.setup) }, ask: { question = $0 }) { self.window = nil }.modifier(WindowSize())
        case .activity: ActivityWindow(model: model, progress: model.workProgress, library: library, cloud: model.cloud, look: look, hangs: false, actions: actions) { self.window = nil }.modifier(WindowSize())
        case .cloud: CloudImportWindow(model: model, cloud: model.cloud, look: look, showJob: { open(.cloudJob) }) { self.window = nil }
        case .cloudJob: CloudJobWindow(model: model, cloud: model.cloud, work: model.workProgress, look: look, openGame: { page = .game($0) }) { self.window = nil }
        case .setup:
            SetupWindow(model: model, look: look, signIn: { self.window = nil; openSettings(.garlicSaves) }, pair: { self.window = nil; openSettings(.console) }) { self.window = nil }
        case .region(let game): RegionWindow(model: model, look: look, start: game) { open(.work) }
        case .key(let shared, let edit):
            KeyWindow(model: model, look: look, game: shared.game, cancel: {
                self.window = nil
                model.pickingFiles = false
                TempFiles.remove([shared.place])
            }) { key in
                self.window = nil
                take(shared, edit: edit, key)
            }
        case .account(let draft, let then):
            ChooseAccountWindow(draft: draft, model: model, look: look) { ids, target in model.encrypt(ids, for: target, start: draft.thenUpload ? true : nil, then: then) }
        case .facts(let entry): SaveFacts(model: model, entry: entry, look: look) { self.window = nil }
        case .backups(let game, let save): BackupsWindow(model: model, library: library, cloud: model.cloud, game: game, only: save, look: look, showCloud: { open(.cloudJob) }) { self.window = nil }
        case .pickFiles: picker(folders: true) { model.importPicked($0) }
        case .replace(let copy, let file): picker { if let url = $0.first { model.replaceFile(file.path, of: copy, with: url) } }
        case .newFiles(let copy): picker { urls in if let file = urls.first { model.addNewFile(file, to: copy) { question = $0 } } }
        }
    }
    private func picker(folders: Bool = false, _ use: @escaping ([URL]) -> Void) -> some View {
        FilePicker(folders: folders) { urls in window = nil; if !urls.isEmpty { use(urls) } }.ignoresSafeArea()
    }

    /// Encrypted saves were picked. Only the person knows whether they are meant to stay like that.
    private var importQuestion: Binding<AppQuestion?> {
        Binding(get: {
            model.importQuestion.map { files in
                AppQuestion(id: files.id, title: files.files.count == 1 ? "This Save Is Encrypted" : "These Saves Are Encrypted", answers: [
                    .init(title: "Decrypt", detail: "To open and edit it here") { model.add(files, .decrypt) },
                    .init(title: "Keep Encrypted", detail: "To upload it without edits. It is signed for your account first") {
                        // They are here to be sent, so the upload window comes next. Whose they are does not matter before that.
                        model.add(files, .asTheyAre("")) { send(ready: $0) }
                    }], cancelled: { model.drop(files) })
            }
        }, set: { if $0 == nil { model.importQuestion = nil } })
    }

    private func prepareUICheck() async {
        guard UICheckSeed.active else { return }
        let kcd = "PPSA21705", screen = UICheckSeed.screen
        if screen == "start" { try? await Task.sleep(nanoseconds: 1_500_000_000); if ProcessInfo.processInfo.arguments.contains("-uiGet") { open(.get) }; return }
        if Chain.on {
            model.selectedConsole = Chain.console
            if screen == "import" {
                var bytes = Data(count: 1_048_576); bytes[0] = 2; bytes.replaceSubrange(0x800..<0x808, with: Data("pfsSKKey".utf8))
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("sdimg_playline7"); try? bytes.write(to: file)
                try? await Task.sleep(nanoseconds: 3_000_000_000); model.importPicked([file])
            }
            return
        }
        model.selectedConsole = UICheckSeed.console
        let onGame = ["game", "connected", "connectedwork", "trouble", "restore", "restoreplain", "gameold", "problem", "send", "sendnow", "sendold", "getting", "work", "worked", "failed", "paused", "steps", "sending", "sent", "stepsmany", "sendingmany", "region", "delete", "facts", "editor", "encrypt", "finished"]
        let settings: [String: SettingsPage] = ["settings": .appearance, "garlic": .garlicSaves, "accounts": .accounts, "console": .console, "storage": .storage, "oldcopies": .storage, "about": .about, "background": .background]
        let deep: [String: SettingsPage] = ["custom": .customTheme, "credits": .credits, "legal": .legal, "privacy": .document(.privacy), "terms": .document(.terms), "findid": .findAccountID]
        if onGame.contains(screen) { page = .game(kcd) }
        if screen == "community" { page = .community }
        model.knownGames[UICheckSeed.console.host] = [kcd, "PPSA21564", "PPSA14251"]
        if model.consoleUsers.isEmpty { model.consoleUsers = [PS5User(id: "0x1a2b3c4d", name: "Player One", uuid: nil, account: "81985529216486895")!] }
        if ProcessInfo.processInfo.arguments.contains("-twoUsers") { model.consoleUsers.append(PS5User(id: "0x2b3c4d5e", name: "Guest", uuid: nil, account: "1311768467463790320")!) }
        if screen == "activity" { open(.activity) }
        if screen == "queue" { model.uiCheckQueue(); open(.activity) }
        if screen == "logpage" { page = .log }
        if screen == "exporting" || screen == "importing" {
            let out = screen == "exporting"
            model.localJob.begin(LocalJob(kind: out ? .exporting : .importing, name: out ? "Kingdom Come: Deliverance II" : "KCD2 saves.zip", about: out ? "4 saves, 2 GB" : "1.4 GB", game: out ? kcd : nil,
                rows: out ? [.init(id: 0, title: "Kuttenberg, main quest", bytes: 522_190_848), .init(id: 1, title: "Before Trosky", bytes: 531_628_032), .init(id: 2, title: "Playline 2", bytes: 525_336_576), .init(id: 3, title: "Playline 3", bytes: 536_870_912)]
                    : [.init(id: 0, title: "Copying from Files", bytes: 1_503_238_553), .init(id: 1, title: "Unpacking"), .init(id: 2, title: "Checking the saves")]))
            let meter = model.localJob.meter(); _ = meter(out ? 1_260_000_000 : 850_000_000)
        }
        if let next = settings[screen] { openSettings(next) }
        if let next = deep[screen] { openSettings(next.home); settingsPath = next.path }
        if ProcessInfo.processInfo.arguments.contains("-otherFolder") { GameRegions.shared.learn([kcd: "PPSA20539"]) }
        await UICheckSeed.edit(model)
        Chain.note("symbols missing: \(EditorIcon.missing)")
        let saves = model.librarySaves()
        func edited() -> SaveEntry? { model.gameEntries().first { $0.id == kcd }?.tops.first { $0.edited != nil } }
        func pause() async { try? await Task.sleep(nanoseconds: 900_000_000) }
        switch screen {
        case "problem": model.uiCheckProblem()
        case "finished": model.finishedWork = FinishedWork(operation: .decrypt, saves: Set(saves.filter { $0.kind == .decrypted && $0.gameID == kcd }.map(\.id).prefix(1)))
        case "send": send(SendChoice(kcd))
        case "sendmany": var many = SendChoice(); many.games = [kcd, "PPSA14251"]; send(many)
        case "setup": open(.setup)
        case "select", "selectlist": NotificationCenter.default.post(name: .init("uiSelect"), object: nil)
        case "sendnow", "sendold":
            if let game = model.gameEntries().first(where: { $0.id == kcd }), let version = (screen == "sendnow" ? game.current.last : game.earlier.first) { send(SendChoice(version)) }
        case "work", "getting":
            model.uiCheckWork(upload: screen == "getting")
            if screen == "work" { open(.work) } else { if let version = model.gameEntries().first(where: { $0.id == kcd })?.current.last { choice = SendChoice(version); open(.send) } }
        case "worked", "failed":
            model.workRun = WorkRun(items: model.items.filter { $0.operation == .decrypt }.map(\.id)); open(.work)
        case "steps", "sending", "sent", "stepsmany", "sendingmany":
            choice = SendChoice(kcd); lastKind = .send; model.uiCheckTransfer(screen); open(.send)
        case "waitbar", "bar": lastKind = screen == "bar" ? .get : .send; model.uiCheckTransfer(screen)
        case "connecting", "power", "pick", "pickcovers", "pickmore", "copying", "closing", "arrived", "getproblem", "connect":
            lastKind = .get; model.uiCheckTransfer(screen); open(.get)
        case "dashboard": await pause(); dashboard = true
        case "connected", "connectedwork":
            lastKind = .get; model.uiCheckTransfer("pickmore")
            if screen == "connectedwork" { model.uiCheckWork(coming: true); await pause(); open(.work) }
        case "trouble": model.uiCheckTrouble(); open(.work)
        case "accounts": model.uiCheckGames()
        case "restore", "restoreplain":
            if screen == "restore", let version = model.gameEntries().first(where: { $0.id == kcd })?.versions.first(where: { $0.entries.contains { $0.edited != nil } }) {
                model.backUpNow(version) { _ in }
                repeat { await pause() } while model.filing > 0
            }
            open(.backups(kcd, nil))
        case "region": open(.region(nil))
        case "delete": if let entry = edited() { question = model.question(deleting: entry) }
        case "facts": if let entry = edited() { open(.facts(entry)) }
        case "editor": if let save = saves.first(where: { $0.kind == .decrypted && $0.slot == "sdimg_playline0" }) { editing = EditorRequest(game: kcd, copy: save.id, path: "playline0.whs") }
        case "encrypt": open(.account(HandoffDraft(saves: Set(saves.filter { $0.kind == .decrypted && $0.slot.contains("playline") }.map(\.id)), thenUpload: true), nil))
        case "resign": open(.region("PPSA14251"))
        case "communitysave":
            page = .community
            community.open(kcd, model: model); await pause()
            if let first = community.saves.first { community.chosen = first }
        default: break
        }
    }

    // MARK: Body

    private var pages: some View {
        PadRootView(model: model, page: page, look: look, showWork: { open(.work) }, showTransfer: { showTransfer() }, showStatus: { showStatus() }, ask: { question = $0 }, showLocal: { open(.local) }, showCloud: { open(.cloudJob) }, showGame: { page = .game($0) }) { content($0) }
            .overlay { CoverFlightView(flight: flight, look: look) }
            .environment(\.ask, AskAction { question = $0 })
            .onGeometryChange(for: CGFloat.self) { space in space.size.width } action: { value in width = value }
            .asks($question, look)
            .sheet(item: $model.saveExport, onDismiss: { model.cleanUp() }) { request in
                ShareWindow(file: request.file) { done in model.finishExport(request, done: done) }.presentationDetents([.medium, .large]).ignoresSafeArea()
            }
            .asks(importQuestion, look)
            .fullScreenCover(item: $editing, onDismiss: closed) { request in 
                EditorPage(model: model, library: library, store: editors, request: request, look: look, upload: { leaveEditor(upload: $0) }, encrypt: { leaveEditor(export: $0) }) { editing = nil }
                    .frame(maxWidth: ProcessInfo.processInfo.arguments.contains("-narrow") ? 375 : .infinity)
            }
            .asks(Binding(get: { model.fileNotice.map { .notice($0.title, $0.message, id: $0.id) } }, set: { if $0 == nil { model.fileNotice = nil } }), look)
    }
    var body: some View {
        // Kept apart, or the compiler gives up on one long expression.
        AnyView(pages.frame(maxWidth: ProcessInfo.processInfo.arguments.contains("-narrow") ? 375 : .infinity).task { await prepareUICheck() })
            .background { Color.clear.sheet(item: $window, onDismiss: { shown = false; closed() }) { window in view(of: window).tint(look.accent).modifier(AskRoom(look: look)).onAppear { shown = true } } }
            .tint(look.accent)
            .onChange(of: window?.id) { _, id in if UICheckSeed.active { Chain.note("window \(id ?? "none")") } }
            .onChange(of: model.finishedWork) { _, work in
                if let work, work.operation == .decrypt { opened(work) }
            }
            .onChange(of: model.readying) { _, readying in
                guard !readying else { return }
                if comeBack {
                    comeBack = false
                    // It shows what went wrong, too. Whoever stopped it knows that.
                    if !model.readyingStopped { open(.send) }
                } else if window == nil { closed() }
            }
            .onChange(of: model.transferring) { _, transferring in if !transferring { Task { try? await Task.sleep(nanoseconds: 700_000_000); nextTransfer() } } }
            .onChange(of: model.readyExports.count) { _, count in if count > 0, !covered { if shown { openWaiting() } else { offerExport() } } }
            .onReceive(model.localJob.becameLong) { _ in if !covered { window = .local } }
            .onReceive(model.localJob.$job.map { $0 == nil }.removeDuplicates()) { over in if over, window?.id == AppWindow.local.id { window = nil } }
            .onChange(of: covered) { _, covered in if !covered, nextWindow != nil || !model.readyExports.isEmpty || !model.nextTransfers.isEmpty { openWaiting() } }
            .onChange(of: model.transferKind) { _, kind in if let kind { lastKind = kind } }
            .onChange(of: model.transferCalls) { _, _ in called() }
            // The upload window does not come back by itself any more, so the PS5 has nobody to look for.
            .onChange(of: comeBack) { _, back in if !back, window?.id != AppWindow.send.id { model.wantsPorch = false } }
            .onChange(of: page) { _, page in
                openAfter = nil
                switch page {
                case .settings, .console, .storage: Task { await model.checkAccount() }
                default: break
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                model.setForeground(phase == .active)
                if phase == .background { model.keepLog(); model.cleanUp() }
                if phase == .active {
                    Task {
                        // Whatever somebody deleted in the Files app meanwhile goes first.
                        await model.forgetRemovedFolders()
                        model.fillShelves()
                    }
                    AppIconStore.shared.start()
                }
            }
    }
}
