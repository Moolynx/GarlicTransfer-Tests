import Foundation
import Network
import UIKit
import GarlicCore

struct FinishedWork: Equatable {
    let id = UUID()
    let operation: GarlicCore.Operation
    let saves: Set<UUID>
}

extension GarlicCore.Operation {
    var topic: String {
        switch self {
        case .decrypt: return "Decrypt"
        case .encrypt: return "Encrypt"
        case .resign: return "Re-sign"
        }
    }
}

/// Decrypting, encrypting and re-signing. How it is done is in WorkRunner. This is
/// what the app has to do with it: starting, stopping, and showing how it goes.
extension Model: WorkHost {
    var items: [WorkItem] { line.items }

    // MARK: The line on the storage

    func openLine() {
        guard FileManager.default.fileExists(atPath: lineFile.path) else { return }
        do { line = WorkLine(try JSONDecoder().decode(WorkLine.self, from: Data(contentsOf: lineFile)).items) } catch {
            lineLost = true
            status = "The list of your saves could not be read. Nothing was deleted."
        }
    }

    func keep(_ next: WorkLine, anyway: Bool) throws {
        if anyway { line = next }
        guard !lineLost else { throw GarlicError.told("The list of your saves could not be read, so nothing can be added to it.") }
        try JSONEncoder().encode(next).write(to: lineFile, options: .atomic)
        // The app writes this in the background, too, while the iPad may be locked.
        try? FileManager.default.setAttributes(Disk.unlockedOnce, ofItemAtPath: lineFile.path)
        line = next
    }

    func folder(of id: UUID) -> URL { workFolder.appendingPathComponent(id.uuidString, isDirectory: true) }
    func result(of item: WorkItem) -> URL? { item.output.map { folder(of: item.id).appendingPathComponent($0) } }
    func input(of item: WorkItem) -> URL { folder(of: item.id).appendingPathComponent(item.input) }

    func staging() throws -> URL {
        let place = (Errand.home ?? stagingFolder).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try Disk.makeFolder(place)
        return place
    }

    // MARK: What the runner asks

    func limits() async throws -> WorkLimits {
        if accountDate.map({ abs($0.timeIntervalSinceNow) >= 300 }) ?? true { await checkAccount() }
        if !hasPriority { await refreshNumbers() }
        try Task.checkCancellation()
        guard signedIn else { throw GarlicError.answered(401, "The sign-in is not valid any more.") }
        return WorkLimits(jobs: hasPriority ? 2 : 1, obstacle: queueObstacle, pause: consoleBusy)
    }

    /// The save from the PS5 an item is made from.
    func download(_ item: WorkItem) -> PS5File? { item.source.flatMap { source in downloads.first { $0.id == source } } }

    /// One transfer, one game and one user.
    func group(of item: WorkItem) -> String? { download(item).map { $0.folder } }
    func game(of item: WorkItem) -> String? { download(item)?.game }

    func tell(_ id: UUID, _ news: WorkNews) { workProgress.update(id, news) }
    func cameBack(_ id: UUID) { workProgress.check(id) }
    func tell(_ id: UUID, _ step: WorkStep, _ words: String) { workProgress.update(id, step, line[id]?.operation ?? .decrypt, note: words, saves: line.companions(of: id).count) }
    func note(_ words: String, about id: UUID?) {
        let topic = id.flatMap { line[$0] }?.operation.topic ?? "Work"
        // The reason stands below what happened.
        for start in ["A save was refused: ", "GarlicSaves could not process a save: "] where words.hasPrefix(start) {
            return log(topic, "GarlicSaves could not process a save", [about(id), String(words.dropFirst(start.count))].compactMap { $0 }.joined(separator: ", "), problem: true)
        }
        log(topic, words, about(id), problem: words.hasPrefix("The connection broke"))
    }
    /// "Trosky region, day 12, 498 MB"
    private func about(_ id: UUID?) -> String? {
        guard let id, let item = line[id] else { return nil }
        let others = line.companions(of: id).count - 1
        return workTitle(item) + ", " + size(workBytes(item)) + (others > 0 ? ", and \(others) more" : "")
    }
    func ended(_ id: UUID) { workProgress.remove(id) }
    func failed(_ error: any Error) async -> Bool {
        let known = await stillSignedIn(after: error)
        await refreshNumbers(force: true)
        return known
    }

