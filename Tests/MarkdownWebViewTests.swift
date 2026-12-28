import WebKit
import XCTest
@testable import ItsypadCore

@MainActor
final class MarkdownWebViewTests: XCTestCase {
    private let pasteboard = NSPasteboard.withUniqueName()
    private var contextMenu: NSMenu?
    private var sourceOffset: Int?

    private let fixture = """
    ---
    title: 🍏
    ---
    # A note

    Plain **bold** text 🐈

    - [ ] Same
    - [ ] Same

    ## Another heading

    | Key | Value |
    |---|---|
    | A | ==yes== |

    ```swift
    let a = 1
    ```
    """.replacingOccurrences(of: "\n", with: "\r\n")

    func withDocument(_ source: String, mode: MarkdownMode = .document, focus: Bool = false, theme: EditorTheme = .light, breaks: Bool = false,
                      size: NSSize = NSSize(width: 720, height: 670), indent: String = "    ", tabWidth: Int = 4,
                      test: (WKWebView, EditorTextView, MarkdownPage) async throws -> Void) async throws {
        _ = NSApplication.shared
        let text = EditorTextView(frame: .zero)
        text.allowsUndo = true
        text.isRichText = false
        text.string = source
        let page = MarkdownPage(source: source, fileURL: nil, mode: mode)
        let coordinator = MarkdownPreviewView.Coordinator(page: page, textView: text, pasteboard: pasteboard) { [weak self] in
            self?.sourceOffset = $0
        }
        coordinator.presentMenu = { [weak self] menu, _, _ in self?.contextMenu = menu }
        let web = coordinator.makeWebView()
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = web
        defer {
            coordinator.stop()
            window.contentView = nil
            pasteboard.releaseGlobally()
        }
        coordinator.update(source: source, folder: nil, theme: theme, syntax: "itsypad",
                           width: 680, fontSize: 14, breaks: breaks, focus: focus, indent: indent, tabWidth: tabWidth)
        for _ in 0..<100 {
            if (try? await js(web, "document.querySelector('main')?.childElementCount > 0")) as? Bool == true {
                try await traceInteractions(web) { try await test(web, text, page) }
                return
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        await attachDocument(web)
        XCTFail("Document did not render")
    }

    func js(_ web: WKWebView, _ script: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            web.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                continuation.resume(with: result)
            }
        }
    }

    private let menuScript = """
        const choose = (menu, action) => {
            document.querySelector('[data-menu=' + menu + ']').click();
            document.querySelector('#choices [data-action=' + action + ']').click();
        };
        """

    func testNativeIndentedCodeKeepsFrameCopyAndSourceIndentation() async throws {
        let body = "tell application \"Foo\"\n    beep\nend tell"
        for indent in ["    ", "\t"] {
            let source = "Before\r\n\r\n" + body.split(separator: "\n").map { indent + $0 }.joined(separator: "\r\n") + "\r\n\r\nAfter"
            try await withDocument(source) { web, text, _ in
                try await click(web, "pre code", x: 0.99)
                try await active(web, body)
                try await press(web, "x")
                let edited = source.replacingOccurrences(of: "beep", with: "beepx")
                XCTAssertEqual(text.string, edited)
                try await click(web, "pre header button")
                XCTAssertEqual(pasteboard.string(forType: .string), body.replacingOccurrences(of: "beep", with: "beepx"))
                try await press(web, "Enter")
                try await press(web, "b")
                let expanded = edited.replacingOccurrences(of: "beepx", with: "beepx\r\n" + indent + "b")
                XCTAssertEqual(text.string, expanded)
                try await press(web, "Escape")
                let read = try await js(web, "document.querySelector('pre code').textContent")
                XCTAssertEqual(read as? String, body.replacingOccurrences(of: "beep", with: "beepx\nb"))
                try await click(web, "section:last-child p", x: 0.99)
                try await press(web, "Up")
                try await active(web, try XCTUnwrap(read as? String))
                try await press(web, "Down")
                try await active(web, "After")
            }
        }
    }

