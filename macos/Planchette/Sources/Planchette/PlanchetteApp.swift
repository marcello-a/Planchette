import Combine
import SwiftUI

@main
struct PlanchetteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        // Every window carries its WindowModel id; the default (first) window
        // uses the stable main-window id.
        WindowGroup("Planchette", for: UUID.self) { $windowID in
            ContentView(windowID: windowID)
                .environmentObject(delegate.appState)
                .frame(minWidth: 900, minHeight: 520)
        } defaultValue: {
            AppState.mainWindowID
        }
        .commands {
            // Replacing, not after: the WindowGroup's own "New Planchette Window" also took ⌘N,
            // and it opens a window without a WindowModel. "New window" (⇧⌘N) is the real one.
            // Every key is the one Settings → Shortcuts holds (`ShortcutBook`): the items are views
            // that watch `AppState`, so a changed key works the moment it is set.
            //
            // Replacing, not after: the WindowGroup's own "New Planchette Window" also took ⌘N,
            // and it opens a window without a WindowModel. "New window" (⇧⌘N) is the real one.
            CommandGroup(replacing: .newItem) {
                NewItemMenuItems(openWindow: { openWindow(value: $0) })
                    .environmentObject(delegate.appState)
            }
            // Replaces the system "Close" (⌘W closed the whole window): ⌘W closes the terminal
            // you are in, ⇧⌘W the window.
            CommandGroup(replacing: .saveItem) {
                CloseMenuItems()
                    .environmentObject(delegate.appState)
            }
            CommandMenu(L10n.t(.sessionMenu)) {
                TerminalMenuItems()
                    .environmentObject(delegate.appState)
            }
            // Find in the terminal in front: Edit menu, after the text editing group.
            CommandGroup(after: .textEditing) {
                FindMenuItems()
                    .environmentObject(delegate.appState)
            }
            CommandMenu(L10n.t(.arrangements)) {
                ArrangementsMenu()
                    .environmentObject(delegate.appState)
            }
            CommandMenu(L10n.t(.aiMenu)) {
                AIMenu()
                    .environmentObject(delegate.appState)
            }
            // The panels, in the View menu where a Mac app keeps them — each with a shortcut. A
            // panel reachable only by an icon in the toolbar had no key, and no menu item a custom
            // shortcut could name either.
            CommandGroup(before: .toolbar) {
                ViewMenuItems()
                    .environmentObject(delegate.appState)
                Divider()
            }
            // Importing is a way to open things: in the File menu, not a menu of its own.
            CommandGroup(after: .newItem) {
                Menu(L10n.t(.importMenu)) {
                    Button(L10n.t(.importFromITerm)) {
                        delegate.appState.importFrom(.iterm2, windowID: nil)
                    }
                    Button(L10n.t(.importFromTerminal)) {
                        delegate.appState.importFrom(.terminalApp, windowID: nil)
                    }
                }
            }
            CommandGroup(after: .appInfo) {
                Button(L10n.t(.checkForUpdates)) { delegate.updater.checkNow() }
            }
            // Where a Mac app keeps its links out: the Help menu.
            CommandGroup(after: .help) {
                Button(L10n.t(.supportPlanchette)) { NSWorkspace.shared.open(Help.supportURL) }
            }
        }

        Settings {
            SettingsView(updater: delegate.updater)
                .environmentObject(delegate.appState)
        }

        MenuBarExtra {
            MenuBarContent()
                .environmentObject(delegate.appState)
        } label: {
            MenuBarLabel(store: delegate.menuBarStore)
        }
    }
}

/// The tabs of the Settings window, by a name that survives a restart: the window
/// opens on the one you used last, and the gear at the foot of the project panel
/// opens it on the Project panel.
enum SettingsTab: String {
    case general, projectPanel, tabs, terminals, shortcuts, privacy, info, help
}

struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var updater: UpdateService
    @AppStorage("settingsTab") private var tab: SettingsTab = .general

    var body: some View {
        TabView(selection: $tab) {
            general
                .tabItem { Label(L10n.t(.generalTab), systemImage: "gearshape") }
                .tag(SettingsTab.general)
            ProjectPanelSettings()
                .tabItem { Label(L10n.t(.projectPanelTab), systemImage: "sidebar.left") }
                .tag(SettingsTab.projectPanel)
            TabSettings()
                .tabItem { Label(L10n.t(.tabsTab), systemImage: "rectangle.topthird.inset.filled") }
                .tag(SettingsTab.tabs)
            TerminalSettings()
                .tabItem { Label(L10n.t(.terminalsTab), systemImage: "terminal") }
                .tag(SettingsTab.terminals)
            ShortcutSettings()
                .tabItem { Label(L10n.t(.shortcutsTab), systemImage: "keyboard") }
                .tag(SettingsTab.shortcuts)
            PrivacySettings()
                .tabItem { Label(L10n.t(.privacyTab), systemImage: "hand.raised") }
                .tag(SettingsTab.privacy)
            InfoTab()
                .tabItem { Label(L10n.t(.infoTab), systemImage: "info.circle") }
                .tag(SettingsTab.info)
            HelpView(version: updater.currentVersion)
                .tabItem { Label(L10n.t(.helpTab), systemImage: "questionmark.circle") }
                .tag(SettingsTab.help)
        }
        .frame(width: 480, height: 520)
    }

    private var general: some View {
        Form {
            Section(L10n.t(.language)) {
                Picker(L10n.t(.language), selection: $appState.language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .help(L10n.t(.languageHelp))
            }
            Section(L10n.t(.appearance)) {
                Picker(L10n.t(.appearance), selection: $appState.appearance) {
                    ForEach(AppAppearance.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .help(L10n.t(.appearanceHelp))
            }
            ProjectColorSection()
            // The keys that open the search are in Settings → Shortcuts, with every other key.
            Section(L10n.t(.aiSection)) {
                Toggle(L10n.t(.aiActive), isOn: $appState.aiEnabled)
                    .help(appState.aiEnabled ? L10n.t(.aiAssistOnHelp) : L10n.t(.aiAssistOffHelp))
                Text(L10n.t(.aiExplanation))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(L10n.t(.panelsSection)) {
                Toggle(L10n.t(.devServersTitle), isOn: $appState.devServerLinksEnabled)
                    .help(L10n.t(.devServersEnableHelp))
                    .accessibilityLabel(L10n.t(.devServersTitle))
                Toggle(L10n.t(.todosEnableTitle), isOn: $appState.todosEnabled)
                    .help(L10n.t(.todosHelp))
                    .accessibilityLabel(L10n.t(.todosEnableTitle))
                if appState.todosEnabled {
                    Picker(L10n.t(.todoAutoDoneTitle), selection: $appState.todoAutoDone) {
                        Text(L10n.t(.todoAutoDoneNever)).tag(TodoAutoDone.never)
                        Text(L10n.t(.todoAutoDonePRMerged)).tag(TodoAutoDone.prMerged)
                        Text(L10n.t(.todoAutoDoneTerminalClosed)).tag(TodoAutoDone.terminalClosed)
                    }
                    .help(L10n.t(.todoAutoDoneHelp))
                    .accessibilityLabel(L10n.t(.todoAutoDoneTitle))
                }
                Toggle(L10n.t(.jiraEnableTitle), isOn: $appState.jiraEnabled)
                    .help(L10n.t(.jiraHelp))
                    .accessibilityLabel(L10n.t(.jiraEnableTitle))
                    // Switched on by the user, with an account to show: the moment for the hint.
                    .onChange(of: appState.jiraEnabled) { _, on in
                        if on && appState.jira.hasAccount { appState.offerHint(.jira) }
                    }
                if appState.jiraEnabled {
                    JiraAccountSettings()
                }
            }
            Section(L10n.t(.alphaSection)) {
                Toggle(L10n.t(.reviewsEnableTitle), isOn: $appState.reviewsEnabled)
                    .help(L10n.t(.reviewsEnableHelp))
                    // A Form shows the label beside the switch, not as its name.
                    .accessibilityLabel(L10n.t(.reviewsEnableTitle))
                Text(L10n.t(.reviewsEnableExplanation))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(L10n.t(.updates)) {
                Toggle(L10n.t(.autoUpdateCheck), isOn: $appState.autoUpdateCheck)
                    .help(L10n.t(.autoUpdateHelp))
                HStack {
                    Button(L10n.t(.checkForUpdates)) { updater.checkNow() }
                        .disabled(updater.isChecking || updater.isInstalling)
                    if updater.isInstalling {
                        ProgressView().controlSize(.small)
                        Text(L10n.t(.updateInstalling)).foregroundStyle(.secondary)
                    }
                }
                if let staged = updater.stagedUpdate {
                    Label(
                        "\(L10n.t(.updatePendingQuit)) (\(staged.version))",
                        systemImage: "arrow.down.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Settings → Information: explains the status-color system.
struct InfoTab: View {
    /// What the legend explains: the five states, the globe — `running` for a terminal whose
    /// turn is over while its Claude still runs something in the background — and `>_`, a tab
    /// whose terminal is a plain shell.
    private enum Row: Hashable {
        case state(AttentionState)
        case background
        case shell
        case program
        case database
        case asleep
    }

    private let rows: [Row] = [
        .state(.ready), .state(.running), .background, .state(.waiting), .state(.error), .state(.free),
        .shell, .program, .database, .asleep,
    ]

    var body: some View {
        Form {
            Section(L10n.t(.colorLegendTitle)) {
                Text(L10n.t(.colorLegendIntro)).foregroundStyle(.secondary)
                ForEach(rows, id: \.self) { row in
                    HStack(alignment: .top, spacing: 10) {
                        icon(for: row).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title(for: row)).fontWeight(.semibold)
                            Text(description(for: row))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func icon(for row: Row) -> some View {
        switch row {
        case .state(let state): StateIcon(state: state, size: 18)
        case .background: StateIcon(state: .running, size: 18, inBackground: true)
        case .shell: StateIcon(state: .free, size: 18, shell: true)
        case .program: StateIcon(state: .running, size: 18, shell: true)
        case .database: StateIcon(state: .running, size: 18, database: true)
        case .asleep: StateIcon(state: .free, size: 18, asleep: true)
        }
    }

    private func title(for row: Row) -> String {
        switch row {
        case .state(let state): state.label
        case .background: L10n.t(.stateBackground)
        case .shell: L10n.t(.stateShell)
        case .program: L10n.t(.stateProgram)
        case .database: L10n.t(.stateDatabase)
        case .asleep: L10n.t(.stateAsleep)
        }
    }

    private func description(for row: Row) -> String {
        switch row {
        case .state(let state): description(for: state)
        case .background: L10n.t(.backgroundDesc)
        case .shell: L10n.t(.shellDesc)
        case .program: L10n.t(.programDesc)
        case .database: L10n.t(.databaseDesc)
        case .asleep: L10n.t(.claudeSleepHelp)
        }
    }

    private func description(for state: AttentionState) -> String {
        switch state {
        case .ready: L10n.t(.readyDesc)
        case .running: L10n.t(.runningDesc)
        case .waiting: L10n.t(.waitingDesc)
        case .error: L10n.t(.errorDesc)
        case .free: L10n.t(.freeDesc)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let appState: AppState
    let updater: UpdateService
    let menuBarStore: MenuBarStore
    private var hookServer: HookServer?
    private(set) var isTerminating = false

    override init() {
        let state = MainActor.assumeIsolated { AppState() }
        self.appState = state
        self.updater = MainActor.assumeIsolated { UpdateService(appState: state) }
        self.menuBarStore = MainActor.assumeIsolated {
            MenuBarStore(changes: state.objectWillChange) { [weak state] in state?.menuBarCounts }
        }
        super.init()
        // Wired here, not in applicationDidFinishLaunching: the restore dialog
        // runs a nested modal loop, and a click that launched the app would be
        // delivered (and lost) before the delegate existed.
        NotificationService.handleClicks({ [weak state] id in
            MainActor.assumeIsolated { state?.focusSession(id) }
        }, reviews: { [weak state] url in
            MainActor.assumeIsolated { state?.focusReview(url) }
        })
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before anything forks: a terminal must not inherit the markers of the
        // agent that started this app, or the Claude inside it writes no
        // transcript (`AgentEnvironment`).
        AgentEnvironment.scrubInherited()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        MainActor.assumeIsolated { appState.appearance.apply() }

        MainActor.assumeIsolated {
            let saved = AppState.loadPersistedState()
            // Localize the dialog in the previously chosen language.
            L10n.current = saved?.language ?? .system
            if let saved, !saved.sessions.isEmpty, SupportPaths.isIsolated || !saved.askBeforeRestore {
                // Restored without a question: the default (Settings → General), and always for
                // an instance running against its own state directory — a demo or a test, handed
                // a workspace on purpose, with nobody to answer a modal before it can be driven.
                appState.applyRestore(saved)
            } else if let saved, !saved.sessions.isEmpty {
                let alert = NSAlert()
                alert.messageText = L10n.t(.restoreTitle)
                alert.informativeText = L10n.t(.restoreBody, saved.sessions.count, saved.groups.count)
                alert.addButton(withTitle: L10n.t(.restore))
                alert.addButton(withTitle: L10n.t(.startFresh))
                if alert.runModal() == .alertFirstButtonReturn {
                    appState.applyRestore(saved)
                } else {
                    appState.startFresh(archiving: saved)
                }
            } else {
                appState.startFresh(archiving: nil)
            }
            // A banner click may have launched us — jump now that the
            // terminals exist.
            appState.flushPendingFocus()
        }

        NotificationService.requestAuthorization()

        let server = HookServer(appState: appState)
        server.start()
        hookServer = server

        // Auto-install the Claude Code hooks so attention events work with no
        // manual setup (idempotent; merges into ~/.claude/settings.json). Not from an
        // isolated instance: a demo or a test must keep away from the user's own
        // setup (see `SupportPaths.isIsolated`), and these are files in their home.
        if !SupportPaths.isIsolated {
            DispatchQueue.global(qos: .utility).async { HookInstaller.installIfNeeded() }
        }

        MainActor.assumeIsolated {
            // A run that was killed rather than quit may have left a verified
            // bundle behind; apply it at the *next* quit instead of losing it.
            updater.adoptStagedUpdateIfAny()
            updater.reportFailedSwapIfAny()
            updater.startAutoChecks()
            // Usage data under a random ID — sent only after the user said yes (`TelemetryService`).
            let state = appState
            TelemetryService.shared.start(snapshot: { state.telemetrySnapshot() },
                                          live: { state.telemetryLive() })
        }
    }

    // Clicking the dock icon with no open window reopens one.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // When the app is activated, guarantee a key window so keyboard input is
        // delivered (the launch modal + window restoration can leave none).
        if NSApp.keyWindow == nil {
            NSApp.windows.first { $0.canBecomeKey && $0.isVisible }?.makeKeyAndOrderFront(nil)
        }
    }

    // Flush state whenever we lose focus or hide, so an abrupt kill/crash while
    // in the background can't lose the workspace (on top of the debounced save
    // after every change and the save on quit).
    func applicationDidResignActive(_ notification: Notification) {
        MainActor.assumeIsolated { appState.saveNow(); appState.saveScrollbacks() }
    }

    func applicationDidHide(_ notification: Notification) {
        MainActor.assumeIsolated { appState.saveNow(); appState.saveScrollbacks() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Quitting kills the PTYs: a running turn is lost, and restore can only
        // resume the conversation, not the work in flight. Ask first — except
        // for durable terminals, whose agents live in tmux and are still there
        // when we come back. Warning about those would be a lie in the other
        // direction, and would train the user to click through the dialog.
        let reply: NSApplication.TerminateReply = MainActor.assumeIsolated {
            let running = appState.sessions.values
                .filter { $0.state == .running && !$0.durable }.count
            guard running > 0 else { return .terminateNow }
            let alert = NSAlert()
            alert.messageText = L10n.t(.quitWhileRunningTitle)
            alert.informativeText = L10n.t(.quitWhileRunningBody, running)
            alert.addButton(withTitle: L10n.t(.quitAnyway))
            alert.addButton(withTitle: L10n.t(.cancel))
            return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
        }
        guard reply == .terminateNow else {
            // A cancelled quit may have been started by "Install & Relaunch":
            // the update stays staged, but the relaunch intent must not.
            MainActor.assumeIsolated { updater.quitCancelled() }
            return reply
        }
        isTerminating = true
        MainActor.assumeIsolated {
            appState.saveNow(wait: true)
            appState.saveScrollbacks(force: true)
            // State is on disk first: the swap helper starts the moment we exit,
            // and the next launch must read the state this run wrote.
            updater.applyStagedUpdateOnQuit()
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            appState.saveNow(wait: true)
            TelemetryService.shared.stop()
        }
        hookServer?.stop()
    }
}

struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject private var telemetry = TelemetryService.shared
    @Environment(\.openWindow) private var openWindow
    @AppStorage("sidebarMinified") private var sidebarMinified = false
    @AppStorage("inboxShown") private var inboxShown = false
    let windowID: UUID

    /// How wide the two side panels may get. The lower bound is what a project
    /// name plus its badges needs before it starts truncating; the upper bound
    /// keeps both panels from eating the terminal on a wide screen. Dragging the
    /// splitter still works, within these.
    static let panelMinWidth: CGFloat = 256
    static let panelIdealWidth: CGFloat = 272
    static let panelMaxWidth: CGFloat = 300

    // A window whose id has no model (e.g. one macOS restored from a previous
    // session) redirects to the main window model instead of sitting blank or
    // being closed — guaranteeing there's always at least one usable window.
    private var resolvedWindow: WindowModel? {
        appState.window(for: windowID) ?? appState.window(for: AppState.mainWindowID)
    }
    private var isMainWindow: Bool { windowID == AppState.mainWindowID }

    var body: some View {
        Group {
            if let window = resolvedWindow {
                HSplitView {
                    // Left "Projects" panel — a body panel (below the toolbar),
                    // symmetric with the Notifications panel on the right.
                    if sidebarMinified {
                        SidebarView(windowID: window.id)
                            .frame(width: 60)
                            .frame(maxHeight: .infinity)
                    } else {
                        // Wide enough for a project name, narrow enough that it
                        // never takes room from the terminal: the panels are for
                        // orientation, the middle is the work.
                        SidebarView(windowID: window.id)
                            .frame(minWidth: Self.panelMinWidth,
                                   idealWidth: Self.panelIdealWidth,
                                   maxWidth: Self.panelMaxWidth,
                                   maxHeight: .infinity)
                    }

                    Group {
                        // The to-do board over everything; a selected folder shows
                        // what is inside it; otherwise the selected project's terminals.
                        if appState.todosEnabled && window.showsTodos {
                            TodoBoardView()
                        } else if let folderID = window.selectedFolderID,
                           let folder = window.folders.first(where: { $0.id == folderID }) {
                            FolderOverviewView(folder: folder, windowID: window.id)
                        } else if let groupID = window.selectedGroupID,
                                  let group = appState.groups.first(where: { $0.id == groupID }) {
                            if window.showsProjectOverview {
                                ProjectOverviewView(group: group)
                            } else {
                                TerminalAreaView(group: group)
                            }
                        } else {
                            welcome
                        }
                    }
                    .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)

                    if inboxShown {
                        // Persistent, drag-resizable notification sidebar —
                        // same bounds as the project panel, so the window stays
                        // symmetric however either one is dragged.
                        AttentionPanel(windowID: window.id)
                            .frame(minWidth: Self.panelMinWidth,
                                   idealWidth: Self.panelIdealWidth,
                                   maxWidth: Self.panelMaxWidth,
                                   maxHeight: .infinity)
                    }
                }
                .background(WindowAccessor(windowID: window.id))
                .toolbar { toolbarContent(window: window) }
                .sheet(isPresented: switcherBinding(window.id)) {
                    QuickSwitcherView()
                }
                .onChange(of: appState.windowsToOpen) { _, toOpen in
                    guard isMainWindow else { return }
                    for id in toOpen { openWindow(value: id) }
                    if !toOpen.isEmpty { appState.windowsToOpen = [] }
                }
                .onAppear {
                    guard isMainWindow else { return }
                    let toOpen = appState.windowsToOpen
                    for id in toOpen { openWindow(value: id) }
                    if !toOpen.isEmpty { appState.windowsToOpen = [] }
                }
            } else {
                // No model at all yet (very first render before restore) —
                // transient; show the welcome screen rather than a blank window.
                welcome
            }
        }
        .sheet(isPresented: durablePromptBinding) {
            DurablePromptSheet()
        }
        .sheet(isPresented: telemetryPromptBinding) {
            TelemetryPromptSheet()
        }
        .task {
            // After the window had a moment to come up and a restore to start.
            guard isMainWindow else { return }
            try? await Task.sleep(for: .seconds(1.5))
            appState.evaluateOnboarding()
            // Never over the durable terminals prompt or the welcome of a first launch: one
            // question per launch is plenty, and that one asks again after the next update.
            telemetry.evaluatePrompt(welcomeSeen: appState.onboarding.welcomeSeen,
                                     otherSheetShown: appState.durablePromptShown)
        }
        // The first project ends the welcome: from then on an empty window is the small one.
        .onChange(of: appState.groups.isEmpty) { _, empty in
            if !empty { appState.markWelcomeSeen() }
        }
    }

    @ToolbarContentBuilder
    private func toolbarContent(window: WindowModel) -> some ToolbarContent {
        if appState.todosEnabled {
            ToolbarItem(placement: .primaryAction) {
                TodoToolbarButton(windowID: window.id)
            }
        }
        if appState.reviewsEnabled {
            ToolbarItem(placement: .primaryAction) {
                ReviewsToolbarButton(shown: $inboxShown)
            }
        }
        // Only while an agent can be restarted on a newer version — and while its list is open,
        // which would otherwise vanish with the button when the last one is done.
        if appState.agentUpdateCount > 0 || appState.agentUpdatesShownIn == window.id {
            ToolbarItem(placement: .primaryAction) {
                AgentUpdateToolbarButton(windowID: window.id)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            InboxToolbarButton(shown: $inboxShown)
        }
        if !isMainWindow {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    let id = window.id
                    appState.mergeWindow(id, into: appState.windows.first?.id)
                    WindowRegistry.shared.close(id)
                } label: {
                    Label(L10n.t(.mergeIntoMain), systemImage: "rectangle.stack")
                }
                .help(L10n.t(.mergeIntoMainHelp))
            }
        }
    }

    private var telemetryPromptBinding: Binding<Bool> {
        Binding(
            get: { isMainWindow && telemetry.promptShown },
            set: { shown in if !shown { telemetry.promptClosed() } }
        )
    }

    private var durablePromptBinding: Binding<Bool> {
        Binding(
            get: { isMainWindow && appState.durablePromptShown },
            set: { shown in if !shown { appState.closeDurablePrompt() } }
        )
    }

    private func switcherBinding(_ windowID: UUID) -> Binding<Bool> {
        Binding(
            get: { appState.quickSwitcherWindowID == windowID },
            set: { shown in if !shown { appState.quickSwitcherWindowID = nil } }
        )
    }

    @ViewBuilder
    private var welcome: some View {
        if appState.onboarding.welcomeSeen {
            startScreen
        } else {
            WelcomeView {
                if let id = resolvedWindow?.id { appState.promptNewTerminal(inWindow: id) }
            }
        }
    }

    /// An empty window of somebody who has been here before.
    private var startScreen: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 72, height: 72)
            Text("Planchette").font(.largeTitle.bold())
            Text(L10n.t(.tagline))
                .foregroundStyle(.secondary)
            Button(L10n.t(.openFirstTerminal)) {
                if let id = resolvedWindow?.id { appState.promptNewTerminal(inWindow: id) }
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 8)
            // The whole point of arrangements: after "Start fresh" the saved
            // workspaces are right here, one click from being back.
            if !appState.presets.isEmpty, let windowID = resolvedWindow?.id {
                ArrangementLauncher(windowID: windowID)
                    .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Saved arrangements on the welcome screen — name, size, and one click to
/// build the whole thing.
struct ArrangementLauncher: View {
    @EnvironmentObject var appState: AppState
    let windowID: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t(.savedArrangements))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(appState.presets) { preset in
                Button {
                    appState.openPreset(preset, inWindow: windowID)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.name).fontWeight(.medium)
                            Text(L10n.t(.arrangementSummary, preset.projects.count, preset.terminalCount))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Text(L10n.t(.openArrangement))
                            .font(.caption).foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .frame(width: 340, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(preset.projects.map(\.name).joined(separator: ", "))
                .contextMenu {
                    Button(L10n.t(.renameArrangement)) {
                        appState.promptText(
                            title: L10n.t(.saveArrangementTitle), value: preset.name
                        ) { name in
                            appState.renamePreset(preset.id, to: name)
                        }
                    }
                    Divider()
                    Button(L10n.t(.deleteArrangement), role: .destructive) {
                        appState.promptDeleteArrangement(preset)
                    }
                }
            }
        }
    }
}

/// Registers the hosting NSWindow in the WindowRegistry.
struct WindowAccessor: NSViewRepresentable {
    let windowID: UUID

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { attach(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { attach(nsView) }
    }

    private func attach(_ view: NSView) {
        guard let window = view.window else { return }
        // Stop macOS from restoring a blank duplicate window on next launch —
        // Planchette manages its own windows from persisted state.
        window.isRestorable = false
        WindowRegistry.shared.register(windowID, window: window)
        // After the launch modal + window restoration the app can end up with
        // no key window, which drops all keyboard input. Claim key status for a
        // real content window when none exists. Only while active: keyWindow is
        // always nil when the app is in the background, and ordering front from
        // there would raise/deminiaturize the window on every view update.
        if NSApp.isActive, NSApp.keyWindow == nil, window.canBecomeKey, !window.isMiniaturized {
            window.makeKeyAndOrderFront(nil)
        }
    }
}

/// Fills the name field from the arrangement picked in the save dialog, so
/// "overwrite this one" and "call it that" are the same single field: whatever
/// stands in it when you hit OK is the name that gets written, and an existing
/// name replaces that arrangement (see `AppState.savePreset`).
///
/// A separate object because an NSPopUpButton needs a target — and it has to
/// outlive the alert, which the dialog does by holding it until `runModal`
/// returns.
private final class ArrangementTarget: NSObject {
    private let names: [String]
    private let field: NSTextField

    init(names: [String], field: NSTextField) {
        self.names = names
        self.field = field
    }

    /// Item 0 is "new", item 1 the separator — the saved names start at 2.
    @objc func pick(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem - 2
        field.stringValue = names.indices.contains(index) ? names[index] : ""
        field.window?.makeFirstResponder(field)
    }
}

/// File menu: a new project, a new window.
struct NewItemMenuItems: View {
    @EnvironmentObject var appState: AppState
    let openWindow: (UUID) -> Void

    var body: some View {
        Button(L10n.t(.newProject)) { appState.promptNewProjectInKeyWindow() }
            .shortcut(.newProject, appState.shortcuts)
        Button(L10n.t(.newWindow)) { openWindow(appState.newWindow()) }
            .shortcut(.newWindow, appState.shortcuts)
    }
}

/// File menu: close the terminal you are in, or the window.
struct CloseMenuItems: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Button(L10n.t(.closeTabMenu)) { appState.closeInKeyWindow() }
            .shortcut(.closeTerminal, appState.shortcuts)
        Button(L10n.t(.closeWindowMenu)) { NSApp.keyWindow?.performClose(nil) }
            .shortcut(.closeWindow, appState.shortcuts)
    }
}

/// The Terminal menu.
struct TerminalMenuItems: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        let keys = appState.shortcuts
        Button(L10n.t(.addTerminal)) { appState.addTerminalInKeyWindow() }
            .shortcut(.addTerminal, keys)
        Button(L10n.t(.reopenClosedTab)) { appState.reopenClosedTerminal() }
            .shortcut(.reopenClosedTerminal, keys)
        Button(L10n.t(.splitRight)) { appState.splitInKeyWindow(edge: .right) }
            .shortcut(.splitRight, keys)
        Button(L10n.t(.splitDown)) { appState.splitInKeyWindow(edge: .bottom) }
            .shortcut(.splitDown, keys)
        // ⌘J, not ⌥⌘N: another app can own a global shortcut (Arc has ⌥⌘N), and a global
        // shortcut beats the menu of the app in front.
        Button(L10n.t(.notepad)) { appState.toggleNotepad() }
            .shortcut(.notepad, keys)
        // No "New terminal…": it opened the same folder picker as "New project…" (⌘N), and
        // "Add terminal" (⌘T) is the new terminal in the project you are in.
        Button(L10n.t(.newWorktree)) { appState.promptNewWorktree() }
            .shortcut(.newWorktree, keys)
        Button(L10n.t(.quickSwitcher)) { appState.showQuickSwitcher() }
            .shortcut(.quickSwitcher, keys)
        Button(L10n.t(.jumpToWaiting)) { appState.jumpToNextWaiting() }
            .shortcut(.jumpToWaiting, keys)
        Button(L10n.t(.jumpToActive)) { appState.jumpToNextActive() }
            .shortcut(.jumpToActive, keys)
        Button(L10n.t(.jumpBack)) { appState.jumpBack() }
            .shortcut(.jumpBack, keys)
        Divider()
        // One item per action: ⌃Tab and ⌃⇧Tab are keys of their own (`TabCycleKeys`).
        // Arrows, not [ and ]: on a German keyboard [ is ⌥5.
        Menu(L10n.t(.goToTab)) {
            Button(L10n.t(.previousTab)) { appState.stepTabInKeyWindow(by: -1) }
                .shortcut(.previousTab, keys)
            Button(L10n.t(.nextTab)) { appState.stepTabInKeyWindow(by: 1) }
                .shortcut(.nextTab, keys)
            Divider()
            // The numbers are fixed (`FixedShortcut.goToTab`): one key per place in the strip.
            ForEach(1..<9) { digit in
                Button(L10n.t(.tabNumber, digit)) { appState.selectTabInKeyWindow(digit: digit) }
                    .keyboardShortcut(KeyEquivalent(Character("\(digit)")))
            }
            Button(L10n.t(.lastTab)) { appState.selectTabInKeyWindow(digit: 9) }
                .keyboardShortcut("9")
        }
        Menu(L10n.t(.goToProject)) {
            Button(L10n.t(.previousProject)) { appState.stepProjectInKeyWindow(by: -1) }
                .shortcut(.previousProject, keys)
            Button(L10n.t(.nextProject)) { appState.stepProjectInKeyWindow(by: 1) }
                .shortcut(.nextProject, keys)
            Divider()
            ForEach(1..<9) { digit in
                Button(L10n.t(.projectNumber, digit)) { appState.selectProjectInKeyWindow(digit: digit) }
                    .keyboardShortcut(KeyEquivalent(Character("\(digit)")), modifiers: [.command, .option])
            }
            Button(L10n.t(.lastProject)) { appState.selectProjectInKeyWindow(digit: 9) }
                .keyboardShortcut("9", modifiers: [.command, .option])
        }
    }
}

/// Edit menu: find in the terminal in front.
struct FindMenuItems: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Button(L10n.t(.findMenu)) { appState.findInKeyWindow() }
            .shortcut(.find, appState.shortcuts)
        Button(L10n.t(.findNextMenu)) { appState.findNextInKeyWindow(forward: true) }
            .shortcut(.findNext, appState.shortcuts)
        Button(L10n.t(.findPreviousMenu)) { appState.findNextInKeyWindow(forward: false) }
            .shortcut(.findPrevious, appState.shortcuts)
    }
}

/// "Arrangements" menu: save what this window looks like, or open a saved one.
/// View menu: show or hide each panel. All on ⌃⌘, the family ⌃⌘S (the sidebar of every Mac
/// app) starts: ⌥⌘ letters are often taken globally by other apps (see the notepad's ⌘J). A View, not inline in `commands`, so the items that
/// belong to a feature you turned off disappear the moment you turn it off.
struct ViewMenuItems: View {
    @EnvironmentObject var appState: AppState
    @AppStorage("sidebarMinified") private var sidebarMinified = false
    @AppStorage("inboxShown") private var inboxShown = false
    @AppStorage(InboxMode.storageKey) private var mode: InboxMode = .notifications

    var body: some View {
        Toggle(L10n.t(.projectPanelTab), isOn: Binding(get: { !sidebarMinified }, set: { sidebarMinified = !$0 }))
            .shortcut(.projectPanel, appState.shortcuts)
        Toggle(L10n.t(.notificationsPanel), isOn: InboxMode.binding(.notifications, shown: $inboxShown, mode: $mode))
            .shortcut(.notificationsPanel, appState.shortcuts)
        if appState.reviewsEnabled {
            Toggle(L10n.t(.reviewsPanel), isOn: InboxMode.binding(.reviews, shown: $inboxShown, mode: $mode))
                .shortcut(.reviewsPanel, appState.shortcuts)
        }
        if appState.todosEnabled, let windowID = WindowRegistry.shared.keyWindowID() ?? appState.windows.first?.id {
            Toggle(L10n.t(.todos), isOn: Binding(
                get: { appState.window(for: windowID)?.showsTodos ?? false },
                set: { _ in appState.toggleTodos(inWindow: windowID) }))
                .shortcut(.todos, appState.shortcuts)
        }
        if appState.jiraEnabled {
            Toggle(L10n.t(.jiraTitle), isOn: Binding(get: { appState.jira.open }, set: { _ in appState.toggleJiraPanel() }))
                .shortcut(.jira, appState.shortcuts)
        }
    }
}

struct ArrangementsMenu: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Button(L10n.t(.saveArrangement)) { appState.promptSaveArrangementInKeyWindow() }
            .help(L10n.t(.saveArrangementHelp))
        Divider()
        if appState.presets.isEmpty {
            Text(L10n.t(.noArrangements))
        } else {
            // One click opens an arrangement — that is what the menu is for, so
            // the rows stay plain buttons. Renaming and deleting live in a
            // submenu each: a menu row cannot carry a context menu, and turning
            // the rows into submenus would cost the click that opens them. Both
            // were reachable only from the welcome screen, which you stop seeing
            // as soon as the workspace has anything in it.
            ForEach(appState.presets) { preset in
                Button("\(preset.name) — \(L10n.t(.arrangementSummary, preset.projects.count, preset.terminalCount))") {
                    appState.openPresetInKeyWindow(preset)
                }
            }
            Divider()
            Menu(L10n.t(.renameArrangement)) {
                ForEach(appState.presets) { preset in
                    Button(preset.name) {
                        appState.promptText(
                            title: L10n.t(.saveArrangementTitle), value: preset.name
                        ) { name in
                            appState.renamePreset(preset.id, to: name)
                        }
                    }
                }
            }
            Menu(L10n.t(.deleteArrangement)) {
                ForEach(appState.presets) { preset in
                    Button(preset.name) { appState.promptDeleteArrangement(preset) }
                }
            }
        }
    }
}

struct AIMenu: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Toggle(L10n.t(.aiActive), isOn: $appState.aiEnabled)
            .help(appState.aiEnabled ? L10n.t(.aiAssistOnHelp) : L10n.t(.aiAssistOffHelp))
        Divider()
        Button(L10n.t(.summarizeAll)) { appState.summarizeAllNow() }
            .disabled(!appState.aiEnabled)
            .help(L10n.t(.summarizeAllHelp))
        Button(L10n.t(.groupByTopic)) { proposeGrouping() }
            .disabled(!appState.aiEnabled)
            .help(L10n.t(.groupByTopicHelp))
    }

    private func proposeGrouping() {
        let proposal = appState.topicProposal
        let alert = NSAlert()
        if proposal.isEmpty {
            alert.messageText = L10n.t(.noGroupingTitle)
            alert.informativeText = L10n.t(.noGroupingBody)
            alert.runModal()
            return
        }
        alert.messageText = L10n.t(.groupByTopicTitle)
        alert.informativeText = proposal
            .map { "\($0.topic): \($0.sessions.map(\.displayTitle).joined(separator: ", "))" }
            .joined(separator: "\n")
        alert.addButton(withTitle: L10n.t(.group))
        alert.addButton(withTitle: L10n.t(.cancel))
        if alert.runModal() == .alertFirstButtonReturn {
            appState.applyTopicGrouping()
        }
    }
}

/// Top-right bell: shows the right panel with the notifications, or hides it.
/// The bell and the reviews icon beside it share one panel: each one shows its
/// own list, and the one whose list is shown looks pressed.
struct InboxToolbarButton: View {
    @EnvironmentObject var appState: AppState
    @Binding var shown: Bool
    @AppStorage(InboxMode.storageKey) private var mode: InboxMode = .notifications

    var body: some View {
        let count = appState.attentionQueue.count
        Toggle(isOn: InboxMode.binding(.notifications, shown: $shown, mode: $mode)) {
            // The red dot says "something wants you"; how many is for the panel to tell.
            Image(systemName: count > 0 ? "bell.badge.fill" : "bell")
                .symbolRenderingMode(count > 0 ? .multicolor : .monochrome)
        }
        .toggleStyle(.button)
        .help(L10n.t(.notificationsPanelHelp))
        .featureHint(.jumpToWaiting)
        // The number left the picture, not the information: a screen reader still hears it.
        .accessibilityValue(count > 0 ? "\(count)" : "")
    }
}

/// The to-do board: shows it in the main area, or leaves it for the terminal it stood over.
/// Pressed while it is shown, like the panel icons beside it.
struct TodoToolbarButton: View {
    @EnvironmentObject var appState: AppState
    let windowID: UUID

    var body: some View {
        let open = appState.todos.items.filter { $0.lane != .done }.count
        Toggle(isOn: Binding(
            get: { appState.window(for: windowID)?.showsTodos ?? false },
            set: { _ in appState.toggleTodos(inWindow: windowID) }
        )) {
            Image(systemName: "checklist")
        }
        .toggleStyle(.button)
        .help(L10n.t(.todosHelp))
        .accessibilityLabel(L10n.t(.todos))
        .accessibilityValue(open > 0 ? "\(open)" : "")
    }
}

/// Left of the bell: the pull requests that wait for your review. Its dot is
/// blue, not red — red means an error in this app, and a review request is a
/// question, so it wears a question's colour.
struct ReviewsToolbarButton: View {
    @EnvironmentObject var appState: AppState
    @Binding var shown: Bool
    @AppStorage(InboxMode.storageKey) private var mode: InboxMode = .notifications

    var body: some View {
        let count = appState.unseenReviewCount
        Toggle(isOn: InboxMode.binding(.reviews, shown: $shown, mode: $mode)) {
            Image(systemName: "arrow.triangle.pull")
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Circle()
                            .fill(AttentionState.waiting.tint)
                            .frame(width: 6, height: 6)
                            .offset(x: 3, y: -2)
                    }
                }
        }
        .toggleStyle(.button)
        .help(L10n.t(.reviewsPanelHelp))
        .featureHint(.reviews)
        .accessibilityLabel(L10n.t(.reviewsPanel))
        .accessibilityValue(count > 0 ? "\(count)" : "")
    }
}

struct MenuBarLabel: View {
    /// Not `AppState`: see `AppState.menuBarCounts`.
    @ObservedObject var store: MenuBarStore

    var body: some View {
        // The same count as the dock: a question or an error wants you until it is answered —
        // reading it does not answer it, so it stays. A result is news only until you have seen it.
        let counts = store.counts
        if counts.isQuiet {
            Image(systemName: "moon.zzz")
        } else {
            // Sprite + count per state, in urgency order (error → waiting →
            // done). The menu bar takes an NSImage, not a SwiftUI Canvas, and
            // it must stay coloured: the state IS the colour.
            HStack(spacing: 3) {
                if counts.errors > 0 {
                    Image(nsImage: StatePixels.nsImage(.error, pointSize: 14))
                    Text("\(counts.errors)")
                }
                if counts.waiting > 0 {
                    Image(nsImage: StatePixels.nsImage(.waiting, pointSize: 14))
                    Text("\(counts.waiting)")
                }
                if counts.ready > 0 {
                    Image(nsImage: StatePixels.nsImage(.ready, pointSize: 14))
                    Text("\(counts.ready)")
                }
            }
        }
    }
}

/// The menu bar item's numbers, apart from `AppState` (see `AppState.menuBarCounts`): they are
/// read again after the writes of one turn of the main queue, and published only when one of
/// them changed.
@MainActor
final class MenuBarStore: ObservableObject {
    @Published private(set) var counts = MenuBarCounts()
    private let read: @MainActor () -> MenuBarCounts?
    private var watch: AnyCancellable?
    private var queued = false

    /// `changes` fires before every write of the source; `read` gives its counts after it.
    init(changes: ObservableObjectPublisher, read: @escaping @MainActor () -> MenuBarCounts?) {
        self.read = read
        refresh()
        watch = changes.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.queueRefresh() }
        }
    }

    private func queueRefresh() {
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.queued = false
                self?.refresh()
            }
        }
    }

    /// A write of equal numbers would still redraw the item: only a change is published.
    func refresh() {
        guard let new = read(), new != counts else { return }
        counts = new
    }
}

