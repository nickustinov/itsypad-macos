import Cocoa

struct TabData: Identifiable, Equatable {
    let id: UUID
    var name: String
    var content: String
    var language: String
    var fileURL: URL?
    var bookmark: Data?
    var languageLocked: Bool
    var isDirty: Bool
    var isPinned: Bool
    // View state belongs to this Mac. Changing modes never edits the synced note.
    var markdownMode: MarkdownMode?
    var markdownAnchor: Int?
    var cursorPosition: Int
    var lastModified: Date

    init(
        id: UUID = UUID(),
        name: String = String(localized: "tab.untitled", defaultValue: "Untitled"),
        content: String = "",
        language: String = "plain",
        fileURL: URL? = nil,
        bookmark: Data? = nil,
        languageLocked: Bool = false,
        isDirty: Bool = false,
        isPinned: Bool = false,
        cursorPosition: Int = 0,
        lastModified: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.content = content
        self.language = language
        self.fileURL = fileURL
        self.bookmark = bookmark
        self.languageLocked = languageLocked
        self.isDirty = isDirty
        self.isPinned = isPinned
        self.cursorPosition = cursorPosition
        self.lastModified = lastModified
    }
}

extension TabData: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        content = try c.decode(String.self, forKey: .content)
        language = try c.decode(String.self, forKey: .language)
        fileURL = try c.decodeIfPresent(URL.self, forKey: .fileURL)
        bookmark = try c.decodeIfPresent(Data.self, forKey: .bookmark)
        languageLocked = try c.decode(Bool.self, forKey: .languageLocked)
        isDirty = try c.decodeIfPresent(Bool.self, forKey: .isDirty) ?? false
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        markdownMode = try c.decodeIfPresent(MarkdownMode.self, forKey: .markdownMode)
        markdownAnchor = try c.decodeIfPresent(Int.self, forKey: .markdownAnchor)
        cursorPosition = try c.decode(Int.self, forKey: .cursorPosition)
        lastModified = try c.decodeIfPresent(Date.self, forKey: .lastModified) ?? .distantPast
    }
}

class TabStore: ObservableObject {
    static let shared = TabStore(cloud: CloudSyncEngine.shared)
    private let cloud: CloudChangeRecorder?

    @Published var tabs: [TabData] = []
    @Published var selectedTabID: UUID?
    @Published var lastICloudSync: Date?
    private(set) var savedLayout: LayoutNode?
    var currentLayout: LayoutNode?

    private var saveDebounceWork: DispatchWorkItem?
    private var languageDetectWork: [UUID: DispatchWorkItem] = [:]
    private let sessionFile: JSONFile<SessionData>
    private var kvsMigration: KVSMigration?

    var selectedTab: TabData? {
        tabs.first { $0.id == selectedTabID }
    }

    init(sessionURL: URL? = nil, cloud: CloudChangeRecorder? = nil) {
        self.cloud = cloud
        if let sessionURL {
            sessionFile = JSONFile(sessionURL)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let itsypadDir = appSupport.appendingPathComponent("Itsypad")
            try? FileManager.default.createDirectory(at: itsypadDir, withIntermediateDirectories: true)
            sessionFile = JSONFile(itsypadDir.appendingPathComponent("session.json"))
        }

        let isFirstLaunch = !FileManager.default.fileExists(atPath: sessionFile.url.path)

        // Only the app's own session may import legacy notes.
        if sessionURL == nil { TabStore.migrateLegacyData(to: sessionFile.url) }
        restoreSession()
        if sessionURL == nil {
            kvsMigration = KVSMigration(flagKey: "kvsTabsMigrated", key: "tabs", deletedKey: "deletedTabIDs") { [weak self] data in
                guard let self else { throw CancellationError() }
                try self.importKVSTabs(data)
            }
        }

        if tabs.isEmpty {
            if isFirstLaunch {
                addWelcomeTab()
            } else {
                addNewTab()
            }
        }
    }

    // MARK: - Tab operations

    func addNewTab() {
        let tab = TabData()
        tabs.append(tab)
        selectedTabID = tab.id
        cloud?.recordChanged(tab.id)
        scheduleSave()
    }

