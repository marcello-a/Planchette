#if canImport(Darwin)
import Darwin
#endif
import Foundation

/// Agents that run an older version than the one installed now.
///
/// Claude Code, Gemini CLI and most other agents update themselves while they run: the new
/// version lands on disk, and every session that is already open stays on the old one until it
/// is started again (Claude Code's footer then says "Update installed · Restart to update"). With
/// two dozen terminals, that is two dozen restarts by hand, each with its own `--resume`.
///
/// Planchette reads each terminal's agent process (`AgentProcess`) and decides here whether it
/// is out of date (`AgentUpdateRules`). The toolbar then offers to restart them all: the agent
/// ends on a signal, like a sleeping Claude (`ClaudeSleep`), and its conversation is resumed
/// with its resume command, now on the new version. `AgentRestart` is one restart under way.

/// The one interactive agent of a terminal, as the sweep reads it (`AgentProcess.sweep`).
struct RunningAgent: Equatable {
    var pid: pid_t
    /// The shell that started it, and gets the resume line back.
    var shell: pid_t = 0
    /// The executable the kernel runs — for a native Claude its versioned file
    /// (`~/.local/share/claude/versions/2.1.323`), for an npm agent `node`.
    var executable: String
    var argv: [String]
    /// When the process started.
    var started: Date?
    /// The running executable is no longer on disk: an update removed it.
    var executableDeleted = false
    /// `HOME` and `CLAUDE_CONFIG_DIR` of the process.
    var home: String?
    var configDir: String?
    /// It runs a shell command in the background now (its tool's shell is a child).
    var runsCommands = false
}

/// What the check found out of date in one terminal: which agent, and the versions when they
/// are known — the one that runs and the one installed now.
struct OutdatedAgent: Equatable {
    let kind: AgentKind
    let running: String?
    let installed: String?
    /// Its command line can be repeated with the resume (`AgentUpdateRules.resumeLine`).
    var keepsOptions = true
}

/// A terminal's view of the update: out of date, and what a restart can do for it.
struct AgentUpdateEntry: Equatable {
    enum Readiness: String, Equatable {
        /// Idle: it is restarted at once.
        case now
        /// It works, asks or runs something in the background: restarted when that is over.
        case whenIdle = "when_idle"
        /// A restart could lose the conversation (no id or no transcript, an agent without a
        /// resume command) or its command-line options, so it is left to you.
        case byHand = "by_hand"
    }

    enum Stage: String, Equatable {
        case offered
        /// Asked to restart, and waits until it is idle.
        case waiting
        /// Asked to restart, and waits because of text in Claude's prompt.
        case waitingForPrompt = "waiting_for_prompt"
        case restarting
    }

    let id: UUID
    let name: String
    let outdated: OutdatedAgent
    let readiness: Readiness
    let stage: Stage
}

/// One restart under way (`AppState.driveRestarts`): signalled, ended, its resume line typed.
/// It is over when the new agent is there — or when a deadline passed, and then the
/// conversation stays resumable.
struct AgentRestart {
    let kind: AgentKind
    let resumeID: String
    let line: String
    var agent: RunningAgent
    /// How many processes were ended: an old restore line starts the next Claude of its chain.
    var signals = 1
    let signalledAt: Date
    var endedAt: Date?
    /// The shell was at its prompt on the last look; twice in a row counts.
    var sawPrompt = false
    var typedAt: Date?

    /// A graceful end takes long on a loaded Mac: it is waited for, never forced.
    static let endDeadline: TimeInterval = 60
    /// After the end, the shell shows its prompt at once — or something else runs there now.
    static let promptDeadline: TimeInterval = 15
    static let startDeadline: TimeInterval = 45
    static let maxSignals = 3

    enum Step: Equatable { case wait, signalNext, type, done, didNotEnd, noPrompt, didNotStart }

    /// Pure: what comes next, from what one look found: is the ended process still there, is
    /// the shell at its prompt, and is another agent in front of the terminal.
    mutating func step(alive: Bool, shellAtPrompt: Bool, next: RunningAgent?, hookSeen: Bool, now: Date) -> Step {
        if let typedAt {
            if hookSeen || next != nil { return .done }
            return now.timeIntervalSince(typedAt) > Self.startDeadline ? .didNotStart : .wait
        }
        if alive {
            sawPrompt = false
            return now.timeIntervalSince(signalledAt) > Self.endDeadline ? .didNotEnd : .wait
        }
        if endedAt == nil { endedAt = now }
        if let next, next.pid != agent.pid, signals < Self.maxSignals {
            sawPrompt = false
            return .signalNext
        }
        if shellAtPrompt {
            if sawPrompt { return .type }
            sawPrompt = true
            return .wait
        }
        sawPrompt = false
        return now.timeIntervalSince(endedAt ?? now) > Self.promptDeadline ? .noPrompt : .wait
    }
}

