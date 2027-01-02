import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends a large file to GarlicSaves in numbered pieces, several at a time. What
/// has arrived is written down next to the file, so an upload that broke off
/// carries on with the missing pieces, even after the app was closed.
struct PieceUpload: Sendable {
    /// How this upload talks to the server. `sent` counts the bytes of one piece on their way.
    let ask: @Sendable (URLRequest, _ sent: @escaping TransferProgress) async throws -> GarlicSaves.Answer
    /// Throws what the server says when it refuses.
    let accept: @Sendable (GarlicSaves.Answer) throws -> Void
    let request: @Sendable (_ path: String) -> URLRequest
    let report: @Sendable (String) async -> Void
    /// The same in numbers.
    var tell: @Sendable (WorkNews) async -> Void = { _ in }
    let progress: TransferProgress

    /// GarlicSaves refuses larger pieces. Files up to this size go as a whole.
    static let piece = 10 * 1024 * 1024
    var pieceSize = PieceUpload.piece
    /// Pieces on their way at the same time. Drops to one when the server has enough.
    var lanes = 3
    static let tries = 5
    /// The first rest before a piece is sent again. It doubles each time.
    var rest: TimeInterval = 1
    /// The server does not say how long it keeps unfinished uploads. Older ones start over.
    static let keep: TimeInterval = 12 * 3600

    /// What is written down.
    struct Notes: Codable, Equatable {
        var upload: String
        var size: Int
        var pieceSize: Int
        var changed: Date?
        var started: Date
        var arrived: Set<Int>
    }

    static func notes(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(".pieces-" + file.lastPathComponent)
    }

    /// The server no longer knows an upload that was started earlier.
    private struct Forgotten: Error {}

    /// - Returns: the server's name for the finished upload.
    func send(_ file: URL, size: Int) async throws -> String {
        let place = Self.notes(for: file), changed = Self.changed(file)
        await report("Preparing save upload…")
        if let data = try? Data(contentsOf: place), let notes = try? JSONDecoder().decode(Notes.self, from: data),
           notes.size == size, notes.pieceSize == pieceSize, notes.changed == changed, !notes.arrived.isEmpty, Date().timeIntervalSince(notes.started) < Self.keep {
            do { return try await send(file, notes, at: place, resumed: true) } catch is Forgotten {}
        }
        try? FileManager.default.removeItem(at: place)
        let fresh = Notes(upload: try await begin(file.lastPathComponent, size), size: size, pieceSize: pieceSize, changed: changed, started: Date(), arrived: [])
        return try await send(file, fresh, at: place, resumed: false)
    }

    private static func changed(_ file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }

