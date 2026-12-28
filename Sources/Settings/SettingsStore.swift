import Cocoa
import ServiceManagement

extension Notification.Name {
    static let settingsChanged = Notification.Name("settingsChanged")
}

class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private var isLoading = true
    let defaults: UserDefaults

    @Published private(set) var launchAtLogin = false

    func setLaunchAtLogin(_ enabled: Bool) {
        if enabled {
            try? SMAppService.mainApp.register()
        } else {
            try? SMAppService.mainApp.unregister()
        }
        syncLaunchAtLoginStatus()
    }

    @Published var startHiddenAtLogin: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(startHiddenAtLogin, forKey: "startHiddenAtLogin")
        }
    }

    @Published var shortcut: String = "" {
        didSet {
            guard !isLoading else { return }
            defaults.set(shortcut, forKey: shortcutKey)
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var shortcutKeys: ShortcutKeys? = nil {
        didSet {
            guard !isLoading else { return }
            if let keys = shortcutKeys, let data = try? JSONEncoder().encode(keys) {
                defaults.set(data, forKey: shortcutKeysKey)
            } else {
                defaults.removeObject(forKey: shortcutKeysKey)
            }
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var editorFontName: String = "System Mono" {
        didSet {
            guard !isLoading else { return }
            defaults.set(editorFontName, forKey: "editorFontName")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var editorFontSize: Double = 14 {
        didSet {
            guard !isLoading else { return }
            defaults.set(editorFontSize, forKey: "editorFontSize")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var appearanceOverride: String = "system" {
        didSet {
            guard !isLoading else { return }
            defaults.set(appearanceOverride, forKey: "appearanceOverride")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var syntaxTheme: String = "itsypad" {
        didSet {
            guard !isLoading else { return }
            defaults.set(syntaxTheme, forKey: "syntaxTheme")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var showInDock: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(showInDock, forKey: "showInDock")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var showInMenuBar: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(showInMenuBar, forKey: "showInMenuBar")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var newTabOnLaunch: Bool = false {
        didSet {
            guard !isLoading else { return }
            defaults.set(newTabOnLaunch, forKey: "newTabOnLaunch")
        }
    }

    @Published var markdownDefault: MarkdownMode = .document {
        didSet {
            guard !isLoading else { return }
            defaults.set(markdownDefault.rawValue, forKey: "markdownDefault")
        }
    }

    @Published var focusMode = false
    @Published var focusWidth = 680 {
        didSet { if !isLoading { defaults.set(focusWidth, forKey: "focusWidth") } }
    }

    @Published var markdownWidth = 0 {
        didSet {
            guard !isLoading else { return }
            defaults.set(markdownWidth, forKey: "markdownWidth")
        }
    }

    @Published var markdownBreaks = false {
        didSet {
            guard !isLoading else { return }
            defaults.set(markdownBreaks, forKey: "markdownBreaks")
        }
    }

    @Published var showLineNumbers: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(showLineNumbers, forKey: "showLineNumbers")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var highlightCurrentLine: Bool = false {
        didSet {
            guard !isLoading else { return }
            defaults.set(highlightCurrentLine, forKey: "highlightCurrentLine")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var indentUsingSpaces: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(indentUsingSpaces, forKey: "indentUsingSpaces")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var tabWidth: Int = 4 {
        didSet {
            guard !isLoading else { return }
            defaults.set(tabWidth, forKey: "tabWidth")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var wordWrap: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(wordWrap, forKey: "wordWrap")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var bulletListsEnabled: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(bulletListsEnabled, forKey: "bulletListsEnabled")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var numberedListsEnabled: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(numberedListsEnabled, forKey: "numberedListsEnabled")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var checklistsEnabled: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(checklistsEnabled, forKey: "checklistsEnabled")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var clickableLinks: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(clickableLinks, forKey: "clickableLinks")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var spellChecking: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(spellChecking, forKey: "spellChecking")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var lineSpacing: Double = 1.0 {
        didSet {
            guard !isLoading else { return }
            defaults.set(lineSpacing, forKey: "lineSpacing")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var letterSpacing: Double = 0.0 {
        didSet {
            guard !isLoading else { return }
            defaults.set(letterSpacing, forKey: "letterSpacing")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var icloudSync: Bool = false

    func setICloudSync(_ enabled: Bool) {
        icloudSync = enabled
        defaults.set(enabled, forKey: "icloudSync")
        defaults.synchronize()
        if enabled {
            CloudSyncEngine.shared.start()
        } else {
            CloudSyncEngine.shared.stop()
        }
        NotificationCenter.default.post(name: .settingsChanged, object: nil)
    }

    @Published var clipboardEnabled: Bool = true {
        didSet {
            guard !isLoading else { return }
            defaults.set(clipboardEnabled, forKey: "clipboardEnabled")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var clipboardShortcut: String = "" {
        didSet {
            guard !isLoading else { return }
            defaults.set(clipboardShortcut, forKey: "clipboardShortcut")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var clipboardShortcutKeys: ShortcutKeys? = nil {
        didSet {
            guard !isLoading else { return }
            if let keys = clipboardShortcutKeys, let data = try? JSONEncoder().encode(keys) {
                defaults.set(data, forKey: "clipboardShortcutKeys")
            } else {
                defaults.removeObject(forKey: "clipboardShortcutKeys")
            }
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var clipboardViewMode: String = "grid" {
        didSet {
            guard !isLoading else { return }
            defaults.set(clipboardViewMode, forKey: "clipboardViewMode")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var clipboardPreviewLines: Int = 5 {
        didSet {
            guard !isLoading else { return }
            defaults.set(clipboardPreviewLines, forKey: "clipboardPreviewLines")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var clipboardFontSize: Double = 11 {
        didSet {
            guard !isLoading else { return }
            defaults.set(clipboardFontSize, forKey: "clipboardFontSize")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    @Published var clipboardClickAction: String = "copy" {
        didSet {
            guard !isLoading else { return }
            defaults.set(clipboardClickAction, forKey: "clipboardClickAction")
        }
    }

    @Published var clipboardMaxMB = 0 {
        didSet { if !isLoading { defaults.set(clipboardMaxMB, forKey: "clipboardMaxMB") } }
    }

    @Published var clipboardExcludedApps: [String] = [] {
        didSet { if !isLoading { defaults.set(clipboardExcludedApps, forKey: "clipboardExcludedApps") } }
    }

    @Published var clipboardAutoDelete: String = "never" {
        didSet {
            guard !isLoading else { return }
            defaults.set(clipboardAutoDelete, forKey: "clipboardAutoDelete")
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }

    var indentString: String {
        indentUsingSpaces ? String(repeating: " ", count: tabWidth) : "\t"
    }

    var editorFont: NSFont {
        if editorFontName == "System Mono" {
            return NSFont.monospacedSystemFont(ofSize: CGFloat(editorFontSize), weight: .regular)
        }
        return NSFont(name: editorFontName, size: CGFloat(editorFontSize))
            ?? NSFont.monospacedSystemFont(ofSize: CGFloat(editorFontSize), weight: .regular)
    }

    static let availableFonts: [(name: String, displayName: String)] = {
        var fonts: [(String, String)] = [("System Mono", "System mono")]
        let monoFamilies = NSFontManager.shared.availableFontFamilies.filter { family in
            guard let font = NSFont(name: family, size: 13) else { return false }
            return font.isFixedPitch || family.lowercased().contains("mono") || family.lowercased().contains("code")
        }
        for family in monoFamilies.sorted() {
            fonts.append((family, family))
        }
        return fonts
    }()

    private let shortcutKey = "shortcut"
    private let shortcutKeysKey = "shortcutKeys"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        loadSettings()
        syncLaunchAtLoginStatus()
        isLoading = false
    }

    func syncLaunchAtLoginStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func loadSettings() {
        shortcut = defaults.string(forKey: shortcutKey) ?? "⌥⌥⌥ L"
        editorFontName = defaults.string(forKey: "editorFontName") ?? "System Mono"
        let savedSize = defaults.double(forKey: "editorFontSize")
        editorFontSize = savedSize > 0 ? savedSize : 14
        appearanceOverride = defaults.string(forKey: "appearanceOverride") ?? "system"
        let savedTheme = defaults.string(forKey: "syntaxTheme") ?? "itsypad"
        syntaxTheme = SyntaxThemeRegistry.themes.contains(where: { $0.id == savedTheme }) ? savedTheme : "itsypad"
        showInDock = defaults.object(forKey: "showInDock") as? Bool ?? true
        showInMenuBar = defaults.object(forKey: "showInMenuBar") as? Bool ?? true
        if !showInDock && !showInMenuBar { showInMenuBar = true }
        startHiddenAtLogin = defaults.object(forKey: "startHiddenAtLogin") as? Bool ?? true
        newTabOnLaunch = defaults.bool(forKey: "newTabOnLaunch")
        showLineNumbers = defaults.object(forKey: "showLineNumbers") as? Bool ?? true
        highlightCurrentLine = defaults.bool(forKey: "highlightCurrentLine")
        indentUsingSpaces = defaults.object(forKey: "indentUsingSpaces") as? Bool ?? true
        let savedTabWidth = defaults.integer(forKey: "tabWidth")
        tabWidth = savedTabWidth > 0 ? savedTabWidth : 4
        wordWrap = defaults.object(forKey: "wordWrap") as? Bool ?? true
        markdownDefault = MarkdownMode(rawValue: defaults.string(forKey: "markdownDefault") ?? "") ?? .document
        markdownWidth = defaults.integer(forKey: "markdownWidth")
        focusWidth = defaults.object(forKey: "focusWidth") as? Int ?? 680
        markdownBreaks = defaults.bool(forKey: "markdownBreaks")
        bulletListsEnabled = defaults.object(forKey: "bulletListsEnabled") as? Bool ?? true
        numberedListsEnabled = defaults.object(forKey: "numberedListsEnabled") as? Bool ?? true
        checklistsEnabled = defaults.object(forKey: "checklistsEnabled") as? Bool ?? true
        clickableLinks = defaults.object(forKey: "clickableLinks") as? Bool ?? true
        spellChecking = defaults.object(forKey: "spellChecking") as? Bool ?? true
        let savedLineSpacing = defaults.double(forKey: "lineSpacing")
        lineSpacing = savedLineSpacing > 0 ? savedLineSpacing : 1.0
        letterSpacing = defaults.double(forKey: "letterSpacing")
        icloudSync = defaults.object(forKey: "icloudSync") as? Bool ?? true
        clipboardEnabled = defaults.object(forKey: "clipboardEnabled") as? Bool ?? true
        if let data = defaults.data(forKey: shortcutKeysKey),
           let keys = try? JSONDecoder().decode(ShortcutKeys.self, from: data) {
            shortcutKeys = keys
        } else if shortcut.isEmpty {
            // User deliberately cleared the shortcut – don't restore default
            shortcutKeys = nil
        } else {
            shortcutKeys = ShortcutKeys(modifiers: 0, keyCode: 0, isTripleTap: true, tapModifier: "left-option")
        }

        clipboardShortcut = defaults.string(forKey: "clipboardShortcut") ?? ""
        if let data = defaults.data(forKey: "clipboardShortcutKeys"),
           let keys = try? JSONDecoder().decode(ShortcutKeys.self, from: data) {
            clipboardShortcutKeys = keys
        }

        clipboardViewMode = defaults.string(forKey: "clipboardViewMode") ?? "grid"
        let savedPreviewLines = defaults.integer(forKey: "clipboardPreviewLines")
        clipboardPreviewLines = savedPreviewLines > 0 ? savedPreviewLines : 5
        let savedClipboardFontSize = defaults.double(forKey: "clipboardFontSize")
        clipboardFontSize = savedClipboardFontSize > 0 ? savedClipboardFontSize : 11
        clipboardClickAction = defaults.string(forKey: "clipboardClickAction") ?? "copy"
        clipboardAutoDelete = defaults.string(forKey: "clipboardAutoDelete") ?? "never"
        clipboardMaxMB = defaults.integer(forKey: "clipboardMaxMB")
        clipboardExcludedApps = defaults.stringArray(forKey: "clipboardExcludedApps") ?? []
    }
}
