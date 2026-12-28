import XCTest
@testable import Planchette

final class AgentUpdateRulesTests: XCTestCase {
    private let native = "/Users/x/.local/share/claude/versions/2.1.323"
    private let folder = "/Users/x/.local/share/claude/versions"
    private let node = "/opt/homebrew/bin/node"
    private let start = Date(timeIntervalSince1970: 1_000)

    private func agent(_ executable: String, _ argv: [String], config: String? = nil) -> RunningAgent {
        RunningAgent(pid: 1, executable: executable, argv: argv, started: start, configDir: config)
    }

    // MARK: Which process is the agent

    func testAgentsAreKnownByNameScriptOrPackage() {
        let yes: [(AgentKind, String, [String])] = [
            (.claude, native, ["claude"]),
            (.claude, native, ["claude", "--resume", "abc"]),
            (.claude, native, ["2.1.323"]),
            (.claude, "/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe", ["claude"]),
            (.claude, node, ["node", "/lib/node_modules/@anthropic-ai/claude-code/cli.js"]),
            (.gemini, node, ["node", "/opt/homebrew/bin/gemini"]),
            (.gemini, node, ["node", "--max-old-space-size=8192", "/lib/node_modules/@google/gemini-cli/dist/index.js"]),
            (.codex, "/opt/homebrew/bin/codex", ["codex"]),
            (.vibe, "/Library/Python.app/Contents/MacOS/Python", ["/venv/bin/python3", "/Users/x/.local/bin/vibe"]),
            (.kimi, "/x/kimi-code", ["kimi"]),
        ]
        for (kind, executable, argv) in yes {
            XCTAssertTrue(AgentUpdateRules.isAgent(kind, executable: executable, argv: argv), "\(argv)")
            XCTAssertTrue(AgentUpdateRules.mayBeAgent(executable: executable), executable)
        }
        let no: [(AgentKind, String, [String])] = [
            (.gemini, node, ["node", "/Users/x/mcp/server.js"]),
            (.claude, node, ["node", "/opt/homebrew/bin/gemini"]),
            (.claude, "/bin/zsh", ["-zsh"]),
            (.none, native, ["claude"]),
        ]
        for (kind, executable, argv) in no {
            XCTAssertFalse(AgentUpdateRules.isAgent(kind, executable: executable, argv: argv), "\(argv)")
        }
        XCTAssertFalse(AgentUpdateRules.mayBeAgent(executable: "/bin/zsh"))
    }

    /// Seen on a Mac: Claude's daemon and the hosts of its background sessions carry the
    /// variables of the terminal that first started them. Ending them ends other sessions.
    func testClaudesOwnHelpersAreNotTheAgent() {
        for argv in [
            ["/Users/x/.local/bin/claude", "daemon", "run", "--first-version=2.1.353"],
            ["claude bg-pty-host", "--bg-pty-host", "/tmp/a.sock"], ["claude bg-spare", "--bg-spare", "/tmp/b.sock"],
            ["claude", "bg-spare", "--bg-spare", "/tmp/b.sock"],
            ["/Users/x/.local/bin/claude", "attach", "79679d8c"], ["claude", "-p", "hi"], ["claude", "--model", "opus", "--print"],
            ["claude", "mcp", "serve"], ["ugrep", "-G", "foo"],
        ] {
            XCTAssertFalse(AgentUpdateRules.isAgent(.claude, executable: native, argv: argv), "\(argv)")
            XCTAssertFalse(ClaudeProcess.isClaude(argv), "sleep must not end it either: \(argv)")
        }
    }

