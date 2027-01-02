import Foundation

/// A save that GarlicSaves works on, or that came out of that. Saves from the PS5
/// itself are kept somewhere else, and never change.
public struct WorkItem: Codable, Identifiable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        /// In line.
        case waiting
        /// On its way. When the app finds one like this after a start, nobody knows whether it arrived.
        case sending
        /// GarlicSaves has it, and there is a receipt.
        case accepted
        /// GarlicSaves does not know the receipt any more.
        case lost
        case failed
        case done
    }

    public let id: UUID
    public let operation: Operation
    /// Who the result is for. Empty for a decrypted save, which stays with its owner.
    public let account: String
    /// The name of the save on the PS5, or of the file it came in.
    public let slot: String
    /// The save this one is made from.
    public var source: UUID?
    /// The game the result is for, when it is another version, or when nothing else says it.
    public var game: String?
    public let added: Date
    /// Saves that were asked for together.
    public var batch: UUID
    /// The name of the file GarlicSaves gets, in the folder of this save.
    public let input: String

    public var state = State.waiting
    public var job: Job?
    /// Small saves share a job. This is the first of them, for all of them.
    public var leader: UUID?
    /// The encrypted file that has to come back out of a shared job.
    public var image: SaveFolder.Image?
    /// Must not share a job, because one was refused.
    public var alone = false
    /// Goes to GarlicSaves without compression, because the smaller archive did not work.
    public var loose: Bool?
    /// Why it failed, in the words of GarlicSaves.
    public var trouble: String?

    /// The name of the result, in the same folder.
    public var output: String?
    public var finished: Date?
    /// Who a decrypted save belongs to, as the save says.
    public var owner: String?

    /// Files that were picked together.
    public var picked: UUID?
    /// It was encrypted when it came, and goes to the PS5 as it is.
    public var cameEncrypted = false
    /// The save on the PS5 that this one takes the place of, or one of the same game.
    public var replaces: UUID?
    public var joins: UUID?
    /// It is, or was made from, a save that somebody shared.
    public var community: Bool?
    /// What somebody called the shared save this is a part of.
    public var shared: String?
    /// Made for one upload and deleted afterwards: a save of another account, signed for the user's own one.
    public var passing: Bool?

    public init(id: UUID = UUID(), _ operation: Operation, slot: String, input: String, account: String = "", source: UUID? = nil, game: String? = nil, added: Date = Date()) {
        self.id = id
        self.operation = operation
        self.slot = slot
        self.input = input
        self.account = account
        self.source = source
        self.game = game
        self.added = added
        batch = id
    }

    public var isDone: Bool { state == .done }
    /// Still something to do for this app.
    public var isOpen: Bool { state != .done && state != .failed && state != .lost }
}

/// All those saves, in the order they were added, and the rules for what may
/// happen to them. The most important one: nothing is ever sent twice unless
/// somebody says so, because every job counts.
public struct WorkLine: Codable, Equatable, Sendable {
    public private(set) var items: [WorkItem] = []

    public init(_ items: [WorkItem] = []) { self.items = items }

    public subscript(id: UUID) -> WorkItem? { items.first { $0.id == id } }

    private mutating func change(_ ids: Set<UUID>, _ work: (inout WorkItem) -> Void) {
        for index in items.indices where ids.contains(items[index].id) { work(&items[index]) }
    }

    // MARK: In line

    /// - Parameter batch: what was asked for together gets the same one. Without it, this is all of it.
    public mutating func add(_ new: [WorkItem], batch: UUID = UUID()) {
        for item in new {
            var item = item
            item.batch = batch
            items.append(item)
        }
    }

    /// Everything that is not over, whoever works on it.
    public var open: [WorkItem] { items.filter(\.isOpen) }

    /// A save and the ones it shares a job with.
    public func companions(of item: WorkItem) -> [WorkItem] { item.leader == nil ? [item] : items.filter { $0.leader == item.leader } }
    public func companions(of id: UUID) -> Set<UUID> { self[id].map { Set(companions(of: $0).map(\.id)) } ?? [] }

    // MARK: What to do next

    public enum Step: Equatable, Sendable {
        case follow(UUID, Job)
        case send(UUID)
    }

