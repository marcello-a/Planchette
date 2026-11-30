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
    /// Which scheme a local port speaks. Foundation on Linux cannot accept a
    /// self-signed certificate, so the probe is the other way round: a plaintext
    /// request answered with `HTTP/` is http, anything else (a TLS alert, a closed
    /// connection) on a listening port is https.
    static func probeScheme(port: Int, timeout: TimeInterval = 1.5) -> String {
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        guard fd >= 0 else { return "http" }
        defer { close(fd) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int(timeout.truncatingRemainder(dividingBy: 1) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        guard connected else { return "http" }
        let request = "HEAD / HTTP/1.0\r\nHost: localhost\r\n\r\n"
        _ = request.withCString { send(fd, $0, strlen($0), Int32(MSG_NOSIGNAL)) }
        var buffer = [UInt8](repeating: 0, count: 5)
        let got = recv(fd, &buffer, 5, 0)
        return got == 5 && String(decoding: buffer, as: UTF8.self) == "HTTP/" ? "http" : "https"
    }
}

extension AppAppearance {
    /// GTK's dark variant follows the choice; `.system` leaves it to the desktop.
    @MainActor func apply() {
        LinuxAppearance.apply(self)
    }
}
