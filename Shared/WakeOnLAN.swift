import Foundation
import Darwin

/// Sends the Wake-on-LAN "magic packet" (6 × 0xFF + 16 × MAC) over UDP.
/// Plain BSD sockets: tiny, instant, works the same in the app, widgets and controls.
enum WakeOnLAN {
    enum Failure: LocalizedError {
        case badMAC, resolve(String), send(String)
        var errorDescription: String? {
            switch self {
            case .badMAC: return "The MAC address isn't valid."
            case .resolve(let h): return "Couldn't find \(h)."
            case .send(let m): return m
            }
        }
    }

    static func packet(_ mac: [UInt8]) -> [UInt8] {
        [UInt8](repeating: 0xFF, count: 6) + (0..<16).flatMap { _ in mac }
    }

    /// Sends to the device's address (unicast / internet with port forwarding) and,
    /// for LAN devices, also to the local broadcast addresses. Three packets each.
    static func wake(_ d: Device) throws {
        guard let mac = d.macBytes else { throw Failure.badMAC }
        let payload = packet(mac)
        var targets: [in_addr] = []
        let host = d.address.trimmingCharacters(in: .whitespaces)
        if !host.isEmpty {
            guard let a = resolve(host) else { throw Failure.resolve(host) }
            targets.append(a)
        }
        let lan = host.isEmpty || isPrivate(targets.first)
        if lan {
            targets.append(contentsOf: subnetBroadcasts())
            targets.append(in_addr(s_addr: INADDR_BROADCAST))
        }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw Failure.send("Couldn't open a network socket.") }
        defer { close(fd) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

        var sent = 0
        var lastError: Int32 = 0
        for target in targets {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(UInt16(clamping: d.port)).bigEndian
            addr.sin_addr = target
            for _ in 0..<3 {
                let r = payload.withUnsafeBytes { buf in
                    withUnsafePointer(to: &addr) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            sendto(fd, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
                if r == payload.count { sent += 1 } else { lastError = errno }
            }
        }
        guard sent > 0 else {
            if lastError == EHOSTUNREACH || lastError == EPERM || lastError == EACCES {
                throw Failure.send("iOS blocked the packet. Allow Local Network for WakeLAN in Settings, or enter the computer's IP address.")
            }
            throw Failure.send(String(cString: strerror(lastError)))
        }
    }

    private static func resolve(_ host: String) -> in_addr? {
        var a = in_addr()
        if inet_pton(AF_INET, host, &a) == 1 { return a }
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_DGRAM, ai_protocol: 0,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return nil }
        defer { freeaddrinfo(res) }
        return first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
    }

    private static func isPrivate(_ a: in_addr?) -> Bool {
        guard let a else { return true }
        let ip = UInt32(bigEndian: a.s_addr)
        let b1 = ip >> 24, b2 = (ip >> 16) & 0xFF
        return b1 == 10 || (b1 == 172 && (16...31).contains(b2)) || (b1 == 192 && b2 == 168) || (b1 == 169 && b2 == 254)
    }

    /// Broadcast address of each active IPv4 interface (Wi-Fi, Ethernet), e.g. 192.168.1.255.
    private static func subnetBroadcasts() -> [in_addr] {
        var out: [in_addr] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return out }
        defer { freeifaddrs(list) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let i = p {
            defer { p = i.pointee.ifa_next }
            let flags = Int32(i.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, flags & IFF_BROADCAST != 0,
                  let a = i.pointee.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET),
                  let m = i.pointee.ifa_netmask else { continue }
            let ip = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            let mask = m.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            out.append(in_addr(s_addr: ip | ~mask))
        }
        return out
    }
}