    func testOnlyTheTerminalsOwnMultiplexerCounts() {
        func owns(_ env: [String], durable: Bool) -> Bool {
            AgentUpdateRules.ownsPane(environment: env, durable: durable, serverName: "planchette")
        }
        XCTAssertTrue(owns(["TERM=x"], durable: false))
        XCTAssertFalse(owns(["TMUX=/tmp/tmux-501/default,1,0"], durable: false))
        XCTAssertTrue(owns(["TMUX=/tmp/tmux-501/planchette,1,0"], durable: true))
        XCTAssertFalse(owns(["TMUX=/tmp/tmux-501/default,1,0"], durable: true))
        XCTAssertFalse(owns(["STY=1.x"], durable: false))
    }

    // MARK: Which version

    func testVersionsFromPaths() {
        XCTAssertEqual(AgentUpdateRules.nativeVersion(executable: native), "2.1.323")
        XCTAssertNil(AgentUpdateRules.nativeVersion(executable: "/opt/thing/versions/1.2.3"))
        XCTAssertEqual(AgentUpdateRules.versionFolder(
            in: "/x/cursor-agent/versions/2026.1.2-abc/node", of: "cursor-agent"), "2026.1.2-abc")
        XCTAssertEqual(AgentUpdateRules.newest(["2.1.9", "2.1.10", "2.1.11.tmp", ".lock"]), "2.1.10")
        XCTAssertNil(AgentUpdateRules.newest(["latest", ""]))
    }

    func testTheLauncherDecidesWhatIsInstalled() {
        let versions = ["2.1.320", "2.1.330"]
        func installed(_ launcher: String?) -> String? {
            AgentUpdateRules.installedNative(folder: folder, launcher: launcher, versions: versions)
        }
        XCTAssertEqual(installed("\(folder)/2.1.320"), "2.1.320", "pinned")
        XCTAssertEqual(installed(nil), "2.1.330", "no launcher: the newest file")
        XCTAssertNil(installed("/opt/homebrew/Caskroom/claude/2.2/claude"), "a restart would start another install")
    }

    func testAFileWrittenAfterTheStartIsAnUpdate() {
        XCTAssertTrue(AgentUpdateRules.replaced(modified: start + 3600, started: start))
        XCTAssertFalse(AgentUpdateRules.replaced(modified: start + 1, started: start))
        XCTAssertFalse(AgentUpdateRules.replaced(modified: start - 60, started: start))
        XCTAssertFalse(AgentUpdateRules.replaced(modified: start + 3600, started: nil))
        XCTAssertEqual(AgentUpdateRules.program(of: agent(node, ["node", "--flag", "/x/gemini"])), "/x/gemini")
        XCTAssertNil(AgentUpdateRules.program(of: agent(node, ["node", "cli.js"])))
        XCTAssertEqual(AgentUpdateRules.program(of: agent("/x/codex", ["codex"])), "/x/codex")
    }

    // MARK: When, and with which line

    func testARestartNeverCostsWorkOrTheConversation() {
        func readiness(_ state: AttentionState, kind: AgentKind = .claude, id: String? = "0b7e-1", transcript: Bool = true,
                       options: Bool = true, background: Bool = false) -> AgentUpdateEntry.Readiness {
            AgentUpdateRules.readiness(kind: kind, resumeID: id, hasTranscript: transcript, keepsOptions: options,
                                       state: state, hasBackgroundWork: background)
        }
        for state in [AttentionState.free, .ready, .error] { XCTAssertEqual(readiness(state), .now) }
        for state in [AttentionState.running, .waiting] { XCTAssertEqual(readiness(state), .whenIdle) }
        XCTAssertEqual(readiness(.free, background: true), .whenIdle)
        XCTAssertEqual(readiness(.free, id: nil), .byHand)
        XCTAssertEqual(readiness(.free, id: "id; rm -rf ~"), .byHand)
        XCTAssertEqual(readiness(.free, transcript: false), .byHand, "--resume would open the picker")
        XCTAssertEqual(readiness(.free, options: false), .byHand)
        XCTAssertEqual(readiness(.free, kind: .vibe), .byHand)
        XCTAssertEqual(readiness(.free, kind: .gemini, transcript: false), .now)
    }

