import AppKit
import XCTest
@testable import ItsypadCore

final class TabStoreTests: XCTestCase {
    private var store: TabStore!
    private var tempURL: URL!

    override func setUp() {
        super.setUp()
        tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        store = TabStore(sessionURL: tempURL)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempURL)
        store = nil
        super.tearDown()
    }

    // MARK: - Init

    @MainActor
    func testStabilityCloudUpdateKeepsLiveMarkdownPosition() throws {
        var note = TabData(content: "# Heading\n\nA longer paragraph", language: "markdown")
        note.markdownMode = .document
        note.markdownAnchor = 1
        store.tabs = [note]
        store.selectedTabID = note.id
        let editor = EditorCoordinator(tabStore: store)
        let id = try XCTUnwrap(editor.tabListForMenu().first?.tabID)
        let page = try XCTUnwrap(editor.markdownPage(for: id))
        page.anchor = 15
        store.applyCloudTab(CloudTabRecord(id: note.id, name: note.name, content: note.content + "!",
                                          language: "markdown", languageLocked: true, lastModified: .distantFuture))
        XCTAssertEqual(page.source, note.content + "!")
        XCTAssertEqual(page.anchor, 15)
    }

    @MainActor
    func testStabilityLanguageDebounceIsPerTab() async throws {
        let first = TabData(), second = TabData()
        store.tabs = [first, second]
        store.updateContent(id: first.id, content: "# Heading\n\n- [ ] A\n- [x] B")
        store.updateContent(id: second.id, content: "# Heading\n\n- [ ] C\n- [x] D")
        try await Task.sleep(nanoseconds: 1_300_000_000)
        XCTAssertEqual(store.tabs.map(\.language), ["markdown", "markdown"])
    }

    func testFailedFileOpenKeepsSelectionAndUnsavedContent() throws {
        let url = tempURL.appendingPathExtension("md")
        defer { try? FileManager.default.removeItem(at: url) }
        let id = store.selectedTabID
        store.tabs[0].content = "Unsaved"
        store.tabs[0].isDirty = true
        XCTAssertThrowsError(try store.openFile(url: url))
        for bytes: [UInt8] in [[0xff, 0x80], [65, 0, 66, 0]] {
            try Data(bytes).write(to: url)
            XCTAssertThrowsError(try store.openFile(url: url))
            XCTAssertEqual(store.selectedTabID, id)
            XCTAssertEqual(store.tabs.count, 1)
            XCTAssertEqual(store.selectedTab?.content, "Unsaved")
            XCTAssertTrue(store.selectedTab?.isDirty == true)
        }
        try Data("Hello 🐈".utf8).write(to: url)
        let opened = try store.openFile(url: url)
        let existing = try store.openFile(url: url)
        XCTAssertEqual(opened.id, existing.id)
        XCTAssertEqual(existing.content, "Hello 🐈")
        XCTAssertEqual(store.tabs.count, 2)
    }

    func testFirstLaunchCreatesWelcomeTab() {
        XCTAssertEqual(store.tabs.count, 1)
        XCTAssertEqual(store.tabs.first?.name, "Welcome to Itsypad")
        XCTAssertEqual(store.tabs.first?.language, "markdown")
        XCTAssertTrue(store.tabs.first?.content.contains("# Welcome to Itsypad") == true)
        XCTAssertNotNil(store.selectedTabID)
    }

    func testExistingEmptySessionCreatesUntitledTab() {
        // Simulate an existing session with no tabs (user closed all tabs previously)
        let emptySession = SessionData(tabs: [], selectedTabID: nil)
        let data = try! JSONEncoder().encode(emptySession)
        try! data.write(to: tempURL)

        let restored = TabStore(sessionURL: tempURL)
        XCTAssertEqual(restored.tabs.count, 1)
        XCTAssertEqual(restored.tabs.first?.name, "Untitled")
        XCTAssertEqual(restored.tabs.first?.language, "plain")
    }

    // MARK: - addNewTab

    func testAddNewTab() {
        let initialCount = store.tabs.count
        store.addNewTab()
        XCTAssertEqual(store.tabs.count, initialCount + 1)
        XCTAssertEqual(store.selectedTabID, store.tabs.last?.id)
    }

    func testAddNewTabSelectsIt() {
        store.addNewTab()
        let newTab = store.tabs.last!
        XCTAssertEqual(store.selectedTabID, newTab.id)
    }

    // MARK: - closeTab

    func testCloseTabRemovesIt() {
        store.addNewTab()
        let tabToClose = store.tabs.first!
        store.closeTab(id: tabToClose.id)
        XCTAssertFalse(store.tabs.contains(where: { $0.id == tabToClose.id }))
    }

    func testCloseLastTabCreatesNew() {
        let onlyTab = store.tabs.first!
        store.closeTab(id: onlyTab.id)
        XCTAssertEqual(store.tabs.count, 1)
        XCTAssertNotEqual(store.tabs.first?.id, onlyTab.id)
    }

    func testCloseSelectedTabSelectsNeighbor() {
        store.addNewTab()
        store.addNewTab()
        let middleTab = store.tabs[1]
        store.selectedTabID = middleTab.id
        store.closeTab(id: middleTab.id)
        XCTAssertNotNil(store.selectedTabID)
        XCTAssertNotEqual(store.selectedTabID, middleTab.id)
    }

    func testCloseNonSelectedTabKeepsSelection() {
        store.addNewTab()
        let firstTab = store.tabs[0]
        let secondTab = store.tabs[1]
        store.selectedTabID = secondTab.id
        store.closeTab(id: firstTab.id)
        XCTAssertEqual(store.selectedTabID, secondTab.id)
    }

    // MARK: - updateContent

    func testUpdateContentAutoNames() {
        let tabID = store.tabs.first!.id
        store.updateContent(id: tabID, content: "hello world")
        XCTAssertEqual(store.tabs.first?.name, "hello world")
        for separator in ["\r\n", "\n", "\r", "\u{2028}"] {
            store.updateContent(id: tabID, content: "Title\(separator)Body")
            XCTAssertEqual(store.tabs.first?.name, "Title")
        }
    }

    func testUpdateContentTruncatesLongName() {
        let tabID = store.tabs.first!.id
        let longLine = String(repeating: "a", count: 50)
        store.updateContent(id: tabID, content: longLine)
        XCTAssertEqual(store.tabs.first?.name.count, 30)
    }

    func testUpdateContentSetsDirty() {
        let tabID = store.tabs.first!.id
        store.updateContent(id: tabID, content: "changed")
        XCTAssertTrue(store.tabs.first!.isDirty)
    }

    func testEmptyingScratchTabClearsDirty() {
        let tabID = store.tabs.first!.id
        XCTAssertNil(store.tabs.first?.fileURL)
        store.updateContent(id: tabID, content: "typed")
        XCTAssertTrue(store.tabs.first!.isDirty)
        store.updateContent(id: tabID, content: "")
        XCTAssertFalse(store.tabs.first!.isDirty)
    }

    func testUpdateContentEmptyLineUsesUntitled() {
        let tabID = store.tabs.first!.id
        store.updateContent(id: tabID, content: "   \nsomething")
        XCTAssertEqual(store.tabs.first?.name, "Untitled")
    }

    func testUpdateContentWithLockedLanguageDoesNotChangeLanguage() {
        let tabID = store.tabs.first!.id
        store.updateLanguage(id: tabID, language: "python")
        XCTAssertTrue(store.tabs.first!.languageLocked)
        store.updateContent(id: tabID, content: "import SwiftUI\nstruct Foo: View {}")
        XCTAssertEqual(store.tabs.first?.language, "python")
    }

    func testUpdateContentWithFileURLDoesNotAutoName() {
        let tabID = store.tabs.first!.id
        store.tabs[0].fileURL = URL(fileURLWithPath: "/tmp/test.swift")
        store.tabs[0].name = "test.swift"
        store.updateContent(id: tabID, content: "new content")
        XCTAssertEqual(store.tabs.first?.name, "test.swift")
    }

    func testUpdateContentSameContentNoOp() {
        let tabID = store.tabs.first!.id
        store.updateContent(id: tabID, content: "hello")
        store.tabs[0].isDirty = false
        store.updateContent(id: tabID, content: "hello")
        XCTAssertFalse(store.tabs.first!.isDirty)
    }

    // MARK: - updateLanguage

    func testUpdateLanguageLocksLanguage() {
        let tabID = store.tabs.first!.id
        store.updateLanguage(id: tabID, language: "rust")
        XCTAssertEqual(store.tabs.first?.language, "rust")
        XCTAssertTrue(store.tabs.first!.languageLocked)
    }

    // MARK: - unlockLanguage

    func testUnlockLanguageResetsLock() {
        let tabID = store.tabs.first!.id
        store.updateLanguage(id: tabID, language: "plain")
        XCTAssertTrue(store.tabs.first!.languageLocked)
        store.unlockLanguage(id: tabID)
        XCTAssertFalse(store.tabs.first!.languageLocked)
    }

    // MARK: - moveTab

    func testMoveTabForward() {
        store.addNewTab()
        store.addNewTab()
        let first = store.tabs[0]
        store.moveTab(from: 0, to: 2)
        XCTAssertEqual(store.tabs[1].id, first.id)
    }

    func testMoveTabBackward() {
        store.addNewTab()
        store.addNewTab()
        let last = store.tabs[2]
        store.moveTab(from: 2, to: 0)
        XCTAssertEqual(store.tabs[0].id, last.id)
    }

    func testMoveTabSameIndexNoOp() {
        store.addNewTab()
        let tabs = store.tabs
        store.moveTab(from: 0, to: 0)
        XCTAssertEqual(store.tabs.map(\.id), tabs.map(\.id))
    }

    func testMoveTabOutOfBoundsNoOp() {
        let tabs = store.tabs
        store.moveTab(from: 5, to: 0)
        XCTAssertEqual(store.tabs.map(\.id), tabs.map(\.id))
    }

    // MARK: - Session persistence

    func testLegacySessionPreservesDirtyNotesAcrossSaveAndReopen() throws {
        store = nil
        let file = tempURL.appendingPathExtension("md")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("On disk".utf8).write(to: file)
        // Reduced 1.x fixture. Encoding with the current TabData would mask
        // accidental new requirements in the session decoder.
        let legacy = #"""
        {"tabs":[
          {"id":"2806C9B5-C571-4D3F-9727-AE35876DA9A4","name":"🌳","language":"plain",
           "content":"Line one\r\n今日は👨‍👧‍👦\r\n","cursorPosition":7,"lastModified":820162455.908333,
           "languageLocked":true,"isPinned":true,"isDirty":true},
          {"id":"A812DB7F-A7EC-411E-99BB-275E136415C4","name":"Day.md","language":"markdown",
           "content":"# Unsaved 🐈\r\n","cursorPosition":5,"lastModified":820162455.908346,
           "languageLocked":true,"isPinned":false,"isDirty":true,"fileURL":"\#(file.absoluteString)"}
        ],"selectedTabID":"A812DB7F-A7EC-411E-99BB-275E136415C4"}
        """#
        try Data(legacy.utf8).write(to: tempURL)
        for _ in 0..<2 {
            store = TabStore(sessionURL: tempURL)
            XCTAssertEqual(store.tabs.map(\.id.uuidString), ["2806C9B5-C571-4D3F-9727-AE35876DA9A4", "A812DB7F-A7EC-411E-99BB-275E136415C4"])
            XCTAssertEqual(store.tabs.map(\.content), ["Line one\r\n今日は👨‍👧‍👦\r\n", "# Unsaved 🐈\r\n"])
            XCTAssertEqual(store.tabs.map(\.cursorPosition), [7, 5])
            XCTAssertEqual(store.tabs.map(\.isPinned), [true, false])
            XCTAssertEqual(store.tabs.map(\.isDirty), [true, true])
            XCTAssertEqual(store.selectedTab?.fileURL, file)
            XCTAssertNil(store.selectedTab?.markdownMode)
            store.saveSession()
            XCTAssertEqual(try Data(contentsOf: file), Data("On disk".utf8))
        }
    }

    func testMigrationPreservesBothFilesWhenEitherIsUnreadable() throws {
        let legacy = tempURL.appendingPathExtension("legacy")
        defer { try? FileManager.default.removeItem(at: legacy) }
        let valid = try JSONEncoder().encode(SessionData(tabs: [TabData(content: "Keep")], selectedTabID: nil))
        let partial = Data(#"{"tabs":[{"content":"Recover me""#.utf8)
        for (old, current) in [(partial, valid), (valid, partial)] {
            try old.write(to: legacy)
            try current.write(to: tempURL)
            TabStore.migrateLegacyData(from: legacy, to: tempURL)
            XCTAssertEqual(try Data(contentsOf: legacy), old)
            XCTAssertEqual(try Data(contentsOf: tempURL), current)
        }
    }

    func testMigrationPreservesClearedFileAndReplacesOnlyEmptyScratch() throws {
        let legacy = tempURL.appendingPathExtension("legacy")
        defer { try? FileManager.default.removeItem(at: legacy) }
        let note = TabData(content: "Recovered")
        let pane = LayoutNode.pane(PaneNodeData(tabIDs: [note.id], selectedTabID: note.id))
        let old = SessionData(tabs: [note], selectedTabID: note.id, layout: pane)
        for local in [TabData(fileURL: tempURL.appendingPathExtension("md"), isDirty: true),
                      TabData(isPinned: true), TabData()] {
            let current = SessionData(tabs: [local], selectedTabID: local.id)
            try JSONEncoder().encode(old).write(to: legacy)
            try JSONEncoder().encode(current).write(to: tempURL)
            TabStore.migrateLegacyData(from: legacy, to: tempURL)
            XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
            let loaded = TabStore(sessionURL: tempURL)
            let keepLocal = local.fileURL != nil || local.isPinned
            XCTAssertEqual(loaded.tabs.map(\.id), keepLocal ? [local.id, note.id] : [note.id])
            XCTAssertEqual(loaded.selectedTabID, keepLocal ? local.id : note.id)
            if !keepLocal { XCTAssertEqual(loaded.savedLayout, pane) }
        }
    }

    func testSecondCorruptSessionPreservesEachRecoveryCopy() throws {
        let dir = tempURL.appendingPathExtension("test")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("session.json")
        let broken = [Data("first truncated note".utf8), Data("second truncated note".utf8)]
        for bytes in broken {
            try bytes.write(to: url)
            let loaded = TabStore(sessionURL: url)
            loaded.updateContent(id: try XCTUnwrap(loaded.selectedTabID), content: "Recovered")
            loaded.saveSession()
            XCTAssertEqual(TabStore(sessionURL: url).selectedTab?.content, "Recovered")
        }
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let copies = try files.filter { $0.pathExtension == "bak" }.map { try Data(contentsOf: $0) }
        XCTAssertEqual(Set(copies), Set(broken))
    }

    @MainActor
    func testLegacyCloudImportRetriesWriteBeforePublishingTabs() throws {
        let dir = tempURL.appendingPathExtension("missing")
        let url = dir.appendingPathComponent("session.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let local = TabData(fileURL: tempURL.appendingPathExtension("md"), isDirty: true)
        let old = TabData(name: "Recovered", content: "Old note\r\n")
        let payload = try JSONEncoder().encode([old, old])
        let target = TabStore(sessionURL: url)
        target.tabs = [local]
        target.selectedTabID = local.id
        let pane = LayoutNode.pane(PaneNodeData(tabIDs: [local.id], selectedTabID: local.id))
        target.currentLayout = pane
        let editor = EditorCoordinator(tabStore: target)
        XCTAssertThrowsError(try target.importKVSTabs(payload))
        XCTAssertEqual(target.tabs, [local])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try target.importKVSTabs(payload)
        try target.importKVSTabs(payload)
        let reopened = TabStore(sessionURL: url)
        XCTAssertEqual(reopened.tabs.map(\.id), [local.id, old.id])
        XCTAssertEqual(reopened.selectedTabID, local.id)
        XCTAssertEqual(reopened.savedLayout, pane)
        XCTAssertEqual(editor.tabListForMenu().filter { $0.title == "Recovered" }.count, 1)
    }

    func testSessionPersistenceRoundtrip() {
        let tabID = store.tabs.first!.id
        store.updateContent(id: tabID, content: "persisted content")
        store.saveSession()

        let restored = TabStore(sessionURL: tempURL)
        XCTAssertEqual(restored.tabs.first?.content, "persisted content")
        XCTAssertEqual(restored.selectedTabID, tabID)
    }

    // MARK: - TabData Codable

    func testTabDataCodableRoundtrip() throws {
        let tab = TabData(
            name: "Test",
            content: "hello",
            language: "swift",
            fileURL: URL(fileURLWithPath: "/tmp/test.swift"),
            languageLocked: true,
            isDirty: true,
            cursorPosition: 42
        )
        let data = try JSONEncoder().encode(tab)
        let decoded = try JSONDecoder().decode(TabData.self, from: data)
        XCTAssertEqual(tab, decoded)
    }

    func testTabDataDefaultValues() {
        let tab = TabData()
        XCTAssertEqual(tab.name, "Untitled")
        XCTAssertEqual(tab.content, "")
        XCTAssertEqual(tab.language, "plain")
        XCTAssertNil(tab.fileURL)
        XCTAssertFalse(tab.languageLocked)
        XCTAssertFalse(tab.isDirty)
        XCTAssertEqual(tab.cursorPosition, 0)
    }

    // MARK: - reloadFromDisk

    func testReloadFromDiskUpdatesContent() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("txt")
        try "original".write(to: fileURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let tabID = store.tabs.first!.id
        store.tabs[0].fileURL = fileURL
        store.tabs[0].content = "original"
        store.tabs[0].isDirty = true

        try "updated from disk".write(to: fileURL, atomically: true, encoding: .utf8)
        let result = store.reloadFromDisk(id: tabID)

        XCTAssertTrue(result)
        XCTAssertEqual(store.tabs.first?.content, "updated from disk")
        XCTAssertFalse(store.tabs.first!.isDirty)
    }

    func testReloadFromDiskReturnsFalseWithoutFileURL() {
        let tabID = store.tabs.first!.id
        XCTAssertNil(store.tabs.first?.fileURL)
        let result = store.reloadFromDisk(id: tabID)
        XCTAssertFalse(result)
    }

    func testReloadFromDiskReturnsFalseForMissingFile() {
        let tabID = store.tabs.first!.id
        store.tabs[0].fileURL = URL(fileURLWithPath: "/tmp/\(UUID().uuidString)-nonexistent.txt")
        let result = store.reloadFromDisk(id: tabID)
        XCTAssertFalse(result)
    }

    func testReloadFromDiskReturnsFalseForInvalidID() {
        let result = store.reloadFromDisk(id: UUID())
        XCTAssertFalse(result)
    }

    func testSaveAsFollowsNoteWhenTabsMoveDuringPanel() throws {
        let url = tempURL.appendingPathExtension("md")
        defer { try? FileManager.default.removeItem(at: url) }
        let note = TabData(name: "Plan", content: "# Plan 🦋\r\n", isDirty: true)
        let other = TabData(content: "Another draft", isDirty: true)
        store.tabs = [note, other]
        store.selectedTabID = note.id
        XCTAssertTrue(store.saveFileAs(id: note.id) { name in
            XCTAssertEqual(name, note.name)
            store.moveTab(from: 0, to: 2)
            return url
        })
        XCTAssertEqual(try Data(contentsOf: url), Data(note.content.utf8))
        XCTAssertEqual(store.selectedTab?.fileURL, url)
        XCTAssertEqual(store.tabs.first, other)
    }

    func testSaveAsDoesNotOverwriteDestinationIfTargetDisappears() throws {
        let url = tempURL.appendingPathExtension("md")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Data("Already on disk".utf8)
        try original.write(to: url)
        let note = TabData(content: "Scratch")
        let other = TabData(content: "Keep unsaved", isDirty: true)
        store.tabs = [note, other]
        store.selectedTabID = note.id
        XCTAssertFalse(store.saveFileAs(id: note.id) { _ in
            store.removeCloudTab(id: note.id)
            return url
        })
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(store.tabs, [other])
        XCTAssertEqual(store.selectedTabID, other.id)
    }

    // MARK: - Cloud sync (applyCloudTab / removeCloudTab)

    @MainActor
    func testCloudRemovalKeepsSessionAndEditorOnSameNeighbor() throws {
        let notes = ["One", "Two", "Three"].map { TabData(name: $0, content: $0, isDirty: true) }
        store.tabs = notes
        store.selectedTabID = notes[1].id
        let editor = EditorCoordinator(tabStore: store)
        store.removeCloudTab(id: notes[1].id)
        let active = try XCTUnwrap(editor.activeTextView())
        XCTAssertEqual(store.selectedTab?.content, active.string)
        store.saveSession()
        XCTAssertEqual(TabStore(sessionURL: tempURL).selectedTab?.content, active.string)
    }

    @MainActor
    func testCloudRemovalOfLastNoteLeavesEditorUsable() throws {
        let note = TabData(content: "# Note", language: "markdown")
        store.tabs = [note]
        store.selectedTabID = note.id
        let editor = EditorCoordinator(tabStore: store)
        store.removeCloudTab(id: note.id)
        let view = try XCTUnwrap(editor.activeTextView())
        XCTAssertEqual(view.string, "")
        view.insertText("New note", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(store.selectedTab?.content, "New note")
    }

    @MainActor
    func testCloudInsertKeepsTypingInOriginalTab() throws {
        let note = TabData(content: "Draft")
        store.tabs = [note]
        store.selectedTabID = note.id
        let editor = EditorCoordinator(tabStore: store)
        let view = try XCTUnwrap(editor.activeTextView())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view.enclosingScrollView ?? view
        XCTAssertTrue(window.makeFirstResponder(view))
        XCTAssertTrue(window.firstResponder === view)
        let other = CloudTabRecord(id: UUID(), name: "Remote", content: "From another device",
                                   language: "plain", languageLocked: true, lastModified: Date())
        store.applyCloudTab(other)
        XCTAssertTrue(window.firstResponder === view)
        XCTAssertTrue(view === editor.activeTextView())
        (window.firstResponder as? NSTextView)?.insertText("!", replacementRange: NSRange(location: 5, length: 0))
        XCTAssertEqual(store.selectedTab?.content, "Draft!")
        XCTAssertEqual(store.tabs.last?.content, other.content)
    }

    @MainActor
    func testCloudRenameKeepsEditorSelection() throws {
        let note = TabData(name: "Plan", content: "Keep my selection", isDirty: true)
        store.tabs = [note]
        store.selectedTabID = note.id
        let editor = EditorCoordinator(tabStore: store)
        let view = try XCTUnwrap(editor.activeTextView())
        let range = NSRange(location: 5, length: 2)
        view.setSelectedRange(range)
        store.applyCloudTab(CloudTabRecord(id: note.id, name: "Renamed", content: note.content,
                                           language: note.language, languageLocked: true,
                                           lastModified: .distantFuture))
        XCTAssertEqual(view.selectedRange(), range)
        XCTAssertTrue(editor.tabListForMenu().contains { $0.title == "Renamed" })
    }

    func testCloudChangesAfterSaveAsLeaveLocalDraftIntact() throws {
        let url = tempURL.appendingPathExtension("md")
        defer { try? FileManager.default.removeItem(at: url) }
        let note = TabData(content: "# Saved\r\n", isPinned: true)
        store.tabs = [note]
        store.selectedTabID = note.id
        XCTAssertTrue(store.saveFileAs(id: note.id) { _ in url })
        store.tabs[0].markdownMode = .document
        let draft = "# Saved\r\n\r\nUnpublished 🐈"
        store.updateContent(id: note.id, content: draft)
        let remote = CloudTabRecord(id: note.id, name: "Scratch", content: "From another Mac",
                                    language: "plain", languageLocked: false, lastModified: .distantFuture)
        store.applyCloudTab(remote)
        XCTAssertEqual(store.selectedTab?.content, draft)
        store.removeCloudTab(id: note.id)
        store.saveSession()
        let reopened = TabStore(sessionURL: tempURL)
        let restored = try XCTUnwrap(reopened.selectedTab)
        XCTAssertEqual(restored.id, note.id)
        XCTAssertEqual(Data(restored.content.utf8), Data(draft.utf8))
        XCTAssertEqual(restored.markdownMode, .document)
        XCTAssertEqual(restored.language, "markdown")
        XCTAssertTrue(restored.isDirty && restored.isPinned)
        XCTAssertEqual(try Data(contentsOf: url), Data(note.content.utf8))
        reopened.closeTab(id: restored.id)
    }

    func testCloudUnchangedRevisionRejectsDelayedEditAfterRestart() {
        let note = TabData(name: "Note", content: "Latest", lastModified: .distantPast)
        store.tabs = [note]
        store.selectedTabID = note.id
        var remote = CloudTabRecord(id: note.id, name: note.name, content: note.content, language: note.language,
                                    languageLocked: false, lastModified: Date(timeIntervalSinceReferenceDate: 300))
        store.applyCloudTab(remote)
        store.saveSession()
        let reopened = TabStore(sessionURL: tempURL)
        XCTAssertEqual(reopened.selectedTab?.lastModified, remote.lastModified)
        remote.lastModified = Date(timeIntervalSinceReferenceDate: 200)
        remote.content = "Stale"
        reopened.applyCloudTab(remote)
        XCTAssertEqual(reopened.selectedTab?.content, note.content)
    }

    func testCloudUpdatesRespectLanguageLockAndExactUnicode() {
        let note = TabData(name: "Note", content: "Café", isPinned: true, cursorPosition: 2,
                           lastModified: .distantPast)
        store.tabs = [note]
        store.selectedTabID = note.id
        var remote = CloudTabRecord(id: note.id, name: note.name, content: note.content, language: note.language,
                                    languageLocked: true, lastModified: Date(timeIntervalSinceReferenceDate: 100))
        store.applyCloudTab(remote)
        XCTAssertTrue(store.tabs[0].languageLocked)
        remote.content = "Cafe\u{301}"
        remote.lastModified.addTimeInterval(1)
        store.applyCloudTab(remote)
        XCTAssertEqual(Data(store.tabs[0].content.utf8), Data(remote.content.utf8))
        XCTAssertTrue(store.tabs[0].isDirty)
        XCTAssertTrue(store.tabs[0].isPinned)
        XCTAssertEqual(store.cursorPosition(for: note.id), 2)
        remote.content = ""
        remote.lastModified.addTimeInterval(1)
        store.applyCloudTab(remote)
        XCTAssertFalse(store.tabs[0].isDirty)
    }

    func testApplyCloudTabInsertsNewTab() {
        let initialCount = store.tabs.count
        let record = CloudTabRecord(
            id: UUID(),
            name: "Cloud note",
            content: "from cloud",
            language: "plain",
            languageLocked: false,
            lastModified: Date()
        )
        store.applyCloudTab(record)

        XCTAssertEqual(store.tabs.count, initialCount + 1)
        XCTAssertTrue(store.tabs.contains(where: { $0.id == record.id }))
        XCTAssertEqual(store.tabs.last?.content, "from cloud")
    }

    func testApplyCloudTabUpdatesExistingTab() {
        let existingID = store.tabs.first!.id
        let record = CloudTabRecord(
            id: existingID,
            name: "Updated",
            content: "updated content",
            language: "swift",
            languageLocked: true,
            lastModified: Date()
        )
        store.applyCloudTab(record)

        XCTAssertEqual(store.tabs.first?.content, "updated content")
        XCTAssertEqual(store.tabs.first?.name, "Updated")
        XCTAssertEqual(store.tabs.first?.language, "swift")
        XCTAssertTrue(store.tabs.first!.languageLocked)
    }

    func testApplyCloudTabSkipsOlderVersion() {
        let existingID = store.tabs.first!.id
        store.updateContent(id: existingID, content: "local content")

        let record = CloudTabRecord(
            id: existingID,
            name: "Old cloud",
            content: "old content",
            language: "plain",
            languageLocked: false,
            lastModified: Date.distantPast
        )
        store.applyCloudTab(record)

        XCTAssertEqual(store.tabs.first?.content, "local content")
    }

    func testRemoveCloudTabRemovesTab() {
        store.addNewTab()
        let tabToRemove = store.tabs.first!.id
        store.removeCloudTab(id: tabToRemove)
        XCTAssertFalse(store.tabs.contains(where: { $0.id == tabToRemove }))
    }

    func testRemoveCloudTabEnsuresAtLeastOneTab() {
        let onlyTab = store.tabs.first!.id
        store.removeCloudTab(id: onlyTab)
        XCTAssertEqual(store.tabs.count, 1)
        XCTAssertNotEqual(store.tabs.first?.id, onlyTab)
    }

    func testRemoveCloudTabIgnoresUnknownID() {
        let initialCount = store.tabs.count
        store.removeCloudTab(id: UUID())
        XCTAssertEqual(store.tabs.count, initialCount)
    }

    // MARK: - LayoutNode Codable

    func testLayoutNodePaneCodableRoundtrip() throws {
        let node = LayoutNode.pane(PaneNodeData(
            tabIDs: [UUID(), UUID()],
            selectedTabID: UUID()
        ))
        let data = try JSONEncoder().encode(node)
        let decoded = try JSONDecoder().decode(LayoutNode.self, from: data)
        XCTAssertEqual(node, decoded)
    }

    func testLayoutNodeSplitCodableRoundtrip() throws {
        let node = LayoutNode.split(SplitNodeData(
            orientation: "horizontal",
            dividerPosition: 0.4,
            first: .pane(PaneNodeData(tabIDs: [UUID()], selectedTabID: nil)),
            second: .pane(PaneNodeData(tabIDs: [UUID()], selectedTabID: nil))
        ))
        let data = try JSONEncoder().encode(node)
        let decoded = try JSONDecoder().decode(LayoutNode.self, from: data)
        XCTAssertEqual(node, decoded)
    }

    func testLayoutNodeNestedSplitCodableRoundtrip() throws {
        let inner = LayoutNode.split(SplitNodeData(
            orientation: "vertical",
            dividerPosition: 0.3,
            first: .pane(PaneNodeData(tabIDs: [UUID()], selectedTabID: nil)),
            second: .pane(PaneNodeData(tabIDs: [UUID()], selectedTabID: nil))
        ))
        let node = LayoutNode.split(SplitNodeData(
            orientation: "horizontal",
            dividerPosition: 0.5,
            first: inner,
            second: .pane(PaneNodeData(tabIDs: [UUID(), UUID()], selectedTabID: UUID()))
        ))
        let data = try JSONEncoder().encode(node)
        let decoded = try JSONDecoder().decode(LayoutNode.self, from: data)
        XCTAssertEqual(node, decoded)
    }

    // MARK: - Session persistence with layout

    func testSessionPersistenceWithLayout() {
        let tabID = store.tabs.first!.id
        store.currentLayout = .pane(PaneNodeData(tabIDs: [tabID], selectedTabID: tabID))
        store.saveSession()

        let restored = TabStore(sessionURL: tempURL)
        XCTAssertNotNil(restored.savedLayout)
        if case .pane(let data) = restored.savedLayout {
            XCTAssertEqual(data.tabIDs, [tabID])
            XCTAssertEqual(data.selectedTabID, tabID)
        } else {
            XCTFail("Expected pane layout")
        }
    }

    func testSessionPersistenceWithSplitLayout() {
        let tabID = store.tabs.first!.id
        store.addNewTab()
        let secondTabID = store.tabs.last!.id

        store.currentLayout = .split(SplitNodeData(
            orientation: "horizontal",
            dividerPosition: 0.5,
            first: .pane(PaneNodeData(tabIDs: [tabID], selectedTabID: tabID)),
            second: .pane(PaneNodeData(tabIDs: [secondTabID], selectedTabID: secondTabID))
        ))
        store.saveSession()

        let restored = TabStore(sessionURL: tempURL)
        XCTAssertNotNil(restored.savedLayout)
        if case .split(let data) = restored.savedLayout {
            XCTAssertEqual(data.orientation, "horizontal")
            XCTAssertEqual(data.dividerPosition, 0.5)
        } else {
            XCTFail("Expected split layout")
        }
    }

    func testSessionPersistenceWithoutLayoutBackwardCompatible() {
        store.saveSession()

        let restored = TabStore(sessionURL: tempURL)
        XCTAssertNil(restored.savedLayout)
    }

    func testSessionPersistenceLayoutNilByDefault() {
        XCTAssertNil(store.currentLayout)
    }
}