extension AgentKind {
    /// The npm package, for an agent that runs from inside `node_modules`.
    var packageName: String? {
        switch self {
        case .claude: "@anthropic-ai/claude-code"
        case .codex: "@openai/codex"
        case .gemini: "@google/gemini-cli"
        case .qwen: "@qwen-code/qwen-code"
        case .copilot: "@github/copilot"
        case .auggie: "@augmentcode/auggie"
        case .cline: "cline"
        default: nil
        }
    }

    /// Whether a restart can bring its conversation back.
    func canResume(id: String?) -> Bool {
        guard let id else { return false }
        if self == .claude { return ClaudeSleep.isResumable(id) }
        return resumeCommand(id: id) != nil
    }
}

/// The pure rules: which process is the agent, what it runs, and whether that is out of date.
enum AgentUpdateRules {
    // MARK: Which process

    /// Runtimes that run an agent's script. macOS names Python's process `Python`.
    static func isRuntime(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return name == "node" || name == "bun" || name.hasPrefix("python")
    }

    /// Where the agent's own arguments begin: after `argv[0]`, or after the script a runtime runs.
    static func scriptIndex(executable: String, argv: [String]) -> Int? {
        guard isRuntime(executable) || argv.first.map(isRuntime) == true else { return nil }
        return argv.indices.dropFirst().first { !argv[$0].hasPrefix("-") }
    }

    /// Pure: whether a command line is this agent, started for a conversation. Everything Claude
    /// runs from its own binary is not: its daemon (`claude daemon run`) and the hosts of its
    /// background sessions (`claude bg-spare`) carry the variables of the terminal that first
    /// started them, and ending them ends sessions of other terminals.
    static func isAgent(_ kind: AgentKind, executable: String, argv: [String]) -> Bool {
        guard !kind.processNames.isEmpty, let first = argv.first else { return false }
        func named(_ path: String) -> Bool {
            var name = (path as NSString).lastPathComponent
            if name.hasSuffix(".exe") { name.removeLast(4) }
            return kind.processNames.contains(name)
        }
        func packaged(_ path: String) -> Bool {
            kind.packageName.map { path.contains("/node_modules/\($0)/") } ?? false
        }
        let script = scriptIndex(executable: executable, argv: argv).map { argv[$0] }
        let isIt = named(first) || script.map { named($0) || packaged($0) } == true
            || (kind == .claude && nativeVersion(executable: executable) == (first as NSString).lastPathComponent)
        return isIt && (kind != .claude || isConversation(userArguments(executable: executable, argv: argv)))
    }

    /// Pure: whether Claude's arguments start an interactive conversation of this terminal —
    /// not a subcommand, `-p`, or a view on a session that lives in the daemon (`attach`).
    static func isConversation(_ arguments: [String]) -> Bool {
        if arguments.contains(where: { ["-p", "--print", "--version", "-v", "--help", "-h"].contains($0) || $0.hasPrefix("--bg") }) {
            return false
        }
        let commands: Set = ["daemon", "attach", "agents", "mcp", "doctor", "update", "upgrade", "install",
                             "logs", "plugin", "plugins", "setup-token", "auth", "config", "stop", "respawn", "rm"]
        return arguments.first.map { !commands.contains($0) } ?? true
    }

    static func userArguments(executable: String, argv: [String]) -> [String] {
        Array(argv.dropFirst((scriptIndex(executable: executable, argv: argv) ?? 0) + 1))
    }

    /// Pure: whether an executable path can run any agent — the cheap filter before a
    /// process's arguments are read.
    static func mayBeAgent(executable: String) -> Bool {
        if isRuntime(executable) || executable.contains("/claude/versions/")
            || executable.contains("/node_modules/@anthropic-ai/claude-code") { return true }
        let name = (executable as NSString).lastPathComponent
        return AgentKind.allCases.contains { $0.processNames.contains(name) }
    }

