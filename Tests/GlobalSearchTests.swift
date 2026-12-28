import AppKit
import XCTest
@testable import ItsypadCore

final class GlobalSearchTests: XCTestCase {

    private func source(_ name: String, _ content: String, id: UUID = UUID()) -> TabData {
        TabData(id: id, name: name, content: content)
    }

    @MainActor
    private func waitForResults(_ view: GlobalSearchView) async throws {
        for _ in 0..<300 where view.pending { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(view.pending)
        view.layoutSubtreeIfNeeded()
    }

    @MainActor
    func testGlobalSearchAndGoToShareLayoutAndKeepMatchEmphasis() async throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let tabs = [TabData(name: "Travel", content: "Book train tickets"), TabData(name: "Ideas")]

        func results(_ view: GlobalSearchView, query: String) async throws -> NSTableView {
            window.contentView = view
            view.onResultsHeight = { [weak window] height in
                window?.setContentSize(NSSize(width: frame.width, height: height))
            }
            view.prepareForDisplay(query: query)
            try await waitForResults(view)
            return try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTableView)
        }

        func label(_ table: NSTableView, _ row: Int) throws -> NSTextField {
            let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView
            return try XCTUnwrap(cell?.textField)
        }

        let goTo = GlobalSearchView(frame: frame)
        goTo.navigationProvider = { (tabs, tabs.first) }
        defer { goTo.stopNavigation() }
        let destinations = try await results(goTo, query: "")
        let title = try label(destinations, 0)
        let font = try XCTUnwrap(title.font)
        let x = title.convert(.zero, to: destinations).x
        let height = window.frame.height
        XCTAssertEqual(font, NSFont.systemFont(ofSize: 13, weight: .medium))
        XCTAssertEqual(destinations.rowHeight, 36)

