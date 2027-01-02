import Foundation

/// When the files of a save were last saved, as the archive it came in tells.
public enum SaveDates {
    private static let start = Date(timeIntervalSince1970: 1_356_998_400)
    private static let half: TimeInterval = 1800

    /// An archive can also hold the time when somebody packed it. Those dates say nothing,
    /// so then there are none.
    /// - Parameters:
    ///   - saved: when the PS5 says that the save was saved last.
    ///   - arrived: when it came to this device.
    public static func real(_ found: [String: Date], saved: Date?, arrived: Date?, now: Date = Date()) -> [String: Date] {
        var dates = found.filter { $0.value >= start && $0.value <= now.addingTimeInterval(86_400) }
        let own = dates.filter { !SaveFiles.isSystem($0.key) }.values
        guard var newest = own.max(), var oldest = own.min() else { return [:] }
        if let saved {
            // Archives keep the time of a clock on the wall, without saying where that wall is.
            let away = saved.timeIntervalSince(newest), shift = (away / half).rounded() * half
            if shift != 0, abs(shift) <= 14 * 3600, abs(away - shift) <= 120 {
                dates = dates.mapValues { $0.addingTimeInterval(shift) }
                newest += shift
                oldest += shift
            }
            // Nothing in a save is newer than the save.
            guard newest <= saved.addingTimeInterval(600) else { return [:] }
        }
        if let arrived, oldest >= arrived.addingTimeInterval(-60) { return [:] }
        // Many files from the same moment were written in one go, unless the save is from that moment, too.
        if own.count > 3, newest.timeIntervalSince(oldest) < 120, saved.map({ abs($0.timeIntervalSince(newest)) > 600 }) ?? true { return [:] }
        return dates
    }

    /// What the table of an archive says, without looking at the files themselves.
    public static func written(in archive: URL) -> [String: Date] {
        guard let zip = try? ZipArchive(archive) else { return [:] }
        return Dictionary(zip.files.compactMap { file in file.date.map { (file.name, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}

/// How the saves of a game and the files in them are sorted.
public enum SaveOrder: String, CaseIterable, Sendable {
    case name, saved, size

    public func sorted(_ files: [SaveFile], turned: Bool = false) -> [SaveFile] {
        func byName(_ a: SaveFile, _ b: SaveFile) -> ComparisonResult { a.path.localizedStandardCompare(b.path) }
        let list = files.sorted { a, b in
            switch self {
            case .name: return byName(a, b) == .orderedAscending
            // The highest number is most likely the newest one.
            case .saved:
                let x = a.date ?? .distantPast, y = b.date ?? .distantPast
                return x == y ? byName(a, b) == .orderedDescending : x > y
            case .size: return a.bytes == b.bytes ? byName(a, b) == .orderedDescending : a.bytes > b.bytes
            }
        }
        return turned ? list.reversed() : list
    }
}
