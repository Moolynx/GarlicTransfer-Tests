import Foundation

/// When what happened for the first time. One line in the log shows where a transfer lost time.
final class LinkTimes: @unchecked Sendable {
    private let lock = NSLock()
    private let start = LinkWait.now
    private var marks: [(name: String, after: TimeInterval)] = []

    func mark(_ name: String) {
        lock.lock()
        defer { lock.unlock() }
        guard !marks.contains(where: { $0.name == name }) else { return }
        marks.append((name, LinkWait.now - start))
    }

    /// "seen 1.2, chosen 8.4, connected 8.5, end 31.0"
    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return (marks + [("end", LinkWait.now - start)]).map { $0.name + String(format: " %.1f", $0.after) }.joined(separator: ", ")
    }
}
