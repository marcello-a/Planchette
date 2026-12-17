import XCTest
@testable import Planchette

/// A mouse selection in a durable terminal is tmux's; the context menu and ⌘C ask tmux for it.
final class DurableCopyTests: XCTestCase {
    private let id = UUID(uuidString: "0A1B2C3D-0000-4000-8000-0000000000AB")!

    func testTheQueryAsksThePaneWhetherItHoldsASelection() {
        XCTAssertEqual(
            Durable.selectionQueryArguments(session: id),
            ["-L", Durable.serverName, "display-message", "-p", "-t", Durable.paneTarget(for: id),
             "#{selection_present}"])
    }

    // Outside copy mode tmux prints an empty line, not "0".
    func testOnlyAOneIsASelection() {
        XCTAssertTrue(Durable.parseSelectionReply("1\n"))
        XCTAssertFalse(Durable.parseSelectionReply("0\n"))
        XCTAssertFalse(Durable.parseSelectionReply("\n"))
        XCTAssertFalse(Durable.parseSelectionReply("can't find pane: =planchette-x:"))
    }

    // One call: the copy makes the newest buffer, and show-buffer prints the newest buffer.
    // The selection stays on screen, as after a drag.
    func testTheCopyKeepsTheSelectionAndPrintsTheBufferItMade() {
        XCTAssertEqual(
            Durable.copySelectionArguments(session: id),
            ["-L", Durable.serverName, "send-keys", "-X", "-t", Durable.paneTarget(for: id),
             "copy-pipe-no-clear", ";", "show-buffer"])
    }
}
