import WebKit
import XCTest
@testable import ItsypadCore

extension MarkdownWebViewTests {
    private var chooseAction: String {
        """
        const choose = (menu, action) => {
            document.querySelector('[data-menu=' + menu + ']').click();
            document.querySelector('#choices [data-action=' + action + ']').click();
        };
        """
    }

    func testStabilityReferenceTitleIsNeverTheEditedParagraph() async throws {
        for prefix in ["[a]: https://example.com \"hello\"\n\n", "[a]: https://example.com\r\n\"hello\"\r\n\r\n"] {
            try await withDocument(prefix + "hello") { web, text, _ in
                try await click(web, "p", x: 0.03)
                try await press(web, "Right", .command)
                try await press(web, "x")
                XCTAssertEqual(text.string, prefix + "hellox")
            }
        }
    }

    func testStabilityDropAfterAnEarlierEdit() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let image = tmp.appendingPathComponent("pic.png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: image)
        try await withDocument("First\n\nSecond\n\nThird") { web, text, _ in
            let handler = try XCTUnwrap(web.configuration.urlSchemeHandler(forURLScheme: "itsypad-image") as? MarkdownImages)
            handler.folder = tmp
            try await click(web, "p", x: 0.02)
            try await press(web, "x")
            let before = text.string
            let raw = try await js(web, """
                (() => {
                    const b = document.querySelector('section:nth-child(2)').getBoundingClientRect();
                    return [b.x + 10, b.y + 5];
                })()
                """)
            let pos = try XCTUnwrap(raw as? [Double])
            let view = try XCTUnwrap(web as? MarkdownWebView)
            view.pageZoom = 1.25
            let scaled = view.documentPoint(CGPoint(x: 125, y: view.isFlipped ? 50 : view.bounds.height - 50))
            XCTAssertEqual(scaled.x, 100, accuracy: 0.01)
            XCTAssertEqual(scaled.y, 40, accuracy: 0.01)
            view.pageZoom = 1
            view.dropImages?([image], CGPoint(x: pos[0], y: pos[1]))
            try await Task.sleep(nanoseconds: 240_000_000)
            XCTAssertEqual(text.string, before.replacingOccurrences(of: "Third", with: "![pic](pic.png)\n\nThird"))
            let width = try await js(web, "document.querySelector('main img')?.naturalWidth")
            XCTAssertEqual(width as? Int, 2)
        }
    }

    func testStabilityTypingIntoAnIndentedCodeGap() async throws {
        try await withDocument("    one\n\n    three") { web, text, _ in
            try await click(web, "pre code", x: 0.2)
            try await press(web, "x")
            try await press(web, "Escape")
            XCTAssertEqual(text.string, "    one\n    x\n    three")
            let count = try await js(web, "document.querySelectorAll('pre').length")
            XCTAssertEqual(count as? Int, 1)
        }
    }

    func testStabilityEmptyFenceLanguageChange() async throws {
        try await withDocument("~~~\n~~~\n\nAfter") { web, text, _ in
            try await click(web, "pre code")
            _ = try await js(web, chooseAction + "choose('styling','fence'); document.querySelector('[data-action=swift]').click()")
            XCTAssertEqual(text.string, "```swift\n\n```\n\nAfter")
        }
    }

    func testStabilityChangeEmptyMarkersToHeadingOrBody() async throws {
        for (marker, selector, action, expected) in [("-", "li span", "h2", "## x"), ("~~~\n~~~", "pre code", "body", "x")] {
            try await withDocument(marker + "\n\nAfter") { web, text, _ in
                _ = try await js(web, chooseAction + "document.querySelector('\(selector)').click();choose('format','\(action)')")
                try await press(web, "x")
                XCTAssertEqual(text.string, expected + "\n\nAfter")
            }
        }
    }

