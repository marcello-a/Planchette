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

    /// What notify-send is given. `--` before the text: a message that starts with "-"
    /// (a bullet, a tab named `-zsh`) is text, not an option. Pure.
    static func arguments(title: String, body: String, clickable: Bool) -> [String] {
        ["--app-name=Planchette", "--icon=utilities-terminal"]
            + (clickable ? ["--action=default=Open"] : [])
            + ["--", title, body]
    }

    static func post(title: String, body: String, sessionID: UUID? = nil, reviewURL: String? = nil) {
        guard let tool = ["/usr/bin/notify-send", "/bin/notify-send"].first(where: FileManager.default.isExecutableFile)
        else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        // `--action` makes notify-send wait for the click and print the action's name
        // (libnotify 0.7.9+). It waits until the banner goes away, which on GNOME can be
        // never: the answer is read in the termination handler, so no thread waits.
        let clickable = sessionID != nil || reviewURL != nil
        process.arguments = arguments(title: title, body: body, clickable: clickable)
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in
            guard clickable else { return }
            let answer = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            guard answer.trimmingCharacters(in: .whitespacesAndNewlines) == "default" else { return }
            DispatchQueue.main.async {
                if let sessionID { onSession?(sessionID) } else if let reviewURL { onReview?(reviewURL) }
            }
        }
        do { try process.run() } catch {
            Log.error("notifications.notify_send_failed", "notify-send failed: \(error)")
        }
    }
}

// MARK: - Keychain

/// The Jira token in the desktop's secret service (`secret-tool`, libsecret),
/// never in `state.json`. Without `secret-tool` there is no token store and the
/// Jira panel says it has no token.
enum Keychain {
    static let jiraService = "app.planchette.jira"

    /// Found tokens only: a miss (no entry yet, a locked keyring) is asked again next
    /// time, so a token stored later with `secret-tool` is seen without a restart.
    private static let cache = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    static func read(service: String, account: String) -> String? {
        let key = service + "\n" + account
        if let hit = cache.withLock({ $0[key] }) { return hit }
        guard let value = run(["lookup", "service", service, "account", account], input: nil),
              !value.isEmpty
        else { return nil }
        cache.withLock { $0[key] = value }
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

    /// `secret-tool` through `Subprocess`, with a deadline: a locked keyring prompts for
    /// its password, and on a session with nobody to answer that would wait forever.
    private static func run(_ arguments: [String], input: String?) -> String? {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/secret-tool"),
              let result = Subprocess.run("/usr/bin/secret-tool", arguments, timeout: 20,
                                          input: input.map { Data($0.utf8) }),
              result.succeeded
        else { return nil }
        return result.stdoutString.trimmingCharacters(in: .newlines)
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
