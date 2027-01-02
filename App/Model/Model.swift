import SwiftUI
import UIKit
import Network
import Combine
import GarlicCore

/// Everything the pages show, and everything they can ask for.
///
/// This file only holds what the app remembers. What it does with it is in the files
/// next to this one: the GarlicSaves account, the PS5s, the work, and the saves.
@MainActor final class Model: ObservableObject {
    // MARK: Where things are kept

    /// The private folder of this app. Nothing in it shows in the Files app.
    let home: URL
    var workFolder: URL { home.appendingPathComponent("Work", isDirectory: true) }
    var downloadsFolder: URL { home.appendingPathComponent("Downloads", isDirectory: true) }
    var ps5Folder: URL { home.appendingPathComponent("PS5s", isDirectory: true) }
    /// Files that are only needed while something is made from them.
    var stagingFolder: URL { home.appendingPathComponent("Staging", isDirectory: true) }
    var lineFile: URL { home.appendingPathComponent("work.json") }
    var accountsFile: URL { home.appendingPathComponent("accounts.json") }
    var usersFile: URL { home.appendingPathComponent("ps5-users.json") }
    var logFile: URL { home.appendingPathComponent("log.json") }
    /// What people see in the Files app.
    let shelves: SaveShelves
    let backupShelf: GameBackups
    /// What people wrote about their saves, and what is in them.
    let library = SaveLibraryStore()

    // MARK: GarlicSaves

    @Published var signIn: SignIn?
    var garlic: GarlicSaves
    @Published var garlicAccount: GarlicAccount?
    @Published var checkingAccount = false
    /// GarlicSaves does not take the sign-in any more.
    @Published var signInRefused = false
    @Published var signInCode: SignInCode?
    @Published var signingIn = false
    @Published var signInProblem: String?
    var accountDate: Date?
    var accountTask: Task<Void, Never>?
    var signInTask: Task<Void, Never>?

    @Published var numbers: GarlicNumbers?
    @Published var askingNumbers = false
    @Published var numbersFailed = false
    /// Many saves wait for each PS5.
    @Published var crowded = false
    var numbersDate: Date?
    var numbersTask: Task<Void, Never>?

    // MARK: PSN accounts

    @Published var accounts = AccountBook()
    @Published var accountsProblem: String?

    // MARK: PS5s

    /// The PS5s that answered the last time somebody looked.
    @Published var located: [NearbyPS5] = []
    @Published var selectedConsole: NearbyPS5?
    @Published var searching = false
    @Published var searchWords = "Not searched yet"
    @Published var typedAddress = ""
    var searchTask: Task<Void, Never>?
    var searchLoop: Task<Void, Never>?
    var nextSearch = Date.distantPast
    var lastWideSearch = Date.distantPast
    /// When a PS5 answered last, or somebody asked for one.
    var waitingSince = Date()
    /// It did not answer for five minutes. Nobody searches until somebody needs it.
    @Published var searchStopped = false
    /// How often the paired PS5 did not answer in a row.
    var missed = 0
    /// The PS5's games from the last time it was connected, by PS5.
    var knownGames: [String: [String]] = [:]

    // MARK: Between this iPad and the PS5. What happens there is in Transfers.swift.

    @Published var transferring = false
    @Published var transferKind: TransferKind?
    @Published var transferProblem: PlainProblem?
    /// The person pressed Stop.
    @Published var transferStopped = false
    /// Goes up when a window has to open by itself.
    @Published var transferCalls = 0
    /// What is going on, in words for people.
    @Published var transferStep = ""
    /// Everything that is going on, for Details.
    @Published var transferLines: [LogLine] = []
    /// The packed saves of the upload that is running.
    var uploadFolder: URL?
    @Published var getPhase = GetPhase.start
    @Published var getStep = 0
    @Published var getWantsPower = false
    @Published var getGames: [GetGame] = []
    @Published var downloadEntries: [PS5Game] = []
    /// The ones that were imported since the PS5 connected. It does not give them a second time.
    @Published var importedEntries: Set<UInt32> = []
    /// The users of the PS5, as of the last time it was connected.
    @Published var consoleUsers: [PS5User] = []
    /// Encrypted saves were picked or dropped.
    @Published var importQuestion: ImportQuestion?
    /// Everything that arrived since the last start.
    @Published var sessionDownloads: Set<UUID> = []
    @Published var transferHardware: UInt32 = 3
    @Published var sendPhase = SendPhase.idle
    @Published var sendConnected = false
    @Published var sendSubject: SendSubject?
    @Published var nextTransfers: [NextTransfer] = []
    let transferCounter = TransferCounter()
    let transferTime = BackgroundTime()
    var transferTask: Task<Void, Never>?
    var chosenGames: Set<UInt32>?
    var finishGetting: Bool?
    var gotBefore: Int64 = 0
    /// The doors the PS5 can see before an upload begins.
    var porch: Task<PS5Transfers.Porch?, Never>?
    var closingPorch: Task<Void, Never>?
    /// The upload window is open, or its saves are being encrypted.
    var wantsPorch = false { didSet { if wantsPorch != oldValue { tendPorch() } } }
    /// What the PS5 did in front of those doors.
    @Published var porchNews: LinkPorch.News?

