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

enum TodoistPushOutcome: Equatable {
    case done
    /// Turned down for good: the task is gone, or Todoist will never take the request. Sending it
    /// again changes nothing, so the card stops waiting for it.
    case rejected
    /// Offline, a timeout, a server error, too many requests, a token that may still be fixed:
    /// the push stays pending and the next poll sends it again.
    case failed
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

    /// What the answer to a push means; `nil` is no answer at all.
    static func outcome(status: Int?) -> TodoistPushOutcome {
        guard let status else { return .failed }
        if (200..<300).contains(status) { return .done }
        if (400..<500).contains(status), ![401, 403, 408, 429].contains(status) { return .rejected }
        return .failed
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
        // A card removed before Todoist confirmed its close: the close still has to arrive.
        let after = Set(new.items.map(\.id))
        for card in old.items where !after.contains(card.id) && card.todoistClosePending {
            if let id = card.todoistID { pushes.append(.close(id)) }
        }
        return pushes
    }

    /// A task is asked about again an hour after Todoist said it is open outside the filter.
    static let lookupInterval: TimeInterval = 3600
}

/// What Todoist says about one task that left the filter.
enum TodoistTaskState: Equatable {
    /// Completed, or gone (404): the card is done.
    case finished
    /// Still open, only no longer in the filter: the card stops mirroring it.
    case open

    /// `nil`: no answer to go by (offline, a server error), so nothing changes.
    static func of(status: Int, data: Data) -> TodoistTaskState? {
        if status == 404 { return .finished }
        guard status == 200, let task = TodoistSync.parseTask(data) else { return nil }
        return task.checked ? .finished : .open
    }
}

/// The requests still on their way, which a poll must not answer for: a push in flight is not
/// sent again, a card whose create is in flight is matched by its title even in `done`, and a
/// lookup does not undo a reopen in flight.
struct TodoistBusy: Equatable {
    var closing: Set<String> = []
    var creating: Set<UUID> = []
    var reopening: Set<String> = []
    var renaming: Set<String> = []

    mutating func begin(_ push: TodoistPush) {
        switch push {
        case .close(let id): closing.insert(id)
        case .create(let card, _): creating.insert(card)
        case .reopen(let id): reopening.insert(id)
        case .rename(let id, _): renaming.insert(id)
        }
    }

    mutating func end(_ push: TodoistPush) {
        switch push {
        case .close(let id): closing.remove(id)
        case .create(let card, _): creating.remove(card)
        case .reopen(let id): reopening.remove(id)
        case .rename(let id, _): renaming.remove(id)
        }
    }
}

