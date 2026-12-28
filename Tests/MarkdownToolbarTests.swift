import AppKit
import Bonsplit
import SwiftUI
import XCTest
@testable import ItsypadCore

@MainActor
final class MarkdownToolbarTests: XCTestCase {
    private func withDocument(_ test: (EditorCoordinator, NSToolbar, NSWindow) async throws -> Void) async rethrows {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = TabStore(sessionURL: url)
        store.tabs[0].markdownMode = .document
        let editor = EditorCoordinator(tabStore: store)
        let delegate = AppDelegate()
        let toolbar = NSToolbar(identifier: UUID().uuidString)
        toolbar.delegate = delegate
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1033, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.toolbar = toolbar
        toolbar.followMarkdownMode(of: editor)
        defer {
            window.toolbar = nil
            try? FileManager.default.removeItem(at: url)
            withExtendedLifetime(delegate) {}
        }
        try await test(editor, toolbar, window)
    }

    private func check(_ toolbar: NSToolbar, _ mode: MarkdownMode?, file: StaticString = #filePath, line: UInt = #line) async {
        // Observation delivers before a mutation. The toolbar reads the completed
        // selection on the next main queue turn.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        let groups = toolbar.items.compactMap { $0 as? NSToolbarItemGroup }
        let expected = mode.flatMap { MarkdownMode.allCases.firstIndex(of: $0) }
        XCTAssertEqual(groups.map(\.selectedIndex), expected.map { [$0] } ?? [], file: file, line: line)
        if mode != nil {
            XCTAssertEqual(toolbar.items.suffix(2).map(\.itemIdentifier.rawValue), ["markdownPreview", "findReplace"], file: file, line: line)
        }
    }

    func testReturningToDocumentAfterClosingScratchTab() async {
        await withDocument { editor, toolbar, _ in
            await check(toolbar, .document)
            editor.newTab()
            editor.closeCurrentTab()
            await check(toolbar, .document)
            editor.newTab()
            await check(toolbar, nil)
            editor.closeCurrentTab()
            await check(toolbar, .document)
            editor.togglePreview()
            await check(toolbar, .split)
            editor.togglePreview()
            await check(toolbar, .document)
        }
    }

    func testToolbarTracksFocusedPane() async throws {
        try await withDocument { editor, toolbar, _ in
            let pane = try XCTUnwrap(editor.controller.focusedPaneId)
            let other = try XCTUnwrap(editor.controller.splitPane(orientation: .horizontal))
            await check(toolbar, nil)
            editor.controller.focusPane(pane)
            await check(toolbar, .document)
            editor.setMarkdownMode(.source)
            await check(toolbar, .source)
            editor.controller.focusPane(other)
            await check(toolbar, nil)
            editor.closeCurrentTab()
            await check(toolbar, .source)
        }
    }

    func testNativePlainTextCheckmark() async throws {
        try await withDocument { editor, toolbar, window in
            let host = NSHostingView(rootView: BonsplitView(controller: editor.controller) { _, _ in Color.clear })
            window.contentView = host
            let title = String(localized: "context_menu.plain_text", defaultValue: "Force plain text")
            // Ask the same tab for its native context menu without moving the
            // pointer or changing the title between toggles.
            let modes: [MarkdownMode?] = [.document, nil, .source]
            for (index, mode) in modes.enumerated() {
                await check(toolbar, mode)
                window.layoutIfNeeded()
                let point = NSPoint(x: 60, y: host.frame.height - 14)
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                            context: nil, eventNumber: index + 1, clickCount: 1, pressure: 1))
                var view = host.hitTest(point)
                var context: NSMenu?
                while let current = view {
                    if let menu = current.menu(for: event) {
                        context = menu
                        break
                    }
                    view = current.superview
                }
                let menu = try XCTUnwrap(context)
                menu.update()
                let item = try XCTUnwrap(menu.item(withTitle: title))
                XCTAssertEqual(item.state, mode == nil ? .on : .off)
                if index < modes.count - 1 {
                    menu.performActionForItem(at: menu.index(of: item))
                }
            }
        }
    }

    func testForcePlainTextAndReturnToAutoDetection() async throws {
        try await withDocument { editor, toolbar, _ in
            let pane = try XCTUnwrap(editor.controller.focusedPaneId)
            let tab = try XCTUnwrap(editor.controller.selectedTab(inPane: pane))
            for forced in [false, true] {
                let menu = editor.splitTabBar(editor.controller, contextMenuItemsForTab: tab, inPane: pane)
                let title = String(localized: "context_menu.plain_text", defaultValue: "Force plain text")
                let toggle = try XCTUnwrap(menu.first { $0.title == title })
                XCTAssertEqual(toggle.isChecked, forced)
                toggle.action()
                await check(toolbar, forced ? .source : nil)
            }
        }
    }
}
