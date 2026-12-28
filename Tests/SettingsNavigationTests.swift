import AppKit
import XCTest
@testable import ItsypadCore

final class SettingsNavigationTests: XCTestCase {
    func testEveryPageAppearsOnceAndGeneralIsFirst() {
        let sections = SettingsSection.groups.flatMap { $0 }
        XCTAssertEqual(sections.first, .general)
        XCTAssertEqual(sections.count, SettingsSection.allCases.count)
        XCTAssertEqual(Set(sections), Set(SettingsSection.allCases))
        for section in sections {
            XCTAssertNotNil(section.tileIcon, section.symbol)
        }
    }

    func testBackAndForwardIgnoreRepeatedSelectionsAndEndOfHistory() {
        var history = SettingsNavigationHistory(current: .general)
        history.goBack()
        XCTAssertFalse(history.canGoBack)
        history.visit(.editor)
        history.visit(.clipboard)
        history.goBack()
        history.visit(.editor)
        XCTAssertEqual(history.current, .editor)
        XCTAssertTrue(history.canGoForward)
        history.goForward()
        history.goForward()
        XCTAssertEqual(history.current, .clipboard)
        XCTAssertFalse(history.canGoForward)
        history.goBack()
        history.goBack()
        XCTAssertEqual(history.current, .general)
        XCTAssertFalse(history.canGoBack)
    }

    func testOpeningANewPaneClearsTheForwardHistory() {
        var history = SettingsNavigationHistory(current: .general)
        history.visit(.appearance)
        history.goBack()
        history.visit(.about)
        XCTAssertFalse(history.canGoForward)
        history.goBack()
        XCTAssertEqual(history.current, .general)
    }

    @MainActor
    func testToolbarTitleFollowsTheDetailPane() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController()
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? NSSplitViewController)
        XCTAssertEqual(split.splitViewItems.count, 2)
        XCTAssertFalse(split.splitViewItems[0].canCollapse)
        XCTAssertEqual(window.toolbar?.items.first?.itemIdentifier, .sidebarTrackingSeparator)
        let navigation = try XCTUnwrap(window.toolbar?.items.compactMap { $0 as? NSToolbarItemGroup }.first)
        XCTAssertEqual(window.title, SettingsSection.general.title)
        XCTAssertFalse(navigation.subitems[0].isEnabled)
        for section in SettingsSection.allCases {
            controller.open(section)
            XCTAssertEqual(window.title, section.title)
            XCTAssertEqual(controller.history.current, section)
        }
        XCTAssertTrue(navigation.subitems[0].isEnabled)
        XCTAssertFalse(navigation.subitems[1].isEnabled)
        XCTAssertEqual(window.contentMinSize.width, window.contentMaxSize.width)
        XCTAssertLessThan(window.contentMinSize.height, SettingsStyle.defaultSize.height)
    }
}
