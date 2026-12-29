import SwiftUI

/// Left of the bell, while an agent can be restarted on a newer version
/// (`AppState.agentUpdateCount`): opens the list of the terminals and the button that restarts
/// them all. Not there at all otherwise — an update is an event, not a state worth a permanent
/// icon.
struct AgentUpdateToolbarButton: View {
    @EnvironmentObject var appState: AppState
    let windowID: UUID

    var body: some View {
        let count = appState.agentUpdateCount
        // A toggle like the icons beside it, pressed while its list is open.
        Toggle(isOn: Binding(
            get: { appState.agentUpdatesShownIn == windowID },
            set: { _ in appState.agentUpdatesShownIn = appState.agentUpdatesShownIn == windowID ? nil : windowID }
        )) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .foregroundStyle(Color.accentColor)
        }
        .toggleStyle(.button)
        .help(L10n.t(.agentUpdateButtonHelp))
        .accessibilityLabel(L10n.t(.agentUpdateTitle))
        .accessibilityValue("\(count)")
        // Over the button, not in its label: a text in the label of a toolbar button makes macOS
        // draw a frame around the button.
        .overlay {
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3)
                    .background(Capsule().fill(Color.accentColor))
                    .offset(x: 11, y: -10)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .featureHint(.agentUpdate)
        .popover(isPresented: Binding(
            get: { appState.agentUpdatesShownIn == windowID },
            set: { shown in
                if shown { appState.agentUpdatesShownIn = windowID }
                else if appState.agentUpdatesShownIn == windowID { appState.agentUpdatesShownIn = nil }
            }), arrowEdge: .bottom
        ) {
            AgentUpdatePopover()
                .environmentObject(appState)
        }
    }
}

/// The out-of-date terminals, agent by agent with the versions where they are known, what a
/// restart does for each, and "Restart all".
struct AgentUpdatePopover: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        let entries = appState.agentUpdateEntries
        let byKind = Dictionary(grouping: entries, by: \.outdated.kind)
            .sorted { $0.key.label < $1.key.label }
        let restartable = entries.filter { $0.readiness != .byHand && $0.stage == .offered }
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t(.agentUpdateTitle)).font(.headline)
            if entries.isEmpty {
                Text(L10n.t(.agentUpdateNothing)).foregroundStyle(.secondary)
            }
            ScrollView {
                list(byKind)
            }
            .frame(height: min(320, CGFloat(entries.count) * 21 + CGFloat(byKind.count) * 26))
            Text(L10n.t(.agentUpdateHelp))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !restartable.isEmpty {
                HStack {
                    Spacer()
                    // Not the default button: a Return meant for a terminal must not end them all.
                    Button(L10n.t(.agentUpdateRestartAll, restartable.count)) {
                        appState.restartOutdatedAgents()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(14)
        .frame(width: 360)
        // The list is a snapshot of the last sweep, up to three minutes old: look again now.
        .onAppear {
            appState.checkAgentUpdates(force: true)
            appState.completeHint(.agentUpdate)     // used: it needs no introduction any more
        }
    }

    private func list(_ byKind: [(key: AgentKind, value: [AgentUpdateEntry])]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(byKind, id: \.key) { kind, group in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(kind.label).fontWeight(.semibold)
                        let span = AgentUpdateRules.versionSpan(group.map(\.outdated))
                        if let installed = span.installed {
                            Text(span.running.map { "\($0) → \(installed)" } ?? "→ \(installed)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(group, id: \.id) { entry in
                        row(entry)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ entry: AgentUpdateEntry) -> some View {
        HStack(spacing: 6) {
            Button {
                if let session = appState.sessions[entry.id] { appState.select(session: session) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: icon(entry))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    Text(entry.name).lineLimit(1)
                    Spacer(minLength: 8)
                    if let note = note(entry) {
                        Text(L10n.t(note)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if entry.stage == .waitingForPrompt {
                Button(L10n.t(.agentUpdateAnyway)) {
                    appState.restartOutdatedAgents(only: entry.id, ignoringPrompt: true)
                }
                .controlSize(.small)
                .help(L10n.t(.agentUpdateAnywayHelp))
            }
            if entry.stage == .waiting || entry.stage == .waitingForPrompt {
                Button { appState.cancelPendingRestarts(only: entry.id) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.t(.agentUpdateCancel))
                .accessibilityLabel(L10n.t(.agentUpdateCancel))
            }
        }
    }

    private func icon(_ entry: AgentUpdateEntry) -> String {
        switch entry.stage {
        case .restarting: "arrow.triangle.2.circlepath"
        case .waiting, .waitingForPrompt: "clock"
        case .offered:
            switch entry.readiness {
            case .now: "terminal"
            case .whenIdle: "clock"
            case .byHand: "hand.raised"
            }
        }
    }

    private func note(_ entry: AgentUpdateEntry) -> LKey? {
        switch entry.stage {
        case .restarting: .agentUpdateRestarting
        case .waitingForPrompt: .agentUpdatePromptHeld
        case .waiting: .agentUpdateWaits
        case .offered:
            switch entry.readiness {
            case .now: nil
            case .whenIdle: .agentUpdateWaits
            case .byHand: .agentUpdateByHand
            }
        }
    }
}
