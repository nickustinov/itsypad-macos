import Bonsplit
import Cocoa
import Observation
import SwiftUI

private class EditorPanel: NSPanel {
    override var hidesOnDeactivate: Bool {
        get { false }
        set { }
    }
}

private class FileDropView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) else { return [] }
        return .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        NotificationCenter.default.post(
            name: EditorTextView.fileDropNotification,
            object: nil,
            userInfo: ["urls": urls]
        )
        return true
    }
}

// MARK: - Toolbar identifiers

private extension NSToolbarItem.Identifier {
    static let newTab = NSToolbarItem.Identifier("newTab")
    static let openFile = NSToolbarItem.Identifier("openFile")
    static let saveFile = NSToolbarItem.Identifier("saveFile")
    static let findReplace = NSToolbarItem.Identifier("findReplace")
    static let tabSwitcher = NSToolbarItem.Identifier("tabSwitcher")
    static let markdownPreview = NSToolbarItem.Identifier("markdownPreview")
    static let fileBrowser = NSToolbarItem.Identifier("fileBrowser")
}

extension NSToolbar {
    @MainActor
    func followMarkdownMode(of editor: EditorCoordinator) {
        // A tab or pane can close without a selection callback. Read the final
        // selection after Bonsplit finishes changing the layout.
        let mode = withObservationTracking {
            editor.markdownToolbarMode
        } onChange: { [weak self, weak editor] in
            DispatchQueue.main.async {
                guard let editor else { return }
                self?.followMarkdownMode(of: editor)
            }
        }

        let index = items.firstIndex { $0.itemIdentifier == .markdownPreview }
        guard let mode else {
            if let index { removeItem(at: index) }
            return
        }
        if index == nil {
            let search = items.firstIndex { $0.itemIdentifier == .findReplace } ?? items.count
            insertItem(withItemIdentifier: .markdownPreview, at: search)
        }
        if let group = items.first(where: { $0.itemIdentifier == .markdownPreview }) as? NSToolbarItemGroup,
           let selected = MarkdownMode.allCases.firstIndex(of: mode), group.selectedIndex != selected {
            group.selectedIndex = selected
        }
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSToolbarDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var editorWindow: NSPanel?
    private var editorCoordinator: EditorCoordinator?
    private var fileBrowserSplitVC: FileBrowserSplitViewController?
    private var focusExit: NSTitlebarAccessoryViewController?
    private lazy var settingsWindowController = SettingsWindowController()
    private var windowWasVisible = false
    private var workspaceObserver: Any?
    private var activationObserver: Any?
    private var lastFrontmostBundleID: String?
    private var settingsObserver: Any?
    private var appearanceObservation: NSKeyValueObservation?
    private var recentFilesMenu: NSMenu?
    private var isPinned = UserDefaults.standard.bool(forKey: "alwaysOnTop") {
        didSet { UserDefaults.standard.set(isPinned, forKey: "alwaysOnTop") }
    }
    private var pendingFileURLs: [URL] = []
    private var tabSwitchMonitor: Any?
    private var globalSearchController: GlobalSearchController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // CKSyncEngine listens for CloudKit silent pushes itself, but the app
        // must register with APNs or no pushes are delivered at all – without
        // this the Mac only learns about remote changes at launch.
        NSApplication.shared.registerForRemoteNotifications()

        let automaticLaunch = LaunchBehavior.isAutomaticLaunch(
            notification: notification,
            hasPendingFiles: !pendingFileURLs.isEmpty
        )
        let shouldShowWindow = LaunchBehavior.shouldShowWindowOnLaunch(
            startHiddenAtLogin: SettingsStore.shared.startHiddenAtLogin,
            isAutomaticLaunch: automaticLaunch,
            hasPendingFiles: !pendingFileURLs.isEmpty
        )

        setupStatusItem()
        setupEditorWindow(showWindow: shouldShowWindow)
        setupMainMenu()
        updateDockVisibility()
        updateMenuBarVisibility()

        // Register hotkey
        HotkeyManager.shared.register()

        installTabSwitchMonitor()

        // Start clipboard monitoring if enabled
        if SettingsStore.shared.clipboardEnabled {
            ClipboardStore.shared.startMonitoring()
        }

        #if !APPSTORE && canImport(Sparkle)
        _ = UpdateChecker.shared
        #endif

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(editorWindowWillClose),
            name: NSWindow.willCloseNotification,
            object: editorWindow
        )
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
                self?.lastFrontmostBundleID = app.bundleIdentifier
            }
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self else { return }
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == self.lastFrontmostBundleID else { return }
                self.restoreWindowIfNeeded()
            }
        }
        // Apply theme to window when settings change
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .settingsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyWindowAppearance()
                self?.updateDockVisibility()
                self?.updateMenuBarVisibility()
            }
        }

        // Re-apply theme when macOS appearance changes (affects "system" mode)
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { _, _ in
            MainActor.assumeIsolated {
                guard SettingsStore.shared.appearanceOverride == "system" else { return }
                NotificationCenter.default.post(name: .settingsChanged, object: nil)
            }
        }

        if SettingsStore.shared.newTabOnLaunch {
            let hasEmptyTab = TabStore.shared.tabs.contains { $0.content.isEmpty && $0.fileURL == nil }
            if !hasEmptyTab {
                editorCoordinator?.newTab()
            }
        }

        for url in pendingFileURLs {
            showWindowAndOpen(url: url)
        }
        pendingFileURLs.removeAll()
    }

    @objc private func editorWindowWillClose(_ note: Notification) {
        windowWasVisible = false
        DispatchQueue.main.async { [weak self] in
            self?.updateDockVisibility()
        }
    }

    private func restoreWindowIfNeeded() {
        // Only needed in accessory mode (no dock icon) where macOS won't
        // automatically bring our window forward after the frontmost app quits.
        guard !SettingsStore.shared.showInDock else { return }
        guard windowWasVisible, let window = editorWindow else { return }
        guard window.isVisible, !window.isMiniaturized else { return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let window = editorWindow else { return false }
        windowWasVisible = true
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        updateDockVisibility()
        return false
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Pull remote changes when the user comes back to the app – pushes
        // can be missed while the Mac sleeps
        CloudSyncEngine.shared.fetchChanges()
    }

    func applicationWillTerminate(_ notification: Notification) {
        CloudSyncEngine.shared.flushRecordMetadata()
        ClipboardStore.shared.stopMonitoring()
        editorCoordinator?.saveActiveTabCursor()
        TabStore.shared.saveSession()
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        return showWindowAndOpen(url: url)
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        var success = true
        for filename in filenames {
            let url = URL(fileURLWithPath: filename)
            if !showWindowAndOpen(url: url) { success = false }
        }
        sender.reply(toOpenOrPrint: success ? .success : .failure)
    }

    @discardableResult
    private func showWindowAndOpen(url: URL) -> Bool {
        guard let window = editorWindow else {
            pendingFileURLs.append(url)
            return true
        }
        windowWasVisible = true
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        updateDockVisibility()
        return editorCoordinator?.openFile(url: url) == true
    }

    // MARK: - Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            button.image = makeMenuBarIcon()
            button.action = #selector(statusItemClicked(_:))
            button.target = self
            // Decide before mouse tracking can take key status from the editor.
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
    }

    private func makeMenuBarIcon() -> NSImage {
        let bundle: Bundle
        #if SWIFT_PACKAGE
        bundle = Bundle.module
        #else
        bundle = Bundle.main
        #endif
        guard let image = bundle.image(forResource: "menuBar") else {
            return NSImage(size: NSSize(width: 18, height: 18))
        }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let keyWindow = NSApp.keyWindow
        let windowInFront = editorWindow.map { window in
            StatusItemClick.windowInFront(
                visibleHere: window.isVisible && !window.isMiniaturized && window.isOnActiveSpace,
                isKey: window.isKeyWindow,
                appIsActive: NSApp.isActive,
                hasOtherKeyWindow: keyWindow != nil && keyWindow !== window && keyWindow !== sender.window
            )
        } ?? false
        if StatusItemClick.opensMenu(
            type: event?.type,
            modifiers: event?.modifierFlags ?? [],
            windowInFront: windowInFront
        ) {
            showMenu(windowIsActive: windowInFront)
        } else {
            showItsypad()
        }
    }

    private func showMenu(windowIsActive: Bool) {
        let menu = NSMenu()

        let toggleTitle = windowIsActive
            ? String(localized: "statusbar.hide", defaultValue: "Hide Itsypad")
            : String(localized: "statusbar.show", defaultValue: "Show Itsypad")
        let toggleIcon = windowIsActive ? "macwindow.badge.minus" : "macwindow"
        let action = windowIsActive ? #selector(hideItsypad) : #selector(showItsypad)
        let showItem = NSMenuItem(title: toggleTitle, action: action, keyEquivalent: "")
        showItem.image = NSImage(systemSymbolName: toggleIcon, accessibilityDescription: nil)
        showItem.target = self
        if let keys = SettingsStore.shared.shortcutKeys {
            if keys.isTripleTap, let mod = keys.tapModifier {
                let symbol: String
                if mod.contains("option") { symbol = "⌥" }
                else if mod.contains("control") { symbol = "⌃" }
                else if mod.contains("shift") { symbol = "⇧" }
                else if mod.contains("command") { symbol = "⌘" }
                else { symbol = "" }
                let side = mod.hasPrefix("left-") ? " L" : mod.hasPrefix("right-") ? " R" : ""
                let hint = "  \(symbol)\(symbol)\(symbol)\(side)"
                let attributed = NSMutableAttributedString(string: toggleTitle)
                attributed.append(NSAttributedString(string: hint, attributes: [
                    .foregroundColor: NSColor.tertiaryLabelColor,
                ]))
                showItem.attributedTitle = attributed
            } else if let char = Self.characterForKeyCode(keys.keyCode) {
                showItem.keyEquivalent = char
                showItem.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: UInt(keys.modifiers))
            }
        }
        menu.addItem(showItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: String(localized: "statusbar.settings", defaultValue: "Settings..."), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        settingsItem.target = self
        menu.addItem(settingsItem)

        #if !APPSTORE
        let updateItem = NSMenuItem(title: String(localized: "statusbar.check_for_updates", defaultValue: "Check for updates..."), action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        updateItem.target = self
        menu.addItem(updateItem)
        #endif

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: String(localized: "statusbar.quit", defaultValue: "Quit Itsypad"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: - Editor window

    private func setupEditorWindow(showWindow: Bool) {
        let coordinator = EditorCoordinator()
        editorCoordinator = coordinator

        let rootView = BonsplitRootView(coordinator: coordinator)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.autoresizingMask = [.width, .height]

        // Wrap hosting view in a container so FileDropView isn't a direct subview of NSHostingView
        let contentContainer = NSView()
        let dropView = FileDropView(frame: .zero)
        dropView.autoresizingMask = [.width, .height]
        contentContainer.addSubview(dropView)
        contentContainer.addSubview(hostingView)

        let splitVC = FileBrowserSplitViewController(contentView: contentContainer)
        splitVC.onFileSelected = { [weak coordinator] url in
            coordinator?.openBrowserFile(url)
        }
        fileBrowserSplitVC = splitVC

        let panel = EditorPanel(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = ""
        panel.titleVisibility = .hidden
        panel.tabbingMode = .disallowed
        panel.isFloatingPanel = false
        panel.level = isPinned ? .floating : .normal
        panel.collectionBehavior = [.fullScreenPrimary, .moveToActiveSpace]
        panel.minSize = NSSize(width: 320, height: 400)
        panel.contentView = splitVC.view
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.center()
        panel.setFrameAutosaveName("EditorWindow")

        let toolbar = NSToolbar(identifier: "EditorToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        panel.toolbar = toolbar
        toolbar.followMarkdownMode(of: coordinator)

        editorWindow = panel

        applyWindowAppearance()

        if showWindow {
            windowWasVisible = true
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            windowWasVisible = false
        }
    }

    private func applyWindowAppearance() {
        let theme = editorCoordinator?.cssTheme ?? EditorTheme.current(for: SettingsStore.shared.appearanceOverride)
        fileBrowserSplitVC?.applyTheme(theme)
        editorWindow?.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)

        // Set window background to theme color so Bonsplit's tab bar picks it up
        let blendTarget: NSColor = theme.isDark ? .white : .black
        let tabBarBg = theme.background.blended(withFraction: 0.06, of: blendTarget) ?? theme.background
        editorWindow?.backgroundColor = tabBarBg
    }

    @objc private func showItsypad() {
        guard let window = editorWindow else { return }
        windowWasVisible = true
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        updateDockVisibility()
    }

    @objc private func hideItsypad() {
        windowWasVisible = false
        editorWindow?.orderOut(nil)
        updateDockVisibility()
    }

    func toggleWindow() {
        if editorWindow?.isKeyWindow == true {
            hideItsypad()
        } else {
            showItsypad()
        }
    }

    func toggleClipboard() {
        if editorWindow?.isKeyWindow == true {
            hideItsypad()
        } else {
            showItsypad()
            editorCoordinator?.selectClipboardTab()
        }
    }

    private func updateDockVisibility() {
        let policy: NSApplication.ActivationPolicy = SettingsStore.shared.showInDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
    }

    private func updateMenuBarVisibility() {
        statusItem.isVisible = SettingsStore.shared.showInMenuBar
    }


    // MARK: - NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        var items: [NSToolbarItem.Identifier] = [.fileBrowser, .newTab, .openFile, .saveFile, .flexibleSpace, .tabSwitcher, .space]
        if editorCoordinator?.markdownToolbarMode != nil {
            items.append(.markdownPreview)
        }
        items.append(.findReplace)
        return items
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.fileBrowser, .newTab, .openFile, .saveFile, .flexibleSpace, .tabSwitcher, .space, .markdownPreview, .findReplace]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case .markdownPreview:
            let modes = MarkdownMode.allCases
            let group = NSToolbarItemGroup(itemIdentifier: itemIdentifier,
                images: modes.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.title) ?? NSImage() },
                selectionMode: .selectOne, labels: modes.map(\.title),
                target: self, action: #selector(markdownModeClicked(_:)))
            group.label = "Markdown"
            group.visibilityPriority = .high
            group.autovalidates = false
            group.selectedIndex = modes.firstIndex(of: editorCoordinator?.markdownMode ?? .source) ?? 0
            for (item, mode) in zip(group.subitems, modes) { item.toolTip = mode.title }
            return group
        case .fileBrowser:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: String(localized: "toolbar.sidebar", defaultValue: "Sidebar"))
            item.label = String(localized: "toolbar.sidebar", defaultValue: "Sidebar")
            item.toolTip = String(localized: "toolbar.toggle_sidebar", defaultValue: "Toggle sidebar (⌘B)")
            item.target = self
            item.action = #selector(toggleFileBrowser)
            return item
        case .tabSwitcher:
            let menuItem = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
            menuItem.image = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: String(localized: "toolbar.tabs", defaultValue: "Tabs"))
            menuItem.label = String(localized: "toolbar.tabs", defaultValue: "Tabs")
            menuItem.toolTip = String(localized: "toolbar.switch_tab", defaultValue: "Switch tab")
            menuItem.showsIndicator = true
            menuItem.menu = buildTabSwitcherMenu()
            return menuItem
        default:
            break
        }

        let item = NSToolbarItem(itemIdentifier: itemIdentifier)

        switch itemIdentifier {
        case .newTab:
            item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: String(localized: "toolbar.new_tab", defaultValue: "New tab"))
            item.label = String(localized: "toolbar.new_tab", defaultValue: "New tab")
            item.toolTip = String(localized: "toolbar.new_tab", defaultValue: "New tab")
            item.target = self
            item.action = #selector(newTabAction)
        case .openFile:
            item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: String(localized: "toolbar.open", defaultValue: "Open"))
            item.label = String(localized: "toolbar.open", defaultValue: "Open")
            item.toolTip = String(localized: "toolbar.open_file", defaultValue: "Open file")
            item.target = self
            item.action = #selector(openFileAction)
        case .saveFile:
            item.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: String(localized: "toolbar.save", defaultValue: "Save"))
            item.label = String(localized: "toolbar.save", defaultValue: "Save")
            item.toolTip = String(localized: "toolbar.save_file", defaultValue: "Save file")
            item.target = self
            item.action = #selector(saveFileAction)
        case .findReplace:
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: String(localized: "toolbar.search", defaultValue: "Search"))
            item.label = String(localized: "toolbar.search", defaultValue: "Search")
            item.toolTip = String(localized: "toolbar.search_all_tabs", defaultValue: "Search tabs, files and text (⌘P)")
            item.target = self
            item.action = #selector(goToAction)
        default:
            return nil
        }

        return item
    }

    // MARK: - Settings

    @objc func openSettings() {
        settingsWindowController.showWindow(self)
    }

    // MARK: - Main menu

    private func setupMainMenu() {
        let builder = MenuBuilder(target: self)

        let recentMenu = NSMenu(title: String(localized: "statusbar.open_recent", defaultValue: "Open recent"))
        recentMenu.delegate = self
        recentFilesMenu = recentMenu

        let mainMenu = NSMenu()
        mainMenu.addItem(builder.buildAppMenuItem())
        mainMenu.addItem(builder.buildFileMenuItem(recentFilesMenu: recentMenu))
        mainMenu.addItem(builder.buildEditMenuItem())
        mainMenu.addItem(builder.buildViewMenuItem())
        mainMenu.addItem(builder.buildHelpMenuItem())
        NSApp.mainMenu = mainMenu
    }

    // MARK: - Menu actions

    #if !APPSTORE
    @objc func checkForUpdates() {
        UpdateChecker.check()
    }
    #endif

    @objc private func quitApp() {
        TabStore.shared.saveSession()
        NSApp.terminate(nil)
    }

    @objc func newTabAction() {
        editorCoordinator?.newTab()
    }

    @objc func openFileAction() {
        editorCoordinator?.openFile()
    }

    @objc func saveFileAction() {
        editorCoordinator?.saveFile()
    }

    @objc func saveFileAsAction() {
        editorCoordinator?.saveFileAs()
    }

    @objc func findAction(_ sender: NSMenuItem) {
        if editorCoordinator?.markdownMode == .document {
            editorCoordinator?.setMarkdownMode(.source)
            DispatchQueue.main.async { [weak self] in self?.findAction(sender) }
            return
        }
        guard let textView = editorCoordinator?.activeTextView() else { return }

        // Cmd+F toggles the in-tab find bar: close it if it's already showing.
        if sender.tag == Int(NSTextFinder.Action.showFindInterface.rawValue),
           textView.enclosingScrollView?.isFindBarVisible == true {
            let hideItem = NSMenuItem()
            hideItem.tag = Int(NSTextFinder.Action.hideFindInterface.rawValue)
            textView.performFindPanelAction(hideItem)
            return
        }

        textView.performFindPanelAction(sender)
    }

    @objc func toggleChecklistAction() {
        editorCoordinator?.activeTextView()?.toggleChecklist()
    }

    @objc func indentAction() {
        editorCoordinator?.activeTextView()?.indentLines()
    }

    @objc func outdentAction() {
        editorCoordinator?.activeTextView()?.outdentLines()
    }

    @objc func moveLineUpAction() {
        editorCoordinator?.activeTextView()?.moveLine(.up)
    }

    @objc func moveLineDownAction() {
        editorCoordinator?.activeTextView()?.moveLine(.down)
    }

    @objc func closeTabAction() {
        editorCoordinator?.closeCurrentTab()
    }

    @objc func nextTabAction() {
        editorCoordinator?.selectNextTab()
    }

    @objc func previousTabAction() {
        editorCoordinator?.selectPreviousTab()
    }

    private func installTabSwitchMonitor() {
        tabSwitchMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.keyCode == 48, // Tab
                  event.modifierFlags.contains(.control),
                  let window = event.window,
                  window === self.editorWindow else { return event }
            if event.modifierFlags.contains(.shift) {
                self.editorCoordinator?.selectPreviousTab()
            } else {
                self.editorCoordinator?.selectNextTab()
            }
            return nil
        }
    }

    @objc func selectTabByNumber(_ sender: NSMenuItem) {
        editorCoordinator?.selectTab(atIndex: sender.tag - 1)
    }

    @objc func splitRight() {
        editorCoordinator?.splitRight()
    }

    @objc func splitDown() {
        editorCoordinator?.splitDown()
    }

    @objc func increaseFontSize() {
        SettingsStore.shared.editorFontSize = min(36, SettingsStore.shared.editorFontSize + 1)
    }

    @objc func decreaseFontSize() {
        SettingsStore.shared.editorFontSize = max(8, SettingsStore.shared.editorFontSize - 1)
    }

    @objc func resetFontSize() {
        SettingsStore.shared.editorFontSize = 14
    }

    @objc func toggleLineNumbers() {
        SettingsStore.shared.showLineNumbers.toggle()
    }

    @objc func toggleWordWrap() {
        SettingsStore.shared.wordWrap.toggle()
    }

    @objc func togglePin() {
        isPinned.toggle()
        editorWindow?.level = isPinned ? .floating : .normal
    }

    @objc func togglePreviewAction() {
        editorCoordinator?.togglePreview()
    }

    @objc func toggleFileBrowser() {
        fileBrowserSplitVC?.toggleSidebar()
    }

    @objc func openFolderInSidebar() {
        fileBrowserSplitVC?.openFolder()
    }

    @objc func openHelpURL(_ sender: NSMenuItem) {
        guard let urlString = sender.representedObject as? String,
              let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc func chooseMarkdownMode(_ sender: NSMenuItem) {
        if let mode = sender.representedObject as? MarkdownMode { editorCoordinator?.setMarkdownMode(mode) }
    }

    @objc private func markdownModeClicked(_ sender: NSToolbarItemGroup) {
        guard MarkdownMode.allCases.indices.contains(sender.selectedIndex) else { return }
        editorCoordinator?.setMarkdownMode(MarkdownMode.allCases[sender.selectedIndex])
    }

    private func buildTabSwitcherMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        return menu
    }

    private func updateTabSwitcherMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        // NSMenuToolbarItem hides the first item; add a dummy so all tabs show
        let dummy = NSMenuItem(title: String(localized: "toolbar.tabs", defaultValue: "Tabs"), action: nil, keyEquivalent: "")
        dummy.isHidden = true
        menu.addItem(dummy)
        guard let coordinator = editorCoordinator else { return }
        MenuBuilder(target: self).addNavigation(to: menu)
        menu.addItem(.separator())
        MenuBuilder(target: self).addTextTools(to: menu)
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle: String(localized: "menu.app.settings", defaultValue: "Settings..."),
                                    action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(.separator())
        for entry in coordinator.tabListForMenu() {
            let item = NSMenuItem(title: entry.title, action: #selector(switchToTab(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.tabID
            item.state = entry.isSelected ? .on : .off
            menu.addItem(item)
        }
    }

    @objc private func switchToTab(_ sender: NSMenuItem) {
        guard let tabID = sender.representedObject as? TabID else { return }
        editorCoordinator?.controller.selectTab(tabID)
    }

    @objc func toggleFocusMode() {
        guard let window = editorWindow else { return }
        let frame = window.frame
        let settings = SettingsStore.shared
        settings.focusMode.toggle()
        editorCoordinator?.controller.showsTabBar = !settings.focusMode
        fileBrowserSplitVC?.setFocusMode(settings.focusMode)
        window.toolbar?.isVisible = !settings.focusMode
        if settings.focusMode {
            let button = NSButton(title: String(localized: "menu.exit_focus", defaultValue: "Exit focus mode"),
                                  target: self, action: #selector(toggleFocusMode))
            button.bezelStyle = .inline
            button.sizeToFit()
            let accessory = NSTitlebarAccessoryViewController()
            accessory.layoutAttribute = .right
            let container = NSView(frame: NSRect(x: 0, y: 0, width: button.frame.width + 12, height: button.frame.height))
            container.addSubview(button)
            accessory.view = container
            window.addTitlebarAccessoryViewController(accessory)
            focusExit = accessory
        } else {
            focusExit?.removeFromParent()
            focusExit = nil
        }
        if !window.styleMask.contains(.fullScreen) {
            window.setFrame(frame, display: true)
        }
    }

    @objc func editMatches() { presentEdits(lines: false) }
    @objc func editLines() { presentEdits(lines: true) }

    private func presentEdits(lines: Bool) {
        guard let parent = editorWindow, let view = editorCoordinator?.activeTextView(),
              let batch = BatchEdit(text: view.string, selection: view.selectedRange(), lines: lines) else { return }
        let sheet = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        let content = BatchEditView(batch: batch) { [weak parent, weak sheet, weak view, weak self] edit in
            guard let parent, let sheet, parent.attachedSheet === sheet else { return }
            parent.endSheet(sheet)
            guard let edit else { return }
            guard let view, self?.editorCoordinator?.activeTextView() === view,
                  view.string.utf16.elementsEqual((batch.source as String).utf16), edit.apply(to: view) else {
                let alert = NSAlert()
                alert.messageText = String(localized: "batch.changed", defaultValue: "The note changed. Review the matches again.")
                alert.runModal()
                return
            }
            view.scrollRangeToVisible(view.selectedRange())
        }
        sheet.contentViewController = NSHostingController(rootView: content)
        sheet.setContentSize(sheet.contentView!.fittingSize)
        parent.beginSheet(sheet)
    }

    @objc func formatJSON() {
        guard let view = editorCoordinator?.activeTextView() else { return }
        let selection = view.selectedRange()
        let original = selection.length == 0 ? view.string : (view.string as NSString).substring(with: selection)
        do {
            let formatted = try JSONIndent.format(original, indent: SettingsStore.shared.indentString)
            guard !formatted.utf16.elementsEqual(original.utf16) else { return }
            let start = selection.length == 0 ? 0 : selection.location
            if MarkdownEdit(location: start, removed: original, replacement: formatted).apply(to: view) {
                view.setSelectedRange(NSRange(location: start, length: selection.length > 0 ? formatted.utf16.count : 0))
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = String(localized: "batch.invalid_json", defaultValue: "Select valid JSON or open a JSON document.")
            alert.runModal()
        }
    }

    @objc func appendToNote() {
        guard let coordinator = editorCoordinator, let view = coordinator.activeTextView(),
              view.selectedRange().length > 0 else { return }
        let text = (view.string as NSString).substring(with: view.selectedRange())
        let notes = coordinator.appendTargets
        guard !notes.isEmpty else { return }
        let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26))
        for (index, note) in notes.enumerated() {
            menu.menu?.addItem(withTitle: "\(index + 1). \(note.name)", action: nil, keyEquivalent: "")
        }
        menu.selectItem(at: 0)
        let alert = NSAlert()
        alert.messageText = String(localized: "batch.append", defaultValue: "Append to note…")
        alert.accessoryView = menu
        alert.addButton(withTitle: String(localized: "batch.apply", defaultValue: "Apply"))
        alert.addButton(withTitle: String(localized: "alert.save_changes.cancel", defaultValue: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn, notes.indices.contains(menu.indexOfSelectedItem) else { return }
        coordinator.append(text, to: notes[menu.indexOfSelectedItem].id)
    }

    @objc func goToAction() { presentSearch(.all) }
    @objc func goToHeading() { presentSearch(.headings) }
    @objc func goToLine() { presentSearch(.line) }
    @objc func globalSearchAction() { presentSearch(.text) }

    private func presentSearch(_ scope: SearchQuery.Scope) {
        guard let window = editorWindow, let coordinator = editorCoordinator else { return }
        if !window.isVisible { showItsypad() }
        if FileTreeStore.shared.rootURL == nil { FileTreeStore.shared.restoreFolder() }
        if globalSearchController == nil {
            let picker = GlobalSearchController()
            picker.navigationProvider = { [weak coordinator] in coordinator?.navigationTabs() ?? ([], nil) }
            picker.onNavigate = { [weak coordinator] target in coordinator?.navigate(to: target) }
            globalSearchController = picker
        }
        globalSearchController?.toggle(over: window, scope: scope)
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Tab switcher menu — rebuild dynamically each time it opens
        if let toolbarItem = editorWindow?.toolbar?.items.first(where: { $0.itemIdentifier == .tabSwitcher }) as? NSMenuToolbarItem,
           menu === toolbarItem.menu {
            updateTabSwitcherMenu(menu)
            return
        }

        guard menu === recentFilesMenu else { return }
        menu.removeAllItems()

        let recentURLs = NSDocumentController.shared.recentDocumentURLs
        if recentURLs.isEmpty {
            let emptyItem = NSMenuItem(title: String(localized: "statusbar.no_recent_files", defaultValue: "No recent files"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
            return
        }

        for url in recentURLs {
            let item = NSMenuItem(title: url.path, action: #selector(openRecentFile(_:)), keyEquivalent: "")
            item.target = self
            item.toolTip = url.path
            item.representedObject = url
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let clearItem = NSMenuItem(title: String(localized: "statusbar.clear_menu", defaultValue: "Clear menu"), action: #selector(clearRecentFiles), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)
    }

    @objc private func openRecentFile(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        showWindowAndOpen(url: url)
    }

    @objc private func clearRecentFiles() {
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    private static func characterForKeyCode(_ keyCode: UInt16) -> String? {
        let map: [UInt16: String] = [
            0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x",
            8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r",
            16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
            23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l",
            38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/",
            45: "n", 46: "m", 47: ".",
        ]
        return map[keyCode]
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if [#selector(editMatches), #selector(editLines), #selector(formatJSON), #selector(appendToNote)].contains(where: { $0 == menuItem.action }) {
            guard let coordinator = editorCoordinator, coordinator.markdownMode != .document,
                  let view = coordinator.activeTextView(), !view.hasMarkedText(), editorWindow?.attachedSheet == nil else { return false }
            let selection = view.selectedRange()
            if menuItem.action == #selector(appendToNote) {
                return selection.length > 0 && !coordinator.appendTargets.isEmpty
            }
            if menuItem.action == #selector(editMatches), selection.length == 0 {
                return BatchEdit.wordRange(in: view.string as NSString, at: selection.location) != nil
            }
            return true
        }
        if menuItem.action == #selector(toggleFocusMode) {
            menuItem.state = SettingsStore.shared.focusMode ? .on : .off
        }
        if menuItem.action == #selector(toggleLineNumbers) {
            menuItem.state = SettingsStore.shared.showLineNumbers ? .on : .off
        }
        if menuItem.action == #selector(toggleWordWrap) {
            menuItem.state = SettingsStore.shared.wordWrap ? .on : .off
        }
        if menuItem.action == #selector(togglePin) {
            menuItem.state = isPinned ? .on : .off
        }
        if menuItem.action == #selector(toggleFileBrowser) {
            menuItem.state = fileBrowserSplitVC?.isSidebarVisible == true ? .on : .off
        }
        if menuItem.action == #selector(togglePreviewAction) || menuItem.action == #selector(chooseMarkdownMode(_:)) {
            let mode = menuItem.representedObject as? MarkdownMode ?? .split
            let current = editorCoordinator?.markdownToolbarMode
            menuItem.state = current == mode ? .on : .off
            return current != nil
        }
        if editorCoordinator?.markdownMode == .document,
           [#selector(toggleChecklistAction), #selector(indentAction), #selector(outdentAction),
            #selector(moveLineUpAction), #selector(moveLineDownAction)].contains(where: { $0 == menuItem.action }) {
            return false
        }
        return true
    }

}
