import XCTest
@testable import Planchette

/// At most one waiting summary run per terminal (`AIAssist.sessionUpdated`).
final class SummaryWaitlistTests: XCTestCase {
    private let a = UUID(), b = UUID()
    private func job(_ path: String, force: Bool = false) -> SummaryJob {
        SummaryJob(transcriptPath: path, cwd: "/dev/x", force: force)
    }

    func testTheFirstRequestOfATerminalIsANewRun() {
        var list = SummaryWaitlist()
        XCTAssertTrue(list.add(job("/t/1"), for: a))
        XCTAssertTrue(list.add(job("/t/2"), for: b), "another terminal waits on its own")
    }

    func testASecondRequestJoinsTheWaitingRunWithTheNewerInputs() {
        var list = SummaryWaitlist()
        XCTAssertTrue(list.add(job("/t/before-clear"), for: a))
        XCTAssertFalse(list.add(job("/t/after-clear"), for: a))
        XCTAssertEqual(list.take(a), job("/t/after-clear"))
    }

    func testAForcedRequestStaysForcedWhateverJoinsIt() {
        var list = SummaryWaitlist()
        XCTAssertTrue(list.add(job("/t/1", force: true), for: a))
        XCTAssertFalse(list.add(job("/t/1"), for: a))
        XCTAssertEqual(list.take(a)?.force, true)

        XCTAssertTrue(list.add(job("/t/1"), for: a))
        XCTAssertFalse(list.add(job("/t/1", force: true), for: a))
        XCTAssertEqual(list.take(a)?.force, true)
    }

    func testARunThatStartedLetsTheNextTurnQueueItsOwn() {
        var list = SummaryWaitlist()
        XCTAssertTrue(list.add(job("/t/1"), for: a))
        XCTAssertNotNil(list.take(a))
        XCTAssertNil(list.take(a), "taken once")
        XCTAssertTrue(list.add(job("/t/1"), for: a), "a turn that ends while the run works gets a run")
    }
}