struct MenuBarContent: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        let queue = appState.menuBarQueue
        if queue.isEmpty {
            Text(L10n.t(.allQuietShort))
        } else {
            ForEach(queue) { session in
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    appState.select(session: session)
                } label: {
                    Image(nsImage: StatePixels.nsImage(session.state, pointSize: 14))
                    Text("\(appState.tabName(for: session)) — \(session.shortPath)")
                }
            }
        }
        Divider()
        Button(L10n.t(.openPlanchette)) { NSApp.activate(ignoringOtherApps: true) }
    }
}

extension AppState {
    /// Folder picker → new session in the given window (reusing a group whose
    /// sessions already live in that folder).
    func promptNewTerminal(inWindow windowID: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = L10n.t(.chooseFolder)
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("development")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let dir = url.path
        let window = window(for: windowID)
        let existing = window.map { groups(inWindow: $0) }?.first { group in
            sessions(in: group).contains { $0.workingDirectory == dir }
        }
        let group = existing ?? addGroup(name: (dir as NSString).lastPathComponent, inWindow: windowID)
        let session = addSession(directory: dir, groupID: group.id)
        select(session: session)
        userOpenedTerminal()
    }

    /// Open a terminal in the home directory with `command` already typed at
    /// the prompt — pressing Enter runs it. Behind Settings' "Install in a
    /// terminal": the click is consent to *see* the command, Enter is consent
    /// to run it. Reuses the window's project for that directory when one
    /// exists, exactly like `promptNewTerminal` does.
    func openTerminalTyping(_ command: String) {
        guard let windowID = WindowRegistry.shared.keyWindowID() ?? windows.first?.id else { return }
        let dir = FileManager.default.homeDirectoryForCurrentUser.path
        let window = window(for: windowID)
        let existing = window.map { groups(inWindow: $0) }?.first { group in
            sessions(in: group).contains { $0.workingDirectory == dir }
        }
        let group = existing ?? addGroup(name: (dir as NSString).lastPathComponent, inWindow: windowID)
        let session = addSession(directory: dir, groupID: group.id)
        select(session: session)
        // Build the surface now (SwiftUI may not have rendered the tab yet).
        // The PTY buffers injected input until the shell reads it, so the text
        // lands at the first prompt even while the shell is still starting.
        TerminalRegistry.shared.view(for: session, appState: self)?.sendText(command)
    }

