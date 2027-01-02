import SwiftUI
import UIKit
import GarlicCore

/// The work the app does together with the PS5. There is one at a time, but the
/// rest of the app goes on: browsing, editing and exporting never have to wait.
enum TransferKind { case pair, get, send }

/// Something for the PS5 that was asked for while it did something else. Somebody has to do a few steps
/// at the PS5 for it, so the app asks before it starts.
struct NextTransfer: Identifiable {
    enum Kind { case get, send(SendChoice) }
    let id = UUID()
    let kind: Kind
    /// For its cover.
    let game: String?
    let title: String
}

/// Where getting saves is.
enum GetPhase { case start, connecting, choosing, copying, closing, arrived, ended }

/// Where sending saves is.
enum SendPhase { case idle, preparing, ready, sending, sent }

/// One game on its way from the PS5.
struct GetGame: Identifiable {
    enum State { case next, copying, done }
    let id: UInt32
    let titleID: String
    let size: Int64
    var state = State.next
}

/// What an upload is about, for its window and the bar.
struct SendSubject {
    struct Game: Identifiable {
        let id: UInt32
        let titleID: String
        /// The sizes in the order they go across.
        let sizes: [UInt64]
        var bytes: Int64 { Int64(clamping: sizes.reduce(0, +)) }

        func sent(_ done: Int64) -> Int {
            var left = done, count = 0
            for size in sizes {
                left -= Int64(clamping: size)
                guard left >= 0 else { break }
                count += 1
            }
            return count
        }
    }
    let games: [Game]
    let user: String
    /// The PS5 takes the games in an order of its own.
    var order: [UInt32] = []

    /// How much of one game went across.
    func done(_ game: Game, of total: Int64) -> Int64 {
        guard let place = order.firstIndex(of: game.id) else { return 0 }
        let before = order.prefix(place).reduce(Int64(0)) { sum, id in sum + (games.first { $0.id == id }?.bytes ?? 0) }
        return Swift.min(game.bytes, Swift.max(0, total - before))
    }
    /// The one that is on its way.
    var now: String {
        let game = games.first { $0.id == order.last } ?? games.first
        return game.map { GameTitles.name($0.titleID) } ?? ""
    }
    var all: String { games.count == 1 ? now : "\(games.count) games" }
}

/// How many bytes went across, how fast, and how long it will still take. Separate
/// from the model, so that only what shows it is drawn again.
@MainActor final class TransferCounter: ObservableObject {
    struct Now: Equatable {
        var done: Int64
        var total: Int64
        var speed: Double?
        var left: Int?
        var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
        var percent: Int { Int((fraction * 100).rounded(.down)) }
    }

    @Published private(set) var now: Now?
    var changed: ((Now) -> Void)?
    private var speed = TransferSpeed()

    func begin(_ total: Int64) {
        speed = TransferSpeed()
        now = Now(done: 0, total: max(1, total))
    }

    func moved(_ done: Int64) {
        guard var next = now, done >= next.done else { return }
        speed.add(bytes: done, at: ProcessInfo.processInfo.systemUptime)
        next.done = done
        next.speed = speed.bytesPerSecond
        next.left = speed.secondsRemaining(total: next.total)
        now = next
        changed?(next)
    }

    func end() { now = nil }

    private static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary) }
    /// "1.2 of 2 GB, 7.7 MB/s, about 2 minutes left"
    static func words(_ now: Now, short: Bool = false) -> String {
        TransferWords.line(now.done, now.total, speed: now.speed, left: now.left, short: short, size)
    }
}

/// The line along the bottom while the PS5 is busy with this iPad.
struct TransferBarText {
    let title: String
    let detail: String
    /// Over, and only still there to be read.
    var over = false
    /// Something the person has to do.
    var calls = false
}