    /// Pure: whether a multiplexer in the environment is the terminal's own. In a tmux of yours,
    /// the pane in front is not known, so nothing may be typed there.
    static func ownsPane(environment: [String], durable: Bool, serverName: String) -> Bool {
        if environment.contains(where: { $0.hasPrefix("STY=") || $0.hasPrefix("ZELLIJ=") }) { return false }
        let tmux = environment.first { $0.hasPrefix("TMUX=") && $0.count > 5 }
        guard durable else { return tmux == nil }
        return tmux?.contains("/\(serverName),") == true
    }

    // MARK: Which version

    /// Pure: the version of a native Claude from its path (`…/claude/versions/2.1.323`).
    static func nativeVersion(executable: String) -> String? {
        versionFolder(in: executable, of: "claude").flatMap { looksLikeVersion($0) ? $0 : nil }
    }

    /// Pure: what follows `/<tool>/versions/` in a path.
    static func versionFolder(in path: String, of tool: String) -> String? {
        guard let range = path.range(of: "/\(tool)/versions/") else { return nil }
        return path[range.upperBound...].split(separator: "/").first.map(String.init)
    }

    /// Pure: digits and dots, starting with a digit ("2.1.323").
    static func looksLikeVersion(_ text: String) -> Bool {
        guard let first = text.first, first.isNumber else { return false }
        return text.allSatisfy { $0.isNumber || $0 == "." } && text.contains(".")
    }

    /// Pure: the newest of the versions in a native install's folder.
    static func newest(_ names: [String]) -> String? {
        names.filter(looksLikeVersion).max { Semver.isNewer($1, than: $0) }
    }

    /// Pure: the version a native install starts now. The launcher (`~/.local/bin/claude`) leads
    /// to it — and may lead to an older one than the newest file, when the user pinned it. Both
    /// paths are fully resolved. A launcher that leads elsewhere starts another install: a
    /// restart would not run what is in this folder, so nothing is offered. Without a launcher,
    /// the newest version in the folder.
    static func installedNative(folder: String, launcher: String?, versions: [String]) -> String? {
        guard let launcher else { return newest(versions) }
        let name = (launcher as NSString).lastPathComponent
        return (launcher as NSString).deletingLastPathComponent == folder && looksLikeVersion(name) ? name : nil
    }

    /// Pure: the file an update replaces — the script, when a runtime runs one; else the
    /// executable. nil when the script's path is relative.
    static func program(of agent: RunningAgent) -> String? {
        guard let index = scriptIndex(executable: agent.executable, argv: agent.argv) else { return agent.executable }
        return agent.argv[index].hasPrefix("/") ? agent.argv[index] : nil
    }

    /// Changes this close to the start are the install the process came from, not an update.
    static let startSlack: TimeInterval = 2

    /// Pure: whether a program file changed under a process that runs it.
    static func replaced(modified: Date?, started: Date?) -> Bool {
        guard let modified, let started else { return false }
        return modified.timeIntervalSince(started) > startSlack
    }

    // MARK: When, and with which line

    /// Pure: whether a terminal can be restarted now. Never in the middle of a turn, a question
    /// or background work, all of which would end with the process.
    static func readiness(
        kind: AgentKind, resumeID: String?, hasTranscript: Bool, keepsOptions: Bool,
        state: AttentionState, hasBackgroundWork: Bool
    ) -> AgentUpdateEntry.Readiness {
        guard kind.canResume(id: resumeID), keepsOptions, kind != .claude || hasTranscript else { return .byHand }
        return state == .running || state == .waiting || hasBackgroundWork ? .whenIdle : .now
    }

    /// Claude's options that a resume repeats: alone, with one value, with a list of values.
    private static let claudeFlags: Set = [
        "--dangerously-skip-permissions", "--allow-dangerously-skip-permissions", "--strict-mcp-config",
        "--verbose", "--chrome", "--no-chrome", "--ide", "--disable-slash-commands"]
    private static let claudeValues: Set = [
        "--model", "--fallback-model", "--permission-mode", "--settings", "--setting-sources", "--agent",
        "--effort", "--append-system-prompt", "--system-prompt"]
    private static let claudeLists: Set = [
        "--add-dir", "--mcp-config", "--allowedTools", "--allowed-tools", "--disallowedTools",
        "--disallowed-tools", "--tools", "--plugin-dir"]