    /// ⌘T: a new tab in the project the key window shows, in its folder — the
    /// tab bar's +. A window without a project has nothing to add a tab to,
    /// so it starts the new-project flow instead.
    func addTerminalInKeyWindow() {
        guard let windowID = WindowRegistry.shared.keyWindowID() ?? windows.first?.id else { return }
        if let groupID = window(for: windowID)?.selectedGroupID,
           groups.contains(where: { $0.id == groupID }) {
            addTerminalToGroup(groupID)
        } else {
            promptNewProject(inWindow: windowID)
        }
    }

    /// ⌘N: the new-project flow (folder picker) in whichever window is key.
    func promptNewProjectInKeyWindow() {
        guard let windowID = WindowRegistry.shared.keyWindowID() ?? windows.first?.id else { return }
        promptNewProject(inWindow: windowID)
    }

    /// Folder picker → always create a NEW project (group) with a first terminal.
    /// `folderID` files the new project into that folder right away — the "+"
    /// on a folder row means "a project in here", not "a project somewhere".
    func promptNewProject(inWindow windowID: UUID, intoFolder folderID: UUID? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = L10n.t(.chooseFolder)
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("development")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let dir = url.path
        let group = addGroup(name: (dir as NSString).lastPathComponent, inWindow: windowID)
        Telemetry.count(.projectCreated)
        if let folderID { moveGroup(group.id, toFolder: folderID, inWindow: windowID) }
        let session = addSession(directory: dir, groupID: group.id)
        select(session: session)
        userOpenedTerminal()
    }

