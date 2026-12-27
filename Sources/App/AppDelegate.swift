import Bonsplit
import Cocoa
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

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSToolbarDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var editorWindow: NSPanel?
    private var editorCoordinator: EditorCoordinator?
    private var fileBrowserSplitVC: FileBrowserSplitViewController?
    private var settingsWindow: NSWindow?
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
    private var markdownObserver: Any?
    private var showMarkdownPreview = false
    private var pendingFileURLs: [URL] = []
    private var tabSwitchMonitor: Any?
    private var globalSearchController: GlobalSearchController?
    private var folderSearchController: GlobalSearchController?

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

        markdownObserver = NotificationCenter.default.addObserver(
            forName: EditorCoordinator.markdownStateChanged,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                let isMarkdown = notification.userInfo?["isMarkdown"] as? Bool ?? false
                let isPreviewing = notification.userInfo?["isPreviewing"] as? Bool ?? false
                self?.updateMarkdownToolbarItem(isMarkdown: isMarkdown, isPreviewing: isPreviewing)
            }
        }

        // Notifications during EditorCoordinator.init fire before the observer above is registered,
        // so check the initial state now.
        if let isMarkdown = editorCoordinator?.isCurrentTabMarkdown {
            updateMarkdownToolbarItem(isMarkdown: isMarkdown, isPreviewing: false)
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
        showWindowAndOpen(url: url)
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        for filename in filenames {
            let url = URL(fileURLWithPath: filename)
            showWindowAndOpen(url: url)
        }
        sender.reply(toOpenOrPrint: .success)
    }

    private func showWindowAndOpen(url: URL) {
        guard let window = editorWindow else {
            pendingFileURLs.append(url)
            return
        }
        windowWasVisible = true
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        updateDockVisibility()
        editorCoordinator?.openFile(url: url)
    }

    // MARK: - Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            button.image = makeMenuBarIcon()
            button.action = #selector(statusItemClicked(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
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
        let windowInFront = editorWindow.map { $0.isVisible && $0.isKeyWindow } ?? true
        if StatusItemClick.opensMenu(
            type: event?.type,
            modifiers: event?.modifierFlags ?? [],
            windowInFront: windowInFront
        ) {
            showMenu()
        } else {
            showItsypad()
        }
    }

    private func showMenu() {
        let menu = NSMenu()

        let windowIsActive = editorWindow?.isKeyWindow == true
        let toggleTitle = windowIsActive
            ? String(localized: "statusbar.hide", defaultValue: "Hide Itsypad")
            : String(localized: "statusbar.show", defaultValue: "Show Itsypad")
        let toggleIcon = windowIsActive ? "macwindow.badge.minus" : "macwindow"
        let showItem = NSMenuItem(title: toggleTitle, action: #selector(showItsypad), keyEquivalent: "")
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
            coordinator?.openFile(url: url)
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
        let theme = EditorTheme.current(for: SettingsStore.shared.appearanceOverride)
        editorWindow?.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)

        // Set window background to theme color so Bonsplit's tab bar picks it up
        let blendTarget: NSColor = theme.isDark ? .white : .black
        let tabBarBg = theme.background.blended(withFraction: 0.06, of: blendTarget) ?? theme.background
        editorWindow?.backgroundColor = tabBarBg
    }

    func toggleWindow() {
        guard let window = editorWindow else { return }

        if window.isKeyWindow {
            windowWasVisible = false
            window.orderOut(nil)
        } else {
            windowWasVisible = true
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        updateDockVisibility()
    }

    func toggleClipboard() {
        guard let window = editorWindow else { return }

        if window.isKeyWindow {
            windowWasVisible = false
            window.orderOut(nil)
        } else {
            windowWasVisible = true
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            editorCoordinator?.selectClipboardTab()
        }
        updateDockVisibility()
    }

    private func updateDockVisibility() {
        NSApp.setActivationPolicy(SettingsStore.shared.showInDock ? .regular : .accessory)
    }

    private func updateMenuBarVisibility() {
        statusItem.isVisible = SettingsStore.shared.showInMenuBar
    }

    // MARK: - NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        var items: [NSToolbarItem.Identifier] = [.fileBrowser, .newTab, .openFile, .saveFile, .flexibleSpace, .tabSwitcher, .space]
        if showMarkdownPreview {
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
        case .markdownPreview:
            let isPreviewing = currentSelectedTabID().flatMap { editorCoordinator?.isPreviewActive(for: $0) } ?? false
            item.image = NSImage(systemSymbolName: isPreviewing ? "rectangle.split.2x1.fill" : "rectangle.split.2x1", accessibilityDescription: String(localized: "toolbar.preview", defaultValue: "Preview"))
            item.label = String(localized: "toolbar.preview", defaultValue: "Preview")
            item.toolTip = String(localized: "toolbar.toggle_preview", defaultValue: "Toggle markdown preview (⇧⌘P)")
            item.target = self
            item.action = #selector(togglePreviewAction)
        case .findReplace:
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: String(localized: "toolbar.search", defaultValue: "Search"))
            item.label = String(localized: "toolbar.search", defaultValue: "Search")
            item.toolTip = String(localized: "toolbar.search_all_tabs", defaultValue: "Search all tabs (⇧⌘F)")
            item.target = self
            item.action = #selector(globalSearchAction)
        default:
            return nil
        }

        return item
    }

    // MARK: - Settings

    @objc func openSettings() {
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let settingsView = SettingsView()
        let hostingController = NSHostingController(rootView: settingsView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "settings.title", defaultValue: "Itsypad settings")
        window.contentViewController = hostingController
        window.isReleasedWhenClosed = false

        let toolbar = NSToolbar(identifier: "SettingsToolbar")
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        settingsWindow = window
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

    @objc private func showItsypad() {
        toggleWindow()
    }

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

    private func currentSelectedTabID() -> TabID? {
        guard let focusedPaneId = editorCoordinator?.controller.focusedPaneId else { return nil }
        return editorCoordinator?.controller.selectedTab(inPane: focusedPaneId)?.id
    }

    private func updateMarkdownToolbarItem(isMarkdown: Bool, isPreviewing: Bool) {
        guard let window = editorWindow else { return }

        if isMarkdown != showMarkdownPreview {
            showMarkdownPreview = isMarkdown
            let toolbar = NSToolbar(identifier: "EditorToolbar")
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            window.toolbar = toolbar
        } else if isMarkdown, let item = window.toolbar?.items.first(where: { $0.itemIdentifier == .markdownPreview }) {
            item.image = NSImage(
                systemSymbolName: isPreviewing ? "rectangle.split.2x1.fill" : "rectangle.split.2x1",
                accessibilityDescription: "Preview"
            )
        }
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

    @objc func globalSearchAction() {
        guard let window = editorWindow else { return }
        if !window.isVisible {
            windowWasVisible = true
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            updateDockVisibility()
        }

        let controller: GlobalSearchController
        if let existing = globalSearchController {
            controller = existing
        } else {
            controller = GlobalSearchController()
            controller.tabsProvider = {
                TabStore.shared.tabs.map { GlobalSearch.Source(id: $0.id, name: $0.name, content: $0.content) }
            }
            controller.onReveal = { [weak self] tabID, range in
                self?.editorCoordinator?.revealMatch(tabStoreID: tabID, range: range)
            }
            globalSearchController = controller
        }
        controller.toggle(over: window)
    }

    @objc func folderSearchAction() {
        guard let window = editorWindow, let root = FileTreeStore.shared.rootURL else { return }
        let controller: GlobalSearchController
        if let existing = folderSearchController {
            controller = existing
        } else {
            controller = GlobalSearchController()
            folderSearchController = controller
        }
        // The folder may have changed since the controller was created.
        controller.onOpenFile = { [weak self] url in
            guard FileTreeStore.shared.rootURL == root else {
                NSLog("[FolderSearch] The open folder changed before the file was selected")
                return
            }
            self?.fileBrowserSplitVC?.openFile(url)
        }
        controller.toggleFolderSearch(over: window, root: root)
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
        if menuItem.action == #selector(folderSearchAction) {
            return editorWindow?.isVisible == true && FileTreeStore.shared.rootURL != nil
        }
        if menuItem.action == #selector(togglePreviewAction) {
            let isMarkdown = editorCoordinator?.isCurrentTabMarkdown ?? false
            if isMarkdown, let tabID = currentSelectedTabID() {
                menuItem.state = editorCoordinator?.isPreviewActive(for: tabID) ?? false ? .on : .off
            } else {
                menuItem.state = .off
            }
            return isMarkdown
        }
        return true
    }

}
