import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A development server listening on this machine, attributed to the project
/// whose checkout it runs in. Found by scanning processes, not terminal
/// output — so a server started in an IDE's integrated terminal (or anywhere
/// else) shows up exactly like one started in a Planchette terminal.
struct DevServer: Identifiable, Equatable {
    let port: Int
    /// The process name (`node`, `python`, …) — shown on hover so a chip can
    /// say what is actually serving.
    let processName: String
    /// The server process's working directory — the evidence that ties it to
    /// its project.
    let directory: String
    /// The address the server itself printed for this port — its network URL
    /// when it announced one, read off the terminal (see `bestURL`). Nil until
    /// one is found; only then can a chip know the scheme and the host, and
    /// `https://vite.myposter.de:8082` is a different page from
    /// `http://localhost:8082`.
    var resolvedURL: URL?

    var id: Int { port }

    /// Where a click goes: what the server announced, else the honest guess.
    var url: URL { resolvedURL ?? URL(string: "http://localhost:\(port)")! }

    /// The chip's text — the port alone. The host is what the tooltip and the
    /// click are for; a row of "localhost:" prefixes says nothing that the
    /// port does not.
    var label: String { "\(port)" }
}

/// Which servers' announced URLs are known, and which ports still get a search
/// of the scrollback. Most listeners never print a URL (port-forwards,
/// databases, agents' own sockets); searching them on every tick copied and
/// scanned every terminal's whole buffer for nothing and made typing lag. So a
/// port gets `maxTries` searches in a row — a banner can follow its port by a
/// moment — and after that one every `retryInterval`: some servers open the
/// port first and print the address only after their first build (Create React
/// App, Storybook), which on a big project takes a minute or more. Everything
/// about a port is forgotten when it goes away, so a new process on it starts over.
struct ServerURLLookups: Equatable {
    static let maxTries = 3
    /// How long an unresolved port waits before its first search after `maxTries`.
    /// Each search that finds nothing doubles the wait, up to `maxRetryInterval`: a port
    /// that never prints an address (a tunnel, a database) used to cost a read of every
    /// terminal's scrollback of its project on the main thread once a minute, for good.
    static let retryInterval: TimeInterval = 60
    static let maxRetryInterval: TimeInterval = 15 * 60

    /// The wait before the next search of a port that was searched `tries` times. Pure.
    static func retryDelay(afterTries tries: Int) -> TimeInterval {
        let doublings = max(0, tries - maxTries)
        return min(maxRetryInterval, retryInterval * pow(2, Double(min(doublings, 10))))
    }

    /// Addresses already learned, keyed by port. Kept because a banner scrolls
    /// away: once a server has told us it serves `https://vite.myposter.de:8082`,
    /// that stays true until the port itself goes away.
    private(set) var urls: [Int: URL] = [:]
    /// Searches per port that found nothing yet.
    private(set) var tries: [Int: Int] = [:]
    /// When each unresolved port was last searched.
    private(set) var lastTry: [Int: Date] = [:]

    /// Whether this port's scrollback should be searched now.
    func isDue(_ port: Int, now: Date = Date()) -> Bool {
        guard urls[port] == nil else { return false }
        let tried = tries[port] ?? 0
        return tried < Self.maxTries
            || now.timeIntervalSince(lastTry[port] ?? .distantPast) >= Self.retryDelay(afterTries: tried)
    }

    /// A search for this port is starting.
    mutating func recordTry(_ port: Int, now: Date = Date()) {
        tries[port, default: 0] += 1
        lastTry[port] = now
    }

    /// Store what a search found, for ports still served when it came back:
    /// one that went away meanwhile stays forgotten.
    mutating func learn(_ found: [Int: URL], livePorts: Set<Int>) {
        for (port, url) in found where livePorts.contains(port) {
            urls[port] = url
            tries[port] = nil
            lastTry[port] = nil
        }
    }

    /// Forget every port that is no longer served.
    mutating func keep(livePorts: Set<Int>) {
        urls = urls.filter { livePorts.contains($0.key) }
        tries = tries.filter { livePorts.contains($0.key) }
        lastTry = lastTry.filter { livePorts.contains($0.key) }
    }
}

/// Finds dev servers by asking the OS who is listening: the kernel's list of
/// listening sockets (libproc; `lsof` when that cannot be read), the processes'
/// working directories, then a pure match of directory → project. Everything that parses or matches is
/// pure and unit-tested; only `scan` touches the system.
enum DevServerScanner {
    /// One listening TCP socket: who, what, where.
    struct Listener: Equatable {
        let pid: Int
        let command: String
        let port: Int
    }

