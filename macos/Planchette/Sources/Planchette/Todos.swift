import Foundation

/// The to-do board: the user's own list of what is to be done, laned the way a terminal's state
/// is — queued, running, waiting, done — so a card reads like a terminal at a glance. Global, not
/// per project; a card may point at a project or one terminal of it. Persisted as
/// `PersistedState.todos`. Pure, unit-tested; the page is `Views/TodoBoardView.swift`.

/// Where a card stands. The colours and sprites are the terminal states' own (`state`).
enum TodoLane: String, Codable, CaseIterable {
    case queued    // to do, nobody on it yet
    case running   // being worked on — by you or an agent
    case waiting   // stuck on someone else
    case done

    /// The terminal state whose sprite and colour the lane wears.
    var state: AttentionState {
        switch self {
        case .queued: .free
        case .running: .running
        case .waiting: .waiting
        case .done: .ready
        }
    }

    /// The moves a card offers as buttons, besides drag and drop. Queued is never a button
    /// target: a done card goes back with its undo, anything else is dragged.
    var forward: [TodoLane] {
        switch self {
        case .queued: [.running, .done]
        case .running: [.waiting, .done]
        case .waiting: [.running, .done]
        case .done: []
        }
    }
}

/// When a card moves to `done` on its own (Settings → General → Panels). Off by default.
enum TodoAutoDone: String, Codable, CaseIterable {
    case never
    /// The PR of the card's terminal, or the PR its link names, was merged.
    case prMerged
    /// The card's terminal was closed.
    case terminalClosed
}

struct TodoItem: Identifiable, Codable, Equatable {
    let id: UUID
    var text: String
    var lane: TodoLane = .queued
    var note: String?
    /// An http(s) link — a ticket, a page, a thread — shown as a chip.
    var link: String?
    /// The project the card is about, and optionally the one terminal of it.
    var groupID: UUID?
    var sessionID: UUID?
    var createdAt: Date
    /// When the card last entered `done`; cleared when it leaves.
    var doneAt: Date?
    /// The merged PR (its URL) that moved the card to `done`. Once per PR: a card you take
    /// back out of `done` stays out while that PR is all there is.
    var autoDoneFor: String?
    /// The PR of the card's terminal that was open while the card pointed at it — the only one
    /// of the terminal's PRs whose merge may finish the card (`finishMerged`).
    var watchedPR: String?
    /// The Todoist task the card mirrors (`TodoistSync`).
    var todoistID: String?
    /// The card went to `done` here and Todoist has not confirmed the close yet: a close that
    /// failed is sent again (`mergeTodoist`).
    var todoistClosePending = false
    /// When Todoist confirmed the board's close. An open task under the done card in an answer
    /// fetched after it was reopened in Todoist (or is a recurring task's next date); one fetched
    /// before it is stale.
    var todoistClosedAt: Date?
    /// When Todoist last said the task is open but outside the filter: asked again after an hour.
    var todoistLookedUpAt: Date?
    /// A card typed here whose task Todoist has not made yet: a create that failed is sent again.
    var todoistCreatePending = false
    /// The card left `done` here and Todoist has not confirmed the reopen yet: a reopen that
    /// failed is sent again, and no answer that the task is closed puts the card back in `done`.
    var todoistReopenPending = false
    /// When Todoist confirmed the board's reopen: a lookup sent before it is stale.
    var todoistReopenedAt: Date?
    /// The card was renamed here and Todoist has not confirmed it yet: the old name in an answer
    /// does not overwrite the new one, and a rename that failed is sent again.
    var todoistRenamePending = false
    /// When Todoist confirmed the board's rename: the old name in an answer fetched before it is stale.
    var todoistRenamedAt: Date?

    init(id: UUID = UUID(), text: String, lane: TodoLane = .queued, createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.lane = lane
        self.createdAt = createdAt
    }

