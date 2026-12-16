import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Two-way sync of the to-do board with Todoist (API v1, personal token in the Keychain). The
/// tasks of one Todoist filter become cards; a card moved to done closes its task, moved out
/// reopens it, a new card becomes a task, a renamed card renames it. Lanes stay Planchette's own.
/// Pure and unit-tested; the poll and the requests' sending are in `Todoist.swift`.

struct TodoistTask: Equatable {
    var id: String
    var content: String
    var description: String
    /// Completed or deleted.
    var checked = false

    var url: String { "https://app.todoist.com/app/task/\(id)" }
}

/// What a local change of the board asks of Todoist.
enum TodoistPush: Equatable {
    case create(card: UUID, content: String)
    case close(String)
    case reopen(String)
    case rename(String, content: String)
}

enum TodoistError: Error, Equatable {
    /// 401/403: the token is wrong or revoked.
    case unauthorized
    /// Offline, a timeout, a filter Todoist did not take, an answer we cannot read.
    case failed
}

enum TodoistSync {
    static let pollInterval: TimeInterval = 120
    static let keychainService = "app.planchette.todoist"
    static let keychainAccount = "token"
    static let base = URL(string: "https://api.todoist.com/api/v1/")!

    private static func request(_ path: String, token: String, method: String = "GET",
                                query: [URLQueryItem] = [], body: [String: String]? = nil) -> URLRequest {
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    static func filterRequest(token: String, filter: String, cursor: String?) -> URLRequest {
        var query = [URLQueryItem(name: "query", value: filter), URLQueryItem(name: "limit", value: "200")]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return request("tasks/filter", token: token, query: query)
    }

    static func taskRequest(token: String, id: String) -> URLRequest {
        request("tasks/\(id)", token: token)
    }

    static func request(for push: TodoistPush, token: String) -> URLRequest {
        switch push {
        case .create(_, let content): request("tasks", token: token, method: "POST", body: ["content": content])
        case .close(let id): request("tasks/\(id)/close", token: token, method: "POST")
        case .reopen(let id): request("tasks/\(id)/reopen", token: token, method: "POST")
        case .rename(let id, let content): request("tasks/\(id)", token: token, method: "POST", body: ["content": content])
        }
    }

    static func error(status: Int) -> TodoistError {
        status == 401 || status == 403 ? .unauthorized : .failed
    }

    static func parseTask(_ object: Any) -> TodoistTask? {
        guard let dict = object as? [String: Any], let id = dict["id"] as? String,
              let content = dict["content"] as? String else { return nil }
        return TodoistTask(id: id, content: content, description: dict["description"] as? String ?? "",
                           checked: dict["checked"] as? Bool == true || dict["is_deleted"] as? Bool == true)
    }

    static func parseTask(_ data: Data) -> TodoistTask? {
        (try? JSONSerialization.jsonObject(with: data)).flatMap(parseTask)
    }

    /// One page of `tasks/filter`: its tasks and the cursor of the next page.
    static func parsePage(_ data: Data) -> (tasks: [TodoistTask], next: String?)? {
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let results = (dict["results"] ?? dict["items"]) as? [Any] else { return nil }
        return (results.compactMap(parseTask), dict["next_cursor"] as? String)
    }

    /// What Todoist has to do for the board to go from `old` to `new` by the user's hand.
    static func pushes(from old: TodoBoard, to new: TodoBoard) -> [TodoistPush] {
        let before = Dictionary(old.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var pushes: [TodoistPush] = []
        for card in new.items {
            guard let was = before[card.id] else {
                if card.todoistID == nil { pushes.append(.create(card: card.id, content: card.text)) }
                continue
            }
            guard let id = card.todoistID else { continue }
            if was.lane != .done, card.lane == .done { pushes.append(.close(id)) }
            if was.lane == .done, card.lane != .done { pushes.append(.reopen(id)) }
            if was.text != card.text { pushes.append(.rename(id, content: card.text)) }
        }
        return pushes
    }
}

extension TodoBoard {
    /// Todoist's answer for the filter into the board. New tasks queue up, renamed ones are
    /// renamed. Returns what Todoist still has to hear — done cards whose task is open (a close
    /// that did not get through: the board's done wins) — and the open cards whose task left the
    /// filter, for the caller to look up (`finishTodoist`).
    mutating func mergeTodoist(_ tasks: [TodoistTask]) -> (retry: [TodoistPush], missing: [String]) {
        let synced = Dictionary(items.compactMap { item in item.todoistID.map { ($0, item) } },
                                uniquingKeysWith: { a, _ in a })
        var retry: [TodoistPush] = []
        for task in tasks {
            guard let text = Self.cleaned(task.content) else { continue }
            // A card typed here whose create is still in flight, or one from before the sync.
            if synced[task.id] == nil,
               let local = items.firstIndex(where: { $0.todoistID == nil && $0.text == text }) {
                items[local].todoistID = task.id
                items[local].link = items[local].link ?? task.url
                continue
            }
            guard let card = synced[task.id] else {
                var item = TodoItem(text: text)
                item.todoistID = task.id
                item.link = task.url
                if !task.description.isEmpty { item.note = task.description }
                items.append(item)
                continue
            }
            if card.lane == .done { retry.append(.close(task.id)); continue }
            if card.text != text { update(card.id) { $0.text = text } }
        }
        let seen = Set(tasks.map(\.id))
        let missing = items.filter { $0.lane != .done }.compactMap(\.todoistID).filter { !seen.contains($0) }
        return (retry, missing)
    }

    /// Cards whose task was completed or deleted in Todoist move to done.
    mutating func finishTodoist(ids: Set<String>, now: Date = Date()) {
        for item in items where item.lane != .done {
            if let id = item.todoistID, ids.contains(id) { move(item.id, to: .done, now: now) }
        }
    }
}
