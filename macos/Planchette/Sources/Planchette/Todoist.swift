import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The Todoist sync's side effects: the poll of the filter and the pushes of local changes. The
/// rules are in `TodoistSync`.
extension AppState {
    var todoistToken: String {
        Keychain.read(service: TodoistSync.keychainService, account: TodoistSync.keychainAccount) ?? ""
    }

    /// Whether a token is saved. Read from the Keychain once, because every change of the board
    /// asks `todoistActive`; `TodoistSettings` sets it when it saves a token.
    var todoistHasToken: Bool {
        if let known = todoistTokenKnown { return known }
        let has = !todoistToken.isEmpty
        todoistTokenKnown = has
        return has
    }

    /// The board, a filter and a token: without a token there is nothing to poll and no push
    /// could arrive.
    var todoistActive: Bool {
        todosEnabled && !todoistFilter.trimmingCharacters(in: .whitespaces).isEmpty && !SupportPaths.isIsolated
            && todoistHasToken
    }

    /// Poll while the board, a filter and a token are set, stop otherwise. Called from `init` too.
    func updateTodoistPolling() {
        todoistTimer?.invalidate()
        todoistTimer = nil
        guard todoistActive else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            MainActor.assumeIsolated { self?.refreshTodoist() }
        }
        let timer = Timer(timeInterval: TodoistSync.pollInterval, repeats: true) { _ in
            Task { @MainActor [weak self] in self?.refreshTodoist() }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        todoistTimer = timer
    }

    /// Ask Todoist for the filter's tasks and merge them into the board. `nil` is success.
    @discardableResult
    func syncTodoist() async -> TodoistError? {
        guard todoistActive else { return nil }
        guard todoistFlight.begin() else { return nil }
        todoistSyncing = true
        let token = todoistToken
        let filter = todoistFilter
        let fetchedAt = Date()
        let answer = await Self.fetchTodoist(token: token, filter: filter)
        var failure: TodoistError?
        if case .success(let tasks) = answer, todoistActive, todoistFilter == filter {
            var board = todos
            let (retry, missing) = board.mergeTodoist(tasks, fetchedAt: fetchedAt, busy: todoistBusy)
            updateTodos(push: false) { $0 = board }
            for push in retry { await sendTodoist(push, token: token) }
            // The cards whose task is outside the filter, each at most once an hour.
            let askedAt = Date()
            var states: [String: TodoistTaskState] = [:]
            for id in missing {
                if let state = await Self.taskState(id, token: token) { states[id] = state }
            }
            let busy = todoistBusy
            if !states.isEmpty { updateTodos(push: false) { $0.settleTodoist(states, askedAt: askedAt, busy: busy) } }
        } else if case .failure(let error) = answer {
            failure = error
        }
        todoistSyncing = false
        if todoistFlight.end() { refreshTodoist() }
        return failure
    }

    func refreshTodoist() {
        Task { await syncTodoist() }
    }

    /// The board changed by the user's hand: tell Todoist, in order. A close already on its way
    /// is not sent twice: a recurring task would skip a date.
    func sendTodoist(_ pushes: [TodoistPush]) {
        let pushes = pushes.filter { push in
            if case .close(let id) = push { return !todoistBusy.closing.contains(id) }
            return true
        }
        guard !pushes.isEmpty else { return }
        let token = todoistToken
        Task { for push in pushes { await sendTodoist(push, token: token) } }
    }

    /// A new token may be another account: the cards let go of the old one's tasks.
    func todoistTokenChanged() {
        updateTodos(push: false) { $0.forgetTodoist() }
        updateTodoistPolling()
    }

    /// One push. Confirmed: the card stops waiting for it. Failed: it stays pending and the next
    /// poll sends it again (`mergeTodoist`). Rejected for good: the card stops waiting, and the
    /// next answers about the task decide.
    private func sendTodoist(_ push: TodoistPush, token: String) async {
        todoistBusy.begin(push)
        var answer: Data?
        var status: Int?
        if !token.isEmpty,
           let (data, response) = try? await todoistSession.data(for: TodoistSync.request(for: push, token: token)) {
            answer = data
            status = (response as? HTTPURLResponse)?.statusCode
        }
        todoistBusy.end(push)
        let now = Date()
        switch TodoistSync.outcome(status: status) {
        case .done:
            switch push {
            // An open task in a later answer is a reopen (or a recurring task's next date).
            case .close(let id): updateTodos(push: false) { $0.todoistClosed(id, at: now) }
            case .reopen(let id): updateTodos(push: false) { $0.todoistReopened(id, at: now) }
            case .rename(let id, let content): updateTodos(push: false) { $0.todoistRenamed(id, to: content, at: now) }
            case .create(let card, _):
                // A new card learns its task, so the next poll does not add it a second time.
                guard let data = answer, let task = TodoistSync.parseTask(data) else {
                    // The task exists, only its id is unknown: sent again it would be there twice.
                    // A poll links it by its title if the filter holds it.
                    updateTodos(push: false) { $0.todoistRejected(push) }
                    Log.error("todoist.create_unreadable", "\(push)")
                    return
                }
                var closes = false
                updateTodos(push: false) { closes = $0.todoistCreated(card: card, task: task) }
                if closes { sendTodoist([.close(task.id)]) }
            }
        case .rejected:
            updateTodos(push: false) { $0.todoistRejected(push) }
            Log.error("todoist.push_rejected", "\(push) → \(status ?? 0)")
        case .failed:
            Log.error("todoist.push_failed", "\(push)")
        }
    }

    nonisolated static func fetchTodoist(token: String, filter: String) async -> Result<[TodoistTask], TodoistError> {
        guard !token.isEmpty else { return .failure(.unauthorized) }
        var tasks: [TodoistTask] = []
        var cursor: String?
        repeat {
            let request = TodoistSync.filterRequest(token: token, filter: filter, cursor: cursor)
            guard let (data, response) = try? await todoistSession.data(for: request),
                  let http = response as? HTTPURLResponse else { return .failure(.failed) }
            guard http.statusCode == 200 else { return .failure(TodoistSync.error(status: http.statusCode)) }
            guard let page = TodoistSync.parsePage(data) else { return .failure(.failed) }
            tasks += page.tasks
            cursor = page.next
        } while cursor != nil
        return .success(tasks)
    }

    /// What Todoist says about a task that left the filter; `nil` when it did not answer.
    nonisolated static func taskState(_ id: String, token: String) async -> TodoistTaskState? {
        guard let (data, response) = try? await todoistSession.data(for: TodoistSync.taskRequest(token: token, id: id)),
              let http = response as? HTTPURLResponse else { return nil }
        return TodoistTaskState.of(status: http.statusCode, data: data)
    }
}

private let todoistSession: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 30
    config.timeoutIntervalForResource = 60
    return URLSession(configuration: config)
}()