    // A card a newer build wrote must not cost the board.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        lane = (try? c.decodeIfPresent(TodoLane.self, forKey: .lane)) ?? .queued
        note = try c.decodeIfPresent(String.self, forKey: .note)
        link = try c.decodeIfPresent(String.self, forKey: .link)
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        sessionID = try c.decodeIfPresent(UUID.self, forKey: .sessionID)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        doneAt = try c.decodeIfPresent(Date.self, forKey: .doneAt)
        autoDoneFor = try? c.decodeIfPresent(String.self, forKey: .autoDoneFor)
        watchedPR = try? c.decodeIfPresent(String.self, forKey: .watchedPR)
        todoistID = try? c.decodeIfPresent(String.self, forKey: .todoistID)
        todoistClosePending = (try? c.decodeIfPresent(Bool.self, forKey: .todoistClosePending)) ?? false
        todoistClosedAt = try? c.decodeIfPresent(Date.self, forKey: .todoistClosedAt)
        todoistLookedUpAt = try? c.decodeIfPresent(Date.self, forKey: .todoistLookedUpAt)
        todoistCreatePending = (try? c.decodeIfPresent(Bool.self, forKey: .todoistCreatePending)) ?? false
        todoistReopenPending = (try? c.decodeIfPresent(Bool.self, forKey: .todoistReopenPending)) ?? false
        todoistReopenedAt = try? c.decodeIfPresent(Date.self, forKey: .todoistReopenedAt)
        todoistRenamePending = (try? c.decodeIfPresent(Bool.self, forKey: .todoistRenamePending)) ?? false
        todoistRenamedAt = try? c.decodeIfPresent(Date.self, forKey: .todoistRenamedAt)
    }
}

/// Every card, in one list: a lane's order is the order its cards have in `items`.
struct TodoBoard: Codable, Equatable {
    var items: [TodoItem] = []
    /// The Todoist tasks of cards deleted here: the sync does not bring them back while they stay
    /// in the filter, and forgets them once they leave it (`mergeTodoist`).
    var todoistSkipped: Set<String> = []

    init(items: [TodoItem] = []) {
        self.items = items
    }

    func items(in lane: TodoLane) -> [TodoItem] {
        items.filter { $0.lane == lane }
    }

    /// The text as a card's title: one line, trimmed. Nothing left means no card.
    static func cleaned(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : line
    }

    /// A new card at the end of the queue.
    @discardableResult
    mutating func add(_ text: String, groupID: UUID? = nil, now: Date = Date()) -> TodoItem? {
        guard let text = Self.cleaned(text) else { return nil }
        var item = TodoItem(text: text, createdAt: now)
        item.groupID = groupID
        items.append(item)
        return item
    }