@MainActor extension Model {
    /// The app's own jobs and the PS5 together.
    var working: Bool { busy || transferring }
    /// The PS5 is connected, but nothing goes across: it waits for somebody to pick games.
    var consoleWaits: Bool { transferring && transferKind == .get && getPhase == .choosing }
    /// The PS5 needs the network, or keys from GarlicSaves, so the app's own jobs wait.
    var consoleBusy: Bool { transferring && !consoleWaits }
    var uploading: Bool { transferKind == .send }
    var canTransfer: Bool {
        guard let console = selectedConsole else { return false }
        return !transferring && !searching && signedIn && console.isPaired
    }
    /// The PS5 does one thing at a time, so this one comes after it.
    func queue(_ next: NextTransfer.Kind) {
        switch next {
        case .get:
            guard !nextTransfers.contains(where: { if case .get = $0.kind { return true } else { return false } }) else { return }
            nextTransfers.append(NextTransfer(kind: next, game: nil, title: "Import from PS5"))
        case .send(let choice):
            let game = choice.games.count == 1 ? choice.games.first : nil
            nextTransfers.append(NextTransfer(kind: next, game: game, title: choice.games.count > 1 ? "Upload \(choice.games.count) Games" : game.map { UserDefaults.standard.bool(forKey: "privacyMode") ? "Upload to PS5" : "Upload " + GameTitles.name($0) } ?? "Upload to PS5"))
        }
    }
    /// The name pages ask for when they offer "Get Saves".
    var canDownload: Bool { canTransfer }

    var transferBar: TransferBarText? {
        if let transferProblem { return TransferBarText(title: transferProblem.title, detail: "Tap to see what to do", over: !transferring, calls: true) }
        switch transferKind {
        case .pair: return TransferBarText(title: "Pairing your PS5", detail: transferStep)
        case .send:
            switch sendPhase {
            case .ready: return TransferBarText(title: sendConnected ? "Your PS5 is connected" : "Waiting for your PS5", detail: sendConnected ? transferStep : "Tap for the steps", calls: !sendConnected)
            case .sending: return TransferBarText(title: "Uploading to your PS5", detail: sendSubject?.now ?? "")
            case .idle, .preparing, .sent: return TransferBarText(title: "Preparing your saves", detail: transferStep)
            }
        case .get:
            switch getPhase {
            case .choosing: return TransferBarText(title: getGames.isEmpty ? "Pick your games" : "Your PS5 is still connected", detail: getGames.isEmpty ? "Your PS5 is connected" : "Import more games, or disconnect it to play", calls: true)
            case .copying: return TransferBarText(title: "Importing from your PS5", detail: getGames.first { $0.state == .copying }.map { GameTitles.name($0.titleID) } ?? "")
            case .closing: return TransferBarText(title: "Your PS5 is restarting", detail: "Wait for its home screen")
            case .start, .connecting, .arrived, .ended: return TransferBarText(title: "Connecting to your PS5", detail: transferStep, calls: getWantsPower)
            }
        case nil:
            // What runs is more use to see. This is still there when it is done.
            if workProgress.display != nil || cloud.job != nil { return nil }
            let count = sessionDownloadsToDecrypt.count
            if getPhase == .arrived, count > 0 {
                return TransferBarText(title: count == 1 ? "1 save imported" : "\(count) saves imported", detail: "Tap to pick what to decrypt", over: true, calls: true)
            }
            if sendPhase == .sent { return TransferBarText(title: "Uploaded to PS5", detail: sendSubject?.all ?? "", over: true) }
            return nil
        }
    }

    /// Puts away what is over.
    func dismissTransfer() {
        guard !transferring else { return }
        transferProblem = nil
        transferStopped = false
        getPhase = .start
        sendPhase = .idle
        sendSubject = nil
        getGames = []
    }

    /// Opens the window by itself, because the person has to know or do something.
    private func callWindow() { transferCalls += 1 }

    func stopTransfer() {
        guard transferring else { return }
        transferStopped = true
        transferTask?.cancel()
    }

    // MARK: One at a time