    static var welcomeContent: String {
        String(localized: "welcome.content", defaultValue: """
        # Welcome to Itsypad

        A tiny, fast scratchpad that lives in your menu bar.

        Here's what you can do:

        - [x] Download Itsypad
        - [ ] Write notes, ideas, code snippets
        - [ ] Use automatic checklists, bullet and numbered lists
        - [ ] Split the editor into multiple panes
        - [ ] Browse clipboard history
        - [ ] Try Itsypad for iOS
        - [ ] Sync tabs across devices with iCloud
        - [ ] Switch between themes in settings

        Happy writing! Close this tab whenever you're ready to start.
        """)
    }

    func addWelcomeTab() {
        let tab = TabData(
            name: String(localized: "welcome.tab_name", defaultValue: "Welcome to Itsypad"),
            content: Self.welcomeContent,
            language: "markdown"
        )
        tabs.append(tab)
        selectedTabID = tab.id
        scheduleSave()
    }

    /// Tabs whose fileURL this process called startAccessingSecurityScopedResource
    /// on. Stopping a scope that was never started is a documented programmer
    /// error and can prematurely release access shared with another tab.
    private var scopedAccessTabIDs: Set<UUID> = []

    func adoptScopedAccess(id: UUID) {
        scopedAccessTabIDs.insert(id)
    }

    func closeTab(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        languageDetectWork.removeValue(forKey: id)?.cancel()
        let isScratch = tabs[index].fileURL == nil
        if scopedAccessTabIDs.remove(id) != nil, let url = tabs[index].fileURL {
            url.stopAccessingSecurityScopedResource()
        }
        if isScratch {
            cloud?.recordDeleted(id)
        }
        tabs.remove(at: index)

        if selectedTabID == id {
            if tabs.isEmpty {
                addNewTab()
            } else {
                let newIndex = min(index, tabs.count - 1)
                selectedTabID = tabs[newIndex].id
            }
        }
        scheduleSave()
    }

    func updateContent(id: UUID, content: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        guard !tabs[index].content.utf8.elementsEqual(content.utf8) else { return }

        // Batch mutations into a single array setter to fire @Published once
        var tab = tabs[index]
        tab.content = content
        // Scratch tab emptied back to its initial state has no real changes to preserve.
        tab.isDirty = !(tab.fileURL == nil && content.isEmpty)
        tab.lastModified = Date()

        // Auto-name from first line when no file
        if tab.fileURL == nil {
            let firstLine = content.prefix(while: { !$0.isNewline })
            let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let newName = trimmed.isEmpty ? String(localized: "tab.untitled", defaultValue: "Untitled") : String(trimmed.prefix(30))
            tab.name = newName
        }

        tabs[index] = tab

        // Auto-detect language if not locked (debounced to avoid per-keystroke cost)
        if !tab.languageLocked && tab.markdownMode != .document {
            scheduleLanguageDetection(id: tab.id)
        }

        if tab.fileURL == nil {
            cloud?.recordChanged(id)
        }

        scheduleSave()
    }

    /// Fires when auto-detection changes a tab's language: (tabID, newLanguage).
    var onLanguageDetected: ((UUID, String) -> Void)?

    private func scheduleLanguageDetection(id: UUID) {
        languageDetectWork[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.languageDetectWork.removeValue(forKey: id)
            self?.detectLanguage(id: id)
        }
        languageDetectWork[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    private func detectLanguage(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs[index]
        guard !tab.languageLocked, tab.markdownMode != .document else { return }
        let result = LanguageDetector.shared.detect(text: tab.content, name: tab.name, fileURL: tab.fileURL)
        guard result.lang != tab.language, result.confidence > 0 || result.lang == "plain" else { return }
        tabs[index].language = result.lang
        if result.lang != "markdown" { tabs[index].markdownMode = nil }
        onLanguageDetected?(id, result.lang)
        scheduleSave()
    }

    func updateLanguage(id: UUID, language: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].language = language
        if language != "markdown" { tabs[index].markdownMode = nil }
        tabs[index].languageLocked = true
        tabs[index].lastModified = Date()
        if tabs[index].fileURL == nil {
            cloud?.recordChanged(id)
        }
        scheduleSave()
    }

    func unlockLanguage(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].languageLocked = false
        tabs[index].lastModified = Date()
        // Turning off Force plain text is an explicit action. Restore Markdown
        // controls immediately, without waiting for the typing debounce.
        detectLanguage(id: id)
        scheduleSave()
    }