    func testStabilityDragHostKeepsRowsInPlace() async throws {
        let note = "Intro\n\n- One\n- Two\n- Three\n\nAfter"
        try await withDocument(note) { web, text, _ in
            // Older WebKit preserves whitespace on plaintext editing hosts.
            // A mouse-down must not turn HTML separators into extra lines.
            let positions = "Array.from(document.querySelectorAll('li, p'), el => el.getBoundingClientRect().top)"
            let before = try await js(web, """
                const defaults = document.createElement('style');
                defaults.textContent = ':where(main[contenteditable],section[contenteditable]) { white-space: pre-wrap }';
                document.head.append(defaults);
                \(positions)
                """)
            try await click(web, "li:nth-child(2) > span")
            let target = try await point(web, "li:last-child > span")
            try await expectEvent(web, "mousedown")
            try mouse(web, .leftMouseDown, at: target)
            try await settle(web, "mouse-down")
            let during = try await js(web, positions)
            try mouse(web, .leftMouseUp, at: target)
            XCTAssertEqual(try XCTUnwrap(during as? [Double]), try XCTUnwrap(before as? [Double]))
            XCTAssertEqual(text.string, note)
        }
    }

    func testStabilityIdleSelectionStopsAtDocumentEdge() async throws {
        try await withDocument("One\n\nTwo") { web, text, _ in
            web.window?.makeFirstResponder(web)
            // A page selection can start in a text node and end in the toolbar.
            _ = try await js(web, """
                getSelection().setBaseAndExtent(document.querySelector('p').firstChild, 1,
                    document.querySelector('aside b').firstChild, 1)
                """)
            try await press(web, "x")
            XCTAssertEqual(text.string, "Ox")
        }
    }

    func testStabilityIdleSelectAllWithSingleBlockOrList() async throws {
        for source in ["One", "- One\n- Two", "# Heading\n\nTwo"] {
            try await withDocument(source) { web, text, _ in
                web.window?.makeFirstResponder(web)
                web.selectAll(nil)
                try await press(web, "x")
                XCTAssertEqual(text.string, "x", source)
                try historyKey(web)
                try await Task.sleep(nanoseconds: 120_000_000)
                XCTAssertEqual(text.string, source)
            }
        }
    }

    func testStabilityFormattingNewlyTypedListRowRemovesOldMarker() async throws {
        try await withDocument("- One\n\nAfter") { web, text, _ in
            try await click(web, "li span", x: 0.99)
            try await press(web, "Enter")
            try await press(web, "x")
            _ = try await js(web, chooseAction + "choose('format','h2')")
            XCTAssertEqual(text.string, "- One\n\n## x\n\nAfter")
        }
    }

    func testStabilityPromoteShortTableRow() async throws {
        try await withDocument("| A | B |\n|---|---|\n| 1 |\n| 2 | 3 |") { web, text, _ in
            _ = try await js(web, chooseAction + "document.querySelector('th').click();choose('table','deleteRow');")
            let headers = try await js(web, "Array.from(document.querySelectorAll('th'), th => th.textContent.trim())")
            XCTAssertEqual(headers as? [String], ["1", ""])
            XCTAssertTrue(text.string.hasSuffix("\n|---|---|\n| 2 | 3 |"))
        }
    }

    func testStabilityTypingAfterInlineCode() async throws {
        try await withDocument("Run `ls`") { web, text, _ in
            try await click(web, "p", x: 0.03)
            try await press(web, "Right", .command)
            _ = try await js(web, "document.execCommand('insertText', false, ' now')")
            XCTAssertEqual(text.string, "Run `ls` now")
        }
    }

    func testStabilityTypingAroundLinkAndHTML() async throws {
        for source in ["[site](https://example.com)", "<kbd>Q</kbd>"] {
            try await withDocument(source) { web, text, _ in
                _ = try await js(web, "document.querySelector('p').click()")
                try await press(web, "Left", .command)
                try await press(web, "x")
                try await press(web, "Right", .command)
                try await press(web, "a")
                XCTAssertEqual(text.string, "x" + source + "a")
            }
        }
    }

    func testStabilitySelectAllFromIdleDocument() async throws {
        try await withDocument("One\n\nTwo") { web, text, _ in
            web.window?.makeFirstResponder(web)
            _ = try await js(web, "document.execCommand('selectAll')")
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, "")
        }
    }

    func testStabilityLinkFieldHasItsOwnUndoAndRedo() async throws {
        try await withDocument("Title") { web, text, _ in
            try await click(web, "p", x: 0.01)
            try await press(web, "x")
            let before = text.string
            _ = try await js(web, "document.querySelector('[data-format=link]').click();")
            try await press(web, "a")
            for redo in [false, true] {
                try historyKey(web, redo: redo)
                try await Task.sleep(nanoseconds: 150_000_000)
                let value = try await js(web, "document.activeElement.value")
                XCTAssertEqual(value as? String, redo ? "a" : "")
                XCTAssertEqual(text.string, before)
            }
            try await press(web, "Escape")
            try historyKey(web)
            try await Task.sleep(nanoseconds: 150_000_000)
            XCTAssertEqual(text.string, "Title")
        }
    }
}

