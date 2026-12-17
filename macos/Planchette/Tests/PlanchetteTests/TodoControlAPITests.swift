import XCTest
@testable import Planchette

final class TodoControlAPITests: XCTestCase {
    private func request(_ payload: [String: Any]) -> ControlAPI.Request {
        guard case .success(let request) = ControlAPI.parse(payload) else { fatalError("unparsed") }
        return request
    }

    func testAddUpdateAndValidation() throws {
        var board = TodoBoard()
        let added = try ControlAPI.applyTodo(
            request(["planchette_request": "todo.add", "text": "Ship", "lane": "running", "link": "example.com/x"]),
            to: &board, projects: []).get()
        XCTAssertEqual(added.lane, .running)
        XCTAssertEqual(added.link, "https://example.com/x")

        let moved = try ControlAPI.applyTodo(
            request(["planchette_request": "todo.update", "id": added.id.uuidString, "lane": "done", "link": ""]),
            to: &board, projects: []).get()
        XCTAssertEqual(moved.lane, .done)
        XCTAssertNil(moved.link)
        XCTAssertNotNil(moved.doneAt)

        let before = board
        for bad: [String: Any] in [
            ["planchette_request": "todo.add"],
            ["planchette_request": "todo.add", "text": "x", "lane": "later"],
            ["planchette_request": "todo.add", "text": "x", "project_id": UUID().uuidString],
            ["planchette_request": "todo.update", "id": UUID().uuidString, "text": "x"],
        ] {
            if case .success = ControlAPI.applyTodo(request(bad), to: &board, projects: []) { XCTFail("\(bad)") }
        }
        XCTAssertEqual(board, before)
    }
}