    func testTheResumeKeepsTheOptions() {
        func line(_ arguments: [String], config: String? = nil) -> String? {
            AgentUpdateRules.resumeLine(kind: .claude, id: "new-id", agent: agent(native, ["claude"] + arguments, config: config))
        }
        XCTAssertEqual(line([]), "claude --resume new-id")
        XCTAssertEqual(line(["--resume", "old", "--model", "opus"]), "claude --resume new-id --model opus")
        XCTAssertEqual(line(["-c", "--dangerously-skip-permissions", "fix the bug"]),
                       "claude --resume new-id --dangerously-skip-permissions")
        XCTAssertEqual(line(["--add-dir", "/a b", "/it's", "--permission-mode=plan"]),
                       "claude --resume new-id --add-dir '/a b' '/it'\\''s' --permission-mode=plan")
        XCTAssertEqual(line(["--append-system-prompt", "$(rm x)"]), "claude --resume new-id --append-system-prompt '$(rm x)'")
        XCTAssertEqual(line([], config: "/x/.claude work"), "CLAUDE_CONFIG_DIR='/x/.claude work' claude --resume new-id")
        XCTAssertNil(line(["--brand-new-option"]), "unknown: left to the user")
        XCTAssertNil(line(["--system-prompt", "two\nlines"]), "a line break would submit")
        XCTAssertNil(line(["--model"]))
    }

    func testOtherAgentsResumeOnlyWhenStartedPlainly() {
        func line(_ kind: AgentKind, _ argv: [String]) -> String? {
            AgentUpdateRules.resumeLine(kind: kind, id: "abc", agent: agent(node, ["node", "/x/bin/\(kind.processNames[0])"] + argv))
        }
        XCTAssertEqual(line(.gemini, []), "gemini --resume abc")
        XCTAssertEqual(line(.gemini, ["--resume", "old"]), "gemini --resume abc")
        XCTAssertEqual(line(.cursor, ["--resume=old"]), "cursor-agent --resume=abc")
        XCTAssertNil(line(.gemini, ["--yolo"]))
    }

    // MARK: Claude's prompt box

    private func screen(_ box: String, footer: String = "? for shortcuts") -> String {
        "❯ an old prompt\n⏺ answer\n────────\n\(box)\n────────\n  \(footer)\n\n\n"
    }

    func testThePromptBox() {
        let esc = "\u{1B}"
        let cases: [(String, AgentUpdateRules.PromptBox)] = [
            (screen("❯\u{A0}"), .empty),
            (screen("❯ Try \"fix lint\""), .empty),
            (screen("❯ fix the"), .draft),
            (screen("❯ \n  second line only"), .draft),
            (screen("\(esc)[39m❯\u{A0}\(esc)[2mcommit this\(esc)[0m"), .empty),
            (screen("\(esc)[39m❯\u{A0}\(esc)[7mc\(esc)[27m\(esc)[2mommit this\(esc)[0m"), .empty),
            (screen("\(esc)[39m❯\u{A0}\(esc)[38;5;246mcommit this\(esc)[39m"), .empty),
            (screen("\(esc)[39m❯\u{A0}commit \(esc)[7mt\(esc)[27mhis"), .draft),
            (screen("\(esc)[39m❯\u{A0}x\(esc)[7m \(esc)[27m"), .draft),
            (screen("❯\u{A0}", footer: "esc to interrupt"), .working),
            ("just a shell\n$ ", .unknown), ("", .unknown),
            ("Do you want to proceed?\n❯ 1. Yes\n  2. No\n", .unknown),
        ]
        for (text, expected) in cases { XCTAssertEqual(AgentUpdateRules.promptBox(in: text), expected, text) }
    }

