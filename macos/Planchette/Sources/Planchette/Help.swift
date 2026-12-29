import Foundation

/// The catalogue behind the Help tab: every feature the app has, in one list you
/// can search.
///
/// It is built from the **same** localized strings the controls themselves use —
/// a feature's name is its menu item's name, its description is the tooltip that
/// control already carries. That is deliberate: help written separately from the
/// UI drifts from it within two releases, and nobody notices until a user does.
/// Adding a feature therefore means adding one line here, next to the `LKey` you
/// already had to add for the control (see AGENTS.md, ground rule 7).
enum Help {
    struct Entry: Identifiable {
        let titleKey: LKey
        /// The tooltip the control carries; nil when the title says it all.
        let detailKey: LKey?
        /// Keyboard shortcut, written as it appears in the menus.
        let shortcut: String?
        /// Where the feature lives, for a user who cannot find it.
        let whereKey: LKey?

        // One title can stand in two places (a control and its setting): the place keeps them apart.
        var id: String { "\(titleKey.rawValue)-\(shortcut ?? "")-\(whereKey?.rawValue ?? "")" }

        init(_ titleKey: LKey, _ detailKey: LKey? = nil,
             shortcut: String? = nil, where whereKey: LKey? = nil) {
            self.titleKey = titleKey
            self.detailKey = detailKey
            self.shortcut = shortcut
            self.whereKey = whereKey
        }

        /// Everything a search should match against, localized.
        var haystack: String {
            [L10n.t(titleKey), detailKey.map { L10n.t($0) } ?? "", shortcut ?? "",
             whereKey.map { L10n.t($0) } ?? ""]
                .joined(separator: " ")
                .lowercased()
        }
    }

    struct Section: Identifiable {
        let titleKey: LKey
        let entries: [Entry]
        var id: String { titleKey.rawValue }
    }