        let search = GlobalSearchView(frame: frame)
        search.navigationProvider = { (tabs, tabs.first) }
        defer { search.stopNavigation() }
        let matches = try await results(search, query: ">train")
        XCTAssertEqual(window.frame.height, height)
        XCTAssertEqual(matches.rowHeight, destinations.rowHeight)
        XCTAssertEqual(matches.selectedRow, 1)
        let header = try label(matches, 0)
        let snippet = try label(matches, 1)
        XCTAssertEqual(header.convert(.zero, to: matches).x, x, accuracy: 0.5)
        XCTAssertEqual(snippet.convert(.zero, to: matches).x, x + 16, accuracy: 0.5)
        let text = snippet.attributedStringValue
        XCTAssertEqual(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, font)
        XCTAssertEqual(text.attribute(.font, at: 5, effectiveRange: nil) as? NSFont,
                       NSFont.systemFont(ofSize: font.pointSize, weight: .bold))
    }

    @MainActor
    func testChangingQueryAfterScrollingRevealsFirstGroupHeading() async throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let view = GlobalSearchView(frame: frame)
        window.contentView = view
        let tab = source("Travel", String(repeating: "Train tickets\n", count: 30))
        view.navigationProvider = { ([tab], tab) }
        defer { view.stopNavigation() }
        view.prepareForDisplay(query: "train")
        try await waitForResults(view)
        let table = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTableView)
        table.scrollRowToVisible(table.numberOfRows - 1)
        XCTAssertGreaterThan(table.visibleRect.minY, 0)
        view.prepareForDisplay(query: "ticket")
        try await waitForResults(view)
        XCTAssertEqual(table.selectedRow, 1)
        XCTAssertTrue(table.visibleRect.contains(table.rect(ofRow: 0)))
    }

    @MainActor
    func testCombinedResultsKeyboardNavigationAndScopeSwitching() async throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let view = GlobalSearchView(frame: frame)
        window.contentView = view
        let title = source("Train timetable", "Noon")
        let trip = source("Packing", "🐈 Train tickets")
        let other = source("Travel", "Train station")
        view.navigationProvider = { ([title, trip, other], trip) }
        var target: GoToResult.Target?
        view.onNavigate = { target = $0 }
        defer { view.stopNavigation() }
        view.prepareForDisplay(query: "train")
        try await waitForResults(view)
        let table = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTableView)
        let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSearchField }.first)
        let button = try XCTUnwrap(view.subviews.compactMap { $0 as? NSPopUpButton }.first)
        let editor = NSTextView()
        func send(_ command: Selector) {
            XCTAssertTrue(view.control(field, textView: editor, doCommandBy: command))
        }
        XCTAssertEqual(table.numberOfRows, 5)
        XCTAssertEqual(table.selectedRow, 0)
        send(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(target, .tab(title.id))
        send(#selector(NSResponder.moveDown(_:)))
        XCTAssertEqual(table.selectedRow, 2)
        send(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(target, .match(trip.id, NSRange(location: 3, length: 5)))
        send(#selector(NSResponder.moveDown(_:)))
        XCTAssertEqual(table.selectedRow, 4)
        send(#selector(NSResponder.moveUp(_:)))
        XCTAssertEqual(table.selectedRow, 2)

        button.selectItem(at: try XCTUnwrap(SearchQuery.Scope.allCases.firstIndex(of: .text)))
        XCTAssertTrue(button.sendAction(button.action, to: button.target))
        try await waitForResults(view)
        XCTAssertEqual(view.scope, .text)
        XCTAssertEqual(field.stringValue, "train")
        XCTAssertEqual(table.numberOfRows, 4)
        XCTAssertEqual(table.selectedRow, 1)
        view.selectScope(.all)
        try await waitForResults(view)
        XCTAssertEqual(field.stringValue, "train")
        XCTAssertEqual(table.selectedRow, 0)
        XCTAssertEqual(table.numberOfRows, 5)
    }

    @MainActor
    func testMatchingTabReplacesHeadingAndFirstLineOnlyInAll() async throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 600, height: 420)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let view = GlobalSearchView(frame: frame)
        window.contentView = view
        let tab = source("Trainline", "Trainline\r\n🚆 train tickets")
        view.navigationProvider = { ([tab], tab) }
        var target: GoToResult.Target?
        view.onNavigate = { target = $0 }
        defer { view.stopNavigation() }
        view.prepareForDisplay(query: "train")
        try await waitForResults(view)
        let table = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTableView)
        let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSearchField }.first)
        let editor = NSTextView()
        func send(_ command: Selector) {
            XCTAssertTrue(view.control(field, textView: editor, doCommandBy: command))
        }
        func cell(_ row: Int) throws -> NSTableCellView {
            try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)
        }

        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertEqual(try cell(0).textField?.stringValue, tab.name)
        XCTAssertEqual(try cell(1).textField?.stringValue, "🚆 train tickets")
        XCTAssertTrue(try cell(0).subviews.compactMap { $0 as? NSTextField }.allSatisfy(\.isHidden))
        send(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(target, .tab(tab.id))
        send(#selector(NSResponder.moveDown(_:)))
        send(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(target, .match(tab.id, (tab.content as NSString).range(of: "train")))

        view.selectScope(.text)
        try await waitForResults(view)
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(table.selectedRow, 1)
        XCTAssertEqual(try cell(1).textField?.stringValue, tab.name)
        send(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(target, .match(tab.id, NSRange(location: 0, length: 5)))
    }

    @MainActor
    func testSameNameTabsKeepTheirOwnMatchesAndCounts() async throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 300, height: 420)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let view = GlobalSearchView(frame: frame)
        window.contentView = view
        let tabs = [source("Train", "Train\nTrain A\nTrain B"), source("Train", "Train\nTrain C")]
        view.navigationProvider = { (tabs, tabs.first) }
        defer { view.stopNavigation() }
        view.prepareForDisplay(query: "train")
        try await waitForResults(view)
        let table = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTableView)
        let cells = (0..<table.numberOfRows).compactMap { table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView }
        XCTAssertEqual(cells.compactMap { $0.textField?.stringValue }, ["Train", "Train A", "Train B", "Train", "Train C"])
        let headings = cells.filter { $0.textField?.stringValue == "Train" }
        func counts(in cell: NSTableCellView) -> [String] {
            cell.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }.map(\.stringValue)
        }
        let two = String(localized: "search.global.match_many", defaultValue: "\(2) matches")
        XCTAssertEqual(headings.map(counts), [[two], []])
    }

    @MainActor
    func testPrefixTargetsAndReturnDuringSearch() async throws {
        _ = NSApplication.shared
        let tab = TabData(name: "Travel", content: "# Plan\n\nFirst stop", language: "markdown")
        let view = GlobalSearchView()
        view.navigationProvider = { ([tab], tab) }
        var targets: [GoToResult.Target] = []
        view.onNavigate = { targets.append($0) }
        defer { view.stopNavigation() }
        let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSearchField }.first)
        func submit(_ query: String, _ scope: SearchQuery.Scope = .all) {
            view.prepareForDisplay(query: query, scope: scope)
            XCTAssertTrue(view.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        }
        submit("#plan")
        try await waitForResults(view)
        submit(":3")
        try await waitForResults(view)
        submit(">stop")
        try await waitForResults(view)
        submit("# Plan", .text)
        try await waitForResults(view)
        XCTAssertEqual(targets, [.heading(tab.id, 0), .line(tab.id, 8),
                                 .match(tab.id, NSRange(location: 14, length: 4)),
                                 .match(tab.id, NSRange(location: 0, length: 6))])
        submit(">first")
        view.selectScope(.all)
        try await waitForResults(view)
        XCTAssertEqual(field.stringValue, "first")
        XCTAssertEqual(targets.count, 4)
    }

    @MainActor
    func testPickerSwitchesInPlaceAndRevealsTextInAnotherTab() async throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TabStore(sessionURL: url)
        let note = TabData(name: "Travel", content: "🐈 Train tickets")
        store.tabs = [note]
        store.selectedTabID = note.id
        let editor = EditorCoordinator(tabStore: store)
        editor.newTab()
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: .titled, backing: .buffered, defer: false)
        let picker = GlobalSearchController()
        picker.navigationProvider = { editor.navigationTabs() }
        picker.onNavigate = { editor.navigate(to: $0) }
        defer { picker.dismiss() }
        picker.toggle(over: parent)
        let panel = try XCTUnwrap(parent.childWindows?.first)
        let view = try XCTUnwrap(panel.contentView?.subviews.compactMap { $0 as? GlobalSearchView }.first)
        let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSearchField }.first)
        let input = try XCTUnwrap(field.currentEditor() as? NSTextView)
        input.insertText("train", replacementRange: input.selectedRange())
        picker.toggle(over: parent, scope: .text)
        try await waitForResults(view)
        XCTAssertTrue(parent.childWindows?.first === panel)
        XCTAssertTrue(panel.firstResponder === input)
        XCTAssertEqual(field.stringValue, "train")
        XCTAssertEqual(view.scope, .text)
        input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertFalse(picker.isVisible)
        XCTAssertEqual(editor.navigationTabs().1?.id, note.id)
        XCTAssertEqual(editor.activeTextView()?.selectedRange(), NSRange(location: 3, length: 5))

        picker.toggle(over: parent, scope: .text)
        XCTAssertEqual(field.stringValue, "")
        XCTAssertEqual(view.scope, .text)
        field.currentEditor()?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertFalse(picker.isVisible)
    }

    // MARK: - Empty / no results

    func testEmptyQueryReturnsNothing() {
        let results = GlobalSearch.run(query: "", in: [source("A", "hello world")])
        XCTAssertTrue(results.isEmpty)
    }

    func testWhitespaceQueryReturnsNothing() {
        let results = GlobalSearch.run(query: "   ", in: [source("A", "hello world")])
        XCTAssertTrue(results.isEmpty)
    }

    func testNoMatchExcludesTab() {
        let results = GlobalSearch.run(query: "zzz", in: [source("A", "hello world")])
        XCTAssertTrue(results.isEmpty)
    }

    // MARK: - Content matches

    func testSingleContentMatch() {
        let results = GlobalSearch.run(query: "hello", in: [source("A", "hello world")])
        XCTAssertEqual(results.count, 1)
        let match = results[0].matches[0]
        XCTAssertEqual(match.range, NSRange(location: 0, length: 5))
        XCTAssertEqual(match.lineNumber, 1)
        XCTAssertEqual(match.snippet, "hello world")
        XCTAssertEqual(match.highlightRange, NSRange(location: 0, length: 5))
    }

    func testCaseInsensitive() {
        let results = GlobalSearch.run(query: "HELLO", in: [source("A", "say hello there")])
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].matches[0].range, NSRange(location: 4, length: 5))
    }

    func testMultipleMatchesAcrossLinesWithLineNumbers() {
        let content = "hello world\nfoo bar\nbaz hello"
        let results = GlobalSearch.run(query: "hello", in: [source("A", content)])
        XCTAssertEqual(results.count, 1)
        let matches = results[0].matches
        XCTAssertEqual(matches.count, 2)

        XCTAssertEqual(matches[0].lineNumber, 1)
        XCTAssertEqual(matches[0].range, NSRange(location: 0, length: 5))

        XCTAssertEqual(matches[1].lineNumber, 3)
        XCTAssertEqual(matches[1].range, NSRange(location: 24, length: 5))
        XCTAssertEqual(matches[1].snippet, "baz hello")
        XCTAssertEqual(matches[1].highlightRange, NSRange(location: 4, length: 5))
    }

    func testLeadingWhitespaceTrimmedAndHighlightAdjusted() {
        let results = GlobalSearch.run(query: "code", in: [source("A", "\t\tlet code = 1")])
        let match = results[0].matches[0]
        XCTAssertEqual(match.snippet, "let code = 1")
        XCTAssertEqual(match.highlightRange, NSRange(location: 4, length: 4))
    }

    func testLongLineTruncatedWithEllipsisAroundMatch() {
        let prefix = String(repeating: "x", count: 200)
        let content = prefix + "NEEDLE" + String(repeating: "y", count: 200)
        let results = GlobalSearch.run(query: "needle", in: [source("A", content)])
        let match = results[0].matches[0]

        XCTAssertTrue(match.snippet.hasPrefix("…"), "expected leading ellipsis")
        XCTAssertTrue(match.snippet.hasSuffix("…"), "expected trailing ellipsis")
        XCTAssertTrue(match.snippet.count <= GlobalSearch.snippetMaxLength + 2)

        // The highlighted slice should be the needle.
        let ns = match.snippet as NSString
        XCTAssertEqual(ns.substring(with: match.highlightRange).lowercased(), "needle")
    }

    func testMatchesCappedPerTab() {
        let content = String(repeating: "a\n", count: GlobalSearch.maxMatchesPerTab + 20)
        let results = GlobalSearch.run(query: "a", in: [source("A", content)])
        XCTAssertEqual(results[0].matches.count, GlobalSearch.maxMatchesPerTab)
    }

    // MARK: - Name matches

    func testOmittingTitleLinePreservesLongerLinesAndTheFullMatchLimit() {
        let longer = source("Train", "Train schedule")
        let exact = source("Train", "  Train  \n" + String(repeating: "Train\n", count: 60))
        let only = source("Train", "Train")
        let groups = GlobalSearch.run(query: "tra", in: [longer, exact, only],
                                      omittingTitleLinesFor: [longer.id, exact.id, only.id])
        XCTAssertEqual(groups.map(\.tabID), [longer.id, exact.id])
        XCTAssertEqual(groups.first?.matches.first?.snippet, "Train schedule")
        XCTAssertEqual(groups.last?.matches.count, GlobalSearch.maxMatchesPerTab)
        XCTAssertEqual(groups.last?.matches.first?.lineNumber, 2)
    }

    func testNameOnlyMatchDoesNotDuplicateTabAsTextResult() {
        let results = GlobalSearch.run(query: "notes", in: [source("My notes", "nothing relevant here")])
        XCTAssertTrue(results.isEmpty)
    }

    func testNameAndContentMatchPrefersContentMatches() {
        let results = GlobalSearch.run(query: "todo", in: [source("todo list", "todo: buy milk")])
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].matches.count, 1)
        XCTAssertEqual(results[0].matches[0].highlightRange, NSRange(location: 0, length: 4))
    }

    // MARK: - Multiple tabs

    func testResultsPreserveTabOrderAndOnlyIncludeMatches() {
        let a = source("A", "apple")
        let b = source("B", "banana")
        let c = source("C", "cherry apple")
        let results = GlobalSearch.run(query: "apple", in: [a, b, c])
        XCTAssertEqual(results.map(\.tabID), [a.id, c.id])
    }
}
