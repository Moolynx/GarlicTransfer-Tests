import GarlicCore
import UIKit
import BackgroundTasks

/// Time to go on while another app is in front.
///
/// iPadOS gives every app a few seconds. From version 26 on, it also lets work that a
/// person started go on for as long as it moves, and shows its progress. The app only
/// asks for that when somebody leaves it, unless it once came too late that way.
@MainActor final class BackgroundTime {
    private struct Shown {
        var title = "GarlicTransfer"
        var detail = "Working"
        var share = 0.0
    }

    private var running = false
    private var shown = Shown()
    private var note: ((String) -> Void)?
    private var ranOut: (() -> Void)?
    private var seconds = UIBackgroundTaskIdentifier.invalid
    private var watching: [NSObjectProtocol] = []
    /// The long kind: what was asked for, and what iPadOS gave.
    private var asked: String?
    private var given: BGTask?

    private static let hurryKey = "askForBackgroundTimeAtOnce"
    private var hurry: Bool {
        get { UserDefaults.standard.bool(forKey: Self.hurryKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.hurryKey) }
    }

    /// - Parameters:
    ///   - note: something for the log.
    ///   - ranOut: the work has to stop now.
    func begin(note: @escaping (String) -> Void, ranOut: @escaping () -> Void) {
        end(worked: false)
        running = true
        shown = Shown()
        self.note = note
        self.ranOut = ranOut
        askForSeconds()
        let center = NotificationCenter.default
        watching = [
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.left() } },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.cameBack() } },
        ]
        if hurry || UIApplication.shared.applicationState != .active { left() }
    }

    func show(_ title: String, _ detail: String, _ share: Double) {
        shown = Shown(title: title, detail: detail, share: share)
        update()
    }

    func end(worked: Bool) {
        running = false
        watching.forEach(NotificationCenter.default.removeObserver)
        watching = []
        giveBack(worked: worked)
        giveBackSeconds()
        note = nil
        ranOut = nil
    }

    // MARK: The seconds every app gets

    private func askForSeconds() {
        guard seconds == .invalid else { return }
        seconds = UIApplication.shared.beginBackgroundTask(withName: "GarlicTransfer") { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.giveBackSeconds()
                guard self.running, self.given == nil else { return }
                // The long kind did not come in time. Next time it is asked for sooner.
                self.hurry = true
                self.ranOut?()
            }
        }
    }

    private func giveBackSeconds() {
        guard seconds != .invalid else { return }
        UIApplication.shared.endBackgroundTask(seconds)
        seconds = .invalid
    }

    // MARK: As long as it takes

    private func giveBack(worked: Bool) {
        given?.expirationHandler = nil
        given?.setTaskCompleted(success: worked)
        given = nil
        if let asked { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: asked) }
        asked = nil
    }

    /// The app shows the progress itself again.
    private func cameBack() {
        guard running, !hurry else { return }
        giveBack(worked: true)
        askForSeconds()
    }

    #if compiler(>=6.2)
    private func left() {
        guard running, asked == nil, given == nil, #available(iOS 26.0, *), let app = Bundle.main.bundleIdentifier else { return }
        // Feather signs the app under another name when the certificate does not know this one. iPadOS would end an app that asks under a name it did not announce.
        let announced = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        guard announced.contains(app + ".work.*") else { note?("This \(Here.device) does not give extra time to an app that was signed under another name."); return }
        let name = app + ".work." + UUID().uuidString
        let known = BGTaskScheduler.shared.register(forTaskWithIdentifier: name, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, self.running, self.asked == name else { task.setTaskCompleted(success: false); return }
                self.take(task)
            }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: name, title: shown.title, subtitle: shown.detail)
        // Later is too late.
        request.strategy = .fail
        do {
            guard known else { return }
            asked = name
            try BGTaskScheduler.shared.submit(request)
        } catch {
            asked = nil
            hurry = true
            note?("\(Here.system) gives no extra time in the background: \(error.localizedDescription)")
        }
    }

    private func take(_ task: BGTask) {
        given = task
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, self.running else { return }
                self.giveBack(worked: false)
                self.ranOut?()
            }
        }
        giveBackSeconds()
        update()
        note?("\(Here.system) lets the work continue in the background.")
    }

    private func update() {
        guard #available(iOS 26.0, *), let task = given as? BGContinuedProcessingTask else { return }
        task.progress.totalUnitCount = 1000
        task.progress.completedUnitCount = Int64(max(0, min(1, shown.share)) * 1000)
        task.updateTitle(shown.title, subtitle: shown.detail)
    }
    #else
    private func left() {}
    private func update() {}
    #endif
}