    func testFormatListsAndCodeMenus() async throws {
        try await withDocument("Note\r\n\r\nUnchanged") { web, text, _ in
            _ = try await js(web, menuScript + "document.querySelector('p').click()")
            for (menu, action, expected) in [
                ("format", "h3", "### Note"), ("format", "body", "Note"),
                ("list", "tasks", "- [ ] Note"), ("list", "numbers", "1. Note"),
                ("list", "bullets", "- Note"), ("list", "none", "Note"),
                ("styling", "quote", "> Note"), ("styling", "none", "Note"),
                ("format", "plain", "```\r\nNote\r\n```")
            ] {
                _ = try await js(web, "choose('\(menu)', '\(action)')")
                XCTAssertEqual(text.string, expected + "\r\n\r\nUnchanged", action)
            }
            let code = try await js(web, """
                choose('styling','fence');
                document.querySelector('[data-action=swift]').click();
                document.querySelector('pre textarea').value
            """)
            XCTAssertEqual(code as? String, "Note")
            XCTAssertEqual(text.string, "```swift\r\nNote\r\n```\r\n\r\nUnchanged")
            _ = try await js(web, "choose('format', 'body')")
            XCTAssertEqual(text.string, "Note\r\n\r\nUnchanged")
        }
    }

    func testChangingDraftStyleDoesNotLeaveOldMarkers() async throws {
        try await withDocument("") { web, text, _ in
            _ = try await js(web, menuScript + """
                choose('format','h1');
                choose('format','h2');
                document.execCommand('insertText', false, 'Plan');
            """)
            XCTAssertEqual(text.string, "## Plan")
            _ = try await js(web, """
                choose('list','tasks');
                document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter'}));
                choose('list','bullets');
            """)
            XCTAssertEqual(text.string, "- [ ] Plan")
            _ = try await js(web, "document.execCommand('insertText', false, 'Book')")
            XCTAssertEqual(text.string, "- [ ] Plan\n- Book")
        }
    }

    func testTableKeepsShortLinksTogetherAndWrapsProse() async throws {
        let links = [54, 92, 117, 127].map { "[#\($0)](https://example.org/\($0))" }.joined(separator: " · ")
        let prose = String(repeating: "A longer description should wrap. ", count: 6)
        let source = "| Open Mac issues | What remains | Recommendation |\n|---|---|---|\n| \(links) | \(prose) | \(prose) |"
        try await withDocument(source) { web, text, _ in
            let result = try await js(web, """
                const [links, prose] = document.querySelectorAll('td');
                const positions = [...links.querySelectorAll('a')].map(a => a.getBoundingClientRect().top);
                const lines = document.createRange();
                lines.selectNodeContents(prose);
                positions.length === 4 && new Set(positions).size === 1 && lines.getClientRects().length > 1 &&
                    getComputedStyle(links).verticalAlign === 'top' &&
                    document.querySelector('table').offsetWidth <= document.querySelector('main').clientWidth
            """)
            XCTAssertEqual(result as? Bool, true)
            XCTAssertEqual(text.string, source)
        }
    }

    private func perform(_ title: String, in menu: NSMenu?) throws {
        let item = try XCTUnwrap(menu?.item(withTitle: title))
        XCTAssertTrue(item.isEnabled)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
    }

    func testNativeDeleteCodeFromContextMenu() async throws {
        let note = "Intro\n\n~~~bash\nadf\n~~~\n\nAfter"
        try await withDocument(note) { web, text, _ in
            _ = try await js(web, """
                document.querySelector('pre code').dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, cancelable:true, button:2}))
                """)
            try perform("Delete code block", in: contextMenu)
            _ = try await js(web, "true")
            XCTAssertEqual(text.string, "Intro\n\nAfter")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
        }
        try await withDocument(note, mode: .split) { web, _, _ in
            let count = try await js(web, "document.querySelectorAll('pre [data-action=deleteCode]').length")
            XCTAssertEqual(count as? Int, 0)
        }
    }

