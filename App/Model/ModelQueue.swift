import Foundation
import GarlicCore

/// Something that was asked for and needs GarlicSaves. It can take several jobs after each other, and
/// the files for each of them have to be made ready first.
struct Errand: Identifiable, Equatable {
    let id = UUID()
    let operation: GarlicCore.Operation
    /// The saves it is about. Nobody may change them before it is over.
    let saves: Set<UUID>
    /// It makes saves ready for the upload window.
    let upload: Bool
    /// What it put in line so far.
    var jobs: Set<UUID> = []

    /// The one that is running here, and the folder for its temporary files.
    @TaskLocal static var current: UUID?
    @TaskLocal static var home: URL?
}

/// Lets one thing at a time through, in the order they came.
@MainActor final class Lane {
    private var taken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run<Result>(_ work: @MainActor () async throws -> Result) async throws -> Result {
        if taken { await withCheckedContinuation { waiting.append($0) } }
        taken = true
        // It stays taken when somebody else is next.
        defer { if waiting.isEmpty { taken = false } else { waiting.removeFirst().resume() } }
        try Task.checkCancellation()
        return try await work()
    }
}

/// Everything can be asked for at any time. What needs GarlicSaves waits in one queue, in the order it was
/// asked for. What only concerns files on this iPad works beside it, one thing after the other. The PS5
/// goes first, because it waits for its keys only a short while and needs the network.
extension Model {
    struct Waiter {
        let errand: UUID?
        var left: Set<UUID>
        var trouble: (any Error)?
        let answer: CheckedContinuation<Void, any Error>
    }

    // MARK: Files on this iPad

