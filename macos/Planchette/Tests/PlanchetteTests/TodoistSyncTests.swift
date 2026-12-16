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

    func testDoneCardWithOpenTaskIsClosedAgain() {
        var board = TodoBoard()
        board.add("A")
        board.update(board.items[0].id) { $0.todoistID = "1" }
        board.move(board.items[0].id, to: .done)
        XCTAssertEqual(board.mergeTodoist([task("1", "A")]).retry, [.close("1")])
    }

    func testFinishMovesToDone() {
        var board = TodoBoard()
        board.add("A")
        board.update(board.items[0].id) { $0.todoistID = "1" }
        board.finishTodoist(ids: ["1"])
        XCTAssertEqual(board.items[0].lane, .done)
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