    /// Ports above this are ephemeral (macOS hands them to any process that
    /// asks); a dev server you would open in a browser sits below.
    static let ephemeralPortFloor = 49152

    /// Listeners that are never a page you'd open: debugger and IDE-internal
    /// ports that happen to run inside a checkout.
    static let ignoredPorts: Set<Int> = [9229]  // node --inspect

    /// IDE helper processes listen from inside the workspace; they serve the
    /// IDE, not the project.
    static let ignoredCommands: Set<String> = ["Code Helper", "Cursor Helper", "Electron"]

    /// Parse `lsof -nP -iTCP -sTCP:LISTEN -Fpcn` field output: `p<pid>`,
    /// `c<command>`, then one `n<addr>` per socket. Dedupes IPv4/IPv6 twins of
    /// the same pid+port.
    static func parseListeners(_ output: String) -> [Listener] {
        var result: [Listener] = []
        var seen = Set<String>()
        var pid = 0
        var command = ""
        for line in output.split(whereSeparator: \.isNewline) {
            guard let field = line.first else { continue }
            let value = String(line.dropFirst())
            switch field {
            case "p": pid = Int(value) ?? 0
            case "c": command = value
            case "n":
                guard let colon = value.lastIndex(of: ":"),
                      let port = Int(value[value.index(after: colon)...]),
                      pid > 0
                else { continue }
                let key = "\(pid):\(port)"
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                result.append(Listener(pid: pid, command: command, port: port))
            default: break
            }
        }
        return result
    }

    /// Parse `lsof -a -d cwd -p <pids> -Fpn` field output into pid → cwd.
    static func parseCwds(_ output: String) -> [Int: String] {
        var result: [Int: String] = [:]
        var pid = 0
        for line in output.split(whereSeparator: \.isNewline) {
            guard let field = line.first else { continue }
            let value = String(line.dropFirst())
            switch field {
            case "p": pid = Int(value) ?? 0
            case "n": if pid > 0 { result[pid] = value }
            default: break
            }
        }
        return result
    }

    /// Is `path` equal to `dir` or inside it? Compared on path boundaries, so
    /// `/a/bar` is not inside `/a/b`.
    static func isPath(_ path: String, under dir: String) -> Bool {
        path == dir || path.hasPrefix(dir.hasSuffix("/") ? dir : dir + "/")
    }

    /// Attribute each listener to the project whose directories its cwd
    /// belongs to. A server counts for a project when its cwd sits inside one
    /// of the project's terminal directories — or when a terminal sits deeper
    /// inside the server's checkout (server at the repo root, terminal in a
    /// package), which is what `isProjectRoot` guards: without the marker
    /// check, a server started in `~/development` would claim every project.
    static func match(
        listeners: [Listener],
        cwds: [Int: String],
        projectDirs: [UUID: [String]],
        isProjectRoot: (String) -> Bool
    ) -> [UUID: [DevServer]] {
        var result: [UUID: [DevServer]] = [:]
        var rootCache: [String: Bool] = [:]
        for listener in listeners {
            guard listener.port < ephemeralPortFloor,
                  !ignoredPorts.contains(listener.port),
                  !ignoredCommands.contains(where: { listener.command.hasPrefix($0) }),
                  let cwd = cwds[listener.pid], cwd.count > 1
            else { continue }
            for (groupID, dirs) in projectDirs {
                let belongs = dirs.contains { dir in
                    if isPath(cwd, under: dir) { return true }
                    guard isPath(dir, under: cwd) else { return false }
                    if let cached = rootCache[cwd] { return cached }
                    let isRoot = isProjectRoot(cwd)
                    rootCache[cwd] = isRoot
                    return isRoot
                }
                guard belongs,
                      !(result[groupID] ?? []).contains(where: { $0.port == listener.port })
                else { continue }
                result[groupID, default: []].append(
                    DevServer(port: listener.port, processName: listener.command, directory: cwd))
            }
        }
        for key in result.keys { result[key]?.sort { $0.port < $1.port } }
        return result
    }