    /// Put a card into `lane`, before `before` (a card of that lane) or at the lane's end.
    /// Entering `done` stamps the time, leaving it clears it; a move within a lane only reorders.
    mutating func move(_ id: UUID, to lane: TodoLane, before: UUID? = nil, now: Date = Date()) {
        guard before != id, let from = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: from)
        if item.lane != lane {
            item.doneAt = lane == .done ? now : nil
            item.lane = lane
        }
        if let before, let target = items.firstIndex(where: { $0.id == before && $0.lane == lane }) {
            items.insert(item, at: target)
        } else if let last = items.lastIndex(where: { $0.lane == lane }) {
            items.insert(item, at: last + 1)
        } else {
            items.append(item)
        }
    }

    mutating func update(_ id: UUID, _ change: (inout TodoItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[idx])
    }

    mutating func remove(_ id: UUID) {
        if let task = items.first(where: { $0.id == id })?.todoistID { todoistSkipped.insert(task) }
        items.removeAll { $0.id == id }
    }

    mutating func clearDone() {
        // A close Todoist has not confirmed is sent again (`TodoistSync.pushes`); until then the
        // open task must not come back as a new card.
        for item in items where item.lane == .done && item.todoistClosePending {
            if let task = item.todoistID { todoistSkipped.insert(task) }
        }
        items.removeAll { $0.lane == .done }
    }

    /// `TodoAutoDone.prMerged`: every open card whose PR was merged moves to `done`, among the
    /// PRs Planchette knows — the PRs of the open terminals' branches (`prs`, by terminal).
    ///
    /// A card's PR is the one its link names, when it links a PR. Otherwise it is its terminal's
    /// PR, but only one that was seen open (or draft) while the card pointed at that terminal
    /// (`watchedPR`): a terminal switched to an old branch whose PR was merged long ago, or a
    /// follow-up card written after the merge, must not jump to done. Each PR moves a card once
    /// (`autoDoneFor`).
    mutating func finishMerged(prs: [UUID: PullRequest], now: Date = Date()) {
        let mergedURLs = Set(prs.values.filter { $0.status == .merged }
            .map { Self.normalizedPRLink($0.url.absoluteString) })
        for item in items where item.lane != .done {
            let linkedPR = item.link.map(Self.normalizedPRLink).flatMap { $0.contains("/pull/") ? $0 : nil }
            let terminalPR = item.sessionID.flatMap { prs[$0] }
            if linkedPR == nil, let pr = terminalPR, pr.status == .open || pr.status == .draft {
                let url = Self.normalizedPRLink(pr.url.absoluteString)
                if item.watchedPR != url { update(item.id) { $0.watchedPR = url } }
                continue
            }
            let url: String?
            if let linkedPR {
                url = mergedURLs.contains(linkedPR) ? linkedPR : nil
            } else if let pr = terminalPR, pr.status == .merged {
                let merged = Self.normalizedPRLink(pr.url.absoluteString)
                url = merged == item.watchedPR ? merged : nil
            } else {
                url = nil
            }
            guard let url, item.autoDoneFor != url else { continue }
            move(item.id, to: .done, now: now)
            update(item.id) { $0.autoDoneFor = url }
        }
    }

    /// `TodoAutoDone.terminalClosed`: the open cards of a terminal that was closed move to `done`.
    mutating func finishCards(ofClosedTerminal id: UUID, now: Date = Date()) {
        for item in items where item.sessionID == id && item.lane != .done {
            move(item.id, to: .done, now: now)
        }
    }

    /// A PR link as one spelling: no trailing slash, no `/files` or `/commits` tab, no query.
    static func normalizedPRLink(_ link: String) -> String {
        var text = link.trimmingCharacters(in: .whitespaces)
        if let cut = text.firstIndex(where: { $0 == "?" || $0 == "#" }) { text = String(text[..<cut]) }
        while text.hasSuffix("/") { text.removeLast() }
        if let range = text.range(of: #"/pull/\d+"#, options: .regularExpression) {
            text = String(text[..<range.upperBound])
        }
        return text.lowercased()
    }

    /// Links to projects and terminals that are gone are dropped; a card whose terminal closed
    /// keeps its project.
    mutating func forget(groupsExcept groups: Set<UUID>, sessionsExcept sessions: Set<UUID>) {
        for idx in items.indices {
            if let id = items[idx].sessionID, !sessions.contains(id) { items[idx].sessionID = nil }
            if let id = items[idx].groupID, !groups.contains(id) {
                items[idx].groupID = nil
                items[idx].sessionID = nil
            }
        }
    }

    // A card that does not decode is lost alone, not with the board.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent([Lossy].self, forKey: .items) ?? []
        items = raw.compactMap(\.item)
        todoistSkipped = (try? c.decodeIfPresent(Set<String>.self, forKey: .todoistSkipped)) ?? []
    }

    private struct Lossy: Decodable {
        let item: TodoItem?
        init(from decoder: Decoder) throws {
            item = try? TodoItem(from: decoder)
        }
    }
}

/// What a card's link chip says: the service, read off the host, or the host itself.
enum TodoLink {
    /// The text as a link, or nil when it is not an http(s) URL. A bare host gets `https://`.
    static func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, host.contains(".")
        else { return nil }
        return candidate
    }

    static func label(_ link: String) -> String {
        guard let url = URL(string: link), let host = url.host?.lowercased() else { return link }
        let path = url.path
        if host.hasSuffix("atlassian.net") || host.contains("jira") {
            if path.contains("/wiki") || host.contains("confluence") { return "Confluence" }
            // A ticket's key reads better than the service: PROJ-123.
            if let key = path.split(separator: "/").last(where: { $0.range(of: #"^[A-Z][A-Z0-9]+-\d+$"#, options: .regularExpression) != nil }) {
                return String(key)
            }
            return "Jira"
        }
        if host.contains("confluence") { return "Confluence" }
        if host.hasSuffix("slack.com") { return "Slack" }
        if host == "github.com" {
            // owner/repo/pull/12 → repo#12
            let parts = path.split(separator: "/")
            if parts.count >= 4, parts[2] == "pull" || parts[2] == "issues" { return "\(parts[1])#\(parts[3])" }
            return "GitHub"
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// What a dragged card carries: JSON, never text — a terminal types dropped text (see `TabDragItem`).
enum TodoDrag {
    static func encoded(_ id: UUID) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["planchetteTodo": id.uuidString])) ?? Data()
    }

    static func decoded(_ data: Data) -> UUID? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object.count == 1, let text = object["planchetteTodo"] as? String else { return nil }
        return UUID(uuidString: text)
    }
}