    private func transfer(_ kind: TransferKind, _ work: @escaping @MainActor () async throws -> Void) {
        guard !transferring else { return }
        // Pairing needs the same ports, and a PS5 that hands out saves looks for nobody.
        if kind != .send { closePorch() }
        transferring = true
        transferKind = kind
        transferProblem = nil
        transferStopped = false
        transferLines = []
        transferStep = ""
        if switches.notify { FinishedNotice.requestPermission() }
        updateScreenLock()
        let title = kind == .send ? "Uploading to your PS5" : kind == .get ? "Importing from your PS5" : "Pairing your PS5"
        transferCounter.changed = { [weak self] now in
            self?.transferTime.show(title, TransferCounter.words(now), now.fraction)
        }
        if switches.inBackground {
            transferTime.begin { [weak self] in self?.log("Background", $0) } ranOut: { [weak self] in
                guard let self, transferring else { return }
                log("Background", "\(Here.system) ended the time in the background during a transfer.")
                transferTask?.cancel()
            }
            transferTime.show(title, "Waiting for your PS5", 0)
        }
        transferTask = Task { [weak self] in
            guard let self else { return }
            var worked = false
            do {
                // What GarlicSaves has already comes back first. Nothing new begins.
                if worker != nil {
                    tell("Waiting for the job that is running")
                    while worker != nil { try await Task.sleep(nanoseconds: 200_000_000) }
                }
                try await work()
                try Task.checkCancellation()
                worked = true
            } catch is CancellationError {
                tell("[App] Stopped.")
                if !transferStopped {
                    transferProblem = PlainProblem(title: "The transfer stopped", advice: "\(Here.system) ended it because the app was in the background for too long. Keep the app open and try again.", canRetry: true, technical: "")
                }
            } catch {
                tell("[App] " + error.localizedDescription, problem: true)
                _ = await stillSignedIn(after: error)
                transferProblem = PlainProblem.transfer(error)
            }
            transferCounter.end()
            transferTime.end(worked: worked)
            transferring = false
            transferKind = nil
            transferTask = nil
            updateScreenLock()
            tendPorch()
            cleanUp()
            if transferProblem != nil {
                notify("The PS5 transfer stopped", "Open GarlicTransfer to see what happened.")
                callWindow()
            }
            self.work()
            tendTime()
            if transferProblem == nil, !nextTransfers.isEmpty { notify("Your PS5 is free", "Open GarlicTransfer to go on with the next transfer.") }
        }
    }

    /// Every message goes to the log and to Details. Lines in brackets are only for those.
    private func tell(_ message: String, problem: Bool = false) {
        let line = LogLine(date: Date(), topic: "PS5", words: String(hidingPeople(message).prefix(1000)), problem: problem ? true : nil)
        transferLines.append(line)
        if transferLines.count > 400 { transferLines.removeFirst(100) }
        log("PS5", message, problem: problem)
        if !message.hasPrefix("[") { transferStep = message }
    }

    private func report(_ first: [String], _ lines: [LogLine]) -> String {
        (["GarlicTransfer \(AppBuild.display), \(Here.system) \(UIDevice.current.systemVersion)"] + first + lines.map { "\($0.date.formatted(date: .omitted, time: .standard)) \($0.words)" }).joined(separator: "\n")
    }
    var transferReport: String { report([], transferLines) }
    /// The steps of every save, and below them what was said. Saves go by number, so nobody's names are in it.
    var workReport: String {
        guard let run = workRun else { return report([], workLines) }
        var words: [String] = [], number = 0
        for item in run.items.compactMap({ line[$0] }) {
            number += 1
            words.append("\nSave \(number), \(gameID(of: item.id) ?? "no game"), \(item.operation.rawValue), \(size(workBytes(item)))" + (item.leader.map { $0 == item.id ? "" : ", uploaded together with another one" } ?? ""))
            guard let trace = workProgress.traces[item.leader ?? item.id], item.leader == nil || item.leader == item.id else { continue }
            for step in trace.steps {
                let running = !trace.isOver && step.ended == nil
                words.append(([step.began.formatted(date: .omitted, time: .standard), step.title(item.operation, running: running) + ", " + WorkClock.text(step.seconds(Date()))] + step.facts(running: running, size: size)).joined(separator: "  "))
            }
        }
        return report([hidingPeople(words.joined(separator: "\n")), ""], workLines)
    }

    // MARK: Pairing