    // MARK: Saves

    /// Untouched saves from the PS5.
    @Published var downloads: [PS5File] = [] { didSet { forgetLists() } }
    /// What GarlicSaves makes of them.
    @Published var line = WorkLine() { didSet { forgetLists() } }
    /// The keys of other versions of a game, by game ID.
    @Published var regionKeys: [String: Data] = [:]
    /// The list of saves could not be read, so it must not be written either.
    var lineLost = false
    var librarySavesCache: [LibrarySave]?
    /// The sorted games, until something about them changes. Names are other ones in privacy mode.
    var gamesCache: (hidden: Bool, games: [GameEntries])?
    private var watching: Set<AnyCancellable> = []
    func forgetLists() { librarySavesCache = nil; gamesCache = nil }
    /// Decrypted saves as they were before, newest first.
    @Published var backups: [GameBackup] = []
    /// Files are on their way into the folders of the Files app.
    @Published var shelving = false
    @Published var saveExport: SaveExportRequest?
    /// Exports that are ready. The share window opens once nothing else is in front.
    @Published var readyExports: [SaveExportRequest] = []
    /// What the share window of the editor holds right now.
    var sharedFolder: URL?
    /// Exports and imports, step by step.
    let localJob = LocalJobStore()
    /// Backups of whole games on GarlicSaves.
    let cloud = CloudStore()
    /// Copies what was picked in the Files app.
    var importTask: Task<Void, Never>?
    var pickingFiles = false
    /// Exports that are being made.
    @Published var offering = 0
    /// A shared save is on its way.
    var gettingShared = false
    /// What temporary files take, for the storage page.
    @Published var tempBytes: Int64 = 0
    @Published var fileNotice: FileNotice?

    // MARK: Work

    /// Something for GarlicSaves is asked for or under way. Everything else goes on beside it.
    @Published var busy = false
    /// The jobs in the order they are done. Empty after the app was closed: what is open then waits for somebody.
    @Published var queue: [UUID] = []
    /// What was asked for and is not over yet.
    @Published var errands: [Errand] = []
    /// The saves all of that is about.
    @Published var locked: Set<UUID> = []
    /// Goes up with everything that is asked for, so that the pages can put their ticks away.
    @Published var asked = 0
    /// Files that are packed, copied or changed on this iPad.
    @Published var filing = 0
    var errandTasks: [UUID: Task<(any Error)?, Never>] = [:]
    var waiters: [UUID: Waiter] = [:]
    /// Somebody tapped Stop, so what is left of them goes, too.
    var stopped: Set<UUID> = []
    /// They go before the others that wait.
    var early: Set<UUID> = []
    var worker: Task<Void, Never>?
    var runner: WorkRunner?
    /// Somebody takes something out of the queue, so nothing begins meanwhile.
    var holding = 0
    var timed = false
    let lane = Lane()
    var fileTasks: [UUID: Task<Void, Never>] = [:]
    /// What the window of an export or an import shows.
    var fileWork: UUID?
    @Published var status = "Ready" { didSet { if status != "Ready" { log("App", status) } } }
    /// The last failure in plain words, until it is dismissed or work runs again.
    @Published var problem: PlainProblem?
    /// It went wrong while saves were made ready for an upload.
    var problemIsUpload = false
    /// Somebody stopped that.
    var readyingStopped = false
    @Published var finishedWork: FinishedWork?
    /// The saves of the work that is running, or that ran last.
    @Published var workRun: WorkRun?
    /// Saves that are made ready, and how many of them.
    var gathering = 0
    /// What was said about it, for Details.
    @Published var workLines: [LogLine] = []
    let workProgress = WorkProgressStore()
    let workTime = BackgroundTime()
    /// iPadOS ended the work, not the person.
    var timeRanOut = false
    /// Jobs that go on by themselves once they can.
    var interrupted: [UUID] = [] { didSet { if interrupted.isEmpty { stopWatchingNetwork() } } }
    var attempts = 0
    var network: NWPathMonitor?
    var wasOffline = false