    /// Ask for a branch and open a git worktree of the *current* project as a
    /// project of its own. The repo comes from the focused terminal, so this is
    /// "another branch of what I'm looking at" — the way several agents end up
    /// working on one repo at once.
    func promptNewWorktree() {
        let windowID = WindowRegistry.shared.keyWindowID() ?? windows.first?.id
        guard let windowID,
              let window = window(for: windowID),
              let groupID = window.selectedGroupID,
              let group = groups.first(where: { $0.id == groupID }),
              let sessionID = group.activeSessionID ?? group.sessionIDs.first,
              let session = sessions[sessionID]
        else { return }
        let directory = session.currentDirectory
        promptText(title: L10n.t(.worktreeBranchPrompt), value: "") { [weak self] branch in
            let branch = branch.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !branch.isEmpty else { return }
            self?.newWorktreeProject(fromDirectory: directory, branch: branch, base: nil)
        }
    }

    /// Modal one-line text prompt (rename, startup command, …) shared by the
    /// sidebar, tab bar, and notifications panel context menus.
    func promptText(title: String, value: String, apply: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: L10n.t(.ok))
        alert.addButton(withTitle: L10n.t(.cancel))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            apply(field.stringValue.trimmingCharacters(in: .whitespaces))
        }
    }

    /// Rename a terminal (empty input restores the automatic title). The name
    /// is the session's `customTitle`, which `displayTitle` prefers — so tabs,
    /// sidebar, notifications panel, and quick switcher all pick it up.
    func promptRename(session: TerminalSession) {
        promptText(title: L10n.t(.renameTerminal), value: session.customTitle ?? "") { name in
            if name != (session.customTitle ?? "") { Telemetry.count(.renamed) }
            self.update(session.id) { $0.customTitle = name.isEmpty ? nil : name }
        }
    }

    /// Edit the command re-run when this terminal is restored.
    func promptStartupCommand(session: TerminalSession) {
        promptText(
            title: L10n.t(.startupCommandPrompt),
            value: session.startupCommand ?? ""
        ) { command in
            self.update(session.id) { $0.startupCommand = command.isEmpty ? nil : command }
        }
    }

    /// Write or clear this terminal's note (empty input removes it).
    func promptNote(session: TerminalSession) {
        promptText(title: L10n.t(.notePrompt), value: session.note ?? "") { note in
            self.update(session.id) { $0.note = note.isEmpty ? nil : note }
        }
    }

    /// Ask for a name and create a sidebar folder, optionally putting a project
    /// straight into it.
    func promptNewFolder(inWindow windowID: UUID, containing groupID: UUID? = nil) {
        promptText(title: L10n.t(.newFolderTitle), value: "") { [weak self] name in
            guard !name.isEmpty else { return }
            Telemetry.count(.folderCreated)
            self?.addFolder(name: name, inWindow: windowID, containing: groupID)
        }
    }

    /// Save the key window's projects and terminals as an arrangement: a new one
    /// under a name you type, or one of the saved ones, replaced.
    ///
    /// The list is there because "save" used to mean both, decided by whether you
    /// happened to retype an existing name exactly (`savePreset` matches on it).
    /// Picking the arrangement you mean to replace makes overwriting a choice
    /// instead of a coincidence — and keeps a typo from quietly leaving the old
    /// one behind next to a near-duplicate.
    func promptSaveArrangementInKeyWindow() {
        guard let windowID = WindowRegistry.shared.keyWindowID() ?? windows.first?.id else { return }
        let alert = NSAlert()
        alert.messageText = L10n.t(.saveArrangementTitle)
        alert.informativeText = L10n.t(.saveArrangementHelp)
        alert.addButton(withTitle: L10n.t(.ok))
        alert.addButton(withTitle: L10n.t(.cancel))

        let width: CGFloat = 300
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        let existing = presets.map(\.name)
        let picker = ArrangementTarget(names: existing, field: field)
        if existing.isEmpty {
            alert.accessoryView = field
        } else {
            let popup = NSPopUpButton(
                frame: NSRect(x: 0, y: 32, width: width, height: 26), pullsDown: false)
            popup.addItem(withTitle: L10n.t(.newArrangement))
            popup.menu?.addItem(.separator())
            for name in existing { popup.addItem(withTitle: L10n.t(.overwriteArrangement, name)) }
            popup.target = picker
            popup.action = #selector(ArrangementTarget.pick(_:))
            let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 58))
            container.addSubview(popup)
            container.addSubview(field)
            alert.accessoryView = container
        }
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        savePreset(
            name: field.stringValue.trimmingCharacters(in: .whitespaces), fromWindow: windowID)
    }

    /// Delete a saved arrangement, after confirming it by name.
    ///
    /// Confirmed because an arrangement is the one thing "Start fresh"
    /// deliberately spares (see `PresetStore`), it lives in its own file, and
    /// nothing in the app can bring one back. What it built is untouched: the
    /// template goes, the projects and terminals it created stay.
    func promptDeleteArrangement(_ preset: Preset) {
        let alert = NSAlert()
        alert.messageText = L10n.t(.deleteArrangementConfirm, preset.name)
        alert.informativeText = L10n.t(.deleteArrangementBody)
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.t(.deleteArrangement))
        alert.addButton(withTitle: L10n.t(.cancel))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        deletePreset(preset.id)
    }

    func openPresetInKeyWindow(_ preset: Preset) {
        guard let windowID = WindowRegistry.shared.keyWindowID() ?? windows.first?.id else { return }
        openPreset(preset, inWindow: windowID)
    }
}
