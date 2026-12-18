import XCTest
@testable import Planchette

final class TodoistSyncTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func task(_ id: String, _ content: String) -> TodoistTask {
        TodoistTask(id: id, content: content, description: "")
    }

    /// One poll: fetched at `at` (and merged right after it).
    @discardableResult
    private func poll(_ board: inout TodoBoard, _ tasks: [TodoistTask], at: TimeInterval = 0,
                      busy: TodoistBusy = TodoistBusy()) -> (retry: [TodoistPush], missing: [String]) {
        board.mergeTodoist(tasks, fetchedAt: t0.addingTimeInterval(at), busy: busy, now: t0.addingTimeInterval(at + 1))
    }

    private func card(_ board: TodoBoard, _ text: String) -> TodoItem? {
        board.items.first { $0.text == text }
    }

    func testMergeAddsRenamesAdoptsAndReportsMissing() {
        var board = TodoBoard()
        board.add("Local card")
        board.add("Gone card")
        board.update(board.items[1].id) { $0.todoistID = "9" }
        let (retry, missing) = poll(&board, [task("1", "New task"), task("2", "Local card")])
        XCTAssertEqual(retry, [])
        XCTAssertEqual(missing, ["9"])
        XCTAssertEqual(board.items.count, 3)
        XCTAssertEqual(card(board, "Local card")?.todoistID, "2")
        XCTAssertEqual(card(board, "New task")?.todoistID, "1")
        XCTAssertEqual(card(board, "New task")?.link, "https://app.todoist.com/app/task/1")

        poll(&board, [task("1", "Renamed"), task("2", "Local card"), task("9", "Gone card")])
        XCTAssertNotNil(card(board, "Renamed"))
        XCTAssertEqual(board.items.count, 3)
    }

    func testAFailedCloseIsSentAgainButNeverOneInFlight() {
        var board = TodoBoard()
        poll(&board, [task("1", "A")])
        let id = board.items[0].id
        board.move(id, to: .done)
        board.markTodoist([.close("1")])
        XCTAssertEqual(poll(&board, [task("1", "A")], at: 10, busy: TodoistBusy(closing: ["1"])).retry, [],
                       "the close is still on its way: a second one would skip a recurring task's date")
        XCTAssertEqual(poll(&board, [task("1", "A")], at: 20).retry, [.close("1")], "it failed: again")
        XCTAssertEqual(board.items[0].lane, .done)
    }

    func testAConfirmedCloseIsNeverSentAgainAndAnOpenTaskLaterIsAReopen() {
        var board = TodoBoard()
        poll(&board, [task("1", "Standup")])
        let id = board.items[0].id
        board.move(id, to: .done)
        board.markTodoist([.close("1")])
        board.todoistClosed("1", at: t0.addingTimeInterval(100))
        XCTAssertFalse(board.items[0].todoistClosePending)

        XCTAssertEqual(poll(&board, [task("1", "Standup")], at: 50).retry, [],
                       "fetched before Todoist confirmed the close: stale, nothing sent")
        XCTAssertEqual(board.items[0].lane, .done)

        // A recurring task's next date, or a reopen in Todoist (also one made while the app was closed).
        XCTAssertEqual(poll(&board, [task("1", "Standup")], at: 200).retry, [], "never closed again")
        XCTAssertEqual(board.items[0].lane, .queued, "the card follows the open task")
        XCTAssertNil(board.items[0].doneAt)
        XCTAssertNil(board.items[0].todoistClosedAt)
    }

    func testANewTaskIsNeverTakenForADoneCardWithTheSameTitle() {
        var board = TodoBoard()
        board.add("Review PR")
        board.move(board.items[0].id, to: .done)
        XCTAssertEqual(poll(&board, [task("5", "Review PR")]).retry, [], "nothing is closed")
        XCTAssertNil(board.items[0].todoistID, "the old done card stays local")
        XCTAssertEqual(board.items.count, 2)
        XCTAssertEqual(board.items[1].todoistID, "5")
        XCTAssertEqual(board.items[1].lane, .queued)
    }

    func testADoneCardWhoseCreateIsInFlightIsNotDuplicated() {
        var board = TodoBoard()
        let typed = board.add("Fresh")!
        board.move(typed.id, to: .done)
        let busy = TodoistBusy(creating: [typed.id])
        XCTAssertEqual(poll(&board, [task("7", "Fresh")], busy: busy).retry, [])
        XCTAssertEqual(board.items.count, 1, "the poll saw the task before the create's answer")
        XCTAssertEqual(board.items[0].todoistID, "7")
        XCTAssertTrue(board.items[0].todoistClosePending, "its close is due")
        XCTAssertEqual(poll(&board, [task("7", "Fresh")], at: 5, busy: busy).retry, [],
                       "not from the poll while the create is on its way")
        XCTAssertTrue(board.todoistCreated(card: typed.id, task: task("7", "Fresh")), "the create's answer closes it")
    }

    func testADeletedCardStaysAwayUntilItsTaskLeavesTheFilter() {
        var board = TodoBoard()
        poll(&board, [task("1", "A")])
        board.remove(board.items[0].id)
        poll(&board, [task("1", "A")])
        XCTAssertTrue(board.items.isEmpty, "not brought back")
        poll(&board, [])
        XCTAssertTrue(board.todoistSkipped.isEmpty, "forgotten once it left the filter")
        poll(&board, [task("1", "A")])
        XCTAssertEqual(board.items.count, 1, "a task that comes back later is a card again")
    }

    func testACardDeletedBeforeItsCreateAnswerLeavesItsTaskSkipped() {
        var board = TodoBoard()
        let typed = board.add("Gone")!
        board.remove(typed.id)
        XCTAssertFalse(board.todoistCreated(card: typed.id, task: task("3", "Gone")))
        poll(&board, [task("3", "Gone")])
        XCTAssertTrue(board.items.isEmpty)
    }

    func testClearDoneKeepsAnUnconfirmedCloseGoing() {
        var old = TodoBoard()
        poll(&old, [task("1", "A"), task("2", "B")])
        for item in old.items { old.move(item.id, to: .done) }
        old.markTodoist([.close("1")])
        var new = old
        new.clearDone()
        XCTAssertEqual(TodoistSync.pushes(from: old, to: new), [.close("1")], "sent again; B had no close pending")
        XCTAssertEqual(new.todoistSkipped, ["1"], "and the open task does not come back meanwhile")
    }

    func testATaskOutsideTheFilterIsAskedAboutAtMostHourly() {
        var board = TodoBoard()
        poll(&board, [task("1", "Finished"), task("2", "Typed here"), task("3", "Unknown")])
        XCTAssertEqual(Set(poll(&board, [], at: 10).missing), ["1", "2", "3"])
        board.settleTodoist(["1": .finished, "2": .open], askedAt: t0.addingTimeInterval(15), now: t0.addingTimeInterval(20))
        XCTAssertEqual(card(board, "Finished")?.lane, .done)
        XCTAssertEqual(card(board, "Typed here")?.todoistID, "2", "an open task keeps its link")
        XCTAssertEqual(card(board, "Typed here")?.lane, .queued)
        XCTAssertEqual(poll(&board, [], at: 30).missing, ["3"], "the open one waits an hour, no answer asks again")
        XCTAssertEqual(Set(poll(&board, [], at: 20 + TodoistSync.lookupInterval).missing), ["2", "3"])

        XCTAssertEqual(TodoistTaskState.of(status: 404, data: Data()), .finished)
        XCTAssertEqual(TodoistTaskState.of(status: 200, data: Data(#"{"id":"1","content":"x","checked":true}"#.utf8)), .finished)
        XCTAssertEqual(TodoistTaskState.of(status: 200, data: Data(#"{"id":"1","content":"x","checked":false}"#.utf8)), .open)
        XCTAssertNil(TodoistTaskState.of(status: 500, data: Data()), "no answer changes nothing")
        XCTAssertNil(TodoistTaskState.of(status: 200, data: Data("<html>".utf8)))
    }

    func testANewTokenForgetsEveryTask() {
        var board = TodoBoard()
        poll(&board, [task("1", "A"), task("2", "B")])
        board.markTodoist([.close("1")])
        board.remove(board.items[1].id)
        board.forgetTodoist()
        XCTAssertTrue(board.items.allSatisfy { $0.todoistID == nil && !$0.todoistClosePending })
        XCTAssertTrue(board.todoistSkipped.isEmpty)
        XCTAssertTrue(poll(&board, []).missing.isEmpty, "nothing to look up under the new account")
    }

    func testTheSyncStateSurvivesASave() throws {
        var board = TodoBoard()
        poll(&board, [task("1", "A"), task("2", "B"), task("3", "C")])
        board.markTodoist([.close("1")])
        board.todoistClosed("1", at: t0)
        board.markTodoist([.close("3")])
        board.settleTodoist(["3": .open], askedAt: t0, now: t0)
        board.remove(board.items[1].id)
        let copy = try JSONDecoder().decode(TodoBoard.self, from: JSONEncoder().encode(board))
        XCTAssertEqual(copy, board)
        XCTAssertEqual(copy.items[0].todoistClosedAt, t0)
        XCTAssertTrue(copy.items[1].todoistClosePending)
        XCTAssertEqual(copy.items[1].todoistLookedUpAt, t0)
        XCTAssertEqual(copy.todoistSkipped, ["2"])
    }

    func testPushes() {
        var old = TodoBoard()
        old.add("Synced")
        old.update(old.items[0].id) { $0.todoistID = "1" }
        let synced = old.items[0].id
        var new = old
        let created = new.add("Fresh")!
        new.move(synced, to: .done)
        new.update(synced) { $0.text = "Synced!" }
        XCTAssertEqual(TodoistSync.pushes(from: old, to: new),
                       [.create(card: created.id, content: "Fresh"), .close("1"), .rename("1", content: "Synced!")])
        XCTAssertEqual(TodoistSync.pushes(from: new, to: old).first, .reopen("1"))
    }

    func testParsePage() {
        let data = Data(#"{"results":[{"id":"7","content":"Hi","description":"d","checked":false},{"bad":1}],"next_cursor":"c"}"#.utf8)
        let page = TodoistSync.parsePage(data)
        XCTAssertEqual(page?.tasks, [TodoistTask(id: "7", content: "Hi", description: "d")])
        XCTAssertEqual(page?.next, "c")
    }

    func testAFailedReopenIsSentAgainAndNoClosedAnswerUndoesIt() {
        var board = TodoBoard()
        poll(&board, [task("1", "A")])
        let id = board.items[0].id
        board.move(id, to: .done)
        board.markTodoist([.close("1")])
        board.todoistClosed("1", at: t0.addingTimeInterval(5))
        board.move(id, to: .queued)
        board.markTodoist([.reopen("1")])

        // The reopen failed; the closed task is not in the filter.
        let first = poll(&board, [], at: 10)
        XCTAssertEqual(first.retry, [.reopen("1")], "sent again")
        XCTAssertEqual(first.missing, [], "not looked up: Todoist still says closed")
        board.settleTodoist(["1": .finished], askedAt: t0.addingTimeInterval(10))
        XCTAssertEqual(board.items[0].lane, .queued, "the user's move stays")
        XCTAssertEqual(poll(&board, [], at: 20, busy: TodoistBusy(reopening: ["1"])).retry, [], "not while on its way")

        board.todoistReopened("1", at: t0.addingTimeInterval(30))
        XCTAssertFalse(board.items[0].todoistReopenPending)
        board.settleTodoist(["1": .finished], askedAt: t0.addingTimeInterval(25))
        XCTAssertEqual(board.items[0].lane, .queued, "a lookup sent before the reopen arrived is stale")
        board.settleTodoist(["1": .finished], askedAt: t0.addingTimeInterval(40))
        XCTAssertEqual(board.items[0].lane, .done, "one sent after it: closed in Todoist again")
    }

    func testAReopenSeenInTheFilterIsConfirmed() {
        var board = TodoBoard()
        poll(&board, [task("1", "A")])
        board.markTodoist([.reopen("1")])
        XCTAssertEqual(poll(&board, [task("1", "A")], at: 10).retry, [])
        XCTAssertFalse(board.items[0].todoistReopenPending)
    }

    func testAFailedRenameIsSentAgainAndTheOldNameDoesNotWin() {
        var board = TodoBoard()
        poll(&board, [task("1", "Old")])
        let id = board.items[0].id
        board.update(id) { $0.text = "New" }
        board.markTodoist([.rename("1", content: "New")])

        XCTAssertEqual(poll(&board, [task("1", "Old")], at: 10, busy: TodoistBusy(renaming: ["1"])).retry, [])
        XCTAssertEqual(board.items[0].text, "New", "the old name in flight's answer does not win")
        XCTAssertEqual(poll(&board, [task("1", "Old")], at: 20).retry, [.rename("1", content: "New")], "it failed: again")
        XCTAssertEqual(board.items[0].text, "New")

        board.todoistRenamed("1", to: "New", at: t0.addingTimeInterval(30))
        XCTAssertFalse(board.items[0].todoistRenamePending)
        poll(&board, [task("1", "Old")], at: 25)
        XCTAssertEqual(board.items[0].text, "New", "fetched before Todoist confirmed the rename: stale")
        poll(&board, [task("1", "Newer")], at: 40)
        XCTAssertEqual(board.items[0].text, "Newer", "renamed in Todoist afterwards: the card follows")
    }

    func testARenameConfirmedForAnOlderNameKeepsWaiting() {
        var board = TodoBoard()
        poll(&board, [task("1", "A")])
        let id = board.items[0].id
        board.update(id) { $0.text = "B" }
        board.markTodoist([.rename("1", content: "B")])
        board.update(id) { $0.text = "C" }
        board.markTodoist([.rename("1", content: "C")])
        board.todoistRenamed("1", to: "B", at: t0)
        XCTAssertTrue(board.items[0].todoistRenamePending)
        XCTAssertEqual(poll(&board, [task("1", "B")], at: 10).retry, [.rename("1", content: "C")])
        XCTAssertEqual(board.items[0].text, "C")
    }

    func testAFailedCreateIsSentAgainUntilTheTaskIsKnown() {
        var board = TodoBoard()
        let typed = board.add("Typed")!
        board.markTodoist([.create(card: typed.id, content: "Typed")])
        XCTAssertTrue(board.items[0].todoistCreatePending)
        XCTAssertEqual(poll(&board, []).retry, [.create(card: typed.id, content: "Typed")])
        XCTAssertEqual(poll(&board, [], at: 10, busy: TodoistBusy(creating: [typed.id])).retry, [])

        // Moved to done before any create arrived; then the filter shows a task of its title.
        board.move(typed.id, to: .done)
        XCTAssertEqual(poll(&board, [task("4", "Typed")], at: 20).retry, [.close("4")], "linked, and closed")
        XCTAssertEqual(board.items.count, 1)
        XCTAssertEqual(board.items[0].todoistID, "4")
        XCTAssertFalse(board.items[0].todoistCreatePending)
    }

    func testACreateAnsweredForACardLinkedMeanwhileSkipsTheNewTask() {
        var board = TodoBoard()
        let typed = board.add("Same")!
        board.markTodoist([.create(card: typed.id, content: "Same")])
        poll(&board, [task("8", "Same")], busy: TodoistBusy(creating: [typed.id]))
        XCTAssertFalse(board.todoistCreated(card: typed.id, task: task("9", "Same")))
        XCTAssertEqual(board.items[0].todoistID, "8")
        XCTAssertTrue(board.todoistSkipped.contains("9"))
    }

    func testARejectedPushStopsWaiting() {
        XCTAssertEqual(TodoistSync.outcome(status: 200), .done)
        XCTAssertEqual(TodoistSync.outcome(status: 204), .done)
        XCTAssertEqual(TodoistSync.outcome(status: 400), .rejected)
        XCTAssertEqual(TodoistSync.outcome(status: 404), .rejected)
        XCTAssertEqual(TodoistSync.outcome(status: 401), .failed, "the token may still be fixed")
        XCTAssertEqual(TodoistSync.outcome(status: 429), .failed)
        XCTAssertEqual(TodoistSync.outcome(status: 500), .failed)
        XCTAssertEqual(TodoistSync.outcome(status: nil), .failed)

        var board = TodoBoard()
        let typed = board.add("Typed")!
        board.markTodoist([.create(card: typed.id, content: "Typed")])
        board.todoistRejected(.create(card: typed.id, content: "Typed"))
        XCTAssertEqual(poll(&board, []).retry, [])

        // The task was deleted in Todoist: the reopen is turned down, and the lookup decides.
        poll(&board, [task("1", "Gone")])
        board.markTodoist([.reopen("1"), .rename("1", content: "Gone!")])
        board.todoistRejected(.reopen("1"))
        board.todoistRejected(.rename("1", content: "Gone!"))
        let answer = poll(&board, [], at: 10)
        XCTAssertEqual(answer.retry, [])
        XCTAssertEqual(answer.missing, ["1"])
    }

    func testANewTokenForgetsEveryPendingPush() {
        var board = TodoBoard()
        let typed = board.add("Typed")!
        poll(&board, [task("1", "A")])
        board.markTodoist([.create(card: typed.id, content: "Typed"), .reopen("1"), .rename("1", content: "A")])
        board.forgetTodoist()
        XCTAssertTrue(board.items.allSatisfy {
            !$0.todoistCreatePending && !$0.todoistReopenPending && !$0.todoistRenamePending
        })
        XCTAssertEqual(poll(&board, []).retry, [])
    }
}
