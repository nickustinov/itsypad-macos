import AppKit
import XCTest
@testable import ItsypadCore

@MainActor
final class FileBrowserSidebarTests: XCTestCase {
    private func withSidebar(visible: Bool = true, test: (FileBrowserSplitViewController, NSWindow, FileTreeStore) throws -> Void) rethrows {
        _ = NSApplication.shared
        let suite = "itsypad.sidebar.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(visible, forKey: "fileBrowserSidebarVisible")
        let store = FileTreeStore(defaults: defaults)
        let controller = FileBrowserSplitViewController(contentView: NSView(), store: store)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 480),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.contentView = nil
            store.closeFolder()
        }
        try test(controller, window, store)
    }

    func testFreshSidebarAndRestoringCustomWidthAfterResizeAndFocus() {
        withSidebar { controller, window, store in
            let sidebar = controller.splitViewItems[0].viewController.view
            XCTAssertEqual(sidebar.frame.width, 224, accuracy: 1)
            controller.splitView.setPosition(277, ofDividerAt: 0)
            window.layoutIfNeeded()
            XCTAssertEqual(sidebar.frame.width, 277, accuracy: 1)
            controller.setFocusMode(true)
            XCTAssertFalse(controller.isSidebarVisible)
            XCTAssertTrue(store.defaults.bool(forKey: "fileBrowserSidebarVisible"))
            controller.setFocusMode(false)
            window.layoutIfNeeded()
            XCTAssertEqual(sidebar.frame.width, 277, accuracy: 1)
            window.setContentSize(NSSize(width: 500, height: 480))
            window.layoutIfNeeded()
            XCTAssertEqual(sidebar.frame.width, 180, accuracy: 1)
            window.setContentSize(NSSize(width: 900, height: 480))
            window.layoutIfNeeded()
            XCTAssertEqual(sidebar.frame.width, 277, accuracy: 1)
            XCTAssertEqual(store.defaults.double(forKey: "fileBrowserSidebarWidth"), 277, accuracy: 1)
            window.contentView = nil
            let restored = FileBrowserSplitViewController(contentView: NSView(), store: store)
            window.contentView = restored.view
            window.layoutIfNeeded()
            XCTAssertEqual(restored.splitViewItems[0].viewController.view.frame.width, 277, accuracy: 1)
        }
    }

    func testEmptyStateFitsAtMinimumWidthAndUsesDistinctBackground() throws {
        try withSidebar { controller, window, _ in
            let sidebar = controller.splitViewItems[0].viewController.view
            window.setContentSize(NSSize(width: 500, height: 480))
            window.layoutIfNeeded()
            let stack = try XCTUnwrap(sidebar.subviews.compactMap { $0 as? NSStackView }.first)
            XCTAssertFalse(stack.isHidden)
            XCTAssertEqual(stack.frame.midY, sidebar.bounds.midY, accuracy: 1)
            let button = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? NSButton }.first)
            let hint = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
            XCTAssertGreaterThanOrEqual(button.frame.width, button.fittingSize.width - 1)
            XCTAssertGreaterThanOrEqual(stack.frame.minX, 12)
            XCTAssertLessThanOrEqual(stack.frame.maxX, sidebar.bounds.width - 12)
            // AppKit includes padding outside the label's text alignment rect.
            let hintText = hint.alignmentRect(forFrame: hint.frame)
            XCTAssertGreaterThanOrEqual(hintText.minX, stack.bounds.minX)
            XCTAssertLessThanOrEqual(hintText.maxX, stack.bounds.maxX)
            for theme in [EditorTheme.dark, EditorTheme.light] {
                controller.applyTheme(theme)
                let background = try XCTUnwrap(sidebar.layer?.backgroundColor)
                XCTAssertNotEqual(background, theme.background.cgColor)
            }
        }
    }

    func testVeryNarrowWindowRespectsMinimumWidths() {
        withSidebar { controller, window, store in
            let sidebar = controller.splitViewItems[0].viewController.view
            let editor = controller.splitViewItems[1].viewController.view
            for width in [460, 320, 900] {
                window.setContentSize(NSSize(width: width, height: 480))
                window.layoutIfNeeded()
                if controller.isSidebarVisible { XCTAssertGreaterThanOrEqual(sidebar.frame.width, 180) }
                XCTAssertGreaterThanOrEqual(editor.frame.width, 320)
            }
            XCTAssertTrue(store.defaults.bool(forKey: "fileBrowserSidebarVisible"))
            XCTAssertEqual(sidebar.frame.width, 224, accuracy: 1)
            controller.splitViewItems[0].isCollapsed = true
            window.setContentSize(NSSize(width: 320, height: 480))
            window.layoutIfNeeded()
            XCTAssertEqual(editor.frame.width, 320, accuracy: 1)
            controller.splitViewItems[0].isCollapsed = false
            window.layoutIfNeeded()
            XCTAssertGreaterThanOrEqual(sidebar.frame.width, 180)
            XCTAssertGreaterThanOrEqual(editor.frame.width, 320)
        }
    }

    func testVisibilityFollowsDividerAndFocusIsTemporary() {
        withSidebar(visible: false) { controller, window, store in
            XCTAssertFalse(controller.isSidebarVisible)
            controller.setFocusMode(true)
            controller.setFocusMode(false)
            XCTAssertFalse(controller.isSidebarVisible)
            controller.splitViewItems[0].isCollapsed = false
            window.layoutIfNeeded()
            XCTAssertTrue(store.defaults.bool(forKey: "fileBrowserSidebarVisible"))
            controller.splitViewItems[0].isCollapsed = true
            XCTAssertFalse(store.defaults.bool(forKey: "fileBrowserSidebarVisible"))
        }
    }

    func testFolderRefreshRestoresNestedExpansionAndSelectionByURL() throws {
        try withSidebar { controller, window, store in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let subfolder = folder.appendingPathComponent("One/Two/Three")
            try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
            let url = subfolder.appendingPathComponent("Note.md")
            try Data().write(to: url)
            let sidebar = controller.splitViewItems[0].viewController.view
            let scroll = try XCTUnwrap(sidebar.subviews.compactMap { $0 as? NSScrollView }.first)
            let outline = try XCTUnwrap(scroll.documentView as? NSOutlineView)
            XCTAssertTrue(scroll.isHidden)
            store.setRootFolder(folder)
            window.layoutIfNeeded()
            XCTAssertFalse(scroll.isHidden)
            for i in 0..<3 {
                let item = try XCTUnwrap(outline.item(atRow: i) as? FileNode)
                outline.expandItem(item)
            }
            XCTAssertEqual(outline.numberOfRows, 4)
            outline.selectRowIndexes([3], byExtendingSelection: false)
            try Data().write(to: subfolder.appendingPathComponent("Added.txt"))
            store.reload()
            XCTAssertEqual(outline.numberOfRows, 5)
            XCTAssertEqual(outline.selectedRow, 4)
            controller.applyTheme(.light)
            XCTAssertEqual(outline.selectedRow, 4)
            try FileManager.default.removeItem(at: url)
            store.reload()
            XCTAssertEqual(outline.selectedRow, -1)
            store.closeFolder()
            XCTAssertTrue(scroll.isHidden)
            XCTAssertEqual(outline.numberOfRows, 0)
        }
    }
}
