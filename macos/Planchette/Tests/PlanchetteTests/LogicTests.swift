import XCTest
import SwiftUI
@testable import Planchette

final class SemverTests: XCTestCase {
    func testNewerMajorMinorPatch() {
        XCTAssertTrue(Semver.isNewer("1.2.0", than: "1.1.9"))
        XCTAssertTrue(Semver.isNewer("2.0.0", than: "1.9.9"))
        XCTAssertTrue(Semver.isNewer("1.0.1", than: "1.0.0"))
    }

    func testNotNewerWhenEqualOrOlder() {
        XCTAssertFalse(Semver.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertFalse(Semver.isNewer("1.0.0", than: "1.0.1"))
        XCTAssertFalse(Semver.isNewer("1.2.0", than: "1.10.0"))
    }

    func testIgnoresLeadingVAndPrerelease() {
        XCTAssertTrue(Semver.isNewer("v1.1.0", than: "1.0.0"))
        XCTAssertFalse(Semver.isNewer("1.0.0-dev", than: "1.0.0"))
    }

    func testDifferentComponentCounts() {
        XCTAssertTrue(Semver.isNewer("1.1", than: "1.0.9"))
        XCTAssertFalse(Semver.isNewer("1.0", than: "1.0.0"))
    }
}

final class TitlesTests: XCTestCase {
    func testShortPathTakesLastTwoComponents() {
        XCTAssertEqual(Titles.shortPath("/Users/x/development/sandbox/planchette"), "sandbox/planchette")
        XCTAssertEqual(Titles.shortPath("/one"), "one")
    }

    func testTicketExtractedFromGitBranch() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("planchette-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "ref: refs/heads/marcello/feat/ABC-4213-cool-thing\n"
            .write(to: dir.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertEqual(Titles.ticket(forDirectory: dir.path), "ABC-4213")
    }

    func testNoTicketForPlainBranch() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("planchette-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "ref: refs/heads/main\n"
            .write(to: dir.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertNil(Titles.ticket(forDirectory: dir.path))
    }
}

// MARK: "What's new" in the update dialog (parsed off the release body)

final class ReleaseNotesTests: XCTestCase {
    private let body = """
    ### Added
    - **Terminals name themselves.** A tab is now called `ABC-1902 · Add the
      switch`: the ticket of its checkout plus the task you last sent it.
      - a nested detail that belongs to this entry
    - **A folder is a page, not just a box** — click it and the main area shows
      what is inside.

    ### Fixed
    - A project row's click and its drag no longer fight over the gesture. See
      [the PR](https://github.com/x/y/pull/7) for why.
    """

    func testTakesTheBoldLeadInAsTheTitle() {
        let entries = ReleaseNotes.entries(from: body)
        XCTAssertEqual(entries.first?.title, "Terminals name themselves")
        XCTAssertEqual(entries[1].title, "A folder is a page, not just a box")
    }

    // A plain bullet has no bold lead-in: its first sentence is the title.
    func testFallsBackToTheFirstSentence() {
        let entries = ReleaseNotes.entries(from: body)
        XCTAssertEqual(entries[2].title, "A project row's click and its drag no longer fight over the…")
    }

    // A heading is no entry, but it names the kind of change under it.
    func testHeadingsAreNotEntriesButNameTheirSection() {
        let entries = ReleaseNotes.entries(from: body)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.map(\.section), ["Added", "Added", "Fixed"])
        XCTAssertEqual(entries.map(\.id), [0, 1, 2])
    }

    // What a point opens to: everything after its headline, the lines of one
    // paragraph joined, a bullet inside the entry kept on its own line.
    func testTheDetailIsTheRestOfTheEntry() {
        let entries = ReleaseNotes.entries(from: body)
        XCTAssertEqual(
            entries[0].detail,
            "A tab is now called ABC-1902 · Add the switch: the ticket of its checkout plus the task you last sent it.\n• a nested detail that belongs to this entry")
        XCTAssertEqual(entries[1].detail, "click it and the main area shows what is inside.")
    }

    // Without a bold lead-in the headline is only a cut-short first sentence, so the
    // text is the whole entry.
    func testAPlainEntryOpensToItsWholeText() {
        let entries = ReleaseNotes.entries(from: body)
        XCTAssertEqual(entries[2].detail, "A project row's click and its drag no longer fight over the gesture. See the PR for why.")
    }

    func testAnEntryThatIsOnlyAHeadlineHasNothingToOpen() {
        let entries = ReleaseNotes.entries(from: "- **Small fix.**\n- **Other.** With text.")
        XCTAssertEqual(entries.map(\.detail), ["", "With text."])
    }

    // Every entry is listed — the dialog scrolls instead of cutting the list.
    func testKeepsEveryEntry() {
        let long = (1...9).map { "- **Entry \($0).** Details \($0)." }.joined(separator: "\n")
        let entries = ReleaseNotes.entries(from: long)
        XCTAssertEqual(entries.count, 9)
        XCTAssertEqual(entries.last?.title, "Entry 9")
        XCTAssertEqual(entries.last?.detail, "Details 9.")
    }

    func testMarkdownIsNotReadOutAsPunctuation() {
        let code = ReleaseNotes.entries(from: "- **A `code` name.** rest of **bold** text")
        XCTAssertEqual(code.first?.title, "A code name")
        XCTAssertEqual(code.first?.detail, "rest of bold text")
        let link = ReleaseNotes.entries(from: "- Fixed [the thing](http://x/y) at last.")
        XCTAssertEqual(link.first?.title, "Fixed the thing at last")
    }

    // Text that is not indented and not a bullet is not part of the entry above it.
    func testAnUnindentedLineEndsTheEntry() {
        let entries = ReleaseNotes.entries(from: "- **A.** one\nstray line\n- **B.** two")
        XCTAssertEqual(entries.map(\.detail), ["one", "two"])
    }

    // The release's own `##` heading is not a kind of change.
    func testTheReleaseHeadingIsNotASection() {
        let entries = ReleaseNotes.entries(from: "## [0.3.0] — 2026-10-16\n- **First.** x\n### Fixed\n- **Second.** y")
        XCTAssertEqual(entries.map(\.section), [nil, "Fixed"])
    }

    // A release published by hand may have no list at all — then the dialog must
    // show no "What's new" block, not an empty one.
    func testNoBulletsMeansNoEntries() {
        XCTAssertTrue(ReleaseNotes.entries(from: "Stable release 0.2.16.").isEmpty)
    }
}

final class UpdateSecurityTests: XCTestCase {
    func testTrustedGitHubDownloads() {
        XCTAssertTrue(UpdateService.isTrustedDownload(URL(string: "https://github.com/marcello-a/Planchette/releases/download/v1/Planchette.dmg")!))
        XCTAssertTrue(UpdateService.isTrustedDownload(URL(string: "https://objects.githubusercontent.com/x/y.dmg")!))
    }

    func testRejectsUntrustedOrInsecureDownloads() {
        XCTAssertFalse(UpdateService.isTrustedDownload(URL(string: "http://github.com/x.dmg")!))       // not https
        XCTAssertFalse(UpdateService.isTrustedDownload(URL(string: "https://evil.example.com/x.dmg")!))
        XCTAssertFalse(UpdateService.isTrustedDownload(URL(string: "https://github.com.evil.com/x")!)) // suffix spoof
        XCTAssertFalse(UpdateService.isTrustedDownload(URL(string: "file:///etc/passwd")!))
    }
}

final class AttentionStateTests: XCTestCase {
    func testNeedsAttention() {
        XCTAssertTrue(AttentionState.waiting.needsAttention)
        XCTAssertTrue(AttentionState.error.needsAttention)
        XCTAssertFalse(AttentionState.running.needsAttention)
        XCTAssertFalse(AttentionState.ready.needsAttention)
    }

    func testDecodesLegacyRawValues() throws {
        func decode(_ raw: String) throws -> AttentionState {
            try JSONDecoder().decode(AttentionState.self, from: Data("\"\(raw)\"".utf8))
        }
        // v0.1.x values migrate to the new color-system states.
        XCTAssertEqual(try decode("working"), .running)
        XCTAssertEqual(try decode("asking"), .waiting)
        XCTAssertEqual(try decode("done"), .ready)
        XCTAssertEqual(try decode("free"), .free)
        // New values round-trip; unknown falls back to free (idle).
        XCTAssertEqual(try decode("error"), .error)
        XCTAssertEqual(try decode("bogus"), .free)
    }
}

final class SplitLayoutTests: XCTestCase {
    let a = UUID(), b = UUID(), c = UUID()

    func testSplitLeafRightMakesRow() {
        let layout = SplitLayout.leaf(a).splitting(a, with: b, edge: .right).normalized()
        XCTAssertEqual(layout, .row([.leaf(a), .leaf(b)]))
    }

    func testSplitLeafTopMakesColumnNewFirst() {
        let layout = SplitLayout.leaf(a).splitting(a, with: b, edge: .top).normalized()
        XCTAssertEqual(layout, .column([.leaf(b), .leaf(a)]))
    }

    func testNormalizeFlattensNestedSameAxis() {
        let nested = SplitLayout.row([.leaf(a), .row([.leaf(b), .leaf(c)])])
        XCTAssertEqual(nested.normalized(), .row([.leaf(a), .leaf(b), .leaf(c)]))
    }

    func testRemovingLeafCollapsesSingleton() {
        let layout = SplitLayout.row([.leaf(a), .leaf(b)])
        XCTAssertEqual(layout.removingLeaf(a), .leaf(b))
    }

    func testSyncedAddsAndRemoves() {
        let layout = SplitLayout.row([.leaf(a), .leaf(b)])
        let synced = layout.synced(to: [a, c])   // drop b, add c
        XCTAssertEqual(Set(synced.leaves), [a, c])
    }

    func testDropWhereAlreadyPresentIsNoOp() {
        // row([a,b]) → drop b on a's RIGHT edge → still row([a,b]) (no change).
        let current = SplitLayout.row([.leaf(a), .leaf(b)]).normalized()
        let removed = current.removingLeaf(b) ?? .leaf(a)
        let result = removed.splitting(a, with: b, edge: .right).normalized()
        XCTAssertEqual(result, current, "dropping a pane where it already sits must be a no-op")
        // …but dropping b on a's LEFT edge does change it.
        let changed = (current.removingLeaf(b) ?? .leaf(a))
            .splitting(a, with: b, edge: .left).normalized()
        XCTAssertNotEqual(changed, current)
    }

    func testMoveAcrossTree() {
        // a | b  →  drop a below b  →  b over a in one column
        let start = SplitLayout.row([.leaf(a), .leaf(b)])
        let moved = (start.removingLeaf(a) ?? .leaf(b))
            .splitting(b, with: a, edge: .bottom).normalized()
        XCTAssertEqual(moved, .column([.leaf(b), .leaf(a)]))
    }
}

final class ShellEscapeTests: XCTestCase {
    // Dropped file paths must arrive at the prompt in one piece.
    func testEscapesShellSensitiveCharacters() {
        XCTAssertEqual(Shell.escape("/tmp/my file.png"), "/tmp/my\\ file.png")
        XCTAssertEqual(Shell.escape("/a/(b)/c'd\"e"), "/a/\\(b\\)/c\\'d\\\"e")
        XCTAssertEqual(Shell.escape("plain/path.png"), "plain/path.png")
        XCTAssertEqual(Shell.escape("a$b`c!d"), "a\\$b\\`c\\!d")
    }
}

final class ControlAPITests: XCTestCase {
    // Hook events and control requests share one socket: a hook payload must
    // never be mistaken for a command.
    func testHookPayloadsAreNotRequests() {
        XCTAssertNil(ControlAPI.parse(["planchette_session": "x", "event": [:]]))
        XCTAssertNil(ControlAPI.parse([:]))
    }

    func testParsesKnownCommandAndKeepsArguments() throws {
        let parsed = ControlAPI.parse([
            "planchette_request": "session.prompt",
            "id": "11111111-2222-3333-4444-555555555555",
            "text": "go",
            "submit": false,
        ])
        guard case .success(let request) = try XCTUnwrap(parsed) else {
            return XCTFail("expected a parsed request")
        }
        XCTAssertEqual(request.command, .sessionPrompt)
        XCTAssertEqual(request.string("text"), "go")
        XCTAssertEqual(request.bool("submit"), false)
        XCTAssertNotNil(request.uuid("id"))
        // The command name itself is not an argument.
        XCTAssertNil(request.string("planchette_request"))
    }

    // An unknown command must say what *is* known: the caller is a shell script.
    func testUnknownCommandListsTheSurface() throws {
        guard case .failure(let failure) = try XCTUnwrap(
            ControlAPI.parse(["planchette_request": "session.frobnicate"]))
        else { return XCTFail("expected a failure") }
        XCTAssertTrue(failure.message.contains("session.frobnicate"))
        for command in ControlAPI.Command.allCases {
            XCTAssertTrue(
                failure.message.contains(command.rawValue), "should list \(command.rawValue)")
        }
    }

    func testResponsesAreAlwaysDecodableJSONWithOK() throws {
        for data in [
            ControlAPI.encode(ok: true, result: ["sessions": []]),
            ControlAPI.encode(ok: false, error: "nope"),
        ] {
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            XCTAssertNotNil(object?["ok"] as? Bool)
        }
        let failure = try XCTUnwrap(
            JSONSerialization.jsonObject(with: ControlAPI.encode(ok: false, error: "nope"))
                as? [String: Any])
        XCTAssertEqual(failure["error"] as? String, "nope")
        XCTAssertEqual(failure["ok"] as? Bool, false)
    }

    // Values JSONSerialization would choke on must not produce invalid output.
    func testUnencodableResultStillYieldsValidJSON() throws {
        let data = ControlAPI.encode(ok: true, result: ["bad": Double.nan])
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(object?["ok"] as? Bool, false)
    }

    func testUUIDArgumentsRejectGarbage() {
        guard case .success(let request)? = ControlAPI.parse([
            "planchette_request": "session.get", "id": "not-a-uuid",
        ]) else { return XCTFail("expected a parsed request") }
        XCTAssertNil(request.uuid("id"))
    }
}

final class SeenTrackingTests: XCTestCase {
    // "ready" means a turn ended at some point; unseen ready is the honest
    // answer to "what is waiting for my review?".
    func testSessionsStartSeen() {
        let session = TerminalSession(groupID: UUID(), workingDirectory: "/tmp")
        XCTAssertTrue(session.seen, "a fresh terminal has nothing unreviewed")
    }

    // Older state has no flag: it must not all show up as unreviewed work.
    func testDecodingOlderStateDefaultsToSeen() throws {
        let json = """
            {"id":"\(UUID().uuidString)","groupID":"\(UUID().uuidString)",
             "workingDirectory":"/tmp","state":"ready"}
            """
        let session = try JSONDecoder().decode(TerminalSession.self, from: Data(json.utf8))
        XCTAssertTrue(session.seen)
        XCTAssertEqual(session.state, .ready)
    }

    func testSeenRoundTrips() throws {
        var session = TerminalSession(groupID: UUID(), workingDirectory: "/tmp")
        session.seen = false
        let data = try JSONEncoder().encode(session)
        XCTAssertFalse(try JSONDecoder().decode(TerminalSession.self, from: data).seen)
    }

    // Which states are a report you can have read: a question, an error, a
    // finished turn. Starting work is not news, and neither is idleness.
    func testOnlyReportsCanBeUnread() {
        XCTAssertTrue(AttentionState.ready.isReport)
        XCTAssertTrue(AttentionState.waiting.isReport)
        XCTAssertTrue(AttentionState.error.isReport)
        XCTAssertFalse(AttentionState.running.isReport)
        XCTAssertFalse(AttentionState.free.isReport)
    }
}

final class DurableTests: XCTestCase {
    // A GUI app's PATH has no Homebrew, so tmux is looked up by absolute path.
    // Order matters: the first hit wins, Homebrew before a system tmux.
    func testPicksFirstExecutableCandidate() {
        let found = Durable.tmuxPath(
            searching: ["/opt/homebrew/bin/tmux", "/usr/bin/tmux"],
            isExecutable: { $0 == "/usr/bin/tmux" })
        XCTAssertEqual(found, "/usr/bin/tmux")

        let both = Durable.tmuxPath(
            searching: ["/opt/homebrew/bin/tmux", "/usr/bin/tmux"],
            isExecutable: { _ in true })
        XCTAssertEqual(both, "/opt/homebrew/bin/tmux")
    }

    func testNoTmuxAnywhereIsNotAnError() {
        XCTAssertNil(Durable.tmuxPath(searching: ["/nope"], isExecutable: { _ in false }))
    }

    // Re-attach only works because the name is derived from the persisted id:
    // same terminal, same name, across any number of app restarts.
    func testSessionNameIsStableAndTmuxSafe() {
        let id = UUID(uuidString: "6C3E1F2A-9B4D-4E7A-8F10-2D5C7B9E1A34")!
        let name = Durable.sessionName(for: id)
        XCTAssertEqual(name, "planchette-6c3e1f2a-9b4d-4e7a-8f10-2d5c7b9e1a34")
        XCTAssertEqual(name, Durable.sessionName(for: id), "must not vary between calls")
        // `.` and `:` separate window/pane in a tmux target — neither may appear.
        XCTAssertFalse(name.contains("."))
        XCTAssertFalse(name.contains(":"))
    }

    func testDifferentTerminalsGetDifferentSessions() {
        XCTAssertNotEqual(Durable.sessionName(for: UUID()), Durable.sessionName(for: UUID()))
    }

    // -A creates-or-attaches (one command for first launch and re-attach),
    // -D evicts the stale client a crashed Planchette left behind.
    func testAttachCommandCreatesOrAttachesAndEvicts() {
        let cmd = Durable.attachCommand(tmux: "/opt/homebrew/bin/tmux", session: "planchette-x")
        XCTAssertTrue(cmd.hasPrefix("/opt/homebrew/bin/tmux -L planchette -f "))
        XCTAssertTrue(cmd.contains(" new-session -A -D -s planchette-x"))
    }

    // `-f` only applies when this command starts the server; re-sourcing on
    // every attach is what carries a config fix to servers an older app
    // version already started.
    func testAttachCommandResourcesTheConfig() {
        let cmd = Durable.attachCommand(tmux: "/usr/bin/tmux", session: "planchette-x")
        XCTAssertTrue(cmd.hasSuffix("\\; source-file '\(Durable.configURL.path)'"))
    }

    // Our own server is what makes the fidelity options safe: extended-keys,
    // set-clipboard and escape-time are SERVER options, so on a shared server
    // setting them would silently reconfigure the user's own tmux.
    func testRunsOnItsOwnServerWithItsOwnConfig() {
        let cmd = Durable.attachCommand(tmux: "/usr/bin/tmux", session: "planchette-x")
        XCTAssertTrue(cmd.contains("-L planchette"))
        XCTAssertTrue(cmd.contains("-f '\(Durable.configURL.path)'"))
    }

    // tmux must not show through: no status bar, no prefix eating C-b
    // (backward-char in every emacs-mode shell, and bound by agent TUIs).
    func testConfigHidesTmux() {
        let c = Durable.configContents
        XCTAssertTrue(c.contains("set -g status off"))
        XCTAssertTrue(c.contains("set -g prefix None"))
        XCTAssertTrue(c.contains("set -g history-limit"), "tmux's 2000 lines would cap scrollback")
    }

    // The regression that made this necessary: with extended-keys off (tmux's
    // default) Shift+Enter arrives as a plain Enter, so an agent submits the
    // prompt instead of inserting a newline.
    func testConfigPassesModifiedKeysThrough() {
        let c = Durable.configContents
        XCTAssertTrue(c.contains("set -s extended-keys on"))
        XCTAssertTrue(c.contains("extended-keys-format csi-u"))
        XCTAssertTrue(c.contains("extkeys"), "tmux must be told the terminal supports them")
    }

    // Everything else ghostty can do that tmux assumes it cannot.
    func testConfigDeclaresTheTerminalsRealCapabilities() {
        let c = Durable.configContents
        for feature in ["RGB", "clipboard", "focus", "cstyle", "hyperlinks", "sync"] {
            XCTAssertTrue(c.contains(feature), "terminal-features must include \(feature)")
        }
        XCTAssertTrue(c.contains("set -s set-clipboard on"))
        XCTAssertTrue(c.contains("set -g allow-passthrough on"))
    }

    // Without -e the second durable terminal runs with the FIRST one's identity:
    // one tmux server serves every session and keeps the environment of the
    // client that started it. Every hook event would name the wrong terminal.
    func testAttachCommandCarriesTheEnvironmentPerSession() {
        let cmd = Durable.attachCommand(
            tmux: "/usr/bin/tmux", session: "planchette-x",
            environment: [("PLANCHETTE_SESSION", "ABC"), ("PLANCHETTE_SOCKET", "/tmp/p.sock")])
        XCTAssertTrue(cmd.contains(
            "new-session -A -D -s planchette-x"
                + " -e 'PLANCHETTE_SESSION=ABC' -e 'PLANCHETTE_SOCKET=/tmp/p.sock'"))
    }

    // The regression that made this necessary: with mouse off, ghostty turns
    // wheel scrolls into arrow keys (tmux is always in the alternate screen),
    // so scrolling at a prompt cycled shell history. tmux's own context menus
    // must stay unbound — Planchette shows its native menu instead.
    func testConfigEnablesMouseWithoutTmuxMenus() {
        let c = Durable.configContents
        XCTAssertTrue(c.contains("set -g mouse on"))
        for binding in ["MouseDown3Pane", "MouseDown3Status", "MouseDown3StatusLeft"] {
            XCTAssertTrue(c.contains("unbind -n \(binding)"), "tmux menu \(binding) must be unbound")
            XCTAssertTrue(c.contains("unbind -n M-\(binding)"), "tmux menu M-\(binding) must be unbound")
        }
    }

    // The regression that made this necessary: tmux's copy-pipe-and-cancel
    // dropped a mouse selection on release, so ⌘C found nothing selected.
    func testConfigKeepsMouseSelectionsAndPassesTypingThrough() {
        let c = Durable.configContents
        XCTAssertTrue(c.contains("bind -T copy-mode MouseDragEnd1Pane send -X copy-pipe-no-clear"))
        XCTAssertFalse(c.contains("copy-pipe-and-cancel"))
        XCTAssertTrue(c.contains("bind -T copy-mode Any if -F '#{!=:#{mouse_x},}' { select-pane } { send -X cancel ; send-keys }"),
                      "a key leaves copy mode and reaches the program; a mouse event does neither")
        XCTAssertTrue(c.contains("#{==:#{scroll_position},0}' { send -X cancel }"),
                      "a click at the bottom leaves copy mode: its view is a frozen snapshot")
        for event in ["MouseUp1Pane", "SecondClick1Pane", "MouseDown2Pane", "MouseDragEnd3Pane"] {
            XCTAssertTrue(c.contains("bind -T copy-mode \(event) select-pane"),
                          "\(event) must not reach the Any binding")
        }
    }

    // The click command carries quotes, $ and | — it must survive the shell
    // that runs the tmux line, or the terminal fails to start at all.
    func testQuotesValuesContainingShellMetacharacters() {
        let nasty = "printf '%s' \"$E\" | nc -U \"$T\" && break"
        let cmd = Durable.attachCommand(
            tmux: "/usr/bin/tmux", session: "s", environment: [("K", nasty)])
        XCTAssertTrue(cmd.contains(
            "-e 'K=printf '\\''%s'\\'' \"$E\" | nc -U \"$T\" && break'"))
    }

    func testSingleQuotingIsShellCorrect() {
        XCTAssertEqual(Durable.singleQuoted("plain"), "'plain'")
        XCTAssertEqual(Durable.singleQuoted("it's"), "'it'\\''s'")
        XCTAssertEqual(Durable.singleQuoted(""), "''")
    }

    // The user's own tmux sessions are none of our business — reaping must
    // never kill them.
    func testParsesOnlyOurSessions() {
        let id = UUID()
        let output = """
            planchette-\(id.uuidString.lowercased()) 0
            work 1
            planchette-not-a-uuid 0
            0 1

            """
        let parsed = Durable.parseSessionList(output)
        XCTAssertEqual(parsed.map(\.id), [id])
        XCTAssertEqual(parsed.map(\.attached), [false])
    }

    func testParsesEmptyOutput() {
        XCTAssertTrue(Durable.parseSessionList("").isEmpty)
    }

