import Foundation

/// The 88 bytes with which one PS5 asks another for a data transfer. Its first
/// 32 bytes stand for the PSN user. Whoever has them may ask in that user's name.
struct LinkApproval {
    static let size = 88
    static let userSize = 32

    let bytes: Data

    init(_ bytes: Data) throws {
        guard bytes.count == Self.size else { throw LinkError.unexpected("an approval of \(bytes.count) bytes") }
        self.bytes = Data(bytes)
    }

    /// A request in the name of a paired user.
    init(user: Data, console: LinkConsole, hardware: UInt32) throws {
        guard user.count == Self.userSize else { throw LinkError.declined("The saved pairing is damaged. Pair your PS5 again.") }
        guard let host = Data(hexText: console.hostID), host.count == 6, let firmware = UInt32(console.firmware, radix: 16) else {
            throw LinkError.unexpected("the identity of this PS5")
        }
        var bytes = Data(count: Self.size)
        bytes.place(user, at: 0)
        bytes.place(host, at: 32)
        // The PS5 waits this many seconds for somebody to agree.
        bytes.place(Data(little: UInt32(300)), at: 40)
        bytes.place(Data(little: hardware), at: 44)
        // PS5s send another product code from system version 14.22 on.
        bytes.place(Data(little: UInt32(firmware >= 0x1422_0000 ? 0x284 : 0x282)), at: 48)
        bytes.place(Data(little: UInt32(1)), at: 52)
        bytes.place(Data("np".utf8), at: 56)
        bytes.place(Data(little: firmware), at: 76)
        bytes.place(Data(little: UInt32(1)), at: 80)
        bytes.place(Data(little: firmware), at: 84)
        self.bytes = bytes
    }

    var user: Data { bytes.slice(0, Self.userSize) }
    var hostID: String { bytes.slice(32, 6).hexText }
    var hardware: UInt32 { bytes.number(at: 44) ?? 0 }
    /// The newer models say here that they want to fetch over IPv6.
    var asksForSix: Bool { bytes.slice(52, 4) == Data([1, 0, 0, 0]) }

    /// How this device introduces itself in return, as the PS5 to fetch from.
    /// - Parameter six: given when this PS5 fetches over IPv6. It reads that from other places.
    func introduction(local: UInt32, six: Data?) -> Data {
        var card = Data(count: 72)
        card.place(Data(hexText: LinkSource.hostID)!, at: 0)
        card[6] = 1
        card.place(bytes.slice(44, 8), at: 8)
        card.place(Data(little: UInt16(1)), at: 18)
        card.place(bytes.slice(56, 17), at: 20)
        card.place(bytes.slice(76, 4), at: 32)
        if let six {
            card.place(bytes.slice(76, 4), at: 40)
            card.place(Data(little: UInt32(1)), at: 48)
            card.place(bytes.slice(84, 4), at: 52)
            card.place(six, at: 56)
        } else {
            card.place(Data(little: UInt16(1)), at: 16)
            card.place(Data(little: UInt32(1)), at: 40)
            card.place(bytes.slice(84, 4), at: 44)
            card.place(LinkNetwork.mapped(local), at: 48)
        }
        return card
    }
}

/// How this device answers when a PS5 looks for another one.
enum LinkAnswer {
    static func answer(to message: String, name: String, firmware: String, local: UInt32, commandPort: UInt16) -> Data? {
        let shared = "HTTP/1.1 200 Ok\nhost-id:\(LinkSource.hostID)\nhost-request-port:\(commandPort)\ndevice-discovery-protocol-version:00030010\n"
        switch message.prefix(while: { $0 != " " }) {
        case "SRCH":
            return Data((shared + "host-type:PS5\nhost-name:\(name)\nsystem-version:\(firmware.uppercased())\n").utf8)
        case "LAUNCH4":
            return Data((shared + "host-network:0\nhost-address:\(LinkNetwork.mapped(local).hexText)\n").utf8)
        default:
            return nil
        }
    }
}