    /// Pure: the options of a Claude command line that its resume repeats. What chose the
    /// conversation (`--resume`, `--continue`, a first prompt) is left out. nil for an option we
    /// do not know: a restart would silently change how the session runs.
    static func claudeOptions(_ arguments: [String]) -> [String]? {
        var kept: [String] = []
        var index = 0
        func isValue(_ i: Int) -> Bool { i < arguments.count && !arguments[i].hasPrefix("-") }
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            guard argument.hasPrefix("-") else { continue }   // the first prompt
            let name = argument.split(separator: "=", maxSplits: 1).first.map(String.init) ?? argument
            let inline = name != argument
            switch name {
            case "--continue", "-c", "--fork-session":
                continue
            case "--resume", "-r", "--session-id", "--name", "-n":
                if !inline, isValue(index) { index += 1 }
            case _ where claudeFlags.contains(name):
                kept.append(argument)
            case _ where claudeValues.contains(name):
                kept.append(argument)
                guard !inline else { continue }
                guard index < arguments.count else { return nil }
                kept.append(arguments[index])
                index += 1
            case _ where claudeLists.contains(name):
                kept.append(argument)
                while !inline, isValue(index) {
                    kept.append(arguments[index])
                    index += 1
                }
            default:
                return nil
            }
        }
        return kept
    }

    /// Pure: the line that resumes a conversation as the agent was started; nil when it cannot
    /// be repeated. Everything from the old command line is quoted: it is typed into a shell.
    static func resumeLine(kind: AgentKind, id: String, agent: RunningAgent) -> String? {
        let arguments = userArguments(executable: agent.executable, argv: agent.argv)
        guard kind == .claude else {
            let known = ["--resume", "--session", "--id"]
            guard arguments.allSatisfy({ argument in
                !argument.hasPrefix("-") || known.contains { argument == $0 || argument.hasPrefix($0 + "=") }
            }) else { return nil }
            return kind.resumeCommand(id: id)
        }
        guard ClaudeSleep.isResumable(id), let options = claudeOptions(arguments) else { return nil }
        let quoted = options + [agent.configDir ?? ""]
        guard !quoted.contains(where: { $0.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } }) else { return nil }
        var words = ["claude", "--resume", id] + options.map(quote)
        if let configDir = agent.configDir { words.insert("CLAUDE_CONFIG_DIR=" + quote(configDir), at: 0) }
        return words.joined(separator: " ")
    }

    static func quote(_ word: String) -> String {
        let plain = !word.isEmpty && word.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || "-_./=:,".contains($0) }
        return plain ? word : Shell.singleQuoted(word)
    }

    // MARK: Claude's prompt box

    enum PromptBox: Equatable {
        case empty, draft
        /// A turn runs (a `/compact` sends no hook, and shows here only).
        case working
        /// No box on screen: a dialog, or nothing drawn yet.
        case unknown
    }

    /// Pure: what Claude's prompt box holds, all of its lines. `screen` may carry colours
    /// (`tmux capture-pane -e`): the grey suggestion Claude writes into an empty box is then
    /// told from typed text. Without colours, only the `Try "…"` one is known.
    static func promptBox(in screen: String) -> PromptBox {
        let lines = withoutGrey(screen).split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.filter({ !$0.isEmpty }).suffix(12).contains(where: { $0.contains("esc to interrupt") }) { return .working }
        guard let start = lines.lastIndex(where: { $0.hasPrefix("❯") || $0.hasPrefix(">") }) else { return .unknown }
        let rest = lines[(start + 1)...]
        guard let end = rest.firstIndex(where: { $0.hasPrefix("──") || $0.hasPrefix("╰") }) else { return .unknown }
        let first = lines[start].dropFirst().trimmingCharacters(in: .whitespaces)
        if first.hasPrefix("Try \"") { return .empty }
        return first.isEmpty && rest[..<end].allSatisfy(\.isEmpty) ? .empty : .draft
    }

    /// Pure: a captured screen without its escape sequences and without the text drawn faint or
    /// in a grey of the 256-colour ramp. The cursor block over a suggestion's first letter is
    /// reversed: it goes too when faint text follows it.
    static func withoutGrey(_ screen: String) -> String {
        guard screen.contains("\u{1B}") else { return screen }
        var out = ""
        var faint = false, grey = false, reversed = false
        var cursor = ""
        var rest = Substring(screen)
        while let character = rest.first {
            if character == "\u{1B}" {
                rest.removeFirst()
                guard rest.first == "[" else { continue }
                rest.removeFirst()
                let body = rest.prefix { !($0.isLetter && $0.isASCII) }
                rest = rest.dropFirst(body.count)
                let final = rest.popFirst()
                guard final == "m" else { continue }
                let codes = body.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
                var i = 0
                while i < codes.count {
                    switch codes[i] {
                    case 0: faint = false; grey = false; reversed = false
                    case 2: faint = true
                    case 22: faint = false
                    case 7: reversed = true
                    case 27: reversed = false
                    case 38 where i + 2 < codes.count && codes[i + 1] == 5:
                        grey = (236...248).contains(codes[i + 2])
                        i += 2
                    case 38 where i + 4 < codes.count && codes[i + 1] == 2:
                        grey = false
                        i += 4
                    case 48 where i + 2 < codes.count && codes[i + 1] == 5: i += 2
                    case 48 where i + 4 < codes.count && codes[i + 1] == 2: i += 4
                    case 30...37, 39, 90...97: grey = false
                    default: break
                    }
                    i += 1
                }
                continue
            }
            rest.removeFirst()
            // The box's own mark and lines are grey too, and stay.
            let keeps = character.isWhitespace || "❯>─╰".contains(character)
            if (faint || grey) && !keeps {
                cursor = ""
                continue
            }
            if reversed, cursor.isEmpty, !character.isWhitespace {
                cursor = String(character)
                continue
            }
            out += cursor
            cursor = ""
            out.append(character)
        }
        return out + cursor
    }

    /// Pure: the versions of one agent across its terminals, for a heading ("2.1.323 → 2.1.330").
    /// The oldest running and the newest installed, where any terminal knows them.
    static func versionSpan(_ outdated: [OutdatedAgent]) -> (running: String?, installed: String?) {
        let running = outdated.compactMap(\.running).min { Semver.isNewer($1, than: $0) }
        let installed = outdated.compactMap(\.installed).max { Semver.isNewer($1, than: $0) }
        return (running, installed)
    }
}

