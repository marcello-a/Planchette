import CGtk
import Foundation

/// The Linux app: the startup of the macOS `AppDelegate` on a GtkApplication.
/// `AppState` is the shared one; this layer only shows it and forwards input.
@MainActor
final class PlanchetteLinuxApp {
    static let shared = PlanchetteLinuxApp()
    nonisolated static var version: String {
        LinuxBundle.resources.flatMap { try? String(contentsOf: $0.appendingPathComponent("VERSION"), encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "dev"
    }

    private(set) var appState: AppState!
    private var hookServer: HookServer?
    private var gtkApp: UnsafeMutablePointer<GtkApplication>!
    private var windows: [UUID: MainWindow] = [:]
    private var refreshQueued = false
    private var started = false

    func run() {
        // An isolated instance (PLANCHETTE_STATE_DIR) gets its own application id, so it
        // can run beside the real one instead of handing its launch over to it.
        let id = SupportPaths.isIsolated ? "app.planchette.Planchette.isolated\(getpid())" : "app.planchette.Planchette"
        gtkApp = gtk_application_new(id, G_APPLICATION_DEFAULT_FLAGS)
        on(raw(gtkApp), "activate") { [weak self] in self?.activate() }
        let status = withCStrings([CommandLine.arguments.first ?? "planchette"]) { argv in
            g_application_run(cast(raw(gtkApp)), 1, argv)
        }
        exit(status)
    }

    private func activate() {
        if started {
            windows.values.first?.present()
            return
        }
        started = true
        // A restore publishes its windows a moment later (off-main), and GTK ends an
        // application that has no window: hold it. Quitting is explicit (`quit`).
        g_application_hold(cast(raw(gtkApp)))
        Style.install()
        FoundationPump.start()
        // A logout, a shutdown or `kill` ends the app as a quit does, without the
        // question: the workspace is saved and the socket removed.
        for signal in [SIGTERM, SIGINT] {
            g_unix_signal_add_full(G_PRIORITY_DEFAULT, signal, { _ in
                MainActor.assumeIsolated { PlanchetteLinuxApp.shared.quit(asking: false) }
                return 0
            }, nil, nil)
        }

        AgentEnvironment.scrubInherited()
        let state = AppState()
        appState = state
        NSAlert.presenter = { alert in Dialogs.runAlert(alert, parent: self.windows.values.first?.window) }
        ModalAlert.asyncPresenter = { alert, done in
            Dialogs.presentAlert(alert, parent: self.windows.values.first?.window, done)
        }
        NSApp.onActivate = { [weak self] in self?.windows.values.first?.present() }
        NSApp.dockTile.onChange = { [weak self] _ in self?.queueRefresh() }
        NotificationService.handleClicks({ [weak state] id in state?.focusSession(id) },
                                         reviews: { [weak state] url in state?.focusReview(url) })
        state.appearance.apply()
        state.objectWillChange.sink { [weak self] in self?.queueRefresh() }

        let saved = AppState.loadPersistedState()
        L10n.current = saved?.language ?? .system
        if let saved, !saved.sessions.isEmpty, SupportPaths.isIsolated || !saved.askBeforeRestore {
            state.applyRestore(saved)
        } else if let saved, !saved.sessions.isEmpty {
            let alert = NSAlert()
            alert.messageText = L10n.t(.restoreTitle)
            alert.informativeText = L10n.t(.restoreBody, saved.sessions.count, saved.groups.count)
            alert.addButton(withTitle: L10n.t(.restore))
            alert.addButton(withTitle: L10n.t(.startFresh))
            if alert.runModal() == .alertFirstButtonReturn {
                state.applyRestore(saved)
            } else {
                state.startFresh(archiving: saved)
            }
        } else {
            state.startFresh(archiving: nil)
        }
        state.flushPendingFocus()
        openDirectories(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") })

        let server = HookServer(appState: state)
        server.start()
        hookServer = server
        if !SupportPaths.isIsolated {
            DispatchQueue.global(qos: .utility).async { HookInstaller.installIfNeeded() }
        }

        syncWindows()
        // A shell without OSC 7 still reports where it is: its /proc cwd, every 2 s.
        every(milliseconds: 2000) {
            for view in TerminalRegistry.shared.all { view.pollWorkingDirectory() }
            return true
        }
        // Flush the workspace now and then: a killed app loses at most this much.
        every(milliseconds: 60_000) { [weak self] in
            self?.appState.saveScrollbacks()
            return true
        }
    }

    /// `planchette-app <dir>…` (a desktop entry, a file manager's "Open with"): each
    /// folder is a project with one terminal, or the existing project of that folder.
    private func openDirectories(_ paths: [String]) {
        for path in paths {
            let dir = URL(fileURLWithPath: path).standardizedFileURL.path
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { continue }
            if let group = appState.groups.first(where: { appState.projectDirectory(of: $0) == dir }) {
                appState.select(group: group)
                continue
            }
            let group = appState.addGroup(name: (dir as NSString).lastPathComponent)
            let session = appState.addSession(directory: dir, groupID: group.id)
            appState.select(session: session)
        }
    }

    // MARK: Refresh

    func queueRefresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        idle { [weak self] in
            guard let self else { return }
            self.refreshQueued = false
            self.syncWindows()
            // A redraw follows a change, and a change may have scheduled a timer.
            FoundationPump.pass()
        }
    }

    /// One GTK window per `WindowModel`; each redraws what changed.
    private func syncWindows() {
        guard let appState else { return }
        let models = appState.windows
        for model in models where windows[model.id] == nil {
            let window = MainWindow(app: gtkApp, appState: appState, windowID: model.id)
            window.onClosed = { [weak self] id in self?.windowClosed(id) }
            window.isLastWindow = { [weak self] in (self?.windows.count ?? 0) <= 1 }
            windows[model.id] = window
            window.present()
        }
        for (id, window) in windows where !models.contains(where: { $0.id == id }) {
            window.destroy()
            windows[id] = nil
        }
        for window in windows.values { window.refresh() }
        QuickSwitcher.shared.sync(appState: appState, parent: windows.values.first?.window)
    }

    /// A window that is not the last one closed: its projects go to another window.
    private func windowClosed(_ id: UUID) {
        windows[id] = nil
        appState.mergeWindow(id)
    }

    /// Quitting ends the PTYs: ask first while a turn runs outside tmux, as on macOS.
    func quit(asking: Bool = true) {
        let running = appState.sessions.values.filter { $0.state == .running && !$0.durable }.count
        if asking, running > 0 {
            let alert = NSAlert()
            alert.messageText = L10n.t(.quitWhileRunningTitle)
            alert.informativeText = L10n.t(.quitWhileRunningBody, running)
            alert.addButton(withTitle: L10n.t(.quitAnyway))
            alert.addButton(withTitle: L10n.t(.cancel))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        appState.saveNow(wait: true)
        appState.saveScrollbacks(force: true)
        hookServer?.stop()
        g_application_quit(cast(raw(gtkApp)))
    }
}

/// The GTK dark variant, from `AppAppearance`.
enum LinuxAppearance {
    @MainActor static func apply(_ appearance: AppAppearance) {
        guard let settings = gtk_settings_get_default() else { return }
        let dark: gboolean
        switch appearance {
        case .dark: dark = 1
        case .light: dark = 0
        case .system:
            // Follow the desktop's color scheme where the portal reports it through GTK_THEME.
            dark = (ProcessInfo.processInfo.environment["GTK_THEME"] ?? "").lowercased().contains("dark") ? 1 : 0
        }
        var value = GValue()
        g_value_init(&value, gboolean_type())
        g_value_set_boolean(&value, dark)
        g_object_set_property(cast(raw(settings)), "gtk-application-prefer-dark-theme", &value)
        g_value_unset(&value)
    }
}

/// G_TYPE_BOOLEAN (a macro in C: fundamental type 5 shifted by 2).
func gboolean_type() -> GType { GType(5 << 2) }