    // Both questions a restore asks tmux are derived from one listing, so the
    // main thread never spawns a probe per terminal.
    func testLiveAndUnattachedComeFromTheSameListing() {
        let attached = UUID(), orphan = UUID()
        let listed = [(id: attached, attached: true), (id: orphan, attached: false)]
        XCTAssertEqual(Durable.liveIDs(in: listed), [attached, orphan],
                       "a live agent is live whether or not we are attached to it")
        XCTAssertEqual(Durable.unattachedIDs(in: listed), [orphan],
                       "only the orphan may be reaped")
    }

    func testEmptyListingYieldsNothing() {
        XCTAssertTrue(Durable.liveIDs(in: []).isEmpty)
        XCTAssertTrue(Durable.unattachedIDs(in: []).isEmpty)
    }

    // Attachment is what separates "another Planchette is using this" from
    // "nobody is coming back for this".
    func testReadsTheAttachedFlag() {
        let live = UUID(), orphan = UUID()
        let output = """
            planchette-\(live.uuidString.lowercased()) 1
            planchette-\(orphan.uuidString.lowercased()) 0
            """
        let parsed = Durable.parseSessionList(output)
        XCTAssertEqual(parsed.first(where: { $0.id == live })?.attached, true)
        XCTAssertEqual(parsed.first(where: { $0.id == orphan })?.attached, false)
    }

    // A line we cannot fully read must not be treated as reapable: killing a
    // session we misparsed would destroy work, keeping it only leaks one.
    func testUnreadableAttachedCountCountsAsAttached() {
        let id = UUID()
        let parsed = Durable.parseSessionList("planchette-\(id.uuidString.lowercased())")
        XCTAssertEqual(parsed.map(\.attached), [true])
    }

    // Durability is decided at creation and persisted: a terminal that came
    // back must know to re-attach rather than start a fresh shell.
    func testDurableRoundTrips() throws {
        var session = TerminalSession(groupID: UUID(), workingDirectory: "/tmp")
        XCTAssertFalse(session.durable, "ordinary terminals stay ordinary")
        session.durable = true
        let data = try JSONEncoder().encode(session)
        XCTAssertTrue(try JSONDecoder().decode(TerminalSession.self, from: data).durable)
    }

    // State written before this feature existed must not claim a tmux session
    // that was never created.
    func testOlderStateIsNotDurable() throws {
        let json = """
            {"id":"\(UUID().uuidString)","groupID":"\(UUID().uuidString)",
             "workingDirectory":"/tmp"}
            """
        let session = try JSONDecoder().decode(TerminalSession.self, from: Data(json.utf8))
        XCTAssertFalse(session.durable)
    }

    // On for a fresh state, like every other setting. The cost has not changed --
    // tmux cannot pass Shift+Enter through -- so Settings states it and whoever
    // needs multi-line prompts turns it off. A state that already carries `false`
    // is a choice and survives (see below); this is only about never having chosen.
    func testSettingDefaultsOnForAFreshState() throws {
        let state = try JSONDecoder().decode(PersistedState.self, from: Data("{}".utf8))
        XCTAssertTrue(state.durableTerminals, "every setting ships on")
    }

    // A terminal is still only durable when tmux is actually there: the default
    // must not be able to hand a machine without tmux a broken session.
    func testDurabilityStillNeedsTmux() {
        XCTAssertNil(
            Durable.tmuxPath(isExecutable: { _ in false }),
            "no tmux found means no durable session, whatever the setting says")
        XCTAssertNotNil(Durable.tmuxPath(isExecutable: { _ in true }))
    }

    // 0.2.13 briefly forced it on. Whatever a state says now is respected —
    // nothing flips it in either direction behind the user's back.
    func testPersistedChoiceIsRespectedBothWays() throws {
        for value in [true, false] {
            let json = "{\"durableTerminals\":\(value)}"
            let state = try JSONDecoder().decode(PersistedState.self, from: Data(json.utf8))
            XCTAssertEqual(state.durableTerminals, value)
        }
    }

}

final class HookSocketTests: XCTestCase {
    func testRecognizesOurOwnSocketNames() {
        XCTAssertEqual(HookServer.pidOfSocketFile(named: "planchette-4321.sock"), 4321)
    }

    // Anything else in /tmp must survive the sweep untouched.
    func testIgnoresForeignAndMalformedNames() {
        for name in [
            "planchette.sock",              // the pre-per-instance name
            "planchette-.sock",             // no pid
            "planchette-abc.sock",          // not a number
            "planchette-12ab.sock",         // partly a number
            "planchette-0.sock",            // pid 0 is not a real target
            "planchette-4321.sock.bak",     // not our suffix
            "other-4321.sock",
            "planchette-4321",
        ] {
            XCTAssertNil(HookServer.pidOfSocketFile(named: name), "must ignore \(name)")
        }
    }

    // The sweep decides what to delete from this, so a negative pid — which
    // kill(2) reads as a process *group* — must never get through.
    func testRejectsNegativePid() {
        XCTAssertNil(HookServer.pidOfSocketFile(named: "planchette--1.sock"))
    }

    // Our own socket is live by definition; deleting it would unlink the socket
    // we are about to listen on.
    func testSweepKeepsOurOwnLiveSocket() throws {
        let own = HookServer.socketPath
        FileManager.default.createFile(atPath: own, contents: nil)
        defer { unlink(own) }
        HookServer.removeSocketsOfDeadInstances()
        XCTAssertTrue(FileManager.default.fileExists(atPath: own))
    }

    // The case that actually bit: an instance killed rather than quit leaves its
    // socket file behind, which makes every `-S` test lie.
    func testSweepRemovesADeadInstancesSocket() throws {
        // A pid that cannot be running: allocate one, then let it exit.
        let doomed = Process()
        doomed.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try doomed.run()
        doomed.waitUntilExit()
        let deadPID = doomed.processIdentifier

        let stale = "/tmp/planchette-\(deadPID).sock"
        FileManager.default.createFile(atPath: stale, contents: nil)
        defer { unlink(stale) }

        HookServer.removeSocketsOfDeadInstances()
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: stale),
            "a socket whose process is gone must not keep answering -S")
    }
}

final class WorktreeTests: XCTestCase {
    // A branch name is not a path: slashes and spaces must not create nested
    // directories or break the shell.
    func testSlugFlattensBranchNames() {
        XCTAssertEqual(Worktrees.slug(forBranch: "marcello/feat/ABC-123-x"), "marcello-feat-ABC-123-x")
        XCTAssertEqual(Worktrees.slug(forBranch: "fix bug"), "fix-bug")
        XCTAssertEqual(Worktrees.slug(forBranch: "release/1.2.0"), "release-1.2.0")
        XCTAssertEqual(Worktrees.slug(forBranch: "  spaced  "), "spaced")
        // Nothing usable left → still a valid single segment.
        XCTAssertEqual(Worktrees.slug(forBranch: "///"), "worktree")
        XCTAssertFalse(Worktrees.slug(forBranch: "a/b").contains("/"))
    }

    // Checkouts live beside the repo, never inside it: a nested checkout would
    // show up in git status, ripgrep, build globs and Planchette's own scans.
    func testCheckoutLivesBesideTheRepo() {
        let path = Worktrees.defaultPath(repoRoot: "/Users/me/dev/planchette", branch: "feat/x")
        XCTAssertEqual(path, "/Users/me/dev/planchette.worktrees/feat-x")
        XCTAssertFalse(path.hasPrefix("/Users/me/dev/planchette/"))
    }

    // The project name should read like the ticket you're working on.
    func testGroupNameUsesTheTicketWhenThereIsOne() {
        XCTAssertEqual(
            Worktrees.groupName(repoName: "planchette", branch: "marcello/feat/ABC-123-drop"),
            "planchette · ABC-123")
        XCTAssertEqual(
            Worktrees.groupName(repoName: "planchette", branch: "spike"), "planchette · spike")
    }

    // The sidebar states the branch once: on the project while its terminals
    // agree, on each terminal when they do not.
    func testSharedBranchOnlyWhenEveryTerminalAgrees() {
        XCTAssertEqual(Worktrees.sharedBranch(["main", "main"]), "main")
        XCTAssertEqual(Worktrees.sharedBranch(["feat/x"]), "feat/x")
        XCTAssertNil(Worktrees.sharedBranch(["main", "feat/x"]))
        XCTAssertNil(Worktrees.sharedBranch([]), "a project without terminals")
    }

    // A terminal outside a repo has no branch to contribute, so it cannot agree:
    // one line on the project would claim a checkout it is not in.
    func testMissingBranchBreaksTheAgreement() {
        XCTAssertNil(Worktrees.sharedBranch(["main", nil]))
        XCTAssertNil(Worktrees.sharedBranch([nil, "main"]))
        XCTAssertNil(Worktrees.sharedBranch([nil, nil]))
    }

    func testParsesWorktreeList() {
        let output = """
            worktree /Users/me/dev/planchette
            HEAD abc123
            branch refs/heads/main

            worktree /Users/me/dev/planchette.worktrees/feat-x
            HEAD def456
            branch refs/heads/feat/x
            """
        XCTAssertEqual(
            Worktrees.parseWorktreeList(output),
            ["/Users/me/dev/planchette", "/Users/me/dev/planchette.worktrees/feat-x"])
        XCTAssertTrue(Worktrees.parseWorktreeList("").isEmpty)
    }
}

/// Exercises the real `git worktree` plumbing in a throwaway repo — the part
/// that pure tests cannot cover, and the part that actually breaks.
final class WorktreeGitTests: XCTestCase {
    private var repo: String!

    override func setUpWithError() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("planchette-wt-\(UUID().uuidString)/repo")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        repo = dir.path
        try fixtureGit(["init", "-q", "-b", "main"], in: repo)
        try fixtureGit(["config", "user.email", "test@example.com"], in: repo)
        try fixtureGit(["config", "user.name", "Test"], in: repo)
        try "hello".write(
            to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try fixtureGit(["add", "."], in: repo)
        try fixtureGit(["commit", "-qm", "init"], in: repo)
    }

    override func tearDownWithError() throws {
        // The whole sandbox, including any checkout beside the repo.
        try? FileManager.default.removeItem(
            at: URL(fileURLWithPath: repo).deletingLastPathComponent())
    }

    func testCreateOpensACheckoutOnANewBranch() throws {
        let path = try Worktrees.create(repoRoot: repo, branch: "feat/drop", base: nil)
        // The returned path is git's own, so it is comparable with worktree list
        // even where Foundation cannot resolve the symlink (/var vs /private/var).
        XCTAssertTrue(path.hasSuffix("repo.worktrees/feat-drop"), path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path + "/README.md"))
        // The checkout is on the new branch, and the repo knows about it.
        XCTAssertEqual(
            try fixtureGit(["rev-parse", "--abbrev-ref", "HEAD"], in: path), "feat/drop")
        XCTAssertTrue(Worktrees.list(repoRoot: repo).contains(path))
        XCTAssertEqual(Worktrees.repoRoot(of: path), path)
    }

    func testCreateChecksOutAnExistingBranch() throws {
        try fixtureGit(["branch", "existing"], in: repo)
        let path = try Worktrees.create(repoRoot: repo, branch: "existing", base: nil)
        XCTAssertEqual(
            try fixtureGit(["rev-parse", "--abbrev-ref", "HEAD"], in: path), "existing")
    }

    func testCreateRefusesToOverwriteAnExistingPath() throws {
        _ = try Worktrees.create(repoRoot: repo, branch: "twice", base: nil)
        XCTAssertThrowsError(try Worktrees.create(repoRoot: repo, branch: "twice", base: nil))
    }

    // The guard: git itself refuses to remove a dirty checkout, and we surface
    // that instead of forcing it. Losing uncommitted agent work is unacceptable.
    func testRemoveRefusesWhileThereAreUncommittedChanges() throws {
        let path = try Worktrees.create(repoRoot: repo, branch: "dirty", base: nil)
        try "scratch".write(
            to: URL(fileURLWithPath: path).appendingPathComponent("wip.txt"),
            atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try Worktrees.remove(path: path, repoRoot: repo))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path), "checkout must survive")
        // Clean → removable.
        try FileManager.default.removeItem(at: URL(fileURLWithPath: path + "/wip.txt"))
        try Worktrees.remove(path: path, repoRoot: repo)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testRepoRootIsNilOutsideARepo() {
        XCTAssertNil(Worktrees.repoRoot(of: "/tmp"))
    }
}

final class ScreenDetectionTests: XCTestCase {
    private var claudeRules: [ScreenRule] { ScreenDetector.builtIn.rules(for: .claude) }

    // A permission prompt is the one thing only the screen can know when a hook
    // misses it. These are the strings Claude Code actually renders.
    func testPermissionPromptIsABlocker() {
        let screen = """
            ● Bash(rm -rf build)
              Do you want to proceed?
              ❯ 1. Yes
                2. No, and tell Claude what to do differently (esc)
            """
        let detection = ScreenDetector.detect(
            lines: screen.components(separatedBy: "\n"), rules: claudeRules)
        XCTAssertEqual(detection?.state, .blocked)
        XCTAssertTrue(detection?.visibleBlocker == true)
    }

    func testIdleFooterDetectsAQuietPrompt() {
        let screen = """
            ╭───────────────────────────────╮
            │ >                             │
            ╰───────────────────────────────╯
              ? for shortcuts
            """
        XCTAssertEqual(
            ScreenDetector.detect(lines: screen.components(separatedBy: "\n"), rules: claudeRules)?
                .state, .idle)
    }

    // The footer is also on screen *behind* an open prompt — the blocker must
    // win, which is what the priority ordering is for.
    func testBlockerOutranksIdleFooter() {
        let screen = """
            Do you want to proceed?
            ❯ 1. Yes
              2. No
            ? for shortcuts
            """
        let detection = ScreenDetector.detect(
            lines: screen.components(separatedBy: "\n"), rules: claudeRules)
        XCTAssertEqual(detection?.state, .blocked)
    }

    // Scrolled-back history must never be read as the live state.
    func testTranscriptViewerSuppressesTheReading() {
        let screen = """
            Do you want to proceed?
            Showing detailed transcript · ctrl+o to toggle
            """
        let detection = ScreenDetector.detect(
            lines: screen.components(separatedBy: "\n"), rules: claudeRules)
        XCTAssertTrue(detection?.skipStateUpdate == true)
        XCTAssertNil(
            AttentionState.fromScreen(
                detection, agent: .claude, hookAuthority: false, current: .running))
    }

    // Esc on a running turn fires no hook — the marker Claude Code prints is
    // the only sign the turn is over, and it frees even a hooked terminal.
    func testInterruptedTurnFreesTheTerminal() {
        let screen = """
            ⏺ Reading the config…
              ⎿  Interrupted · What should Claude do instead?
            ╭───────────────────────────────╮
            │ >                             │
            ╰───────────────────────────────╯
              ? for shortcuts
            """
        let detection = ScreenDetector.detect(
            lines: screen.components(separatedBy: "\n"), rules: claudeRules)
        XCTAssertTrue(detection?.interrupted == true)
        for authority in [true, false] {
            XCTAssertEqual(
                AttentionState.fromScreen(
                    detection, agent: .claude, hookAuthority: authority, current: .running),
                .free)
            XCTAssertEqual(
                AttentionState.fromScreen(
                    detection, agent: .claude, hookAuthority: authority, current: .waiting),
                .free)
            // Already quiet (or a finished turn to review) stays as it is.
            for current in [AttentionState.free, .ready, .error] {
                XCTAssertNil(
                    AttentionState.fromScreen(
                        detection, agent: .claude, hookAuthority: authority, current: current))
            }
        }
    }

    // The next turn runs below the old marker: the spinner says it is live.
    func testStaleInterruptMarkerUnderARunningTurnIsIgnored() {
        let screen = """
              ⎿  Interrupted · What should Claude do instead?
            > try the other approach
            ✻ Thinking… (3s · esc to interrupt)
            ╭───────────────────────────────╮
            │ >                             │
            ╰───────────────────────────────╯
            """
        let detection = ScreenDetector.detect(
            lines: screen.components(separatedBy: "\n"), rules: claudeRules)
        XCTAssertFalse(detection?.interrupted == true)
        XCTAssertNil(
            AttentionState.fromScreen(
                detection, agent: .claude, hookAuthority: true, current: .running))
    }

    // MARK: Captured from Claude Code 2.1.300 (tmux, a stand-in API)

    /// Esc or Ctrl+C before anything was printed: the prompt text goes back into the
    /// input, no "Interrupted" line, no hook. The footer is the mode label alone.
    private let promptRestoredAfterAbort = """
         ▐▛███▛█   Claude Code v2.1.300
        ▝▜██████▀  Opus 5.5 · API Usage Billing
         ▝▝   ▝▝   /work
        ──────────────────────────────────────────────────────────────────────
        ❯ SLOW please take your time
        ──────────────────────────────────────────────────────────────────────
          ⏸ manual mode on
        """

    private let turnRunning = """
        ❯ SLOW please take your time
        ✻ Gitifying…
        ──────────────────────────────────────────────────────────────────────
        ❯
        ──────────────────────────────────────────────────────────────────────
          ⏸ manual mode on · esc to interrupt · ← for agents
        """

    private func read(_ screen: String) -> ScreenDetection? {
        ScreenDetector.detect(lines: screen.components(separatedBy: "\n"), rules: claudeRules)
    }

    // MARK: A question that was answered (Claude Code 2.1.300, Bash and MCP, captured)

    /// Granting a permission fires no hook. The dialog is replaced by the tool call, and the footer
    /// is that of a live turn — which is all there is to see of the answer.
    private let bashRunningAfterApproval = """
        ❯ PERMWAIT20 please wait

        ⏺ Bash(touch permtest.txt; sleep 20)
          ⎿  Running… (8s)
             (ctrl+b ctrl+b (twice) to run in
             background)

        ✢ Thundering… (9s · ↓ 24 tokens)

        ────────────────────────────────────────────
        ❯
        ────────────────────────────────────────────
          ⏸ manual mode on · esc to interrupt · ←…
                                ◐ medium · /effort
        """

    private let mcpRunningAfterApproval = """
        ❯ MCPCALL20 call the server

        ⏺ Calling probe… (ctrl+o to expand)

        ✢ Scurrying… (9s · ↓ 4 tokens)

        ────────────────────────────────────────────
        ❯
        ────────────────────────────────────────────
          ⏸ manual mode on · esc to interrupt · ←…
                                ◐ medium · /effort
        """

    private let bashDialog = """
         make a file, then wait 20 seconds
        ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
         touch permtest.txt; sleep 20
        ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
         Do you want to proceed?
         ❯ 1. Yes
           2. Yes, and always allow access to
              /work from this project
           3. Yes, and switch to auto mode · auto
              mode handles these prompts for you
           4. No

         Esc to cancel · Tab to amend
        """

    private let mcpDialog = """
         Tool use
         probe — Slow Tool: (MCP)
        ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
         seconds: 20
        ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
         Do you want to proceed?
         ❯ 1. Yes
           2. No

         Esc to cancel · Tab to amend
        """

    func testAToolRunningAfterAnApprovalReadsAsWorking() {
        for screen in [bashRunningAfterApproval, mcpRunningAfterApproval] {
            let detection = read(screen)
            XCTAssertEqual(detection?.state, .working)
            // The footer rule, or the status line when the screen has one: either way a live turn.
            XCTAssertTrue(["claude_working", "claude_spinner"].contains(detection?.ruleID ?? ""))
            XCTAssertFalse(detection?.visibleBlocker == true)
        }
    }

    // Claude Code 2.1.301 prints no "esc to interrupt" in an auto-mode footer while it works. The
    // footer then looks like an idle prompt, so the status line has to say the turn is live.
    // Both screens are copied from terminals that showed `free` while Claude worked.
    func testAWorkingTurnWithoutEscToInterruptIsWorking() {
        let screens = [
            """
            ✢ Deliberating… (5m 38s · ↓ 16.8k tokens · still thinking)

            ──────────────────────────────────────────────────
            ❯\u{00A0}
            ──────────────────────────────────────────────────
              marcello/feat/ABC-2093-cart-product-type ✗3  •  ▓▓░░░░░░░░ 17%  •  Opus 5
              ⏵⏵ auto mode on (shift+tab to cycle) · ← for agents
            """,
            """
              ctrl+x ctrl+s to send now

            ✢ Whisking… (3m 59s · ↓ 4.9k tokens)

            ──────────────────────────────────────────────────
            ❯ Press up to edit queued messages
            ──────────────────────────────────────────────────
              marcello/feat/ABC-2102-gallery-nav-arrows ✗7  •  ▓▓▓▓▓▓░░░░ 58%  •  Sonnet 5.5
              ⏵⏵ auto mode on (shift+tab to cycle) · ← for agents
            """,
        ]
        for screen in screens {
            let detection = read(screen)
            XCTAssertEqual(detection?.state, .working)
            XCTAssertEqual(detection?.ruleID, "claude_spinner")
            XCTAssertFalse(detection?.idlePrompt == true)
            XCTAssertNil(
                AttentionState.fromScreen(detection, agent: .claude, hookAuthority: true, current: .running),
                "a running turn stays running")
        }
    }

    // The same footer after the turn ended: "Cooked for …" has no ellipsis and no parenthesis.
    func testAFinishedTurnWithTheSameFooterIsStillIdle() {
        let detection = read("""
            ✻ Cooked for 1m 32s · done 10:24 AM

            ──────────────────────────────────────────────────
            ❯\u{00A0}
            ──────────────────────────────────────────────────
              marcello/feat/ABC-2103-speed-mode-footer-bar ✓  •  Sonnet 5.5
              ⏵⏵ auto mode on (shift+tab to cycle) · ← for agents
            """)
        XCTAssertEqual(detection?.ruleID, "claude_idle_footer")
        XCTAssertTrue(detection?.idlePrompt == true)
    }

    // A dialog is drawn over a live status line for a frame: it must stay a question.
    func testTheSpinnerNeverHidesADialog() {
        let detection = read("✻ Thinking… (3s · ↓ 1 tokens)\n" + bashDialog)
        XCTAssertEqual(detection?.state, .blocked)
    }

    // The dialog says "Esc to cancel", never "esc to interrupt": the two cannot be mistaken.
    func testTheDialogItselfIsNeverWorking() {
        for screen in [bashDialog, mcpDialog] {
            let detection = read(screen)
            XCTAssertEqual(detection?.state, .blocked)
            XCTAssertTrue(detection?.visibleBlocker == true)
        }
    }

    // The permission was granted: the hooks still say "waiting", the screen shows the work.
    func testAnAnsweredQuestionGoesBackToRunning() {
        for screen in [bashRunningAfterApproval, mcpRunningAfterApproval] {
            XCTAssertEqual(
                AttentionState.fromScreen(read(screen), agent: .claude, hookAuthority: true, current: .waiting),
                .running)
        }
    }

    // The screen answers a question; it does not start work. Anything but a waiting terminal is left to the hooks.
    func testTheScreenNeverInventsRunningUnderHookAuthority() {
        for current in [AttentionState.running, .ready, .free, .error] {
            XCTAssertNil(
                AttentionState.fromScreen(read(bashRunningAfterApproval), agent: .claude, hookAuthority: true, current: current),
                "\(current)")
        }
    }

    // A dialog that is still there keeps the terminal waiting, whatever else is drawn.
    func testAQuestionStillOnTheScreenStaysWaiting() {
        for screen in [bashDialog, mcpDialog] {
            XCTAssertNil(
                AttentionState.fromScreen(read(screen), agent: .claude, hookAuthority: true, current: .waiting))
        }
    }

    // "Answered" moves a terminal on the screen's word alone, so it has to hold on two polls: a dialog is
    // drawn over a footer that says "esc to interrupt" for a frame.
    func testAnAnsweredQuestionNeedsTwoPollsInARow() {
        var confirmation = ScreenConfirmation()
        let id = UUID()
        XCTAssertFalse(confirmation.confirm(.answered, for: id))
        XCTAssertTrue(confirmation.confirm(.answered, for: id))
        confirmation.forget(id)
        XCTAssertFalse(confirmation.confirm(.answered, for: id), "a streak that was used starts again")
        _ = confirmation.confirm(nil, for: id)
        XCTAssertFalse(confirmation.confirm(.answered, for: id), "a blink in between ends the streak")
    }

