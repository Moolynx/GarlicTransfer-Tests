import Foundation

/// How a PS5 finds this device. It calls out to the whole network when it looks for another
/// PS5, and this device answers the one it works with, as often as it asks. It never speaks
/// up by itself: a PS5 that is told twice shows two entries for the same device.
public final class LinkPorch: @unchecked Sendable {
    /// The PS5 heard of this device, or it chose it on its screen.
    public enum News: Sendable, Equatable { case seen, chosen }

    let console: LinkConsole
    let route: LinkRoute
    let ports: LinkPorts
    private let name: String
    private let wantsData: Bool

    /// Whoever uses the porch stops everything on it with this.
    let stop = LinkStop()
    private let lock = NSLock()
    private var box: LinkSocket?
    private var doors: (command: LinkSocket, data: LinkSocket?)?
    private var serving: Task<Void, Never>?

    // What is known so far.
    private var opened: TimeInterval = 0
    private var questions = 0
    private var told: [News] = []
    private var listener: (@Sendable (News, String) -> Void)?
    private var detail: (@Sendable (String) -> Void)?

    /// - Parameter data: also opens the door the saves go through.
    public init(console: LinkConsole, route: LinkRoute, name: String, ports: LinkPorts = LinkPorts(), data: Bool = true) {
        self.console = console
        self.route = route
        self.name = name
        self.ports = ports
        wantsData = data
    }

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }

    // MARK: Opening and closing

    /// Opens the doors. A PS5 that comes too early waits in front of them.
    public func open() throws {
        guard locked({ self.box == nil }) else { return }
        try stop.check()
        let box = try LinkSocket.mailbox(on: 0, port: ports.search, stop: stop)
        do {
            let command = try LinkSocket.listener(on: .v4(route.local), port: ports.command, stop: stop)
            do {
                let data = wantsData ? try LinkSocket.listener(on: .v4(route.local), port: ports.data, stop: stop) : nil
                locked {
                    self.box = box
                    doors = (command, data)
                    opened = LinkWait.now
                }
            } catch {
                command.close()
                throw error
            }
        } catch {
            box.close()
            throw error
        }
        let task = Task { [self] in _ = try? await answer(box) }
        locked { serving = task }
    }

    /// Closes everything. When this returns, the ports are free again.
    public func shut() async {
        stop.stop()
        let task = locked { serving }
        task?.cancel()
        // Nobody may read from a door while it is closed. This takes a moment at most.
        await task?.value
        locked {
            doors?.command.close()
            doors?.data?.close()
            box?.close()
        }
    }

    /// Lets everything on it stop, for places that cannot wait.
    public func close() { Task { await shut() } }

    var commandDoor: LinkSocket? { locked { doors?.command } }
    var dataDoor: LinkSocket? { locked { doors?.data } }

    // MARK: What is known

    /// Seconds since the doors were opened.
    var age: TimeInterval { locked { LinkWait.now - opened } }

    /// Hears of everything from now on, and once more of what happened before.
    /// - Parameter detail: for the log.
    public func attend(_ listener: (@Sendable (News, String) -> Void)?, detail: (@Sendable (String) -> Void)? = nil) {
        let before = locked { () -> [News] in
            self.listener = listener
            self.detail = detail
            return told
        }
        for news in before { listener?(news, "before") }
    }

    private func heard(_ question: String, port: UInt16) {
        let news: News = question == "SRCH" ? .seen : .chosen
        let (first, count, age, listener, detail) = locked { () -> (Bool, Int, TimeInterval, (@Sendable (News, String) -> Void)?, (@Sendable (String) -> Void)?) in
            questions += 1
            let first = !told.contains(news)
            if first { told.append(news) }
            return (first, questions, LinkWait.now - opened, self.listener, self.detail)
        }
        let when = String(format: "%.1f", age)
        // Enough to see how often a PS5 looks around, without filling the log.
        if count <= 12 { detail?("Your PS5 asked after \(when) s: \(question) from port \(port).") }
        if first { listener?(news, when) }
    }

    // MARK: Answering

    private func answer(_ box: LinkSocket) async throws {
        while true {
            try await stop.run { [self] in
                guard let question = try box.message(LinkWait(1)), question.from == console.address,
                      let answer = LinkAnswer.answer(to: question.text, name: name, firmware: console.firmware, local: route.local, commandPort: ports.command) else { return }
                box.post(answer, to: .v4(question.from), port: question.port)
                heard(String(question.text.prefix { $0 != " " }), port: question.port)
            }
            try Task.checkCancellation()
        }
    }
}