    static let sections: [Section] = [
        Section(titleKey: .projects, entries: [
            Entry(.newProject, .newProjectHelp, shortcut: "⌘N", where: .helpWhereSidebar),
            Entry(.newFolder, .newFolderHelp, where: .helpWhereSidebar),
            Entry(.newProjectInFolderShort, .newProjectInFolderHelp, where: .helpWhereSidebar),
            Entry(.folderOverviewTitle, .folderOverviewHelp, where: .helpWhereSidebar),
            Entry(.helpWhereProjectOverview, .helpProjectOverviewDetail, where: .helpWhereSidebar),
            Entry(.moveToFolder, .dropIntoFolderHelp, where: .helpWhereSidebar),
            Entry(.dragTerminalTitle, .dragTerminalHelp, where: .helpWhereSidebar),
            Entry(.dragFolderTitle, .dragFolderHelp, where: .helpWhereSidebar),
            Entry(.markMainTerminal, .mainTerminalHelp, where: .helpWhereContextMenu),
            Entry(.dissolveFolder, .dissolveFolderHelp, where: .helpWhereSidebar),
            Entry(.makeFavorite, .favoriteHelp, where: .helpWhereSidebar),
            Entry(.selectedProjectsShort, .helpMultiSelectDetail, where: .helpWhereSidebar),
            Entry(.markProjectInactive, .markProjectActiveHelp, where: .helpWhereContextMenu),
            Entry(.arrangements, .arrangementsHelp, where: .helpWhereSidebar),
            Entry(.saveArrangement, .saveArrangementHelp, where: .helpWhereSidebar),
            Entry(.deleteArrangement, .deleteArrangementBody, where: .helpWhereMenuBar),
            Entry(.collapseAllProjects, nil, where: .helpWhereSidebar),
            Entry(.peekCollapsedTitle, .peekCollapsedHelp, where: .helpWhereSettingsProjectPanel),
            Entry(.doneExpiryTitle, .doneExpiryHelp, where: .helpWhereSettingsTerminals),
            Entry(.backgroundRunningTitle, .backgroundRunningHelp, where: .helpWhereSettingsTerminals),
            Entry(.projectPanelTab, .projectPanelIntro, where: .helpWhereSettingsProjectPanel),
            Entry(.minifySidebar, nil, shortcut: "⌃⌘S", where: .helpWhereSidebar),
            Entry(.helpBranchTitle, .helpBranchDetail, where: .helpWhereSidebar),
            Entry(.branchTrimTitle, .detailBranchHelp, where: .helpWhereSettingsProjectPanel),
            Entry(.mergeSingleTitle, .mergeSingleHelp, where: .helpWhereSettingsProjectPanel),
            Entry(.detailLevelTitle, .detailLevelHelp, where: .helpWhereSettingsProjectPanel),
            Entry(.detailTrunkBranch, .detailTrunkBranchHelp, where: .helpWhereSettingsProjectPanel),
            Entry(.helpPullRequestTitle, .helpPullRequestDetail, where: .helpWhereSidebar),
        ]),
        Section(titleKey: .helpSectionTerminals, entries: [
            Entry(.addTerminalHelp, nil, shortcut: "⌘T", where: .helpWhereTabBar),
            Entry(.addTerminal, .addTerminalHelp, where: .helpWhereProjectOverview),
            Entry(.newWorktree, .newWorktreeHelp, shortcut: "⌘⇧T"),
            Entry(.stateProgram, .programDesc, where: .helpWhereSidebar),
            Entry(.stateDatabase, .databaseDesc, where: .helpWhereSidebar),
            Entry(.helpClusterTitle, .helpClusterDetail, where: .helpWhereTabBar),
            Entry(.notepad, .helpNotepadDetail, shortcut: "⌘J", where: .helpWhereTabBar),
            Entry(.notepadMarkdownTitle, .notepadMarkdownHelp, where: .helpWhereTabBar),
            Entry(.notepadShortcutsTitle, .notepadShortcutsHelp, shortcut: "⌘B ⌘I ⌘E", where: .helpWhereTabBar),
            Entry(.notepadFormatCode, .notepadShortcutsHelp, where: .helpWhereContextMenu),
            Entry(.notepadFormat, .notepadFormatHelp, where: .helpWhereTabBar),
            Entry(.notepadHistory, .notepadHistoryHelp, where: .helpWhereTabBar),
            Entry(.notepadReturnsTitle, .notepadReturnsTwoHelp, where: .helpWhereSettingsTerminals),
            Entry(.notepadAfterTitle, .notepadAfterRemoveHelp, where: .helpWhereSettingsTerminals),
            Entry(.splitRight, .splitRightHelp, shortcut: "⌘D", where: .helpWhereTabBar),
            Entry(.splitDown, .splitDownHelp, shortcut: "⌘⇧D", where: .helpWhereTabBar),
            Entry(.combineTabs, .combineTabsHelp, where: .helpWhereTabBar),
            Entry(.separateTabs, .separateTabsHelp, where: .helpWhereTabBar),
            Entry(.movePaneToTab, nil, where: .helpWhereContextMenu),
            Entry(.helpTabBarTitle, .helpTabBarDetail, where: .helpWhereTabBar),
            Entry(.closeThisTab, .closeTabHelp, where: .helpWhereTabBar),
            Entry(.closeTabsToLeft, .closeTabsMenuHelp, where: .helpWhereContextMenu),
            Entry(.closeTabsToRight, .closeTabsMenuHelp, where: .helpWhereContextMenu),
            Entry(.helpFindTitle, .helpFindDetail, shortcut: "⌘F", where: .helpWhereMenuBar),
            Entry(.projectColorSection, .projectColorHelp, where: .helpWhereSettingsGeneral),
            Entry(.tabNameTitle, .tabNameSummaryHelp, where: .helpWhereSettingsTabs),
            Entry(.tabShowsSection, .tabShowPathHelp, where: .helpWhereSettingsTabs),
            Entry(.menuOpenLink, .menuOpenLinkHelp, where: .helpWhereContextMenu),
            Entry(.fileLinksTitle, .fileLinksDetail),
            Entry(.clipboardHelpTitle, .clipboardHelpDetail),
            Entry(.tags, .tagsHelp, where: .helpWhereContextMenu),
            Entry(.tagEditorTitle, .tagEditorHelp, where: .helpWhereSettingsProjectPanel),
            Entry(.startupCommand, .startupCommandHelp, where: .helpWhereContextMenu),
            Entry(.rename, .renameHelp, where: .helpWhereContextMenu),
            Entry(.color, .colorHelp, where: .helpWhereContextMenu),
            Entry(.close, .closeHelp, shortcut: "⌘W", where: .helpWhereContextMenu),
            Entry(.fontLarger, nil, shortcut: "⌘+", where: .helpWhereContextMenu),
            Entry(.fontSmaller, nil, shortcut: "⌘-", where: .helpWhereContextMenu),
            Entry(.fontReset, nil, shortcut: "⌘0", where: .helpWhereContextMenu),
            Entry(.durableSection, .durableHelp, where: .helpWhereSettingsTerminals),
            Entry(.claudeSleepTitle, .claudeSleepHelp, where: .helpWhereSettingsTerminals),
            Entry(.agentUpdateTitle, .agentUpdateHelp, where: .helpWhereToolbar),
            Entry(.installTmuxOpen, .installTmuxOpenHelp, where: .helpWhereSettingsTerminals),
            Entry(.importMenu, .importMenuHelp, where: .helpWhereMenuBar),
            Entry(.helpTerminalRowTitle, .helpTerminalRowDetail, where: .helpWhereSidebar),
            Entry(.helpContextTitle, .helpContextDetail, where: .helpWhereSettingsProjectPanel),
            Entry(.detailCacheTimer, .detailCacheTimerHelp, where: .helpWhereSettingsProjectPanel),
            Entry(.detailBackgroundTasks, .detailBackgroundTasksHelp, where: .helpWhereSidebar),
            Entry(.promptSourceTitle, .promptSourceAgentTitleHelp, where: .helpWhereSettingsProjectPanel),
            Entry(.addNote, .noteHelp, where: .helpWhereContextMenu),
            Entry(.helpActiveMarkTitle, .helpActiveMarkDetail, where: .helpWhereSidebar),
            Entry(.helpDropTitle, .dropHint, where: .helpWhereSidebar),
            Entry(.devServersTitle, .devServersDetail, where: .helpWhereTabBar),
            Entry(.devServersTitle, .devServersEnableHelp, where: .helpWhereSettingsGeneral),
            Entry(.lookAtCode, .lookAtCodeDetail, where: .helpWhereContextMenu),
        ]),
        Section(titleKey: .notificationsPanel, entries: [
            Entry(.notificationsPanel, .notificationsPanelHelp, shortcut: "⌃⌘N"),
            Entry(.onlyUnread, .onlyUnreadHelp),
            Entry(.onlyActive, .onlyActiveHelp),
            Entry(.includeRunning, .includeRunningHelp),
            Entry(.markAllRead, nil),
            Entry(.markRead, nil, where: .helpWhereContextMenu),
            Entry(.markUnread, nil, where: .helpWhereContextMenu),
            Entry(.remindMe, .remindMeHelp, where: .helpWhereContextMenu),
            Entry(.markGroupReady, nil, where: .helpWhereContextMenu),
            Entry(.jumpToWaiting, .jumpToWaitingHelp, shortcut: "⌘⇧."),
            Entry(.jumpToActive, .jumpToActiveHelp, shortcut: "⌘⇧,"),
            Entry(.jumpBack, .jumpBackHelp, shortcut: "⌘⇧-"),
        ]),
        Section(titleKey: .reviewsPanel, entries: [
            Entry(.reviewsEnableTitle, .reviewsEnableHelp, where: .helpWhereSettingsGeneral),
            Entry(.reviewsPanel, .reviewsPanelHelp, shortcut: "⌃⌘R", where: .helpWhereToolbar),
            Entry(.reviewsAllRepos, .reviewsRepoFilterHelp),
            Entry(.reviewDismiss, .reviewDismissHelp),
            Entry(.reviewsOnlyMine, .reviewsOnlyMineHelp),
            Entry(.reviewsShowSent, .reviewsShowSentHelp),
            Entry(.reviewStart, .reviewHelpRequested),
            Entry(.reviewTemporaryWorktree, .reviewTemporaryWorktreeHelp),
            Entry(.reviewRunChecks, .reviewRunChecksHelp),
            Entry(.reviewModelTitle, .reviewRunSettingsHelp),
            Entry(.reviewSetAll, .reviewDecisionHelp),
            Entry(.reviewSuggestionTag, .reviewSuggestionHelp),
            Entry(.reviewSend, .reviewSendHelp),
            Entry(.reviewLater, nil, where: .helpWhereContextMenu),
            Entry(.reviewSkillTitle, .reviewSkillHelp),
        ]),
        Section(titleKey: .todos, entries: [
            Entry(.todosEnableTitle, .todosHelp, where: .helpWhereSettingsGeneral),
            Entry(.todoAutoDoneTitle, .todoAutoDoneHelp, where: .helpWhereSettingsGeneral),
            Entry(.todos, .todosHelp, shortcut: "⌃⌘B", where: .helpWhereToolbar),
            Entry(.todoDragTitle, .todoDragHelp),
            Entry(.todoAddNote, .todoNoteHelp, where: .helpWhereContextMenu),
            Entry(.todoLinkTo, .todoLinkToHelp, where: .helpWhereContextMenu),
            Entry(.todoOpenTerminal, .todoOpenTerminalHelp, where: .helpWhereContextMenu),
            Entry(.todoClearDone),
        ]),
        Section(titleKey: .jiraTitle, entries: [
            Entry(.jiraEnableTitle, .jiraHelp, where: .helpWhereSettingsGeneral),
            Entry(.jiraToken, .jiraTokenHelp, where: .helpWhereSettingsGeneral),
            Entry(.jiraTitle, .jiraHelp, shortcut: "⌃⌘J", where: .helpWhereTabBar),
            Entry(.jiraAddQuery, .jiraQueriesHelp),
            Entry(.jiraOpenInBrowser, .jiraCardHelp),
            Entry(.jiraOpenTerminalIn, .jiraOpenTerminalHelp, where: .helpWhereContextMenu),
            Entry(.jiraHowTitle, .jiraHowStep1),
            Entry(.jiraHow, .jiraHowStep4),
        ]),
        Section(titleKey: .helpSectionWindows, entries: [
            Entry(.quickSwitcher, .quickSwitcherHelp, shortcut: "⌘K"),
            Entry(.nextTab, nil, shortcut: "⌃⇥  ⌥⌘→", where: .helpWhereMenuBar),
            Entry(.previousTab, nil, shortcut: "⌥⌘←", where: .helpWhereMenuBar),
            Entry(.nextProject, nil, shortcut: "⌃⇧⇥  ⌥⌘↓", where: .helpWhereMenuBar),
            Entry(.previousProject, nil, shortcut: "⌥⌘↑", where: .helpWhereMenuBar),
            Entry(.goToTab, .goToTabHelp, shortcut: "⌘1–9", where: .helpWhereMenuBar),
            Entry(.goToProject, .goToProjectHelp, shortcut: "⌥⌘1–9", where: .helpWhereMenuBar),
            Entry(.helpCustomShortcutsTitle, .helpCustomShortcutsDetail, where: .helpWhereSettingsShortcuts),
            Entry(.searchShortcutTitle, .searchShortcutHelp, shortcut: "⇧⇧", where: .helpWhereSettingsShortcuts),
            Entry(.newWindow, .newWindowHelp, shortcut: "⌘⇧N"),
            Entry(.closeTabMenu, .closeTabMenuHelp, shortcut: "⌘W", where: .helpWhereMenuBar),
            Entry(.reopenClosedTab, .reopenClosedTabHelp, shortcut: "⌃⌘T", where: .helpWhereMenuBar),
            Entry(.closeWindowMenu, nil, shortcut: "⌘⇧W", where: .helpWhereMenuBar),
            Entry(.moveToNewWindow, .moveToNewWindowHelp, where: .helpWhereContextMenu),
            Entry(.mergeIntoMain, .mergeIntoMainHelp, where: .helpWhereToolbar),
            Entry(.settingsTitle, .settingsHelp, shortcut: "⌘,"),
            Entry(.language, .languageHelp, where: .helpWhereSettingsGeneral),
            Entry(.appearance, .appearanceHelp, where: .helpWhereSettingsGeneral),
            Entry(.supportPlanchette, .supportPlanchetteHelp, where: .helpWhereMenuBar),
        ]),
        Section(titleKey: .aiSection, entries: [
            Entry(.aiAssist, .aiExplanation, where: .helpWhereSettingsGeneral),
            Entry(.summarizeAll, .summarizeAllHelp, where: .helpWhereMenuBar),
            Entry(.groupByTopic, .groupByTopicHelp, where: .helpWhereMenuBar),
            Entry(.helpCLITitle, .helpCLIDetail),
        ]),
        Section(titleKey: .updates, entries: [
            Entry(.checkForUpdates, nil, where: .helpWhereMenuBar),
            Entry(.autoUpdateCheck, .autoUpdateHelp, where: .helpWhereSettingsGeneral),
            Entry(.restoreAtLaunch, .restoreAtLaunchHelp, where: .helpWhereSettingsTerminals),
            Entry(.updateInstallOnQuit, .helpInstallOnQuitDetail),
            Entry(.helpUpdateRepairTitle, .updateNeedsPassword),
        ]),
        Section(titleKey: .privacyTab, entries: [
            Entry(.telemetryToggle, .telemetryToggleHelp, where: .helpWhereSettingsPrivacy),
            Entry(.telemetryShowReport, .telemetryWhatNever, where: .helpWhereSettingsPrivacy),
            Entry(.telemetryResetID, .telemetryResetIDHelp, where: .helpWhereSettingsPrivacy),
        ]),
    ]

