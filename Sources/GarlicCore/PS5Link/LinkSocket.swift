import Foundation
import CZlib
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

func linkCRC(_ block: Data) -> UInt {
    block.withUnsafeBytes { bytes in
        guard let start = bytes.bindMemory(to: UInt8.self).baseAddress else { return 0 }
        return UInt(crc32(0, start, uInt(bytes.count)))
    }
}

/// Tells everything that belongs to one transfer to stop. Waiting code looks at
/// it several times a second.
public final class LinkStop: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    public init() {}

    public func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    public func check() throws {
        lock.lock()
        let now = stopped
        lock.unlock()
        if now { throw CancellationError() }
    }

    /// Runs waiting work on a thread of its own, away from the ones Swift shares out.
    func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try check()
        return try await withCheckedThrowingContinuation { done in
            Self.threads.async { done.resume(with: Result(catching: work)) }
        }
    }

    private static let threads = DispatchQueue(label: "ps5.link", qos: .userInitiated, attributes: .concurrent)
}

/// How long to wait: until a moment at most, and optionally only while something still moves.
struct LinkWait {
    private let end: TimeInterval
    private let quiet: TimeInterval?
    private(set) var limit: TimeInterval

    static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(_ seconds: TimeInterval, quiet: TimeInterval? = nil) {
        end = Self.now + seconds
        self.quiet = quiet
        limit = end
        moved()
    }

    mutating func moved() {
        if let quiet { limit = min(end, Self.now + quiet) }
    }

    var over: Bool { Self.now >= limit }
    /// For the next look, so that a stop is noticed quickly.
    var slice: Int32 { Int32(max(0, min(200, (limit - Self.now) * 1000)).rounded(.up)) }
}

/// Where to reach the PS5.
public enum LinkAddress: Sendable, Equatable, CustomStringConvertible {
    case v4(UInt32)
    /// The 16 bytes of an address on this very network, and the number of the interface it is on.
    case v6(Data, UInt32)

    public var description: String {
        switch self {
        case .v4: return "IPv4"
        case .v6: return "IPv6"
        }
    }
}

/// A connection, a listener or a mailbox. Never waits longer than it is told to.
final class LinkSocket: @unchecked Sendable {
    private let handle: Int32
    private let stop: LinkStop
    private let lock = NSLock()
    private var closed = false

    private init(_ handle: Int32, stop: LinkStop) throws {
        self.handle = handle
        self.stop = stop
        let flags = fcntl(handle, F_GETFL, 0)
        guard flags >= 0, fcntl(handle, F_SETFL, flags | O_NONBLOCK) == 0 else {
            close()
            throw Self.problem("prepare a connection")
        }
        #if canImport(Darwin)
        option(SOL_SOCKET, SO_NOSIGPIPE)
        #endif
    }