    func finished(_ ids: Set<UUID>, folders: [UUID: URL]) async {
        for item in items where ids.contains(item.id) && item.passing != true { await shelve(item, folder: folders[item.id]) }
        await learnKeys(from: ids)
        settled(ids)
    }
    func gaveUp(_ ids: Set<UUID>, _ error: any Error) { settled(ids, error) }

    /// What a save says in a list while nothing about it moves.
    func words(for item: WorkItem) -> String {
        switch item.state {
        case .waiting: return "In the queue"
        case .sending: return queue.contains(item.id) ? "Uploading to GarlicSaves" : "GarlicSaves may already have it. Check your dashboard there before you upload it again"
        case .accepted: return queue.contains(item.id) ? "GarlicSaves has it" : "GarlicSaves has it. Resume to download it"
        case .lost: return "GarlicSaves no longer has it"
        case .failed: return "GarlicSaves could not process it"
        case .done: return "Done"
        }
    }

    // MARK: Going on

    var canRetryProblem: Bool { !resting.isEmpty }
    func dismissProblem() { problem = nil }
    func dismissFinishedWork() { finishedWork = nil }
    func retryProblem() {
        problem = nil
        resume()
    }

    /// Notes that work was stopped by iPadOS or by the network, not by the person.
    func goOnLater(_ ids: [UUID], _ error: any Error) {
        guard let reason = AutoResume.reason(for: error, expired: timeRanOut) else { return }
        interrupted = ids
        guard reason == .connectionLost else { return }
        if network == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                let online = path.status == .satisfied
                Task { @MainActor in self?.connection(online) }
            }
            monitor.start(queue: .global(qos: .utility))
            network = monitor
        }
        // The iPad may never have been offline. Each try waits longer.
        let seconds = [20, 60, 180][min(attempts, 2)]
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            carryOn()
        }
    }

    /// Only needed while a dropped connection has not come back.
    func stopWatchingNetwork() {
        network?.cancel()
        network = nil
    }
    private func connection(_ online: Bool) {
        defer { wasOffline = !online }
        guard online, wasOffline else { return }
        stopWatchingNetwork()
        Task {
            // A new connection needs a moment before it carries data.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            carryOn()
        }
    }

    /// Goes on with what was interrupted. Never with what somebody stopped, and never past
    /// a save nobody knows the fate of.
    func carryOn() {
        guard switches.carryOn, foreground, !consoleBusy, signedIn else { return }
        let open = interrupted.compactMap { line[$0] }.filter { $0.isOpen && !queue.contains($0.id) }
        guard !open.isEmpty, AutoResume.allowed(attempts: attempts, waiting: open.count, unconfirmed: open.filter { $0.state == .sending }.count) else { return }
        attempts += 1
        log("Work", "Continuing, try \(attempts) of \(AutoResume.limit)")
        goOn(open.map(\.id))
    }

    // MARK: Uploading once more

    func canSendAgain(_ item: WorkItem) -> Bool { line.companions(of: item).contains { line.canSendAgain($0, active: isLocked($0.id)) } }

    /// Only somebody who looked at GarlicSaves, or saw it fail, can decide this.
    func sendAgain(_ id: UUID) {
        guard let item = line[id], canSendAgain(item) else { return }
        let all = line.companions(of: id)
        var next = line
        next.sendAgain(id)
        do { try keep(next, anyway: false) } catch { status = error.localizedDescription; return }
        problem = nil
        if signedIn { attempts = 0; goOn(Array(all)) }
    }
}
