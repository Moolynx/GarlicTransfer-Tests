import Foundation

/// Carries the parts of a cloud backup to the storage of GarlicSaves, or a whole one back.
/// iPadOS does the work itself, so it goes on while the app sleeps.
@MainActor final class CloudMover: NSObject {
    nonisolated static let name = "com.moolynx.garlictransfer.cloud"
    /// How one transfer ended.
    struct Ending {
        /// What the storage answered. Nil when there was no answer.
        let status: Int?
        let error: (any Error)?
        /// iPadOS did not want to do it at all. The app does it itself from now on, which is no failure.
        var refused = false
        var good: Bool { error == nil && status.map { (200..<300).contains($0) } == true }
        /// iPadOS ended it because the app was swiped away, or somebody pressed Stop.
        var ended: Bool { (error as? URLError)?.code == .cancelled }
        var words: String { error?.localizedDescription ?? status.map { "The storage answered \($0)" } ?? "There was no answer" }
    }

    /// Called with the job, so that nothing of an older one gets mixed up.
    var sent: (_ job: UUID, _ part: Int, _ bytes: Int64) -> Void = { _, _, _ in }
    var partOver: (_ job: UUID, _ part: Int, _ ending: Ending) -> Void = { _, _, _ in }
    var received: (_ job: UUID, _ bytes: Int64) -> Void = { _, _ in }
    /// The file is in its place when it ended well.
    var fileOver: (_ job: UUID, _ ending: Ending) -> Void = { _, _ in }
    /// Where a download goes.
    var landing: (_ job: UUID) -> URL? = { _ in nil }
    /// iPadOS woke the app and has told everything it had to say.
    private(set) var told = false
    /// The app sends by itself, because iPadOS does not do it. Then it has to stay open.
    private(set) var alone = false

    private lazy var session: URLSession = {
        let settings = URLSessionConfiguration.background(withIdentifier: Self.name)
        settings.isDiscretionary = false
        settings.sessionSendsLaunchEvents = true
        settings.httpMaximumConnectionsPerHost = 3
        settings.timeoutIntervalForResource = 2 * 86_400
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        return URLSession(configuration: settings, delegate: self, delegateQueue: .main)
    }()

    private lazy var own: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpMaximumConnectionsPerHost = 3
        settings.waitsForConnectivity = true
        settings.timeoutIntervalForResource = 2 * 86_400
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        return URLSession(configuration: settings, delegate: self, delegateQueue: .main)
    }()
    private var now: URLSession { alone ? own : session }

    /// Hears again what iPadOS did for an earlier run of the app.
    func listen() { told = false; _ = session }
    /// Every new job asks iPadOS first.
    func start() { alone = false }

    /// - Parameter mobile: somebody agreed to mobile data. Otherwise it waits for Wi-Fi.
    private func request(_ place: URL, _ method: String, mobile: Bool) -> URLRequest {
        var request = URLRequest(url: place, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.allowsCellularAccess = mobile
        request.allowsExpensiveNetworkAccess = mobile
        return request
    }
    func send(_ part: Int, of job: UUID, _ file: URL, to place: URL, mobile: Bool) {
        let task = now.uploadTask(with: request(place, "PUT", mobile: mobile), fromFile: file)
        task.taskDescription = "\(job.uuidString) \(part)"
        task.resume()
    }
    func get(_ job: UUID, from place: URL, mobile: Bool) {
        let task = now.downloadTask(with: request(place, "GET", mobile: mobile))
        task.taskDescription = "\(job.uuidString) file"
        task.resume()
    }
    /// What is still under way for a job.
    func running(_ job: UUID) async -> (parts: [Int: Int64], file: Bool) {
        var parts: [Int: Int64] = [:], file = false
        for task in await now.allTasks where task.state == .running || task.state == .suspended {
            guard let (owner, part) = Self.read(task), owner == job else { continue }
            if let part { parts[part] = task.countOfBytesSent } else { file = true }
        }
        return (parts, file)
    }
    func stop() {
        session.getAllTasks { $0.forEach { $0.cancel() } }
        if alone { own.getAllTasks { $0.forEach { $0.cancel() } } }
    }

    nonisolated private static func read(_ task: URLSessionTask) -> (job: UUID, part: Int?)? {
        let words = task.taskDescription?.split(separator: " ") ?? []
        guard words.count == 2, let job = UUID(uuidString: String(words[0])) else { return nil }
        return (job, Int(words[1]))
    }
}

// Everything is told on the main queue.
extension CloudMover: URLSessionDataDelegate, URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData count: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard let (job, part) = Self.read(task), let part else { return }
        MainActor.assumeIsolated { sent(job, part, totalBytesSent) }
    }
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData count: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let (job, _) = Self.read(downloadTask) else { return }
        MainActor.assumeIsolated { received(job, totalBytesWritten) }
    }
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let (job, _) = Self.read(downloadTask), (downloadTask.response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true else { return }
        MainActor.assumeIsolated {
            guard let place = landing(job) else { return }
            try? FileManager.default.removeItem(at: place)
            try? FileManager.default.moveItem(at: location, to: place)
        }
    }
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let (job, part) = Self.read(task) else { return }
        let by = session.configuration.identifier != nil, no: [URLError.Code] = [.unknown, .backgroundSessionWasDisconnected, .backgroundSessionInUseByAnotherProcess, .backgroundSessionRequiresSharedContainer]
        let refused = by && task.response == nil && (error as? URLError).map { no.contains($0.code) } == true
        let ending = Ending(status: (task.response as? HTTPURLResponse)?.statusCode, error: error, refused: refused)
        MainActor.assumeIsolated {
            if refused { alone = true }
            if let part { partOver(job, part, ending) } else { fileOver(job, ending) }
        }
    }
    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { MainActor.assumeIsolated { told = true } }
}