    func testTheHeadingSpansTheOldestAndTheNewest() {
        let span = AgentUpdateRules.versionSpan([
            OutdatedAgent(kind: .claude, running: "2.1.320", installed: "2.1.330"),
            OutdatedAgent(kind: .claude, running: "2.1.9", installed: "2.1.331"),
            OutdatedAgent(kind: .claude, running: nil, installed: nil),
        ])
        XCTAssertEqual(span.running, "2.1.9")
        XCTAssertEqual(span.installed, "2.1.331")
    }
}

/// One restart, step by step: the line is typed only once the old agent is gone and the shell
/// has its prompt back.
final class AgentRestartTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)
    private func agent(_ pid: pid_t) -> RunningAgent { RunningAgent(pid: pid, executable: "/x/claude", argv: ["claude"]) }
    private func restart() -> AgentRestart {
        AgentRestart(kind: .claude, resumeID: "a", line: "claude --resume a", agent: agent(1), signalledAt: t0)
    }

    func testTheUsualWay() {
        var r = restart()
        XCTAssertEqual(r.step(alive: true, shellAtPrompt: false, next: agent(1), hookSeen: false, now: t0 + 1), .wait)
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: true, next: nil, hookSeen: false, now: t0 + 2), .wait)
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: true, next: nil, hookSeen: false, now: t0 + 3), .type)
        r.typedAt = t0 + 3
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: true, next: nil, hookSeen: false, now: t0 + 4), .wait)
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: false, next: agent(2), hookSeen: false, now: t0 + 5), .done)
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: false, next: nil, hookSeen: true, now: t0 + 5), .done)
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: true, next: nil, hookSeen: false, now: t0 + 60), .didNotStart)
    }

    func testASlowEndIsWaitedFor() {
        var r = restart()
        XCTAssertEqual(r.step(alive: true, shellAtPrompt: false, next: nil, hookSeen: false, now: t0 + 30), .wait)
        XCTAssertEqual(r.step(alive: true, shellAtPrompt: false, next: nil, hookSeen: false, now: t0 + 61), .didNotEnd)
    }

    /// `claude; npm run dev`: the dev server is in front now, and nothing may be typed into it.
    func testNothingIsTypedIntoAnotherProgram() {
        var r = restart()
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: true, next: nil, hookSeen: false, now: t0 + 1), .wait)
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: false, next: nil, hookSeen: false, now: t0 + 2), .wait)
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: true, next: nil, hookSeen: false, now: t0 + 3), .wait, "twice in a row")
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: false, next: nil, hookSeen: false, now: t0 + 20), .noPrompt)
    }

    /// `claude --resume a || claude --resume || claude`, the line of an older Planchette.
    func testTheNextClaudeOfAChainIsEndedTooButNotForever() {
        var r = restart()
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: false, next: agent(2), hookSeen: false, now: t0 + 1), .signalNext)
        r.agent = agent(2); r.signals = AgentRestart.maxSignals; r.endedAt = nil
        XCTAssertEqual(r.step(alive: false, shellAtPrompt: false, next: agent(3), hookSeen: false, now: t0 + 2), .wait)
    }
}

/// The process and file reading, on real files.
final class AgentProcessTests: XCTestCase {
    private var root: URL!
    private let files = FileManager.default

    override func setUpWithError() throws {
        root = files.temporaryDirectory.appendingPathComponent("agent-update-\(UUID())").resolvingSymlinksInPath()
        try files.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? files.removeItem(at: root) }