    // The abort that leaves no trace text: an idle open prompt is the only sign.
    func testPromptRestoredAfterAnAbortIsAnIdlePrompt() {
        let detection = read(promptRestoredAfterAbort)
        XCTAssertEqual(detection?.state, .idle)
        XCTAssertEqual(detection?.ruleID, "claude_idle_footer")
        XCTAssertTrue(detection?.idlePrompt == true)
        // …and under hook authority it ends a turn the hooks still call running.
        XCTAssertEqual(
            AttentionState.fromScreen(detection, agent: .claude, hookAuthority: true, current: .running),
            .free)
    }

    // "esc to interrupt" in the footer is what a live turn says.
    func testARunningTurnIsNotAnIdlePrompt() {
        let detection = read(turnRunning)
        XCTAssertFalse(detection?.idlePrompt == true, "no rule may read a running turn as idle")
        XCTAssertEqual(detection?.state, .working, "it reads as what it is")
        XCTAssertNil(
            AttentionState.fromScreen(detection, agent: .claude, hookAuthority: true, current: .running))
    }

    // Every permission mode words its footer differently; none of them may hide
    // an idle prompt, and "esc to interrupt" must make each of them a running turn.
    func testEveryPermissionModeFooterIsRead() {
        let footers = [
            "⏸ manual mode on · ? for shortcuts · ← for agents",
            "⏸ manual mode on",
            "⏵⏵ auto mode on (shift+tab to cycle) · ← for agents",
            "⏸ plan mode on (shift+tab to cycle)",
            "⏵⏵ accept edits on (shift+tab to cycle)",
            "⏵⏵ bypass permissions on (shift+tab to cycle)",
            "? for shortcuts",
        ]
        for footer in footers {
            let idle = read("❯ draft\n──────────\n  \(footer)")
            XCTAssertTrue(idle?.idlePrompt == true, "idle: \(footer)")
            let busy = read("✻ Thinking…\n❯\n──────────\n  \(footer) · esc to interrupt")
            XCTAssertFalse(busy?.idlePrompt == true, "running: \(footer)")
            XCTAssertEqual(busy?.state, .working, "running: \(footer)")
        }
    }

    // The idle prompt only ends a *running* turn. A question lives in a dialog,
    // so a waiting terminal is never freed by it; a finished turn stays to review.
    func testIdlePromptEndsOnlyARunningTurn() {
        let detection = read(promptRestoredAfterAbort)
        for current in [AttentionState.waiting, .ready, .free, .error] {
            XCTAssertNil(
                AttentionState.fromScreen(detection, agent: .claude, hookAuthority: true, current: current),
                "\(current)")
        }
    }

    // Without hooks the idle prompt keeps its old meaning: a turn that ran and is
    // back at the prompt left something to look at.
    func testWithoutHooksTheIdlePromptStillMeansReady() {
        let detection = read(promptRestoredAfterAbort)
        XCTAssertEqual(
            AttentionState.fromScreen(detection, agent: .claude, hookAuthority: false, current: .running),
            .ready)
    }

    // A dialog's own footer must never read as an idle prompt.
    func testADialogIsNotAnIdlePrompt() {
        let dialogs = [
            "Do you want to proceed?\n❯ 1. Yes\n  2. No\n  Esc to cancel · Tab to amend",
            "Select an option\n❯ 1. One\n  2. Two\n  Enter to select · ↑/↓ to navigate · Esc to cancel",
        ]
        for dialog in dialogs {
            XCTAssertNotEqual(read(dialog)?.state, .idle)
            XCTAssertFalse(read(dialog)?.idlePrompt == true)
        }
    }

    // In a narrow pane the marker wraps over two lines; a phrase that wraps is
    // still the phrase (this left a terminal running for ever after Ctrl+C).
    func testAWrappedInterruptMarkerIsStillRead() {
        let narrow = """
            ❯ STREAM please answer at length
            ⏺ Here is the beginning of a long answer
              that never ends quickly.
              ⎿  Interrupted· What should Claude do
            instead?
            ────────────────────────────────────
            ❯
            ────────────────────────────────────
              ⏸ manual mode on · ? for shortcuts
            """
        let detection = read(narrow)
        XCTAssertEqual(detection?.ruleID, "claude_interrupted")
        XCTAssertTrue(detection?.interrupted == true)
    }

    // A narrower pane still clips the line: only "What should Claude do" is left
    // of it, and that is enough to know the turn was interrupted.
    func testAClippedInterruptMarkerIsStillRead() {
        let clipped = """
            ❯ ASKPERM please list the folder
            ⏺ Bash(touch permtest.txt)
              ⎿  Interrupted· What should Claude do
            ✻ Crunched for 0s · done 13:05
            ────────────────────────────────────
            ❯
            ────────────────────────────────────
              ⏸ manual mode on · ? for shortcuts · ←
            """
        let detection = read(clipped)
        XCTAssertEqual(detection?.ruleID, "claude_interrupted")
        // …which ends the question of a permission dialog that was dismissed with Esc.
        XCTAssertEqual(
            AttentionState.fromScreen(detection, agent: .claude, hookAuthority: true, current: .waiting),
            .free)
    }

    func testAWrappedBlockerIsStillRead() {
        let narrow = "Do you want to\nproceed?\n❯ 1. Yes\n  2. No"
        XCTAssertTrue(read(narrow)?.visibleBlocker == true)
    }

    // …and a wrapped "esc to interrupt" still says the turn is live.
    func testAWrappedEscToInterruptStillMeansRunning() {
        let narrow = "✻ Thinking…\n❯\n──────\n  ⏸ manual mode on · esc to\ninterrupt"
        XCTAssertFalse(read(narrow)?.idlePrompt == true)
        XCTAssertEqual(read(narrow)?.state, .working)
    }

    // Claude's patterns read whatever a plain shell prints: a leftover `claude`
    // claim must not make "Do you want to continue? (y/n)" from brew a question
    // that returns after every command.
    func testScreenRulesApplyOnlyWhereClaudeCanBe() {
        XCTAssertTrue(AttentionState.screenRulesApply(hookAuthority: true, durable: false), "a live agent")
        XCTAssertTrue(AttentionState.screenRulesApply(hookAuthority: false, durable: true),
                      "a durable terminal's Claude may have outlived a restart")
        XCTAssertTrue(AttentionState.screenRulesApply(hookAuthority: true, durable: true))
        XCTAssertFalse(AttentionState.screenRulesApply(hookAuthority: false, durable: false),
                       "a plain shell that once ran Claude")
    }

    // MARK: A question the screen raised may leave the screen

    func testAQuestionTheScreenRaisedIsTakenBackWhenNoRuleSeesIt() {
        // No hooks, the terminal shows waiting because the screen said so, and the
        // screen now shows nothing a rule knows.
        XCTAssertEqual(
            AttentionState.fromScreen(nil, agent: .claude, hookAuthority: false,
                                      current: .waiting, raisedByScreen: true),
            .free)
    }

    func testOnlyAWaitingTheScreenRaisedIsTakenBack() {
        // A hook's question is the hook's to end.
        XCTAssertNil(AttentionState.fromScreen(nil, agent: .claude, hookAuthority: false,
                                               current: .waiting, raisedByScreen: false))
        XCTAssertNil(AttentionState.fromScreen(nil, agent: .claude, hookAuthority: true,
                                               current: .waiting, raisedByScreen: true))
        // Nothing else is touched.
        for current in [AttentionState.running, .ready, .free, .error] {
            XCTAssertNil(AttentionState.fromScreen(nil, agent: .claude, hookAuthority: false,
                                                   current: current, raisedByScreen: true))
        }
    }

    func testAPagerIsNotEvidenceThatTheQuestionIsGone() {
        let pager = ScreenDetection(state: .unknown, ruleID: "t", skipStateUpdate: true)
        XCTAssertNil(AttentionState.fromScreen(pager, agent: .claude, hookAuthority: false,
                                               current: .waiting, raisedByScreen: true))
    }

    func testAQuestionStillOnTheScreenStays() {
        let blocker = ScreenDetection(state: .blocked, ruleID: "t", visibleBlocker: true)
        XCTAssertNil(AttentionState.fromScreen(blocker, agent: .claude, hookAuthority: false,
                                               current: .waiting, raisedByScreen: true))
    }

    func testUnrelatedOutputMatchesNothing() {
        let screen = "$ ls -la\ntotal 42\ndrwxr-xr-x  5 me  staff  160 Jul 31 12:00 ."
        XCTAssertNil(
            ScreenDetector.detect(lines: screen.components(separatedBy: "\n"), rules: claudeRules))
    }

    func testRegionIsBoundedToTheTail() {
        // The prompt is far above the rule's tail window → not a live blocker.
        let noise = Array(repeating: "building…", count: 30).joined(separator: "\n")
        let screen = "Do you want to proceed?\n" + noise
        XCTAssertNil(
            ScreenDetector.detect(lines: screen.components(separatedBy: "\n"), rules: claudeRules))
    }

    // Regex rules are what an override file will mostly use, and they run on a
    // 1.5s timer — the pattern is compiled once and cached, so matching must
    // stay correct across repeated calls.
    func testLineRegexRulesMatchAndAreReusable() {
        let rule = ScreenRule(
            id: "prompt_caret", state: .idle, priority: 10, tailLines: 4,
            lineRegex: ["^\\s*❯\\s*$"])
        for _ in 0..<3 {
            XCTAssertEqual(
                ScreenDetector.detect(lines: ["building…", "  ❯  "], rules: [rule])?.state, .idle)
            XCTAssertNil(ScreenDetector.detect(lines: ["❯ run this"], rules: [rule]))
        }
    }

    // A malformed pattern in an override file must not match everything (or
    // crash) — it simply never matches.
    func testInvalidRegexNeverMatches() {
        let rule = ScreenRule(
            id: "broken", state: .blocked, priority: 10, lineRegex: ["([unclosed"])
        XCTAssertNil(ScreenDetector.detect(lines: ["([unclosed"], rules: [rule]))
    }

    /// `rules/screen-rules.json` is what a release publishes and what the app
    /// fetches; `ScreenDetector.builtIn` is the compiled floor. To keep exactly
    /// one hand-maintained source of rules, the file is *generated* from the
    /// floor — and this test fails (with the fresh contents) when it drifts.
    func testShippedRulesFileMatchesTheBuiltInFloor() throws {
        let repo = URL(fileURLWithPath: #filePath)          // …/Tests/PlanchetteTests/LogicTests.swift
            .deletingLastPathComponent()                     // …/Tests/PlanchetteTests
            .deletingLastPathComponent()                     // …/Tests
            .deletingLastPathComponent()                     // …/Planchette
            .deletingLastPathComponent()                     // …/macos
            .deletingLastPathComponent()                     // repo root
        let shipped = repo.appendingPathComponent("rules/screen-rules.json")

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let expected = try encoder.encode(ScreenDetector.builtIn)

        guard let onDisk = try? Data(contentsOf: shipped) else {
            XCTFail("""
                rules/screen-rules.json is missing. Regenerate it with:
                \(String(decoding: expected, as: UTF8.self))
                """)
            return
        }
        // Compare decoded values, not bytes: formatting must not fail the build.
        let a = try JSONDecoder().decode(ScreenRuleSet.self, from: onDisk)
        let b = try JSONDecoder().decode(ScreenRuleSet.self, from: expected)
        XCTAssertEqual(a.engine, b.engine, "shipped rules target a different engine")
        XCTAssertEqual(a.version, b.version, "shipped rules are a different version")
        XCTAssertEqual(
            a.agents.mapValues { $0.map(\.id) }, b.agents.mapValues { $0.map(\.id) },
            "shipped rules drifted from ScreenDetector.builtIn — regenerate rules/screen-rules.json")
    }

    // Rules are data: an override file has to survive a round-trip.
    func testRuleSetIsCodable() throws {
        let data = try JSONEncoder().encode(ScreenDetector.builtIn)
        let decoded = try JSONDecoder().decode(ScreenRuleSet.self, from: data)
        XCTAssertEqual(decoded.engine, ScreenRuleSet.engineVersion)
        XCTAssertEqual(decoded.rules(for: .claude).count, claudeRules.count)
    }
}

final class LiveRuleUpdateTests: XCTestCase {
    private func encoded(_ set: ScreenRuleSet) throws -> Data {
        try JSONEncoder().encode(set)
    }

    private func ruleSet(version: Int, engine: Int = ScreenRuleSet.engineVersion) -> ScreenRuleSet {
        ScreenRuleSet(
            version: version, engine: engine,
            agents: ["claude": [ScreenRule(id: "r", state: .idle, priority: 1)]])
    }

    // A downloaded or edited file is only accepted if it can actually drive
    // detection. Everything else must leave the running rules alone.
    func testValidationAcceptsOnlyUsableRuleSets() throws {
        XCTAssertNotNil(ScreenDetector.validated(try encoded(ruleSet(version: 2))))
        // Garbage.
        XCTAssertNil(ScreenDetector.validated(Data("not json".utf8)))
        XCTAssertNil(ScreenDetector.validated(Data()))
        // Built for a different engine — its rule shape may not match ours.
        XCTAssertNil(ScreenDetector.validated(
            try encoded(ruleSet(version: 9, engine: ScreenRuleSet.engineVersion + 1))))
        // Structurally fine but empty: accepting it would silently stop detection.
        XCTAssertNil(ScreenDetector.validated(try encoded(
            ScreenRuleSet(version: 3, engine: ScreenRuleSet.engineVersion, agents: ["claude": []]))))
    }

    // Only forward, and only within one engine: a re-download or a rolled-back
    // release must not downgrade the rules that are working.
    func testOnlyNewerSameEngineRulesReplaceCurrent() {
        let current = ruleSet(version: 5)
        XCTAssertTrue(ScreenDetector.isNewer(ruleSet(version: 6), than: current))
        XCTAssertFalse(ScreenDetector.isNewer(ruleSet(version: 5), than: current))
        XCTAssertFalse(ScreenDetector.isNewer(ruleSet(version: 4), than: current))
        XCTAssertFalse(ScreenDetector.isNewer(
            ruleSet(version: 99, engine: ScreenRuleSet.engineVersion + 1), than: current))
    }

    // The built-in floor must itself be a valid ruleset — it is what every
    // failure path falls back to.
    func testBuiltInFloorIsValid() throws {
        XCTAssertNotNil(ScreenDetector.validated(try encoded(ScreenDetector.builtIn)))
    }
}

final class StateArbitrationTests: XCTestCase {
    private let blocker = ScreenDetection(
        state: .blocked, ruleID: "t", visibleBlocker: true)
    private let idle = ScreenDetection(state: .idle, ruleID: "t")
    private let working = ScreenDetection(state: .working, ruleID: "t")

    // While hooks are authoritative the screen may raise a question they missed
    // (a blocker), end a turn no hook closed (an interrupt, an idle prompt), and end a
    // question no hook closed (it was answered: the footer of a live turn is where the
    // dialog was) — nothing else. A plain idle reading is the hooks' business, and so
    // is a working one anywhere but on a waiting terminal.
    func testHookAuthorityOnlyAllowsBlockerEscalation() {
        XCTAssertEqual(
            AttentionState.fromScreen(blocker, agent: .claude, hookAuthority: true, current: .running),
            .waiting)
        XCTAssertEqual(
            AttentionState.fromScreen(working, agent: .claude, hookAuthority: true, current: .waiting),
            .running, "an answered question is the one thing a working screen may change")
        // Everything else is the hooks' business.
        for (screen, exceptions) in [(idle, [AttentionState]()), (working, [.waiting])] {
            for current in [AttentionState.running, .ready, .free, .waiting, .error] where !exceptions.contains(current) {
                XCTAssertNil(
                    AttentionState.fromScreen(
                        screen, agent: .claude, hookAuthority: true, current: current),
                    "screen must not move \(current) while hooks are live")
            }
        }
    }

    // Already asking (or errored) → nothing to escalate, and no churn.
    func testBlockerDoesNotRestateAnExistingAlert() {
        XCTAssertNil(
            AttentionState.fromScreen(blocker, agent: .claude, hookAuthority: true, current: .waiting))
        XCTAssertNil(
            AttentionState.fromScreen(blocker, agent: .claude, hookAuthority: true, current: .error))
    }

    // No hook authority (no integration, or an agent that only claims its
    // session): the screen is all we have, so it drives every state.
    func testWithoutHookAuthorityScreenDrivesEverything() {
        XCTAssertEqual(
            AttentionState.fromScreen(working, agent: .codex, hookAuthority: false, current: .free),
            .running)
        XCTAssertEqual(
            AttentionState.fromScreen(blocker, agent: .codex, hookAuthority: false, current: .running),
            .waiting)
        // A finished turn left a result to review.
        XCTAssertEqual(
            AttentionState.fromScreen(idle, agent: .codex, hookAuthority: false, current: .running),
            .ready)
        // An already-quiet terminal stays put — idle is not news.
        XCTAssertNil(
            AttentionState.fromScreen(idle, agent: .codex, hookAuthority: false, current: .free))
        XCTAssertNil(
            AttentionState.fromScreen(idle, agent: .codex, hookAuthority: false, current: .ready))
    }

    // Repeated identical readings must not thrash the state (every change
    // resets stateSince and the escalation timer).
    func testRepeatedReadingsAreStable() {
        XCTAssertNil(
            AttentionState.fromScreen(working, agent: .codex, hookAuthority: false, current: .running))
        XCTAssertNil(
            AttentionState.fromScreen(blocker, agent: .codex, hookAuthority: false, current: .waiting))
    }

    func testNoDetectionChangesNothing() {
        XCTAssertNil(
            AttentionState.fromScreen(nil, agent: .claude, hookAuthority: false, current: .running))
    }
}

final class AgentIntegrationTests: XCTestCase {
    // One script serves every agent, so the command must carry the label and
    // still be recognizable as ours inside a foreign config.
    func testHookCommandCarriesAgentLabel() {
        let cmd = HookInstaller.hookCommand(for: .codex)
        XCTAssertTrue(cmd.hasSuffix(" codex"))
        XCTAssertTrue(HookInstaller.isPlanchetteCommand(cmd))
        XCTAssertEqual(
            HookInstaller.scriptPath(ofCommand: cmd), HookInstaller.hookScriptURL.path)
        // A foreign hook that merely lives in a similar place is not ours.
        XCTAssertFalse(HookInstaller.isPlanchetteCommand("/opt/other/peon.sh claude"))
        // The pre-label form stays recognizable, so upgrades replace it.
        XCTAssertTrue(HookInstaller.isPlanchetteCommand(HookInstaller.hookScriptURL.path))
    }

    func testAgentKindParsesHookLabel() {
        XCTAssertEqual(AgentKind(hookLabel: "claude"), .claude)
        XCTAssertEqual(AgentKind(hookLabel: "Codex"), .codex)
        XCTAssertEqual(AgentKind(hookLabel: "gemini"), .gemini)
        XCTAssertEqual(AgentKind(hookLabel: "aider"), .none)
        XCTAssertEqual(AgentKind(hookLabel: nil), .none)
    }

    // Codex only claims its terminal, so the screen fills the gaps, which is what the
    // fallback layer keys off. The hooked agents report their turns (`AgentHooksTests`).
    func testCodexDoesNotReportFullLifecycle() {
        XCTAssertTrue(AgentKind.claude.reportsFullLifecycle)
        XCTAssertFalse(AgentKind.codex.reportsFullLifecycle)
        XCTAssertFalse(AgentKind.none.reportsFullLifecycle)
    }

    // Codex runs hooks only when the feature is enabled, and its config.toml is
    // the user's file — we edit the one line and touch nothing else.
    func testCodexConfigEnablesHooksFeature() {
        // Fresh file → append the section.
        XCTAssertEqual(
            HookInstaller.codexConfigEnablingHooks(""), "[features]\nhooks = true\n")
        // Existing [features] → insert the key, keep the rest verbatim.
        let existing = "model = \"gpt-5\"\n\n[features]\nweb_search = true\n"
        XCTAssertEqual(
            HookInstaller.codexConfigEnablingHooks(existing),
            "model = \"gpt-5\"\n\n[features]\nhooks = true\nweb_search = true\n")
        // Explicit false → flipped.
        XCTAssertEqual(
            HookInstaller.codexConfigEnablingHooks("[features]\nhooks = false\n"),
            "[features]\nhooks = true\n")
        // Already on → nothing to write.
        XCTAssertNil(HookInstaller.codexConfigEnablingHooks("[features]\nhooks = true\n"))
        // A `hooks` key in someone else's table must not count.
        XCTAssertNotNil(HookInstaller.codexConfigEnablingHooks("[mcp]\nhooks = true\n"))
    }

    // Codex only gets a session claim: a `working` event with no matching
    // `finished` event would leave a terminal purple forever.
    func testCodexInstallsSessionClaimOnly() {
        XCTAssertEqual(HookInstaller.codexEvents, ["SessionStart"])
        XCTAssertTrue(HookInstaller.events.count > HookInstaller.codexEvents.count)
    }
}

final class DropActionTests: XCTestCase {
    private let shot = URL(fileURLWithPath: "/Users/me/Desktop/Screen Shot.png")
    private let doc = URL(fileURLWithPath: "/Users/me/notes.md")

    // The whole point: a screenshot dropped on a live Claude is pasted, not typed.
    func testImagesOnLiveClaudeArePasted() {
        XCTAssertEqual(
            Drop.action(urlString: nil, urls: [shot], string: nil, canPasteImages: true),
            .pasteImages([shot]))
    }

    // No Claude running → ⌃V would be quoted-insert in the shell, so type the path.
    func testImagesWithoutClaudeFallBackToPath() {
        XCTAssertEqual(
            Drop.action(urlString: nil, urls: [shot], string: nil, canPasteImages: false),
            .typeText("/Users/me/Desktop/Screen\\ Shot.png"))
    }

    // A mixed drop stays one consistent line of paths.
    func testMixedDropTypesPaths() {
        XCTAssertEqual(
            Drop.action(urlString: nil, urls: [shot, doc], string: nil, canPasteImages: true),
            .typeText("/Users/me/Desktop/Screen\\ Shot.png /Users/me/notes.md"))
    }

    // Ghostty's precedence for everything that isn't an image drop.
    func testURLBeatsFilesAndStringsStayUnescaped() {
        XCTAssertEqual(
            Drop.action(urlString: "https://a.dev/x y", urls: [doc], string: "s", canPasteImages: true),
            .typeText("https://a.dev/x\\ y"))
        XCTAssertEqual(
            Drop.action(urlString: nil, urls: [], string: "git status", canPasteImages: true),
            .typeText("git status"))
        XCTAssertNil(Drop.action(urlString: nil, urls: [], string: nil, canPasteImages: true))
    }

    func testImageDetectionIsExtensionBasedAndCaseInsensitive() {
        XCTAssertTrue(Drop.isImage(URL(fileURLWithPath: "/a/b.JPEG")))
        XCTAssertTrue(Drop.isImage(URL(fileURLWithPath: "/a/b.webp")))
        XCTAssertFalse(Drop.isImage(URL(fileURLWithPath: "/a/b.pdf")))
        XCTAssertFalse(Drop.isImage(URL(string: "https://a.dev/b.png")!))
    }
}

final class StatusColorTests: XCTestCase {
    // Each state must map to its documented color — this is the whole point of
    // the app (which terminal is idle / in use / waiting / errored).
    func testTintPerState() {
        XCTAssertEqual(AttentionState.ready.tint, Color.green)
        XCTAssertEqual(AttentionState.running.tint, Color.purple)
        XCTAssertEqual(AttentionState.waiting.tint, Color.blue)
        XCTAssertEqual(AttentionState.error.tint, Color.red)
        XCTAssertEqual(AttentionState.free.tint, Color.gray)
    }

    func testEveryStateHasADistinctSymbol() {
        let all: [AttentionState] = [.ready, .running, .waiting, .error, .free]
        XCTAssertEqual(Set(all.map(\.symbol)).count, all.count)
    }

    func testInboxContainsOnlyWaitingAndError() {
        XCTAssertTrue(AttentionState.waiting.needsAttention)
        XCTAssertTrue(AttentionState.error.needsAttention)
        XCTAssertFalse(AttentionState.running.needsAttention)
        XCTAssertFalse(AttentionState.ready.needsAttention)
        XCTAssertFalse(AttentionState.free.needsAttention)
    }