    func testRightClickFormattingAndSource() async throws {
        try await withDocument("## Heading\n\nA morning walk") { web, text, _ in
            _ = try await js(web, """
                const rightClick = el => el.dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, cancelable:true, button:2}));
                const p = document.querySelector('p');
                getSelection().setBaseAndExtent(p.firstChild,2,p.firstChild,9);
                rightClick(p);
            """)
            let menu = try XCTUnwrap(contextMenu)
            XCTAssertNotNil(menu.item(withTitle: "Insert table"))
            XCTAssertTrue(menu.item(withTitle: "Copy")?.isEnabled == true)
            try perform("Bold", in: menu)
            _ = try await js(web, "rightClick(document.activeElement)")
            XCTAssertEqual(text.string, "## Heading\n\nA **morning** walk")
            try perform("Heading 3", in: contextMenu?.item(withTitle: "Formatting")?.submenu)
            _ = try await js(web, "rightClick(document.activeElement)")
            XCTAssertEqual(text.string, "## Heading\n\n### A **morning** walk")
            try perform("Show source", in: contextMenu)
            _ = try await js(web, "true")
            XCTAssertEqual(sourceOffset, 16)
        }
    }

    func testInsertTableFromContextMenuKeepsFollowingProseSeparate() async throws {
        try await withDocument("# Plan\nNext paragraph") { web, text, _ in
            _ = try await js(web, """
                document.querySelector('h1').dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, cancelable:true}));
            """)
            try perform("Insert table", in: contextMenu)
            let result = try await js(web, """
                document.querySelector('p')?.innerText === 'Next paragraph' &&
                document.querySelector('table').rows.length === 2 && document.querySelectorAll('th').length === 2
            """)
            XCTAssertEqual(result as? Bool, true)
            XCTAssertTrue(text.string.hasSuffix("\n\nNext paragraph"))
            XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("undo:"), to: web, from: nil))
            XCTAssertEqual(text.string, "# Plan\nNext paragraph")
        }
    }

    func testSplitLeavesWebKitContextMenuAlone() async throws {
        try await withDocument(fixture, mode: .split) { web, text, _ in
            let allowed = try await js(web, """
                document.querySelector('td').dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, cancelable:true}))
            """)
            XCTAssertEqual(allowed as? Bool, true)
            XCTAssertNil(contextMenu)
            XCTAssertEqual(text.string, fixture)
        }
    }

    func testContextMenuInTaskGutterTargetsThatRow() async throws {
        let note = "- [x] Done\n- [ ] Next"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:first-child span")
            _ = try await js(web, """
                const rect = document.querySelector('li:last-child input').getBoundingClientRect();
                const x = rect.right + 2, y = rect.top + rect.height / 2;
                document.elementFromPoint(x, y).dispatchEvent(new MouseEvent('contextmenu',
                    {bubbles:true, cancelable:true, button:2, clientX:x, clientY:y}));
                """)
            try await active(web, "Next")
            try perform("Show source", in: contextMenu)
            _ = try await js(web, "true")
            XCTAssertEqual(sourceOffset, (note as NSString).range(of: "Next").location)
            XCTAssertEqual(text.string, note)
        }
    }

    func testContextMenuTargetsClickedCellAfterEditingAnother() async throws {
        try await withDocument("| A | B |\n| --- | --- |\n|  |  |") { web, text, _ in
            _ = try await js(web, """
                document.querySelector('td').click();
                document.execCommand('insertText', false, 'Tokyo');
                document.querySelector('td:last-child').dispatchEvent(
                    new MouseEvent('contextmenu', {bubbles:true, cancelable:true, button:2}));
            """)
            let menu = try XCTUnwrap(contextMenu)
            XCTAssertNotNil(menu.item(withTitle: "Formatting")?.submenu?.item(withTitle: "Table")?.submenu)
            try perform("Add column after", in: menu)
            _ = try await js(web, "true")
            XCTAssertEqual(text.string, "| A | B | Column 3 |\n| --- | --- | --- |\n| Tokyo |  |  |")
        }
    }

    func testTableCommandsRespectAlignmentAndEscapedCells() async throws {
        let before = "Start 🐈\r\n\r\n"
        let after = "\r\n\r\nEnd"
        let table = "| A | B |\r\n|:---|---:|\r\n| a\\|b | **text** |"
        try await withDocument(before + table + after) { web, text, _ in
            let active = try await js(web, menuScript + """
                document.querySelector("td").click();
                !document.querySelector('[data-menu=table]').hidden &&
                    document.querySelector('[data-menu=format] span').innerText === 'Table' &&
                    document.activeElement.innerText === 'a|b'
            """)
            XCTAssertEqual(active as? Bool, true)
            _ = try await js(web, "choose('table','columnAfter')")
            let expanded = "| A | Column 3 | B |\r\n|:---| --- |---:|\r\n| a\\|b |  | **text** |"
            XCTAssertEqual(text.string, before + expanded + after)
            _ = try await js(web, """
                document.execCommand('insertText', false, 'a|b');
                choose('table','rowAbove');
            """)
            XCTAssertEqual(text.string, before + "| A | Column 3 | B |\r\n|:---| --- |---:|\r\n|  |  |  |\r\n| a\\|b | a\\|b | **text** |" + after)
            _ = try await js(web, "choose('table','deleteRow'); choose('table','deleteColumn')")
            XCTAssertEqual(text.string, before + table + after)
            _ = try await js(web, "choose('table','deleteTable')")
            XCTAssertEqual(text.string, before + "End")
            XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("undo:"), to: web, from: nil))
            XCTAssertEqual(text.string, before + table + after)
        }
    }

    func testTabAndReturnCanExtendTableAfterTyping() async throws {
        try await withDocument("| A | B |\n| --- | --- |\n|  |  |") { web, text, _ in
            let cell = try await js(web, menuScript + """
                const press = (key, shiftKey = false) => document.activeElement.dispatchEvent(
                    new KeyboardEvent('keydown', {key, shiftKey}));
                document.querySelector('td:last-child').click();
                document.execCommand('insertText', false, 'Done');
                press('Tab');
                document.execCommand('insertText', false, 'New');
                press('Enter');
                document.execCommand('insertText', false, 'Last');
                press('Enter', true);
                document.activeElement.innerText
            """)
            XCTAssertEqual(cell as? String, "New")
            XCTAssertEqual(text.string, "| A | B |\n| --- | --- |\n|  | Done |\n| New |  |\n| Last |  |")
        }
    }

    func testTableHeaderAndFinalColumnStayValid() async throws {
        try await withDocument("Name | City\n:--- | ---:\nAda | Paris") { web, text, _ in
            _ = try await js(web, menuScript + """
                document.querySelector('th').click();
                choose('table','rowAbove');
                choose('table','deleteRow');
                choose('table','columnBefore');
                choose('table','deleteColumn');
            """)
            // Inserting an empty first cell adds a leading pipe to the data row.
            XCTAssertEqual(text.string, "Name | City\n:--- | ---:\n|Ada | Paris")
            let disabled = try await js(web, """
                choose('table','deleteColumn');
                document.querySelector('[data-menu=table]').click();
                document.querySelector('[data-action=deleteColumn]').disabled
            """)
            XCTAssertEqual(disabled as? Bool, true)
            XCTAssertEqual(text.string, "| City|\n| ---:|\n| Paris|")
        }
    }

    func testInsertTableAndEditCells() async throws {
        try await withDocument("Note") { web, text, _ in
            let cells = try await js(web, menuScript + """
                document.querySelector('p').click();
                choose('styling','table');
                if (document.querySelector("td").offsetHeight < 24) throw Error("Empty row too small");
                document.execCommand('insertText', false, 'Stop');
                document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {key:'Tab'}));
                document.execCommand('insertText', false, 'Time');
                document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape'}));
                [...document.querySelectorAll('th')].map(cell => cell.innerText)
            """)
            XCTAssertEqual(cells as? [String], ["Stop", "Time"])
            XCTAssertEqual(text.string, "Note\n\n| Stop | Time |\n| --- | --- |\n|  |  |")
        }
    }

    func testStrikethroughAndLinkKeepSelection() async throws {
        try await withDocument("First stop") { web, text, _ in
            let label = try await js(web, """
                document.querySelector('p').click();
                const editor = document.querySelector('.inline-editor');
                getSelection().setBaseAndExtent(editor.firstChild,6,editor.firstChild,10);
                document.querySelector('[data-format=strike]').click();
                document.querySelector('[data-format=link]').click();
                const input = document.querySelector('#choices input');
                input.value = 'https://example.org';
                input.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter'}));
                editor.innerText === 'First stop' && getSelection().toString() === 'stop' &&
                    editor.querySelector('del a, a del').textContent === 'stop'
            """)
            XCTAssertEqual(label as? Bool, true)
            XCTAssertEqual(text.string, "First ~~[stop](https://example.org)~~")
        }
    }

    func testFormatDraggedTextBeforeEditorHasFocus() async throws {
        try await withDocument("## Before we go") { web, text, _ in
            let result = try await js(web, """
                const title = document.querySelector('h2').firstChild;
                getSelection().setBaseAndExtent(title,12,title,10);
                document.querySelector('[data-format=italic]').click();
                document.querySelector('[data-format=bold]').click();
                document.querySelector('.inline-editor').dispatchEvent(new KeyboardEvent('keydown', {key:'Escape'}));
                document.querySelector('h2').innerText
            """)
            XCTAssertEqual(result as? String, "Before we go")
            XCTAssertEqual(text.string, "## Before we ***go***")
        }
    }

    func testOutlineIconCenteredAtRegularAndCompactWidths() async throws {
        try await withDocument(fixture) { web, _, _ in
            for width in [720, 340] {
                web.window?.setContentSize(NSSize(width: width, height: 670))
                let offset = try await js(web, """
                    (() => {
                        const button = document.querySelector('#outline').getBoundingClientRect();
                        const icon = document.querySelector('#outline path').getBoundingClientRect();
                        return [innerWidth, icon.left + icon.width / 2 - button.left - button.width / 2,
                                icon.top + icon.height / 2 - button.top - button.height / 2];
                    })()
                """)
                let values = try XCTUnwrap(offset as? [Double])
                XCTAssertEqual(values[0], Double(width))
                XCTAssertEqual(values[1], 0, accuracy: 0.01)
                XCTAssertEqual(values[2], 0, accuracy: 0.01)
            }
        }
    }

    func testPersistentToolbarAndStyledSelection() async throws {
        let note = "# A weekend in Kyoto\n\nStart early, bring a notebook.\n\n## Before we go\n\n" + String(repeating: "Another stop\n\n", count: 40)
        try await withDocument(note) { web, text, _ in
            let result = try await js(web, """
                const tools = document.querySelector('aside');
                const before = tools.getBoundingClientRect();
                document.querySelector('h2').click();
                const editor = document.querySelector('.inline-editor');
                getSelection().setBaseAndExtent(editor.firstChild, 10, editor.firstChild, 12);
                document.querySelector('[data-format=bold]').click();
                document.querySelector('[data-format=italic]').click();
                const pane = document.querySelector('#document-scroll');
                pane.scrollTo(0, 360);
                const after = tools.getBoundingClientRect();
                pane.scrollTop === 360 && !tools.hidden && before.top === after.top && before.right === after.right &&
                    innerWidth - after.right < 24 && after.top < 20 && after.left > innerWidth / 3 &&
                    editor.innerText === 'Before we go' && editor.querySelector('strong em').textContent === 'go' &&
                    getSelection().toString() === 'go' && tools.querySelectorAll('[aria-pressed=true]').length === 2
            """)
            XCTAssertEqual(result as? Bool, true)
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "we go", with: "we ***go***"))
            _ = try await js(web, """
                document.querySelector('[data-format=bold]').click();
                document.querySelector('[data-format=italic]').click()
            """)
            XCTAssertEqual(text.string, note)
        }
    }

    func testTypingAtAdjacentStylesPreservesText() async throws {
        try await withDocument("**left**[right](https://example.org)") { web, text, _ in
            let result = try await js(web, """
                document.querySelector('p').click();
                const editor = document.querySelector('.inline-editor');
                getSelection().collapse(editor.querySelector('strong').firstChild, 4);
                document.execCommand('insertText', false, 'X');
                editor.innerText
            """)
            XCTAssertEqual(result as? String, "leftXright")
            XCTAssertEqual(text.string, "**leftX**[right](https://example.org)")
        }
    }

    func testCommandBInDocumentFormatsSelectedText() async throws {
        try await withDocument("Before we go") { web, text, _ in
            let window = try XCTUnwrap(web.window)
            XCTAssertTrue(window.makeFirstResponder(web))
            _ = try await js(web, """
                document.querySelector('p').click();
                const editor = document.querySelector('.inline-editor');
                getSelection().setBaseAndExtent(editor.firstChild,10,editor.firstChild,12)
            """)
            let bold = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
            XCTAssertTrue(web.performKeyEquivalent(with: bold))
            let result = try await js(web, "editor.querySelector('strong')?.textContent")
            XCTAssertEqual(result as? String, "go")
            XCTAssertEqual(text.string, "Before we **go**")
        }
    }

    func testTypingIntoStyledTextAndSwitchingBlocks() async throws {
        let note = "A **bold** and _slanted_ [link](https://example.org) 🐈\r\n\r\n## Header"
        try await withDocument(note) { web, text, _ in
            let styled = try await js(web, """
                document.querySelector('p').click();
                const editor = document.querySelector('.inline-editor');
                const word = editor.querySelector('strong').firstChild;
                getSelection().setBaseAndExtent(word, 1, word, 3);
                document.execCommand('insertText', false, 'ea');
                editor.innerText === 'A bead and slanted link 🐈' && editor.querySelector('strong').textContent === 'bead'
            """)
            XCTAssertEqual(styled as? Bool, true)
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "bold", with: "bead"))
        }
    }

    func testDocumentControlsAndExactEdits() async throws {
        try await withDocument(fixture) { web, text, _ in
            let ready = try await js(web, """
                document.querySelectorAll('nav button').length === 2 &&
                !!document.querySelector('pre header button') && !!document.querySelector('pre code span') &&
                !!document.querySelector('table mark') && !document.querySelector('input').disabled
            """)
            XCTAssertEqual(ready as? Bool, true)
            _ = try await js(web, "document.querySelector('pre header button').click()")
            XCTAssertEqual(pasteboard.string(forType: .string), "let a = 1")
            XCTAssertEqual(text.string, fixture)
            _ = try await js(web, "document.querySelectorAll('input')[1].click()")
            let checked = fixture.replacingOccurrences(of: "- [ ] Same\r\n\r\n", with: "- [x] Same\r\n\r\n")
            XCTAssertEqual(text.string, checked)
            _ = try await js(web, """
                document.querySelector('p').click();
                var field = document.querySelector('.inline-editor');
                getSelection().setBaseAndExtent(field.firstChild,0,field.firstChild,5);
                document.execCommand('insertText', false, 'Edited');
                getSelection().setBaseAndExtent(field.firstChild,0,field.firstChild,6);
                document.querySelector('[data-format=italic]').click();
                field.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape'}));
            """)
            let edited = checked.replacingOccurrences(of: "Plain", with: "*Edited*")
            XCTAssertEqual(text.string, edited)
            let formatted = try await js(web, "document.querySelector('p em').textContent")
            XCTAssertEqual(formatted as? String, "Edited")
            _ = try await js(web, """
                document.querySelectorAll('li span')[1].click();
                field = document.querySelector('.inline-editor');
                getSelection().collapse(field.firstChild,4);
                document.execCommand('insertText', false, ' again');
                field.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape'}));
            """)
            XCTAssertEqual(text.string, edited.replacingOccurrences(of: "[x] Same", with: "[x] Same again"))
            XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("undo:"), to: web, from: nil))
            XCTAssertEqual(text.string, edited)
            XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("redo:"), to: text, from: nil))
            XCTAssertTrue(text.string.contains("[x] Same again"))
        }
    }

    func testHeadingAndReturnKeepFrontmatterAndCRLF() async throws {
        try await withDocument(fixture) { web, text, _ in
            _ = try await js(web, """
                document.querySelector('h1').click();
                var field = document.querySelector('.inline-editor');
                getSelection().selectAllChildren(field);
                document.execCommand('insertText', false, 'New title');
                field.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter'}));
                document.execCommand('insertText', false, 'New paragraph');
                document.querySelectorAll('input')[1].click();
            """)
            let expected = fixture.replacingOccurrences(of: "A note", with: "New title\r\n\r\nNew paragraph")
                .replacingOccurrences(of: "- [ ] Same\r\n\r\n", with: "- [x] Same\r\n\r\n")
            XCTAssertEqual(text.string, expected)
        }
    }

    func testNestedTasksKeepIndentationAndOriginalLineEndings() async throws {
        let original = "# 🍏\r\n\r\n- [ ] Same\r\n  - [x] Same\r\n    - [ ] Same\r\n- [ ] Same\r\n"
        try await withDocument(original) { web, text, _ in
            _ = try await js(web, "document.querySelectorAll('li input')[2].click()")
            XCTAssertEqual(text.string, original.replacingOccurrences(of: "    - [ ]", with: "    - [x]"))
            text.undoManager?.undo()
            XCTAssertEqual(text.string, original)
        }
    }

    func testFocusModeKeepsLongCodeScrollableAndHidesTools() async throws {
        let code = String(repeating: "longCommand ", count: 40)
        let source = "# First\n\n~~~\n\(code)\n~~~\n\n# Second"
        try await withDocument(source, focus: true) { web, text, _ in
            web.window?.setContentSize(.init(width: 380, height: 600))
            let result = try await js(web, """
                (() => {
                    const code = document.querySelector("pre code")
                    return code.scrollWidth > code.clientWidth && getComputedStyle(code).whiteSpace === "pre" &&
                        !document.querySelector("aside").offsetWidth && !document.querySelector("#outline").offsetWidth
                })()
            """)
            XCTAssertEqual(result as? Bool, true)
            XCTAssertEqual(text.string, source)
        }
    }

    func testLongDocumentRevealsFinalHeadingWithoutEditingSource() async throws {
        let source = (1...500).map { "## Heading \($0)\r\n\r\nLong paragraph with emoji 🍊 and **bold**.\r\n" }.joined(separator: "\r\n")
        try await withDocument(source) { web, text, page in
            let offset = (source as NSString).range(of: "## Heading 500").location
            page.reveal?(offset)
            let top = try await js(web, "document.querySelectorAll('h2')[499].getBoundingClientRect().top")
            XCTAssertLessThan(try XCTUnwrap(top as? Double), 670)
            XCTAssertEqual(text.string, source)
        }
    }

    func testReturnContinuesTasksAndEscapeLeavesEmptyRowClean() async throws {
        let original = "# Tasks\r\n\r\n- [x] Same\r\n- [ ] Same\r\n"
        try await withDocument(original) { web, text, _ in
            _ = try await js(web, """
                document.querySelector('li span').click();
                var field = document.querySelector('.inline-editor');
                getSelection().collapse(field.firstChild,4);
                field.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter'}));
            """)
            XCTAssertEqual(text.string, original)
            _ = try await js(web, """
                field = document.querySelector('.inline-editor');
                document.execCommand('insertText', false, 'Added');
                field.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter'}));
                document.querySelector('.inline-editor').dispatchEvent(new KeyboardEvent('keydown', {key:'Escape'}));
            """)
            XCTAssertEqual(text.string, "# Tasks\r\n\r\n- [x] Same\r\n- [ ] Added\r\n- [ ] Same\r\n")
        }
    }

    func testEmptyFileAndOutlineNavigation() async throws {
        try await withDocument("") { web, text, page in
            _ = try await js(web, """
                document.querySelector('#empty').click();
                var field = document.querySelector('.inline-editor');
                field.textContent = '# Title\\n\\n' + 'Long note.\\n\\n'.repeat(50) + '## End';
                field.dispatchEvent(new Event('input'));
                field.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape'}));
                document.querySelector('#outline').click();
                document.querySelector('nav button:last-child').click();
            """)
            XCTAssertTrue(text.string.hasPrefix("# Title\n\nLong note."))
            XCTAssertEqual(page.anchor, (text.string as NSString).range(of: "## End").location)
            let scrolled = try await js(web, "document.querySelector('#document-scroll').scrollTop > 0 && document.querySelector('nav').hidden")
            XCTAssertEqual(scrolled as? Bool, true)
        }
    }

    func testRejectsStalePreviewAndKeepsSplitReadOnly() async throws {
        try await withDocument(fixture, mode: .split) { web, text, page in
            let count = try await js(web, "document.querySelector('p').click(); document.querySelectorAll('textarea,.inline-editor,aside:not([hidden])').length")
            XCTAssertEqual(count as? Int, 0)
            XCTAssertEqual(page.anchor, (fixture as NSString).range(of: "Plain").location)
            text.string = "New source\n\n- [ ] A different task"
            _ = try await js(web, "document.querySelector('input').click()")
            XCTAssertEqual(text.string, "New source\n\n- [ ] A different task")
        }
    }
}
