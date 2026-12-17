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

    var todoistActive: Bool {
        todosEnabled && !todoistFilter.trimmingCharacters(in: .whitespaces).isEmpty && !SupportPaths.isIsolated
    }

    /// Poll while the board and a filter are set, stop otherwise. Called from `init` too.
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
        let answer = await Self.fetchTodoist(token: token, filter: filter)
        var failure: TodoistError?
        if case .success(let tasks) = answer, todoistActive, todoistFilter == filter {
            var board = todos
            let (retry, missing) = board.mergeTodoist(tasks)
            updateTodos(push: false) { $0 = board }
            for push in retry { await sendTodoist(push, token: token) }
            // One lookup per card whose task left the filter: done, or no longer mirrored, so the
            // next poll does not ask again. No answer changes nothing.
            var states: [String: TodoistTaskState] = [:]
            for id in missing {
                if let state = await Self.taskState(id, token: token) { states[id] = state }
            }
            if !states.isEmpty { updateTodos(push: false) { $0.settleTodoist(states) } }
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

    /// The board changed by the user's hand: tell Todoist, in order.
    func sendTodoist(_ pushes: [TodoistPush]) {
        guard !pushes.isEmpty else { return }
        let token = todoistToken
        Task { for push in pushes { await sendTodoist(push, token: token) } }
    }

    private func sendTodoist(_ push: TodoistPush, token: String) async {
        guard !token.isEmpty,
              let (data, response) = try? await todoistSession.data(for: TodoistSync.request(for: push, token: token)),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true
        else { return Log.error("todoist.push_failed", "\(push)") }
        // A new card learns its task, so the next poll does not add it a second time. One moved
        // to done before Todoist answered closes its task now.
        if case .create(let card, _) = push, let task = TodoistSync.parseTask(data) {
            var closes = false
            updateTodos(push: false) { board in
                board.update(card) { item in
                    item.todoistID = task.id
                    item.link = item.link ?? task.url
                    closes = item.lane == .done
                    item.todoistClosePending = closes
                }
            }
            if closes { await sendTodoist(.close(task.id), token: token) }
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