@MainActor
final class StorageStabilityTests: XCTestCase {
    func testStabilitySaveAsCannotOverwriteAnotherOpenTab() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let url = tmp.appendingPathComponent("file.md")
        let store = TabStore(sessionURL: tmp.appendingPathComponent("session.json"))
        try "alpha".write(to: url, atomically: true, encoding: .utf8)
        let note = TabData(content: "beta", isDirty: true)
        store.tabs = [note]
        _ = try store.openFile(url: url)
        XCTAssertFalse(store.saveFileAs(id: note.id) { _ in url })
        let alias = tmp.appendingPathComponent("alias.md")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: url)
        XCTAssertFalse(store.saveFileAs(id: note.id) { _ in alias })
        XCTAssertEqual(try store.openFile(url: alias).id, store.tabs[1].id)
        XCTAssertEqual(store.tabs.filter { $0.fileURL == url }.count, 1)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "alpha")
        XCTAssertTrue(store.tabs[0].isDirty)
    }

    func testStabilityMissingCorruptFileDoesNotPreventFutureSaves() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let url = tmp.appendingPathComponent("broken.json")
        let file = JSONFile<[String]>(url)
        try Data([0]).write(to: url)
        _ = file.restore()
        try FileManager.default.removeItem(at: url)
        try file.write(["draft"])
        try file.write(["second"])
        XCTAssertEqual(file.restore(), ["second"])
    }

    func testStabilityLineEditsPreserveCRLFAndFinalLine() async throws {
        let raw = "one\r\ntwo"
        let line = (raw as NSString).lineRange(for: NSRange(location: 0, length: 0))
        XCTAssertEqual(ListHelper.swapLines(raw, lineRange: line, direction: .down)?.newText, "two\r\none")
        let text = EditorTextView(frame: .zero)
        text.string = raw
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.toggleChecklist()
        XCTAssertEqual(text.string, "- [ ] one\r\ntwo")
        text.string = raw
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.duplicateLine()
        XCTAssertEqual(text.string, "one\r\none\r\ntwo")
        text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        text.duplicateLine()
        XCTAssertEqual(text.string, "one\r\none\r\ntwo\r\ntwo")
        text.string = "one\r\ntwo\nthree\r\nfour"
        text.setSelectedRange(NSRange(location: 0, length: 12))
        text.toggleChecklist()
        XCTAssertEqual(text.string, "- [ ] one\r\n- [ ] two\n- [ ] three\r\nfour")
    }

    func testStabilityRepeatedEditorAttachmentHasOneGutterWidth() async throws {
        let gutter = LineNumberGutterView()
        let text = EditorTextView(frame: .zero)
        let scroll = NSScrollView()
        gutter.translatesAutoresizingMaskIntoConstraints = false
        for i in 0..<6 {
            gutter.attach(to: scroll, textView: text)
            gutter.updateVisibility(i.isMultiple(of: 2), lineCount: 1234)
        }
        let widths = gutter.constraints.filter { $0.identifier == "gutterWidth" }
        XCTAssertEqual(widths.count, 1)
        XCTAssertEqual(widths.first?.constant, 1)
    }

    func testStabilitySearchWinsOverRestoredReadingPosition() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TabStore(sessionURL: url)
        var note = TabData(content: "# Example\n\nFind this", language: "markdown")
        note.markdownMode = .document
        note.markdownAnchor = 2
        store.tabs = [note]
        store.selectedTabID = note.id
        let editor = EditorCoordinator(tabStore: store)
        let target = (note.content as NSString).range(of: "this")
        editor.revealMatch(tabStoreID: note.id, range: target)
        try await Task.sleep(nanoseconds: 80_000_000)
        let view = try XCTUnwrap(editor.activeTextView())
        XCTAssertEqual(editor.markdownMode, .source)
        XCTAssertNil(view.pendingMarkdownAnchor)
        XCTAssertEqual(view.selectedRange(), target)
    }
}
