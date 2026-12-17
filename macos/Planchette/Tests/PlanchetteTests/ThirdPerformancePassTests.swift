import XCTest
@testable import Planchette

/// The shortcuts of the third performance pass give the answers the work they skip would give.
final class ThirdPerformancePassTests: XCTestCase {
    // MARK: Search

    /// The fold as it was before the ASCII shortcut.
    private func unicodeFold(_ character: Character) -> Character {
        let lowered = character.lowercased()
        return lowered.decomposedStringWithCanonicalMapping.unicodeScalars.first.map { Character($0) } ?? character
    }

    func testTheAsciiFoldIsTheUnicodeFold() {
        for value in UInt8(0)...UInt8(127) {
            let character = Character(Unicode.Scalar(value))
            XCTAssertEqual(SearchRanking.fold(character), unicodeFold(character), "ASCII \(value)")
        }
        for character in ["É", "ß", "Ö", "日", "e\u{301}"].map(Character.init) {
            XCTAssertEqual(SearchRanking.fold(character), unicodeFold(character), String(character))
        }
        // The one difference: a CRLF stays itself (it was cut to its CR). Whitespace either
        // way, and no query word holds one.
        XCTAssertEqual(SearchRanking.fold(Character("\r\n")), Character("\r\n"))
    }

    /// The word split as it was before the ASCII shortcut.
    private func unicodeWordRanges(in text: [Character]) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start: Int?
        for index in text.indices {
            let character = text[index]
            guard character.isLetter || character.isNumber else {
                if let s = start { ranges.append(s..<index); start = nil }
                continue
            }
            if let s = start {
                let previous = text[index - 1]
                if (previous.isLowercase && character.isUppercase) || previous.isNumber != character.isNumber {
                    ranges.append(s..<index)
                    start = index
                }
            } else {
                start = index
            }
        }
        if let s = start { ranges.append(s..<text.count) }
        return ranges
    }

    func testTheAsciiWordSplitIsTheUnicodeOne() {
        let ascii = (UInt8(0)...UInt8(127)).map { Character(Unicode.Scalar($0)) }
        // Every pair of ASCII characters, so every step between two kinds is seen.
        for first in ascii {
            let text = ascii.flatMap { [first, $0] }
            XCTAssertEqual(SearchRanking.wordRanges(in: text), unicodeWordRanges(in: text), String(first))
        }
        for text in ["roomView2", "Café-Crème", "ÄpfelBirne", "日本語abc12", "Ⅻtest", "e\u{301}X", "a\r\nB"] {
            XCTAssertEqual(SearchRanking.wordRanges(in: Array(text)), unicodeWordRanges(in: Array(text)), text)
        }
    }

    func testRankingPreparedEntriesGivesTheKnownOrder() {
        let gallery = SearchEntry(id: UUID(), title: "Gallery wall", branch: "feat/NIE-1902-gallery", urgency: 1)
        let menu = SearchEntry(id: UUID(), title: "menu", path: "/Users/me/gallery", note: "wall menu")
        let other = SearchEntry(id: UUID(), title: "other", tags: ["gallery"], pullRequest: 1902)
        let prepared = [gallery, menu, other].map(SearchRanking.prepare)
        // The same prepared entries answer every query of a search, key after key.
        XCTAssertEqual(SearchRanking.rank("gal", in: prepared).map(\.id), [gallery.id, other.id, menu.id])
        XCTAssertEqual(SearchRanking.rank("wall menu", in: prepared).map(\.id), [menu.id])
        XCTAssertEqual(SearchRanking.rank("#1902", in: prepared).map(\.id), [other.id, gallery.id])
        XCTAssertEqual(SearchRanking.rank("zzz", in: prepared), [])
    }

    // MARK: The workspace file

    private func temporaryURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("planchette-state-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("state.json")
    }

    private let windowID = UUID()

    private func state(language: AppLanguage) -> PersistedState {
        PersistedState(groups: [], sessions: [], windows: [WindowModel(id: windowID)], aiEnabled: false,
                       language: language, appearance: .system, autoUpdateCheck: true, durableTerminals: true)
    }

    func testTheWriterWritesInOrderAndOnlyWhatChanged() throws {
        let url = try temporaryURL()
        let writer = StateWriter(url: url)
        writer.write(state(language: .en), wait: false)
        writer.write(state(language: .de), wait: false)
        writer.drain()
        let decoded = try JSONDecoder().decode(PersistedState.self, from: Data(contentsOf: url))
        XCTAssertEqual(decoded.language, .de, "the later save lands last")
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)

        let written = AppState.fileIdentity(url.path)
        writer.write(state(language: .de), wait: true)
        XCTAssertEqual(AppState.fileIdentity(url.path), written, "the same bytes are not written again")

        try FileManager.default.removeItem(at: url)
        writer.write(state(language: .de), wait: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "a deleted file is written again")

        let again = AppState.fileIdentity(url.path)
        writer.forget()
        writer.write(state(language: .de), wait: true)
        XCTAssertNotEqual(AppState.fileIdentity(url.path), again, "after forget, the next save writes")
    }

    // MARK: Texts that name a key

    func testRewrittenTextsFollowTheReplacements() {
        let saved = L10n.shortcutReplacements
        let language = L10n.current
        defer {
            L10n.shortcutReplacements = saved
            L10n.current = language
        }
        L10n.current = .en
        L10n.shortcutReplacements = []
        // A text that names ⌘T on its own, so the replacement applies.
        let key = LKey.newTerminalHint
        let plain = L10n.t(key)
        XCTAssertTrue(plain.contains("⌘T"), plain)
        let spelling = "⌘T"
        L10n.shortcutReplacements = [(from: spelling, to: "⌥⌘Ö")]
        let first = L10n.t(key)
        XCTAssertNotEqual(first, plain, "the text names the replaced key: \(plain)")
        XCTAssertEqual(first, ShortcutBook.rewrite(plain, replacements: L10n.shortcutReplacements))
        XCTAssertEqual(L10n.t(key), first, "the kept text is the same")
        L10n.shortcutReplacements = [(from: spelling, to: "⌃⌘Ü")]
        XCTAssertEqual(L10n.t(key), ShortcutBook.rewrite(plain, replacements: L10n.shortcutReplacements),
                       "a change of the replacements is not answered from the kept text")
        L10n.shortcutReplacements = []
        XCTAssertEqual(L10n.t(key), plain)
    }

    // MARK: Pull requests and hooks

    func testOnlyAFinishedToolCallIsClassifiedForGit() {
        for event in ["PostToolUse", "PostToolUseFailure", "PermissionDenied"] {
            let read = PullRequests.gitSignals(event: event, toolName: "Read", command: nil)
            XCTAssertFalse(read.mayChangeGit, event)
            XCTAssertFalse(read.mayTouchGitByTurnEnd, event)
            let push = PullRequests.gitSignals(event: event, toolName: "Bash", command: "git push")
            XCTAssertTrue(push.mayChangeGit, event)
            XCTAssertTrue(push.mayTouchGitByTurnEnd, event)
        }
        for event in ["PreToolUse", "PermissionRequest", "Stop", "UserPromptSubmit", ""] {
            let signals = PullRequests.gitSignals(event: event, toolName: "Read", command: nil)
            XCTAssertTrue(signals.mayChangeGit && signals.mayTouchGitByTurnEnd, "\(event) is not read: true")
        }
    }

    func testComingBackSkipsTheSweepOnlyAfterAGlanceAway() {
        let now = Date(timeIntervalSince1970: 10_000)
        func skips(sweptAgo: TimeInterval?, awayFor: TimeInterval?) -> Bool {
            PullRequests.activationSkipsSweep(
                lastSweep: sweptAgo.map { now.addingTimeInterval(-$0) },
                resignedAt: awayFor.map { now.addingTimeInterval(-$0) }, now: now, pollInterval: 60)
        }
        XCTAssertTrue(skips(sweptAgo: 20, awayFor: 5), "a few seconds in the editor")
        XCTAssertFalse(skips(sweptAgo: 20, awayFor: 40), "long enough to merge a PR in the browser")
        XCTAssertFalse(skips(sweptAgo: 90, awayFor: 5), "the last sweep is older than the poll")
        XCTAssertFalse(skips(sweptAgo: nil, awayFor: 5), "no sweep that GitHub answered yet")
        XCTAssertFalse(skips(sweptAgo: 20, awayFor: nil), "never left")
    }

    func testMenuBarCountsTakeQuestionsErrorsAndUnseenResultsOfLoudTerminals() {
        func session(_ state: AttentionState, seen: Bool = true) -> TerminalSession {
            var session = TerminalSession(groupID: UUID(), workingDirectory: "/tmp")
            session.state = state
            session.seen = seen
            return session
        }
        let muted = session(.waiting)
        let all = [session(.error), session(.waiting), session(.ready, seen: false), session(.ready),
                   session(.running), session(.free), muted]
        let counts = MenuBarCounts.of(all) { $0.id == muted.id }
        XCTAssertEqual(counts, MenuBarCounts(errors: 1, waiting: 1, ready: 1),
                       "a read result and a muted question are not counted")
        XCTAssertFalse(counts.isQuiet)
        XCTAssertTrue(MenuBarCounts.of([session(.running), session(.ready)]) { _ in false }.isQuiet)
    }
}
