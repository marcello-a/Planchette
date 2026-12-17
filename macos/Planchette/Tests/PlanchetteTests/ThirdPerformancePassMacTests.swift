import Combine
import XCTest
@testable import Planchette

/// The macOS side of the third performance pass: the notepad's edit count and the scrollback
/// snapshot's skip.
final class ThirdPerformancePassMacTests: XCTestCase {
    func testOnlyCharacterEditsAndANewStorageMoveTheEditCount() {
        let styler = NotepadStyler()
        let storage = NSTextStorage(string: "```\ncode\n```\n")
        styler.attach(to: storage)
        let attached = styler.characterEdits
        storage.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 3))
        XCTAssertEqual(styler.characterEdits, attached, "an attribute is not a new text")
        storage.replaceCharacters(in: NSRange(location: 4, length: 0), with: "x")
        XCTAssertEqual(styler.characterEdits, attached + 1, "a typed character is")
        storage.replaceCharacters(in: NSRange(location: 4, length: 1), with: "")
        XCTAssertEqual(styler.characterEdits, attached + 2, "so is a deleted one")
        styler.attach(to: NSTextStorage(string: "other"))
        XCTAssertEqual(styler.characterEdits, attached + 3, "and another storage")
    }

    func testASnapshotIsSkippedOnlyForTheSameRecentScreenWithItsFile() {
        let now = Date(timeIntervalSince1970: 10_000)
        let fresh = (digest: 7, at: now.addingTimeInterval(-60))
        func skips(sync: Bool = false, active: Int? = 7, last: (digest: Int, at: Date)? = fresh,
                   file: Bool = true) -> Bool {
            TerminalRegistry.skipsSnapshot(sync: sync, active: active, last: last, now: now, fileExists: { file })
        }
        XCTAssertTrue(skips(), "the same bottom screen, read a minute ago, file there")
        XCTAssertFalse(skips(sync: true), "quit reads every terminal")
        XCTAssertFalse(skips(active: 8), "the screen changed")
        XCTAssertFalse(skips(active: nil), "the screen could not be read")
        XCTAssertFalse(skips(last: nil), "never read")
        XCTAssertFalse(skips(file: false), "the file is gone")
        let old = (digest: 7, at: now.addingTimeInterval(-TerminalRegistry.snapshotMaxAge - 1))
        XCTAssertFalse(skips(last: old), "the last full read is too old")
    }

    @MainActor
    func testTheMenuBarStorePublishesOnlyAChangeOncePerTurn() {
        final class Source: ObservableObject {
            @Published var counts = MenuBarCounts()
        }
        let source = Source()
        let store = MenuBarStore(changes: source.objectWillChange) { source.counts }
        var published = 0
        let watch = store.objectWillChange.sink { _ in published += 1 }
        defer { watch.cancel() }
        func nextTurn() {
            let turn = expectation(description: "the main queue ran the queued read")
            DispatchQueue.main.async { turn.fulfill() }
            wait(for: [turn], timeout: 5)
        }

        source.counts = MenuBarCounts()
        source.counts = MenuBarCounts()
        nextTurn()
        XCTAssertEqual(published, 0, "equal numbers do not redraw the item")

        source.counts = MenuBarCounts(errors: 0, waiting: 1, ready: 0)
        source.counts = MenuBarCounts(errors: 0, waiting: 2, ready: 1)
        nextTurn()
        XCTAssertEqual(published, 1, "two writes in one turn: one redraw")
        XCTAssertEqual(store.counts, MenuBarCounts(errors: 0, waiting: 2, ready: 1), "with the last numbers")

        source.counts = MenuBarCounts(errors: 0, waiting: 2, ready: 1)
        nextTurn()
        XCTAssertEqual(published, 1, "the same numbers again do not redraw")
    }
}