    // Hook events → states (the live "in use / waiting / idle" transitions).
    func testHookEventTransitions() {
        XCTAssertEqual(AttentionState.forHookEvent("UserPromptSubmit"), .running)
        XCTAssertEqual(AttentionState.forHookEvent("Notification"), .waiting)
        XCTAssertEqual(AttentionState.forHookEvent("PermissionRequest"), .waiting)
        XCTAssertEqual(AttentionState.forHookEvent("Stop"), .ready)
        // A subagent finishing is not the turn finishing.
        XCTAssertNil(AttentionState.forHookEvent("SubagentStop"))
        // A tool call is proof the turn is still in flight.
        XCTAssertEqual(AttentionState.forHookEvent("PreToolUse"), .running)
        XCTAssertEqual(AttentionState.forHookEvent("PostToolUse"), .running)
        // Claude exited entirely: nothing to review, the terminal is free.
        XCTAssertEqual(AttentionState.forHookEvent("SessionEnd"), .free)
        XCTAssertNil(AttentionState.forHookEvent("whatever"))
    }

    // A conversation that just began has nothing to review and nothing to
    // answer. `/clear` sends SessionEnd(clear) + SessionStart(clear): landing on
    // gray must not depend on both arriving.
    func testFreshSessionStartIsFree() {
        XCTAssertEqual(AttentionState.forHookEvent("SessionStart", source: "clear"), .free)
        XCTAssertEqual(AttentionState.forHookEvent("SessionStart", source: "startup"), .free)
        XCTAssertEqual(AttentionState.forHookEvent("SessionStart", source: "resume"), .free)
    }

    // Compaction and forking happen mid-turn — they must not clear a running
    // or waiting agent.
    func testMidTurnSessionStartKeepsState() {
        XCTAssertNil(AttentionState.forHookEvent("SessionStart", source: "compact"))
        XCTAssertNil(AttentionState.forHookEvent("SessionStart", source: "fork"))
    }

    // Claude Code sends a Notification after a minute of idling at the prompt.
    // It is not a question: whatever the terminal reported still stands, and
    // turning it blue invents a question nobody asked.
    func testIdleNudgeIsNotAQuestion() {
        XCTAssertNil(AttentionState.forHookEvent(
            "Notification", message: "Claude is waiting for your input"))
        XCTAssertTrue(AttentionState.isIdleNudge("Claude is waiting for your input"))
        // A real permission request still asks.
        XCTAssertEqual(
            AttentionState.forHookEvent(
                "Notification", message: "Claude needs your permission to use Bash"),
            .waiting)
        XCTAssertFalse(AttentionState.isIdleNudge("Claude needs your permission to use Bash"))
        // No message at all: an unrecognized notification counts as a question,
        // because a missed one costs more than a spurious one.
        XCTAssertEqual(AttentionState.forHookEvent("Notification"), .waiting)
        XCTAssertFalse(AttentionState.isIdleNudge(nil))
    }

    // The sequence that used to lie: a tool asks for permission, you grant it,
    // and the terminal kept saying "waiting" until the whole turn ended.
    func testGrantedPermissionStopsAsking() {
        var state = AttentionState.forHookEvent("UserPromptSubmit") ?? .free
        XCTAssertEqual(state, .running)
        state = AttentionState.forHookEvent("PreToolUse") ?? state
        state = AttentionState.forHookEvent(
            "Notification", message: "Claude needs your permission to use Bash") ?? state
        XCTAssertEqual(state, .waiting, "the prompt is on screen")
        // Granting it produces no event of its own — the tool running does.
        state = AttentionState.forHookEvent("PostToolUse") ?? state
        XCTAssertEqual(state, .running, "answered, so it must stop asking")
        state = AttentionState.forHookEvent("Stop") ?? state
        XCTAssertEqual(state, .ready)
    }

    // A turn that spawns subagents must stay purple until it really ends.
    func testSubagentsDoNotEndTheTurn() {
        var state = AttentionState.forHookEvent("UserPromptSubmit") ?? .free
        state = AttentionState.forHookEvent("SubagentStop") ?? state
        XCTAssertEqual(state, .running, "the main agent is still working")
        state = AttentionState.forHookEvent("Stop") ?? state
        XCTAssertEqual(state, .ready)
    }

    // The whole hook surface as one table, so a new event or source can't be
    // wired up without a decision being recorded here. Every event Planchette
    // installs (see HookInstaller.events) must appear, and `nil` must be a
    // deliberate "keep the current state", never an oversight.
    func testHookEventTable() {
        let table: [(event: String, source: String?, expected: AttentionState?)] = [
            ("UserPromptSubmit", nil, .running),
            ("Notification", nil, .waiting),
            ("PermissionRequest", nil, .waiting),
            ("Stop", nil, .ready),
            // Only `Stop` ends a turn. A `Task` subagent finishing leaves the
            // main agent working, so it must not report a result to review.
            ("SubagentStop", nil, nil),
            // A tool call proves the turn moved on — this is what clears a
            // permission you already granted.
            ("PreToolUse", nil, .running),
            ("PostToolUse", nil, .running),
            // A tool call that failed or was refused moves the turn on too.
            ("PostToolUseFailure", nil, .running),
            ("PermissionDenied", nil, .running),
            // A turn that died on an API error waits for you, in red.
            ("StopFailure", nil, .error),
            ("SessionEnd", nil, .free),
            // SessionEnd frees the terminal whatever the reason.
            ("SessionEnd", "clear", .free),
            ("SessionStart", "startup", .free),
            ("SessionStart", "clear", .free),
            ("SessionStart", "resume", .free),
            ("SessionStart", "fork", nil),
            ("SessionStart", "compact", nil),
            // An unknown source is a *new* Claude Code source: treat a fresh
            // conversation as free rather than leaving a stale state behind.
            ("SessionStart", "brand-new-source", .free),
            ("SessionStart", nil, .free),
            // Events we don't install must never move the indicator.
            ("PreCompact", nil, nil),
            ("", nil, nil),
        ]
        for row in table {
            XCTAssertEqual(
                AttentionState.forHookEvent(row.event, source: row.source), row.expected,
                "\(row.event)/\(row.source ?? "-")")
        }
        // Every installed event is covered by the table above.
        let covered = Set(table.map(\.event))
        for event in HookInstaller.events {
            XCTAssertTrue(covered.contains(event), "installed hook \(event) is untested")
        }
    }

    // The exit code decides, and nothing else: not the state the terminal had.
    // (An earlier rule ignored a finished command while the terminal was running
    // or waiting, which left a "?" on the screen for ever after `brew install`
    // had asked its question and ended — or after Ctrl+C.)
    func testCommandFinishIsDecidedByTheExitCodeAlone() {
        XCTAssertEqual(AttentionState.afterCommandFinish(exitCode: 0), .ready, "a clean exit leaves a result")
        for code in [1, 2, 3, 127, 137] {
            XCTAssertEqual(AttentionState.afterCommandFinish(exitCode: code), .error, "exit \(code)")
        }
        // Exit 130 (Ctrl+C) is a deliberate stop — not an error, nothing to review.
        XCTAssertEqual(AttentionState.afterCommandFinish(exitCode: 130), .free)
    }

    // A restart ended every process a saved state describes, except a durable
    // agent that is still alive inside tmux.
    func testNothingRunsAfterARestartThatTheRestartDidNotStart() {
        for saved in [AttentionState.running, .waiting] {
            XCTAssertEqual(AttentionState.afterRestart(saved, agentSurvived: false), .free, "\(saved)")
            XCTAssertEqual(AttentionState.afterRestart(saved, agentSurvived: true), saved, "\(saved) in tmux")
        }
        // A result nobody has looked at is still a result.
        for saved in [AttentionState.ready, .error, .free] {
            XCTAssertEqual(AttentionState.afterRestart(saved, agentSurvived: false), saved)
            XCTAssertEqual(AttentionState.afterRestart(saved, agentSurvived: true), saved)
        }
    }

    // Inbox ordering: error is most urgent, free least.
    func testRankOrdering() {
        XCTAssertLessThan(AttentionState.error.rank, AttentionState.waiting.rank)
        XCTAssertLessThan(AttentionState.waiting.rank, AttentionState.running.rank)
        XCTAssertLessThan(AttentionState.running.rank, AttentionState.ready.rank)
        XCTAssertLessThan(AttentionState.ready.rank, AttentionState.free.rank)
    }

    // Old persisted raw values must land on the right modern state.
    func testRawValueMigration() throws {
        func decode(_ raw: String) throws -> AttentionState {
            try JSONDecoder().decode([AttentionState].self, from: Data("[\"\(raw)\"]".utf8))[0]
        }
        XCTAssertEqual(try decode("working"), .running)
        XCTAssertEqual(try decode("asking"), .waiting)
        XCTAssertEqual(try decode("done"), .ready)
        XCTAssertEqual(try decode("ready"), .ready)
        XCTAssertEqual(try decode("free"), .free)
        XCTAssertEqual(try decode("banana"), .free)
    }

    // The one-line "working on…" label from a submitted prompt.
    func testTaskLineFromPrompt() {
        XCTAssertEqual(TerminalSession.taskLine(fromPrompt: "fix the tests\nand more"), "fix the tests")
        XCTAssertEqual(TerminalSession.taskLine(fromPrompt: "  padded  "), "padded")
        XCTAssertNil(TerminalSession.taskLine(fromPrompt: "\n\n"))
        XCTAssertNil(TerminalSession.taskLine(fromPrompt: ""))
        let long = String(repeating: "x", count: 300)
        XCTAssertEqual(TerminalSession.taskLine(fromPrompt: long)?.count, 120)
    }
}

final class DisplayTitleTests: XCTestCase {
    private func session(osc: String?, custom: String? = nil) -> TerminalSession {
        var s = TerminalSession(groupID: UUID(), workingDirectory: "/tmp/proj")
        s.oscTitle = osc
        s.customTitle = custom
        return s
    }

    func testStripsLeadingStatusGlyph() {
        XCTAssertEqual(session(osc: "✳ Building app").displayTitle, "Building app")
        XCTAssertEqual(session(osc: "● Deploy").displayTitle, "Deploy")
        XCTAssertFalse(session(osc: "✳ Claude Code").displayTitle.hasPrefix("✳"))
    }

    func testKeepsNormalTitles() {
        XCTAssertEqual(session(osc: "npm run dev").displayTitle, "npm run dev")
    }

    func testCustomTitleWins() {
        XCTAssertEqual(session(osc: "✳ x", custom: "My Title").displayTitle, "My Title")
    }

    func testIdleShellPromptShowsFree() {
        L10n.current = .en
        var s = session(osc: "jane.doe@laptop:~/development/work/x")
        s.state = .free
        XCTAssertEqual(s.displayTitle, "free")
    }

    func testDoneShowsFolderNotFree() {
        var s = session(osc: "jane.doe@host:~/x")
        s.state = .ready   // finished = result to review, not a free terminal
        XCTAssertEqual(s.displayTitle, "proj")
    }

    func testRunningWithoutTitleShowsFolderNotFree() {
        var s = session(osc: "jane.doe@host:~/x")
        s.state = .running
        XCTAssertEqual(s.displayTitle, "proj")   // not idle → folder, not "free"
    }

    func testGlyphOnlyIdleShowsFree() {
        L10n.current = .en
        XCTAssertEqual(session(osc: "✳").displayTitle, "free")   // idle by default
    }

    func testShellPromptDetection() {
        XCTAssertTrue(Titles.looksLikeShellPrompt("jane.doe@laptop:~/dev"))
        XCTAssertTrue(Titles.looksLikeShellPrompt("user@host:/path"))
        XCTAssertFalse(Titles.looksLikeShellPrompt("npm run dev"))
        XCTAssertFalse(Titles.looksLikeShellPrompt("Implementiere neues Detail"))
        XCTAssertFalse(Titles.looksLikeShellPrompt("build @scope/pkg"))
    }

    // MARK: Terminals that name themselves (ticket · task)

    func testTaskLabelKeepsAShortPromptAsItIs() {
        XCTAssertEqual(Titles.taskLabel("Add the format switch"), "Add the format switch")
    }

    func testTaskLabelCutsAtAWordBoundary() {
        let label = Titles.taskLabel(
            "Add the format switch to the product menu and cover it with a test", max: 24)
        XCTAssertEqual(label, "Add the format switch…")
        XCTAssertFalse(label!.contains("swi…"), "never cut mid-word")
    }

    // A single word longer than the budget is better cut than reduced to "…".
    func testTaskLabelCutsInsideOneLongWord() {
        XCTAssertEqual(Titles.taskLabel("Donaudampfschifffahrtsgesellschaft", max: 12),
                       "Donaudampfsc…")
    }

    func testTaskLabelCollapsesWhitespaceAndDropsTrailingPunctuation() {
        XCTAssertEqual(Titles.taskLabel("  fix   the   upload spec.  "), "fix the upload spec")
        XCTAssertNil(Titles.taskLabel("   \n  "))
    }

    func testAutoTitleCombinesWhatExists() {
        XCTAssertEqual(Titles.autoTitle(ticket: "ABC-1902", work: "Add the switch"),
                       "ABC-1902 · Add the switch")
        XCTAssertEqual(Titles.autoTitle(ticket: "ABC-1902", work: nil), "ABC-1902")
        XCTAssertEqual(Titles.autoTitle(ticket: nil, work: "Add the switch"), "Add the switch")
        XCTAssertNil(Titles.autoTitle(ticket: nil, work: nil))
    }

    // The task is what I sent this terminal to do; the program's own title
    // changes under it constantly, so the task has to win.
    func testTaskOutranksTheReportedTitle() {
        var s = session(osc: "✳ web-shop")
        s.currentTask = "Fix the flaky upload spec"
        XCTAssertEqual(s.displayTitle, "Fix the flaky upload spec")
    }

    func testReportedTitleIsUsedWhenThereIsNoTask() {
        XCTAssertEqual(session(osc: "npm run dev").displayTitle, "npm run dev")
    }

    func testManualNameStillWinsOverAnAutoTitle() {
        var s = session(osc: "✳ whatever", custom: "watcher")
        s.currentTask = "Fix the flaky upload spec"
        XCTAssertEqual(s.displayTitle, "watcher")
    }

    // A notification row names the checkout by its branch, from the ticket on:
    // the lead-in is the same on every branch one person makes.
    func testBranchIsCutAtTheTicket() {
        XCTAssertEqual(
            Titles.branchFromTicket("marcello/feat/ABC-1902-format-switch"),
            "ABC-1902-format-switch")
        XCTAssertEqual(Titles.branchFromTicket("ABC-1902"), "ABC-1902")
        // No ticket, no meaningful place to cut.
        XCTAssertEqual(Titles.branchFromTicket("main"), "main")
        XCTAssertEqual(Titles.branchFromTicket("feature/big-refactor"), "feature/big-refactor")
        XCTAssertEqual(Titles.branchFromTicket(""), "")
    }

    // The sidebar row carries the path and the last prompt on their own lines, so
    // the name in front of the path is only a rename or the ticket — a name built
    // from the task would repeat the line below it.
    func testRowNameIsTheRenameOrTheTicket() throws {
        var plain = session(osc: "✳ x")
        plain.currentTask = "Fix the flaky upload spec"
        XCTAssertNil(plain.rowName(ticket: nil), "no rename and no ticket branch: the path names it")
        XCTAssertEqual(session(osc: "x", custom: "watcher").rowName(ticket: nil), "watcher")

        let repo = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("rowname-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "ref: refs/heads/marcello/feat/ABC-1902-format-switch\n"
            .write(to: repo.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: repo) }

        var inRepo = TerminalSession(groupID: UUID(), workingDirectory: repo.path)
        inRepo.currentTask = "Add the format switch"
        XCTAssertEqual(inRepo.ticket, "ABC-1902")
        XCTAssertEqual(inRepo.rowName(ticket: inRepo.ticket), "ABC-1902")
        XCTAssertEqual(inRepo.rowName(ticket: Titles.ticket(inBranch: "marcello/feat/ABC-1902-x")), "ABC-1902",
                       "the ticket of the polled branch names it the same way")
        inRepo.customTitle = "watcher"
        XCTAssertEqual(inRepo.rowName(ticket: inRepo.ticket), "watcher", "a rename still wins")
    }

    // Two terminals in the same checkout must not read the same: the ticket
    // comes from the branch, the half after it from each terminal's own task.
    func testTicketAndTaskTogetherInAWorktree() throws {
        let repo = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("titles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "ref: refs/heads/marcello/feat/ABC-1902-format-switch\n"
            .write(to: repo.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: repo) }

        var a = TerminalSession(groupID: UUID(), workingDirectory: repo.path)
        a.currentTask = "Add the format switch to the product menu"
        var b = TerminalSession(groupID: UUID(), workingDirectory: repo.path)
        b.currentTask = "Fix the flaky upload spec"
        let c = TerminalSession(groupID: UUID(), workingDirectory: repo.path)

        XCTAssertEqual(a.displayTitle, "ABC-1902 · Add the format switch to the…")
        XCTAssertEqual(b.displayTitle, "ABC-1902 · Fix the flaky upload spec")
        XCTAssertEqual(c.displayTitle, "ABC-1902", "no task yet: the ticket alone")
        XCTAssertNotEqual(a.displayTitle, b.displayTitle)
    }
}

final class RestoreCommandTests: XCTestCase {
    func testResumesExactSessionAndNeverContinues() {
        let cmd = RestoreCommand.input(
            hasScrollback: false, scrollbackPath: "/x",
            startupCommand: nil, claudeSessionID: "abc", resumeClaude: true, shell: "/bin/zsh") ?? ""
        XCTAssertTrue(cmd.contains("claude --resume abc || [ $? -eq 143 ] || claude --resume || [ $? -eq 143 ] || claude"))
        // Must NOT hijack another terminal's conversation via --continue.
        XCTAssertFalse(cmd.contains("--continue"))
    }

    func testSkipsScrollbackReplayWhenResumingClaude() {
        // Claude redraws its own conversation, so we don't cat its TUI snapshot.
        let cmd = RestoreCommand.input(
            hasScrollback: true, scrollbackPath: "/x",
            startupCommand: nil, claudeSessionID: "abc", resumeClaude: true) ?? ""
        XCTAssertFalse(cmd.contains("cat "))
        XCTAssertTrue(cmd.contains("claude --resume abc"))
    }

    func testReplaysScrollbackForPlainTerminal() {
        let cmd = RestoreCommand.input(
            hasScrollback: true, scrollbackPath: "/tmp/s b.txt",
            startupCommand: nil, claudeSessionID: nil, resumeClaude: true) ?? ""
        XCTAssertTrue(cmd.contains("clear; cat "))
        XCTAssertFalse(cmd.contains("claude"))
    }

    func testEscapesSingleQuotesInPath() {
        let cmd = RestoreCommand.input(
            hasScrollback: true, scrollbackPath: "/a'b.txt",
            startupCommand: nil, claudeSessionID: nil, resumeClaude: false) ?? ""
        XCTAssertTrue(cmd.contains("'/a'\\''b.txt'"))
    }

    func testNoCommandsWhenNothingToRestore() {
        XCTAssertNil(RestoreCommand.input(
            hasScrollback: false, scrollbackPath: "/x",
            startupCommand: nil, claudeSessionID: nil, resumeClaude: true))
    }

    func testStartupCommandIncluded() {
        let cmd = RestoreCommand.input(
            hasScrollback: false, scrollbackPath: "/x",
            startupCommand: "npm run dev", claudeSessionID: nil, resumeClaude: false) ?? ""
        XCTAssertTrue(cmd.contains("npm run dev"))
    }

    // Pending input is re-typed at the prompt WITHOUT a trailing newline (so it
    // never auto-runs), and only for a plain shell.
    func testPendingInputTypedButNotSent() {
        let cmd = RestoreCommand.input(
            hasScrollback: false, scrollbackPath: "/x",
            startupCommand: nil, claudeSessionID: nil, resumeClaude: false,
            pendingInput: "git push") ?? ""
        XCTAssertEqual(cmd, "git push")          // no trailing newline
        XCTAssertFalse(cmd.hasSuffix("\n"))
    }

    func testPendingInputAfterScrollbackReplay() {
        let cmd = RestoreCommand.input(
            hasScrollback: true, scrollbackPath: "/tmp/s.txt",
            startupCommand: nil, claudeSessionID: nil, resumeClaude: false,
            pendingInput: "make test") ?? ""
        XCTAssertTrue(cmd.contains("clear; cat "))
        XCTAssertTrue(cmd.hasSuffix("make test"))  // sits at the prompt after replay
    }

    func testPendingInputSkippedWhenResumingClaude() {
        // Would land in Claude's TUI, not the shell — so we don't inject it.
        let cmd = RestoreCommand.input(
            hasScrollback: false, scrollbackPath: "/x",
            startupCommand: nil, claudeSessionID: "abc", resumeClaude: true,
            pendingInput: "secret") ?? ""
        XCTAssertFalse(cmd.contains("secret"))
    }

    func testPendingInputSkippedWithStartupCommand() {
        let cmd = RestoreCommand.input(
            hasScrollback: false, scrollbackPath: "/x",
            startupCommand: "npm run dev", claudeSessionID: nil, resumeClaude: false,
            pendingInput: "ls") ?? ""
        XCTAssertFalse(cmd.hasSuffix("ls"))
    }
}

final class ClaudeResumeTests: XCTestCase {
    func testEncodedProjectName() {
        XCTAssertEqual(
            ClaudeResume.encodedProjectName("/Users/jane.doe/development/work/web-shop-2"),
            "-Users-jane-doe-development-work-web-shop-2")
    }

    func testSessionIDFromTranscriptPath() {
        XCTAssertEqual(ClaudeResume.sessionID(fromTranscriptPath: "/a/b/abc-123.jsonl"), "abc-123")
        XCTAssertNil(ClaudeResume.sessionID(fromTranscriptPath: "/a/b/notes.txt"))
        XCTAssertNil(ClaudeResume.sessionID(fromTranscriptPath: "/a/b/.jsonl"))
    }

    private let cwd = "/Users/me/proj"