/// Reading the agent processes of the terminals, and the files they run.
enum AgentProcess {
    struct Terminal {
        let kind: AgentKind
        let durable: Bool
    }

    /// The interactive agent of each terminal, in one pass over the user's processes. The
    /// variable `PLANCHETTE_SESSION` names the terminal, but everything an agent starts carries
    /// it too, so the process must also be the agent, in the foreground of its terminal, and a
    /// job of an interactive shell: that shell gets the prompt back when the agent ends. In a
    /// script the agent shares the script's process group, and the script would go on.
    static func sweep(_ terminals: [UUID: Terminal]) -> [UUID: RunningAgent] {
        #if os(Linux)
        return [:]
        #else
        guard !terminals.isEmpty else { return [:] }
        var found: [UUID: RunningAgent] = [:]
        for (pid, path) in ClaudeProcess.ownProcesses() {
            if let path, !AgentUpdateRules.mayBeAgent(executable: path) { continue }
            guard let info = info(of: pid), isInForeground(info),
                  let args = ClaudeProcess.launch(of: pid),
                  let session = value("PLANCHETTE_SESSION", in: args.env).flatMap(UUID.init(uuidString:)),
                  let terminal = terminals[session],
                  AgentUpdateRules.isAgent(terminal.kind, executable: path ?? args.path, argv: args.argv),
                  AgentUpdateRules.ownsPane(environment: args.env, durable: terminal.durable, serverName: Durable.serverName)
            else { continue }
            let shell = pid_t(info.pbi_ppid)
            guard let parent = self.info(of: shell), parent.pbi_pgid != info.pbi_pgid,
                  let shellPath = ClaudeProcess.executablePath(of: shell),
                  Durable.isShell((shellPath as NSString).lastPathComponent)
            else { continue }
            found[session] = RunningAgent(
                pid: pid, shell: shell, executable: path ?? args.path, argv: args.argv, started: start(info),
                executableDeleted: path == nil, home: value("HOME", in: args.env),
                configDir: value("CLAUDE_CONFIG_DIR", in: args.env), runsCommands: runsCommands(pid))
        }
        return found
        #endif
    }

