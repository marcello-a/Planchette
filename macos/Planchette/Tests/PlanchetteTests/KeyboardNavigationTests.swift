import XCTest
@testable import Planchette

final class KeyboardNavigationTests: XCTestCase {
    func testDigitPicksTabAndNineIsLast() {
        XCTAssertEqual(KeyboardNavigation.tabIndex(forDigit: 1, count: 3), 0)
        XCTAssertEqual(KeyboardNavigation.tabIndex(forDigit: 3, count: 3), 2)
        XCTAssertNil(KeyboardNavigation.tabIndex(forDigit: 4, count: 3))
        XCTAssertEqual(KeyboardNavigation.tabIndex(forDigit: 9, count: 3), 2)
        XCTAssertEqual(KeyboardNavigation.tabIndex(forDigit: 9, count: 12), 11)
        XCTAssertNil(KeyboardNavigation.tabIndex(forDigit: 1, count: 0))
    }

    func testStepWrapsBothWays() {
        XCTAssertEqual(KeyboardNavigation.step(from: 0, by: 1, count: 3), 1)
        XCTAssertEqual(KeyboardNavigation.step(from: 2, by: 1, count: 3), 0)
        XCTAssertEqual(KeyboardNavigation.step(from: 1, by: -1, count: 3), 0)
        XCTAssertEqual(KeyboardNavigation.step(from: 0, by: -1, count: 3), 2)
        XCTAssertEqual(KeyboardNavigation.step(from: nil, by: 1, count: 3), 0)
        XCTAssertEqual(KeyboardNavigation.step(from: nil, by: -1, count: 3), 2)
        XCTAssertNil(KeyboardNavigation.step(from: nil, by: 1, count: 0))
    }

    func testNextSkipsWhatDoesNotMatchAndWraps() {
        let order = [1, 2, 3, 4], even = { (n: Int) in n % 2 == 0 }
        XCTAssertEqual(KeyboardNavigation.next(after: 1, in: order, where: even), 2)
        XCTAssertEqual(KeyboardNavigation.next(after: 2, in: order, where: even), 4)
        XCTAssertEqual(KeyboardNavigation.next(after: 4, in: order, where: even), 2, "wraps")
        XCTAssertEqual(KeyboardNavigation.next(after: 9, in: order, where: even), 2, "not in the order")
        XCTAssertEqual(KeyboardNavigation.next(after: nil, in: order, where: even), 2)
        XCTAssertEqual(KeyboardNavigation.next(after: 3, in: order, where: { $0 == 3 }), 3, "itself, last")
        XCTAssertNil(KeyboardNavigation.next(after: 1, in: order, where: { $0 > 4 }))
        XCTAssertNil(KeyboardNavigation.next(after: nil, in: [Int](), where: even))
    }
}

final class TerminalTrailTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID()

    private func trail(_ ids: UUID...) -> TerminalTrail {
        var trail = TerminalTrail()
        ids.forEach { trail.visit($0) }
        return trail
    }

    func testBackAndForwardAgain() {
        var trail = trail(a, b, c)
        XCTAssertNil(trail.forward { _ in true }, "at the end")
        XCTAssertEqual(trail.back { _ in true }, b)
        trail.visit(b)   // its terminal comes to the front
        XCTAssertEqual(trail.back { _ in true }, a)
        XCTAssertNil(trail.back { _ in true })
        XCTAssertEqual(trail.current, a)
        XCTAssertEqual(trail.forward { _ in true }, b)
        XCTAssertEqual(trail.forward { _ in true }, c)
        XCTAssertNil(trail.forward { _ in true })
    }

    func testGoingSomewhereNewEndsTheWayForward() {
        var trail = trail(a, b)
        XCTAssertEqual(trail.back { _ in true }, a)
        trail.visit(c)
        XCTAssertNil(trail.forward { _ in true })
        XCTAssertEqual(trail.back { _ in true }, a)
    }

    func testAClosedTerminalIsSkippedAndNeverLeadsNowhere() {
        var trail = trail(a, b, a, b, c)
        XCTAssertEqual(trail.back { $0 != self.b }, a)
        XCTAssertNil(trail.back { $0 != self.b }, "a, then the closed b, then a again: no step")
    }

    func testTheTrailIsBounded() {
        var trail = TerminalTrail()
        for _ in 0..<200 { trail.visit(UUID()) }
        var steps = 0
        while trail.back(exists: { _ in true }) != nil { steps += 1 }
        XCTAssertEqual(steps, TerminalTrail.limit)
    }
}

final class ReopenTerminalTests: XCTestCase {
    func testReopenedKeepsPlaceAndSettingsButNotIdentityOrState() {
        var closed = TerminalSession(groupID: UUID(), workingDirectory: "/repo")
        closed.currentDirectory = "/repo/sub"
        closed.customTitle = "api"
        closed.tags = ["x"]
        closed.startupCommand = "npm run dev"
        closed.state = .running
        closed.claudeSessionID = "abc"
        let fresh = TerminalSession(groupID: UUID(), workingDirectory: "/elsewhere")
        let reopened = closed.reopened(into: fresh)
        XCTAssertEqual(reopened.id, fresh.id)
        XCTAssertEqual(reopened.groupID, fresh.groupID)
        XCTAssertEqual(reopened.workingDirectory, "/repo")
        XCTAssertEqual(reopened.currentDirectory, "/repo/sub")
        XCTAssertEqual(reopened.customTitle, "api")
        XCTAssertEqual(reopened.tags, ["x"])
        XCTAssertEqual(reopened.startupCommand, "npm run dev")
        XCTAssertEqual(reopened.state, .free)
        XCTAssertNil(reopened.claudeSessionID)
    }
}
