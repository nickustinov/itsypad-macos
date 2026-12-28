import XCTest
import Bonsplit
@testable import ItsypadCore

final class MarkdownPreviewManagerTests: XCTestCase {
    private let manager = MarkdownPreviewManager()
    private let tab = TabID()

    func testInitiallyNoPreviewsActive() {
        XCTAssertEqual(manager.mode(for: tab), .source)
        XCTAssertNil(manager.page(for: tab))
    }

    func testToggleOnForMarkdownActivatesPreview() {
        manager.setMode(manager.splitTarget(for: tab), for: tab, content: "# Hi")
        XCTAssertEqual(manager.mode(for: tab), .split)
        XCTAssertEqual(manager.page(for: tab)?.source, "# Hi")
    }

    func testToggleOffDeactivatesPreview() {
        manager.setMode(.split, for: tab)
        manager.setMode(manager.splitTarget(for: tab), for: tab)
        XCTAssertNil(manager.page(for: tab))
    }

    func testToggleOnSetsBaseURLFromFileURL() {
        let url = URL(fileURLWithPath: "/tmp/docs/readme.md")
        manager.setMode(.document, for: tab, fileURL: url)
        XCTAssertEqual(manager.page(for: tab)?.folder, url.deletingLastPathComponent())
    }

    func testToggleOnWithNilFileURLSetsNilBaseURL() {
        manager.setMode(.split, for: tab)
        XCTAssertNil(manager.page(for: tab)?.folder)
    }

    func testRemoveTabCleansUpPreviewState() {
        manager.setMode(.document, for: tab)
        manager.scheduleUpdate(for: tab, content: "old", fileURL: nil)
        let work = manager.page(for: tab)?.pending
        manager.removeTab(tab)
        XCTAssertTrue(work?.isCancelled == true)
        XCTAssertNil(manager.page(for: tab))
    }

    func testRemoveTabForNonPreviewingTabIsNoOp() {
        manager.removeTab(tab)
        XCTAssertEqual(manager.mode(for: tab), .source)
    }

    func testExitIfNotMarkdownRemovesPreview() {
        manager.setMode(.split, for: tab)
        manager.exitIfNotMarkdown(for: tab, language: "plain")
        XCTAssertNil(manager.page(for: tab))
    }

    func testExitIfNotMarkdownKeepsMarkdownPreview() {
        manager.setMode(.document, for: tab)
        manager.exitIfNotMarkdown(for: tab, language: "markdown")
        XCTAssertEqual(manager.mode(for: tab), .document)
    }

    func testExitIfNotMarkdownNoOpForNonPreviewingTab() {
        manager.exitIfNotMarkdown(for: tab, language: "swift")
        XCTAssertNil(manager.page(for: tab))
    }

    func testSwitchingModeInvalidatesPendingSnapshot() {
        manager.setMode(.split, for: tab)
        manager.scheduleUpdate(for: tab, content: "old", fileURL: nil)
        let work = manager.page(for: tab)?.pending
        manager.setMode(.document, for: tab, content: "new")
        XCTAssertEqual(manager.page(for: tab)?.source, "new")
        XCTAssertTrue(work?.isCancelled == true)
    }

    func testUpdatingTwoTabsDoesNotCancelOtherTab() {
        let other = TabID()
        manager.setMode(.split, for: tab)
        manager.setMode(.split, for: other)
        manager.scheduleUpdate(for: tab, content: "a", fileURL: nil)
        manager.scheduleUpdate(for: other, content: "b", fileURL: nil)
        manager.page(for: tab)?.pending?.perform()
        manager.page(for: other)?.pending?.perform()
        XCTAssertEqual(manager.page(for: tab)?.source, "a")
        XCTAssertEqual(manager.page(for: other)?.source, "b")
    }
}