    private func makeProject() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(ClaudeResume.encodedProjectName(cwd)),
            withIntermediateDirectories: true)
        return root
    }

    private func writeTranscript(_ root: URL, _ id: String, ageSeconds: TimeInterval) throws {
        let url = root.appendingPathComponent(ClaudeResume.encodedProjectName(cwd))
            .appendingPathComponent("\(id).jsonl")
        try "{}".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-ageSeconds)], ofItemAtPath: url.path)
    }

    func testPrefersRecordedTranscriptWhenItExists() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "exact-id", ageSeconds: 100)
        try writeTranscript(root, "newer-other", ageSeconds: 1)
        let tp = root.appendingPathComponent(ClaudeResume.encodedProjectName(cwd))
            .appendingPathComponent("exact-id.jsonl").path
        XCTAssertEqual(ClaudeResume.resolveSessionID(
            claudeSessionID: "stale", transcriptPath: tp, currentDirectory: cwd, projectsDir: root), "exact-id")
    }

    // A terminal that never ran Claude resumes nothing, however many
    // transcripts its folder has — they belong to other terminals.
    func testNothingRecordedResumesNothing() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "old", ageSeconds: 100)
        try writeTranscript(root, "newest", ageSeconds: 1)
        XCTAssertNil(ClaudeResume.resolveSessionID(
            claudeSessionID: nil, transcriptPath: nil, currentDirectory: cwd, projectsDir: root))
    }

    func testUsesRecordedIDWhenTranscriptExistsButPathGone() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "known", ageSeconds: 10)
        XCTAssertEqual(ClaudeResume.resolveSessionID(
            claudeSessionID: "known", transcriptPath: "/nope/gone.jsonl", currentDirectory: cwd, projectsDir: root), "known")
    }

    func testStaleIDFallsBackToNewestTranscript() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "actual", ageSeconds: 1)
        XCTAssertEqual(ClaudeResume.resolveSessionID(
            claudeSessionID: "stale-no-file", transcriptPath: nil, currentDirectory: cwd, projectsDir: root), "actual")
    }

    func testNilWhenNoHistoryAtAll() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(ClaudeResume.resolveSessionID(
            claudeSessionID: nil, transcriptPath: nil, currentDirectory: cwd, projectsDir: root))
    }

    // MARK: resolveAll — several tabs of one project must never share a conversation

    private func transcriptPath(_ root: URL, _ id: String) -> String {
        root.appendingPathComponent(ClaudeResume.encodedProjectName(cwd))
            .appendingPathComponent("\(id).jsonl").path
    }

    private func terminal(_ id: String? = nil, _ tp: String? = nil) -> ClaudeResume.Terminal {
        ClaudeResume.Terminal(
            id: UUID(), claudeSessionID: id, transcriptPath: tp, currentDirectory: cwd)
    }

    func testEachTabKeepsItsOwnConversation() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "conv-a", ageSeconds: 100)
        try writeTranscript(root, "conv-b", ageSeconds: 1)
        let a = terminal("conv-a", transcriptPath(root, "conv-a"))
        let b = terminal("conv-b", transcriptPath(root, "conv-b"))
        let resolved = ClaudeResume.resolveAll([a, b], projectsDir: root)
        XCTAssertEqual(resolved[a.id], "conv-a")
        XCTAssertEqual(resolved[b.id], "conv-b")
    }

    // The reported bug's poisoned state: several tabs recorded the SAME id
    // (a past restore converged them). They must come back with DISTINCT
    // conversations — first keeps the shared one, the rest spread onto the
    // project's remaining transcripts, newest first.
    func testTabsPoisonedWithSameIDSpreadOntoDistinctTranscripts() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "shared", ageSeconds: 1)
        try writeTranscript(root, "other-1", ageSeconds: 100)
        try writeTranscript(root, "other-2", ageSeconds: 200)
        let tabs = (0..<3).map { _ in terminal("shared", transcriptPath(root, "shared")) }
        let resolved = ClaudeResume.resolveAll(tabs, projectsDir: root)
        XCTAssertEqual(resolved[tabs[0].id], "shared")
        XCTAssertEqual(resolved[tabs[1].id], "other-1")
        XCTAssertEqual(resolved[tabs[2].id], "other-2")
    }

    // A later tab's exact record must beat an earlier tab's weak fallback —
    // the earlier tab must not steal the later one's conversation.
    func testExactRecordBeatsEarlierTabsFallback() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "newest", ageSeconds: 1)
        try writeTranscript(root, "older", ageSeconds: 100)
        let stale = terminal("gone-id", nil)                              // falls back
        let exact = terminal("newest", transcriptPath(root, "newest"))    // exact match
        let resolved = ClaudeResume.resolveAll([stale, exact], projectsDir: root)
        XCTAssertEqual(resolved[exact.id], "newest")
        XCTAssertEqual(resolved[stale.id], "older")
    }

    // A plain-shell tab (no Claude evidence) next to a Claude tab must not
    // hijack a conversation on restore.
    func testPlainShellTabDoesNotHijackAConversation() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "conv-a", ageSeconds: 1)
        try writeTranscript(root, "conv-old", ageSeconds: 100)
        let claudeTab = terminal("conv-a", transcriptPath(root, "conv-a"))
        let shellTab = terminal()
        let resolved = ClaudeResume.resolveAll([claudeTab, shellTab], projectsDir: root)
        XCTAssertEqual(resolved[claudeTab.id], "conv-a")
        XCTAssertNil(resolved[shellTab.id])
    }

    // The reported bug: a project's SOLE tab, in which Claude never ran, used
    // to inherit the folder's newest transcript — so restoring a plain shell
    // (or a `npm run dev`) tab launched somebody else's conversation.
    func testSoleTabWithoutRecordsStaysAPlainShell() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "only", ageSeconds: 1)
        let tab = terminal()
        let resolved = ClaudeResume.resolveAll([tab], projectsDir: root)
        XCTAssertNil(resolved[tab.id])
    }

    // A tab that DID run Claude still recovers the folder's newest transcript
    // when its own record went stale — the recovery step 95cd4a0 added.
    func testSoleTabWithAStaleRecordStillRecoversNewest() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "only", ageSeconds: 1)
        let tab = terminal("gone-id", "/nope/gone.jsonl")
        let resolved = ClaudeResume.resolveAll([tab], projectsDir: root)
        XCTAssertEqual(resolved[tab.id], "only")
    }

    // More poisoned tabs than transcripts: the leftover tab restores as a
    // plain shell rather than duplicating a conversation another tab owns.
    func testLeftoverPoisonedTabGetsNoConversation() throws {
        let root = try makeProject(); defer { try? FileManager.default.removeItem(at: root) }
        try writeTranscript(root, "shared", ageSeconds: 1)
        let tabs = (0..<2).map { _ in terminal("shared", transcriptPath(root, "shared")) }
        let resolved = ClaudeResume.resolveAll(tabs, projectsDir: root)
        XCTAssertEqual(resolved[tabs[0].id], "shared")
        XCTAssertNil(resolved[tabs[1].id])
    }
}

// MARK: Snooze — "not now, remind me then"

/// The one "how long ago" label in the app: the sidebar, the notifications
/// panel, the folder overview and the quick switcher all render this.
final class WaitingTimeTests: XCTestCase {
    /// An age label redraws exactly where its text changes, counted from the start.
    func testAnAgeLabelRedrawsWhereItsTextChanges() {
        let since = Date(timeIntervalSince1970: 1_000_000)
        func next(_ age: TimeInterval) -> TimeInterval {
            AgeSchedule.nextChange(after: since.addingTimeInterval(age), since: since).timeIntervalSince(since)
        }
        XCTAssertEqual(next(0), 1)
        XCTAssertEqual(next(59.5), 60)
        XCTAssertEqual(next(60), 120)
        XCTAssertEqual(next(61), 120)
        XCTAssertEqual(next(86_399), 86_400)
        XCTAssertEqual(next(86_400 + 10), 86_400 + 3_600)
        XCTAssertEqual(next(8 * 86_400 + 5), 9 * 86_400)
        XCTAssertEqual(next(-30), 1)
        // Every step changes the text, and no change falls between two steps.
        var age: TimeInterval = 0
        while age < 10 * 86_400 {
            let after = next(age)
            XCTAssertNotEqual(WaitingTimeText.format(age), WaitingTimeText.format(after), "\(age)")
            XCTAssertEqual(WaitingTimeText.format(age), WaitingTimeText.format(after - 0.5), "\(age)")
            age = after
        }
    }

    func testUsesUnitSymbols() {
        XCTAssertEqual(WaitingTimeText.format(0), "0s")
        XCTAssertEqual(WaitingTimeText.format(42), "42s")
        XCTAssertEqual(WaitingTimeText.format(59), "59s")
        XCTAssertEqual(WaitingTimeText.format(60), "1m")
        XCTAssertEqual(WaitingTimeText.format(59 * 60), "59m")
        XCTAssertEqual(WaitingTimeText.format(80 * 60), "1h 20m")
        XCTAssertEqual(WaitingTimeText.format(3 * 3600 + 25 * 60), "3h 25m")
        XCTAssertEqual(WaitingTimeText.format(50 * 3600), "2d 2h")
        XCTAssertEqual(WaitingTimeText.format(9 * 86400), "1w 2d")
    }

    // The smaller unit only earns its space while it says something.
    func testDropsAZeroRemainder() {
        XCTAssertEqual(WaitingTimeText.format(2 * 3600), "2h")
        XCTAssertEqual(WaitingTimeText.format(3 * 86400), "3d")
        XCTAssertEqual(WaitingTimeText.format(14 * 86400), "2w")
    }

    // The label redraws every second while it counts seconds, then once a
    // minute — otherwise "3s" would stand there for most of a minute.
    func testScheduleTicksPerSecondOnlyWhileFresh() {
        let since = Date(timeIntervalSinceReferenceDate: 0)
        let fresh = AgeSchedule(since: since).entries(from: since, mode: .normal)
        XCTAssertEqual(fresh.next(), since)
        XCTAssertEqual(fresh.next(), since.addingTimeInterval(1))

        let old = AgeSchedule(since: since)
            .entries(from: since.addingTimeInterval(600), mode: .normal)
        XCTAssertEqual(old.next(), since.addingTimeInterval(600))
        XCTAssertEqual(old.next(), since.addingTimeInterval(660))
    }

    // A clock that moved backwards must not print a count from the future.
    func testNegativeIntervalReadsAsZero() {
        XCTAssertEqual(WaitingTimeText.format(-90), "0s")
    }
}

final class SnoozeTests: XCTestCase {
    private var utc: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    private func date(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.date(from: iso)!
    }

    func testHourOptionsAreExactOffsets() {
        let now = date("2026-08-10T14:05:00Z")
        XCTAssertEqual(SnoozeOption.oneHour.date(from: now), now.addingTimeInterval(3600))
        XCTAssertEqual(SnoozeOption.twoHours.date(from: now), now.addingTimeInterval(7200))
    }

    // The morning option means "the next 9:00", not "+24h": snoozing at 22:00
    // must land the next morning, not the one after.
    func testTomorrowMorningIsTheNextNineOClock() {
        let evening = date("2026-08-10T22:00:00Z")
        XCTAssertEqual(
            SnoozeOption.tomorrowMorning.date(from: evening, calendar: utc),
            date("2026-08-11T09:00:00Z"))
    }

    // Snoozing at 3 in the morning: the next 9:00 is today's, hours away —
    // waiting a further day would be a reminder nobody asked for.
    func testEarlyMorningSnoozeLandsTheSameDay() {
        let night = date("2026-08-10T03:00:00Z")
        XCTAssertEqual(
            SnoozeOption.tomorrowMorning.date(from: night, calendar: utc),
            date("2026-08-10T09:00:00Z"))
    }

    // Exactly 9:00 is not "still ahead" — it would fire instantly.
    func testAtNineExactlyGoesToTheNextDay() {
        let nine = date("2026-08-10T09:00:00Z")
        XCTAssertEqual(
            SnoozeOption.tomorrowMorning.date(from: nine, calendar: utc),
            date("2026-08-11T09:00:00Z"))
    }

    func testQuietWhileEitherSnoozeRuns() {
        let now = date("2026-08-10T12:00:00Z")
        let later = date("2026-08-10T13:00:00Z")
        let earlier = date("2026-08-10T11:00:00Z")
        XCTAssertTrue(Snooze.isActive(sessionUntil: later, groupUntil: nil, now: now),
                      "the terminal's own snooze silences it")
        XCTAssertTrue(Snooze.isActive(sessionUntil: nil, groupUntil: later, now: now),
                      "a snoozed project silences its terminals")
        XCTAssertTrue(Snooze.isActive(sessionUntil: earlier, groupUntil: later, now: now),
                      "the longer of the two decides")
        XCTAssertFalse(Snooze.isActive(sessionUntil: earlier, groupUntil: earlier, now: now))
        XCTAssertFalse(Snooze.isActive(sessionUntil: nil, groupUntil: nil, now: now))
    }

    func testEndIsTheLaterOfBoth() {
        let a = date("2026-08-10T13:00:00Z"), b = date("2026-08-10T15:00:00Z")
        XCTAssertEqual(Snooze.end(sessionUntil: a, groupUntil: b), b)
        XCTAssertEqual(Snooze.end(sessionUntil: nil, groupUntil: b), b)
        XCTAssertNil(Snooze.end(sessionUntil: nil, groupUntil: nil))
    }

    // A snooze is persisted state: a restart must not un-silence a terminal.
    func testSnoozeSurvivesEncoding() throws {
        var session = TerminalSession(groupID: UUID(), workingDirectory: "/tmp")
        session.snoozedUntil = date("2026-08-10T13:00:00Z")
        let data = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(TerminalSession.self, from: data)
        XCTAssertEqual(decoded.snoozedUntil, session.snoozedUntil)
    }

    // State written before snoozing existed decodes as "not snoozed".
    func testOlderStateDecodesUnsnoozed() throws {
        let json = """
        {"id":"\(UUID().uuidString)","groupID":"\(UUID().uuidString)","workingDirectory":"/tmp"}
        """
        let session = try JSONDecoder().decode(TerminalSession.self, from: Data(json.utf8))
        XCTAssertNil(session.snoozedUntil)
    }
}

// MARK: Project folders (grouping projects in one window's sidebar)

final class ProjectFolderTests: XCTestCase {
    func testLooseGroupsAreThoseInNoFolder() {
        let a = UUID(), b = UUID(), c = UUID()
        var window = WindowModel()
        window.groupIDs = [a, b, c]
        var folder = ProjectFolder(name: "acme")
        folder.groupIDs = [b]
        window.folders = [folder]
        XCTAssertEqual(window.looseGroupIDs, [a, c])
        XCTAssertEqual(window.folder(of: b)?.name, "acme")
        XCTAssertNil(window.folder(of: a))
    }

    // A window written before folders existed must still decode — the
    // synthesized decoder would have demanded the key.
    func testWindowWithoutFoldersDecodes() throws {
        let json = """
        {"id":"\(UUID().uuidString)","groupIDs":[]}
        """
        let window = try JSONDecoder().decode(WindowModel.self, from: Data(json.utf8))
        XCTAssertTrue(window.folders.isEmpty)
    }

    // MARK: Dragging projects between folders (WindowModel.move)

    private func window(_ groups: [UUID], folders: [(String, [UUID])] = []) -> WindowModel {
        var window = WindowModel()
        window.groupIDs = groups
        window.folders = folders.map { name, ids in
            var folder = ProjectFolder(name: name)
            folder.groupIDs = ids
            return folder
        }
        window.normalizeGroupOrder()
        return window
    }

    func testDropOnFolderFilesTheProject() {
        let a = UUID(), b = UUID(), c = UUID()
        var w = window([a, b, c], folders: [("box", [a])])
        w.move([c], toFolder: w.folders[0].id)
        XCTAssertEqual(w.folders[0].groupIDs, [a, c])
        XCTAssertEqual(w.looseGroupIDs, [b])
    }

    func testDropOnLooseZoneTakesItOutOfTheFolder() {
        let a = UUID(), b = UUID()
        var w = window([a, b], folders: [("box", [a, b])])
        w.move([a], toFolder: nil)
        XCTAssertEqual(w.folders[0].groupIDs, [b])
        XCTAssertEqual(w.looseGroupIDs, [a])
    }

    // Dropping on a project means "next to this one" — including landing in
    // whatever folder that project lives in.
    func testDropBeforeAProjectInsertsAtThatPosition() {
        let a = UUID(), b = UUID(), c = UUID()
        var w = window([a, b, c], folders: [("box", [a, b])])
        w.move([c], toFolder: w.folders[0].id, before: b)
        XCTAssertEqual(w.folders[0].groupIDs, [a, c, b])
    }

    func testMoveBetweenFoldersLeavesTheOldOne() {
        let a = UUID(), b = UUID()
        var w = window([a, b], folders: [("one", [a]), ("two", [b])])
        let two = w.folders[1].id
        w.move([a], toFolder: two)
        XCTAssertEqual(w.folders[0].groupIDs, [])
        XCTAssertEqual(w.folders[1].groupIDs, [b, a])
        XCTAssertNil(w.folder(of: a).map { $0.name == "one" }.flatMap { $0 ? true : nil })
    }

    // A dragged multi-selection is ONE move, and keeps the order you saw.
    func testMovingSeveralKeepsTheirOrder() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        var w = window([a, b, c, d], folders: [("box", [])])
        w.move([c, a], toFolder: w.folders[0].id)
        XCTAssertEqual(w.folders[0].groupIDs, [a, c], "sidebar order, not click order")
        XCTAssertEqual(w.looseGroupIDs, [b, d])
    }

    func testReorderingWithinTheTopLevel() {
        let a = UUID(), b = UUID(), c = UUID()
        var w = window([a, b, c])
        w.move([c], toFolder: nil, before: a)
        XCTAssertEqual(w.looseGroupIDs, [c, a, b])
    }

    // Dropping a project on itself must not reshuffle anything.
    func testDropOnItselfIsANoOp() {
        let a = UUID(), b = UUID()
        var w = window([a, b], folders: [("box", [a, b])])
        let before = w
        w.move([a], toFolder: w.folders[0].id, before: a)
        XCTAssertEqual(w.folders[0].groupIDs, before.folders[0].groupIDs)
    }

    // A project from another window (or one already closed) is not ours to move.
    func testUnknownProjectsAreIgnored() {
        let a = UUID(), stranger = UUID()
        var w = window([a], folders: [("box", [])])
        w.move([stranger], toFolder: w.folders[0].id)
        XCTAssertEqual(w.folders[0].groupIDs, [])
        XCTAssertEqual(w.looseGroupIDs, [a])
    }

    // groupIDs must keep holding every project of the window: it is what
    // sanitizeWindows uses to decide a project lives here at all, so losing an
    // id here would quietly move the project to another window.
    func testEveryProjectStaysInTheWindow() {
        let ids = (0..<5).map { _ in UUID() }
        var w = window(ids, folders: [("one", [ids[0], ids[1]]), ("two", [ids[2]])])
        w.move([ids[3], ids[0]], toFolder: w.folders[1].id)
        w.move([ids[1]], toFolder: nil)
        XCTAssertEqual(Set(w.groupIDs), Set(ids))
        XCTAssertEqual(w.groupIDs.count, ids.count, "no duplicates either")
    }

    func testFolderRoundTrips() throws {
        var folder = ProjectFolder(name: "side")
        folder.color = .teal
        folder.collapsed = true
        folder.groupIDs = [UUID()]
        let decoded = try JSONDecoder().decode(
            ProjectFolder.self, from: try JSONEncoder().encode(folder))
        XCTAssertEqual(decoded, folder)
    }

    // A folder written before `collapsed`/`color` existed keeps working.
    func testFolderDecodesWithoutOptionalFields() throws {
        let json = """
        {"id":"\(UUID().uuidString)","name":"box"}
        """
        let folder = try JSONDecoder().decode(ProjectFolder.self, from: Data(json.utf8))
        XCTAssertFalse(folder.collapsed)
        XCTAssertEqual(folder.color, .none)
        XCTAssertTrue(folder.groupIDs.isEmpty)
    }
}

// MARK: Folder overview (what a selected folder shows in the main area)

final class FolderOverviewTests: XCTestCase {
    private func session(_ state: AttentionState, since: Date = Date(),
                         message: String? = nil) -> TerminalSession {
        var s = TerminalSession(groupID: UUID(), workingDirectory: "/tmp/proj")
        s.state = state
        s.stateSince = since
        s.lastMessage = message
        return s
    }

    // A folder overview and a project can't both own the main area: picking a
    // project has to take the overview down, or the sidebar selection and what
    // is on screen drift apart.
    func testSelectingAProjectLeavesTheFolderOverview() {
        let folder = UUID(), project = UUID()
        var window = WindowModel()
        window.selectedFolderID = folder
        window.selectGroup(project)
        XCTAssertEqual(window.selectedGroupID, project)
        XCTAssertNil(window.selectedFolderID)
    }

    // A window written before the overview existed must still decode.
    func testWindowWithoutSelectedFolderDecodes() throws {
        let json = """
        {"id":"\(UUID().uuidString)","groupIDs":[]}
        """
        let window = try JSONDecoder().decode(WindowModel.self, from: Data(json.utf8))
        XCTAssertNil(window.selectedFolderID)
    }

    // The project badge must show the worst thing going on, never the calmest.
    func testProjectBadgeShowsTheMostUrgentState() {
        XCTAssertEqual(AttentionState.mostUrgent(of: [.free, .error, .running]), .error)
        XCTAssertEqual(AttentionState.mostUrgent(of: [.ready, .waiting]), .waiting)
        XCTAssertEqual(AttentionState.mostUrgent(of: [.free, .ready]), .ready)
        XCTAssertEqual(AttentionState.mostUrgent(of: []), .free, "no terminals = nothing going on")
    }

    func testFeedIsNewestFirst() {
        let old = session(.waiting, since: Date(timeIntervalSince1970: 100), message: "old?")
        let new = session(.error, since: Date(timeIntervalSince1970: 900), message: "boom")
        XCTAssertEqual(ActivityFeed.entries([old, new]).map(\.id), [new.id, old.id])
    }

    // A terminal with nothing to say is not a notification.
    func testFeedSkipsTerminalsWithoutAMessage() {
        let quiet = session(.free, message: "ignored while free")
        let silent = session(.ready)
        let loud = session(.waiting, message: "may I?")
        XCTAssertEqual(ActivityFeed.entries([quiet, silent, loud]).map(\.id), [loud.id])
    }

    func testFeedIsCapped() {
        let many = (0..<10).map {
            session(.waiting, since: Date(timeIntervalSince1970: Double($0)), message: "q\($0)")
        }
        XCTAssertEqual(ActivityFeed.entries(many, limit: 3).count, 3)
    }
}

// MARK: Presets (saved arrangements)

final class PresetTests: XCTestCase {
    // A preset's splits are stored by terminal index: the session ids it was
    // saved from are gone by the time it is opened again.
    func testLayoutRoundTripsThroughIndices() {
        let a = UUID(), b = UUID(), c = UUID()
        let live = SplitLayout.row([.leaf(a), .column([.leaf(b), .leaf(c)])])
        let stored = PresetLayout.from(live, sessionIDs: [a, b, c])
        XCTAssertEqual(stored, .row([.leaf(0), .column([.leaf(1), .leaf(2)])]))

        let x = UUID(), y = UUID(), z = UUID()
        XCTAssertEqual(
            stored?.resolved(with: [x, y, z]),
            .row([.leaf(x), .column([.leaf(y), .leaf(z)])]),
            "the arrangement must be rebuilt onto the freshly created terminals")
    }

    func testLayoutDropsPanesThatNoLongerExist() {
        let a = UUID(), b = UUID()
        let stored = PresetLayout.from(.row([.leaf(a), .leaf(b)]), sessionIDs: [a, b])
        // Opened with only one terminal: the missing leaf collapses away.
        XCTAssertEqual(stored?.resolved(with: [a]), .leaf(a))
    }

    func testLayoutIgnoresSessionsOutsideTheProject() {
        let a = UUID(), stray = UUID()
        XCTAssertEqual(PresetLayout.from(.row([.leaf(a), .leaf(stray)]), sessionIDs: [a]), .leaf(0))
        XCTAssertNil(PresetLayout.from(.leaf(stray), sessionIDs: [a]))
    }

    func testPresetRoundTrips() throws {
        var project = PresetProject(name: "web-shop")
        project.folderName = "acme"
        project.viewMode = .cluster
        project.clusterLayout = .row([.leaf(0), .leaf(1)])
        var terminal = PresetTerminal(workingDirectory: "/tmp/x")
        terminal.startupCommand = "pnpm dev"
        terminal.tags = ["wip"]
        project.terminals = [terminal, PresetTerminal(workingDirectory: "/tmp/y")]
        let preset = Preset(name: "Frontend", projects: [project])

        let decoded = try JSONDecoder().decode(
            [Preset].self, from: try JSONEncoder().encode([preset]))
        XCTAssertEqual(decoded, [preset])
        XCTAssertEqual(decoded[0].terminalCount, 2)
    }

    // A preset is a template: it must never carry a Claude conversation id,
    // or opening it twice would put two terminals on the same conversation.
    func testPresetCarriesNoConversationID() throws {
        var terminal = PresetTerminal(workingDirectory: "/tmp/x")
        terminal.customTitle = "agent"
        let data = try JSONEncoder().encode(terminal)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.lowercased().contains("claude"))
        XCTAssertFalse(json.lowercased().contains("session"))
    }
}

// MARK: Help catalogue (the searchable feature list)

final class HelpTests: XCTestCase {
    // Every entry resolves to real text — a catalogue that lists a key nobody
    // translated would show the raw key to the user.
    func testEveryEntryHasText() {
        L10n.current = .en
        for section in Help.sections {
            XCTAssertFalse(L10n.t(section.titleKey).isEmpty, "\(section.titleKey)")
            for entry in section.entries {
                XCTAssertFalse(L10n.t(entry.titleKey).isEmpty, "\(entry.titleKey)")
                XCTAssertNotEqual(L10n.t(entry.titleKey), entry.titleKey.rawValue,
                                  "untranslated: \(entry.titleKey)")
                if let detail = entry.detailKey {
                    XCTAssertNotEqual(L10n.t(detail), detail.rawValue, "untranslated: \(detail)")
                }
            }
        }
    }

    // The Help tab lists each section with ForEach: two entries with one id make SwiftUI
    // draw one of them twice or drop it (the dev-server title stood in two places).
    func testEveryEntryHasItsOwnID() {
        for section in Help.sections {
            let ids = section.entries.map(\.id)
            XCTAssertEqual(Set(ids).count, ids.count, "duplicate id in \(section.titleKey)")
        }
    }

    func testSearchMatchesTitleAndDetail() {
        L10n.current = .en
        XCTAssertFalse(Help.sections(matching: "folder").isEmpty)
        XCTAssertFalse(Help.sections(matching: "⌘K").isEmpty, "shortcuts are searchable")
        // Every word has to hit, so a two-word query narrows instead of widening.
        XCTAssertTrue(Help.sections(matching: "folder zzzz").isEmpty)
    }

    func testEmptyQueryReturnsEverything() {
        XCTAssertEqual(Help.sections(matching: "   ").count, Help.sections.count)
    }