    /// Whether this process runs an older version than the one installed now.
    static func check(_ agent: RunningAgent, kind: AgentKind) -> OutdatedAgent? {
        let files = FileManager.default
        func resolved(_ path: String) -> String? {
            files.fileExists(atPath: path) ? URL(fileURLWithPath: path).resolvingSymlinksInPath().path : nil
        }
        let keeps = AgentUpdateRules.resumeLine(kind: kind, id: "x", agent: agent) != nil
        func outdated(_ running: String?, _ installed: String?) -> OutdatedAgent {
            OutdatedAgent(kind: kind, running: running, installed: installed, keepsOptions: keeps)
        }
        let bin = ((agent.home ?? NSHomeDirectory()) as NSString).appendingPathComponent(".local/bin")
        if let running = AgentUpdateRules.nativeVersion(executable: agent.executable) {
            let folder = (agent.executable as NSString).deletingLastPathComponent
            let installed = AgentUpdateRules.installedNative(
                folder: resolved(folder) ?? folder, launcher: resolved(bin + "/claude"),
                versions: (try? files.contentsOfDirectory(atPath: folder)) ?? [])
            guard let installed, Semver.isNewer(installed, than: running) else { return nil }
            return outdated(running, installed)
        }
        // Cursor's installer adds a version folder and moves the launcher, as Claude's does.
        if kind == .cursor, let launcher = resolved(bin + "/cursor-agent"),
           let running = AgentUpdateRules.versionFolder(in: agent.executable, of: "cursor-agent"),
           let installed = AgentUpdateRules.versionFolder(in: launcher, of: "cursor-agent") {
            return running == installed ? nil : outdated(running, installed)
        }
        guard let program = AgentUpdateRules.program(of: agent) else { return nil }
        // An executable that is gone was replaced by an update — if what launched it is still
        // there to launch the new one.
        if agent.executableDeleted, program == agent.executable {
            return resolved(program).map { outdated(nil, packageVersion(near: $0)) }
        }
        guard let file = resolved(program) else { return nil }
        let modified = (try? files.attributesOfItem(atPath: file))?[.modificationDate] as? Date
        return AgentUpdateRules.replaced(modified: modified, started: agent.started)
            ? outdated(nil, packageVersion(near: file)) : nil
    }

    /// Whether this very process still runs (its number may belong to another one by now).
    static func isAlive(_ agent: RunningAgent) -> Bool {
        #if os(Linux)
        return false
        #else
        guard let info = info(of: agent.pid), info.pbi_status != UInt32(SZOMB) else { return false }
        return start(info) == agent.started
        #endif
    }

    /// Whether a shell is at its prompt: it is itself in the foreground of its terminal.
    static func isAtPrompt(shell pid: pid_t) -> Bool {
        #if os(Linux)
        return false
        #else
        return info(of: pid).map(isInForeground) ?? false
        #endif
    }

    /// The version in the `package.json` of the npm package a program belongs to.
    static func packageVersion(near program: String) -> String? {
        guard program.contains("/node_modules/") else { return nil }
        var folder = (program as NSString).deletingLastPathComponent
        for _ in 0..<6 {
            let manifest = (folder as NSString).appendingPathComponent("package.json")
            if let data = FileManager.default.contents(atPath: manifest),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let version = object["version"] as? String {
                return version
            }
            let parent = (folder as NSString).deletingLastPathComponent
            if parent == folder || (parent as NSString).lastPathComponent == "node_modules" { break }
            folder = parent
        }
        return nil
    }

    private static func value(_ name: String, in environment: [String]) -> String? {
        environment.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }
    }

    #if !os(Linux)
    private static func info(of pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private static func isInForeground(_ info: proc_bsdinfo) -> Bool {
        info.e_tdev != UInt32.max && info.e_tdev != 0 && info.pbi_pgid == info.e_tpgid
    }

    private static func start(_ info: proc_bsdinfo) -> Date {
        Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }

    /// Claude runs each shell command as a child that sources its shell snapshot. An idle Claude
    /// with one runs it in the background — known here also right after a start of the app, when
    /// no hook has told yet.
    private static func runsCommands(_ pid: pid_t) -> Bool {
        var children = [pid_t](repeating: 0, count: 256)
        let count = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<pid_t>.size))
        return children.prefix(max(0, Int(count))).contains { child in
            child > 0 && ClaudeProcess.arguments(of: child)?.argv.contains { $0.contains("/shell-snapshots/") } == true
        }
    }
    #endif
}
