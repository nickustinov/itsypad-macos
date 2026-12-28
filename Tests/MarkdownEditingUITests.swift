import WebKit
import XCTest
@testable import ItsypadCore

// Route input through the document's own window. No global keyboard or
// mouse events, pasteboard access, user notes or external browser required.
extension MarkdownWebViewTests {
    func point(_ web: WKWebView, _ selector: String, x: Double = 0.5, y: Double = 0.5) async throws -> NSPoint {
        let result = try await js(web, """
            (() => {
                const el = document.querySelector("\(selector)");
                if (!el) return null;
                if (!el.closest('aside')) el.scrollIntoView({block:'nearest'});
                const r = el.getBoundingClientRect();
                // WebKit reports integral client coordinates. Round once here
                // so a subpixel target doesn't slip into the previous row.
                return [Math.round(r.left + r.width * \(x)), Math.round(r.top + r.height * \(y))];
            })()
            """)
        let coords = try XCTUnwrap(result as? [Double], selector)
        return web.convert(NSPoint(x: coords[0], y: web.isFlipped ? coords[1] : web.bounds.height - coords[1]), to: nil)
    }

    func mouse(_ web: WKWebView, _ type: NSEvent.EventType, at location: NSPoint, count: Int = 1) throws {
        let window = try XCTUnwrap(web.window)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                    context: nil, eventNumber: 1, clickCount: count, pressure: 1))
        switch type {
        case .leftMouseDown: web.mouseDown(with: event)
        case .leftMouseDragged: web.mouseDragged(with: event)
        case .leftMouseUp: web.mouseUp(with: event)
        default: XCTFail("Unexpected event \(type)")
        }
    }

    func expectEvent(_ web: WKWebView, _ type: String) async throws {
        _ = try await js(web, """
            globalThis.received = false;
            document.addEventListener('\(type)', e => { globalThis.received = e.isTrusted }, {capture:true, once:true})
            """)
    }

    func click(_ web: WKWebView, _ selector: String, x: Double = 0.5, y: Double = 0.5) async throws {
        web.window?.makeFirstResponder(web)
        let location = try await point(web, selector, x: x, y: y)
        try await expectEvent(web, "click")
        try mouse(web, .leftMouseDown, at: location)
        try mouse(web, .leftMouseUp, at: location)
        try await settle(web, selector)
    }

    func press(_ web: WKWebView, _ key: String, _ flags: NSEvent.ModifierFlags = []) async throws {
        try await expectEvent(web, "keyup")
        try sendKey(web, key, flags)
        try await settle(web, key)
    }

    func sendKey(_ web: WKWebView, _ key: String, _ flags: NSEvent.ModifierFlags = []) throws {
        let window = try XCTUnwrap(web.window)
        let keys: [String: (String, UInt16)] = [
            "Enter": ("\r", 36), "Backspace": ("\u{7f}", 51), "Tab": ("\t", 48), "Escape": ("\u{1b}", 53),
            "Delete": ("\u{f728}", 117),
            "Up": ("\u{f700}", 126), "Down": ("\u{f701}", 125), "Left": ("\u{f702}", 123), "Right": ("\u{f703}", 124),
            "x": ("x", 7), "a": ("a", 0), "b": ("b", 11)
        ]
        let (characters, code) = try XCTUnwrap(keys[key])
        let modifiers = key.count > 1 && code >= 123 ? flags.union([.numericPad, .function]) : flags
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
    }

    func settle(_ web: WKWebView, _ action: String) async throws {
        for _ in 0..<50 {
            if try await js(web, "globalThis.received") as? Bool == true { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("WebKit did not receive \(action)")
    }

    func active(_ web: WKWebView, _ expected: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        let value = try await js(web, """
            (() => { const f = document.activeElement;
                return f.matches('.inline-editor,textarea') ? f.value ?? f.textContent : f.tagName })()
            """)
        XCTAssertEqual(value as? String, expected, file: file, line: line)
    }

    func choose(_ web: WKWebView, _ menu: String, _ action: String) async throws {
        try await click(web, "[data-menu=\(menu)]")
        try await click(web, "#choices [data-action=\(action)]")
    }

    func testNativeEmptyTask() async throws {
        let note = "- [x] One\n- [ ] Two\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child span", x: 0.99)
            try await press(web, "Enter")
            try await active(web, "")
            try await press(web, "Backspace")
            try await active(web, "Two")
            try await press(web, "Down")
            try await active(web, "After")
            try await press(web, "Up")
            try await active(web, "Two")
            try await press(web, "x")
            XCTAssertEqual(text.string, "- [x] One\n- [ ] Twox\n\nAfter")
        }
    }

    func testNativeListDraftExitAndClickAway() async throws {
        for marker in ["- [ ] ", "* ", "1. "] {
            let note = marker + "Last\r\n\r\nAfter"
            try await withDocument(note) { web, text, _ in
                try await click(web, "li span", x: 0.99)
                try await press(web, "Enter")
                try await press(web, "Up")
                try await active(web, "Last")
                try await press(web, "Right", .command)
                try await press(web, "Enter")
                try await press(web, "Down")
                try await active(web, "After")
                try await press(web, "Up")
                try await press(web, "Right", .command)
                try await press(web, "Enter")
                try await press(web, "x")
                try await press(web, "Backspace")
                try await click(web, "p", x: 0.99)
                try await active(web, "After")
                XCTAssertEqual(text.string, note)
                let count = try await js(web, "document.querySelectorAll('li').length")
                XCTAssertEqual(count as? Int, 1)
                try await click(web, "li span", x: 0.99)
                try await press(web, "Enter")
                try await press(web, "Enter")
                try await press(web, "x")
                try await press(web, "Escape")
                XCTAssertEqual(text.string, marker + "Last\r\n\r\nx\r\n\r\nAfter")
            }
        }
    }

    func testNativeSavedEmptyCheckbox() async throws {
        try await withDocument("- [x] Done\n- [ ] \n\nAfter") { web, text, _ in
            let spacing = try await js(web, """
                document.querySelector('p').getBoundingClientRect().top -
                document.querySelector('li:last-child input').getBoundingClientRect().bottom
                """)
            XCTAssertGreaterThan(try XCTUnwrap(spacing as? Double), 0)
            try await click(web, "li:last-child span")
            try await press(web, "Backspace")
            try await active(web, "Done")
            XCTAssertEqual(text.string, "- [x] Done\n\nAfter")
        }
    }

    func testNativeWalkRenderedDocument() async throws {
        let note = "# First\n\nText **bold**\n\n> Quote\n\n- Parent\n  - Child\n- End\n\n1. Number\n\n---\n\n~~~swift\nlet a = 1\n~~~\n\n## Last"
        let stops = ["First", "Text bold", "Quote", "Parent", "Child", "End", "Number", "let a = 1", "Last"]
        try await withDocument(note) { web, text, _ in
            try await click(web, "h1", x: 0.01)
            for value in stops.dropFirst() {
                try await press(web, "Down")
                try await active(web, value)
            }
            for value in stops.reversed().dropFirst() {
                try await press(web, "Up")
                try await active(web, value)
            }
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeTableWorkflow() async throws {
        let note = "Intro\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "p")
            try await choose(web, "styling", "table")
            try await active(web, "Column 1")
            for key in ["a", "Tab", "b", "Enter", "x", "Up"] { try await press(web, key) }
            try await active(web, "b")
            try await press(web, "Down")
            try await active(web, "x")
            try await press(web, "Down")
            try await active(web, "After")
            try await click(web, "td:last-child")
            try await press(web, "Tab")
            try await press(web, "a")
            try await choose(web, "table", "columnAfter")
            try await press(web, "x")
            try await choose(web, "table", "rowAbove")
            XCTAssertEqual(text.string, "Intro\n\n| a | Column 3 | b |\n| --- | --- | --- |\n|  |  | x |\n|  |  |  |\n| a | x |  |\n\nAfter")
            try await choose(web, "table", "deleteTable")
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeSplitStyledTaskAndContinue() async throws {
        try await withDocument("- [x] **ab**\r\n\r\nEnd") { web, text, _ in
            try await click(web, "li span", x: 0.99)
            try await press(web, "Left")
            try await press(web, "Enter")
            try await active(web, "b")
            XCTAssertEqual(text.string, "- [x] **a**\r\n- [ ] **b**\r\n\r\nEnd")
            try await press(web, "x")
            try await press(web, "Right")
            try await press(web, "Enter")
            try await press(web, "a")
            try await press(web, "Escape")
            XCTAssertEqual(text.string, "- [x] **a**\r\n- [ ] **xb**\r\n- [ ] a\r\n\r\nEnd")
        }
    }

    func testNativeClickAfterTemporaryRow() async throws {
        try await withDocument("- [ ] Done\n\nAfter\n\nLast") { web, text, _ in
            try await click(web, "li span", x: 0.99)
            try await press(web, "Enter")
            try await click(web, "p", x: 0.001)
            try await press(web, "x")
            XCTAssertEqual(text.string, "- [ ] Done\n\nxAfter\n\nLast")
            try await click(web, "li span", x: 0.99)
            try await press(web, "Enter")
            try await press(web, "b")
            try await click(web, "p", x: 0.99)
            try await press(web, "a")
            XCTAssertEqual(text.string, "- [ ] Done\n- [ ] b\n\nxAftera\n\nLast")
        }
    }

    func testNativeWrappedLinesAndFences() async throws {
        let long = String(repeating: "Wide line of text. ", count: 16) + "End"
        let note = "Before\n\n" + long + "\n\n~~~swift\nlet a = 1\nlet b = 2\n~~~\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "p", x: 0.001)
            try await press(web, "Down")
            try await press(web, "Down")
            try await active(web, long)
            try await press(web, "Up")
            try await active(web, long)
            try await press(web, "Up")
            try await active(web, "Before")
            try await click(web, "section:last-child p", x: 0.001)
            try await press(web, "Up")
            try await active(web, "let a = 1\nlet b = 2")
            try await press(web, "Up")
            try await active(web, "let a = 1\nlet b = 2")
            try await press(web, "Up")
            try await active(web, long)
            try await press(web, "Down")
            try await active(web, "let a = 1\nlet b = 2")
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeEditEmptyCodeAndBackToText() async throws {
        try await withDocument("Before\n\n~~~swift\n~~~\n\nAfter") { web, text, _ in
            try await click(web, "pre code")
            try await press(web, "x")
            try await press(web, "Down")
            try await active(web, "After")
            XCTAssertEqual(text.string, "Before\n\n~~~swift\nx\n~~~\n\nAfter")
        }
    }

    func testNativeEditEveryHeadingAndInlineStyle() async throws {
        let titles = (1...6).map { String(repeating: "#", count: $0) + " Heading" }
        let styled = "**Bold** and *italic* and ~~strike~~ and ==mark== and " + "\u{60}code\u{60}" + " and [link](https://example.org)"
        let note = (titles + [styled]).joined(separator: "\n\n")
        try await withDocument(note) { web, text, _ in
            try await click(web, "h1", x: 0.99)
            for _ in titles {
                try await active(web, "Heading")
                try await press(web, "x")
                try await press(web, "Down")
            }
            try await active(web, "Bold and italic and strike and mark and code and link")
            try await press(web, "Right", .command)
            try await press(web, "Left")
            try await press(web, "x")
            try await press(web, "Escape")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "Heading", with: "Headingx")
                .replacingOccurrences(of: "[link]", with: "[linxk]"))
        }
    }

    func testNativeNewTableAfterDraftAndEmptyCellNavigation() async throws {
        try await withDocument("Start\n\nAfter") { web, text, _ in
            try await click(web, "p", x: 0.99)
            try await press(web, "Enter")
            try await choose(web, "styling", "table")
            try await press(web, "Tab", .shift)
            try await active(web, "Start")
            try await click(web, "th:first-child", x: 0.001)
            try await press(web, "Down")
            try await press(web, "Right")
            try await press(web, "x")
            try await press(web, "Left", .command)
            try await press(web, "Left")
            try await press(web, "a")
            XCTAssertEqual(text.string, "Start\n\n| Column 1 | Column 2 |\n| --- | --- |\n| a | x |\n\nAfter")
        }
    }

    func testNativeSavedMarkersAtEndOfFile() async throws {
        for marker in ["- [ ] ", "- ", "-", "1. "] {
            let item = marker.hasPrefix("1") ? "1. First" : "- First"
            try await withDocument(item + "\n" + marker) { web, text, _ in
                try await click(web, "li:last-child span")
                try await active(web, "")
                try await press(web, "x")
                try await press(web, "Backspace")
                try await press(web, "Backspace")
                try await active(web, "First")
                XCTAssertEqual(text.string, item, marker)
            }
        }
    }

    func testNativeNestedAndOrderedContinuation() async throws {
        let note = "- Parent\n  - [x] Child\n- Last\n\n9) Nine\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li span", x: 0.99)
            for key in ["Enter", "x", "Up"] { try await press(web, key) }
            try await active(web, "Child")
            try await press(web, "Right", .command)
            for key in ["Enter", "a", "Down"] { try await press(web, key) }
            try await active(web, "x")
            try await click(web, "ol span", x: 0.99)
            for key in ["Enter", "b", "Down"] { try await press(web, key) }
            try await active(web, "After")
            XCTAssertEqual(text.string, "- Parent\n  - [x] Child\n  - [ ] a\n- x\n- Last\n\n9) Nine\n10) b\n\nAfter")
        }
    }

    func testNativeStartEmptyNoteAndToggleTasks() async throws {
        try await withDocument("") { web, text, _ in
            try await click(web, "#empty")
            try await choose(web, "list", "tasks")
            for key in ["x", "Enter", "b", "Enter", "Enter", "a"] { try await press(web, key) }
            try await click(web, "li:last-child input")
            XCTAssertEqual(text.string, "- [ ] x\n- [x] b\n\na")
            try await click(web, "li:last-child input")
            try await click(web, "p", x: 0.001)
            for key in ["Left", "x", "Right", "b"] { try await press(web, key) }
            XCTAssertEqual(text.string, "- [ ] x\n- [ ] bx\n\nba")
        }
    }

    func testNativeSplitParagraphSelectionAndLineBreak() async throws {
        try await withDocument("abcde\n\nEnd") { web, text, _ in
            try await click(web, "p", x: 0.99)
            try await press(web, "Left")
            try await press(web, "Left", .shift)
            try await press(web, "Enter")
            try await active(web, "e")
            try await press(web, "x")
            try await press(web, "Enter", .shift)
            try await press(web, "a")
            XCTAssertEqual(text.string, "abc\n\nx\nae\n\nEnd")
            try await press(web, "Up")
            try await active(web, "x\nae")
            try await press(web, "Up")
            try await active(web, "abc")
        }
    }

    func testNativeToolbarFormattingAndTableOperations() async throws {
        try await withDocument("abc\r\n\r\nEnd") { web, text, _ in
            try await click(web, "p", x: 0.99)
            try await press(web, "Left", .shift)
            try await click(web, "[data-format=bold]")
            try await click(web, "[data-format=italic]")
            try await active(web, "abc")
            XCTAssertEqual(text.string, "ab***c***\r\n\r\nEnd")
            try await choose(web, "styling", "table")
            try await press(web, "x")
            try await press(web, "Enter")
            try await press(web, "b")
            try await choose(web, "table", "columnBefore")
            try await press(web, "a")
            try await choose(web, "table", "rowBelow")
            try await press(web, "x")
            try await choose(web, "table", "deleteRow")
            try await choose(web, "table", "deleteColumn")
            try await press(web, "Up")
            try await active(web, "x")
            try await press(web, "Up")
            try await active(web, "abc")
            XCTAssertEqual(text.string, "ab***c***\r\n\r\n| x | Column 2 |\r\n| --- | --- |\r\n| b |  |\r\n\r\nEnd")
        }
    }

    func testNativeDeleteEmptyItemBeforeFirstParagraph() async throws {
        try await withDocument("- [ ] \n\nAfter") { web, text, _ in
            try await click(web, "li span")
            try await press(web, "Backspace")
            try await press(web, "x")
            try await press(web, "Down")
            try await active(web, "After")
            XCTAssertEqual(text.string, "x\n\nAfter")
        }
    }

    func testNativeDoubleReturnBetweenItems() async throws {
        try await withDocument("- First\n- Next") { web, text, _ in
            try await click(web, "li span", x: 0.99)
            for key in ["Enter", "Enter", "x", "Down"] { try await press(web, key) }
            try await active(web, "Next")
            try await press(web, "Up")
            try await active(web, "x")
            XCTAssertEqual(text.string, "- First\n\nx\n\n- Next")
        }
    }

    func testNativeWelcomeNoteSpacingAndClickAway() async throws {
        let note = TabStore.welcomeContent
        try await withDocument(note, theme: .dark) { web, text, _ in
            let layout = """
                (() => {
                    const last = document.querySelector("li:last-child input").getBoundingClientRect();
                    const after = document.querySelector("section:last-child p").getBoundingClientRect();
                    return [document.querySelectorAll("li").length, after.top, after.top - last.bottom]
                })()
                """
            let before = try await js(web, layout) as? [Double]
            try await click(web, "li:last-child span", x: 0.99)
            try await press(web, "Enter")
            let draft = try await js(web, layout) as? [Double]
            XCTAssertEqual(try XCTUnwrap(draft?.first), try XCTUnwrap(before?.first) + 1)
            XCTAssertGreaterThan(try XCTUnwrap(draft?.last), 0)
            try await click(web, "section:last-child p", x: 0.001)
            let after = try await js(web, layout) as? [Double]
            XCTAssertEqual(after, before)
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeSplitBeforeSpaceAndMoveOut() async throws {
        try await withDocument("- [x] a b\n- Last") { web, text, _ in
            try await click(web, "li span", x: 0.99)
            for key in ["Left", "Left", "Enter", "x", "Down"] { try await press(web, key) }
            try await active(web, "Last")
            XCTAssertEqual(text.string, "- [x] a\n- [ ] xb\n- Last")
        }
    }

    func testNativeWalkWrappedLinesInBothDirections() async throws {
        let long = String(repeating: "Wide line of text. ", count: 18) + "End"
        try await withDocument(long + "\n\nAfter") { web, text, _ in
            try await click(web, "section:last-child p", x: 0.001)
            for key in ["Up", "Down", "a"] { try await press(web, key) }
            XCTAssertEqual(text.string, long + "\n\naAfter")
        }
    }

    func testNativeConsecutiveListEditsKeepFollowingBlocks() async throws {
        let note = "Intro\n\n- Last\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li span", x: 0.99)
            for key in ["Enter", "x", "Enter", "b", "Enter", "Backspace", "a", "Down"] {
                try await press(web, key)
            }
            try await active(web, "After")
            XCTAssertEqual(text.string, "Intro\n\n- Last\n- x\n- ba\n\nAfter")
            try await press(web, "Up")
            try await press(web, "Right", .command)
            try await press(web, "Enter")
            try await press(web, "x")
            try await choose(web, "styling", "table")
            try await active(web, "Column 1")
            XCTAssertEqual(text.string, "Intro\n\n- Last\n- x\n- ba\n- x\n\n| Column 1 | Column 2 |\n| --- | --- |\n|  |  |\n\nAfter")
        }
    }

    func testNativeLinkFieldFocusStaysInsidePopover() async throws {
        let note = "Open [these notes](https://example.org)"
        for theme in [EditorTheme.light, .dark] {
            try await withDocument(note, theme: theme, size: NSSize(width: 380, height: 320)) { web, text, _ in
                try await click(web, "p", x: 0.99)
                try await press(web, "Left")
                try await click(web, "[data-format=link]")
                let ready = try await js(web, """
                    (() => {
                        const field = document.activeElement;
                        if (!field.matches('#choices input') || field.value !== 'https://example.org' ||
                            field.selectionStart !== 0 || field.selectionEnd !== field.value.length) return false;
                        const style = getComputedStyle(field);
                        const edge = parseFloat(style.outlineWidth) + parseFloat(style.outlineOffset);
                        const row = field.closest('.link-controls');
                        return edge <= 0 && row.scrollWidth <= row.clientWidth;
                    })()
                    """)
                XCTAssertEqual(ready as? Bool, true, "The selected URL and its focus indicator should fit the row")
                try await press(web, "x")
                let value = try await js(web, "document.activeElement.value")
                XCTAssertEqual(value as? String, "x")
                try await press(web, "Escape")
                try await activeSelection(web, "these notes")
                XCTAssertEqual(text.string, note)
            }
        }
    }

    func testNativeLinkThenCancelAndEditCode() async throws {
        let note = "> Quote\n\n~~~\nabc\n~~~\n\nEnd"
        try await withDocument(note) { web, text, _ in
            try await click(web, "blockquote p", x: 0.99)
            try await press(web, "Left", .shift)
            try await click(web, "[data-format=link]")
            try await press(web, "x")
            try await press(web, "Enter")
            try await click(web, "[data-format=link]")
            try await press(web, "Escape")
            try await press(web, "Right")
            try await press(web, "Down")
            try await active(web, "abc")
            try await press(web, "Right", .command)
            try await press(web, "Enter")
            try await press(web, "x")
            try await press(web, "Down")
            try await active(web, "End")
            XCTAssertEqual(text.string, "> Quot[e](x)\n\n~~~\nabc\nx\n~~~\n\nEnd")
        }
    }

    func testNativeListBeforeTableAndUndo() async throws {
        let note = "- [ ] Last\n\n| A | B |\n| --- | --- |\n| 🍏 | c |"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li span", x: 0.99)
            try await press(web, "Enter")
            try await press(web, "Down")
            try await active(web, "A")
            try await press(web, "Right")
            try await press(web, "Right")
            try await active(web, "B")
            try await press(web, "Down")
            try await active(web, "c")
            try await press(web, "Left", .command)
            try await press(web, "Left")
            try await press(web, "x")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "🍏", with: "🍏x"))
            text.undoManager?.undo()
            XCTAssertEqual(text.string, note)
            text.undoManager?.redo()
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "🍏", with: "🍏x"))
        }
    }

    func testNativeSoftBreakWithinListItem() async throws {
        let note = "Intro\n\n- First\n- Last\n\nEnd"
        try await withDocument(note, breaks: true) { web, text, _ in
            try await click(web, "li span", x: 0.99)
            try await press(web, "Enter", .shift)
            try await press(web, "x")
            try await press(web, "Down")
            try await active(web, "Last")
            try await press(web, "Up")
            try await active(web, "First\nx")
            try await press(web, "Up")
            try await active(web, "First\nx")
            try await press(web, "Up")
            try await active(web, "Intro")
            XCTAssertEqual(text.string, "Intro\n\n- First\nx\n- Last\n\nEnd")
        }
    }

    func testNativeSetextHeadingAndMultilineQuote() async throws {
        let note = "---\r\ntitle: Note\r\n---\r\nTitle\r\n=====\r\n\r\n> One\r\n> Two\r\n\r\nEnd"
        try await withDocument(note, breaks: true) { web, text, _ in
            try await click(web, "h1", x: 0.99)
            for key in ["Enter", "x", "Down"] { try await press(web, key) }
            try await active(web, "One\nTwo")
            let quoted = try await js(web, "document.activeElement.matches('blockquote p .inline-editor')")
            XCTAssertEqual(quoted as? Bool, true)
            try await press(web, "Down")
            try await press(web, "Right", .command)
            try await press(web, "a")
            try await press(web, "Down")
            try await active(web, "End")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "=====", with: "=====\r\n\r\nx")
                .replacingOccurrences(of: "Two", with: "Twoa"))
        }
    }

    func testNativeScrollAndDismissDraftAfterLongList() async throws {
        let lines = (1...55).map { "- [ ] Item \($0)" }.joined(separator: "\n")
        let note = lines + "\n\nAfter\n\n" + String(repeating: "Another paragraph\n\n", count: 15)
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child span", x: 0.99)
            try await press(web, "Enter")
            try await press(web, "Enter")
            try await press(web, "Escape")
            let top = try await js(web, "document.querySelector('li:last-child').getBoundingClientRect().top")
            XCTAssertTrue((45...670).contains(try XCTUnwrap(top as? Double)))
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeEmptyDocumentTableAndDelete() async throws {
        try await withDocument("") { web, text, _ in
            try await choose(web, "styling", "table")
            try await press(web, "a")
            try await press(web, "Tab")
            try await press(web, "b")
            try await press(web, "Enter")
            try await press(web, "x")
            try await press(web, "Enter")
            try await active(web, "")
            try await press(web, "a")
            try await press(web, "Enter", .shift)
            try await active(web, "x")
            XCTAssertEqual(text.string, "| a | b |\n| --- | --- |\n|  | x |\n|  | a |")
            try await choose(web, "table", "deleteTable")
            try await active(web, "")
            try await press(web, "x")
            XCTAssertEqual(text.string, "x")
        }
    }

    func testNativeDownPastEndOfTableOrDraft() async throws {
        for (note, selector) in [("- [ ] Last", "li span"), ("| One |\n| --- |\n| Two |", "td")] {
            try await withDocument(note) { web, text, _ in
                try await click(web, selector, x: 0.99)
                if selector != "td" { try await press(web, "Enter") }
                try await press(web, "Down")
                try await active(web, "")
                XCTAssertEqual(text.string, note)
                try await press(web, "a")
                try await press(web, "Escape")
                XCTAssertEqual(text.string, note + "\n\na")
            }
        }
    }

    func testNativeShiftArrowsExtendAndShrinkListSelection() async throws {
        for marker in ["- ", "- [ ] ", "1. "] {
            let note = ["First", "Second", "Third"].map { marker + $0 }.joined(separator: "\n")
            try await withDocument(note) { web, text, _ in
                try await click(web, "li:last-child span", x: 0.99)
                let position = """
                    (() => {
                        const s = getSelection(), rows = [...document.querySelectorAll('li')];
                        const index = n => rows.findIndex(row => row.contains(n));
                        return [index(s.anchorNode),index(s.focusNode)];
                    })()
                    """
                for (key, end) in [("Up", 1), ("Up", 0), ("Down", 1), ("Down", 2)] {
                    try await press(web, key, .shift)
                    let rows = try await js(web, position)
                    XCTAssertEqual(rows as? [Int], [2, end], "\(marker) \(key)")
                }
                try await press(web, "x")
                XCTAssertEqual(text.string, note + "x")
            }
        }
    }

    func testNativeShiftUpDeletesAcrossTasksAndUndoes() async throws {
        let note = "- [x] One\r\n- [ ] Two\r\n- [x] Three\r\n\r\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child span", x: 0.001)
            try await press(web, "Up", .shift)
            try await press(web, "Up", .shift)
            XCTAssertEqual(text.string, note)
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, "- [x] Three\r\n\r\nAfter")
            try await active(web, "Three")
            text.undoManager?.undo()
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeShiftDownReplacesSelectedRowsAfterTyping() async throws {
        try await withDocument("- One\n- Two\n- Three\n- Four") { web, text, _ in
            try await click(web, "li span", x: 0.99)
            try await press(web, "x")
            try await press(web, "Left", .command)
            try await press(web, "Down", .shift)
            try await press(web, "Down", .shift)
            try await press(web, "b")
            try await active(web, "bThree")
            XCTAssertEqual(text.string, "- bThree\n- Four")
            text.undoManager?.undo()
            XCTAssertEqual(text.string, "- Onex\n- Two\n- Three\n- Four")
        }
    }

    func testMarkdownToolbarClearance() async throws {
        try await withDocument("# First line\n\nSome text\n\n# Next") { web, _, _ in
            for width in [1067, 720, 390, 260] {
                web.window?.setContentSize(.init(width: width, height: 670))
                let gap = try await js(web, """
                    document.querySelector("h1").getBoundingClientRect().top -
                        document.querySelector("aside").getBoundingClientRect().bottom
                    """)
                XCTAssertEqual(try XCTUnwrap(gap as? Double), 6, accuracy: 1, "Width \(width)")
            }
        }
    }

    func testNativeShiftUpAndFormatMultipleTasks() async throws {
        let note = "- [x] One\r\n- [ ] Two\r\n- [x] Three"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child span", x: 0.001)
            for _ in 0..<2 { try await press(web, "Up", .shift) }
            try await click(web, "[data-format=bold]")
            XCTAssertEqual(text.string, "- [x] **One**\r\n- [ ] **Two**\r\n- [x] Three")
            let selected = try await js(web, "getSelection().toString().trim()")
            XCTAssertEqual(selected as? String, "One\nTwo")
            try await click(web, "[data-format=bold]")
            XCTAssertEqual(text.string, note)
            try await press(web, "Down", .shift)
            let smaller = try await js(web, "getSelection().toString().trim()")
            XCTAssertEqual(smaller as? String, "Two")
        }
    }

    func testNativeShiftSelectionAcrossWrappedAndNestedItems() async throws {
        let long = String(repeating: "A long task. ", count: 15) + "End"
        let note = "- Parent\n  - Child\n- " + long + "\n- Last"
        try await withDocument(note) { web, text, _ in
            try await click(web, "section > ul > li:last-child > span", x: 0.001)
            try await press(web, "Up", .shift)
            let tail = try await js(web, "getSelection().toString().trim()")
            let selected = try XCTUnwrap(tail as? String)
            XCTAssertTrue(selected.hasSuffix("End"))
            XCTAssertLessThan(selected.count, long.count)
            for _ in 0..<6 { try await press(web, "Up", .shift) }
            let whole = try await js(web, "getSelection().toString()")
            XCTAssertTrue(try XCTUnwrap(whole as? String).contains("Child"))
            try await press(web, "Escape")
            XCTAssertEqual(text.string, note)
            try await click(web, "li li span", x: 0.99)
            try await press(web, "x")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "Child", with: "Childx"))
        }
    }

    func testNativeShiftSelectFromNewTaskAndCancel() async throws {
        try await withDocument("- [x] One\n- [ ] Two\n\nAfter") { web, text, _ in
            try await click(web, "li:last-child span", x: 0.99)
            try await press(web, "Enter")
            try await press(web, "Up", .shift)
            let selected = try await js(web, "getSelection().toString().trim()")
            XCTAssertEqual(selected as? String, "Two")
            try await press(web, "Down", .shift)
            try await press(web, "x")
            XCTAssertEqual(text.string, "- [x] One\n- [ ] Two\n- [ ] x\n\nAfter")
        }
    }

    func testNativeShiftSelectionCollapseAndEdit() async throws {
        for arrow in ["Left", "Right"] {
            let note = "- [x] One\n- [ ] Two\n- [x] Three"
            try await withDocument(note) { web, text, _ in
                try await click(web, "li:last-child span", x: 0.001)
                for _ in 0..<2 { try await press(web, "Up", .shift) }
                try await press(web, arrow)
                try await press(web, "x")
                let target = arrow == "Left" ? "One" : "Three"
                XCTAssertEqual(text.string, note.replacingOccurrences(of: target, with: "x" + target))
            }
        }
    }

    func testNativeShiftSelectionPartialStyledRows() async throws {
        let note = "- **abc**\n- other\n- *abc*\n\nEnd"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child span", x: 0.001)
            try await press(web, "Right")
            try await press(web, "Up", .shift)
            try await press(web, "Up", .shift)
            try await press(web, "x")
            try await active(web, "axbc")
            XCTAssertEqual(text.string, "- **a**x*bc*\n\nEnd")
        }
    }

    func historyKey(_ web: WKWebView, redo: Bool = false) throws {
        let window = try XCTUnwrap(web.window)
        // Command equivalents are handled by AppKit before DOM keydown.
        web.evaluateJavaScript("globalThis.trace?.push('\(redo ? "Redo" : "Undo")')", in: nil,
                               in: .defaultClient, completionHandler: nil)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: redo ? [.command, .shift] : .command, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: redo ? "Z" : "z",
            charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6))
        XCTAssertTrue(web.performKeyEquivalent(with: event))
    }

    func testNativeUndoRestoresDeletedTasksAndSelection() async throws {
        let note = "- [x] One\r\n- [ ] Two\r\n- [x] Three\r\n\r\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child span", x: 0.001)
            for _ in 0..<2 { try await press(web, "Up", .shift) }
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, "- [x] Three\r\n\r\nAfter")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            let selection = try await js(web, "getSelection().toString().trim()")
            XCTAssertEqual(selection as? String, "One\nTwo")
            try await press(web, "Down", .shift)
            let smaller = try await js(web, "getSelection().toString().trim()")
            XCTAssertEqual(smaller as? String, "Two")
            try await press(web, "x")
            XCTAssertEqual(text.string, "- [x] One\r\n- [x] xThree\r\n\r\nAfter")
        }
    }

    func testNativeUndoRedoMenuKeepsEditing() async throws {
        let note = "Intro\n\n- One\n- Two\n- Three\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child span", x: 0.001)
            for _ in 0..<2 { try await press(web, "Up", .shift) }
            try await press(web, "Backspace")
            XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("undo:"), to: web, from: nil))
            let selection = try await js(web, "getSelection().toString().trim()")
            XCTAssertEqual(selection as? String, "One\nTwo")
            XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("redo:"), to: web, from: nil))
            try await active(web, "Three")
            try await press(web, "x")
            XCTAssertEqual(text.string, "Intro\n\n- xThree\n\nAfter")
        }
    }

    func testNativeUndoRestoresCaretInFormattedText() async throws {
        let note = "Intro\n\nA **bold** word\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "strong", x: 0.99)
            try await press(web, "Left")
            try await press(web, "Backspace")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            try await active(web, "A bold word")
            try await press(web, "x")
            XCTAssertEqual(text.string, "Intro\n\nA **bolxd** word\n\nAfter")
        }
    }

    func testNativeUndoRedoAcrossBlocks() async throws {
        let note = "# First\n\n- One\n- Two\n- Three\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "h1", x: 0.99)
            try await press(web, "x")
            try await click(web, "li:last-child span", x: 0.001)
            for _ in 0..<2 { try await press(web, "Up", .shift) }
            try await press(web, "Backspace")
            try historyKey(web)
            try await activeSelection(web, "One\nTwo")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            try await active(web, "First")
            try historyKey(web, redo: true)
            try await active(web, "Firstx")
            try historyKey(web, redo: true)
            try await active(web, "Three")
            try historyKey(web)
            try await activeSelection(web, "One\nTwo")
        }
    }

    func activeSelection(_ web: WKWebView, _ expected: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        let selected = try await js(web, "getSelection().toString().trim()")
        XCTAssertEqual(selected as? String, expected, file: file, line: line)
    }

    func testNativeUndoCodeLinesAndTableCell() async throws {
        let note = "Intro\r\n\r\n~~~swift\r\nabc\r\ndef\r\nghi\r\n~~~\r\n\r\n| A | B |\r\n| --- | --- |\r\n| 🍏 | **abc** |"
        try await withDocument(note) { web, text, _ in
            try await click(web, "pre code", x: 0.99)
            try await press(web, "Down", .command)
            try await press(web, "Up", .shift)
            try await press(web, "Backspace")
            XCTAssertNotEqual(text.string, note)
            try historyKey(web)
            try await active(web, "abc\ndef\nghi")
            XCTAssertEqual(text.string, note)
            let selected = try await js(web, "document.activeElement.value.slice(document.activeElement.selectionStart,document.activeElement.selectionEnd)")
            XCTAssertEqual(selected as? String, "\nghi")
            try await click(web, "td:last-child", x: 0.99)
            try await press(web, "Left")
            try await press(web, "Backspace")
            try historyKey(web)
            try await active(web, "abc")
            try historyKey(web, redo: true)
            try await active(web, "ac")
            try await press(web, "x")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "**abc**", with: "**axc**"))
        }
    }

    func testNativeUndoInLongListStaysVisible() async throws {
        let note = (1...90).map { "- [ ] Task \($0)" }.joined(separator: "\n")
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:nth-child(70) span", x: 0.001)
            for _ in 0..<3 { try await press(web, "Up", .shift) }
            try await press(web, "Backspace")
            try historyKey(web)
            try await activeSelection(web, "Task 67\nTask 68\nTask 69")
            try await Task.sleep(nanoseconds: 240_000_000)
            let visible = try await js(web, """
                (() => {
                    const box = getSelection().getRangeAt(0).getBoundingClientRect();
                    return box.top >= 38 && box.bottom <= innerHeight;
                })()
                """)
            XCTAssertEqual(visible as? Bool, true)
            try await press(web, "Right")
            try await press(web, "x")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "Task 70", with: "xTask 70"))
        }
    }

    func testNativeUndoEmptyDocumentThenType() async throws {
        try await withDocument("") { web, text, _ in
            try await click(web, "#empty")
            try await press(web, "x")
            try historyKey(web)
            try await active(web, "")
            try await press(web, "a")
            XCTAssertEqual(text.string, "a")
        }
    }

    func testNativeUndoParagraphRestoresSelectionDirection() async throws {
        let note = "Intro\n\nFirst\nSecond\nThird\n\nEnd"
        try await withDocument(note, breaks: true) { web, text, _ in
            try await click(web, "section:nth-child(2) p", x: 0.001)
            try await press(web, "Down", .command)
            try await press(web, "Left", .command)
            try await press(web, "Up", .shift)
            try await press(web, "Up", .shift)
            try await activeSelection(web, "First\nSecond")
            try await press(web, "Backspace")
            try historyKey(web)
            try await activeSelection(web, "First\nSecond")
            try await press(web, "Down", .shift)
            try await activeSelection(web, "Second")
            try await press(web, "x")
            XCTAssertEqual(text.string, "Intro\n\nFirst\nxThird\n\nEnd")
        }
    }

    func testNativeChecklistClickBetweenRowsKeepsRenderedTasks() async throws {
        let note = "- [x] One\n- [ ] Two\n- [ ] Three\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:first-child span")
            try await click(web, "li:nth-child(2) span", x: 0.99, y: 1.04)
            try await active(web, "Two")
            try await press(web, "x")
            try await click(web, "li:last-child span", x: 0.001, y: -0.04)
            try await active(web, "Three")
            try await press(web, "a")
            XCTAssertEqual(text.string, "- [x] One\n- [ ] Twox\n- [ ] aThree\n\nAfter")
            try historyKey(web)
            try await active(web, "Three")
            let count = try await js(web, "document.querySelectorAll('li input[type=checkbox]').length")
            XCTAssertEqual(count as? Int, 3)
        }
    }

    func testNativeChecklistGutterAndDraftClicks() async throws {
        try await withDocument("- [x] One\n- [ ] Two") { web, text, _ in
            try await click(web, "li:last-child input", x: 1.25)
            try await active(web, "Two")
            try await press(web, "x")
            XCTAssertEqual(text.string, "- [x] One\n- [ ] xTwo")
            try await press(web, "Right", .command)
            try await press(web, "Enter")
            try await click(web, "li:last-child input", x: 1.25)
            try await active(web, "")
            try await press(web, "b")
            try await click(web, "li:nth-child(2) input")
            XCTAssertEqual(text.string, "- [x] One\n- [x] xTwo\n- [ ] b")
        }
    }
}
