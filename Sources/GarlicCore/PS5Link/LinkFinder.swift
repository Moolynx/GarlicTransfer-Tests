import Foundation

/// A PS5 that answered on the home network.
public struct LinkConsole: Sendable, Equatable {
    public let address: UInt32
    public let name: String
    public let hostID: String
    public let firmware: String

    public init(address: UInt32, name: String, hostID: String, firmware: String) {
        self.address = address
        self.name = name
        self.hostID = hostID
        self.firmware = firmware
    }

    /// The version of the data transfer commands, from "13600007" as 0x130.
    func commandVersion() throws -> UInt16 {
        guard firmware.utf8.count == 8, UInt32(firmware, radix: 16) != nil, let version = UInt16(firmware.prefix(2) + "0", radix: 16) else {
            throw LinkError.unexpected("system version \(firmware)")
        }
        return version
    }
}

/// Finds PS5s and starts Data Transfer on them. Asks one address at a time and
/// never calls out to the whole network.
public struct LinkFinder: Sendable {
    public var port: UInt16 = LinkPorts().search
    private let stop = LinkStop()

    public init() {}

    static let search = Data("SRCH * HTTP/1.1\ndevice-discovery-protocol-version:00030000\n".utf8)
    static let launch = Data("LAUNCH4 * HTTP/1.1\ndevice-discovery-protocol-version:00030000\n".utf8)

    /// The "name:value" lines of an answer.
    static func fields(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            fields[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return fields
    }

    static func console(_ text: String, at address: UInt32) -> LinkConsole? {
        guard text.hasPrefix("HTTP/1.1") else { return nil }
        let fields = fields(text), name = fields["host-name"] ?? "PS5"
        guard fields["host-type"] == "PS5", let id = fields["host-id"], !id.isEmpty else { return nil }
        // Another GarlicTransfer in the house answers like a PS5, but is none.
        guard id != LinkSource.hostID, !name.lowercased().contains("garlictransfer") else { return nil }
        return LinkConsole(address: address, name: name, hostID: id, firmware: fields["system-version"] ?? "unknown")
    }

    /// Looks at one address, or through the whole home network.
    /// - Parameters:
    ///   - first: where the PS5 was last time. It is asked before everybody else.
    ///   - patience: how long to wait for late answers.
    public func find(only: UInt32? = nil, first: UInt32? = nil, patience: TimeInterval = 3) async throws -> [LinkConsole] {
        let routes = LinkNetwork.routes()
        guard !routes.isEmpty else { throw LinkError.unreachable("connect this \(Here.device) to the same Wi-Fi as your PS5") }
        return try await withTaskCancellationHandler {
            if let only {
                guard let route = routes.first(where: { $0.reaches(only) }) else {
                    throw LinkError.unreachable("\(LinkNetwork.text(only)) is not on this Wi-Fi network")
                }
                return try await stop.run { try ask([only], from: route, patience: patience) }
            }
            var found: [UInt32: LinkConsole] = [:]
            for route in routes {
                let targets = LinkNetwork.neighbours(of: route, first: first)
                for console in try await stop.run({ try ask(targets, from: route, patience: patience) }) { found[console.address] = console }
                if !found.isEmpty { break }
            }
            return found.values.sorted { $0.address < $1.address }
        } onCancel: { stop.stop() }
    }

    private func ask(_ targets: [UInt32], from route: LinkRoute, patience: TimeInterval) throws -> [LinkConsole] {
        let box = try LinkSocket.mailbox(on: route.local, port: 0, stop: stop)
        defer { box.close() }
        let asked = Set(targets)
        var found: [UInt32: LinkConsole] = [:], sent = 0
        func collect(_ seconds: TimeInterval) throws {
            let wait = LinkWait(seconds)
            while let answer = try box.message(wait) {
                guard asked.contains(answer.from), let console = Self.console(answer.text, at: answer.from) else { continue }
                found[answer.from] = console
                if targets.count == 1 { return }
            }
        }
        // Some routers drop messages when many come at once, so there is a short
        // rest every 16, and everybody who stayed silent is asked a second time.
        let rounds = targets.count == 1 ? max(1, Int(patience / 0.6)) : 2
        for round in 0..<rounds {
            for (index, target) in targets.enumerated() where found[target] == nil {
                if !box.post(Self.search, to: .v4(target), port: port) {
                    // The queue of this device is full. It empties quickly.
                    try collect(0.02)
                    if box.post(Self.search, to: .v4(target), port: port) { sent += 1 }
                } else { sent += 1 }
                if index % 16 == 15 { try collect(0.01) }
            }
            if sent == 0 { throw LinkError.unreachable("allow Local Network for this app in this \(Here.device)'s Settings") }
            try collect(targets.count == 1 ? 0.6 : round == 0 ? min(1, patience) : max(0, patience - 1))
            if !found.isEmpty { break }
        }
        return found.values.sorted { $0.address < $1.address }
    }

    /// Asks the PS5 to get ready, and learns whether it wants to talk over IPv6.
    func prepare(_ console: LinkConsole, from route: LinkRoute, stop: LinkStop) async throws -> LinkAddress? {
        try await stop.run {
            let box = try LinkSocket.mailbox(on: route.local, port: 0, stop: stop)
            defer { box.close() }
            for _ in 0..<2 {
                box.post(Self.launch, to: .v4(console.address), port: port)
                let wait = LinkWait(2.5)
                while let answer = try box.message(wait) {
                    guard answer.from == console.address, answer.text.hasPrefix("HTTP/1.1") else { continue }
                    let state = answer.text.split(separator: " ", maxSplits: 2).dropFirst().first
                    guard state == "200" || state == "620" else {
                        throw LinkError.declined("The PS5 did not open Data Transfer. Restart it and try again.")
                    }
                    guard let text = Self.fields(answer.text)["host-address"], let ip = Data(hexText: text),
                          LinkNetwork.isLinkLocal(ip), route.scope > 0 else { return nil }
                    return .v6(LinkNetwork.plain(ip), route.scope)
                }
            }
            // An older Data Transfer session may still be open. It answers on its ports.
            return nil
        }
    }
}