    func pairConsole() {
        guard canManageConsoles, signedIn, let console = selectedConsole else { return }
        transfer(.pair) { [self] in
            tell("Preparing to pair")
            await closingPorch?.value
            try await checkGarlicSaves { self.tell("[GarlicSaves] " + $0) }
            let report: PS5Transfers.Report = { [weak self] message in await self?.tell(message) }
            let approval = try await PS5Transfers.pair(console, api: garlic, report: report)
            try Pairings.keep(approval, for: console.host)
            UserDefaults.standard.set(console.host, forKey: LastPS5.host)
            nextSearch = Date().addingTimeInterval(15)
            tell("Your PS5 is paired")
        }
    }

    // MARK: Getting saves

    func startGetting() {
        guard canTransfer, keyObstacle == nil, let console = selectedConsole, let approval = Pairings.load(console.host) else { return }
        dismissTransfer()
        sessionDownloads = []
        downloadEntries = []
        importedEntries = []
        chosenGames = nil
        finishGetting = nil
        getStep = 0
        getWantsPower = false
        getPhase = .connecting
        transfer(.get) { [self] in
            defer {
                downloadEntries = []
                getWantsPower = false
                // Some may be decrypted already, so there is only something to pick when others are left.
                getPhase = !sessionDownloadsToDecrypt.isEmpty ? .arrived : transferStopped || finishGetting == nil ? .start : .ended
            }
            try Disk.makeFolder(downloadsFolder)
            // Both take a moment, so they happen at the same time.
            async let place = PS5Transfers.meet(console)
            try await checkGarlicSaves { self.tell("[GarlicSaves] " + $0) }
            let found = try await place
            let host = console.host, hardware = transferHardware
            let report: PS5Transfers.Report = { [weak self] message in await self?.gettingMessage(message) }
            let progress: TransferProgress = { [weak self] done, _ in await self?.gotBytes(done) }
            let choose: @Sendable ([PS5Game], [PS5User]) async throws -> [UInt32] = { [weak self] entries, users in
                guard let self else { throw CancellationError() }
                return try await chooseGames(from: entries, users: users, host: host)
            }
            let arrived: @Sendable ([PS5File]) async -> Void = { [weak self] files in await self?.gameArrived(files) }
            let finish: @Sendable () async throws -> Bool = { [weak self] in await self?.finishAnswer() ?? true }
            try await PS5Transfers.getSaves(from: console, at: found, approval: approval, hardware: hardware, into: downloadsFolder, memory: ps5Folder, api: garlic, report: report, progress: progress, choose: choose, arrived: arrived, finish: finish)
            if !sessionDownloadsToDecrypt.isEmpty { notify("Import finished", "Open GarlicTransfer to pick what to decrypt.") }
        }
    }

    private func gettingMessage(_ message: String) {
        tell(message)
        let power = message.contains("power button")
        if power { callWindow() }
        if power || message.hasPrefix("Waiting for your PS5 to accept") { getStep = max(getStep, 1) }
        if message.hasPrefix("Your PS5 accepted") || message.hasPrefix("Reading ") { getStep = 2 }
        getWantsPower = power || (getWantsPower && getStep < 2)
    }