    func testFeatureRequestURLIsAGitHubIssue() throws {
        let url = try XCTUnwrap(Help.featureRequestURL(version: "9.9.9"))
        XCTAssertEqual(url.host, "github.com")
        XCTAssertTrue(url.path.hasSuffix("/issues/new"))
        let query = try XCTUnwrap(url.query)
        XCTAssertTrue(query.contains("labels=enhancement"))
        XCTAssertTrue(url.absoluteString.contains("9.9.9"), "the build goes in the body")
    }
}

final class LocalizationTests: XCTestCase {
    func testEveryKeyHasEnglishBase() {
        // English is the fallback table; every key must resolve there.
        L10n.current = .en
        for key in LKey.allCases {
            XCTAssertFalse(L10n.t(key).isEmpty, "missing English string for \(key)")
        }
    }

    func testResolvedNeverReturnsSystem() {
        XCTAssertNotEqual(AppLanguage.system.resolved, .system)
    }
}


final class DevServerScannerTests: XCTestCase {
    func testParseListenersReadsPidCommandPort() {
        let output = """
        p870
        cCode Helper (Plugin)
        f42
        n127.0.0.1:60054
        p18533
        cnode
        f46
        n127.0.0.1:8080
        """
        let listeners = DevServerScanner.parseListeners(output)
        XCTAssertEqual(listeners, [
            DevServerScanner.Listener(pid: 870, command: "Code Helper (Plugin)", port: 60054),
            DevServerScanner.Listener(pid: 18533, command: "node", port: 8080),
        ])
    }

    func testParseListenersDedupesIPv4AndIPv6Twins() {
        let output = """
        p100
        cnode
        f16
        n*:3000
        f17
        n[::1]:3000
        """
        XCTAssertEqual(DevServerScanner.parseListeners(output).count, 1)
    }

    func testParseCwdsMapsPidToDirectory() {
        let output = """
        p870
        fcwd
        n/
        p18533
        fcwd
        n/Users/x/dev/repo
        """
        XCTAssertEqual(DevServerScanner.parseCwds(output), [870: "/", 18533: "/Users/x/dev/repo"])
    }

    func testIsPathUnderRespectsComponentBoundaries() {
        XCTAssertTrue(DevServerScanner.isPath("/a/b", under: "/a/b"))
        XCTAssertTrue(DevServerScanner.isPath("/a/b/c", under: "/a/b"))
        XCTAssertFalse(DevServerScanner.isPath("/a/barn", under: "/a/b"))
    }

    func testMatchAttributesServerInsideProjectDirectory() {
        let group = UUID()
        let found = DevServerScanner.match(
            listeners: [.init(pid: 1, command: "node", port: 8080)],
            cwds: [1: "/dev/repo/packages/app"],
            projectDirs: [group: ["/dev/repo"]],
            isProjectRoot: { _ in false })
        XCTAssertEqual(found[group]?.map(\.port), [8080])
    }

    func testMatchAcceptsServerAtRepoRootAboveTerminal() {
        // Server started at the repo root (e.g. in an IDE terminal), while the
        // Planchette terminal sits in a package below it.
        let group = UUID()
        let found = DevServerScanner.match(
            listeners: [.init(pid: 1, command: "node", port: 5173)],
            cwds: [1: "/dev/repo"],
            projectDirs: [group: ["/dev/repo/packages/app"]],
            isProjectRoot: { $0 == "/dev/repo" })
        XCTAssertEqual(found[group]?.map(\.port), [5173])
    }

    func testMatchRejectsAncestorThatIsNoProjectRoot() {
        // A listener in ~/development must not claim every project below it.
        let group = UUID()
        let found = DevServerScanner.match(
            listeners: [.init(pid: 1, command: "node", port: 3000)],
            cwds: [1: "/Users/x/development"],
            projectDirs: [group: ["/Users/x/development/repo"]],
            isProjectRoot: { _ in false })
        XCTAssertTrue(found.isEmpty)
    }

    func testMatchSkipsEphemeralInspectorAndIDEHelperPorts() {
        let group = UUID()
        let found = DevServerScanner.match(
            listeners: [
                .init(pid: 1, command: "node", port: 55000),          // ephemeral
                .init(pid: 2, command: "node", port: 9229),           // inspector
                .init(pid: 3, command: "Code Helper (Plugin)", port: 8081),
            ],
            cwds: [1: "/dev/repo", 2: "/dev/repo", 3: "/dev/repo"],
            projectDirs: [group: ["/dev/repo"]],
            isProjectRoot: { _ in true })
        XCTAssertTrue(found.isEmpty)
    }

    func testMatchDedupesPortPerProjectAndSorts() {
        let group = UUID()
        let found = DevServerScanner.match(
            listeners: [
                .init(pid: 1, command: "node", port: 8080),
                .init(pid: 2, command: "node", port: 8080),
                .init(pid: 3, command: "node", port: 3000),
            ],
            cwds: [1: "/dev/repo", 2: "/dev/repo/sub", 3: "/dev/repo"],
            projectDirs: [group: ["/dev/repo"]],
            isProjectRoot: { _ in false })
        XCTAssertEqual(found[group]?.map(\.port), [3000, 8080])
    }
}

final class IDEResolveTests: XCTestCase {
    private var installed: [IDE] { IDEs.known }
    private func ide(_ name: String) -> IDE { IDEs.known.first { $0.name == name }! }

    // The bug this shipped with: every JetBrains checkout carries .idea, and the
    // button opened VS Code because it stood first in the list.
    func testProjectMarkerBeatsListOrder() {
        let target = IDEs.resolve(
            markers: [".idea", "package.json"],
            defaultBundleID: nil,
            running: ["com.microsoft.VSCode", "com.jetbrains.PhpStorm"],
            installed: installed)
        XCTAssertEqual(target, ide("PhpStorm"))
    }

    func testVSCodeMarkerPicksVSCode() {
        let target = IDEs.resolve(
            markers: [".vscode"],
            defaultBundleID: nil,
            running: ["com.jetbrains.PhpStorm", "com.microsoft.VSCode"],
            installed: installed)
        XCTAssertEqual(target, ide("Visual Studio Code"))
    }

    func testDefaultAlwaysWinsOverMarkerAndRunning() {
        let target = IDEs.resolve(
            markers: [".idea"],
            defaultBundleID: "com.microsoft.VSCode",
            running: ["com.jetbrains.PhpStorm"],
            installed: installed)
        XCTAssertEqual(target, ide("Visual Studio Code"))
    }

    func testLastActivatedBreaksTheTieWithoutAMarker() {
        let target = IDEs.resolve(
            markers: [],
            defaultBundleID: nil,
            running: ["com.microsoft.VSCode", "com.jetbrains.PhpStorm"],
            installed: installed,
            lastActivated: "com.jetbrains.PhpStorm")
        XCTAssertEqual(target, ide("PhpStorm"))
    }

    func testNoMarkerAndNothingRunningHasNoTarget() {
        // Then the button reads "open a new IDE" and asks instead of guessing.
        XCTAssertNil(IDEs.resolve(
            markers: [], defaultBundleID: nil, running: [], installed: installed))
    }

    // Handing Xcode a plain folder opens a window and closes it again — the
    // "I just see a blank, then it closes" report. It is only ever a target
    // when the checkout has something it can open.
    func testXcodeIsNoTargetForAPlainFolder() {
        let target = IDEs.resolve(
            markers: [],
            defaultBundleID: "com.apple.dt.Xcode",
            running: ["com.apple.dt.Xcode"],
            installed: [ide("Xcode")])
        XCTAssertNil(target)
    }

    func testXcodeIsATargetWithAProjectMarker() {
        let target = IDEs.resolve(
            markers: ["xcode"],
            defaultBundleID: nil,
            running: [],
            installed: [ide("Xcode")])
        XCTAssertEqual(target, ide("Xcode"))
    }

    func testUninstalledDefaultFallsBackToTheEvidence() {
        let target = IDEs.resolve(
            markers: [".idea"],
            defaultBundleID: "com.gone.ide",
            running: [],
            installed: installed)
        XCTAssertEqual(target, ide("WebStorm"))  // first .idea IDE in known order
    }

    func testMarkersAndXcodeTargetReadTheRealDirectory() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("planchette-ide-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent(".idea"), withIntermediateDirectories: true)
        try "// swift-tools-version:5.9\n".write(
            to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: dir) }
        let markers = IDEs.markers(in: dir.path)
        XCTAssertTrue(markers.contains(".idea"))
        XCTAssertTrue(markers.contains("xcode"), "Package.swift is an Xcode target")
        XCTAssertEqual(
            IDEs.xcodeTarget(in: dir.path), dir.appendingPathComponent("Package.swift").path)
        XCTAssertEqual(IDEs.target(directory: dir.path, for: ide("PhpStorm")), dir.path)
    }

    func testXcodeGetsTheWorkspaceThenTheProjectThenThePackage() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("planchette-xcode-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        XCTAssertNil(IDEs.xcodeTarget(in: dir.path), "nothing for Xcode: no target")
        try "".write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: dir.appendingPathComponent("App.xcodeproj"), withIntermediateDirectories: true)
        XCTAssertEqual(IDEs.xcodeTarget(in: dir.path), dir.appendingPathComponent("App.xcodeproj").path)
        try fm.createDirectory(at: dir.appendingPathComponent("App.xcworkspace"), withIntermediateDirectories: true)
        XCTAssertEqual(IDEs.xcodeTarget(in: dir.path), dir.appendingPathComponent("App.xcworkspace").path)
    }

    func testTheCachedInstalledIDEsAreTheFreshList() {
        let fresh = IDEs.installed().map(\.bundleID)
        let now = Date()
        XCTAssertEqual(IDEs.installed(maxAge: 60, now: now).map(\.bundleID), fresh, "within maxAge: the cached list")
        XCTAssertEqual(IDEs.installed(maxAge: 60, now: now.addingTimeInterval(3600)).map(\.bundleID), fresh,
                       "older than maxAge: asked again")
    }
}

final class DevServerURLTests: XCTestCase {
    // The real Vite banner: the network address is the one worth a click, and
    // the scheme is https — guessing http://localhost opens a dead page.
    private let viteBanner = """
          VITE v8.1.0  ready in 4352 ms

          ➜  Local:   https://localhost:8082/
          ➜  Local:   https://app.example.test:8082/
          ➜  Network: https://shop.example.test:8082/
        """

    func testPrefersTheNetworkAddress() {
        XCTAssertEqual(
            DevServerScanner.bestURL(forPort: 8082, in: viteBanner)?.absoluteString,
            "https://shop.example.test:8082/")
    }

    func testIgnoresOtherPorts() {
        XCTAssertNil(DevServerScanner.bestURL(forPort: 3000, in: viteBanner))
    }

    func testFallsBackToANonLocalLocalAddress() {
        let text = """
              ➜  Local:   https://localhost:8082/
              ➜  Local:   https://vite.kartenliebe.de:8082/
            """
        XCTAssertEqual(
            DevServerScanner.bestURL(forPort: 8082, in: text)?.absoluteString,
            "https://vite.kartenliebe.de:8082/")
    }

    func testKeepsTheSchemeOfALocalOnlyServer() {
        XCTAssertEqual(
            DevServerScanner.bestURL(forPort: 5173, in: "  Local: https://localhost:5173/")?
                .absoluteString,
            "https://localhost:5173/")
    }

    func testNothingAnnouncedMeansTheHonestGuess() {
        XCTAssertNil(DevServerScanner.bestURL(forPort: 8080, in: "Serving HTTP on :: port 8080"))
        let server = DevServer(port: 8080, processName: "python", directory: "/x")
        XCTAssertEqual(server.url.absoluteString, "http://localhost:8080")
        XCTAssertEqual(server.label, "8080", "the chip is the port alone")
    }

    func testLaterBannerWinsAfterARestart() {
        let text = """
            ➜  Network: http://old.example.com:8082/
            ➜  Network: https://new.example.com:8082/
            """
        XCTAssertEqual(
            DevServerScanner.bestURL(forPort: 8082, in: text)?.absoluteString,
            "https://new.example.com:8082/")
    }

    func testStripsTrailingProsePunctuation() {
        XCTAssertEqual(
            DevServerScanner.bestURL(forPort: 4000, in: "listening at http://app.test:4000.")?
                .absoluteString,
            "http://app.test:4000")
    }
}

/// The "Open in" rows of a tab's right-click menu. They are worked out apart from the
/// SwiftUI menu so that "the menu came up empty" and "an IDE vanished" cannot go unnoticed.
final class IDEMenuTests: XCTestCase {
    private let vscode = IDEs.known.first { $0.name == "Visual Studio Code" }!
    private let phpstorm = IDEs.known.first { $0.name == "PhpStorm" }!
    private let xcode = IDEs.known.first { $0.name == "Xcode" }!

    private func entries(default def: String? = nil, target: IDE? = nil,
                         directory: String = "/tmp") -> [IDEMenuEntry] {
        IDEMenuEntry.entries(
            directory: directory,
            installed: [vscode, phpstorm, xcode],
            running: [phpstorm.bundleID],
            defaultBundleID: def,
            target: target)
    }

    func testEveryInstalledIDEIsListed() {
        XCTAssertEqual(entries().map(\.ide.name), ["Visual Studio Code", "PhpStorm", "Xcode"])
    }

    func testRunningIDEIsMarkedAndTheTargetIsKnown() {
        let rows = entries(target: phpstorm)
        let php = rows.first { $0.ide == phpstorm }
        let code = rows.first { $0.ide == vscode }
        XCTAssertEqual(php?.isRunning, true)
        XCTAssertTrue(php?.title.hasSuffix("●") == true, "a running IDE says so in its title")
        XCTAssertEqual(code?.isRunning, false)
        XCTAssertEqual(code?.title, "Visual Studio Code")
        XCTAssertEqual(php?.isTarget, true)
        XCTAssertEqual(code?.isTarget, false)
    }

    func testXcodeIsListedButDisabledWithoutAProjectFile() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("planchette-menu-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let row = entries(directory: dir.path).first { $0.ide == xcode }
        XCTAssertNotNil(row, "it stays listed")
        XCTAssertEqual(row?.isEnabled, false, "but it cannot open a plain folder")
    }

    func testTheDefaultIsMarkedOnce() {
        let withDefault = entries(default: phpstorm.bundleID)
        XCTAssertEqual(withDefault.filter(\.isDefault).map(\.ide.name), ["PhpStorm"])
        XCTAssertTrue(entries().filter(\.isDefault).isEmpty)
    }
}

/// "Is this project already open in that IDE?" — read from the IDEs' own state.
/// The button's first job: take you to a window that exists.
final class IDEOpenProjectTests: XCTestCase {
    func testReadsOpenedJetBrainsProjects() {
        // Shape taken from a real recentProjects.xml.
        let xml = """
            <entry key="$USER_HOME$/dev/closed-one">
              <value>
                <RecentProjectMetaInfo frameTitle="closed-one" projectWorkspaceId="a">
                  <option name="productionCode" value="PS" />
                </RecentProjectMetaInfo>
              </value>
            </entry>
            <entry key="$USER_HOME$/dev/open-one">
              <value>
                <RecentProjectMetaInfo frameTitle="open-one – Commit" opened="true" projectWorkspaceId="b">
                  <option name="productionCode" value="PS" />
                </RecentProjectMetaInfo>
              </value>
            </entry>
            """
        let open = IDEs.openJetBrainsProjects(inXML: xml, home: "/Users/x")
        XCTAssertEqual(open, ["/Users/x/dev/open-one"])
    }

    func testReadsOpenVSCodeWindows() throws {
        let json = """
            {"windowsState": {
               "openedWindows": [{"folder": "file:///Users/x/dev/one"}],
               "lastActiveWindow": {"folder": "file:///Users/x/dev/two"}}}
            """
        let open = IDEs.openVSCodeProjects(inJSON: Data(json.utf8))
        XCTAssertEqual(open, ["/Users/x/dev/one", "/Users/x/dev/two"])
    }

    func testAWindowThatExistsBeatsMarkerAndDefault() {
        let vscode = IDEs.known.first { $0.name == "Visual Studio Code" }!
        let phpstorm = IDEs.known.first { $0.name == "PhpStorm" }!
        // The checkout says JetBrains and VS Code is the default — but the
        // project is on screen in VS Code, so that is where a click belongs.
        let target = IDEs.resolve(
            markers: [".idea"],
            defaultBundleID: nil,
            running: [phpstorm.bundleID, vscode.bundleID],
            installed: [vscode, phpstorm],
            alreadyOpenIn: [vscode.bundleID])
        XCTAssertEqual(target, vscode)
    }

    func testAmongSeveralOpenTheDefaultStillDecides() {
        let vscode = IDEs.known.first { $0.name == "Visual Studio Code" }!
        let phpstorm = IDEs.known.first { $0.name == "PhpStorm" }!
        let target = IDEs.resolve(
            markers: [],
            defaultBundleID: phpstorm.bundleID,
            running: [phpstorm.bundleID, vscode.bundleID],
            installed: [vscode, phpstorm],
            alreadyOpenIn: [vscode.bundleID, phpstorm.bundleID])
        XCTAssertEqual(target, phpstorm)
    }

    func testAClosedIDEsLastWindowsDoNotCount() {
        let cursor = IDEs.known.first { $0.name == "Cursor" }!
        let phpstorm = IDEs.known.first { $0.name == "PhpStorm" }!
        // Cursor quit with the project open; its state file still says so.
        let target = IDEs.resolve(
            markers: [".idea", ".cursor"], defaultBundleID: nil, running: [phpstorm.bundleID],
            installed: [cursor, phpstorm], alreadyOpenIn: [cursor.bundleID, phpstorm.bundleID])
        XCTAssertEqual(target, phpstorm)
    }

    // With no IDE running and nothing else to go on, the IDE whose state file lists the
    // project is still the best guess: without it "Look at code" asked, and a ⌘-clicked
    // path opened in the file type's default app.
    func testWithNothingRunningAClosedIDEsListingIsTheLastClue() {
        let vscode = IDEs.known.first { $0.name == "Visual Studio Code" }!
        let cursor = IDEs.known.first { $0.name == "Cursor" }!
        let target = IDEs.resolve(
            markers: [], defaultBundleID: nil, running: [],
            installed: [vscode, cursor], alreadyOpenIn: [cursor.bundleID])
        XCTAssertEqual(target, cursor)
    }

    func testAmongSeveralOpenTheEvidenceDecidesNotTheListOrder() {
        let vscode = IDEs.known.first { $0.name == "Visual Studio Code" }!
        let phpstorm = IDEs.known.first { $0.name == "PhpStorm" }!
        let target = IDEs.resolve(
            markers: [".idea"], defaultBundleID: nil,
            running: [vscode.bundleID, phpstorm.bundleID], installed: [vscode, phpstorm],
            alreadyOpenIn: [vscode.bundleID, phpstorm.bundleID])
        XCTAssertEqual(target, phpstorm, "VS Code comes first in the list, but the checkout is a JetBrains one")
    }

    func testNotOpenAnywhereFallsBackToTheMarker() {
        let vscode = IDEs.known.first { $0.name == "Visual Studio Code" }!
        let phpstorm = IDEs.known.first { $0.name == "PhpStorm" }!
        let target = IDEs.resolve(
            markers: [".idea"], defaultBundleID: nil, running: [vscode.bundleID],
            installed: [vscode, phpstorm], alreadyOpenIn: [])
        XCTAssertEqual(target, phpstorm)
    }
}

final class PullRequestTests: XCTestCase {
    private func json(_ items: [[String: Any]]) -> Data {
        try! JSONSerialization.data(withJSONObject: items)
    }

    func testOpenPRWithReview() {
        let pr = PullRequests.parse(json([[
            "number": 42, "state": "OPEN", "isDraft": false,
            "reviewDecision": "CHANGES_REQUESTED", "url": "https://github.com/o/r/pull/42",
            "title": "Add the pill",
        ]]))
        XCTAssertEqual(pr?.number, 42)
        XCTAssertEqual(pr?.status, .open)
        XCTAssertEqual(pr?.review, .changesRequested)
        XCTAssertEqual(pr?.title, "Add the pill")
    }

    func testDraftIsNotOpen() {
        let pr = PullRequests.parse(json([[
            "number": 1, "state": "OPEN", "isDraft": true, "url": "https://x/1",
        ]]))
        XCTAssertEqual(pr?.status, .draft)
    }

    func testAnOpenPRWinsOverANewerClosedOne() {
        let pr = PullRequests.parse(json([
            ["number": 9, "state": "CLOSED", "url": "https://x/9"],
            ["number": 7, "state": "OPEN", "url": "https://x/7"],
        ]))
        XCTAssertEqual(pr?.number, 7)
    }

    func testWithoutAnOpenPRTheNewestWins() {
        let pr = PullRequests.parse(json([
            ["number": 9, "state": "MERGED", "reviewDecision": "APPROVED", "url": "https://x/9"],
            ["number": 7, "state": "CLOSED", "url": "https://x/7"],
        ]))
        XCTAssertEqual(pr?.number, 9)
        XCTAssertEqual(pr?.status, .merged)
        XCTAssertNil(pr?.review, "a decided PR has no review left to show")
    }

    func testNoPRAndGarbage() {
        XCTAssertNil(PullRequests.parse(json([])))
        XCTAssertNil(PullRequests.parse(Data("not json".utf8)))
        XCTAssertNil(PullRequests.parse(json([["number": 1, "state": "WEIRD", "url": "https://x"]])))
    }

    func testTrunkBranchesAreNotWork() {
        XCTAssertFalse(PullRequests.isWorkBranch("main"))
        XCTAssertFalse(PullRequests.isWorkBranch("master"))
        XCTAssertFalse(PullRequests.isWorkBranch(""))
        XCTAssertTrue(PullRequests.isWorkBranch("marcello/feat/ABC-1-x"))
    }

    func testASwitchedBranchLosesItsPullRequest() {
        let stays = UUID(), switched = UUID(), left = UUID(), new = UUID()
        let old = [stays: "feat/a", switched: "feat/a", left: "feat/b"]
        let now = [stays: "feat/a", switched: "feat/c", new: "feat/d"]
        // A terminal that left a git checkout lost its branch too; a new one had no PR.
        XCTAssertEqual(PullRequests.movedSessions(from: old, to: now), [switched, left])
        XCTAssertEqual(PullRequests.movedSessions(from: old, to: old), [])
    }

    func testAFailedLookupKeepsThePillAndAMovedTerminalDropsIt() {
        let pr = { (n: Int) in
            PullRequest(number: n, status: .open, review: nil,
                        url: URL(string: "https://x/\(n)")!, title: "")
        }
        let found = UUID(), none = UUID(), failed = UUID(), switched = UUID(), neverHad = UUID()
        let asked = [found: "a", none: "b", failed: "c", switched: "d", neverHad: "e"]
        let branches = [found: "a", none: "b", failed: "c", switched: "z", neverHad: "e"]
        let previous = [found: pr(1), none: pr(2), failed: pr(3), switched: pr(4)]
        let answers: [UUID: PullRequests.Lookup] = [
            found: .found(pr(10)), none: .none, failed: .failed,
            switched: .found(pr(40)), neverHad: .failed,
        ]
        let merged = PullRequests.merge(
            answers: answers, asked: asked, branches: branches, previous: previous)
        // `gh` answered: its answer wins, "no PR" included.
        XCTAssertEqual(merged[found], pr(10))
        XCTAssertNil(merged[none])
        // No answer: the pill stays as it was, and nothing appears from nowhere.
        XCTAssertEqual(merged[failed], pr(3))
        XCTAssertNil(merged[neverHad])
        // Asked for the branch it left: neither the answer nor the old pill.
        XCTAssertNil(merged[switched])
    }

