import Darwin
import Foundation

enum PublicPageNetwork {
    static func publicAddress(_ address: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 {
            let n = UInt32(bigEndian: v4.s_addr), a = n >> 24, b = (n >> 16) & 255, c = (n >> 8) & 255
            if a == 198 && [18, 19].contains(b) { return usesSystemTunnel(v4) }
            return a != 0 && a != 10 && a != 127 && a < 224 &&
                !(a == 100 && (64...127).contains(b)) && !(a == 169 && b == 254) &&
                !(a == 172 && (16...31).contains(b)) && !(a == 192 && (b == 168 || (b == 0 && [0, 2].contains(c)) || (b == 88 && c == 99))) &&
                !(a == 198 && b == 51 && c == 100) && !(a == 203 && b == 0 && c == 113)
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, address, &v6) == 1 else { return false }
        return withUnsafeBytes(of: &v6) { bytes in
            // Global unicast only. Exclude transition mechanisms that can embed a private IPv4 destination.
            bytes[0] & 0xe0 == 0x20 && !(bytes[0] == 0x20 && bytes[1] == 2) &&
                !(bytes[0] == 0x20 && bytes[1] == 1 && bytes[2] == 0)
        }
    }

    // A macOS transparent proxy can map public DNS names into RFC 2544 space on its utun interface.
    // Discover the selected local interface without sending a packet; refuse ordinary LAN routes.
    private static func usesSystemTunnel(_ address: in_addr) -> Bool {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var endpoint = sockaddr_in()
        endpoint.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        endpoint.sin_family = sa_family_t(AF_INET)
        endpoint.sin_addr = address
        endpoint.sin_port = UInt16(443).bigEndian
        var length = socklen_t(endpoint.sin_len)
        let routed = withUnsafeMutablePointer(to: &endpoint) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard routed, getifaddrs(&interfaces) == 0, let first = interfaces else { return false }
        defer { freeifaddrs(first) }
        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let node = current {
            if let addr = node.pointee.ifa_addr, addr.pointee.sa_family == AF_INET,
               String(cString: node.pointee.ifa_name).hasPrefix("utun"),
               UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr.s_addr == endpoint.sin_addr.s_addr {
                return true
            }
            current = node.pointee.ifa_next
        }
        return false
    }

    static func publicHost(_ host: String) -> Bool {
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", nil, &result) == 0, let first = result else { return false }
        defer { freeaddrinfo(first) }
        var current: UnsafeMutablePointer<addrinfo>? = first
        while let entry = current {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0, publicAddress(String(cString: buffer)) else { return false }
            current = entry.pointee.ai_next
        }
        return true
    }
}

// Verify the actual peer as well as DNS before forwarding downloaded text to the model.
final class PublicPagePeer: RejectRedirects, @unchecked Sendable {
    private let lock = NSLock()
    private var verified = false
    var isVerified: Bool { lock.withLock { verified } }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let transactions = metrics.transactionMetrics
        let ok = !transactions.isEmpty && transactions.allSatisfy {
            !$0.isProxyConnection && $0.remoteAddress.map(PublicPageNetwork.publicAddress) == true
        }
        lock.withLock { verified = ok }
    }
}