    private func write(_ path: String, _ text: String = "x", modified: Date? = nil) throws -> String {
        let url = root.appendingPathComponent(path)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        if let modified { try files.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url.path
    }

    func testNativeClaudeFollowsTheLauncherLink() throws {
        let old = try write(".local/share/claude/versions/2.1.1")
        _ = try write(".local/share/claude/versions/2.1.2")
        let launcher = root.appendingPathComponent(".local/bin/claude").path
        try files.createDirectory(atPath: (launcher as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let agent = RunningAgent(pid: 1, executable: old, argv: ["claude"], started: Date(), home: root.path)
        // A relative link, as well as an absolute one.
        for (target, installed) in [("../share/claude/versions/2.1.2", "2.1.2"), (old, nil)] as [(String, String?)] {
            try? files.removeItem(atPath: launcher)
            try files.createSymbolicLink(atPath: launcher, withDestinationPath: target)
            XCTAssertEqual(AgentProcess.check(agent, kind: .claude)?.installed, installed, target)
        }
    }

    func testAnNpmAgentWithItsVersion() throws {
        let start = Date(timeIntervalSinceNow: -1000)
        let script = try write("lib/node_modules/@google/gemini-cli/dist/index.js", modified: start - 100)
        _ = try write("lib/node_modules/@google/gemini-cli/package.json", #"{"version":"0.9.1"}"#)
        let agent = RunningAgent(pid: 1, executable: "/opt/homebrew/bin/node", argv: ["node", script], started: start)
        XCTAssertNil(AgentProcess.check(agent, kind: .gemini))
        try files.setAttributes([.modificationDate: start + 100], ofItemAtPath: script)
        XCTAssertEqual(AgentProcess.check(agent, kind: .gemini), OutdatedAgent(kind: .gemini, running: nil, installed: "0.9.1"))
        try files.removeItem(atPath: script)
        XCTAssertNil(AgentProcess.check(agent, kind: .gemini), "uninstalled: nothing to start again")
    }

    func testADeletedExecutableIsOutdatedWhileItsLauncherIsThere() throws {
        let launcher = try write("bin/codex")
        var agent = RunningAgent(pid: 1, executable: launcher, argv: ["codex"], started: Date(), executableDeleted: true)
        XCTAssertNotNil(AgentProcess.check(agent, kind: .codex))
        agent.executable = root.path + "/gone/codex"
        XCTAssertNil(AgentProcess.check(agent, kind: .codex))
    }

    func testAnUnknownTerminalHasNoAgent() {
        XCTAssertTrue(AgentProcess.sweep([UUID(): .init(kind: .claude, durable: false)]).isEmpty)
    }

    func testAProcessIsKnownByItsStart() {
        let me = RunningAgent(pid: getpid(), executable: "", argv: [], started: Date(timeIntervalSince1970: 1))
        XCTAssertFalse(AgentProcess.isAlive(me), "the number belongs to another process now")
    }
}

final class AgentUpdateAPITests: XCTestCase {
    func testAnEntryAsData() {
        let id = UUID()
        func entry(_ outdated: OutdatedAgent, _ stage: AgentUpdateEntry.Stage) -> [String: Any] {
            ControlAPI.describeAgentUpdate(AgentUpdateEntry(id: id, name: "api", outdated: outdated, readiness: .whenIdle, stage: stage))
        }
        let known = entry(OutdatedAgent(kind: .claude, running: "2.1.1", installed: "2.1.2"), .waitingForPrompt)
        XCTAssertEqual(known as NSDictionary, [
            "id": id.uuidString, "name": "api", "agent": "claude", "running": "2.1.1", "installed": "2.1.2",
            "readiness": "when_idle", "stage": "waiting_for_prompt"] as NSDictionary)
        let unknown = entry(OutdatedAgent(kind: .gemini, running: nil, installed: nil), .offered)
        XCTAssertNil(unknown["running"])
        XCTAssertNil(unknown["installed"])
    }

    /// An id that names nothing must never be read as "all".
    func testRestartRefusesABadID() throws {
        for arguments: [String: Any] in [["id": "nonsense"], ["id": 7], ["force": true]] {
            XCTAssertThrowsError(try ControlAPI.restartTarget(arguments).get(), "\(arguments)")
        }
        let id = UUID()
        XCTAssertEqual(try ControlAPI.restartTarget(["id": id.uuidString, "force": true]).get(), id)
        XCTAssertNil(try ControlAPI.restartTarget([:]).get())
    }
}
