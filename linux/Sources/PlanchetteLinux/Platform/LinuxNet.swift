import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// `struct ucred` (`SO_PEERCRED`), which Glibc's Swift module leaves out
/// without `_GNU_SOURCE`. The layout is the kernel's: pid, uid, gid.
private struct PeerCredentials {
    var pid: Int32 = 0
    var uid: UInt32 = 0
    var gid: UInt32 = 0
}

enum LinuxSocket {
    /// The uid of the process at the other end of a unix socket.
    static func peerUID(_ fd: Int32) -> uid_t? {
        var credentials = PeerCredentials()
        var size = socklen_t(MemoryLayout<PeerCredentials>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &credentials, &size) == 0 else { return nil }
        return credentials.uid
    }
}

enum LinuxNet {
    /// Which scheme a local port speaks, decided as macOS decides it: by whether the
    /// port answers a TLS handshake. Foundation on Linux cannot accept a self-signed
    /// certificate, so the probe sends a TLS ClientHello itself and reads one byte: a
    /// TLS record (handshake 0x16 or alert 0x15) is https; an HTTP answer to the
    /// garbage ("HTTP/1.1 400"), a close or silence is http. Nothing is parsed past
    /// that byte, so a server that is slow to render a page cannot turn http into https.
    /// `localhost` can be IPv6 only (Node 17+ binds `::1`), so both loopbacks are tried.
    static func probeScheme(port: Int, timeout: TimeInterval = 1.5) -> String {
        for family in [AF_INET, AF_INET6] {
            switch firstByte(port: port, family: family, timeout: timeout) {
            case .some(0x16), .some(0x15): return "https"
            case .some: return "http"
            case nil: continue
            }
        }
        return "http"
    }

    /// A minimal TLS 1.2 ClientHello: version, 32 random bytes, no session, two
    /// ECDHE/RSA suites, null compression, no extensions. Enough for any TLS server to
    /// answer with a ServerHello or an alert.
    static let clientHello: [UInt8] = {
        var body: [UInt8] = [0x03, 0x03]
        body += (0..<32).map { _ in UInt8.random(in: 0...255) }
        body += [0x00, 0x00, 0x04, 0xc0, 0x2f, 0x00, 0x9c, 0x01, 0x00]
        let handshake: [UInt8] = [0x01, 0x00, 0x00, UInt8(body.count)] + body
        return [0x16, 0x03, 0x01, 0x00, UInt8(handshake.count)] + handshake
    }()

    /// The first byte the port answers the ClientHello with; 0 for a close or silence
    /// after a connect (an answer, but not TLS); nil when the connect failed.
    private static func firstByte(port: Int, family: Int32, timeout: TimeInterval) -> UInt8? {
        let fd = socket(family, Int32(SOCK_STREAM.rawValue), 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int(timeout.truncatingRemainder(dividingBy: 1) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let connected: Bool
        if family == AF_INET {
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = in_port_t(UInt16(port).bigEndian)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
        } else {
            var address = sockaddr_in6()
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = in_port_t(UInt16(port).bigEndian)
            address.sin6_addr = in6addr_loopback
            connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) == 0
                }
            }
        }
        guard connected else { return nil }
        let hello = clientHello
        _ = hello.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, Int32(MSG_NOSIGNAL)) }
        var byte: UInt8 = 0
        return recv(fd, &byte, 1, 0) == 1 ? byte : 0
    }
}

extension AppAppearance {
    /// GTK's dark variant follows the choice; `.system` leaves it to the desktop.
    @MainActor func apply() {
        LinuxAppearance.apply(self)
    }
}