    /// What GarlicSaves already has comes first, because it is paid for. Only one save is sent at a time.
    /// - Parameters:
    ///   - queue: what may be worked on, in the order it was asked for.
    ///   - busy: the jobs somebody is looking after already.
    ///   - most: how many jobs may run at once.
    public func next(_ queue: [UUID], busy: Set<UUID>, sending: Bool, most: Int, maySend: Bool) -> Step? {
        guard busy.count + (sending ? 1 : 0) < most else { return nil }
        let open = queue.compactMap { self[$0] }.filter { $0.isOpen && ($0.leader == nil || $0.leader == $0.id) }
        for item in open where item.state == .accepted && !busy.contains(item.id) { if let job = item.job { return .follow(item.id, job) } }
        guard maySend, !sending else { return nil }
        // Those are jobs, too, even when nobody looks after them right now.
        guard open.filter({ $0.state == .accepted }).count < most else { return nil }
        return open.first { $0.state == .waiting }.map { .send($0.id) }
    }

    // MARK: What happened

    /// This has to be written down before the first byte leaves.
    public mutating func send(_ first: UUID, with others: [UUID] = [], images: [UUID: SaveFolder.Image] = [:]) {
        let all = Set(others).union([first])
        change(all) {
            $0.state = .sending
            $0.leader = all.count > 1 ? first : nil
            $0.image = images[$0.id]
        }
    }

    public mutating func accept(_ id: UUID, _ job: Job) {
        change(companions(of: id)) {
            $0.state = .accepted
            $0.job = job
        }
    }

    /// Back in line, as if it was never sent.
    public mutating func putBack(_ id: UUID, alone: Bool = false) {
        change(companions(of: id)) {
            $0.state = .waiting
            $0.job = nil
            $0.leader = nil
            $0.image = nil
            $0.trouble = nil
            if alone { $0.alone = true }
        }
    }

    public mutating func fail(_ id: UUID, because words: String? = nil) {
        change(companions(of: id)) {
            $0.state = .failed
            $0.trouble = words
        }
    }
    public mutating func lose(_ id: UUID) { change(companions(of: id)) { $0.state = .lost } }

    /// - Parameter game: what a decrypted save says about itself. It only counts when nothing else says it.
    public mutating func finish(_ id: UUID, output: String, owner: String?, game: String? = nil, at date: Date = Date()) {
        change([id]) {
            if $0.source == nil, $0.game == nil { $0.game = game }
            $0.state = .done
            $0.output = output
            $0.owner = owner
            $0.finished = date
            $0.leader = nil
            $0.image = nil
        }
    }

    // MARK: By hand

    /// Whether this can be sent once more: it went wrong, or nobody knows how it went.
    /// While it is being sent, `active` says so.
    public func canSendAgain(_ item: WorkItem, active: Bool) -> Bool { item.state == .failed || item.state == .lost || (item.state == .sending && !active) }

    /// A shared job that went wrong is not tried again as it was. One of the saves may be the reason.
    public mutating func sendAgain(_ id: UUID) {
        guard let item = self[id] else { return }
        let all = companions(of: id)
        putBack(id, alone: all.count > 1)
        // Perhaps GarlicSaves could not open the smaller archive, so this time it is a plain one.
        if item.operation == .encrypt, item.state == .failed { change(all) { $0.loose = true } }
    }

    /// Results stay until somebody deletes them, and so does everything other saves are made from.
    public func canRemove(_ item: WorkItem) -> Bool { companions(of: item).allSatisfy { !$0.isDone && made(from: [$0.id]).isEmpty } }

    /// - Returns: what is gone, so that its files can go too.
    @discardableResult
    public mutating func remove(_ ids: Set<UUID>) -> [WorkItem] {
        let gone = items.filter { ids.contains($0.id) }
        items.removeAll { ids.contains($0.id) }
        return gone
    }

    // MARK: Where saves come from

    /// Everything that was made from these saves, however many steps later.
    public func made(from ids: Set<UUID>) -> Set<UUID> {
        var found = ids, before = 0
        while found.count != before {
            before = found.count
            for item in items { if let source = item.source, found.contains(source) { found.insert(item.id) } }
        }
        return found.subtracting(ids)
    }

    /// The save it all began with.
    public func origin(of id: UUID) -> UUID {
        var id = id
        // It cannot go in circles, but a damaged file could say so.
        for _ in items { if let source = self[id]?.source { id = source } else { break } }
        return id
    }

    /// The game of a save: what was chosen for it, or else what the saves before it say.
    /// - Parameter original: the game of a save from the PS5.
    public func game(of id: UUID, original: (UUID) -> String?) -> String? {
        var next: UUID? = id
        for _ in 0...items.count {
            guard let id = next else { return nil }
            if let game = GameID.read(self[id]?.game) ?? GameID.read(original(id)) { return game }
            next = self[id]?.source
        }
        return nil
    }
}
