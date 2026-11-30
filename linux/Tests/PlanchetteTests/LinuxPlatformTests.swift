@testable import Planchette
import Foundation
import XCTest

/// The Linux stand-ins (linux/Sources/PlanchetteLinux/Platform): what the shared code
/// relies on them to do the way the Apple frameworks do.
final class LinuxPlatformTests: XCTestCase {
    // MARK: SHA-256 (FIPS 180-4 test vectors)

    private func hex(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func testSHA256KnownVectors() {
        XCTAssertEqual(hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
                       "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(hex(String(repeating: "a", count: 1_000)),
                       "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }

    // MARK: @Published

    private final class Model: ObservableObject {
        @Published var count = 0
    }

    func testPublishedWriteNotifiesTheOwner() {
        let model = Model()
        var calls = 0
        model.objectWillChange.sink { calls += 1 }
        model.count = 1
        model.count = 2
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(model.count, 2)
    }

    // MARK: /proc

    func testProcFSReadsThisProcess() {
        let me = getpid()
        XCTAssertTrue(ProcFS.allPIDs().contains(me))
        XCTAssertEqual(ProcFS.uid(of: me), geteuid())
        XCTAssertEqual(ProcFS.workingDirectory(of: me), FileManager.default.currentDirectoryPath)
        XCTAssertNotNil(ProcFS.executablePath(of: me))
        XCTAssertFalse(ProcFS.executablePath(of: me)!.hasSuffix(" (deleted)"))
        XCTAssertNotNil(ProcFS.arguments(of: me)?.argv.first)
    }

    func testChildPIDsFindsAChild() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["5"]
        try child.run()
        defer { child.terminate() }
        XCTAssertTrue(ProcFS.childPIDs(of: getpid())?.contains(child.processIdentifier) ?? false)
    }

    func testListeningTCPFindsOurOwnListener() throws {
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) } }
        XCTAssertEqual(listen(fd, 1), 0)
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) } }
        let port = Int(UInt16(bigEndian: address.sin_port))
        let mine = ProcFS.listeningTCP()?.filter { $0.pid == Int(getpid()) }.map(\.port) ?? []
        XCTAssertTrue(mine.contains(port), "\(port) not in \(mine)")
    }

    // MARK: Scheme probe (by the TLS handshake, both loopbacks)

    private func freePort() -> Int { Int.random(in: 20_000...40_000) }

    private func serve(_ script: String, port: Int) throws -> Process {
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-c", script, String(port)]
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        try server.run()
        for _ in 0..<50 where ProcFS.listeningTCP()?.contains(where: { $0.port == port }) != true {
            usleep(100_000)
        }
        return server
    }

    func testProbeSchemeTellsHTTPFromHTTPS() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3"),
              FileManager.default.isExecutableFile(atPath: "/usr/bin/openssl")
        else { throw XCTSkip("needs python3 and openssl") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cert = dir.appendingPathComponent("c.pem").path, key = dir.appendingPathComponent("k.pem").path
        let openssl = try Process.run(URL(fileURLWithPath: "/usr/bin/openssl"),
                                      arguments: ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=localhost",
                                                  "-days", "1", "-keyout", key, "-out", cert])
        openssl.waitUntilExit()

        // A plain HTTP server that is slow to answer (a dev server compiling its first page).
        let slowHTTP = """
        import http.server, sys, time
        class H(http.server.BaseHTTPRequestHandler):
            def do_HEAD(self): time.sleep(3); self.send_response(200); self.end_headers()
            do_GET = do_HEAD
        http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
        """
        // An HTTPS server with a self-signed certificate, on IPv6 loopback only.
        let https6 = """
        import http.server, ssl, socket, sys
        class S(http.server.HTTPServer): address_family = socket.AF_INET6
        httpd = S(("::1", int(sys.argv[1])), http.server.SimpleHTTPRequestHandler)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); ctx.load_cert_chain("\(cert)", "\(key)")
        httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)
        httpd.serve_forever()
        """
        let httpPort = freePort(), httpsPort = freePort() + 1
        let http = try serve(slowHTTP, port: httpPort)
        defer { http.terminate() }
        let https = try serve(https6, port: httpsPort)
        defer { https.terminate() }
        XCTAssertEqual(LinuxNet.probeScheme(port: httpPort), "http")
        XCTAssertEqual(LinuxNet.probeScheme(port: httpsPort), "https")
    }

    // MARK: Notifications

    func testNotificationTextIsNeverReadAsOptions() {
        let args = NotificationService.arguments(title: "-zsh", body: "- a bullet", clickable: true)
        XCTAssertEqual(Array(args.suffix(3)), ["--", "-zsh", "- a bullet"])
        XCTAssertTrue(args.contains("--action=default=Open"))
        XCTAssertFalse(NotificationService.arguments(title: "t", body: "b", clickable: false).contains { $0.hasPrefix("--action") })
    }

    /// notify-send itself takes "-zsh" after "--" as the title (it rejects it before).
    func testNotifySendAcceptsDashTextAfterSeparator() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/notify-send") else { throw XCTSkip("no notify-send") }
        func exitStatus(_ arguments: [String]) throws -> (Int32, String) {
            let p = Process(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/notify-send")
            p.arguments = arguments
            p.standardError = err
            p.environment = ["PATH": "/usr/bin:/bin"]   // no session bus: it fails to post, not to parse
            try p.run(); p.waitUntilExit()
            return (p.terminationStatus, String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
        let (_, without) = try exitStatus(["-zsh", "- a bullet"])
        XCTAssertTrue(without.lowercased().contains("unknown option"), without)
        let (_, with) = try exitStatus(NotificationService.arguments(title: "-zsh", body: "- a bullet", clickable: false))
        XCTAssertFalse(with.lowercased().contains("unknown option"), with)
    }
}