    func testAForgottenBranchIsReadAgain() throws {
        let repo = FileManager.default.temporaryDirectory
            .appendingPathComponent("planchette-branch-\(UUID().uuidString)")
        let git = repo.appendingPathComponent(".git")
        try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: repo) }
        let head = git.appendingPathComponent("HEAD")
        try "ref: refs/heads/feat/ABC-1-old\n".write(to: head, atomically: true, encoding: .utf8)
        XCTAssertEqual(Titles.ticket(forDirectory: repo.path), "ABC-1")
        try "ref: refs/heads/feat/ABC-2-new\n".write(to: head, atomically: true, encoding: .utf8)
        // Within the cache's lifetime the old branch is still what it knows…
        XCTAssertEqual(Titles.ticket(forDirectory: repo.path), "ABC-1")
        // …until the branch poll says the branch changed.
        Titles.forgetBranches()
        XCTAssertEqual(Titles.ticket(forDirectory: repo.path), "ABC-2")
    }

    func testAFinishedTurnAsksGhAtMostOncePerGap() {
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(PullRequests.eagerRefreshDue(last: nil, now: start))
        XCTAssertFalse(PullRequests.eagerRefreshDue(last: start, now: start.addingTimeInterval(5)))
        XCTAssertTrue(PullRequests.eagerRefreshDue(
            last: start, now: start.addingTimeInterval(PullRequests.eagerGap)))
    }

    func testGhIsFoundAbsolutely() {
        XCTAssertEqual(
            PullRequests.ghPath(searching: ["/a/gh", "/b/gh"], isExecutable: { $0 == "/b/gh" }),
            "/b/gh")
        XCTAssertNil(PullRequests.ghPath(searching: ["/a/gh"], isExecutable: { _ in false }))
    }
}

final class NoteTests: XCTestCase {
    func testOldStateDecodesWithoutNote() throws {
        let old = """
        {"id":"\(UUID().uuidString)","groupID":"\(UUID().uuidString)","workingDirectory":"/tmp"}
        """
        let session = try JSONDecoder().decode(TerminalSession.self, from: Data(old.utf8))
        XCTAssertNil(session.note)
    }

    func testNoteRoundTrip() throws {
        var session = TerminalSession(groupID: UUID(), workingDirectory: "/tmp")
        session.note = "waits for the API fix"
        let back = try JSONDecoder().decode(
            TerminalSession.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(back.note, "waits for the API fix")
    }

    // The "finished" mark is gone, but a state.json written while it existed still has its key:
    // that must cost nothing, and the next save drops it.
    func testAStateWrittenWithTheOldFinishedMarkStillDecodes() throws {
        let old = """
        {"id":"\(UUID().uuidString)","groupID":"\(UUID().uuidString)","workingDirectory":"/tmp",
         "note":"kept","finishedAt":1000}
        """
        let session = try JSONDecoder().decode(TerminalSession.self, from: Data(old.utf8))
        XCTAssertEqual(session.note, "kept")
        let saved = String(decoding: try JSONEncoder().encode(session), as: UTF8.self)
        XCTAssertFalse(saved.contains("finishedAt"))
    }
}

final class ContextUsageTests: XCTestCase {
    private func line(_ obj: [String: Any]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: obj), encoding: .utf8)!
    }

    private func assistant(model: String, input: Int, read: Int, create: Int,
                           sidechain: Bool = false) -> String {
        line([
            "type": "assistant", "isSidechain": sidechain,
            "message": [
                "model": model,
                "usage": ["input_tokens": input, "cache_read_input_tokens": read,
                          "cache_creation_input_tokens": create, "output_tokens": 300],
            ],
        ])
    }

    func testNewestMainThreadUsageWins() {
        let text = [
            assistant(model: "claude-opus-5-5", input: 1, read: 1000, create: 0),
            assistant(model: "claude-opus-5-5", input: 2, read: 136_428, create: 2536),
            assistant(model: "claude-haiku-4-5", input: 5, read: 50, create: 0, sidechain: true),
            line(["type": "user", "message": ["content": "hi"]]),
        ].joined(separator: "\n")
        let latest = ContextUsageReader.latest(inJSONL: text[...])
        XCTAssertEqual(latest?.model, "claude-opus-5-5")
        XCTAssertEqual(latest?.usedTokens, 138_966, "input + cache read + cache write")
    }

    func testSyntheticLinesAreSkipped() {
        let text = [
            assistant(model: "claude-sonnet-5", input: 10, read: 90, create: 0),
            assistant(model: "<synthetic>", input: 0, read: 0, create: 0),
        ].joined(separator: "\n")
        XCTAssertEqual(ContextUsageReader.latest(inJSONL: text[...])?.usedTokens, 100)
    }

    private func cached(at timestamp: String, oneHour: Int, fiveMinutes: Int) -> String {
        line([
            "type": "assistant", "timestamp": timestamp,
            "message": [
                "model": "claude-opus-5-5",
                "usage": ["input_tokens": 2, "cache_read_input_tokens": 1000,
                          "cache_creation_input_tokens": oneHour + fiveMinutes,
                          "cache_creation": ["ephemeral_1h_input_tokens": oneHour,
                                             "ephemeral_5m_input_tokens": fiveMinutes]],
            ],
        ])
    }

    // The cache clock counts from the newest request; its TTL comes from the
    // newest line that wrote to the cache, since a pure read does not say.
    func testCacheTimerReadsTimestampAndTTL() {
        let text = [
            cached(at: "2026-10-13T12:00:00.000Z", oneHour: 0, fiveMinutes: 400),
            cached(at: "2026-10-13T13:00:00.000Z", oneHour: 3926, fiveMinutes: 0),
            cached(at: "2026-10-13T13:56:36.793Z", oneHour: 0, fiveMinutes: 0),
        ].joined(separator: "\n")
        let latest = ContextUsageReader.latest(inJSONL: text[...])
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        XCTAssertEqual(latest?.at, formatter.date(from: "2026-10-13T13:56:36.793Z"))
        XCTAssertEqual(latest?.cacheTTL, 3600)

        let fiveMinute = cached(at: "2026-10-13T13:00:00.000Z", oneHour: 0, fiveMinutes: 10)
        XCTAssertEqual(ContextUsageReader.latest(inJSONL: fiveMinute[...])?.cacheTTL, 300)
    }

    func testCacheExpiryFallsBackToOneHour() {
        let touched = Date(timeIntervalSince1970: 1_000_000)
        let usage = ContextUsage(model: "m", usedTokens: 1, windowTokens: 2, cacheTouchedAt: touched)
        XCTAssertEqual(usage.cacheExpiresAt, touched.addingTimeInterval(3600))
        XCTAssertNil(ContextUsage(model: "m", usedTokens: 1, windowTokens: 2).cacheExpiresAt)
    }

    func testNothingToRead() {
        XCTAssertNil(ContextUsageReader.latest(inJSONL: ""[...]))
        XCTAssertNil(ContextUsageReader.latest(inJSONL: "{broken\n"[...]))
    }

    func testWindowSize() {
        XCTAssertEqual(ContextWindow.size(usedTokens: 50_000, sawExtendedBanner: false,
                                          configuredModel: nil), 200_000)
        XCTAssertEqual(ContextWindow.size(usedTokens: 250_000, sawExtendedBanner: false,
                                          configuredModel: nil), 1_000_000,
                       "more than the standard window can only be the long one")
        XCTAssertEqual(ContextWindow.size(usedTokens: 50_000, sawExtendedBanner: true,
                                          configuredModel: nil), 1_000_000)
        XCTAssertEqual(ContextWindow.size(usedTokens: 50_000, sawExtendedBanner: false,
                                          configuredModel: "opus[1m]"), 1_000_000)
        XCTAssertTrue(ContextWindow.screenShowsExtended(" ✻ Opus 5.5 (1M context) · Claude Max"))
        XCTAssertFalse(ContextWindow.screenShowsExtended("Opus 5.5 · Claude Max"))
    }

    func testFractionAndPercent() {
        let usage = ContextUsage(model: "m", usedTokens: 150_000, windowTokens: 200_000)
        XCTAssertEqual(usage.percent, 75)
        XCTAssertEqual(ContextUsage(model: "m", usedTokens: 900, windowTokens: 100).fraction, 1)
    }

    func testModelNames() {
        XCTAssertEqual(ModelName.short("claude-opus-5-5"), "Opus 5.5")
        XCTAssertEqual(ModelName.short("claude-sonnet-5"), "Sonnet 5")
        XCTAssertEqual(ModelName.short("claude-haiku-4-5-20251001"), "Haiku 4.5")
        XCTAssertEqual(ModelName.short("claude-fable-5-1[1m]"), "Fable 5.1")
        XCTAssertEqual(ModelName.short("gpt-5"), "gpt-5")
    }

    func testTokenLabels() {
        XCTAssertEqual(ModelName.tokens(999), "999")
        XCTAssertEqual(ModelName.tokens(138_966), "139k")
        XCTAssertEqual(ModelName.tokens(1_000_000), "1.0M")
    }
}

final class AgentEnvironmentTests: XCTestCase {
    // What a terminal inherits decides whether a Claude in it writes a
    // transcript at all — and four features read that file.
    func testTheMarkersOfARunningSessionAreFound() {
        let env = [
            "CLAUDECODE": "1",
            "CLAUDE_CODE_CHILD_SESSION": "1",
            "CLAUDE_CODE_SESSION_ID": "abc",
            "CLAUDE_CODE_MESSAGING_TOKEN": "secret",
            "CLAUDE_PID": "321",
            "AI_AGENT": "claude",
        ]
        XCTAssertEqual(AgentEnvironment.markers(in: env).count, env.count,
                       "every marker, including the ones a later version adds under the prefix")
    }

    // Configuration is not a marker: a terminal stripped of its API key cannot
    // reach the API at all, and the user's own shell config sets its variables
    // again anyway.
    func testConfigurationAndUnrelatedVariablesSurvive() {
        let env = [
            "ANTHROPIC_API_KEY": "sk-…", "ANTHROPIC_BASE_URL": "https://…",
            "ANTHROPIC_MODEL": "claude-opus-5-5", "CLAUDE_CONFIG_DIR": "~/.claude",
            "PATH": "/usr/bin", "PLANCHETTE_SESSION": "…", "TERM": "xterm-ghostty",
        ]
        XCTAssertEqual(AgentEnvironment.markers(in: env), [])
        XCTAssertEqual(AgentEnvironment.markers(in: [:]), [])
    }
}

final class AgentTitleTests: XCTestCase {
    private func title(_ value: String) -> String {
        #"{"type":"ai-title","aiTitle":"\#(value)","sessionId":"abc"}"#
    }

    // Claude Code rewrites the title as the topic of the session moves, so the
    // newest one in the file is the one the row shows.
    func testNewestTitleWins() {
        let text = [
            title("Merch feed snapshot recherche"),
            #"{"type":"user","message":{"content":"und jetzt das backend"}}"#,
            title("merch-feed-snapshot-backend"),
        ].joined(separator: "\n")
        XCTAssertEqual(AgentTitle.latest(inJSONL: text[...]), "merch-feed-snapshot-backend")
    }

    // The line exists before Claude Code has a title to put in it.
    func testEmptyTitlesAreSkipped() {
        let text = [title("VOLL-2735 testimonial merge status"), title(""), title("   ")]
            .joined(separator: "\n")
        XCTAssertEqual(AgentTitle.latest(inJSONL: text[...]), "VOLL-2735 testimonial merge status")
    }

