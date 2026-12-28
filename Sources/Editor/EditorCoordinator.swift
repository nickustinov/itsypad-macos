import Cocoa
import SwiftUI
import Bonsplit

@Observable
final class EditorCoordinator: BonsplitDelegate, @unchecked Sendable {
    let controller: BonsplitController
    private let tabStore: TabStore
    private let fileWatcher = FileWatcher()

    private var tabIDMap: [UUID: TabID] = [:]
    private var reverseMap: [TabID: UUID] = [:]
    private var editorStates: [TabID: EditorState] = [:]
    private(set) var clipboardTabID: TabID?
    private var isRemovingClipboardTab = false
    private var isClosingConfirmedTab = false

    private var previousBonsplitTabID: TabID?
    private var recentTabs: [UUID] = []
    private var isRestoringLayout = false
    private var settingsObserver: Any?
    private var fileDropObserver: Any?
    private var cloudMergeObserver: Any?
    private var editorFocusObserver: Any?

    private let previewManager = MarkdownPreviewManager()

    @MainActor
    init(tabStore: TabStore = .shared) {
        self.tabStore = tabStore
        var config = BonsplitConfiguration.default
        config.allowSplits = true
        config.allowTabReordering = false
        config.allowCrossPaneTabMove = false
        config.contentViewLifecycle = .keepAllAlive
        config.allowCloseLastPane = false
        config.newTabPosition = .end
        config.appearance.tabBarHeight = 28

        controller = BonsplitController(configuration: config)

        // Remove Bonsplit's default "Welcome" tab
        for tabId in controller.allTabIds {
            _ = controller.closeTab(tabId)
        }

        controller.delegate = self

        applyBonsplitTheme()
        restoreSession()

        tabStore.onLanguageDetected = { [weak self] tabID, language in
            MainActor.assumeIsolated {
                guard let self, let bonsplitID = self.tabIDMap[tabID] else { return }
                self.highlighterForTab(bonsplitID)?.language = language

                if let state = self.editorStates[bonsplitID] {
                    EditorStateFactory.applySpellChecking(textView: state.textView, language: language)
                }

                self.previewManager.exitIfNotMarkdown(for: bonsplitID, language: language)
            }
        }

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .settingsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applySettings()
            }
        }

        fileDropObserver = NotificationCenter.default.addObserver(
            forName: EditorTextView.fileDropNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let urls = notification.userInfo?["urls"] as? [URL] else { return }
                for url in urls {
                    self?.openFile(url: url)
                }
            }
        }

        cloudMergeObserver = NotificationCenter.default.addObserver(
            forName: TabStore.cloudTabsMerged,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, notification.object as? TabStore === self.tabStore,
                      let result = notification.userInfo?["result"] as? TabStore.CloudMergeResult else { return }
                self.handleCloudMerge(result)
            }
        }

        editorFocusObserver = NotificationCenter.default.addObserver(
            forName: EditorTextView.didReceiveClickNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let textView = notification.object as? EditorTextView else { return }
                self?.handleEditorFocused(textView)
            }
        }

        // Start sync engine if enabled (deferred so init completes first)
        DispatchQueue.main.async {
            CloudSyncEngine.shared.startIfEnabled()
        }
    }

    deinit {
        fileWatcher.stopAll()
        if let observer = settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = fileDropObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = cloudMergeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = editorFocusObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Session restore

    @MainActor
    private func restoreSession() {
        let savedSelectedID = tabStore.selectedTabID

        isRestoringLayout = tabStore.savedLayout != nil
        let restorer = SessionRestorer(
            controller: controller,
            tabStore: tabStore,
            createEditorState: { [self] tab in self.createEditorState(for: tab) }
        )
        let result = restorer.restore()
        isRestoringLayout = false

        tabIDMap = result.tabIDMap
        reverseMap = result.reverseMap
        editorStates = result.editorStates
        for tab in tabStore.tabs {
            if let id = tabIDMap[tab.id] { restoreMarkdown(for: id, tab: tab) }
        }
        refreshCSSTheme()

        // Create clipboard tab in the pane it was saved in (or last pane as fallback)
        if SettingsStore.shared.clipboardEnabled {
            let clipboardPane = LayoutSerializer.findClipboardPane(in: tabStore.savedLayout, controller: controller) ?? controller.allPaneIds.last
            if let clipTabID = controller.createTab(title: "Clipboard", icon: "clipboardIcon", isClosable: false, isPinned: true, inPane: clipboardPane) {
                clipboardTabID = clipTabID
            }
        }

        // Restore the original selection
        tabStore.selectedTabID = savedSelectedID
        if let selectedID = savedSelectedID,
           let bonsplitID = tabIDMap[selectedID] {
            controller.selectTab(bonsplitID)
            previousBonsplitTabID = bonsplitID
        } else if let firstTab = tabStore.tabs.first,
                  let bonsplitID = tabIDMap[firstTab.id] {
            controller.selectTab(bonsplitID)
            previousBonsplitTabID = bonsplitID
        }
    }

    // MARK: - Editor state factory

    @MainActor
    private func createEditorState(for tab: TabData) -> EditorState {
        let state = EditorStateFactory.create(for: tab, cursorPosition: tabStore.cursorPosition(for: tab.id))
        wireUpTextChanges(textView: state.textView, tabID: tab.id)
        if let fileURL = tab.fileURL {
            startWatching(url: fileURL, tabID: tab.id)
        }
        return state
    }

    @MainActor
    private func wireUpTextChanges(textView: EditorTextView, tabID: UUID) {
        textView.markdownFolder = { [weak self] in
            guard let tab = self?.tabStore.tabs.first(where: { $0.id == tabID }), tab.language == "markdown" else { return nil }
            return tab.fileURL?.deletingLastPathComponent()
        }
        textView.onTextChange = { [weak self] text in
            guard let self else { return }
            guard let tabIndex = self.tabStore.tabs.firstIndex(where: { $0.id == tabID }) else { return }

            let oldName = self.tabStore.tabs[tabIndex].name
            let oldDirty = self.tabStore.tabs[tabIndex].isDirty

            self.tabStore.updateContent(id: tabID, content: text)

            if let bonsplitID = self.tabIDMap[tabID] {
                let tab = self.tabStore.tabs[tabIndex]
                // Only update Bonsplit tab bar when visible properties changed
                if tab.name != oldName || tab.isDirty != oldDirty {
                    self.controller.updateTab(bonsplitID, title: tab.name, isDirty: tab.isDirty)
                }
                self.highlighterForTab(bonsplitID)?.language = tab.language
                self.previewManager.scheduleUpdate(for: bonsplitID, content: tab.content, fileURL: tab.fileURL)
            }
        }
    }

    // MARK: - Lookup helpers

    func editorState(for bonsplitTabID: TabID) -> EditorState? {
        editorStates[bonsplitTabID]
    }

    private func highlighterForTab(_ bonsplitID: TabID) -> SyntaxHighlightCoordinator? {
        editorStates[bonsplitID]?.highlightCoordinator
    }

    @MainActor
    func activeTextView() -> EditorTextView? {
        guard let focusedPaneId = controller.focusedPaneId,
              let selectedTab = controller.selectedTab(inPane: focusedPaneId),
              selectedTab.id != clipboardTabID,
              let state = editorStates[selectedTab.id] else { return nil }
        return state.textView
    }

    // MARK: - Markdown preview

    @MainActor
    var markdownToolbarMode: MarkdownMode? {
        guard let id = currentTab, id != clipboardTabID else { return nil }
        if let page = previewManager.page(for: id) { return page.mode }
        return highlighterForTab(id)?.language == "markdown" ? .source : nil
    }

    func markdownPage(for id: TabID) -> MarkdownPage? {
        previewManager.page(for: id)
    }

    @MainActor
    private var currentTab: TabID? {
        guard let pane = controller.focusedPaneId else { return nil }
        return controller.selectedTab(inPane: pane)?.id
    }

    @MainActor
    var markdownMode: MarkdownMode {
        markdownToolbarMode ?? .source
    }

    @MainActor
    private func restoreMarkdown(for id: TabID, tab: TabData) {
        guard tab.language == "markdown" else {
            previewManager.removeTab(id)
            return
        }
        let mode = tab.markdownMode ?? (tab.fileURL == nil ? .source : SettingsStore.shared.markdownDefault)
        previewManager.setMode(mode, for: id, content: tab.content, fileURL: tab.fileURL)
        let fallback = mode == .split ? tab.cursorPosition : 0
        previewManager.page(for: id)?.anchor = min(tab.markdownAnchor ?? fallback, tab.content.utf16.count)
    }

    @MainActor
    func togglePreview() {
        guard let id = currentTab else { return }
        setMarkdownMode(previewManager.splitTarget(for: id))
    }

    @MainActor
    func showMarkdownSource(for id: TabID, at offset: Int) {
        guard let view = editorStates[id]?.textView, previewManager.mode(for: id) == .document else { return }
        handleEditorFocused(view)
        guard currentTab == id else { return }
        previewManager.page(for: id)?.anchor = offset
        view.setSelectedRange(NSRange(location: offset, length: 0))
        setMarkdownMode(.source)
        DispatchQueue.main.async { [weak view] in
            if let view { view.window?.makeFirstResponder(view) }
        }
    }

    @MainActor
    func setMarkdownMode(_ mode: MarkdownMode) {
        guard let id = currentTab, let currentMode = markdownToolbarMode, currentMode != mode,
              let storeID = reverseMap[id], let index = tabStore.tabs.firstIndex(where: { $0.id == storeID }),
              let view = editorStates[id]?.textView else { return }
        let tab = tabStore.tabs[index]
        let anchor = currentMode == .document ? previewManager.page(for: id)?.anchor :
            (view.pendingMarkdownAnchor ?? view.visibleSourceOffset)
        view.pendingMarkdownAnchor = mode == .document ? nil : anchor
        tabStore.tabs[index].markdownMode = mode
        tabStore.tabs[index].markdownAnchor = mode == .source ? nil : anchor
        tabStore.scheduleSave()
        previewManager.setMode(mode, for: id, content: tab.content, fileURL: tab.fileURL)
        previewManager.page(for: id)?.anchor = anchor ?? 0
    }

    // MARK: - Editor focus → pane focus

    @MainActor
    private func handleEditorFocused(_ textView: EditorTextView) {
        // Find which Bonsplit tab owns this text view
        guard let bonsplitTabID = editorStates.first(where: { $0.value.textView === textView })?.key else { return }

        // Find which pane contains that tab
        for paneID in controller.allPaneIds {
            let paneTabs = controller.tabs(inPane: paneID)
            if paneTabs.contains(where: { $0.id == bonsplitTabID }) {
                if controller.focusedPaneId != paneID {
                    controller.focusPane(paneID)
                }
                return
            }
        }
    }

    // MARK: - Public actions (menu/toolbar)

    @MainActor
    func navigationTabs() -> ([TabData], TabData?) {
        let current = selectedTabStoreID()
        let order = Dictionary(uniqueKeysWithValues: recentTabs.enumerated().map { ($1, $0) })
        func rank(_ id: UUID) -> Int { id == current ? -1 : order[id] ?? .max }
        let tabs = tabStore.tabs.sorted { rank($0.id) < rank($1.id) }
        return (tabs, tabs.first { $0.id == current })
    }

    @MainActor
    var appendTargets: [TabData] {
        let (tabs, current) = navigationTabs()
        return tabs.filter { $0.id != current?.id && $0.fileURL == nil }
    }

    @MainActor
    func append(_ text: String, to id: UUID) {
        guard appendTargets.contains(where: { $0.id == id }), let tab = tabIDMap[id],
              let view = editorStates[tab]?.textView, !view.hasMarkedText() else { return }
        let source = view.string
        let separator = source.isEmpty || source.last?.isNewline == true ? "" : (source.contains("\r\n") ? "\r\n" : "\n")
        let offset = source.utf16.count
        guard MarkdownEdit(location: offset, removed: "", replacement: separator + text).apply(to: view) else { return }
        controller.selectTab(tab)
        view.scrollRangeToVisible(view.selectedRange())
    }

    @MainActor
    func navigate(to target: GoToResult.Target) {
        switch target {
        case .file(let url): openBrowserFile(url)
        case .tab(let id):
            if let tab = tabIDMap[id] { controller.selectTab(tab) }
        case .heading(let id, let offset):
            if let tab = tabIDMap[id], let page = previewManager.page(for: tab), page.mode == .document {
                page.anchor = offset
                page.reveal?(offset)
            } else {
                revealMatch(tabStoreID: id, range: NSRange(location: offset, length: 0))
            }
        case .line(let id, let offset):
            revealMatch(tabStoreID: id, range: NSRange(location: offset, length: 0))
        case .match(let id, let range):
            revealMatch(tabStoreID: id, range: range)
        }
    }

    @MainActor
    func newTab() {
        saveCursorForSelectedTab()
        tabStore.addNewTab()
        guard let newTab = tabStore.tabs.last else { return }
        if let bonsplitTabID = controller.createTab(
            title: newTab.name,
            icon: nil,
            isDirty: newTab.isDirty
        ) {
            tabIDMap[newTab.id] = bonsplitTabID
            reverseMap[bonsplitTabID] = newTab.id
            editorStates[bonsplitTabID] = createEditorState(for: newTab)
            controller.selectTab(bonsplitTabID)
        }
    }

    @MainActor
    func openFile() {
        saveCursorForSelectedTab()

        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            openFile(url: url)
        }
    }

    @MainActor
    func openBrowserFile(_ url: URL) {
        if FileBrowserOutlineView.isTextFile(url) || tabStore.tabs.contains(where: { $0.fileURL == url }) {
            openFile(url: url)
        } else if !NSWorkspace.shared.open(url) {
            let alert = NSAlert()
            alert.messageText = String(localized: "alert.file_open.title", defaultValue: "Couldn’t open the file")
            alert.informativeText = url.lastPathComponent
            alert.runModal()
        }
    }

    @MainActor
    @discardableResult
    func openFile(url: URL) -> Bool {
        // Check if already open
        if let existing = tabStore.tabForFile(url) {
            if let bonsplitID = tabIDMap[existing.id] {
                controller.selectTab(bonsplitID)
            }
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            return true
        }

        let scoped = url.startAccessingSecurityScopedResource()
        let newTab: TabData
        do {
            newTab = try tabStore.openFile(url: url)
        } catch {
            if scoped { url.stopAccessingSecurityScopedResource() }
            let alert = NSAlert()
            alert.messageText = String(localized: "alert.file_open.title", defaultValue: "Couldn’t open the file")
            let message = (error as? CocoaError)?.code == .fileReadInapplicableStringEncoding
                ? String(localized: "alert.file_open.encoding", defaultValue: "This file isn’t UTF-8 text. Convert it to UTF-8 and try again.")
                : error.localizedDescription
            alert.informativeText = url.lastPathComponent + "\n\n" + message
            alert.runModal()
            return false
        }
        if scoped {
            // Register ownership so closeTab balances the scope – stopping an
            // unowned scope is a programmer error
            tabStore.adoptScopedAccess(id: newTab.id)
        }
        if let bonsplitTabID = controller.createTab(
            title: newTab.name,
            icon: nil,
            isDirty: newTab.isDirty
        ) {
            tabIDMap[newTab.id] = bonsplitTabID
            reverseMap[bonsplitTabID] = newTab.id
            editorStates[bonsplitTabID] = createEditorState(for: newTab)
            restoreMarkdown(for: bonsplitTabID, tab: newTab)
            controller.selectTab(bonsplitTabID)
        }
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        return true
    }

    @MainActor
    func saveFile() { saveCurrentFile(chooseLocation: false) }

    @MainActor
    func saveFileAs() { saveCurrentFile(chooseLocation: true) }

    @MainActor
    private func saveCurrentFile(chooseLocation: Bool) {
        guard let id = selectedTabStoreID(), let bonsplitID = tabIDMap[id] else { return }
        let previous = tabStore.tabs.first(where: { $0.id == id })?.fileURL
        let saved = chooseLocation ? tabStore.saveFileAs(id: id) : tabStore.saveFile(id: id)
        guard saved, let tab = tabStore.tabs.first(where: { $0.id == id }), let url = tab.fileURL else { return }

        // An atomic write changes the file descriptor even if the URL stays the same.
        if let previous, previous != url { fileWatcher.stop(url: previous) }
        startWatching(url: url, tabID: id)
        highlighterForTab(bonsplitID)?.language = tab.language
        previewManager.exitIfNotMarkdown(for: bonsplitID, language: tab.language)
        previewManager.page(for: bonsplitID)?.update(source: tab.content, fileURL: url)
        controller.updateTab(bonsplitID, title: tab.name, isDirty: tab.isDirty)
    }

    @MainActor
    func closeCurrentTab() {
        guard let focusedPaneId = controller.focusedPaneId,
              let selectedTab = controller.selectedTab(inPane: focusedPaneId) else { return }

        // Don't close clipboard tab
        if selectedTab.id == clipboardTabID { return }

        guard let tabStoreID = reverseMap[selectedTab.id],
              let tab = tabStore.tabs.first(where: { $0.id == tabStoreID }) else { return }

        if !confirmCloseTab(tab) { return }

        saveCursorForSelectedTab()
        isClosingConfirmedTab = true
        _ = controller.closeTab(selectedTab.id)
        isClosingConfirmedTab = false
    }

    @MainActor
    func selectNextTab() {
        controller.selectNextTab()
    }

    @MainActor
    func selectPreviousTab() {
        controller.selectPreviousTab()
    }

    @MainActor
    func splitRight() {
        controller.splitPane(orientation: .horizontal)
    }

    @MainActor
    func splitDown() {
        controller.splitPane(orientation: .vertical)
    }

    @MainActor
    func selectTab(atIndex index: Int) {
        guard let focusedPaneId = controller.focusedPaneId else { return }
        let tabs = controller.tabs(inPane: focusedPaneId).filter { $0.id != clipboardTabID }
        guard index >= 0, index < tabs.count else { return }
        controller.selectTab(tabs[index].id)
    }

    @MainActor
    func selectClipboardTab() {
        guard let clipID = clipboardTabID else { return }
        controller.selectTab(clipID)
    }

    /// Switches to the tab and selects + scrolls to the given content range (global search).
    @MainActor
    func revealMatch(tabStoreID: UUID, range: NSRange) {
        guard let bonsplitID = tabIDMap[tabStoreID] else { return }
        controller.selectTab(bonsplitID)
        guard let state = editorStates[bonsplitID] else { return }
        if markdownMode == .document {
            setMarkdownMode(.source)
            DispatchQueue.main.async { [weak self] in self?.revealMatch(tabStoreID: tabStoreID, range: range) }
            return
        }

        let textView = state.textView
        textView.pendingMarkdownAnchor = nil
        let length = (textView.string as NSString).length
        let location = min(range.location, length)
        let clamped = NSRange(location: location, length: min(range.length, length - location))

        textView.setSelectedRange(clamped)
        textView.scrollRangeToVisible(clamped)
        textView.window?.makeFirstResponder(textView)
    }

    // MARK: - BonsplitDelegate

    func splitTabBar(
        _ controller: BonsplitController,
        shouldCloseTab tab: Bonsplit.Tab,
        inPane pane: PaneID
    ) -> Bool {
        // Never close clipboard tab (unless programmatically removing it)
        if tab.id == clipboardTabID { return isRemovingClipboardTab }

        if isClosingConfirmedTab { return true }

        guard let tabStoreID = reverseMap[tab.id],
              let tabData = tabStore.tabs.first(where: { $0.id == tabStoreID }) else {
            return true
        }
        return confirmCloseTab(tabData)
    }

    func splitTabBar(
        _ controller: BonsplitController,
        didSelectTab tab: Bonsplit.Tab,
        inPane pane: PaneID
    ) {
        MainActor.assumeIsolated {
            // Save cursor for previously selected tab and resign its first responder
            if let prevID = previousBonsplitTabID, prevID != tab.id,
               let prevState = editorStates[prevID] {
                if let tabStoreID = reverseMap[prevID] {
                    tabStore.updateCursorPosition(id: tabStoreID, position: prevState.textView.selectedRange().location)
                }
                prevState.textView.window?.makeFirstResponder(nil)
            }

            previousBonsplitTabID = tab.id

            // Update TabStore selection
            if let tabStoreID = reverseMap[tab.id] {
                tabStore.selectedTabID = tabStoreID
                recentTabs.removeAll { $0 == tabStoreID }
                recentTabs.insert(tabStoreID, at: 0)
            }

            if tab.id == clipboardTabID {
                NotificationCenter.default.post(name: ClipboardStore.clipboardTabSelectedNotification, object: nil)
            }

            // First responder is handled by EditorContentView.updateNSView
            // when isSelected changes, ensuring correct SwiftUI timing
        }
    }

    func splitTabBar(
        _ controller: BonsplitController,
        didCloseTab tabId: TabID,
        fromPane pane: PaneID
    ) {
        guard let tabStoreID = reverseMap[tabId] else { return }
        if let fileURL = tabStore.tabs.first(where: { $0.id == tabStoreID })?.fileURL {
            fileWatcher.stop(url: fileURL)
        }
        editorStates.removeValue(forKey: tabId)
        recentTabs.removeAll { $0 == tabStoreID }
        previewManager.removeTab(tabId)
        tabIDMap.removeValue(forKey: tabStoreID)
        reverseMap.removeValue(forKey: tabId)
        tabStore.closeTab(id: tabStoreID)
    }

    func splitTabBar(
        _ controller: BonsplitController,
        didSplitPane originalPane: PaneID,
        newPane: PaneID,
        orientation: SplitOrientation
    ) {
        MainActor.assumeIsolated {
            guard !isRestoringLayout else { return }

            // New panes must never be empty — create an untitled tab
            tabStore.addNewTab()
            guard let newTab = tabStore.tabs.last else { return }
            if let bonsplitTabID = controller.createTab(
                title: newTab.name,
                icon: nil,
                isDirty: newTab.isDirty,
                inPane: newPane
            ) {
                tabIDMap[newTab.id] = bonsplitTabID
                reverseMap[bonsplitTabID] = newTab.id
                editorStates[bonsplitTabID] = createEditorState(for: newTab)
                controller.selectTab(bonsplitTabID)

                // The new text view isn't in the window yet; defer first responder
                let newState = editorStates[bonsplitTabID]
                DispatchQueue.main.async {
                    newState?.textView.window?.makeFirstResponder(newState?.textView)
                }
            }
        }
    }

    func splitTabBar(
        _ controller: BonsplitController,
        didMoveTab tab: Bonsplit.Tab,
        fromPane source: PaneID,
        toPane destination: PaneID
    ) {
        // Bonsplit handles the visual reorder; just persist if needed
        tabStore.scheduleSave()
    }

    func splitTabBar(
        _ controller: BonsplitController,
        didDoubleClickTabBarInPane pane: PaneID
    ) {
        MainActor.assumeIsolated {
            newTab()
        }
    }

    func splitTabBar(
        _ controller: BonsplitController,
        contextMenuItemsForTab tab: Bonsplit.Tab,
        inPane pane: PaneID
    ) -> [TabContextMenuItem] {
        guard let tabStoreID = reverseMap[tab.id],
              let tabData = tabStore.tabs.first(where: { $0.id == tabStoreID }) else { return [] }

        var items: [TabContextMenuItem] = []

        let hasFile = tabData.fileURL != nil

        items.append(TabContextMenuItem(title: String(localized: "context_menu.copy_path", defaultValue: "Copy path"), icon: "doc.on.doc", isEnabled: hasFile) {
            if let url = tabData.fileURL {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(url.path, forType: .string)
            }
        })

        items.append(TabContextMenuItem(title: String(localized: "context_menu.reveal_in_finder", defaultValue: "Reveal in Finder"), icon: "folder", isEnabled: hasFile) {
            if let url = tabData.fileURL {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        })

        let isPlainText = tabData.language == "plain" && tabData.languageLocked
        items.append(TabContextMenuItem(title: String(localized: "context_menu.plain_text", defaultValue: "Force plain text"), isChecked: isPlainText) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if isPlainText {
                    self.tabStore.unlockLanguage(id: tabStoreID)
                } else {
                    self.tabStore.updateLanguage(id: tabStoreID, language: "plain")
                    guard let bonsplitID = self.tabIDMap[tabStoreID] else { return }
                    self.highlighterForTab(bonsplitID)?.language = "plain"
                    if let state = self.editorStates[bonsplitID] {
                        EditorStateFactory.applySpellChecking(textView: state.textView, language: "plain")
                    }
                    self.previewManager.exitIfNotMarkdown(for: bonsplitID, language: "plain")
                }
            }
        })

        if tab.isPinned {
            items.append(TabContextMenuItem(title: String(localized: "context_menu.unpin_tab", defaultValue: "Unpin tab"), icon: "pin.slash") { [weak self] in
                MainActor.assumeIsolated {
                    self?.controller.updateTab(tab.id, isPinned: false)
                    self?.updatePinnedState(bonsplitTabID: tab.id, isPinned: false)
                }
            })
        } else {
            items.append(TabContextMenuItem(title: String(localized: "context_menu.pin_tab", defaultValue: "Pin tab"), icon: "pin") { [weak self] in
                MainActor.assumeIsolated {
                    self?.controller.updateTab(tab.id, isPinned: true)
                    self?.updatePinnedState(bonsplitTabID: tab.id, isPinned: true)
                }
            })
        }

        appendStats(for: tabData, to: &items)

        return items
    }

    /// Appends a non-interactive statistics section. Prose tabs (plain text, markdown) show
    /// word/sentence/paragraph counts and reading time; code tabs show only line and character
    /// counts, since prose metrics are meaningless for source.
    private func appendStats(for tab: TabData, to items: inout [TabContextMenuItem]) {
        let stats = TabStats.compute(content: tab.content)
        let isProse = tab.language == "plain" || tab.language == "markdown"

        items.append(.separator)
        items.append(.info(
            String(localized: "tab.stats.format", defaultValue: "Format: \(TabStats.displayName(forLanguage: tab.language))"),
            icon: "doc.text"
        ))

        if isProse {
            items.append(.info(
                String(localized: "tab.stats.words", defaultValue: "Words: \(stats.words.formatted())"),
                icon: "textformat"
            ))
            items.append(.info(
                String(localized: "tab.stats.characters_with_spaces", defaultValue: "Characters with spaces: \(stats.charactersWithSpaces.formatted())"),
                icon: "character"
            ))
            items.append(.info(
                String(localized: "tab.stats.characters_without_spaces", defaultValue: "Characters without spaces: \(stats.charactersWithoutSpaces.formatted())"),
                icon: "character.textbox"
            ))
            items.append(.info(
                String(localized: "tab.stats.sentences", defaultValue: "Sentences: \(stats.sentences.formatted())"),
                icon: "text.quote"
            ))
            items.append(.info(
                String(localized: "tab.stats.paragraphs", defaultValue: "Paragraphs: \(stats.paragraphs.formatted())"),
                icon: "paragraphsign"
            ))
            items.append(.info(
                String(localized: "tab.stats.reading_time", defaultValue: "Reading time: \(stats.readingTimeText)"),
                icon: "clock"
            ))
        } else {
            items.append(.info(
                String(localized: "tab.stats.lines", defaultValue: "Lines: \(stats.lines.formatted())"),
                icon: "line.3.horizontal"
            ))
            items.append(.info(
                String(localized: "tab.stats.characters", defaultValue: "Characters: \(stats.charactersWithSpaces.formatted())"),
                icon: "character"
            ))
        }

        if let fileURL = tab.fileURL,
           let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            let formattedSize = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
            items.append(.info(
                String(localized: "tab.stats.file_size", defaultValue: "Size: \(formattedSize)"),
                icon: "internaldrive"
            ))
        }
    }

    // MARK: - Tab list for menu

    @MainActor
    func tabListForMenu() -> [(tabID: TabID, title: String, isSelected: Bool)] {
        guard let focusedPaneId = controller.focusedPaneId else { return [] }
        let selectedTab = controller.selectedTab(inPane: focusedPaneId)

        return controller.allTabIds.compactMap { tabID in
            guard let tab = controller.tab(tabID) else { return nil }
            let title = tabID == clipboardTabID ? "Clipboard" : tab.title
            return (tabID: tabID, title: title, isSelected: tabID == selectedTab?.id)
        }
    }

    @MainActor
    func saveActiveTabCursor() {
        saveCursorForSelectedTab()
        // The reading position can be many pages from the last insertion point.
        for index in tabStore.tabs.indices {
            if let id = tabIDMap[tabStore.tabs[index].id], let page = previewManager.page(for: id) {
                tabStore.tabs[index].markdownAnchor = page.anchor
            }
        }
        tabStore.currentLayout = LayoutSerializer.captureLayout(controller: controller, tabIDMap: tabIDMap, clipboardTabID: clipboardTabID)
    }

    @MainActor
    private func updatePinnedState(bonsplitTabID: TabID, isPinned: Bool) {
        guard let tabStoreID = reverseMap[bonsplitTabID],
              let index = tabStore.tabs.firstIndex(where: { $0.id == tabStoreID }) else { return }
        tabStore.tabs[index].isPinned = isPinned
        tabStore.scheduleSave()
    }

    // MARK: - Private helpers

    @MainActor
    private func selectedTabStoreID() -> UUID? {
        guard let focusedPaneId = controller.focusedPaneId,
              let selectedTab = controller.selectedTab(inPane: focusedPaneId),
              let tabStoreID = reverseMap[selectedTab.id] else { return nil }
        return tabStoreID
    }

    @MainActor
    private func saveCursorForSelectedTab() {
        guard let focusedPaneId = controller.focusedPaneId,
              let selectedTab = controller.selectedTab(inPane: focusedPaneId),
              let tabStoreID = reverseMap[selectedTab.id],
              let state = editorStates[selectedTab.id] else { return }
        tabStore.updateCursorPosition(id: tabStoreID, position: state.textView.selectedRange().location)
    }

    func confirmCloseTab(_ tab: TabData) -> Bool {
        guard tab.isDirty else { return true }
        // Unsaved scratch tab whose content is empty — no real changes to preserve.
        if tab.fileURL == nil && tab.content.isEmpty { return true }

        let alert = NSAlert()
        alert.messageText = String(localized: "alert.save_changes.title", defaultValue: "Do you want to save changes to \"\(tab.name)\"?")
        alert.informativeText = String(localized: "alert.save_changes.message", defaultValue: "Your changes will be lost if you don't save them.")
        alert.addButton(withTitle: String(localized: "alert.save_changes.save", defaultValue: "Save"))
        alert.addButton(withTitle: String(localized: "alert.save_changes.dont_save", defaultValue: "Don't save"))
        alert.addButton(withTitle: String(localized: "alert.save_changes.cancel", defaultValue: "Cancel"))
        alert.alertStyle = .warning

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            // Close only if the save actually completed – cancelling the save
            // panel or a write failure must keep the tab (and its content) alive
            return tabStore.saveFile(id: tab.id)
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    // MARK: - File watching

    @MainActor
    private func startWatching(url: URL, tabID: UUID) {
        fileWatcher.watch(url: url) { [weak self] in
            self?.handleFileChanged(tabID: tabID)
        }
    }

    @MainActor
    private func handleFileChanged(tabID: UUID) {
        guard let index = tabStore.tabs.firstIndex(where: { $0.id == tabID }),
              let fileURL = tabStore.tabs[index].fileURL,
              let bonsplitID = tabIDMap[tabID],
              let state = editorStates[bonsplitID] else { return }

        // An atomic replacement invalidates the descriptor even if the new
        // file isn't readable as text yet. Keep watching for the next save.
        defer {
            if tabStore.tabs.contains(where: { $0.id == tabID && $0.fileURL == fileURL }) {
                startWatching(url: fileURL, tabID: tabID)
            }
        }
        guard let newContent = try? TabStore.readText(fileURL) else { return }

        // Skip if content matches (e.g. user just saved from itsypad)
        if tabStore.tabs[index].content.utf8.elementsEqual(newContent.utf8) { return }

        if tabStore.tabs[index].isDirty {
            // The modal loop can deliver additional writes. Reload reads the
            // most recent bytes and the deferred watch covers future changes.
            fileWatcher.stop(url: fileURL)
            let alert = NSAlert()
            alert.messageText = String(localized: "alert.file_changed.title", defaultValue: "\"\(tabStore.tabs[index].name)\" has been modified externally.")
            alert.informativeText = String(localized: "alert.file_changed.message", defaultValue: "Do you want to reload it from disk or keep your changes?")
            alert.addButton(withTitle: String(localized: "alert.file_changed.reload", defaultValue: "Reload"))
            alert.addButton(withTitle: String(localized: "alert.file_changed.keep", defaultValue: "Keep my changes"))
            alert.alertStyle = .informational

            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        let cursorPos = state.textView.selectedRange().location
        // Re-resolve: the modal run loop above still delivers main-queue work
        // (e.g. cloud merges) that can reorder tabs, so `index` may be stale
        guard tabStore.tabs.contains(where: { $0.id == tabID && $0.fileURL == fileURL }),
              tabStore.reloadFromDisk(id: tabID),
              let tab = tabStore.tabs.first(where: { $0.id == tabID }) else { return }

        state.textView.string = tab.content
        previewManager.page(for: bonsplitID)?.update(source: tab.content, fileURL: tab.fileURL)
        // The old undo stack references ranges in the replaced text – replaying
        // them against the new content corrupts it or raises range exceptions
        state.textView.undoManager?.removeAllActions()
        let clampedPos = min(cursorPos, (tab.content as NSString).length)
        state.textView.setSelectedRange(NSRange(location: clampedPos, length: 0))
        state.highlightCoordinator.scheduleHighlightIfNeeded()
        controller.updateTab(bonsplitID, title: tab.name, isDirty: tab.isDirty)
    }

    // MARK: - iCloud sync

    @MainActor
    private func handleCloudMerge(_ result: TabStore.CloudMergeResult) {
        let previousTab = currentTab
        // Create Bonsplit tabs for new cloud tabs
        for tabID in result.newTabIDs {
            guard let tab = tabStore.tabs.first(where: { $0.id == tabID }),
                  tabIDMap[tabID] == nil else { continue }
            if let bonsplitTabID = controller.createTab(
                title: tab.name,
                icon: nil,
                isDirty: tab.isDirty,
                isPinned: tab.isPinned
            ) {
                tabIDMap[tab.id] = bonsplitTabID
                reverseMap[bonsplitTabID] = tab.id
                editorStates[bonsplitTabID] = createEditorState(for: tab)
                restoreMarkdown(for: bonsplitTabID, tab: tab)
            }
        }
        // Creating a Bonsplit tab selects it. Keep typing in the existing editor
        // when a new scratch note arrives in the background.
        if !result.newTabIDs.isEmpty, let previousTab {
            if result.removedTabIDs.contains(where: { tabIDMap[$0] == previousTab }) {
                if let selected = tabStore.selectedTabID, let tab = tabIDMap[selected] { controller.selectTab(tab) }
            } else {
                controller.selectTab(previousTab)
            }
        }

        // Update editor content for existing tabs
        for tabID in result.updatedTabIDs {
            guard let tab = tabStore.tabs.first(where: { $0.id == tabID }),
                  let bonsplitID = tabIDMap[tabID],
                  let state = editorStates[bonsplitID] else { continue }

            let contentChanged = !state.textView.string.utf8.elementsEqual(tab.content.utf8)
            if contentChanged {
                let cursorPos = state.textView.selectedRange().location
                state.textView.string = tab.content
                state.textView.undoManager?.removeAllActions()
                let clampedPos = min(cursorPos, tab.content.utf16.count)
                state.textView.setSelectedRange(NSRange(location: clampedPos, length: 0))
            }
            if contentChanged || state.highlightCoordinator.language != tab.language {
                state.highlightCoordinator.language = tab.language
                if tab.language == "markdown", let page = previewManager.page(for: bonsplitID) {
                    page.anchor = min(page.anchor, tab.content.utf16.count)
                    page.update(source: tab.content, fileURL: tab.fileURL)
                } else {
                    restoreMarkdown(for: bonsplitID, tab: tab)
                }
                state.highlightCoordinator.scheduleHighlightIfNeeded()
                state.gutterView.needsDisplay = true
            }
            controller.updateTab(bonsplitID, title: tab.name, isDirty: tab.isDirty)
        }

        // Close tabs removed from cloud
        for tabID in result.removedTabIDs {
            guard let bonsplitID = tabIDMap[tabID] else { continue }
            // Let didCloseTab clean up the editor and any pending Markdown updates.
            _ = controller.closeTab(bonsplitID)
            // Bonsplit chooses a neighbor within the pane without calling didSelectTab.
            if bonsplitID == previousTab, let currentTab { controller.selectTab(currentTab) }
        }
    }

    // MARK: - Settings

    @MainActor
    private func applySettings() {
        let settings = SettingsStore.shared
        let font = settings.editorFont
        let showGutter = settings.showLineNumbers

        applyClipboardEnabled(settings.clipboardEnabled)

        for (_, state) in editorStates {
            state.textView.font = font
            state.textView.wrapsLines = settings.wordWrap
            applyGutterVisibility(state: state, showGutter: showGutter)
            state.textView.textContainerInset = NSSize(width: showGutter ? 4 : 12, height: 12)
            state.highlightCoordinator.font = font
            state.highlightCoordinator.updateTheme()
            EditorStateFactory.applySpellChecking(textView: state.textView, language: state.highlightCoordinator.language, settings: settings)

            EditorStateFactory.applyTheme(textView: state.textView, gutter: state.gutterView, coordinator: state.highlightCoordinator)
            state.highlightCoordinator.applyWrapIndent(to: state.textView, font: font)
            state.gutterView.needsDisplay = true
        }

        refreshCSSTheme()
        applyBonsplitTheme()
    }

    @MainActor
    private func applyClipboardEnabled(_ enabled: Bool) {
        if enabled {
            ClipboardStore.shared.startMonitoring()
            if clipboardTabID == nil {
                if let clipTabID = controller.createTab(title: "Clipboard", icon: "clipboardIcon", isClosable: false, isPinned: true) {
                    clipboardTabID = clipTabID
                }
            }
        } else {
            ClipboardStore.shared.stopMonitoring()
            if let clipTabID = clipboardTabID {
                isRemovingClipboardTab = true
                _ = controller.closeTab(clipTabID)
                isRemovingClipboardTab = false
                clipboardTabID = nil
            }
        }
    }

    private(set) var cssTheme: EditorTheme = EditorTheme.current(for: SettingsStore.shared.appearanceOverride)

    private func refreshCSSTheme() {
        if let first = editorStates.values.first {
            cssTheme = first.highlightCoordinator.theme
        } else {
            cssTheme = EditorTheme.current(for: SettingsStore.shared.appearanceOverride)
        }
    }

    private func applyBonsplitTheme() {
        let bg = cssTheme.background
        let isDark = cssTheme.isDark
        let blendTarget: NSColor = isDark ? .white : .black

        // Active tab = editor background
        BonsplitTheme.shared.activeTabBackground = bg

        // Tab bar background = slightly lighter/darker than editor
        BonsplitTheme.shared.barBackground = bg.blended(withFraction: 0.06, of: blendTarget) ?? bg

        // Separator blends into the bar
        BonsplitTheme.shared.separator = bg.blended(withFraction: 0.12, of: blendTarget) ?? bg
    }

    private func applyGutterVisibility(state: EditorState, showGutter: Bool) {
        let lineCount = state.textView.string.components(separatedBy: "\n").count
        state.gutterView.updateVisibility(showGutter, lineCount: lineCount)
    }

}