    private func begin(_ name: String, _ size: Int) async throws -> String {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"), !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw GarlicError.told("Invalid save filename.")
        }
        var start = request("api/upload/init")
        start.setValue("application/json", forHTTPHeaderField: "Content-Type")
        start.httpBody = try JSONSerialization.data(withJSONObject: ["filename": name, "total_size": size, "chunk_size": pieceSize])
        let answer = try await ask(start) { _, _ in }
        try accept(answer)
        struct Started: Decodable { let upload_id: String }
        let id = try JSONDecoder().decode(Started.self, from: answer.body).upload_id
        // The name becomes part of an address, so it has to look exactly as expected.
        guard UUID(uuidString: id) != nil, id == id.lowercased() else { throw GarlicError.told("Invalid staged upload ID.") }
        return id
    }

    private func send(_ file: URL, _ notes: Notes, at place: URL, resumed: Bool) async throws -> String {
        var notes = notes
        let count = (notes.size + pieceSize - 1) / pieceSize
        var missing = (0..<count).filter { !notes.arrived.contains($0) }[...]
        let tally = Tally(size: Int64(notes.size), arrived: notes.arrived.reduce(0) { $0 + Int64(length($1, of: notes.size)) }, lanes: lanes)
        if resumed { await report("Carrying on where the upload stopped…") }
        await report(notes.arrived.isEmpty ? "Sending \(count) parts." : "\(notes.arrived.count) of \(count) parts are there already.")
        await tell(.parts(notes.arrived.count, of: count))
        try await withThrowingTaskGroup(of: Int.self) { group in
            var underway = 0
            func fill() {
                while underway < tally.lanes, let index = missing.popFirst() {
                    underway += 1
                    let id = notes.upload, size = notes.size
                    group.addTask {
                        try await piece(index, of: file, size: size, upload: id, resumed: resumed, tally: tally)
                        return index
                    }
                }
            }
            fill()
            while let index = try await group.next() {
                underway -= 1
                notes.arrived.insert(index)
                try? JSONEncoder().encode(notes).write(to: place, options: .atomic)
                await tell(.parts(notes.arrived.count, of: count))
                fill()
            }
        }
        await report("Finalizing save upload…")
        guard Self.changed(file) == notes.changed, (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == notes.size else {
            try? FileManager.default.removeItem(at: place)
            throw GarlicError.told("Save changed while uploading.")
        }
        let answer = try await patient(request("api/upload/\(notes.upload)/complete")) { _, _ in }
        if resumed, Self.forgotten(answer.status) { throw Forgotten() }
        try accept(answer)
        struct Finished: Decodable { let ok: Bool; let upload_id: String }
        let finished = try JSONDecoder().decode(Finished.self, from: answer.body)
        guard finished.ok, finished.upload_id == notes.upload else { throw GarlicError.told("Upload completion was not confirmed.") }
        try? FileManager.default.removeItem(at: place)
        return notes.upload
    }

    private func length(_ index: Int, of size: Int) -> Int { min(pieceSize, size - index * pieceSize) }

    private static func forgotten(_ status: Int) -> Bool { [400, 404, 409, 410, 422].contains(status) }

    private func piece(_ index: Int, of file: URL, size: Int, upload: String, resumed: Bool, tally: Tally) async throws {
        try Task.checkCancellation()
        let length = length(index, of: size), reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        try reader.seek(toOffset: UInt64(index * pieceSize))
        guard let bytes = try reader.read(upToCount: length), bytes.count == length else { throw GarlicError.told("Save changed while uploading.") }
        var chunk = request("api/upload/\(upload)/chunk/\(index)")
        chunk.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        chunk.httpBody = bytes
        let answer = try await patient(chunk, part: index + 1, tally: tally) { sent, _ in
            let done = tally.moving(index, min(Int64(length), sent))
            await progress(done, Int64(size))
        }
        if resumed, Self.forgotten(answer.status) { throw Forgotten() }
        try accept(answer)
        struct Arrived: Decodable { let ok: Bool; let index: Int }
        let arrived = try JSONDecoder().decode(Arrived.self, from: answer.body)
        guard arrived.ok, arrived.index == index else { throw GarlicError.told("Chunk confirmation failed.") }
        await progress(tally.moving(index, Int64(length)), Int64(size))
    }

    /// Sends again after a short rest when the network or the server stumbles. The
    /// server knows each piece by its number, so sending one twice does no harm.
    /// - Parameter part: which piece it is, counted from one.
    private func patient(_ request: URLRequest, part: Int? = nil, tally: Tally? = nil, _ sent: @escaping TransferProgress) async throws -> GarlicSaves.Answer {
        for attempt in 1... {
            try Task.checkCancellation()
            var pause = rest * TimeInterval(1 << (attempt - 1)), why: String
            do {
                let answer = try await ask(request, sent)
                why = "GarlicSaves answered \(answer.status)"
                guard GarlicSaves.isPassing(answer.status), attempt < Self.tries else {
                    if let part, !(200..<300).contains(answer.status), attempt > 1 { await tell(.again(part: part, tries: attempt, because: why)) }
                    return answer
                }
                // It is busy. One piece at a time from here on.
                tally?.slowDown()
                if answer.status == 429 {
                    pause = max(pause, min(120, answer.rest ?? 30))
                }
            } catch let error as URLError {
                why = error.localizedDescription
                guard !Task.isCancelled, attempt < Self.tries, GarlicSaves.isPassing(error) else {
                    if let part, !Task.isCancelled, attempt > 1 { await tell(.again(part: part, tries: attempt, because: why)) }
                    throw error
                }
            }
            if let part { await tell(.again(part: part, tries: attempt, because: why)) }
            await report("\(part.map { "Part \($0)" } ?? "The end of the upload") did not arrive: \(why). Try \(attempt + 1) of \(Self.tries) in \(Int(pause.rounded(.up))) s.")
            try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
        }
        throw GarlicError.tooLate
    }

    /// Adds up the bytes of all pieces that are on their way.
    private final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private let size: Int64, arrived: Int64
        private var pieces: [Int: Int64] = [:]
        private var open: Int
        private var highest: Int64

        init(size: Int64, arrived: Int64, lanes: Int) {
            self.size = size
            self.arrived = arrived
            open = max(1, lanes)
            highest = arrived
        }

        var lanes: Int {
            lock.lock()
            defer { lock.unlock() }
            return open
        }

        func slowDown() {
            lock.lock()
            open = 1
            lock.unlock()
        }

        /// The whole amount so far. Never goes back when a piece is sent again.
        func moving(_ index: Int, _ bytes: Int64) -> Int64 {
            lock.lock()
            defer { lock.unlock() }
            pieces[index] = max(bytes, pieces[index] ?? 0)
            highest = max(highest, min(size, arrived + pieces.values.reduce(0, +)))
            return highest
        }
    }
}
