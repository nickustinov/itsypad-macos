import XCTest
@testable import ItsypadCore

final class GoToTests: XCTestCase {
    func testSearchPrefixesAndLiteralText() {
        XCTAssertEqual(SearchQuery("  holiday  "), SearchQuery("holiday", scope: .all))
        XCTAssertEqual(SearchQuery(">holiday"), SearchQuery("holiday", scope: .text))
        XCTAssertEqual(SearchQuery(" # Holiday "), SearchQuery("Holiday", scope: .headings))
        XCTAssertEqual(SearchQuery(":42"), SearchQuery("42", scope: .line))
        XCTAssertEqual(SearchQuery("report: 42").scope, .all)
        for value in ["# Title", ":42", "> quote"] {
            XCTAssertEqual(SearchQuery(value, scope: .text).value, value)
            XCTAssertEqual(SearchQuery(">" + value).value, value)
        }
    }

    @MainActor
    func testAllSearchRanksDestinationsAndOnlyScansOpenText() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let open = root.appendingPathComponent("train.md")
        let file = root.appendingPathComponent("train-times.md")
        try Data().write(to: open)
        try Data().write(to: file)
        try Data("train".utf8).write(to: root.appendingPathComponent("other.md"))
        let tabs = [TabData(name: "train.md", fileURL: open), TabData(name: "Packing", content: "🐈 Train ticket"),
                    TabData(name: "Notes", content: "Train station\ntrain time")]
        let picker = GoToSearch()
        defer { picker.stop() }
        let done = expectation(description: "Combined matches")
        picker.onResults = { destinations, groups, pending in
            guard !pending else { return }
            XCTAssertEqual(destinations.count, 2)
            XCTAssertEqual(destinations.first?.target, .tab(tabs[0].id))
            guard case .file(let url) = destinations.last?.target else {
                done.fulfill()
                return XCTFail("Expected the unopened file after the open tab")
            }
            XCTAssertEqual(url.resolvingSymlinksInPath(), file.resolvingSymlinksInPath())
            XCTAssertEqual(groups.map(\.tabID), [tabs[1].id, tabs[2].id])
            XCTAssertEqual(groups.map(\.matches.count), [1, 2])
            XCTAssertEqual(groups.first?.matches.first?.range, NSRange(location: 3, length: 5))
            done.fulfill()
        }
        picker.start(tabs: tabs, current: tabs.first, root: root)
        picker.search(SearchQuery("train"))
        await fulfillment(of: [done], timeout: 3)
    }

    @MainActor
    func testLateResultsCannotReplaceNewScopeOrReopenClosedPicker() async throws {
        let picker = GoToSearch()
        let tab = TabData(name: "Plan", content: "# Plan\n\nFirst stop", language: "markdown")
        let done = expectation(description: "Only the last query completes")
        picker.start(tabs: [tab], current: tab, root: nil)
        picker.onResults = { destinations, groups, pending in
            guard !pending else { return }
            XCTAssertTrue(destinations.isEmpty)
            XCTAssertEqual(groups.first?.matches.first?.snippet, "First stop")
            done.fulfill()
        }
        for query in ["plan", "#Plan", ":2", ">stop"] { picker.search(SearchQuery(query)) }
        await fulfillment(of: [done], timeout: 3)
        picker.search(SearchQuery("plan"))
        picker.stop()
        await Task.yield()
    }

    func testRankingDeduplicatesOpenFilesAndSkipsIgnoredDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for file in ["a/task.md", "b/task.md", "tasks/sprint.md", "node_modules/task.md", ".git/task.md",
                     ".hidden/task.md", "DerivedData/tmp", "b/.hidden"] {
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: root)
        let url = root.appendingPathComponent("b/task.md")
        let current = TabData(name: "task.md", fileURL: url)
        let files = GoTo.files(in: root, excluding: [url.standardizedFileURL.path])
        let tabs = GoTo.tabs([current, TabData(name: "Scratch")], root: root)
        XCTAssertEqual(GoTo.matches("", tabs: tabs, files: files).map(\.name), ["task.md", "Scratch"])
        let results = GoTo.matches("TASK", tabs: tabs, files: files)
        XCTAssertEqual(results.map(\.detail), ["b/task.md", "a/task.md", "tasks/sprint.md"])
        XCTAssertEqual(results.first?.target, .tab(current.id))
        XCTAssertEqual(GoTo.matches("tasks/sp", tabs: tabs, files: files).count, 1)
        XCTAssertEqual(files.count, 2)
    }

    func testHeadingsFollowRenderedMarkdown() {
        let source = "---\r\n# skip\r\ntitle: Plan\r\n---\r\n# 🍏 **Plan**\r\n\r\n~~~swift\r\n## skip\r\n~~~\r\n\r\nNext steps\r\n---\r\n\r\n### Last"
        let tab = TabData(content: source, language: "markdown")
        let headings = GoTo.headings(tab: tab)
        XCTAssertEqual(headings.map(\.name), ["🍏 Plan", "Next steps", "Last"])
        XCTAssertEqual(headings.map(\.detail), ["H1", "H2", "H3"])
        XCTAssertEqual(headings.last?.target, .heading(tab.id, (source as NSString).range(of: "### Last").location))
    }

    func testStabilityHorizontalRulesDoNotHideAHeading() {
        let source = "---\n\n# Keep me\n\nHello\n\n---\n\nAfter"
        let tab = TabData(content: source, language: "markdown")
        XCTAssertEqual(GoTo.headings(tab: tab).map(\.name), ["Keep me"])
    }

    func testLineOffsetsAndInvalidNumbers() {
        let tab = TabData(content: "🐈\r\nSecond\n\nEnd\n")
        XCTAssertEqual(GoTo.line("2", tab: tab).first?.target, .line(tab.id, 4))
        XCTAssertEqual(GoTo.line("5", tab: tab).first?.target, .line(tab.id, tab.content.utf16.count))
        for value in ["0","-1","6","invalid","99999999999999"] {
            XCTAssertTrue(GoTo.line(value, tab: tab).isEmpty)
        }
    }

    @MainActor
    func testChangingFolderSupersedesOutstandingSearch() async throws {
        let picker = GoToSearch()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let next = root.appendingPathComponent("next")
        try FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("stale.md"))
        try Data().write(to: next.appendingPathComponent("fresh.md"))
        let complete = expectation(description: "Fresh search")
        picker.onResults = { matches, groups, pending in
            if !pending {
                XCTAssertTrue(groups.isEmpty)
                XCTAssertEqual(matches.map(\.name), ["fresh.md"])
                complete.fulfill()
            }
        }
        picker.start(tabs: [], current: nil, root: root)
        picker.search(SearchQuery("stale"))
        picker.start(tabs: [], current: nil, root: next)
        picker.search(SearchQuery("md"))
        await fulfillment(of: [complete], timeout: 3)
        picker.stop()
    }
}