    // MARK: Settings

    @Published var switches = Switches.load() {
        didSet {
            switches.keep()
            if switches.notify, !oldValue.notify { FinishedNotice.requestPermission() }
            if switches.findPS5 != oldValue.findPS5 { watchForPS5() }
            updateScreenLock()
        }
    }
    @Published var looks = Looks.load() { didSet { looks.keep() } }
    @Published var logLines: [LogLine] = []
    var logTask: Task<Void, Never>?
    var foreground = false

    // MARK: Opening the app

    init() {
        let files = FileManager.default
        home = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("GarlicTransfer", isDirectory: true)
        let documents = files.urls(for: .documentDirectory, in: .userDomainMask)[0]
        shelves = SaveShelves(documents: documents, home: home)
        backupShelf = GameBackups(documents: documents, home: home)
        let saved = SavedSignIn.load()
        signIn = saved
        garlic = GarlicSaves(signIn: saved)
        if UICheckSeed.active { do { try UICheckSeed.write(home, files.urls(for: .documentDirectory, in: .userDomainMask)[0]) } catch { Chain.note("WRONG seed \(error)") } }
        try? Disk.makeFolder(home)
        // Nothing in there was ever the only copy.
        let left = TempFiles.all(home, but: [CloudStore.used(home)].compactMap { $0 }, start: true)
        if !left.isEmpty { Task.detached(priority: .utility) { TempFiles.remove(left) } }

        logLines = (try? Data(contentsOf: logFile)).flatMap { try? JSONDecoder().decode([LogLine].self, from: $0) } ?? []
        openLine()
        regionKeys = RegionKeys.load(home)
        openAccounts()
        openUsers()
        downloads = PS5Transfers.downloads(in: downloadsFolder)
        LastCopied.keep(downloads)
        library.load(from: home)
        UICheckSeed.animate(workProgress)
        library.objectWillChange.sink { [weak self] in self?.gamesCache = nil }.store(in: &watching)
        GameRegions.shared.objectWillChange.sink { [weak self] in self?.gamesCache = nil }.store(in: &watching)
        NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.watchForPS5() }.store(in: &watching)
        typedAddress = UserDefaults.standard.string(forKey: LastPS5.address) ?? ""
        log("App", "Opened")
        cloud.open(self)
        // An upload that was never finished does not come back after a day.
        dropPassing(before: Date().addingTimeInterval(-86_400))
        let known = Set(line.items.map(\.id)).union(downloads.map(\.id))
        guard !lineLost else { return }
        library.prune(known)
        Task { [shelves] in
            try? await shelves.prepare()
            await shelves.keepOnly(known)
        }
    }

    /// The app comes to the front, or leaves it.
    func setForeground(_ active: Bool) {
        foreground = active
        updateScreenLock()
        watchForPS5()
        // iPadOS takes the network away from an app that sleeps, so the doors are opened again.
        if active || !working { tendPorch(again: true) }
        guard active else { return }
        tidyLog()
        refreshLibrary()
        Task {
            await lookForBackups()
            measureStorage()
            await checkAccount(force: signInRefused, age: 600)
            await cloud.checkAccess()
            // The network needs a moment, too.
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            carryOn()
            await cloud.goOn()
        }
    }

    var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

    func updateScreenLock() { UIApplication.shared.isIdleTimerDisabled = foreground && switches.keepAwake && (working || filing > 0 || cloud.alone) }

    func notify(_ title: String, _ words: String) {
        if switches.notify { FinishedNotice.post(title: title, body: words) }
    }
}