    /// Works with files. It never waits for GarlicSaves or the PS5.
    /// - Parameter quiet: nobody asked for it, so the pages do not show it.
    @discardableResult
    func local(quiet: Bool = false, _ work: @escaping @MainActor () async throws -> Void) -> Task<Void, Never> {
        let id = UUID()
        if !quiet {
            asked += 1
            filing += 1
            if !busy { problem = nil }
        }
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                try await lane.run {
                    self.fileWork = id
                    defer { self.fileWork = nil; if !quiet { self.localJob.end() } }
                    try await Errand.$home.withValue(self.stagingFolder.appendingPathComponent(id.uuidString, isDirectory: true)) { try await work() }
                }
            } catch is CancellationError { if !quiet { status = "Stopped" } } catch {
                log("App", error.localizedDescription, problem: true)
                status = error.localizedDescription
                if problem == nil { problem = PlainProblem.general(error) }
            }
            try? FileManager.default.removeItem(at: stagingFolder.appendingPathComponent(id.uuidString, isDirectory: true))
            fileTasks[id] = nil
            if !quiet { filing -= 1 }
            updateScreenLock()
            cleanUp()
        }
        fileTasks[id] = task
        updateScreenLock()
        return task
    }
    /// Stops what the window of an export or an import shows.
    func stopLocalJob() {
        importTask?.cancel()
        if let fileWork { fileTasks[fileWork]?.cancel() }
    }

    /// The same for everything of this kind, also what waits for its turn.
    func stopFiling() { fileTasks.values.forEach { $0.cancel() } }

    // MARK: Asking for jobs

    /// Does what was asked for, step by step. Others can be asked for meanwhile, and take turns in the queue.
    /// - Returns: what went wrong, once it is over.
    @discardableResult
    func errand(_ operation: GarlicCore.Operation, _ saves: Set<UUID>, upload: Bool = false, _ work: @escaping @MainActor () async throws -> Void) -> Task<(any Error)?, Never>? {
        guard !lineLost else { return nil }
        let errand = Errand(operation: operation, saves: saves, upload: upload), home = stagingFolder.appendingPathComponent(errand.id.uuidString, isDirectory: true)
        problem = nil
        problemIsUpload = false
        asked += 1
        errands.append(errand)
        settle()
        let task = Task { [weak self] () -> (any Error)? in
            var trouble: (any Error)?
            do {
                try await Errand.$current.withValue(errand.id) { try await Errand.$home.withValue(home) { try await work() } }
                try Task.checkCancellation()
            } catch { trouble = error }
            try? FileManager.default.removeItem(at: home)
            guard let self else { return trouble }
            // Whatever broke because somebody stopped it is not a problem.
            if trouble != nil, stopped.contains(errand.id) { trouble = CancellationError() }
            switch trouble {
            case nil: break
            case is CancellationError:
                status = timeRanOut ? "\(Here.system) ended the time in the background. Nothing is lost." : "Stopped"
                if stopped.remove(errand.id) != nil, let jobs = errands.first(where: { $0.id == errand.id })?.jobs { await takeOut(jobs.filter { self.line[$0]?.isOpen == true }) }
            case let error?:
                log("App", error.localizedDescription, problem: true)
                status = error.localizedDescription
                if problem == nil { problem = PlainProblem.general(error) }
            }
            if upload {
                problemIsUpload = problem != nil
                readyingStopped = trouble is CancellationError && !timeRanOut
            }
            errandTasks[errand.id] = nil
            errands.removeAll { $0.id == errand.id }
            settle()
            return trouble
        }
        errandTasks[errand.id] = task
        return task
    }
    /// Saves are being made ready for the upload window.
    var readying: Bool { errands.contains(where: \.upload) }

    /// The queue has something to do, or has nothing to do any more.
    func settle() {
        let now = worker != nil || !errands.isEmpty
        relock()
        defer { tendTime() }
        guard busy != now else { return }
        if now {
            timeRanOut = false
            workRun = nil
            workLines = []
            finishedWork = nil
            workProgress.forgetTraces()
            busy = true
            updateScreenLock()
            return
        }
        busy = false
        updateScreenLock()
        let done = items.filter { workRun?.items.contains($0.id) == true && $0.isDone }, kinds = Set(done.map(\.operation))
        if !done.isEmpty, problem == nil { notify(kinds.count == 1 ? "\(done[0].operation.topic) finished" : "Your saves are finished", done.count == 1 ? "1 save is ready." : "\(done.count) saves are ready.") }
        cleanUp()
    }
    /// iPadOS is only asked for more time while something moves. What waits for the PS5 does not.
    func tendTime() {
        let wanted = worker != nil || !errands.isEmpty && !consoleBusy
        guard wanted != timed else { return }
        timed = wanted
        guard wanted else { return workTime.end(worked: problem == nil) }
        if switches.notify { FinishedNotice.requestPermission() }
        guard switches.inBackground else { return }
        workProgress.onChange = { [weak self] in self?.workTime.show($0.title, $0.detail, $0.overall) }
        workTime.begin { [weak self] in self?.log("Background", $0) } ranOut: { [weak self] in
            guard let self, timed else { return }
            timeRanOut = true
            errandTasks.values.forEach { $0.cancel() }
            worker?.cancel()
        }
    }

    // MARK: Which saves are taken

    /// The saves GarlicSaves works on, or that wait for it. They stay as they are until that is over.
    private func relock() {
        let now = Set(errands.flatMap(\.saves).map(rootSave)).union(queue.map(rootSave))
        if locked != now { locked = now }
    }
    func isLocked(_ id: UUID) -> Bool { !locked.isEmpty && locked.contains(rootSave(id)) }
    func isLocked(_ entries: [SaveEntry]) -> Bool { !locked.isEmpty && entries.contains { $0.copies.contains { isLocked($0.id) } } }

    // MARK: The queue

    /// Puts jobs in the queue and waits until all of them are over. What went wrong with one of them is thrown then.
    /// - Parameter soon: before everything else that waits: for an upload, or for something that began already.
    func through(_ ids: [UUID], soon: Bool = false) async throws {
        try Task.checkCancellation()
        var seen = Set<UUID>()
        let jobs = ids.flatMap { id in line[id].map { line.companions(of: $0) } ?? [] }.filter { $0.isOpen && seen.insert($0.id).inserted }, new = jobs.map(\.id).filter { !queue.contains($0) }
        guard !jobs.isEmpty else { return }
        // What comes back is about as big, and a decrypted save is there as a folder, too.
        let bytes = Set(queue + new).compactMap { line[$0] }.reduce(Int64(0)) { $0 + workBytes($1) * ($1.operation == .decrypt ? 2 : 1) }
        if let trouble = roomProblem(bytes) {
            problem = PlainProblem(title: "Not enough free space", advice: trouble, canRetry: true, technical: trouble)
            throw GarlicError.told(trouble)
        }
        if let index = errands.firstIndex(where: { $0.id == Errand.current }) { errands[index].jobs.formUnion(jobs.map(\.id)) }
        if soon {
            let place = queue.firstIndex { line[$0]?.state == .waiting && workProgress.step($0) == nil && !early.contains($0) } ?? queue.endIndex
            early.formUnion(new)
            queue.insert(contentsOf: new, at: place)
        } else { queue.append(contentsOf: new) }
        let run = workRun?.items ?? []
        workRun = WorkRun(items: run + new.filter { !run.contains($0) })
        relock()
        count()
        status = consoleBusy ? "Starts when your PS5 is done." : "Ready"
        let id = UUID()
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (answer: CheckedContinuation<Void, any Error>) in
                    if Task.isCancelled { return answer.resume(throwing: CancellationError()) }
                    waiters[id] = Waiter(errand: Errand.current, left: Set(jobs.map(\.id)), answer: answer)
                    runner?.look()
                    work()
                }
            } onCancel: { Task { @MainActor [weak self] in self?.waiters.removeValue(forKey: id)?.answer.resume(throwing: CancellationError()) } }
        } catch {
            if !(error is CancellationError), problem == nil { problem = PlainProblem.explain(error) }
            throw error
        }
    }
    /// These are over, whether they worked or not, or somebody took them out.
    func settled(_ ids: Set<UUID>, _ trouble: (any Error)? = nil) {
        if queue.contains(where: ids.contains) { queue.removeAll(where: ids.contains) }
        early.subtract(ids)
        relock()
        count()
        for (key, old) in waiters where !old.left.isDisjoint(with: ids) {
            var waiter = old
            waiter.left.subtract(ids)
            waiter.trouble = waiter.trouble ?? trouble
            waiters[key] = waiter.left.isEmpty ? nil : waiter
            guard waiter.left.isEmpty else { continue }
            if let trouble = waiter.trouble { waiter.answer.resume(throwing: trouble) } else { waiter.answer.resume() }
        }
    }
    /// How many of them are done, for the bar.
    private func count() {
        guard let all = workRun?.items, !all.isEmpty else { return }
        let jobs = items.filter { all.contains($0.id) }
        workProgress.count(finished: jobs.filter { !$0.isOpen }.count, total: max(1, jobs.count), subject: subject(jobs))
    }
    /// The game, when all of it is about one, for the line at the bottom and the system's own window.
    private func subject(_ jobs: [WorkItem]) -> String {
        guard !UserDefaults.standard.bool(forKey: "privacyMode") else { return "" }
        let games = Set(jobs.map { gameID(of: $0.id) ?? "" })
        return games.count == 1 ? games.first.flatMap { $0.isEmpty ? nil : GameTitles.name($0) } ?? "" : ""
    }

    /// Works through the queue, unless the PS5 needs GarlicSaves or the network.
    func work() {
        guard worker == nil, holding == 0, !queue.isEmpty, !consoleBusy else { return }
        workProgress.begin(queue.first.flatMap { line[$0]?.operation })
        count()
        let runner = WorkRunner(garlic, host: self), home = stagingFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.runner = runner
        status = "Ready"
        worker = Task { [weak self] in
            var trouble: (any Error)?
            do {
                guard self?.signIn != nil else { throw GarlicError.told("Sign in to GarlicSaves first.") }
                await self?.checkAccount(force: true)
                try Task.checkCancellation()
                try await Errand.$home.withValue(home) { try await runner.run() }
                self?.attempts = 0
            } catch { trouble = error }
            try? FileManager.default.removeItem(at: home)
            guard let self else { return }
            self.runner = nil
            worker = nil
            workProgress.end()
            if let trouble { broke(trouble) } else {
                // Whatever is not there any more would stay for ever.
                let gone = Set(queue.filter { self.line[$0]?.isOpen != true })
                if !gone.isEmpty { settled(gone) }
            }
            refreshLibrary()
            // Something may have come in just now.
            work()
            settle()
        }
        settle()
    }
    /// It went wrong for all of them, so nobody waits any longer. What is open stays where it is.
    private func broke(_ error: any Error) {
        // Somebody took one out, and the others go on.
        guard holding == 0 else { return }
        let error = timeRanOut ? CancellationError() : error, left = queue, all = waiters
        queue = []
        early = []
        waiters = [:]
        goOnLater(left, error)
        if timeRanOut { notify("Your saves are not finished", "Open GarlicTransfer to continue.") } else if !(error is CancellationError) {
            problem = PlainProblem.explain(error)
            notify("Something needs your attention", "Open GarlicTransfer to see what happened.")
        }
        for waiter in all.values { waiter.answer.resume(throwing: error) }
    }

    // MARK: Taking out of the queue

    func canTakeOut(_ item: WorkItem) -> Bool { !lineLost && line.canRemove(item) }

    /// Takes jobs out. What they were made from stays. If they are being worked on, that stops first, and the others go on.
    func takeOut(_ ids: Set<UUID>) async {
        let all = ids.reduce(into: Set<UUID>()) { $0.formUnion(line.companions(of: $1)) }
        // One that only waits can go while others run. Not while one is being packed, because it may be in there, too.
        let waits = items.filter { all.contains($0.id) }.allSatisfy { !queue.contains($0.id) || $0.state == .waiting && workProgress.step($0.id) == nil } && !workProgress.isPreparing
        if !waits, let worker {
            holding += 1
            worker.cancel()
            await worker.value
            holding -= 1
        }
        remove(all)
        settled(all)
        work()
        settle()
    }
    private func remove(_ all: Set<UUID>) {
        let mine = all.filter { id in line[id].map(line.canRemove) == true }
        guard !lineLost, !mine.isEmpty else { return }
        var next = line
        let gone = next.remove(mine)
        do { try keep(next, anyway: false) } catch { status = error.localizedDescription; return }
        for item in gone { try? FileManager.default.removeItem(at: folder(of: item.id)) }
        log("Work", gone.count == 1 ? "A save was removed from the queue." : "\(gone.count) saves were removed from the queue.")
        if let run = workRun { workRun = WorkRun(items: run.items.filter { !mine.contains($0) }) }
    }

    /// Ends what was asked for, and takes the jobs of it that are not done out of the queue. No save is deleted.
    /// - Parameter ids: everything these jobs are needed for. Nil for all there is.
    func stop(_ ids: Set<UUID>? = nil) {
        interrupted = []
        end { errand in ids.map { !errand.jobs.isDisjoint(with: $0) } ?? true }
    }
    /// The same for everything an upload needs.
    func stopReadying() { end(\.upload) }
    /// The same for what was asked for these saves together.
    func stop(encrypting saves: Set<UUID>) { end { $0.operation == .encrypt && $0.saves == saves } }
    private func end(_ which: (Errand) -> Bool) {
        let mine = errands.filter(which).map(\.id)
        stopped.formUnion(mine)
        mine.forEach { errandTasks[$0]?.cancel() }
    }
    /// The x of one job. What comes after it cannot go on without a copy that was only made on the way.
    func drop(_ id: UUID) {
        let all = line.companions(of: id)
        if line[id]?.passing == true, errands.contains(where: { !$0.jobs.isDisjoint(with: all) }) { stop(all) } else { Task { await takeOut(all) } }
    }

    // MARK: Going on

    /// What stands still and can go on: interrupted, or never started.
    var resting: [WorkItem] { line.open.filter { !queue.contains($0.id) && !isLocked($0.id) } }
    /// A button was pressed.
    func resume() {
        attempts = 0
        goOn(resting.map(\.id))
    }
    func goOn(_ ids: [UUID]) {
        guard let first = ids.lazy.compactMap({ self.line[$0] }).first else { return }
        interrupted = []
        errand(first.operation, Set(ids)) { [self] in
            guard signedIn else { throw GarlicError.told("Sign in to GarlicSaves first.") }
            defer { for operation in [GarlicCore.Operation.decrypt, .encrypt, .resign] { finish(operation, Set(ids.filter { line[$0]?.operation == operation })) } }
            try await through(ids)
        }
    }
    /// The pages offer the next step with these. An upload goes on by itself, and nobody sees the copies that were made for it.
    func finish(_ operation: GarlicCore.Operation, _ ids: Set<UUID>) {
        let done = ids.filter { line[$0]?.isDone == true && line[$0]?.passing != true }
        guard !done.isEmpty else { return }
        // Several that were asked for one by one are one notice.
        let before = finishedWork.flatMap { work in work.operation == operation && !work.saves.isDisjoint(with: workRun?.items ?? []) ? work.saves : nil } ?? []
        finishedWork = FinishedWork(operation: operation, saves: done.union(before))
        refreshLibrary()
    }
}