    private func chooseGames(from entries: [PS5Game], users: [PS5User], host: String) async throws -> [UInt32] {
        // After an import, the PS5 only offers the others. What was imported stays in the list with a tick.
        if downloadEntries.isEmpty { downloadEntries = entries }
        importedEntries = Set(downloadEntries.map(\.id)).subtracting(entries.map(\.id))
        knownGames[host] = Array(Set(downloadEntries.map(\.game))).sorted()
        await learnOwners(host)
        remember(users)
        chosenGames = nil
        transferCounter.end()
        getStep = 3
        getPhase = .choosing
        if !getGames.isEmpty { notify("Import finished", "Your PS5 is still connected. Pick more games, or disconnect it to play.") }
        // Until somebody picked something, the jobs go on.
        work()
        tendTime()
        // The PS5 does not wait for ever. Say so once, half way.
        var called = false
        let started = Date()
        while Date().timeIntervalSince(started) < 240 {
            try Task.checkCancellation()
            if finishGetting != nil { return [] }
            if let chosen = chosenGames {
                let games = entries.filter { chosen.contains($0.id) }
                getGames = games.map { GetGame(id: $0.id, titleID: $0.game, size: $0.size) }
                if !getGames.isEmpty { getGames[0].state = .copying }
                gotBefore = 0
                transferCounter.begin(games.reduce(0) { $0 + $1.size })
                getPhase = .copying
                return games.map(\.id)
            }
            if !called, Date().timeIntervalSince(started) > 120 {
                called = true
                callWindow()
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        throw GarlicError.told("Your PS5 got no answer for four minutes and disconnected. Imported saves are kept. Restart your PS5 before you connect again.")
    }

    func getGames(_ ids: Set<UInt32>) {
        guard getPhase == .choosing, !ids.isEmpty else { return }
        chosenGames = ids
    }

    /// The PS5 leaves Data Transfer, which restarts it. What the app decrypts goes on.
    func disconnect() {
        guard transferKind == .get, finishGetting == nil, getPhase == .choosing else { return }
        finishGetting = true
        getPhase = .closing
    }

    private func finishAnswer() -> Bool { finishGetting ?? true }

    private func gotBytes(_ done: Int64) { transferCounter.moved(gotBefore + done) }

    private func gameArrived(_ files: [PS5File]) async {
        downloads.append(contentsOf: files)
        LastCopied.keep(files)
        sessionDownloads.formUnion(files.map(\.id))
        if let index = getGames.firstIndex(where: { $0.state == .copying }) {
            gotBefore += getGames[index].size
            transferCounter.moved(gotBefore)
            getGames[index].state = .done
            if index + 1 < getGames.count { getGames[index + 1].state = .copying }
        }
        // The PS5 does not have to wait for this.
        Task {
            for file in files {
                await shareRoom(file)
                await shelve(file)
            }
            measureStorage()
        }
    }

    /// When a game was last copied from this user of the PS5.
    func lastCopied(_ entry: PS5Game) -> Date? { LastCopied.date(entry.game, entry.user.id) }

    /// Arrived in this session and not decrypted yet.
    var sessionDownloadsToDecrypt: Set<UUID> {
        sessionDownloads.isEmpty ? [] : sessionDownloads.intersection(undecrypted.map(\.id))
    }

    // MARK: Sending saves

    /// How many users of a PS5 have this account. Nil when the app does not know the PS5.
    func users(with account: String, on host: String) async -> Int? {
        let folder = ps5Folder
        return try? await aside(.userInitiated) { try PS5List(PS5Memory.load(host, in: folder).list).users.filter { $0.account == account.lowercased() }.count }
    }

    /// Opens the doors for the PS5 while the upload window is open, so that it has found
    /// this iPad long before the saves are ready. Nothing goes through before an upload begins.
    /// - Parameter again: the doors that are open may not work any more.
    func tendPorch(again: Bool = false) {
        guard !transferring else { return }
        let console = selectedConsole, wanted = wantsPorch && sendPhase != .sent && (foreground || busy) && signedIn && knowsPS5 && console?.isPaired == true
        if porch != nil, !wanted || again { closePorch() }
        guard wanted, porch == nil, let console else { return }
        porchNews = nil
        let before = closingPorch
        porch = Task { [weak self] in
            await before?.value
            while !Task.isCancelled {
                if let porch = try? await PS5Transfers.openPorch(for: console) {
                    porch.doors.attend({ news, _ in Task { @MainActor in self?.porchNews = news } })
                    return porch
                }
                // The PS5 may still be off.
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
            return nil
        }
    }

    private func closePorch() {
        guard porch != nil else { return }
        let old = porch, before = closingPorch
        porch = nil
        porchNews = nil
        old?.cancel()
        closingPorch = Task {
            await before?.value
            await old?.value?.doors.shut()
        }
    }

    func startUpload(_ sets: [SendSet]) {
        guard canTransfer, knowsPS5, keyObstacle == nil, let console = selectedConsole, let approval = Pairings.load(console.host) else { return }
        dismissTransfer()
        // From now on the doors belong to the upload.
        let porch = porch, before = closingPorch
        self.porch = nil
        // If they are still being opened, the upload does that itself.
        porch?.cancel()
        let record = sets.record, passed = sets.passed
        sendConnected = false
        sendPhase = .preparing
        transfer(.send) { [self] in
            defer { if sendPhase != .sent { sendPhase = .idle } }
            defer {
                if let uploadFolder { try? FileManager.default.removeItem(at: uploadFolder) }
                uploadFolder = nil
            }
            tell("Checking your saves")
            // Nothing from the PS5 after two minutes: show the steps again.
            let reminder = Task { [weak self] in
                try await Task.sleep(nanoseconds: 120_000_000_000)
                if let self, sendPhase == .ready, !sendConnected { callWindow() }
            }
            defer { reminder.cancel() }
            let report: PS5Transfers.Report = { [weak self] message in await self?.sendingMessage(message) }
            let progress: TransferProgress = { [weak self] done, _ in await self?.sentBytes(done) }
            let prepare: @Sendable () async throws -> UploadPackage = { [weak self] in
                guard let self else { throw CancellationError() }
                return try await packUpload(sets)
            }
            await before?.value
            let open = await porch?.value
            try await PS5Transfers.sendSaves(prepare, to: console, through: open, approval: approval, api: garlic, report: report, progress: progress)
            sendPhase = .sent
            library.recordUpload(record, passed: passed)
            dropPassing()
            // The next step it offers is done.
            if finishedWork?.operation != .decrypt { finishedWork = nil }
            tell("Uploaded to PS5")
            notify("Upload finished", "Your saves are on your PS5.")
        }
    }

    /// Packs and checks the saves while GarlicSaves is asked whether it can help. The
    /// PS5 can already find this iPad, but it gets nothing before this is done.
    private func packUpload(_ sets: [SendSet]) async throws -> UploadPackage {
        let service = Task { try await checkGarlicSaves { message in self.tell("[GarlicSaves] " + message) } }
        defer { service.cancel() }
        // The edits are still in their folders, so a missing backup is no reason to stop.
        let package = try await lane.run { [self] in
            for set in sets { do { try await keepBackup(set.version, .upload) } catch is CancellationError { throw CancellationError() } catch { log("Backup", "No backup was made. " + error.localizedDescription) } }
            return try await prepareUpload(sets)
        }
        uploadFolder = package.folder
        try Task.checkCancellation()
        let games = package.upload.games
        tell("[App] Prepared \(package.upload.files.count) files of \(games.count == 1 ? "1 game" : "\(games.count) games"), \(package.bytes) bytes.")
        try await withTaskCancellationHandler { try await service.value } onCancel: { service.cancel() }
        sendSubject = SendSubject(games: zip(package.games, games).map { id, game in SendSubject.Game(id: game.entry, titleID: id, sizes: game.files.map(\.size)) }, user: package.user)
        transferCounter.begin(Int64(clamping: package.bytes))
        sendPhase = .ready
        return package
    }

    private func sendingMessage(_ message: String) {
        tell(message)
        if message.hasPrefix("Your PS5 is connected") { sendConnected = true }
        if message.hasPrefix("Your PS5 has been quiet") { callWindow() }
        if message.hasPrefix("[PS5] Saves are on their way"), let entry = message.split(separator: " ").last.flatMap({ UInt32($0) }) {
            sendPhase = .sending
            sendSubject?.order.append(entry)
        }
    }

    private func sentBytes(_ done: Int64) {
        if sendPhase == .ready, done > 0 { sendPhase = .sending }
        transferCounter.moved(done)
    }
}

/// When the saves of a game last came from a user of the PS5. It stays when the saves are deleted here.
@MainActor enum LastCopied {
    private static let key = "lastCopied"
    private static var all: [String: Double] = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]

    static func date(_ game: String, _ user: String) -> Date? { all[game + "|" + user].map(Date.init(timeIntervalSince1970:)) }
    static func keep(_ files: [PS5File]) {
        let old = all
        // What came back from the cloud was not copied from the PS5 that day.
        for file in files where file.cloud != true {
            let place = file.game + "|" + file.user
            all[place] = max(all[place] ?? 0, file.arrived.timeIntervalSince1970)
        }
        if all != old { UserDefaults.standard.set(all, forKey: key) }
    }
}