extension TodoBoard {
    /// Todoist's answer for the filter, fetched at `fetchedAt`, into the board. New tasks queue
    /// up, renamed ones are renamed, a task open again under a done card takes the card out of
    /// `done`. Returns the pushes to send again (they failed: a close, a reopen, a rename, a
    /// create) and the open cards whose task is outside the filter and due for a lookup
    /// (`TodoistTaskState`).
    mutating func mergeTodoist(_ tasks: [TodoistTask], fetchedAt: Date, busy: TodoistBusy = TodoistBusy(),
                               now: Date = Date()) -> (retry: [TodoistPush], missing: [String]) {
        let seen = Set(tasks.map(\.id))
        // A deleted card's task stays away while it is in the filter; once it leaves, it is forgotten.
        todoistSkipped.formIntersection(seen)
        let synced = Dictionary(items.compactMap { item in item.todoistID.map { ($0, item) } },
                                uniquingKeysWith: { a, _ in a })
        var retry: [TodoistPush] = []
        for task in tasks where !todoistSkipped.contains(task.id) {
            guard let text = Self.cleaned(task.content) else { continue }
            // A card typed here whose create is in flight or failed, or one from before the sync.
            // A done card only in the first case: an old title that matches says nothing about a
            // task made since.
            if synced[task.id] == nil, let local = items.firstIndex(where: {
                $0.todoistID == nil && $0.text == text
                    && ($0.lane != .done || $0.todoistCreatePending || busy.creating.contains($0.id))
            }) {
                items[local].todoistID = task.id
                items[local].todoistCreatePending = false
                items[local].link = items[local].link ?? task.url
                if items[local].lane == .done {
                    items[local].todoistClosePending = true
                    // A create in flight closes the task when its answer comes (`todoistCreated`).
                    if !busy.creating.contains(items[local].id) { retry.append(.close(task.id)) }
                }
                continue
            }
            guard let card = synced[task.id] else {
                var item = TodoItem(text: text, createdAt: now)
                item.todoistID = task.id
                item.link = task.url
                if !task.description.isEmpty { item.note = task.description }
                items.append(item)
                continue
            }
            if card.lane == .done {
                if card.todoistClosePending {
                    if !busy.closing.contains(task.id), !busy.creating.contains(card.id) {
                        retry.append(.close(task.id))
                    }
                    continue
                }
                // Fetched before Todoist confirmed the close: stale.
                if let closed = card.todoistClosedAt, fetchedAt < closed { continue }
                // Reopened in Todoist, or a recurring task's next date: the card follows it.
                move(card.id, to: .queued, now: now)
                update(card.id) { $0.todoistClosedAt = nil }
            } else if card.todoistReopenPending {
                // Open in the filter: the reopen arrived.
                update(card.id) { $0.todoistReopenPending = false }
            }
            if card.text == text {
                if card.todoistRenamePending { update(card.id) { $0.todoistRenamePending = false } }
            } else if card.todoistRenamePending {
                // The new name is on its way, or goes again below: the old one does not win.
            } else if let renamed = card.todoistRenamedAt, fetchedAt < renamed {
                // Fetched before Todoist confirmed the rename: stale.
            } else {
                update(card.id) { $0.text = text }
            }
        }
        // What failed before goes again, unless it is still on its way.
        for item in items {
            if item.todoistCreatePending, item.todoistID == nil, !busy.creating.contains(item.id) {
                retry.append(.create(card: item.id, content: item.text))
            }
            guard let id = item.todoistID else { continue }
            if item.lane != .done, item.todoistReopenPending, !busy.reopening.contains(id) {
                retry.append(.reopen(id))
            }
            if item.todoistRenamePending, !busy.renaming.contains(id) {
                retry.append(.rename(id, content: item.text))
            }
        }
        // A card whose reopen is pending is not looked up: Todoist still says the task is closed.
        let missing = items.filter { item in
            guard item.lane != .done, !item.todoistReopenPending, let id = item.todoistID,
                  !seen.contains(id), !busy.reopening.contains(id) else { return false }
            return item.todoistLookedUpAt.map { now.timeIntervalSince($0) >= TodoistSync.lookupInterval } ?? true
        }.compactMap(\.todoistID)
        return (retry, missing)
    }

    /// The answers about tasks outside the filter, asked from `askedAt` on: a finished task's
    /// card moves to `done`; an open one keeps its link (a card typed here makes a task the filter
    /// may never hold) and is asked about again in an hour. No answer changes nothing, and a
    /// reopen of the board's (pending, in flight, or confirmed after the question) outranks a
    /// "finished".
    mutating func settleTodoist(_ states: [String: TodoistTaskState], askedAt: Date,
                                busy: TodoistBusy = TodoistBusy(), now: Date = Date()) {
        for item in items where item.lane != .done {
            guard let id = item.todoistID, let state = states[id] else { continue }
            switch state {
            case .finished:
                let reopened = item.todoistReopenPending || busy.reopening.contains(id)
                    || item.todoistReopenedAt.map { $0 > askedAt } == true
                if !reopened { move(item.id, to: .done, now: now) }
            case .open: update(item.id) { $0.todoistLookedUpAt = now }
            }
        }
    }

