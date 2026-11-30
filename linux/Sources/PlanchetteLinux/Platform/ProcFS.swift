import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// What the macOS app reads through libproc and `sysctl`, read from `/proc` on Linux.
/// Every function answers nil (or an empty list) for a process that is gone or that
/// belongs to another user, as libproc does.
enum ProcFS {
    /// Every process id in `/proc`.
    static func allPIDs() -> [pid_t] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/proc") else { return [] }
        return names.compactMap { pid_t($0) }.filter { $0 > 0 }
    }

    /// The owner of `/proc/<pid>`: the process's effective uid (root for a process
    /// that is not dumpable). Used only to keep to this user's processes.
    static func uid(of pid: pid_t) -> uid_t? {
        var info = stat()
        guard stat("/proc/\(pid)", &info) == 0 else { return nil }
        return info.st_uid
    }

    /// The processes of this user.
    static func ownPIDs() -> [pid_t] {
        let me = getuid()
        return allPIDs().filter { uid(of: $0) == me }
    }

    /// The executable of a process (`/proc/<pid>/exe`). A binary an update replaced
    /// reads as "<path> (deleted)"; the path is what it ran.
    static func executablePath(of pid: pid_t) -> String? {
        link("/proc/\(pid)/exe").map { $0.hasSuffix(" (deleted)") ? String($0.dropLast(" (deleted)".count)) : $0 }
    }

    /// The current directory of a process (`/proc/<pid>/cwd`); nil for one that was deleted.
    static func workingDirectory(of pid: pid_t) -> String? {
        link("/proc/\(pid)/cwd").flatMap { $0.hasSuffix(" (deleted)") ? nil : $0 }
    }

    /// The kernel's name for a process (`/proc/<pid>/comm`), what `ps -o comm` prints.
    static func name(of pid: pid_t) -> String? {
        guard let data = FileManager.default.contents(atPath: "/proc/\(pid)/comm") else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The command line and environment of a process, split at the NULs.
    static func arguments(of pid: pid_t) -> (argv: [String], env: [String])? {
        guard let argv = FileManager.default.contents(atPath: "/proc/\(pid)/cmdline") else { return nil }
        // The environment of another user's process is unreadable; an empty one is fine.
        let env = FileManager.default.contents(atPath: "/proc/\(pid)/environ") ?? Data()
        return (split(argv), split(env))
    }

    /// The direct children of a process. `/proc/<pid>/task/<tid>/children` lists the
    /// children of each thread; the union over the threads is the process's children.
    static func childPIDs(of pid: pid_t) -> [pid_t]? {
        guard let tasks = try? FileManager.default.contentsOfDirectory(atPath: "/proc/\(pid)/task") else { return nil }
        // A kernel without CONFIG_PROC_CHILDREN has no `children` files: "cannot tell",
        // not "no children", so the caller falls back to `ps`.
        guard FileManager.default.fileExists(atPath: "/proc/\(pid)/task/\(pid)/children") else { return nil }
        var children: Set<pid_t> = []
        for task in tasks {
            guard let data = FileManager.default.contents(atPath: "/proc/\(pid)/task/\(task)/children") else { continue }
            for word in String(decoding: data, as: UTF8.self).split(separator: " ") {
                if let child = pid_t(word.trimmingCharacters(in: .whitespacesAndNewlines)) { children.insert(child) }
            }
        }
        return children.sorted()
    }

    /// The listening TCP ports of this user's processes, as (pid, command, port). The
    /// socket inodes come from `/proc/net/tcp{,6}` (state 0A = LISTEN), the owner from
    /// each process's `fd` links. Nil when `/proc/net/tcp` cannot be read.
    static func listeningTCP() -> [(pid: Int, command: String, port: Int)]? {
        var portByInode: [String: Int] = [:]
        var readAny = false
        for table in ["/proc/net/tcp", "/proc/net/tcp6"] {
            guard let data = FileManager.default.contents(atPath: table) else { continue }
            readAny = true
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n").dropFirst() {
                let fields = line.split(separator: " ", omittingEmptySubsequences: true)
                guard fields.count > 9, fields[3] == "0A",
                      let colon = fields[1].lastIndex(of: ":"),
                      let port = Int(fields[1][fields[1].index(after: colon)...], radix: 16)
                else { continue }
                portByInode[String(fields[9])] = port
            }
        }
        guard readAny else { return nil }
        guard !portByInode.isEmpty else { return [] }
        var result: [(pid: Int, command: String, port: Int)] = []
        var seen = Set<String>()
        for pid in ownPIDs() {
            guard let fds = try? FileManager.default.contentsOfDirectory(atPath: "/proc/\(pid)/fd") else { continue }
            var command: String?
            for fd in fds {
                guard let target = link("/proc/\(pid)/fd/\(fd)"), target.hasPrefix("socket:[") else { continue }
                let inode = String(target.dropFirst("socket:[".count).dropLast())
                guard let port = portByInode[inode], seen.insert("\(pid):\(port)").inserted else { continue }
                if command == nil { command = name(of: pid) }
                result.append((Int(pid), command ?? "", port))
            }
        }
        return result
    }

    private static func link(_ path: String) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let count = readlink(path, &buffer, buffer.count - 1)
        guard count > 0 else { return nil }
        buffer[count] = 0
        return String(cString: buffer)
    }

    private static func split(_ data: Data) -> [String] {
        data.split(separator: 0, omittingEmptySubsequences: true).map { String(decoding: $0, as: UTF8.self) }
    }
}
