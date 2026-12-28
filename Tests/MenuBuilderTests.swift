import AppKit
import XCTest
@testable import ItsypadCore

final class MenuBuilderTests: XCTestCase {
    private let target = NSObject()

    func testIndentationMenuItemsUseCommandBrackets() throws {
        let items = try XCTUnwrap(MenuBuilder(target: target).buildEditMenuItem().submenu?.items)
        let indentItem = try XCTUnwrap(items.first { $0.action == #selector(AppDelegate.indentAction) })
        let outdentItem = try XCTUnwrap(items.first { $0.action == #selector(AppDelegate.outdentAction) })

        XCTAssertEqual(indentItem.keyEquivalent, "]")
        XCTAssertEqual(indentItem.keyEquivalentModifierMask, [.command])
        XCTAssertEqual(outdentItem.keyEquivalent, "[")
        XCTAssertEqual(outdentItem.keyEquivalentModifierMask, [.command])
    }

    func testMarkdownModesAndSplitShortcut() throws {
        let items = try XCTUnwrap(MenuBuilder(target: target).buildViewMenuItem().submenu?.items)
        let modes = items.compactMap(\.submenu).flatMap(\.items).compactMap { $0.representedObject as? MarkdownMode }
        XCTAssertEqual(modes, [.source, .document, .split])
        let split = try XCTUnwrap(items.first { $0.action == #selector(AppDelegate.togglePreviewAction) })
        XCTAssertEqual(split.keyEquivalent, "p")
        XCTAssertEqual(split.keyEquivalentModifierMask, [.command, .shift])
    }

    func testNavigationShortcutsAndWindowCommands() throws {
        let builder = MenuBuilder(target: target)
        let view = try XCTUnwrap(builder.buildViewMenuItem().submenu)
        let windowMenu = NSMenu()
        builder.addNavigation(to: windowMenu)
        builder.addTextTools(to: windowMenu)
        for menu in [view, windowMenu] {
            let picker = try XCTUnwrap(menu.items.first { $0.action == #selector(AppDelegate.goToAction) })
            XCTAssertEqual(picker.keyEquivalent, "p")
            XCTAssertEqual(picker.keyEquivalentModifierMask, [.command])
            let focus = try XCTUnwrap(menu.items.first { $0.action == #selector(AppDelegate.toggleFocusMode) })
            XCTAssertEqual(focus.keyEquivalent, "r")
            XCTAssertEqual(focus.keyEquivalentModifierMask, [.command, .shift])
        }
        let edit = try XCTUnwrap(builder.buildEditMenuItem().submenu)
        let findItems = edit.items.compactMap(\.submenu).flatMap(\.items)
        let search = try XCTUnwrap(findItems.first { $0.action == #selector(AppDelegate.globalSearchAction) })
        XCTAssertEqual(search.keyEquivalent, "f")
        XCTAssertEqual(search.keyEquivalentModifierMask, [.command, .shift])
        XCTAssertTrue(findItems.contains { $0.action == #selector(AppDelegate.findAction(_:))
            && $0.keyEquivalent == "f" && $0.keyEquivalentModifierMask == [.command] })
        for menu in [edit, windowMenu] {
            XCTAssertTrue(menu.items.contains { $0.action == #selector(AppDelegate.editMatches) })
            XCTAssertTrue(menu.items.contains { $0.action == #selector(AppDelegate.editLines) })
            XCTAssertTrue(menu.items.contains { $0.action == #selector(AppDelegate.appendToNote) })
            XCTAssertTrue(menu.items.contains { $0.action == #selector(AppDelegate.formatJSON) })
        }
    }

    func testTabNavigationKeepsCommandShiftBrackets() throws {
        let items = try XCTUnwrap(MenuBuilder(target: target).buildViewMenuItem().submenu?.items)
        let nextTabItem = try XCTUnwrap(items.first { $0.action == #selector(AppDelegate.nextTabAction) })
        let previousTabItem = try XCTUnwrap(items.first { $0.action == #selector(AppDelegate.previousTabAction) })

        XCTAssertEqual(nextTabItem.keyEquivalent, "]")
        XCTAssertEqual(nextTabItem.keyEquivalentModifierMask, [.command, .shift])
        XCTAssertEqual(previousTabItem.keyEquivalent, "[")
        XCTAssertEqual(previousTabItem.keyEquivalentModifierMask, [.command, .shift])
    }
}
