import XCTest
@testable import Planchette

final class TodoistSyncTests: XCTestCase {
    private func task(_ id: String, _ content: String) -> TodoistTask {
        TodoistTask(id: id, content: content, description: "")
    }

    func testMergeAddsRenamesAdoptsAndReportsMissing() {
        var board = TodoBoard()
        board.add("Local card")
        board.add("Gone card")
        board.update(board.items[1].id) { $0.todoistID = "9" }
        let (retry, missing) = board.mergeTodoist([task("1", "New task"), task("2", "Local card")])
        XCTAssertEqual(retry, [])
        XCTAssertEqual(missing, ["9"])
        XCTAssertEqual(board.items.count, 3)
        XCTAssertEqual(board.items[0].todoistID, "2")
        XCTAssertEqual(board.items[2].todoistID, "1")
        XCTAssertEqual(board.items[2].link, "https://app.todoist.com/app/task/1")

        _ = board.mergeTodoist([task("1", "Renamed"), task("2", "Local card"), task("9", "Gone card")])
        XCTAssertEqual(board.items[2].text, "Renamed")
        XCTAssertEqual(board.items.count, 3)
    }

    func testOnlyOurOwnUnconfirmedCloseIsSentAgain() {
        var board = TodoBoard()
        board.add("A")
        board.update(board.items[0].id) { $0.todoistID = "1" }
        board.move(board.items[0].id, to: .done)
        board.markTodoist([.close("1")])
        XCTAssertEqual(board.mergeTodoist([task("1", "A")]).retry, [.close("1")], "our close did not arrive yet")
        XCTAssertEqual(board.items[0].lane, .done)

        _ = board.mergeTodoist([])
        XCTAssertFalse(board.items[0].todoistClosePending, "the task left the filter: Todoist took the close")
        XCTAssertEqual(board.mergeTodoist([task("1", "A")]).retry, [], "reopened in Todoist")
        XCTAssertEqual(board.items[0].lane, .queued, "and the card follows it out of done")
        XCTAssertNil(board.items[0].doneAt)
    }

    func testANewTaskIsNeverTakenForADoneCardWithTheSameTitle() {
        var board = TodoBoard()
        board.add("Review PR")
        board.move(board.items[0].id, to: .done)
        let (retry, _) = board.mergeTodoist([task("5", "Review PR")])
        XCTAssertEqual(retry, [], "nothing is closed")
        XCTAssertNil(board.items[0].todoistID, "the old done card stays local")
        XCTAssertEqual(board.items.count, 2)
        XCTAssertEqual(board.items[1].todoistID, "5")
        XCTAssertEqual(board.items[1].lane, .queued)
    }

    func testADeletedCardStaysAwayUntilItsTaskLeavesTheFilter() {
        var board = TodoBoard()
        _ = board.mergeTodoist([task("1", "A")])
        board.remove(board.items[0].id)
        _ = board.mergeTodoist([task("1", "A")])
        XCTAssertTrue(board.items.isEmpty, "not brought back")
        _ = board.mergeTodoist([])
        XCTAssertTrue(board.todoistSkipped.isEmpty, "forgotten once it left the filter")
        _ = board.mergeTodoist([task("1", "A")])
        XCTAssertEqual(board.items.count, 1, "a task that comes back later is a card again")
    }

    func testATaskThatLeftTheFilterIsSettledOnce() {
        var board = TodoBoard()
        _ = board.mergeTodoist([task("1", "Finished"), task("2", "Moved away"), task("3", "Unknown")])
        let (_, missing) = board.mergeTodoist([])
        XCTAssertEqual(Set(missing), ["1", "2", "3"])
        board.settleTodoist(["1": .finished, "2": .open])
        func card(_ text: String) -> TodoItem? { board.items.first { $0.text == text } }
        XCTAssertEqual(card("Finished")?.lane, .done)
        XCTAssertNil(card("Moved away")?.todoistID, "still open elsewhere: no longer mirrored")
        XCTAssertEqual(card("Moved away")?.lane, .queued)
        XCTAssertEqual(board.mergeTodoist([]).missing, ["3"], "only the one without an answer is asked again")

        XCTAssertEqual(TodoistTaskState.of(status: 404, data: Data()), .finished)
        XCTAssertEqual(TodoistTaskState.of(status: 200, data: Data(#"{"id":"1","content":"x","checked":true}"#.utf8)), .finished)
        XCTAssertEqual(TodoistTaskState.of(status: 200, data: Data(#"{"id":"1","content":"x","checked":false}"#.utf8)), .open)
        XCTAssertNil(TodoistTaskState.of(status: 500, data: Data()), "no answer changes nothing")
        XCTAssertNil(TodoistTaskState.of(status: 200, data: Data("<html>".utf8)))
    }

    func testTheSyncStateSurvivesASave() throws {
        var board = TodoBoard()
        _ = board.mergeTodoist([task("1", "A"), task("2", "B")])
        board.markTodoist([.close("1")])
        board.remove(board.items[1].id)
        let copy = try JSONDecoder().decode(TodoBoard.self, from: JSONEncoder().encode(board))
        XCTAssertEqual(copy, board)
        XCTAssertTrue(copy.items[0].todoistClosePending)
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
}
