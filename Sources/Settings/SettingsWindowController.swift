import AppKit
import SwiftUI

enum SettingsStyle {
    static let sidebarWidth: CGFloat = 232
    static let contentWidth: CGFloat = 548
    static let defaultSize = NSSize(width: sidebarWidth + contentWidth, height: 640)
}

/// The split view gives AppKit the boundary for the toolbar title and navigation.
final class SettingsWindowController: NSWindowController, NSToolbarDelegate {
    private static let navigationItem = NSToolbarItem.Identifier("SettingsNavigation")
    private let split = SettingsSplitViewController()
    private var navigationButtons: NSToolbarItemGroup?
    private(set) var history = SettingsNavigationHistory(current: .general)

    init() {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SettingsStyle.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.isReleasedWhenClosed = false
        window.contentViewController = split

        let toolbar = NSToolbar(identifier: "SettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbarStyle = .unified
        window.toolbar = toolbar
        window.setContentSize(SettingsStyle.defaultSize)
        window.contentMinSize = NSSize(width: SettingsStyle.defaultSize.width, height: 350)
        window.contentMaxSize = NSSize(width: SettingsStyle.defaultSize.width, height: CGFloat.greatestFiniteMagnitude)
        window.center()

        split.sidebar.onSelect = { [weak self] section in self?.open(section) }
        showCurrentSection()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        SettingsStore.shared.syncLaunchAtLoginStatus()
        super.showWindow(sender)
        NSApp.activate(ignoringOtherApps: true)
    }

    func open(_ section: SettingsSection) {
        guard section != history.current else { return }
        history.visit(section)
        showCurrentSection()
    }

    private func showCurrentSection() {
        let section = history.current
        split.show(section)
        window?.title = section.title
        let title = String(localized: "settings.title", defaultValue: "Itsypad settings")
        window?.setAccessibilityTitle("\(title) – \(section.title)")
        navigationButtons?.subitems[0].isEnabled = history.canGoBack
        navigationButtons?.subitems[1].isEnabled = history.canGoForward
    }

    // MARK: - Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebarTrackingSeparator, Self.navigationItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard itemIdentifier == Self.navigationItem else { return nil }

        let labels = [
            String(localized: "common.back", defaultValue: "Back"),
            String(localized: "common.forward", defaultValue: "Forward")
        ]
        let images = zip(["chevron.left", "chevron.right"], labels).compactMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: $1)
        }
        let group = NSToolbarItemGroup(
            itemIdentifier: itemIdentifier,
            images: images,
            selectionMode: .momentary,
            labels: ["", ""], // never shown, but they'd widen the buttons
            target: self,
            action: #selector(navigate(_:))
        )
        group.isNavigational = true
        // Navigation history controls which directions are available.
        group.autovalidates = false
        for (item, label) in zip(group.subitems, labels) {
            item.autovalidates = false
            item.toolTip = label
        }
        navigationButtons = group
        return group
    }

    @objc private func navigate(_ sender: NSToolbarItemGroup) {
        switch sender.selectedIndex {
        case 0: history.goBack()
        case 1: history.goForward()
        default: return
        }
        showCurrentSection()
    }
}

private final class SettingsSplitViewController: NSSplitViewController {
    let sidebar = SettingsSidebarViewController()
    private let content = NSHostingController(rootView: SettingsView(section: .general))

    override func viewDidLoad() {
        super.viewDidLoad()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = SettingsStyle.sidebarWidth
        sidebarItem.maximumThickness = SettingsStyle.sidebarWidth
        addSplitViewItem(sidebarItem)

        content.sizingOptions = []
        let pane = NSSplitViewItem(viewController: content)
        pane.minimumThickness = SettingsStyle.contentWidth
        pane.maximumThickness = SettingsStyle.contentWidth
        pane.titlebarSeparatorStyle = .none
        addSplitViewItem(pane)
    }

    func show(_ section: SettingsSection) {
        sidebar.select(section)
        if section != content.rootView.section {
            content.rootView = SettingsView(section: section)
        }
    }

    override func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {
        .zero
    }
}
