import Foundation
import UIKit
import GarlicCore

/// One line of the log.
struct LogLine: Codable, Identifiable {
    var id = UUID()
    let date: Date
    let topic: String
    let words: String
    /// More about it, such as the save and its size.
    var detail: String?
    /// Something went wrong that nobody asked for.
    var problem: Bool?

    var text: String { "\(date.ISO8601Format()) [\(topic)] \(words)" + (detail.map { " (\($0))" } ?? "") }
}

/// The log: what the app did in the last three hours. Keys, accounts, names and
/// addresses never get into it, so it can be shown to somebody who helps.
extension Model {
    func log(_ topic: String, _ words: String, _ detail: String? = nil, problem: Bool = false) {
        let words = String(hidingPeople(words.trimmingCharacters(in: .whitespacesAndNewlines)).prefix(1000))
        guard !words.isEmpty, logLines.last.map({ $0.topic != topic || $0.words != words }) ?? true else { return }
        let line = LogLine(date: Date(), topic: topic, words: words, detail: detail.map(hidingPeople), problem: problem ? true : nil)
        logLines.append(line)
        if UICheckSeed.active, topic == "Cloud" || topic == "Work" || problem { Chain.note("log \(topic): \(words)") }
        if busy, topic != "PS5" {
            workLines.append(line)
            if workLines.count > 400 { workLines.removeFirst(100) }
        }
        tidyLog(line.date)
    }

    func tidyLog(_ now: Date = Date()) {
        logLines.removeAll { $0.date < now.addingTimeInterval(-3 * 3600) }
        // Lines come many at a time, so they are written down together.
        guard logTask == nil else { return }
        logTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self?.keepLog()
        }
    }
    func keepLog() {
        logTask?.cancel()
        logTask = nil
        try? JSONEncoder().encode(logLines).write(to: logFile, options: [.atomic, .completeFileProtection])
    }

    func clearLog() {
        logLines = []
        try? FileManager.default.removeItem(at: logFile)
    }

    var logText: String { (["GarlicTransfer \(AppBuild.display), \(Here.system) \(UIDevice.current.systemVersion)"] + logLines.map(\.text)).joined(separator: "\n") }

    /// Everything that could unlock something.
    private var keys: [String] { [signIn?.key, signIn?.installation, signInCode?.code].compactMap { $0 } + line.items.flatMap { [$0.job?.job_id, $0.job?.job_token].compactMap { $0 } } }

    /// A text without keys, accounts and names.
    func hidingPeople(_ words: String) -> String {
        let names = accounts.accounts.map(\.name) + located.map(\.name) + consoleUsers.map(\.name) + [selectedConsole?.name, garlicAccount?.name, signIn?.name].compactMap { $0 }
        return PrivacyText.withoutPeople(words, names: names, known: keys + accounts.accounts.map(\.accountID) + line.items.flatMap { [$0.account, $0.owner ?? ""] })
    }

    /// A message for the screen. Keys never show, and in Privacy Mode neither do people.
    func shown(_ words: String, privacy: Bool) -> String { privacy ? hidingPeople(words) : PrivacyText.withoutKeys(words, known: keys) }
}