    /// Sections with only the entries matching `query` (empty query = all).
    static func sections(matching query: String) -> [Section] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return sections }
        // Every word has to appear somewhere in the entry, so "new folder" finds
        // the folder entry and not everything that says "new".
        let words = needle.split(separator: " ").map(String.init)
        return sections.compactMap { section in
            let hits = section.entries.filter { entry in
                let hay = entry.haystack + " " + L10n.t(section.titleKey).lowercased()
                return words.allSatisfy { hay.contains($0) }
            }
            return hits.isEmpty ? nil : Section(titleKey: section.titleKey, entries: hits)
        }
    }

    /// A pre-filled GitHub "feature request" issue. The version goes in the body
    /// because the first question on any request is "which build?".
    /// Where "Support Planchette…" in the Help menu leads.
    static let supportURL = URL(string: "https://ko-fi.com/boneslab")!

    static func featureRequestURL(version: String) -> URL? {
        var components = URLComponents(string: "https://github.com/marcello-a/Planchette/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "labels", value: "enhancement"),
            URLQueryItem(name: "title", value: "Feature request: "),
            URLQueryItem(name: "body", value: """
                ## What would you like Planchette to do?


                ## What are you doing today instead?


                ---
                Planchette \(version) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
                """),
        ]
        return components?.url
    }
}
