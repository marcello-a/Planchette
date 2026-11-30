import Foundation

// Linux versions of the macOS services with the same API: desktop
// notifications, the secret store, and the small keyboard helpers.

// MARK: - NotificationService

/// Desktop notifications through `notify-send` (libnotify), which every
/// freedesktop desktop ships. A click on the default action focuses the
/// terminal, as a banner click does on macOS.
enum NotificationService {
    static let sessionKey = "planchetteSession"
    static let reviewKey = "planchetteReview"

    private static var onSession: ((UUID) -> Void)?
    private static var onReview: ((String) -> Void)?

    static func requestAuthorization() {}

    static func handleClicks(_ handler: @escaping (UUID) -> Void, reviews: @escaping (String) -> Void) {
        onSession = handler
        onReview = reviews
    }

    static func post(title: String, body: String, sessionID: UUID? = nil, reviewURL: String? = nil) {
        guard let tool = ["/usr/bin/notify-send", "/bin/notify-send"].first(where: FileManager.default.isExecutableFile)
        else { return }
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            var arguments = ["--app-name=Planchette", "--icon=utilities-terminal"]
            // `--action` waits for the click and prints the action's name (libnotify 0.7.9+).
            let clickable = sessionID != nil || reviewURL != nil
            if clickable { arguments.append("--action=default=Open") }
            process.arguments = arguments + [title, body]
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return }
            process.waitUntilExit()
            guard clickable else { return }
            let answer = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            guard answer.trimmingCharacters(in: .whitespacesAndNewlines) == "default" else { return }
            DispatchQueue.main.async {
                if let sessionID { onSession?(sessionID) } else if let reviewURL { onReview?(reviewURL) }
            }
        }
    }
}

// MARK: - Keychain

/// The Jira token in the desktop's secret service (`secret-tool`, libsecret),
/// never in `state.json`. Without `secret-tool` there is no token store and the
/// Jira panel says it has no token.
enum Keychain {
    static let jiraService = "app.planchette.jira"

    private static let cache = OSAllocatedUnfairLock<[String: String?]>(initialState: [:])

    static func read(service: String, account: String) -> String? {
        let key = service + "\n" + account
        if let hit = cache.withLock({ $0[key] }) { return hit }
        let value = run(["lookup", "service", service, "account", account], input: nil)
            .flatMap { $0.isEmpty ? nil : $0 }
        cache.withLock { $0[key] = .some(value) }
        return value
    }

    @discardableResult
    static func write(_ secret: String, service: String, account: String) -> Bool {
        let key = service + "\n" + account
        let ok: Bool
        if secret.isEmpty {
            ok = run(["clear", "service", service, "account", account], input: nil) != nil
        } else {
            ok = run(["store", "--label=Planchette (\(service))", "service", service, "account", account],
                     input: secret) != nil
        }
        cache.withLock { $0[key] = nil }
        return ok
    }

    private static func run(_ arguments: [String], input: String?) -> String? {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/secret-tool") else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/secret-tool")
        process.arguments = arguments
        let out = Pipe(), inPipe = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = inPipe
        guard (try? process.run()) != nil else { return nil }
        if let input { inPipe.fileHandleForWriting.write(Data(input.utf8)) }
        try? inPipe.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}

// MARK: - Keyboard helpers named by AppState

/// ⌃Tab and ⌃⇧Tab: the GTK window's key controller calls `perform`.
final class TabCycleKeys {
    enum Action: Equatable { case nextTab, nextProject }
    let perform: (Action) -> Void
    init(perform: @escaping (Action) -> Void) { self.perform = perform }
}

/// The search shortcut (Settings → Shortcuts). The GTK window feeds key events
/// to `handle`; a chord or a double tap of a modifier opens the search.
final class SearchShortcutMonitor {
    var shortcut: SearchShortcut
    var isSuspended = false
    let onTrigger: () -> Void

    init(shortcut: SearchShortcut, onTrigger: @escaping () -> Void) {
        self.shortcut = shortcut
        self.onTrigger = onTrigger
    }
}

/// The view of `WaitingTimeText.format` (WaitingTimeFormat.swift); a GTK label shows it.
struct WaitingTimeText {}

/// Where the keyboard goes when a pad closes. The Linux app has no notepad yet,
/// so closing it only closes it.
@MainActor
enum NotepadKeyboard {
    static func close(handingTo terminal: AnyObject?, _ close: () -> Void) { close() }
}

/// Closing from a tab: asked first only while an agent in it is mid-turn.
@MainActor
enum TabCloser {
    static func confirmAndClose(_ ids: [UUID], title: String, appState: AppState) {
        guard !ids.isEmpty else { return }
        let terminals = ids.compactMap { id in
            appState.sessions[id].map { (state: $0.state, liveAgent: appState.hasLiveAgent(id)) }
        }
        guard TabClosing.asksFirst(terminals) else {
            for id in ids { appState.closeSession(id) }
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = L10n.t(.closeTabAlertBody, ids.count)
        alert.addButton(withTitle: L10n.t(.close))
        alert.addButton(withTitle: L10n.t(.cancel))
        Task { @MainActor in
            guard await ModalAlert.run(alert) == .alertFirstButtonReturn else { return }
            for id in ids { appState.closeSession(id) }
        }
    }
}

// MARK: - GhosttyRuntime's notifications

/// What a terminal reports to `AppState`. Same names and payloads as the macOS
/// `GhosttyRuntime` posts, so `AppState`'s observers work unchanged.
extension Notification.Name {
    static let planchetteSurfaceTitle = Notification.Name("planchette.surface.title")
    static let planchetteSurfacePwd = Notification.Name("planchette.surface.pwd")
    static let planchetteSurfaceChildExited = Notification.Name("planchette.surface.childExited")
    static let planchetteCommandFinished = Notification.Name("planchette.surface.commandFinished")
    static let planchetteSurfaceProcessExited = Notification.Name("planchette.surface.processExited")
    static let planchetteSurfaceSearch = Notification.Name("planchette.surface.search")
    static let planchetteOpenFileLink = Notification.Name("planchette.surface.openFileLink")
}

enum GhosttyRuntime {
    static func openExternalURL(_ url: URL) { Desktop.open(url) }
}