    /// Does this directory look like a checkout root? Enough evidence for the
    /// parent-direction match above; a plain collection folder has none of it.
    static func looksLikeProjectRoot(_ path: String) -> Bool {
        let markers = [".git", "package.json", "pnpm-workspace.yaml", "Cargo.toml", "Package.swift"]
        return markers.contains {
            FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent($0))
        }
    }

    /// Hosts that only name this machine — a link nobody can share.
    static let localHosts: Set<String> = [
        "localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]", "::",
    ]

    /// The URL a dev server announced for `port`, read off its terminal.
    ///
    /// The port comes from the OS (the kernel's socket list), which knows it for certain but
    /// nothing else; the scheme and the host only exist in what the server
    /// printed. Vite serving `https://photo-frame-designer.myposter.de:8082`
    /// on port 8082 is the case that matters: guessing `http://localhost` there
    /// opens a page that does not answer.
    ///
    /// Preference, strongest first: the address the server labelled as its
    /// network address, then any non-local host, then a local one. Later lines
    /// win over earlier ones — a restarted server prints its banner again.
    static func bestURL(forPort port: Int, in text: String) -> URL? {
        guard let regex = try? NSRegularExpression(
            pattern: "https?://[A-Za-z0-9._~%\\-\\[\\]]+:\(port)\\b[^\\s\"'<>]*")
        else { return nil }
        var best: (rank: Int, url: URL)?
        for line in text.split(whereSeparator: \.isNewline) {
            let isNetworkLine = line.range(of: "network", options: .caseInsensitive) != nil
            let text = String(line)
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, range: range) {
                guard let matchRange = Range(match.range, in: text) else { continue }
                // Trailing punctuation from prose ("… at http://x:3000.").
                let raw = String(text[matchRange])
                    .trimmingCharacters(in: CharacterSet(charactersIn: ".,;)]}"))
                guard let url = URL(string: raw), let host = url.host else { continue }
                let isLocal = localHosts.contains(host.lowercased())
                let rank = isNetworkLine && !isLocal ? 3 : (!isLocal ? 2 : 1)
                // `>=` so a later line of equal rank replaces an earlier one.
                if best == nil || rank >= best!.rank { best = (rank, url) }
            }
        }
        return best?.url
    }

    #if os(Linux)
    /// Which scheme a port speaks: `LinuxNet.probeScheme`, the same test by a
    /// ClientHello of its own (Foundation on Linux cannot accept a self-signed
    /// certificate).
    static func probeScheme(port: Int, timeout: TimeInterval = 1.5) -> String {
        LinuxNet.probeScheme(port: port, timeout: timeout)
    }
    #else
    /// Which scheme a port speaks, asked by connecting to it.
    ///
    /// Needed because the server's banner is often out of reach: it runs in an
    /// IDE's own run panel, not in a Planchette terminal, so nothing tells us
    /// that port 8082 is `https`. Guessing `http` there produces a chip that
    /// opens a page which never answers, and a dev server behind TLS is normal
    /// now (Vite with a certificate, anything behind a local proxy).
    ///
    /// A TLS server answers a plaintext request with a handshake failure rather
    /// than an HTTP response, which is the whole test. Self-signed certificates
    /// are accepted on purpose: this asks "what language does this port speak",
    /// not "is this port trustworthy", and every local dev certificate is
    /// self-signed. Nothing is read from the response, and only localhost is
    /// ever contacted.
    static func probeScheme(port: Int, timeout: TimeInterval = 1.5) -> String {
        guard let url = URL(string: "https://localhost:\(port)/") else { return "http" }
        let delegate = AnyCertificate()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        let session = URLSession(
            configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let done = DispatchSemaphore(value: 0)
        var spokeTLS = false
        session.dataTask(with: request) { _, response, _ in
            spokeTLS = response != nil
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 0.5)
        return spokeTLS ? "https" : "http"
    }

    /// Accepts any certificate for the scheme probe — see `probeScheme`.
    private final class AnyCertificate: NSObject, URLSessionDelegate {
        func urlSession(
            _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition,
                                         URLCredential?) -> Void
        ) {
            guard let trust = challenge.protectionSpace.serverTrust else {
                return completionHandler(.performDefaultHandling, nil)
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
        }
    }
    #endif

    /// The impure end: the listening sockets from the kernel (`listeningSockets`,
    /// `lsof` only when that fails), an in-process lookup for each listener's working
    /// directory, then the pure match. Call off the main thread.
    ///
    /// The working directories used to be a second `lsof -p <pids>`, i.e. a second
    /// process spawn on every tick. `proc_pidinfo` answers the same question for
    /// every process of this user in about a microsecond each.
    ///
    /// Nil when the fallback `lsof` did not finish: a listing cut off by the deadline can end in
    /// the middle of a record (`n*:3000` read as port 30, `p12345` as pid 123) and
    /// would attribute servers to the wrong project, and "no answer" must not
    /// look like "no servers" either — the caller keeps what it showed before.
    static func scan(projectDirs: [UUID: [String]]) -> [UUID: [DevServer]]? {
        guard !projectDirs.isEmpty else { return [:] }
        let listeners: [Listener]
        if let read = listeningSockets() {
            listeners = read
        } else {
            guard let listing = run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"]) else {
                return nil
            }
            listeners = parseListeners(listing)
        }
        guard !listeners.isEmpty else { return [:] }
        let pids = Set(listeners.map(\.pid))
        var cwds: [Int: String] = [:]
        for pid in pids {
            if let cwd = workingDirectory(ofPID: pid) { cwds[pid] = cwd }
        }
        // libproc unavailable for every listener (a restricted environment):
        // ask lsof, which sees exactly what libproc would have.
        if cwds.isEmpty {
            let list = pids.map(String.init).joined(separator: ",")
            guard let cwdListing = run("/usr/sbin/lsof", ["-a", "-d", "cwd", "-p", list, "-Fpn"]) else {
                return nil
            }
            cwds = parseCwds(cwdListing)
        }
        return match(
            listeners: listeners,
            cwds: cwds,
            projectDirs: projectDirs,
            isProjectRoot: looksLikeProjectRoot)
    }

    /// The listening TCP sockets of this user's processes, read from the kernel
    /// (libproc) — what `lsof -nP -iTCP -sTCP:LISTEN` lists without root, without
    /// starting it. `lsof` cost about 60 ms of CPU on every dev-server tick (every 5 s);
    /// this costs a few milliseconds in the app. Deduped per pid and port (IPv4 and
    /// IPv6 twins), like `parseListeners`. Nil when the process list cannot be read:
    /// the caller then asks `lsof`.
    static func listeningSockets() -> [Listener]? {
        #if os(Linux)
        return ProcFS.listeningTCP().map { $0.map { Listener(pid: $0.pid, command: $0.command, port: $0.port) } }
        #else
        let pidSize = MemoryLayout<pid_t>.stride
        let needed = proc_listpids(UInt32(PROC_UID_ONLY), UInt32(getuid()), nil, 0)
        guard needed > 0 else { return nil }
        // Room for processes started between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(needed) / pidSize + 64)
        let filled = proc_listpids(
            UInt32(PROC_UID_ONLY), UInt32(getuid()), &pids, Int32(pids.count * pidSize))
        guard filled > 0 else { return nil }

        var result: [Listener] = []
        var seen = Set<String>()
        let fdSize = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: 256)
        for pid in pids.prefix(Int(filled) / pidSize) where pid > 0 {
            // A process that is gone, or not ours, answers 0: skipped, as by `lsof`.
            let fdBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard fdBytes > 0 else { continue }
            let wanted = Int(fdBytes) / fdSize + 16
            if fds.count < wanted { fds = [proc_fdinfo](repeating: proc_fdinfo(), count: wanted) }
            let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * fdSize))
            guard got > 0 else { continue }
            var command: String?
            for fd in fds.prefix(Int(got) / fdSize) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
                var info = socket_fdinfo()
                let size = Int32(MemoryLayout<socket_fdinfo>.size)
                guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                      info.psi.soi_kind == Int32(SOCKINFO_TCP),
                      info.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN)
                else { continue }
                let rawPort = info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport
                let port = Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: rawPort)))
                guard port > 0, seen.insert("\(pid):\(port)").inserted else { continue }
                if command == nil { command = processName(pid) }
                result.append(Listener(pid: Int(pid), command: command ?? "", port: port))
            }
        }
        return result
        #endif
    }

    /// The name the kernel keeps for a process — what `lsof` prints as its command.
    private static func processName(_ pid: pid_t) -> String? {
        #if os(Linux)
        return ProcFS.name(of: pid)
        #else
        var buffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
        #endif
    }

    /// A process's current directory, read from the kernel — no subprocess. Nil
    /// for a process that is gone or that belongs to another user.
    static func workingDirectory(ofPID pid: Int) -> String? {
        guard pid > 0, pid <= Int(Int32.max) else { return nil }
        #if os(Linux)
        return ProcFS.workingDirectory(of: Int32(pid))
        #else
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(Int32(pid), PROC_PIDVNODEPATHINFO, 0, &info, size) == size else {
            return nil
        }
        let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return path.isEmpty ? nil : path
        #endif
    }

    /// `lsof` on a machine with thousands of open sockets takes a while; if it
    /// ever hangs it must cost one poll, not the app.
    private static func run(_ launchPath: String, _ args: [String]) -> String? {
        guard let result = Subprocess.run(launchPath, args, timeout: 10), !result.timedOut else {
            return nil
        }
        return result.stdoutString
    }
}