    /// A push about to go to Todoist: what the card has to remember of it until Todoist
    /// confirms it.
    mutating func markTodoist(_ pushes: [TodoistPush]) {
        for push in pushes {
            switch push {
            case .create(let card, _):
                if let index = items.firstIndex(where: { $0.id == card }) { items[index].todoistCreatePending = true }
            case .close(let task):
                changeTodoist(task) {
                    $0.todoistClosePending = true
                    $0.todoistClosedAt = nil
                    $0.todoistReopenPending = false
                    $0.todoistReopenedAt = nil
                }
            case .reopen(let task):
                changeTodoist(task) {
                    $0.todoistClosePending = false
                    $0.todoistClosedAt = nil
                    $0.todoistReopenPending = true
                    $0.todoistReopenedAt = nil
                }
            case .rename(let task, _):
                changeTodoist(task) {
                    $0.todoistRenamePending = true
                    $0.todoistRenamedAt = nil
                }
            }
        }
    }

    /// Todoist confirmed the board's close of `task`.
    mutating func todoistClosed(_ task: String, at time: Date) {
        for index in items.indices where items[index].todoistID == task && items[index].todoistClosePending {
            items[index].todoistClosePending = false
            items[index].todoistClosedAt = time
        }
    }

    /// Todoist confirmed the board's reopen of `task`.
    mutating func todoistReopened(_ task: String, at time: Date) {
        for index in items.indices where items[index].todoistID == task && items[index].todoistReopenPending {
            items[index].todoistReopenPending = false
            items[index].todoistReopenedAt = time
        }
    }

    /// Todoist confirmed the rename of `task` to `content`. A card renamed again meanwhile keeps
    /// waiting for its newer name.
    mutating func todoistRenamed(_ task: String, to content: String, at time: Date) {
        for index in items.indices where items[index].todoistID == task && items[index].todoistRenamePending
            && items[index].text == content {
            items[index].todoistRenamePending = false
            items[index].todoistRenamedAt = time
        }
    }

    /// Todoist turned `push` down for good (`TodoistPushOutcome.rejected`): the card stops
    /// waiting for it, and the next answers about the task decide.
    mutating func todoistRejected(_ push: TodoistPush) {
        switch push {
        case .create(let card, _):
            if let index = items.firstIndex(where: { $0.id == card }) { items[index].todoistCreatePending = false }
        case .close(let task): changeTodoist(task) { $0.todoistClosePending = false }
        case .reopen(let task): changeTodoist(task) { $0.todoistReopenPending = false }
        case .rename(let task, _): changeTodoist(task) { $0.todoistRenamePending = false }
        }
    }

    /// Todoist made the task for a card typed here. Whether its close is due now (the card went
    /// to `done` meanwhile). A card deleted meanwhile, or one a poll already linked to another
    /// task of the same title, leaves the new task skipped instead.
    mutating func todoistCreated(card: UUID, task: TodoistTask) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == card }),
              items[index].todoistID == nil || items[index].todoistID == task.id else {
            todoistSkipped.insert(task.id)
            return false
        }
        items[index].todoistID = task.id
        items[index].todoistCreatePending = false
        items[index].link = items[index].link ?? task.url
        let closes = items[index].lane == .done
        if closes { items[index].todoistClosePending = true }
        return closes
    }

    /// Another token may be another account: no card keeps a task of the old one, nor waits
    /// for a push to it.
    mutating func forgetTodoist() {
        for index in items.indices {
            items[index].todoistID = nil
            items[index].todoistClosePending = false
            items[index].todoistClosedAt = nil
            items[index].todoistLookedUpAt = nil
            items[index].todoistCreatePending = false
            items[index].todoistReopenPending = false
            items[index].todoistReopenedAt = nil
            items[index].todoistRenamePending = false
            items[index].todoistRenamedAt = nil
        }
        todoistSkipped = []
    }

    private mutating func changeTodoist(_ task: String, _ change: (inout TodoItem) -> Void) {
        for index in items.indices where items[index].todoistID == task { change(&items[index]) }
    }
}
