import Foundation
import GarlicCore

/// Everything the app puts down for a while: shared saves on their way, exports, picked
/// files, and what a job works with. Nothing in here is ever the only copy of a save.
enum TempFiles {
    private static func inside(_ folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }
    /// Another app may still copy a save that was dragged there, and downloads belong to the system.
    private static func isShared(_ file: URL) -> Bool {
        guard ["SaveDrag-", "ps5-list-", "CFNetworkDownload"].contains(where: file.lastPathComponent.hasPrefix) else { return false }
        let made = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
        return Date().timeIntervalSince(made) < 600
    }
    /// - Parameters:
    ///   - keep: folders that somebody still uses.
    ///   - start: the app only just started, so nothing is in use.
    static func all(_ home: URL, but keep: [URL], start: Bool = false) -> [URL] {
        let kept = Set(keep.map { $0.standardizedFileURL.path })
        return (inside(FileManager.default.temporaryDirectory) + ["Staging", "Upload", "Cloud"].flatMap { inside(home.appendingPathComponent($0, isDirectory: true)) })
            .filter { !kept.contains($0.standardizedFileURL.path) && (start || !isShared($0)) }
    }
    static func size(_ files: [URL]) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        func size(_ file: URL) -> Int64 { Int64((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0) }
        return files.reduce(0) { sum, file in
            guard (try? file.resourceValues(forKeys: keys))?.isDirectory == true else { return sum + size(file) }
            let parts = FileManager.default.enumerator(at: file, includingPropertiesForKeys: Array(keys))
            return sum + (parts?.reduce(Int64(0)) { $0 + (($1 as? URL).map(size) ?? 0) } ?? 0)
        }
    }
    static func remove(_ files: [URL]) { for file in files { try? FileManager.default.removeItem(at: file) } }
}

@MainActor extension Model {
    /// What is in use, although no job runs.
    private var usedForNow: [URL] { ([saveExport?.folder, sharedFolder, importQuestion?.folder, uploadFolder, cloud.folder] + readyExports.map(\.folder)).compactMap { $0 } }
    /// Somebody works with temporary files right now.
    private var usesTempFiles: Bool { busy || !fileTasks.isEmpty || transferring || gettingShared || pickingFiles || offering > 0 }

    /// Deletes everything temporary that nobody uses: after each job, in the background, and when the app starts.
    func cleanUp() {
        guard !usesTempFiles else { return }
        let files = TempFiles.all(home, but: usedForNow)
        guard !files.isEmpty else { return }
        Task.detached(priority: .utility) { TempFiles.remove(files) }
    }
    func measureTempFiles() async {
        let files = TempFiles.all(home, but: [], start: true) + passingFolders
        tempBytes = await Task.detached(priority: .utility) { TempFiles.size(files) }.value
    }
    /// The button in the settings.
    func deleteTempFiles() async {
        guard !usesTempFiles else { return }
        dropPassing()
        let files = TempFiles.all(home, but: usedForNow)
        await Task.detached(priority: .userInitiated) { TempFiles.remove(files) }.value
        await measureTempFiles()
    }
    var canDeleteTempFiles: Bool { !usesTempFiles }

    // MARK: Free space

    nonisolated static var freeSpace: Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }
    /// Why there is no room for this much more. Nil when there is, or when the system does not say.
    func roomProblem(_ bytes: Int64) -> String? {
        // The system needs some room of its own.
        guard let free = Self.freeSpace, bytes > 0, free < bytes + 300_000_000 else { return nil }
        return "This needs about \(size(bytes)), and only \(size(free)) is free on this \(Here.device). Delete something first, for example in Settings, Storage."
    }
}