    // Nothing here is promised by Claude Code: a transcript without the line, an
    // unreadable one, or a renamed field all mean "no title", never a crash and
    // never a wrong one.
    func testATranscriptThatNamesNoTitle() {
        XCTAssertNil(AgentTitle.latest(inJSONL: ""[...]))
        XCTAssertNil(AgentTitle.latest(inJSONL: #"{"type":"ai-title","#[...]))
        XCTAssertNil(AgentTitle.latest(inJSONL: #"{"type":"ai-title","aiTopic":"x"}"#[...]))
        XCTAssertNil(AgentTitle.latest(inJSONL: #"{"type":"assistant","message":{}}"#[...]))
    }

    // Usage and title come out of one read of the tail (`TranscriptScan`).
    func testOneReadYieldsBothReadings() throws {
        let path = NSTemporaryDirectory() + "planchette-scan-\(UUID().uuidString).jsonl"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let text = [
            #"{"type":"assistant","message":{"model":"claude-opus-5-5","usage":{"input_tokens":10,"cache_read_input_tokens":90,"cache_creation_input_tokens":0}}}"#,
            title("Branch name truncation"),
        ].joined(separator: "\n")
        try text.write(toFile: path, atomically: true, encoding: .utf8)

        let scan = ContextUsageReader.scan(path: path)
        XCTAssertEqual(scan.usage?.usedTokens, 100)
        XCTAssertEqual(scan.title, "Branch name truncation")
        XCTAssertEqual(ContextUsageReader.scan(path: path + "-gone"), TranscriptScan(),
                       "a transcript that is not there reads as nothing, not as a crash")
    }
}

final class SidebarDetailsTests: XCTestCase {
    func testDefaultsAreOnExceptTheClaudeDetails() {
        let details = SidebarDetails()
        let optional: Set<SidebarDetail> = [.model, .contextUsage, .cacheTimer, .trunkBranch]
        for detail in SidebarDetail.allCases {
            XCTAssertEqual(details.shows(detail), !optional.contains(detail), "\(detail)")
        }
    }

    func testOnlyChoicesThatDifferFromTheDefaultAreStored() {
        var details = SidebarDetails()
        details.set(.branch, false)
        details.set(.model, true)
        XCTAssertEqual(details.overrides, ["branch": false, "model": true])
        details.set(.branch, true)
        XCTAssertEqual(details.overrides, ["model": true], "back to the default = no entry")
    }

    func testUnknownKeysAreIgnoredAndMissingOnesDefault() throws {
        let json = #"{"overrides":{"gone":false,"tags":false}}"#
        let details = try JSONDecoder().decode(SidebarDetails.self, from: Data(json.utf8))
        XCTAssertFalse(details.shows(.tags))
        XCTAssertTrue(details.shows(.note))
    }

    func testEveryDetailHasATranslatedTitle() {
        L10n.current = .en
        for detail in SidebarDetail.allCases {
            XCTAssertNotEqual(L10n.t(detail.titleKey), detail.titleKey.rawValue, "\(detail)")
            XCTAssertNotEqual(L10n.t(detail.helpKey), detail.helpKey.rawValue, "\(detail)")
        }
    }

    func testOldStateHasDefaultDetails() throws {
        let state = try JSONDecoder().decode(PersistedState.self, from: Data("{}".utf8))
        XCTAssertEqual(state.sidebarDetails, SidebarDetails())
    }

    // The two choices are new in a file format that has been written for
    // months: a state.json from before them has to come back as the defaults,
    // and a value this version does not know must not take the whole state down
    // with it.
    func testTheChoicesDefaultAndSurviveAnUnknownValue() throws {
        let old = try JSONDecoder().decode(SidebarDetails.self, from: Data(#"{"overrides":{}}"#.utf8))
        XCTAssertEqual(old.branchTrim, .back)
        XCTAssertEqual(old.promptSource, .agentTitle, "the session title is the default")

        let json = #"{"overrides":{},"branchTrim":"middle","promptSource":"lastPrompt"}"#
        let chosen = try JSONDecoder().decode(SidebarDetails.self, from: Data(json.utf8))
        XCTAssertEqual(chosen.branchTrim, .middle)
        XCTAssertEqual(chosen.promptSource, .lastPrompt, "a pick that is not the default survives")

        let strange = #"{"overrides":{},"branchTrim":"sideways"}"#
        XCTAssertEqual(try JSONDecoder().decode(SidebarDetails.self, from: Data(strange.utf8)).branchTrim,
                       .back, "a trim no version knows falls back instead of failing the state")
    }

    // 0.2.36 stored "last prompt" as if somebody had picked it. A file it wrote moves to the new
    // default once; nothing else is touched.
    private func state(prompt: String, lastVersion: String?) throws -> PersistedState {
        let onboarding = lastVersion.map { #","onboarding":{"lastLaunchedVersion":"\#($0)"}"# } ?? ""
        let json = #"{"sidebarDetails":{"promptSource":"\#(prompt)"}\#(onboarding)}"#
        return try JSONDecoder().decode(PersistedState.self, from: Data(json.utf8))
    }

    func testAFileOfTheVersionThatStoredTheOldDefaultMovesToTheNewOne() throws {
        XCTAssertEqual(try state(prompt: "lastPrompt", lastVersion: "0.2.36").sidebarDetails.promptSource, .agentTitle)
    }

    func testAChoiceOtherThanTheOldDefaultIsLeftAlone() throws {
        XCTAssertEqual(try state(prompt: "firstPrompt", lastVersion: "0.2.36").sidebarDetails.promptSource, .firstPrompt)
        XCTAssertEqual(try state(prompt: "agentTitle", lastVersion: "0.2.36").sidebarDetails.promptSource, .agentTitle)
    }

    // After the first launch of the new version the file says so, and "last prompt" is a pick.
    func testALaterFileKeepsItsPick() throws {
        XCTAssertEqual(try state(prompt: "lastPrompt", lastVersion: "0.2.37").sidebarDetails.promptSource, .lastPrompt)
        XCTAssertEqual(try state(prompt: "lastPrompt", lastVersion: "0.3.0").sidebarDetails.promptSource, .lastPrompt)
    }

    // A development build is "0.0.0" at every start: its pick must not be undone each time.
    func testADevelopmentBuildKeepsItsPick() throws {
        XCTAssertEqual(try state(prompt: "lastPrompt", lastVersion: "0.0.0").sidebarDetails.promptSource, .lastPrompt)
        XCTAssertEqual(try state(prompt: "lastPrompt", lastVersion: nil).sidebarDetails.promptSource, .lastPrompt)
    }

    // A round trip, because the choices are stored next to the switches and a
    // forgotten encode would only show up after a restart.
    func testTheChoicesAreStored() throws {
        var details = SidebarDetails()
        details.branchTrim = .front
        details.promptSource = .firstPrompt
        let back = try JSONDecoder().decode(SidebarDetails.self,
                                            from: try JSONEncoder().encode(details))
        XCTAssertEqual(back, details)
    }

    // The transcript sweep runs for what is actually on a row — the title is
    // read only while the prompt line is set to it, and the line is shown.
    func testTheSweepFollowsWhatIsShown() {
        var details = SidebarDetails()
        XCTAssertTrue(details.readsTranscripts, "the default prompt line is the session title")
        details.promptSource = .lastPrompt
        XCTAssertFalse(details.readsTranscripts, "a prompt line that says a prompt reads nothing")
        details.promptSource = .agentTitle
        XCTAssertTrue(details.readsTranscripts)
        details.set(.task, false)
        XCTAssertFalse(details.readsTranscripts, "no prompt line, no reading")
        details.set(.contextUsage, true)
        XCTAssertTrue(details.readsTranscripts)
    }

    func testEveryChoiceHasATranslatedTitle() {
        L10n.current = .en
        let keys = BranchTrim.allCases.map(\.titleKey)
            + PromptSource.allCases.map(\.titleKey)
            + PromptSource.allCases.map(\.helpKey)
            + [.branchTrimTitle, .promptSourceTitle]
        for key in keys {
            XCTAssertNotEqual(L10n.t(key), key.rawValue, "\(key)")
        }
    }
}

final class ProjectOverviewTests: XCTestCase {
    func testPickingATabLeavesTheOverview() {
        var window = WindowModel()
        let id = UUID()
        window.showProjectOverview(id)
        XCTAssertTrue(window.showsProjectOverview)
        XCTAssertEqual(window.selectedGroupID, id)
        window.selectGroup(id)
        XCTAssertFalse(window.showsProjectOverview)
    }

    func testOldWindowDecodesWithoutOverview() throws {
        let json = #"{"id":"\#(UUID().uuidString)"}"#
        let window = try JSONDecoder().decode(WindowModel.self, from: Data(json.utf8))
        XCTAssertFalse(window.showsProjectOverview)
    }

    // One terminal: the page would be a single card between the click and the terminal.
    func testAProjectOfOneTerminalHasNoOverviewToOpen() {
        XCTAssertFalse(WindowModel.opensOverview(terminalCount: 1))
    }

    func testAProjectOfSeveralTerminalsOpensItsOverview() {
        XCTAssertTrue(WindowModel.opensOverview(terminalCount: 2))
        XCTAssertTrue(WindowModel.opensOverview(terminalCount: 9))
    }

    // Without a terminal there is nothing to open, and the page has the button that adds one.
    func testAProjectWithoutTerminalsStillOpensItsOverview() {
        XCTAssertTrue(WindowModel.opensOverview(terminalCount: 0))
    }
}

final class DoneExpiryTests: XCTestCase {
    func testDefaultIsOneDay() throws {
        XCTAssertEqual(DoneExpiry.default, .oneDay)
        let state = try JSONDecoder().decode(PersistedState.self, from: Data("{}".utf8))
        XCTAssertEqual(state.doneExpiry, .oneDay)
    }

    func testUnknownValueFallsBackToDefault() throws {
        let json = #"{"doneExpiry": "fortnight"}"#
        let state = try JSONDecoder().decode(PersistedState.self, from: Data(json.utf8))
        XCTAssertEqual(state.doneExpiry, .oneDay)
    }

    func testExpiresAtTheBoundary() {
        let since = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(DoneExpiry.oneDay.isExpired(since: since, now: since.addingTimeInterval(86_399)))
        XCTAssertTrue(DoneExpiry.oneDay.isExpired(since: since, now: since.addingTimeInterval(86_400)))
        XCTAssertTrue(DoneExpiry.oneHour.isExpired(since: since, now: since.addingTimeInterval(3600)))
    }

    func testNeverExpires() {
        let since = Date(timeIntervalSince1970: 0)
        XCTAssertFalse(DoneExpiry.never.isExpired(since: since, now: Date()))
    }

    func testEveryOptionHasALabel() {
        for option in DoneExpiry.allCases {
            XCTAssertFalse(option.label.isEmpty, option.rawValue)
        }
    }
}


final class ScreenConfirmationTests: XCTestCase {
    private let one = UUID(), two = UUID()

    func testAReadingMustHoldOnTwoPollsInARow() {
        var confirmation = ScreenConfirmation()
        XCTAssertFalse(confirmation.confirm(.idlePrompt, for: one), "the first poll could be a blink")
        XCTAssertTrue(confirmation.confirm(.idlePrompt, for: one), "the second is the abort")
    }

    // A turn that has just begun shows an idle-looking prompt for a split second.
    func testABlinkBetweenTwoPollsNeverCounts() {
        var confirmation = ScreenConfirmation()
        XCTAssertFalse(confirmation.confirm(.idlePrompt, for: one))
        XCTAssertFalse(confirmation.confirm(nil, for: one), "the spinner came back")
        XCTAssertFalse(confirmation.confirm(.idlePrompt, for: one), "a new streak starts over")
        XCTAssertTrue(confirmation.confirm(.idlePrompt, for: one))
    }

    func testTwoDifferentReadingsDoNotAddUp() {
        var confirmation = ScreenConfirmation()
        XCTAssertFalse(confirmation.confirm(.idlePrompt, for: one))
        XCTAssertFalse(confirmation.confirm(.questionGone, for: one))
        XCTAssertTrue(confirmation.confirm(.questionGone, for: one))
    }

    func testTerminalsAreCountedApart() {
        var confirmation = ScreenConfirmation()
        XCTAssertFalse(confirmation.confirm(.idlePrompt, for: one))
        XCTAssertFalse(confirmation.confirm(.idlePrompt, for: two))
        XCTAssertTrue(confirmation.confirm(.idlePrompt, for: one))
        XCTAssertTrue(confirmation.confirm(.idlePrompt, for: two))
    }

    func testAForgottenTerminalStartsOver() {
        var confirmation = ScreenConfirmation()
        XCTAssertFalse(confirmation.confirm(.idlePrompt, for: one))
        confirmation.forget(one)
        XCTAssertFalse(confirmation.confirm(.idlePrompt, for: one))
    }
}


/// What the close items of a tab's menu end: left of it, it, right of it — never more.
final class TabClosingTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()

    func testEachScopeTakesItsOwnSideOnly() {
        let tabs = [[a], [b], [c], [d]]
        XCTAssertEqual(TabClosing.terminals(.left, at: 2, in: tabs), [a, b])
        XCTAssertEqual(TabClosing.terminals(.this, at: 2, in: tabs), [c])
        XCTAssertEqual(TabClosing.terminals(.right, at: 2, in: tabs), [d])
    }

    func testTheEndsHaveNothingBeyondThem() {
        let tabs = [[a], [b], [c]]
        XCTAssertEqual(TabClosing.terminals(.left, at: 0, in: tabs), [])
        XCTAssertEqual(TabClosing.terminals(.right, at: 2, in: tabs), [])
        XCTAssertEqual(TabClosing.tabCount(.left, at: 0, in: tabs), 0)
        XCTAssertEqual(TabClosing.tabCount(.right, at: 2, in: tabs), 0)
    }

    func testASplitTabClosesAllItsTerminals() {
        let tabs = [[a], [b, c], [d, e]]
        XCTAssertEqual(TabClosing.terminals(.this, at: 1, in: tabs), [b, c])
        XCTAssertEqual(TabClosing.terminals(.right, at: 0, in: tabs), [b, c, d, e])
        XCTAssertEqual(TabClosing.terminals(.left, at: 2, in: tabs), [a, b, c])
        XCTAssertEqual(TabClosing.tabCount(.right, at: 0, in: tabs), 2, "tabs, not terminals")
    }

    func testAStaleIndexClosesNothing() {
        let tabs = [[a], [b]]
        for scope in [TabCloseScope.left, .this, .right] {
            XCTAssertEqual(TabClosing.terminals(scope, at: 5, in: tabs), [])
            XCTAssertEqual(TabClosing.terminals(scope, at: -1, in: tabs), [])
            XCTAssertEqual(TabClosing.tabCount(scope, at: 5, in: tabs), 0)
        }
        XCTAssertEqual(TabClosing.terminals(.this, at: 0, in: []), [])
    }
}

/// ⌃Tab and ⌃⇧Tab are keys of their own now, not a second menu item per action.
final class TabCycleKeysTests: XCTestCase {
    func testControlTabIsTheNextTabAndWithShiftTheNextProject() {
        XCTAssertEqual(TabCycleKeys.action(keyCode: TabCycleKeys.tabKeyCode, flags: [.control]), .nextTab)
        XCTAssertEqual(TabCycleKeys.action(keyCode: TabCycleKeys.tabKeyCode, flags: [.control, .shift]), .nextProject)
        // Caps Lock and the function-key flag say nothing about the chord.
        XCTAssertEqual(TabCycleKeys.action(keyCode: TabCycleKeys.tabKeyCode, flags: [.control, .capsLock]), .nextTab)
    }

    func testOtherChordsAreLeftAlone() {
        XCTAssertNil(TabCycleKeys.action(keyCode: TabCycleKeys.tabKeyCode, flags: []), "plain Tab is the terminal's")
        XCTAssertNil(TabCycleKeys.action(keyCode: TabCycleKeys.tabKeyCode, flags: [.shift]))
        XCTAssertNil(TabCycleKeys.action(keyCode: TabCycleKeys.tabKeyCode, flags: [.control, .command]))
        XCTAssertNil(TabCycleKeys.action(keyCode: TabCycleKeys.tabKeyCode, flags: [.control, .option]))
        XCTAssertNil(TabCycleKeys.action(keyCode: 36, flags: [.control]), "⌃Return is not ⌃Tab")
    }
}

// MARK: - JSONL byte search

final class JSONLinesTests: XCTestCase {
    private func lines(_ text: String, _ marker: String, stopAfter: Int = .max) -> [String] {
        var seen: [String] = []
        JSONLines.newestFirst(in: Data(text.utf8), containing: marker) { line in
            seen.append(String(decoding: line, as: UTF8.self))
            return seen.count >= stopAfter
        }
        return seen
    }

    func testVisitsTheMatchingLinesNewestFirst() {
        let text = "a x\nb\nc x\nd x"
        XCTAssertEqual(lines(text, "x"), ["d x", "c x", "a x"])
    }

    func testALineWithSeveralHitsComesOnce() {
        XCTAssertEqual(lines("x x x\ny\nxx", "x"), ["xx", "x x x"])
    }

    func testStopsWhenTheBodySaysSo() {
        XCTAssertEqual(lines("1 k\n2 k\n3 k", "k", stopAfter: 2), ["3 k", "2 k"])
    }

    func testEdges() {
        XCTAssertEqual(lines("", "x"), [])
        XCTAssertEqual(lines("x", "xx"), [])
        XCTAssertEqual(lines("abc", "abc"), ["abc"])
        XCTAssertEqual(lines("\n\nabc\n", "abc"), ["abc"])
        XCTAssertEqual(lines("no hit here", "zz"), [])
        XCTAssertEqual(lines("a\"usage\"b\nc", "\"usage\""), ["a\"usage\"b"])
    }

    // The byte search gives the same answers as the old line split, on a sliced `Data`
    // (non-zero start index) too.
    func testWorksOnASlice() {
        let full = Data("junk\nfirst m\nsecond m\n".utf8)
        let slice = full[5...]
        var seen: [String] = []
        JSONLines.newestFirst(in: slice, containing: "m") { seen.append(String(decoding: $0, as: UTF8.self)); return false }
        XCTAssertEqual(seen, ["second m", "first m"])
    }

    // A window that starts in the middle of a multi-byte character still finds the title.
    func testTitleBehindABrokenFirstCharacter() {
        var data = Data([0xA4, 0x0A]) // the tail of a "ä", then a newline
        data.append(Data(#"{"type":"ai-title","aiTitle":"Grüße"}"#.utf8))
        XCTAssertEqual(AgentTitle.latest(inJSONL: data), "Grüße")
    }
}

// MARK: - PR sweeps: scope, shared checkouts, decided PRs, tool calls

final class PullRequestSweepTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    private func pr(_ status: PullRequest.Status) -> PullRequest {
        PullRequest(number: 1, status: status, review: nil,
                    url: URL(string: "https://github.com/o/r/pull/1")!, title: "t")
    }

    func testTerminalsOfOneCheckoutAndBranchShareOneLookup() {
        let terminals = [
            PullRequests.Terminal(id: a, root: "/repo", directory: "/repo", branch: "feat/x"),
            PullRequests.Terminal(id: b, root: "/repo", directory: "/repo/packages/p", branch: "feat/x"),
            PullRequests.Terminal(id: c, root: "/repo", directory: "/repo", branch: "feat/y"),
            PullRequests.Terminal(id: d, root: nil, directory: "/tmp/plain", branch: "feat/x"),
        ]
        let checkouts = PullRequests.checkouts(of: terminals, scope: .all, resting: [])
        XCTAssertEqual(checkouts.count, 3)
        XCTAssertEqual(checkouts[0].ids, [a, b])
        XCTAssertEqual(checkouts[1].ids, [c])
        XCTAssertEqual(checkouts[2].ids, [d])
    }

    func testTrunkAndFolderlessTerminalsAreNotAskedAbout() {
        let terminals = [
            PullRequests.Terminal(id: a, root: "/repo", directory: "/repo", branch: "main"),
            PullRequests.Terminal(id: b, root: nil, directory: "", branch: "feat/x"),
        ]
        XCTAssertTrue(PullRequests.checkouts(of: terminals, scope: .all, resting: []).isEmpty)
    }

    // A hook in one terminal asks about its checkout only — with every terminal that
    // shows the same PR, so their pills agree.
    func testAScopedSweepAsksOnlyAboutTheCheckoutsOfItsTerminals() {
        let terminals = [
            PullRequests.Terminal(id: a, root: "/repo", directory: "/repo", branch: "feat/x"),
            PullRequests.Terminal(id: b, root: "/repo", directory: "/repo/sub", branch: "feat/x"),
            PullRequests.Terminal(id: c, root: "/other", directory: "/other", branch: "feat/z"),
        ]
        let checkouts = PullRequests.checkouts(of: terminals, scope: .sessions([b]), resting: [])
        XCTAssertEqual(checkouts.map(\.ids), [[a, b]])
    }

    // The timer leaves a decided PR alone for a while; an eager lookup still asks.
    func testRestingCheckoutsAreSkippedOnlyByTheRegularPoll() {
        let terminals = [
            PullRequests.Terminal(id: a, root: "/repo", directory: "/repo", branch: "feat/x"),
            PullRequests.Terminal(id: b, root: "/repo", directory: "/repo/sub", branch: "feat/x"),
        ]
        XCTAssertTrue(PullRequests.checkouts(of: terminals, scope: .all, resting: [a, b]).isEmpty)
        XCTAssertEqual(PullRequests.checkouts(of: terminals, scope: .all, resting: [a]).count, 1,
                       "one terminal of the checkout is not resting")
        XCTAssertEqual(PullRequests.checkouts(of: terminals, scope: .sessions([a]), resting: [a, b]).count, 1)
    }

    func testOnlyDecidedPRsCheckedRecentlyRest() {
        let now = Date()
        let shown = [a: pr(.merged), b: pr(.closed), c: pr(.open), d: pr(.merged)]
        let decidedAt = [a: now.addingTimeInterval(-60), b: now.addingTimeInterval(-60),
                         c: now.addingTimeInterval(-60),
                         d: now.addingTimeInterval(-PullRequests.decidedRecheck)]
        XCTAssertEqual(PullRequests.resting(shown: shown, decidedAt: decidedAt, now: now), [a, b])
        XCTAssertEqual(PullRequests.resting(shown: shown, decidedAt: [:], now: now), [])
    }

    func testScopesAddUp() {
        XCTAssertEqual(PullRequests.SweepScope.sessions([a]).adding(.sessions([b])), .sessions([a, b]))
        // A terminal asked about by name stays named when a sweep of all joins it.
        XCTAssertEqual(PullRequests.SweepScope.sessions([a]).adding(.all), .allNaming([a]))
        XCTAssertEqual(PullRequests.SweepScope.all.adding(.sessions([a])), .allNaming([a]))
        XCTAssertEqual(PullRequests.SweepScope.all.adding(.all), .all)
        XCTAssertEqual(PullRequests.SweepScope.allNaming([a]).adding(.sessions([b])), .allNaming([a, b]))
        XCTAssertTrue(PullRequests.SweepScope.all.contains(a))
        XCTAssertTrue(PullRequests.SweepScope.allNaming([b]).contains(a))
        XCTAssertFalse(PullRequests.SweepScope.sessions([b]).contains(a))
    }

    /// `gh pr reopen` during a sweep, then the minute timer: the two wait for one run
    /// of all terminals, and the one that reopened its PR must still be asked.
    func testANamedTerminalIsAskedEvenWhileItsDecidedPRRests() {
        let terminals = [
            PullRequests.Terminal(id: a, root: "/r", directory: "/r", branch: "feat/x"),
            PullRequests.Terminal(id: b, root: "/s", directory: "/s", branch: "feat/y"),
        ]
        let merged = PullRequests.SweepScope.sessions([a]).adding(.all)
        let asked = PullRequests.checkouts(of: terminals, scope: merged, resting: [a, b])
        XCTAssertEqual(asked.map(\.ids), [[a]])
    }

    func testWhichToolCallsCanChangeABranchOrAPR() {
        for command in ["git push", "git checkout -b feat/x", "cd app && gh pr create --fill",
                        "/usr/bin/git switch main", "make && git commit -m x", "(git commit -am x)",
                        "echo hi; gh pr merge 3"] {
            XCTAssertTrue(PullRequests.toolMayChangeGit(toolName: "Bash", command: command), command)
        }
        for command in ["ls -la", "npm run digit", "cat .github/workflows/x.yml", "pnpm test",
                        "grep -r ghost .", "legit-tool run", "git-lfs-like",
                        // A read cannot change a branch or a PR.
                        "git status", "git diff --stat", "git -C ../app log --oneline -5",
                        "git --no-pager diff HEAD~1", "cd app && git status && git diff",
                        "git -c color.ui=never show HEAD"] {
            XCTAssertFalse(PullRequests.toolMayChangeGit(toolName: "Bash", command: command), command)
        }
        for command in ["git status && git push", "git", "git $CMD", "gh pr view 3",
                        "git -C ../app checkout main", "git branch -m new-name", "git remote set-url origin x",
                        "git log; git switch -"] {
            XCTAssertTrue(PullRequests.toolMayChangeGit(toolName: "Bash", command: command), command)
        }
        XCTAssertTrue(PullRequests.toolMayChangeGit(toolName: "Bash", command: nil))
        XCTAssertTrue(PullRequests.toolMayChangeGit(toolName: nil, command: nil), "no tool name: as before")
        XCTAssertTrue(PullRequests.toolMayChangeGit(toolName: "shell", command: nil), "another agent's tool")
        for tool in ["Read", "Edit", "Write", "Grep", "Glob", "WebFetch", "Task", "mcp__github__create_pr"] {
            XCTAssertFalse(PullRequests.toolMayChangeGit(toolName: tool, command: nil), tool)
        }
    }

    func testTheCheckoutRootIsWhereTheGitFolderIs() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("planchette-root-\(UUID().uuidString)")
        let deep = base.appendingPathComponent("packages/app/src")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: base.appendingPathComponent(".git"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let root = try XCTUnwrap(Titles.checkoutRoot(forDirectory: deep.path))
        XCTAssertEqual(URL(fileURLWithPath: root).resolvingSymlinksInPath().path,
                       base.resolvingSymlinksInPath().path)
        XCTAssertNil(Titles.checkoutRoot(forDirectory: "/"))
    }
}

// MARK: - Scrollback tail

final class UTF8TailTests: XCTestCase {
    private func tail(_ text: String, _ maxBytes: Int) -> String {
        let bytes = Array(text.utf8)
        return bytes.withUnsafeBytes {
            GhosttySurfaceNSView.utf8Tail($0.baseAddress!, count: bytes.count, maxBytes: maxBytes)
        }
    }

    func testKeepsTheEnd() {
        XCTAssertEqual(tail("hello world", 5), "world")
        XCTAssertEqual(tail("short", 100), "short")
        XCTAssertEqual(tail("abc", 0), "")
    }

    // A cut inside a character starts at the next whole one, never with a broken byte.
    func testNeverStartsInsideACharacter() {
        XCTAssertEqual(tail("aäb", 2), "b")        // "ä" is two bytes: cut in its middle
        XCTAssertEqual(tail("aäb", 3), "äb")
        XCTAssertEqual(tail("x🙂y", 4), "y")       // a four-byte emoji, cut in its middle
        XCTAssertEqual(tail("x🙂y", 5), "🙂y")
    }
}

// MARK: - Cache timer schedule

final class CacheScheduleTests: XCTestCase {
    private func entries(start: Date, expiresAt: Date) -> [TimeInterval] {
        Array(CacheSchedule(expiresAt: expiresAt).entries(from: start, mode: .normal))
            .map { $0.timeIntervalSince(start) }
    }

    // The label changes where the minutes left drop, at the expiry, and never after.
    func testEntriesFallOnTheMinutesBeforeTheExpiryAndEnd() {
        let start = Date(timeIntervalSinceReferenceDate: 10_000)
        XCTAssertEqual(entries(start: start, expiresAt: start.addingTimeInterval(150)), [0, 30, 90, 150])
        XCTAssertEqual(entries(start: start, expiresAt: start.addingTimeInterval(120)), [0, 60, 120])
        XCTAssertEqual(entries(start: start, expiresAt: start.addingTimeInterval(-5)), [0], "expired: one entry")
    }

    // The orange (five minutes left) starts on an entry, not up to a minute late.
    func testTheWarningStartsOnAnEntry() {
        let start = Date(timeIntervalSinceReferenceDate: 10_000)
        let expiry = start.addingTimeInterval(3600)
        let offsets = entries(start: start, expiresAt: expiry)
        XCTAssertTrue(offsets.contains(3600 - CacheTimer.warnRemaining))
        XCTAssertEqual(offsets.count, 61)
    }
}

// MARK: - Listening sockets from the kernel

final class ListeningSocketsTests: XCTestCase {
    // A socket this test listens on is in the list, with this process's pid and port;
    // after it closes, it is not.
    func testFindsASocketThisProcessListensOn() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        try XCTSkipIf(fd < 0, "no socket")
        var open = true
        defer { if open { close(fd) } }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        try XCTSkipIf(bound != 0 || Darwin.listen(fd, 1) != 0, "cannot listen on 127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        let port = Int(UInt16(bigEndian: addr.sin_port))

        let listeners = try XCTUnwrap(DevServerScanner.listeningSockets())
        let mine = listeners.filter { $0.pid == Int(getpid()) && $0.port == port }
        XCTAssertEqual(mine.count, 1, "listed once")
        XCTAssertFalse(mine.first?.command.isEmpty ?? true, "with the process's name")

        close(fd)
        open = false
        let after = try XCTUnwrap(DevServerScanner.listeningSockets())
        XCTAssertFalse(after.contains { $0.pid == Int(getpid()) && $0.port == port })
    }
}

// MARK: - Child command lines from the kernel

final class ChildArgumentsTests: XCTestCase {
    // The command lines of a process's children, read through libproc, say what `ps` says.
    func testTheKernelReadsWhatPsPrints() throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Two children of the shell, so the join is checked too.
        shell.arguments = ["-c", "/bin/sleep 3000 & /bin/sleep 3001 & wait"]
        try shell.run()
        defer {
            // The children first: they are not the test runner's to clean up.
            _ = Subprocess.run("/usr/bin/pkill", ["-P", String(shell.processIdentifier)], timeout: 5)
            shell.terminate()
        }
        let parent = shell.processIdentifier
        // Wait (by progress) until both children have run `exec`: between fork and exec a
        // child still shows the shell's command line. The deadline only ends a broken run;
        // a slow machine (endpoint security) may take long to get there.
        let expected = "/bin/sleep 3000 | /bin/sleep 3001"
        var kernel: String?
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline {
            kernel = Durable.kernelChildArguments(of: [parent])?[parent]
            if kernel == expected { break }
            usleep(50_000)
        }
        XCTAssertEqual(kernel, expected)
        let ps = try XCTUnwrap(Subprocess.run("/bin/ps", ["-axo", "pid=,ppid=,args="], timeout: 30))
        XCTAssertEqual(Durable.parseChildArguments(ps.stdoutString, parents: [parent])[parent], kernel)
    }
}


// MARK: - Small helpers of the performance pass

final class PerformanceHelperTests: XCTestCase {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plt-perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testTheSystemLanguageIsTheFirstSupportedOne() {
        XCTAssertEqual(AppLanguage.match(preferred: ["xx", "fr-CA", "de"]), .fr)
        XCTAssertEqual(AppLanguage.match(preferred: ["de-DE"]), .de)
        XCTAssertEqual(AppLanguage.match(preferred: ["xx-YY"]), .en)
        XCTAssertEqual(AppLanguage.match(preferred: []), .en)
        XCTAssertEqual(AppLanguage.match(preferred: ["system"]), .en, "never resolves to .system")
    }

    // The summary skip and the sweep both trust the stamp to change when a line is added.
    func testATranscriptStampChangesWhenTheFileGrows() throws {
        let file = try tempDir().appendingPathComponent("t.jsonl")
        XCTAssertNil(TranscriptStamp.of(path: file.path), "no file, no stamp")
        try Data("{}\n".utf8).write(to: file)
        let first = try XCTUnwrap(TranscriptStamp.of(path: file.path))
        XCTAssertEqual(TranscriptStamp.of(path: file.path), first, "unchanged file, same stamp")
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"a\":1}\n".utf8))
        try handle.close()
        XCTAssertNotEqual(TranscriptStamp.of(path: file.path), first)
    }

    // An IDE state file is parsed again only when its modification date changes.
    func testAnIDEStateFileIsParsedOnlyWhenItChanges() throws {
        let file = try tempDir().appendingPathComponent("storage.json")
        try Data("one".utf8).write(to: file)
        var parses = 0
        let parse: (URL) -> Set<String>? = { url in
            parses += 1
            return [String(decoding: (try? Data(contentsOf: url)) ?? Data(), as: UTF8.self)]
        }
        XCTAssertEqual(IDEs.parsedOnChange(file, parse: parse), ["one"])
        XCTAssertEqual(IDEs.parsedOnChange(file, parse: parse), ["one"])
        XCTAssertEqual(parses, 1, "the second read came from the cache")
        try Data("two".utf8).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: file.path)
        XCTAssertEqual(IDEs.parsedOnChange(file, parse: parse), ["two"])
        XCTAssertEqual(parses, 2)
        XCTAssertEqual(IDEs.parsedOnChange(file.appendingPathExtension("gone"), parse: parse), [])
    }

    // The default sidebar reads transcripts (for the conversation title) but draws no
    // usage, so the usage is not published.
    func testTheDefaultSidebarReadsTranscriptsButShowsNoUsage() {
        let details = SidebarDetails()
        XCTAssertFalse(details.showsTranscriptUsage)
        var withRing = details
        withRing.set(.contextUsage, true)
        XCTAssertTrue(withRing.showsTranscriptUsage)
        XCTAssertTrue(withRing.readsTranscripts)
    }

    // A tail window that starts inside a multi-byte character still yields the prompt and
    // the answer (the strict decoder returned nil for the whole tail).
    func testTheSummaryTailSurvivesACutInsideACharacter() throws {
        let file = try tempDir().appendingPathComponent("t.jsonl")
        var data = Data()
        // Padding of umlauts, so the 96 KB window starts inside one ("ä" is two bytes).
        let filler = String(repeating: "ä", count: 60_000)
        data.append(Data(#"{"type":"user","message":{"content":"\#(filler)"}}"#.utf8))
        data.append(0x0A)
        data.append(Data(#"{"type":"user","message":{"content":"Grüße an das Team"}}"#.utf8))
        data.append(0x0A)
        data.append(Data(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Schön, erledigt"}]}}"#.utf8))
        data.append(0x0A)
        // Make the window start on the second byte of an "ä": one byte more at the end
        // moves the start by one, and the filler stays where it is.
        let window = 96 * 1024
        let fillerStart = Data(#"{"type":"user","message":{"content":""#.utf8).count
        if (data.count - window - fillerStart) % 2 == 0 { data.append(0x20) }
        let start = data.count - window
        XCTAssertGreaterThan(start, fillerStart)
        XCTAssertEqual(data[start] & 0xC0, 0x80, "the window starts inside a character")
        try data.write(to: file)
        let tail = TranscriptReader.tail(path: file.path)
        XCTAssertEqual(tail.lastUserPrompt, "Grüße an das Team")
        XCTAssertEqual(tail.lastAssistantText, "Schön, erledigt")
    }

    // Rules that read different numbers of lines see different regions, also with the
    // haystack built once per number of lines.
    func testRulesWithDifferentTailsSeeTheirOwnRegion() {
        let short = ScreenRule(id: "short", state: .blocked, priority: 2, tailLines: 1, contains: ["marker"])
        let long = ScreenRule(id: "long", state: .working, priority: 1, tailLines: 3, contains: ["marker"])
        let lines = ["marker up here", "something", "last line"]
        XCTAssertEqual(ScreenDetector.detect(lines: lines, rules: [short, long])?.ruleID, "long",
                       "the marker is outside the short rule's one line")
        let sameTail = ScreenRule(id: "same", state: .idle, priority: 3, tailLines: 1, contains: ["last"])
        XCTAssertEqual(ScreenDetector.detect(lines: lines, rules: [short, long, sameTail])?.ruleID, "same")
    }
}

final class ReminderTests: XCTestCase {
    private let since = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor
    private func due(_ state: AttentionState, muted: Bool = false, after seconds: TimeInterval,
                     reminded: Bool = false) -> Bool {
        AppState.reminderDue(state: state, muted: muted, since: since,
                             now: since.addingTimeInterval(seconds), reminded: reminded)
    }

    // One reminder per spell for a question that waited the threshold. (Whether a project is a
    // favorite is not an input any more; no test here can see a guard put back around the call.)
    @MainActor
    func testAQuestionThatWaitedTheThresholdIsRemindedOnce() {
        let threshold = AppState.escalationThreshold
        XCTAssertFalse(due(.waiting, after: threshold - 1))
        XCTAssertTrue(due(.waiting, after: threshold))
        XCTAssertFalse(due(.waiting, after: threshold, reminded: true), "once per spell")
    }

    // An error can be a shell command's exit 1: nothing waits for an answer, so no reminder.
    // Muted covers snoozed, parked and the terminal in front of you.
    @MainActor
    func testOnlyAnOpenQuestionIsReminded() {
        let threshold = AppState.escalationThreshold
        XCTAssertFalse(due(.waiting, muted: true, after: threshold * 10))
        for state in [AttentionState.error, .running, .ready, .free] {
            XCTAssertFalse(due(state, after: threshold * 10), "\(state)")
        }
    }

    // A question found by hand after a while offers ⌘⇧K; one answered while watching it arrive,
    // one already read, or an error does not.
    @MainActor
    func testTheJumpHintFollowsAQuestionThatWaited() {
        let after = AppState.jumpHintAfter
        XCTAssertFalse(AppState.jumpHintDue(state: .waiting, seen: false, waited: after - 1))
        XCTAssertTrue(AppState.jumpHintDue(state: .waiting, seen: false, waited: after))
        XCTAssertFalse(AppState.jumpHintDue(state: .waiting, seen: true, waited: after * 10))
        XCTAssertFalse(AppState.jumpHintDue(state: .error, seen: false, waited: after * 10), "only questions")
    }
}
