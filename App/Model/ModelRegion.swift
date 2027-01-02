import Foundation
import GarlicCore

/// The save whose key is used for another region. Nothing else of it is.
enum KeySource: Equatable {
    /// One that is here, decrypted or not.
    case here(UUID)
    /// An encrypted file that was picked for this.
    case file(URL)
}
/// A save that is here and could give the key.
struct KeySave: Identifiable {
    let id: UUID
    let title: String
    /// "From your PS5 on 28 Dec 2026"
    let detail: String
    /// It is encrypted, so it has to be decrypted for its key first.
    let shut: Bool
}

/// The PS5 only loads a save of another region with the key of that region in it. Every save from there has it.
extension Model {
    func learn(_ sample: RegionChange.Sample) {
        guard regionKeys[sample.game] != sample.key else { return }
        regionKeys[sample.game] = sample.key
        RegionKeys.save(regionKeys, home)
    }
    /// A save that was made by the game itself on the PS5. Its key is right for sure.
    private func isGenuine(_ item: WorkItem) -> Bool { item.isDone && item.operation == .decrypt && item.community != true && cameFromConsole(item.id) }
    /// Remembers the keys of saves that were just decrypted, also for when they are deleted.
    func learnKeys(from ids: Set<UUID>) async {
        for item in items where ids.contains(item.id) && isGenuine(item) {
            guard let game = gameID(of: item.id), regionKeys[game] == nil, let archive = result(of: item) else { continue }
            if let found = try? await aside(.userInitiated, { try RegionChange.sample(archive, of: game) }) { learn(found) }
        }
    }
    /// Looks for the key in the saves that are here.
    func findKey(_ game: String) async {
        guard regionKeys[game] == nil, let newest = items.last(where: { isGenuine($0) && gameID(of: $0.id) == game }) else { return }
        await learnKeys(from: [newest.id])
    }

    /// The saves of this version that are here, the best ones first.
    func keySaves(_ game: String) -> [KeySave] {
        guard GameID.isPS5(game), let entries = gameEntries().first(where: { $0.id == game }) else { return [] }
        let jobs = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var open: [KeySave] = [], shut: [KeySave] = []
        for version in entries.versions {
            for entry in version.entries {
                // One that was made for this version here only has the key somebody gave it.
                guard version.source != .region, version.source != .account else { continue }
                let day = when(entry.downloaded, inside: true), ago = entry.downloaded.timeIntervalSinceNow > -2 * 86_400 ? ", " : " on "
                let from: String
                switch version.source {
                case .console: from = version.cloud ? "From cloud" : "From your PS5"
                case .community: from = "Shared save"
                default: from = "From Files"
                }
                if let copy = entry.editable, jobs[copy.id]?.isDone == true { open.append(KeySave(id: copy.id, title: entry.title, detail: from + (ago == " on " && version.source == .community ? ", " : ago) + day, shut: false)) }
                else if let file = entry.original, file.blocked == nil { shut.append(KeySave(id: file.id, title: entry.title, detail: "Encrypted, 1 more job", shut: true)) }
            }
        }
        return Array((open + shut).prefix(12))
    }

    /// Takes the key out of what somebody picked in the Files app.
    /// - Returns: the encrypted save, when it has to be decrypted for that first.
    func keyFile(_ picked: URL, for game: String) async throws -> URL? {
        let folder = try LibraryDrag.makeFolder()
        do {
            let found = try await aside(.userInitiated) { () throws -> (sample: RegionChange.Sample?, file: URL?) in
                let copy = try PickedFile.take(picked, to: folder)
                if SharedSaves.isDecrypted(copy) { return (try RegionChange.sample(copy, of: game), nil) }
                return (nil, try SaveImport.images(in: copy, staging: folder.appendingPathComponent("open")).first?.file)
            }
            if let sample = found.sample {
                learn(sample)
                try? FileManager.default.removeItem(at: folder)
                return nil
            }
            guard let file = found.file else { throw GarlicError.told("There is no save in this file that can be used.") }
            return file
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
    /// The key of a decrypted save that is here.
    func keySave(_ id: UUID, for game: String) async throws {
        guard let archive = resultFile(id) else { throw GarlicError.told("This save is not here any more.") }
        learn(try await aside(.userInitiated) { try RegionChange.sample(archive, of: game) })
    }
}