    deinit { close() }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        systemClose(handle)
    }

    private func option(_ level: Int32, _ name: Int32) {
        var on: Int32 = 1
        _ = setsockopt(handle, level, name, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func problem(_ what: String, _ code: Int32 = errno) -> LinkError {
        .broken("could not \(what) (\(String(cString: strerror(code))))")
    }

    private static func open(_ family: Int32, datagram: Bool, stop: LinkStop) throws -> LinkSocket {
        #if canImport(Darwin)
        let kind = datagram ? SOCK_DGRAM : SOCK_STREAM
        #else
        let kind = Int32(datagram ? SOCK_DGRAM.rawValue : SOCK_STREAM.rawValue)
        #endif
        let handle = socket(family, kind, 0)
        guard handle >= 0 else { throw problem("open a connection") }
        return try LinkSocket(handle, stop: stop)
    }

    // MARK: Addresses

    private static func with<T>(_ address: LinkAddress, _ port: UInt16, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        switch address {
        case .v4(let ip):
            var a = sockaddr_in()
            #if canImport(Darwin)
            a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            #endif
            a.sin_family = sa_family_t(AF_INET)
            a.sin_port = port.bigEndian
            a.sin_addr = in_addr(s_addr: ip.bigEndian)
            return withUnsafePointer(to: &a) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
        case .v6(let ip, let scope):
            var a = sockaddr_in6()
            #if canImport(Darwin)
            a.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            #endif
            a.sin6_family = sa_family_t(AF_INET6)
            a.sin6_port = port.bigEndian
            a.sin6_scope_id = scope
            withUnsafeMutableBytes(of: &a.sin6_addr) { _ = ip.copyBytes(to: $0) }
            return withUnsafePointer(to: &a) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }
        }
    }

    private static func address(_ storage: inout sockaddr_storage) -> LinkAddress? {
        let family = storage.ss_family
        return withUnsafePointer(to: &storage) { p in
            if family == sa_family_t(AF_INET) {
                return p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { .v4(UInt32(bigEndian: $0.pointee.sin_addr.s_addr)) }
            }
            if family == sa_family_t(AF_INET6) {
                return p.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { a in
                    var bytes = a.pointee.sin6_addr
                    return .v6(LinkNetwork.plain(withUnsafeBytes(of: &bytes) { Data($0) }), a.pointee.sin6_scope_id)
                }
            }
            return nil
        }
    }

    /// The port the system gave a listener, for tests.
    var port: UInt16 {
        var storage = sockaddr_storage(), size = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let result = withUnsafeMutablePointer(to: &storage) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(handle, $0, &size) }
        }
        guard result == 0 else { return 0 }
        return withUnsafePointer(to: &storage) { p in
            p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin_port) }
        }
    }

    // MARK: Opening

    static func connect(to address: LinkAddress, port: UInt16, from local: UInt32?, within seconds: TimeInterval, stop: LinkStop) throws -> LinkSocket {
        var family = AF_INET
        if case .v6 = address { family = AF_INET6 }
        let socket = try open(family, datagram: false, stop: stop)
        // Commands are small and answered one by one, so they must not wait for company.
        socket.option(Int32(IPPROTO_TCP), TCP_NODELAY)
        if case .v4 = address, let local { try socket.bind(.v4(local), 0) }
        let result = with(address, port) { systemConnect(socket.handle, $0, $1) }
        if result == 0 { return socket }
        let code = errno
        if code == ECONNREFUSED { throw LinkError.refused }
        guard code == EINPROGRESS else { throw LinkError.unreachable(String(cString: strerror(code))) }
        let wait = LinkWait(seconds)
        do {
            try socket.until(POLLOUT, wait)
        } catch LinkError.timedOut {
            throw LinkError.unreachable("no answer on port \(port)")
        } catch LinkError.broken {
            // The reason is in the socket, see below.
        }
        var reason: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(socket.handle, SOL_SOCKET, SO_ERROR, &reason, &size) == 0 else { throw problem("connect") }
        if reason == ECONNREFUSED { throw LinkError.refused }
        guard reason == 0 else { throw LinkError.unreachable(String(cString: strerror(reason))) }
        return socket
    }

    static func listener(on address: LinkAddress, port: UInt16, stop: LinkStop) throws -> LinkSocket {
        var family = AF_INET
        if case .v6 = address { family = AF_INET6 }
        let socket = try open(family, datagram: false, stop: stop)
        socket.option(SOL_SOCKET, SO_REUSEADDR)
        if family == AF_INET6 { socket.option(Int32(IPPROTO_IPV6), IPV6_V6ONLY) }
        try socket.bind(address, port)
        guard listen(socket.handle, 2) == 0 else { throw problem("listen on port \(port)") }
        return socket
    }

    static func mailbox(on local: UInt32, port: UInt16, stop: LinkStop) throws -> LinkSocket {
        let socket = try open(AF_INET, datagram: true, stop: stop)
        if port != 0 { socket.option(SOL_SOCKET, SO_REUSEADDR) }
        try socket.bind(.v4(local), port)
        return socket
    }

    private func bind(_ address: LinkAddress, _ port: UInt16) throws {
        let result = Self.with(address, port) { systemBind(handle, $0, $1) }
        guard result == 0 else { throw Self.problem(port == 0 ? "use this network" : "use port \(port)") }
    }

    /// The next connection to any of these listeners, and who it is from.
    static func accept(_ listeners: [LinkSocket], _ wait: LinkWait) throws -> (LinkSocket, LinkAddress)? {
        guard let stop = listeners.first?.stop else { return nil }
        while !wait.over {
            try stop.check()
            var polls = listeners.map { pollfd(fd: $0.handle, events: Int16(POLLIN), revents: 0) }
            let count = poll(&polls, nfds_t(polls.count), wait.slice)
            if count < 0, errno != EINTR { throw problem("wait for the PS5") }
            for item in polls where item.revents & Int16(POLLIN) != 0 {
                var storage = sockaddr_storage(), size = socklen_t(MemoryLayout<sockaddr_storage>.size)
                let handle = withUnsafeMutablePointer(to: &storage) { p in
                    p.withMemoryRebound(to: sockaddr.self, capacity: 1) { systemAccept(item.fd, $0, &size) }
                }
                guard handle >= 0 else { continue }
                let socket = try LinkSocket(handle, stop: stop)
                socket.option(Int32(IPPROTO_TCP), TCP_NODELAY)
                guard let from = address(&storage) else { continue }
                return (socket, from)
            }
        }
        return nil
    }

    // MARK: Moving bytes

    private func until(_ what: Int32, _ wait: LinkWait) throws {
        while !wait.over {
            try stop.check()
            var item = pollfd(fd: handle, events: Int16(what), revents: 0)
            let count = poll(&item, 1, wait.slice)
            if count < 0, errno != EINTR { throw Self.problem("wait for the PS5") }
            guard count > 0 else { continue }
            if item.revents & Int16(what) != 0 { return }
            // A reader has to look for itself whether this is an end or an error.
            if what == POLLIN, item.revents & Int16(POLLHUP) != 0 { return }
            throw LinkError.broken("the PS5 hung up")
        }
        throw LinkError.timedOut("The PS5 did not answer in time.")
    }

    /// Fills the bytes behind `start` in `buffer`.
    func fill(_ buffer: inout Data, from start: Int, count: Int, _ wait: inout LinkWait) throws {
        var done = 0
        while done < count {
            let read = buffer.withUnsafeMutableBytes { recv(handle, $0.baseAddress! + start + done, count - done, 0) }
            if read > 0 {
                done += read
                wait.moved()
                continue
            }
            if read == 0 { throw done == 0 ? LinkError.ended : LinkError.broken("\(done) of \(count) bytes arrived") }
            let code = errno
            switch code {
            case EINTR: continue
            case EAGAIN, EWOULDBLOCK: try until(POLLIN, wait)
            default: throw LinkError.broken(String(cString: strerror(code)))
            }
        }
    }

    func read(_ count: Int, _ wait: inout LinkWait) throws -> Data {
        var buffer = Data(count: count)
        try fill(&buffer, from: 0, count: count, &wait)
        return buffer
    }

    func write(_ bytes: Data, _ wait: inout LinkWait) throws {
        var done = 0
        while done < bytes.count {
            #if canImport(Darwin)
            let flags: Int32 = 0
            #else
            let flags = Int32(MSG_NOSIGNAL)
            #endif
            let sent = bytes.withUnsafeBytes { send(handle, $0.baseAddress! + done, bytes.count - done, flags) }
            if sent > 0 {
                done += sent
                wait.moved()
                continue
            }
            let code = errno
            switch code {
            case EINTR: continue
            case EAGAIN, EWOULDBLOCK: try until(POLLOUT, wait)
            default: throw LinkError.broken(String(cString: strerror(code)))
            }
        }
    }

    /// Looks whether the other side has hung up, without taking anything it sent.
    var hungUp: Bool {
        var byte: UInt8 = 0
        #if canImport(Darwin)
        let flags = MSG_PEEK | MSG_DONTWAIT
        #else
        let flags = Int32(MSG_PEEK | MSG_DONTWAIT)
        #endif
        let count = recv(handle, &byte, 1, flags)
        if count == 0 { return true }
        return count < 0 && [ECONNRESET, ENOTCONN, ECONNABORTED].contains(errno)
    }

    // MARK: Messages

    @discardableResult
    func post(_ message: Data, to address: LinkAddress, port: UInt16) -> Bool {
        let sent = message.withUnsafeBytes { bytes in
            Self.with(address, port) { sendto(handle, bytes.baseAddress, bytes.count, 0, $0, $1) }
        }
        return sent == message.count
    }

    /// The next message, or nil when none came in time.
    func message(_ wait: LinkWait) throws -> (text: String, from: UInt32, port: UInt16)? {
        while !wait.over {
            var buffer = [UInt8](repeating: 0, count: 4096)
            var sender = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(handle, &buffer, buffer.count, 0, $0, &size) }
            }
            if count > 0 {
                return (String(decoding: buffer.prefix(count), as: UTF8.self), UInt32(bigEndian: sender.sin_addr.s_addr), UInt16(bigEndian: sender.sin_port))
            }
            try stop.check()
            var item = pollfd(fd: handle, events: Int16(POLLIN), revents: 0)
            _ = poll(&item, 1, wait.slice)
        }
        return nil
    }
}

// The socket class has members with these names, so the system's own need a second one.
private func systemClose(_ handle: Int32) { _ = close(handle) }
private func systemBind(_ handle: Int32, _ address: UnsafePointer<sockaddr>, _ size: socklen_t) -> Int32 { bind(handle, address, size) }
private func systemConnect(_ handle: Int32, _ address: UnsafePointer<sockaddr>, _ size: socklen_t) -> Int32 { connect(handle, address, size) }
private func systemAccept(_ handle: Int32, _ address: UnsafeMutablePointer<sockaddr>, _ size: UnsafeMutablePointer<socklen_t>) -> Int32 { accept(handle, address, size) }
