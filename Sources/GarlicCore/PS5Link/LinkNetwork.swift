import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The network this device and the PS5 share.
public struct LinkRoute: Sendable, Equatable {
    public let interface: String
    public let local: UInt32
    public let mask: UInt32
    /// This device's own address on the cable or Wi-Fi, for a PS5 that wants IPv6.
    public let linkLocal: Data?
    public let scope: UInt32
    /// The address the internet knows this device by, for a PS5 that does not get through to the other one.
    public let global: Data?

    public init(interface: String, local: UInt32, mask: UInt32, linkLocal: Data? = nil, scope: UInt32 = 0, global: Data? = nil) {
        self.interface = interface
        self.local = local
        self.mask = mask
        self.linkLocal = linkLocal
        self.scope = scope
        self.global = global
    }

    public func reaches(_ address: UInt32) -> Bool {
        address != local && address & mask == local & mask && LinkNetwork.isHome(address)
    }
}

public enum LinkNetwork {
    /// Wi-Fi first, then a network cable in the USB-C port.
    public static func routes() -> [LinkRoute] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(first) }
        var addresses: [(name: String, local: UInt32, mask: UInt32)] = [], six: [String: Data] = [:], global: [String: Data] = [:]
        var next: UnsafeMutablePointer<ifaddrs>? = first
        while let item = next?.pointee {
            next = item.ifa_next
            let name = String(cString: item.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("eth"), item.ifa_flags & UInt32(up) != 0, let address = item.ifa_addr else { continue }
            if address.pointee.sa_family == sa_family_t(AF_INET), let mask = item.ifa_netmask {
                let local = number(address)
                if isHome(local) { addresses.append((name, local, number(mask))) }
            } else if address.pointee.sa_family == sa_family_t(AF_INET6) {
                let bytes = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p -> Data in
                    var ip = p.pointee.sin6_addr
                    return plain(withUnsafeBytes(of: &ip) { Data($0) })
                }
                if isLinkLocal(bytes) { six[name] = six[name] ?? bytes } else if isGlobal(bytes) { global[name] = global[name] ?? bytes }
            }
        }
        return addresses.map { LinkRoute(interface: $0.name, local: $0.local, mask: $0.mask, linkLocal: six[$0.name], scope: UInt32(if_nametoindex($0.name)), global: global[$0.name]) }
            .sorted { ($0.interface == "en0" ? "" : $0.interface) < ($1.interface == "en0" ? "" : $1.interface) }
    }

    public static func route(to console: UInt32) throws -> LinkRoute {
        guard let route = routes().first(where: { $0.reaches(console) }) else {
            throw LinkError.unreachable("this \(Here.device) and the PS5 are not on the same network")
        }
        return route
    }

    #if canImport(Darwin)
    private static let up = IFF_UP
    #else
    private static let up = Int32(IFF_UP)
    #endif

    private static func number(_ address: UnsafeMutablePointer<sockaddr>) -> UInt32 {
        address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
    }

    /// Addresses that exist only at home: 10.x, 172.16 to 172.31, 192.168.x and 169.254.x.
    public static func isHome(_ ip: UInt32) -> Bool {
        ip >> 24 == 10 || ip >> 20 == 0xAC1 || ip >> 16 == 0xC0A8 || ip >> 16 == 0xA9FE
    }

    static func isLinkLocal(_ ip: Data) -> Bool {
        ip.count == 16 && ip[ip.startIndex] == 0xFE && ip[ip.startIndex + 1] & 0xC0 == 0x80
    }

    /// 2000 to 3FFF. Everything else only counts at home.
    static func isGlobal(_ ip: Data) -> Bool { ip.count == 16 && ip[ip.startIndex] & 0xE0 == 0x20 }

    /// Apple writes the interface number into these addresses. The PS5 does not know about that.
    static func plain(_ ip: Data) -> Data {
        guard isLinkLocal(ip) else { return ip }
        var bytes = ip
        bytes.place(Data(count: 2), at: 2)
        return bytes
    }

    public static func parse(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var ip: UInt32 = 0
        for part in parts {
            guard (1...3).contains(part.count), part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = UInt8(part) else { return nil }
            ip = ip << 8 | UInt32(value)
        }
        return ip
    }

    public static func text(_ ip: UInt32) -> String {
        "\(ip >> 24).\(ip >> 16 & 255).\(ip >> 8 & 255).\(ip & 255)"
    }

    /// An IPv4 address the way a PS5 writes it down.
    static func mapped(_ ip: UInt32) -> Data {
        Data(count: 10) + Data([0xFF, 0xFF]) + Data(little: ip.bigEndian)
    }

    /// Who to ask, nearest first: the PS5 from last time, then the 254 neighbours,
    /// then the rest of a larger home network.
    static func neighbours(of route: LinkRoute, first: UInt32?) -> [UInt32] {
        var seen = Set<UInt32>([route.local]), list: [UInt32] = []
        func add(_ ip: UInt32) {
            let host = ip & ~route.mask
            if route.reaches(ip), host != 0, host != ~route.mask, seen.insert(ip).inserted { list.append(ip) }
        }
        if let first { add(first) }
        for mask in [0xFFFFFF00, 0xFFFFFC00] as [UInt32] {
            let start = route.local & max(mask, route.mask), size = ~max(mask, route.mask)
            for offset in 0...size { add(start + offset) }
        }
        return list
    }
}