    /// Kept outside the @Published tabs array – the caret moves on every
    /// keystroke and mutating tabs would notify every TabStore observer each
    /// time. Merged into the persisted session by saveSession.
    private var cursorPositions: [UUID: Int] = [:]

    func updateCursorPosition(id: UUID, position: Int) {
        cursorPositions[id] = position
    }

    func cursorPosition(for id: UUID) -> Int {
        cursorPositions[id] ?? tabs.first { $0.id == id }?.cursorPosition ?? 0
    }

    // MARK: - File operations

    /// Returns true only when the content actually reached disk – callers
    /// (e.g. the close-confirmation flow) must not destroy the tab otherwise.
    @discardableResult
    func saveFile(id: UUID) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return false }

        if let fileURL = tabs[index].fileURL {
            do {
                try tabs[index].content.write(to: fileURL, atomically: true, encoding: .utf8)
                tabs[index].isDirty = false
                scheduleSave()
                return true
            } catch {
                NSLog("Failed to save file: \(error)")
                presentSaveError(error, name: tabs[index].name)
                return false
            }
        } else {
            return saveFileAs(id: id)
        }
    }

    /// Returns true only on a completed save; false on cancel or write failure.
    @discardableResult
    func saveFileAs(id: UUID) -> Bool {
        saveFileAs(id: id, onConflict: { url in
            let message = String(localized: "alert.file_save.already_open", defaultValue: "This file is open in another tab. Close that tab or choose a different name.")
            presentSaveError(CocoaError(.fileWriteFileExists, userInfo: [NSLocalizedDescriptionKey: message]), name: url.lastPathComponent)
        }) { name in
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            panel.canCreateDirectories = true
            return panel.runModal() == .OK ? panel.url : nil
        }
    }

    func tabForFile(_ url: URL, excluding id: UUID? = nil) -> TabData? {
        let destination = url.standardizedFileURL.resolvingSymlinksInPath()
        let identifier = try? destination.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        return tabs.first { tab in
            guard tab.id != id, let file = tab.fileURL else { return false }
            if file.standardizedFileURL.resolvingSymlinksInPath().path == destination.path { return true }
            guard let identifier, let other = try? file.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            else { return false }
            return identifier.isEqual(other)
        }
    }

    func saveFileAs(id: UUID, onConflict: (URL) -> Void = { _ in }, chooseURL: (String) -> URL?) -> Bool {
        // Sync can move or close the tab while the save panel runs its modal loop.
        guard let name = tabs.first(where: { $0.id == id })?.name,
              let url = chooseURL(name),
              let index = tabs.firstIndex(where: { $0.id == id }) else { return false }
        if tabForFile(url, excluding: id) != nil {
            onConflict(url)
            return false
        }

        do {
            try tabs[index].content.write(to: url, atomically: true, encoding: .utf8)
            if let previous = tabs[index].fileURL, previous != url, scopedAccessTabIDs.remove(id) != nil {
                previous.stopAccessingSecurityScopedResource()
            }
            tabs[index].fileURL = url
            tabs[index].name = url.lastPathComponent
            tabs[index].isDirty = false
            tabs[index].bookmark = try? url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )

            if let lang = LanguageDetector.shared.detectFromExtension(name: url.lastPathComponent) {
                tabs[index].language = lang
                tabs[index].languageLocked = true
                if lang != "markdown" { tabs[index].markdownMode = nil }
            }

            scheduleSave()
            return true
        } catch {
            NSLog("Failed to save file: \(error)")
            presentSaveError(error, name: tabs[index].name)
            return false
        }
    }

    private func presentSaveError(_ error: Error, name: String) {
        let alert = NSAlert()
        alert.messageText = String(localized: "alert.file_save.title", defaultValue: "Can't save \"\(name)\"")
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .critical
        alert.runModal()
    }

    @discardableResult
    func openFile(url: URL) throws -> TabData {
        if let tab = tabForFile(url) {
            selectedTabID = tab.id
            return tab
        }

        // Do not change the selection or create a tab until decoding succeeds.
        let content = try Self.readText(url)
        let name = url.lastPathComponent
        let lang = LanguageDetector.shared.detectFromExtension(name: name)
            ?? LanguageDetector.shared.detect(text: content, name: name, fileURL: url).lang
        let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        var tab = TabData(name: name, content: content, language: lang, fileURL: url, bookmark: bookmark, languageLocked: true)
        if lang == "markdown" { tab.markdownMode = SettingsStore.shared.markdownDefault }
        tabs.append(tab)
        selectedTabID = tab.id
        scheduleSave()
        return tab
    }

    static func readText(_ url: URL) throws -> String {
        let text = try String(contentsOf: url, encoding: .utf8)
        guard !text.utf8.contains(0) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return text
    }
    func reloadFromDisk(id: UUID) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == id }),
              let fileURL = tabs[index].fileURL else { return false }

        do {
            var tab = tabs[index]
            tab.content = try Self.readText(fileURL)
            tab.isDirty = false
            tabs[index] = tab
            scheduleSave()
            return true
        } catch {
            NSLog("Failed to reload file from disk: \(error)")
            return false
        }
    }

    func moveTab(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex != destinationIndex,
              tabs.indices.contains(sourceIndex),
              destinationIndex >= 0, destinationIndex <= tabs.count else { return }
        let tab = tabs.remove(at: sourceIndex)
        let insertAt = destinationIndex > sourceIndex ? destinationIndex - 1 : destinationIndex
        tabs.insert(tab, at: insertAt)
        scheduleSave()
    }

    // MARK: - Cloud sync

    struct CloudMergeResult {
        var newTabIDs: [UUID] = []
        var updatedTabIDs: [UUID] = []
        var removedTabIDs: [UUID] = []
    }

    static let cloudTabsMerged = Notification.Name("cloudTabsMerged")

    func applyCloudTab(_ data: CloudTabRecord, serverWonConflict: Bool = false) {
        var result = CloudMergeResult()

        if let localIndex = tabs.firstIndex(where: { $0.id == data.id }) {
            // Save As keeps the scratch ID. Late scratch events must never touch a file.
            var tab = tabs[localIndex]
            guard tab.fileURL == nil, data.lastModified > tab.lastModified ||
                    (serverWonConflict && data.lastModified == tab.lastModified) else { return }
            let contentChanged = !tab.content.utf8.elementsEqual(data.content.utf8)
            if contentChanged || !tab.name.utf8.elementsEqual(data.name.utf8) || tab.language != data.language {
                result.updatedTabIDs.append(data.id)
            }
            if contentChanged {
                tab.content = data.content
                tab.isDirty = !data.content.isEmpty
            }
            tab.name = data.name
            if tab.language != data.language && data.language != "markdown" { tab.markdownMode = nil }
            tab.language = data.language
            tab.languageLocked = data.languageLocked
            // Even an identical revision must prevent a delayed older edit from winning.
            tab.lastModified = data.lastModified
            tabs[localIndex] = tab
        } else {
            let tab = TabData(
                id: data.id,
                name: data.name,
                content: data.content,
                language: data.language,
                languageLocked: data.languageLocked,
                isDirty: !data.content.isEmpty,
                lastModified: data.lastModified
            )
            tabs.append(tab)
            result.newTabIDs.append(data.id)
        }

        let changed = !result.newTabIDs.isEmpty || !result.updatedTabIDs.isEmpty
        lastICloudSync = Date()

        if changed {
            NotificationCenter.default.post(
                name: Self.cloudTabsMerged,
                object: self,
                userInfo: ["result": result]
            )
        }
        scheduleSave()
    }

    func removeCloudTab(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }), tabs[index].fileURL == nil else { return }

        var result = CloudMergeResult()
        result.removedTabIDs.append(id)
        tabs.remove(at: index)
        cursorPositions.removeValue(forKey: id)

        if tabs.isEmpty {
            addNewTab()
            result.newTabIDs.append(tabs[0].id)
        } else if selectedTabID == id {
            selectedTabID = tabs[min(index, tabs.count - 1)].id
        }

        lastICloudSync = Date()
        NotificationCenter.default.post(
            name: Self.cloudTabsMerged,
            object: self,
            userInfo: ["result": result]
        )
        scheduleSave()
    }

    // MARK: - KVS migration (v1.6.0 iCloud sync → App Store)

    func importKVSTabs(_ data: Data) throws {
        let legacy = try JSONDecoder().decode([TabData].self, from: data)
        guard !legacy.isEmpty else { return }
        let replace = Self.isPlaceholder(tabs) && !legacy.contains { $0.id == tabs.first?.id }
        let retained = replace ? [] : tabs
        var ids = Set(retained.map(\.id))
        let additions = legacy.filter { ids.insert($0.id).inserted }
        let merged = retained + additions
        let selected = replace ? merged.first?.id : selectedTabID ?? merged.first?.id
        try writeSession(merged, selected: selected)
        guard !additions.isEmpty else { return }

        // The observer can deliver the import after the editor has opened.
        let result = CloudMergeResult(newTabIDs: additions.map(\.id), removedTabIDs: replace ? tabs.map(\.id) : [])
        tabs = merged
        selectedTabID = selected
        for id in result.removedTabIDs { cloud?.recordDeleted(id) }
        for tab in additions where tab.fileURL == nil { cloud?.recordChanged(tab.id) }
        NotificationCenter.default.post(name: Self.cloudTabsMerged, object: self, userInfo: ["result": result])
    }

    // MARK: - Legacy data migration (non-sandboxed → sandboxed path)
    //
    // Background: versions up to 1.6.0 ran without App Sandbox, so session.json
    // lived at ~/Library/Application Support/Itsypad/session.json. Starting with
    // 1.8.0 we enabled App Sandbox for App Store distribution, which moves the
    // data directory into ~/Library/Containers/com.nickustinov.itsypad/Data/
    // Library/Application Support/Itsypad/session.json.
    //
    // Problem: users upgrading from ≤1.6.0 to 1.8.x lost all their tabs because
    // the sandboxed app couldn't see the old session.json at the non-sandboxed path.
    //
    // Solution: the direct-download build (itsypad-direct.entitlements) has a
    // temporary-exception entitlement granting read-write access to the old path
    // (com.apple.security.temporary-exception.files.home-relative-path.read-write).
    // On first launch, this method reads the old session.json, merges its tabs
    // into the new sandboxed session, and deletes the old file.
    //
    // Note: the App Store build does NOT have this entitlement (Apple would reject
    // it), so this migration only works for users upgrading the direct-download
    // version. App Store users coming from ≤1.6.0 are covered by the KVS migration
    // above (if they had iCloud sync enabled) or are out of luck (no local file
    // access from sandbox).
    //
    // Uses getpwuid() to find the real home directory because NSHomeDirectory()
    // returns the sandbox container path when sandboxed.

    private static func migrateLegacyData(to sandboxedURL: URL) {
        guard let pw = getpwuid(getuid()), let home = pw.pointee.pw_dir else { return }
        let realHome = String(cString: home)
        let oldDir = "\(realHome)/Library/Application Support/Itsypad"
        migrateLegacyData(from: URL(fileURLWithPath: "\(oldDir)/session.json"), to: sandboxedURL)
    }

    static func migrateLegacyData(from legacyURL: URL, to sandboxedURL: URL) {
        let fm = FileManager.default
        guard legacyURL.resolvingSymlinksInPath() != sandboxedURL.resolvingSymlinksInPath(),
              fm.fileExists(atPath: legacyURL.path) else { return }
        do {
            guard let legacy = try JSONFile<SessionData>(legacyURL).readIfPresent(),
                  !legacy.tabs.isEmpty else { return }
            let destination = JSONFile<SessionData>(sandboxedURL)
            let current = try destination.readIfPresent()
            let merged: SessionData
            if let current, !current.tabs.isEmpty, !isPlaceholder(current.tabs) {
                var ids = Set(current.tabs.map(\.id))
                let additions = legacy.tabs.filter { ids.insert($0.id).inserted }
                merged = SessionData(tabs: current.tabs + additions, selectedTabID: current.selectedTabID,
                                     layout: current.layout)
            } else {
                merged = legacy
            }
            try destination.write(merged)
            try fm.removeItem(at: legacyURL)
        } catch {
            NSLog("[Migration] Failed to migrate session.json: \(error)")
        }
    }

    private static func isPlaceholder(_ tabs: [TabData]) -> Bool {
        guard tabs.count == 1, let tab = tabs.first else { return false }
        return tab.fileURL == nil && tab.content.isEmpty && !tab.isDirty && !tab.isPinned
            && !tab.languageLocked && tab.markdownMode == nil
    }

    // MARK: - Session persistence

    func scheduleSave() {
        saveDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.saveSession()
        }
        saveDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    func saveSession() {
        saveDebounceWork?.cancel()
        saveDebounceWork = nil
        do {
            try writeSession(tabs, selected: selectedTabID)
        } catch {
            NSLog("Failed to save session: \(error)")
        }
    }

    private func writeSession(_ tabs: [TabData], selected: UUID?) throws {
        var snapshot = tabs
        for index in snapshot.indices {
            if let position = cursorPositions[snapshot[index].id] {
                snapshot[index].cursorPosition = position
            }
        }
        try sessionFile.write(SessionData(tabs: snapshot, selectedTabID: selected, layout: currentLayout))
    }

    private func restoreSession() {
        guard let session = sessionFile.restore() else { return }

        tabs = session.tabs
        selectedTabID = tabs.first(where: { $0.id == session.selectedTabID })?.id ?? tabs.first?.id
        savedLayout = session.layout
        currentLayout = session.layout

        // Resolve security-scoped bookmarks for file-backed tabs
        for index in tabs.indices {
            guard let bookmarkData = tabs[index].bookmark else { continue }
            var isStale = false
            guard let resolvedURL = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) else { continue }
            if resolvedURL.startAccessingSecurityScopedResource() {
                scopedAccessTabIDs.insert(tabs[index].id)
            }
            tabs[index].fileURL = resolvedURL
            if isStale {
                tabs[index].bookmark = try? resolvedURL.bookmarkData(
                    options: .withSecurityScope,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            }
        }

        // Re-detect language for unlocked tabs to fix stale detection
        for index in tabs.indices where !tabs[index].languageLocked && tabs[index].markdownMode != .document {
            let tab = tabs[index]
            let result = LanguageDetector.shared.detect(
                text: tab.content,
                name: tab.name,
                fileURL: tab.fileURL
            )
            if result.confidence > 0 {
                tabs[index].language = result.lang
            } else if result.lang == "plain" && tab.language != "plain" {
                tabs[index].language = "plain"
            }
        }
    }
}

struct SessionData: Codable {
    let tabs: [TabData]
    let selectedTabID: UUID?
    var layout: LayoutNode?
}

indirect enum LayoutNode: Codable, Equatable {
    case pane(PaneNodeData)
    case split(SplitNodeData)
}

struct PaneNodeData: Codable, Equatable {
    let tabIDs: [UUID]
    let selectedTabID: UUID?
    var hasClipboard: Bool

    init(tabIDs: [UUID], selectedTabID: UUID?, hasClipboard: Bool = false) {
        self.tabIDs = tabIDs
        self.selectedTabID = selectedTabID
        self.hasClipboard = hasClipboard
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tabIDs = try container.decode([UUID].self, forKey: .tabIDs)
        selectedTabID = try container.decodeIfPresent(UUID.self, forKey: .selectedTabID)
        hasClipboard = try container.decodeIfPresent(Bool.self, forKey: .hasClipboard) ?? false
    }
}

struct SplitNodeData: Codable, Equatable {
    let orientation: String
    let dividerPosition: Double
    let first: LayoutNode
    let second: LayoutNode
}