/// Pairs once with a PS5: it picks this device in its Data Transfer menu, and the
/// app keeps the user's approval for later. Nothing is transferred.
public struct LinkPairing: Sendable {
    public static let name = "GarlicTransfer Pairing"
    /// Time to find the menu on the PS5, and again for the keys to arrive.
    public var patience: TimeInterval = 600
    public var ports = LinkPorts()

    public init() {}

    public func pair(with console: LinkConsole, from route: LinkRoute, keys: @escaping LinkKeySource, news: @escaping LinkReporter) async throws -> Data {
        let porch = LinkPorch(console: console, route: route, name: Self.name, ports: ports, data: false)
        return try await withTaskCancellationHandler {
            do {
                try porch.open()
                guard let door = porch.commandDoor else { throw CancellationError() }
                news(.step("On your PS5, open Settings, System, System Software, Data Transfer. Then choose \(Self.name)."))
                porch.attend({ what, _ in if what == .seen { news(.step("Your PS5 sees this \(Here.device). Choose \(Self.name) there.")) } }, detail: { news(.detail($0)) })
                let user = try await wait(at: door, on: porch, for: console, keys: keys, news: news)
                await porch.shut()
                return user
            } catch {
                await porch.shut()
                throw error
            }
        } onCancel: { porch.stop.stop() }
    }

    private func wait(at door: LinkSocket, on porch: LinkPorch, for console: LinkConsole, keys: @escaping LinkKeySource, news: @escaping LinkReporter) async throws -> Data {
        let wait = LinkWait(patience)
        while true {
            guard let (socket, from) = try await porch.stop.run({ try LinkSocket.accept([door], wait) }) else {
                throw LinkError.timedOut("Your PS5 did not ask for a data transfer. Check its Data Transfer screen, and that this \(Here.device) may use the Local Network.")
            }
            defer { socket.close() }
            guard from == .v4(console.address) else { continue }
            return try await approval(over: socket, console: console, stop: porch.stop, keys: keys, news: news)
        }
    }

    /// The PS5 sends its whole request at once and hangs up after about a minute.
    /// So the request is taken first, still encrypted, and the keys may take their time.
    /// This idea is from GarlicTransfer pull request 113 by Rival99900.
    private func approval(over socket: LinkSocket, console: LinkConsole, stop: LinkStop, keys: LinkKeySource, news: LinkReporter) async throws -> Data {
        let mine = LinkChannel.greeting()
        let (theirs, letters) = try await stop.run { () -> (Data, [(header: Data, rest: Data)]) in
            var wait = LinkWait(60)
            try socket.write(mine, &wait)
            let theirs = try socket.read(64, &wait)
            var letters: [(header: Data, rest: Data)] = []
            for _ in 0..<3 {
                let header = try socket.read(LinkCipher.headerSize, &wait)
                guard let size = header.number(at: 16, as: UInt64.self), size <= 4096 else { throw LinkError.unexpected("the pairing request") }
                letters.append((header, try socket.read(Int(size) + LinkCipher.tagSize, &wait)))
            }
            return (theirs, letters)
        }
        news(.step("Your PS5 asked to pair. Waiting for GarlicSaves. It is fine if the PS5 shows an error in the meantime."))
        let made = try await keys(Data(theirs.prefix(16)), Data(mine.prefix(16)))
        var cipher = LinkCipher(key: made.callerKey, prefix: made.callerNonce), opened: [Data] = []
        for letter in letters {
            _ = try cipher.size(of: letter.header)
            opened.append(try cipher.open(box: cipher.nonce + letter.rest, header: letter.header))
        }
        let header = try LinkHeader(opened[1])
        guard opened[0].isEmpty, header.command == LinkCommand.approve, header.bodySize == UInt64(LinkApproval.size) else {
            throw LinkError.unexpected("something other than a pairing request")
        }
        let approval = try LinkApproval(opened[2])
        guard approval.hostID == console.hostID.lowercased() else {
            throw LinkError.declined("Another PS5 answered. Choose the right one and pair again.")
        }
        return approval.user
    }
}
