import SwiftUI
import WebKit
import XCTest
@testable import ItsypadCore

extension MarkdownWebViewTests {
    // Observe the events WebKit actually delivered, including their targets after
    // scrolling or reflow. The test windows work on in-memory documents.
    func traceInteractions(_ web: WKWebView, run: () async throws -> Void) async throws {
        let failures = testRun?.failureCount
        _ = try await js(web, """
            globalThis.trace = [];
            globalThis.scriptErrors = [];
            window.addEventListener('resize', () => trace.push('resize ' + innerWidth + 'x' + innerHeight));
            for (const type of ['mousedown', 'mousemove', 'mouseup', 'click', 'keydown', 'focusin', 'input']) {
                document.addEventListener(type, e => {
                    const el = e.target;
                    const location = el.closest?.('[data-start]')?.dataset.start ?? '-';
                    const detail = e.key ?? e.inputType ?? (e.clientX == null ? '' : [e.clientX, e.clientY]);
                    trace.push([type, el.nodeName, el.className, location,
                        e.metaKey ? 'cmd' : '', e.shiftKey ? 'shift' : '', detail].join(' '));
                }, true);
            }
            window.addEventListener('error', e => scriptErrors.push(e.message + ' at line ' + e.lineno));
            window.addEventListener('unhandledrejection', e => scriptErrors.push(String(e.reason)));
            """)
        do {
            try await run()
            let errors = try await js(web, "globalThis.scriptErrors")
            XCTAssertEqual(errors as? [String], [], "WebKit script errors")
        } catch {
            await attachDocument(web)
            throw error
        }
        if testRun?.failureCount != failures { await attachDocument(web) }
    }

    func attachDocument(_ web: WKWebView) async {
        if let log = try? await js(web, """
            JSON.stringify({size:[innerWidth, innerHeight], scrollY:document.querySelector('#document-scroll')?.scrollTop,
                focus:document.activeElement?.tagName,
                start:document.activeElement?.closest('[data-start]')?.dataset.start,
                anchor:getSelection().anchorOffset, caret:getSelection().focusOffset, selection:getSelection().toString(),
                errors:globalThis.scriptErrors, events:globalThis.trace}, null, 2)
            """) as? String {
            let attachment = XCTAttachment(string: log)
            attachment.name = "Markdown interaction trace"
            add(attachment)
            print("Markdown interaction trace\n\(log.suffix(1600))")
        }
        if let snapshot = try? await web.takeSnapshot(configuration: nil) {
            let attachment = XCTAttachment(image: snapshot)
            attachment.name = "Markdown viewport"
            add(attachment)
        }
    }

    private func hover(_ web: WKWebView, _ selector: String) async throws {
        let location = try await point(web, selector)
        _ = try await js(web, """
            globalThis.hoverState = 'no movement';
            document.querySelector('\(selector)').addEventListener('mousemove', function moved(e) {
                if (e.isTrusted && e.buttons === 0 && e.target.matches(':hover')) {
                    globalThis.hoverState = 'ready';
                    this.removeEventListener('mousemove', moved, true);
                } else {
                    globalThis.hoverState = 'trusted=' + e.isTrusted + ' buttons=' + e.buttons + ' hover=' + e.target.matches(':hover');
                    trace.push('hover pending: ' + globalThis.hoverState);
                }
            }, true)
            """)
        // AppKit filters mouseMoved in hidden windows. The alternative
        // mouseDragged events inherit the current system button state.
        // Wait out any real click and verify what WebKit actually received.
        var state = ""
        for step in 0..<100 {
            if NSEvent.pressedMouseButtons != 0 {
                state = "waiting for mouse up"
                try await Task.sleep(nanoseconds: 20_000_000)
                continue
            }
            let point = NSPoint(x: location.x + CGFloat(step % 2), y: location.y)
            try mouse(web, .leftMouseDragged, at: point)
            try await Task.sleep(nanoseconds: 20_000_000)
            state = try await js(web, "globalThis.hoverState") as? String ?? ""
            if state == "ready" { return }
        }
        XCTFail("No hover over \(selector) (\(state))")
    }

    func testNativeHoverWhileEditingAndSelecting() async throws {
        let note = "# Start\n\n- [ ] One\n- [x] Two\n- [ ] Three\n\nNext"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child input", x: 1.2)
            try await hover(web, "li:first-child input")
            try await hover(web, "[data-menu=list]")
            try await active(web, "Three")
            try await press(web, "x")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "Three", with: "xThree"))
            try historyKey(web)
            try await active(web, "Three")
            try await press(web, "Left", .command)
            try await press(web, "Up", .shift)
            try await hover(web, "h1")
            try await hover(web, "li:last-child input")
            try await activeSelection(web, "Two")
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, "# Start\n\n- [ ] One\n- [ ] Three\n\nNext")
            try historyKey(web)
            try await activeSelection(web, "Two")
            XCTAssertEqual(text.string, note)
        }
    }

    private func drag(_ web: WKWebView, from start: NSPoint, to end: NSPoint) async throws {
        web.window?.makeFirstResponder(web)
        try await expectEvent(web, "mouseup")
        try mouse(web, .leftMouseDown, at: start)
        for i in 1...4 {
            let f = CGFloat(i) / 4
            let location = NSPoint(x: start.x + (end.x - start.x) * f, y: start.y + (end.y - start.y) * f)
            try mouse(web, .leftMouseDragged, at: location)
            // Let WebKit deliver selectionchange before the pointer moves again.
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try mouse(web, .leftMouseUp, at: end)
        try await settle(web, "drag selection")
    }

    func testNativeDragInTaskThenHoverAndType() async throws {
        let note = "- [x] One\n- [ ] Two\n- [ ] Three"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:nth-child(2) span")
            let start = try await point(web, ".inline-editor", x: 0.001)
            let end = try await point(web, ".inline-editor", x: 0.5)
            try await drag(web, from: start, to: end)
            try await activeSelection(web, "Two")
            try await hover(web, "li:last-child input")
            try await press(web, "a")
            XCTAssertEqual(text.string, "- [x] One\n- [ ] a\n- [ ] Three")
            try historyKey(web)
            try await activeSelection(web, "Two")
            XCTAssertEqual(text.string, note)
        }
    }

    // Re-measure after each click. Switching the active editor can replace
    // the DOM, change line breaks or scroll the document.
    private func checkHit(_ web: WKWebView, _ target: String, x: Double, y: Double,
                          expected: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await click(web, target, x: x, y: y)
        let result = try await js(web, """
            (() => {
                const f = document.activeElement;
                return document.querySelectorAll('main .inline-editor, main textarea').length === 1 &&
                    f.matches('.inline-editor') && f.closest('\(expected)') !== null &&
                    f.contains(getSelection().focusNode);
            })()
            """)
        if result as? Bool != true {
            let detail = try await js(web, """
                JSON.stringify({focus:document.activeElement?.outerHTML.slice(0,200),
                    rect:document.querySelector('\(expected)')?.getBoundingClientRect()})
                """)
            XCTFail("\(Int(web.bounds.width)) pt, click \(target) (\(x), \(y)) should focus \(expected). \(detail ?? "")",
                    file: file, line: line)
            throw InteractionError.wrongFocus
        }
    }

    private enum InteractionError: Error { case wrongFocus, missingDocument }

    func testNativeWelcomeHitAreas() async throws {
        let note = TabStore.welcomeContent
        for width in [360, 960] {
            let size = NSSize(width: width, height: 525)
            try await withDocument(note, theme: width == 360 ? .dark : .light, size: size) { web, text, page in
                let tasks = try await js(web, "Array.from(document.querySelectorAll('li input'), el => el.checked)")
                let states = try XCTUnwrap(tasks as? [Bool])
                XCTAssertEqual(states.count, 8)
                for index in 1...states.count {
                    let row = "li:nth-child(\(index))"
                    try await hover(web, row + " input")
                    try await checkHit(web, row + " input", x: 1.21, y: 0.5, expected: row)
                    for (x, y) in [(0.01, 0.1), (0.25, 0.5), (0.985, 0.9)] {
                        try await checkHit(web, row + " > span", x: x, y: y, expected: row)
                    }
                    if index < states.count {
                        let next = "li:nth-child(\(index + 1))"
                        try await checkHit(web, row + " > span", x: 0.5, y: 1.02, expected: row)
                        try await checkHit(web, next + " > span", x: 0.5, y: -0.02, expected: next)
                    }
                    let actual = try await js(web, "Array.from(document.querySelectorAll('li input'), el => el.checked)")
                    XCTAssertEqual(actual as? [Bool], states)
                    XCTAssertEqual(page.mode, .document)
                    XCTAssertEqual(text.string, note)
                }
            }
        }
    }

    func testNativeMixedBlockHitAreas() async throws {
        let note = """
        # Title

        Plain **bold** text and *style*

        > Quote

        - Parent
          - Child
          - Child
        - Last

        1. **One**
        2. Two

        | A | B |
        | --- | --- |
        | 🍏 | **bold** |
        |  | 2 |

        ~~~swift
        let a = 1
        ~~~

        End
        """
        for width in [380, 920] {
            try await withDocument(note, size: NSSize(width: width, height: 490)) { web, text, _ in
                for target in ["h1", "section > p", "blockquote p", "section > ul > li:first-child > span",
                               "ul ul li:first-child > span", "ul ul li:last-child > span", "section > ul > li:last-child > span",
                               "ol li:first-child > span", "ol li:last-child > span",
                               "th:first-child", "th:last-child", "tbody tr:first-child td:first-child",
                               "tbody tr:first-child td:last-child", "tbody tr:last-child td:first-child",
                               "tbody tr:last-child td:last-child"] {
                    for (x, y) in [(0.02, 0.1), (0.5, 0.5), (0.98, 0.9)] {
                        try await checkHit(web, target, x: x, y: y, expected: target)
                        XCTAssertEqual(text.string, note)
                    }
                }
                try await checkHit(web, "table", x: 0.001, y: 0.1, expected: "th:first-child")
                try await checkHit(web, "table", x: 0.999, y: 0.91, expected: "tbody tr:last-child td:last-child")
                try await click(web, "pre code")
                try await active(web, "let a = 1")
                try await checkHit(web, "section:last-child p", x: 0.1, y: 0.5, expected: "section:last-child p")
                XCTAssertEqual(text.string, note)
            }
        }
    }

    // Exercise the real SwiftUI view hierarchy, tab store, source text view
    // and debounced preview update together, using an isolated scratch tab.
    func testNativeDocumentSurvivesTabsAndModeChanges() async throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = TabStore(sessionURL: url)
        let note = "# Test\n\n- [x] One\n- [ ] Two\n- [ ] Three\n\nEnd"
        store.tabs[0].content = note
        store.tabs[0].markdownMode = .document
        let editor = EditorCoordinator(tabStore: store)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 930, height: 600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: BonsplitRootView(coordinator: editor))
        window.contentView = view
        defer {
            window.contentView = nil
            try? FileManager.default.removeItem(at: url)
        }

        func waitForDocument(editable: Bool) async throws -> WKWebView {
            try await waitForMarkdown(in: view, editable: editable, ready: "document.querySelectorAll('li input').length === 3")
        }

        let source = try XCTUnwrap(editor.activeTextView())
        let edited = note.replacingOccurrences(of: "Two", with: "xTwo")
        let first = try await waitForDocument(editable: true)
        try await traceInteractions(first) {
            try await click(first, "li:nth-child(2) input", x: 1.2)
            try await press(first, "x")
            XCTAssertEqual(source.string, edited)
            XCTAssertEqual(store.selectedTab?.content, edited)
        }
        editor.setMarkdownMode(.source)
        XCTAssertEqual(editor.markdownMode, .source)
        XCTAssertEqual(source.string, edited)
        editor.setMarkdownMode(.split)
        let split = try await waitForDocument(editable: false)
        let label = try await js(split, "document.querySelector('li:nth-child(2) span').textContent")
        XCTAssertEqual(label as? String, "xTwo")
        editor.togglePreview()
        XCTAssertEqual(editor.markdownMode, .source)
        editor.setMarkdownMode(.document)
        editor.newTab()
        XCTAssertNotIdentical(editor.activeTextView(), source)
        editor.closeCurrentTab()
        XCTAssertIdentical(editor.activeTextView(), source)
        let restored = try await waitForDocument(editable: true)
        try await traceInteractions(restored) {
            try await click(restored, "li:nth-child(2) span", x: 0.99, y: 1.025)
            try await active(restored, "xTwo")
            try await press(restored, "b")
            window.setContentSize(NSSize(width: 414, height: 450))
            window.layoutIfNeeded()
            // Cross the 180 ms source refresh while editing the same row.
            try await Task.sleep(nanoseconds: 300_000_000)
            try await hover(restored, "li:last-child input")
            try await active(restored, "xTwob")
            try historyKey(restored)
            try await active(restored, "xTwo")
            XCTAssertEqual(editor.markdownToolbarMode, .document)
            XCTAssertEqual(source.string, edited)
            XCTAssertEqual(store.selectedTab?.content, edited)
            // The coordinator that registered this edit has been dismantled.
            try historyKey(restored)
            try await active(restored, "Two")
            XCTAssertEqual(source.string, note)
            try historyKey(restored, redo: true)
            try await active(restored, "xTwo")
            XCTAssertEqual(source.string, edited)
        }
        store.saveSession()
        let reopened = TabStore(sessionURL: url)
        XCTAssertEqual(reopened.selectedTab?.content, edited)
        XCTAssertEqual(reopened.selectedTab?.markdownMode, .document)
    }

    func testNativeRepeatedTaskEditsAcrossReflow() async throws {
        var rows = ["- [ ] Same", "- [x] Two", "- [ ] Same", "- [ ] 🍏", "- [x] Five", "- [ ] Last"]
        func markdown() -> String { "# Tasks\r\n\r\n" + rows.joined(separator: "\r\n") + "\r\n\r\nEnd" }
        try await withDocument(markdown(), theme: .dark) { web, text, _ in
            // Keep one live editor and undo stack as focus, source offsets,
            // checkbox states and window geometry keep changing.
            for (step, index) in [5, 0, 3, 1, 5, 2, 0, 4].enumerated() {
                let row = "li:nth-child(\(index + 1))"
                let next = "li:nth-child(\((index + 1) % rows.count + 1))"
                let before = markdown()
                let label = String(rows[index].dropFirst(6))
                web.window?.setContentSize(NSSize(width: step.isMultiple(of: 2) ? 370 : 850, height: 480))
                web.window?.layoutIfNeeded()
                try await hover(web, row + " input")
                try await click(web, row + " input", x: 1.24)
                try await active(web, label)
                try await press(web, "x")
                rows[index].insert("x", at: rows[index].index(rows[index].startIndex, offsetBy: 6))
                XCTAssertEqual(text.string, markdown(), "Typing at step \(step)")
                try await press(web, "Right", .command)
                try await press(web, "Enter")
                try await active(web, "")
                try await hover(web, next + " input")
                try await press(web, "Backspace")
                try await active(web, "x" + label)
                XCTAssertEqual(text.string, markdown(), "Removing a draft at step \(step)")
                try historyKey(web)
                try await active(web, label)
                XCTAssertEqual(text.string, before, "Undo at step \(step)")
                try historyKey(web, redo: true)
                try await active(web, "x" + label)
                XCTAssertEqual(text.string, markdown(), "Redo at step \(step)")
                try await click(web, next + " input")
                let other = (index + 1) % rows.count
                rows[other] = (rows[other].hasPrefix("- [x]") ? "- [ ] " : "- [x] ") + rows[other].dropFirst(6)
                XCTAssertEqual(text.string, markdown(), "Toggle at step \(step)")
                let count = try await js(web, "document.querySelectorAll('li input[data-offset]').length")
                XCTAssertEqual(count as? Int, rows.count)
            }
        }
    }

    func testNativeUnmappedRowsAndTableWhitespaceStayRendered() async throws {
        let note = "Intro\n\n- First\n\n  Second paragraph\n\n- Last\n\n| A | B |\n| --- | --- |\n| X | Y |\n\nEnd"
        try await withDocument(note) { web, text, _ in
            try await click(web, "section > p")
            try await click(web, "li:first-child p:nth-child(2)")
            let paragraphs = try await js(web, "document.querySelectorAll('li:first-child p').length")
            XCTAssertEqual(paragraphs as? Int, 2)
            try await click(web, "td:first-child")
            try await active(web, "X")
            try await click(web, "section[data-kind=table]", x: 0.96)
            let fields = try await js(web, "document.querySelectorAll('main .inline-editor, main textarea').length")
            XCTAssertEqual(fields as? Int, 0)
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeTypingHistoryHasNoExtraWebKitUndoSteps() async throws {
        let note = "- [ ] One\n- [ ] Two"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child span", x: 0.99)
            try await press(web, "a")
            try await press(web, "b")
            try await press(web, "x")
            XCTAssertEqual(text.string, note + "abx")
            let manager = try XCTUnwrap(text.undoManager)
            var steps = 0
            while manager.canUndo && steps < 4 {
                let previous = text.string
                try historyKey(web)
                let focused = try await js(web, "document.activeElement.matches('li .inline-editor')")
                XCTAssertEqual(focused as? Bool, true)
                XCTAssertNotEqual(text.string, previous, "Every Undo should change the note")
                steps += 1
            }
            XCTAssertFalse(manager.canUndo)
            XCTAssertEqual(text.string, note)
            try await active(web, "Two")
            for _ in 0..<steps {
                let previous = text.string
                try historyKey(web, redo: true)
                XCTAssertNotEqual(text.string, previous, "Every Redo should change the note")
            }
            XCTAssertFalse(manager.canRedo)
            XCTAssertEqual(text.string, note + "abx")
            try await active(web, "Twoabx")
        }
    }

    func testNativeDragAcrossBulletsAndNumberThem() async throws {
        let note = "Intro\r\n\r\n- One\r\n- **Two**\r\n- Three\r\n\r\nEnd"
        let numbered = "Intro\r\n\r\n1. One\r\n2. **Two**\r\n3. Three\r\n\r\nEnd"
        for initial in [nil, "li:first-child > span", "li:nth-child(2) > span", "p"] {
            try await withDocument(note) { web, text, _ in
                if let initial { try await click(web, initial) }
                let a = try await point(web, "li:first-child > span", x: 0.001)
                let b = try await point(web, "li:last-child > span", x: 0.8)
                try await drag(web, from: a, to: b)
                try await activeSelection(web, "One\nTwo\nThree")
                try await hover(web, "[data-menu=list]")
                try await click(web, "[data-menu=list]")
                try await activeSelection(web, "One\nTwo\nThree")
                try await click(web, "#choices [data-action=numbers]")
                XCTAssertEqual(text.string, numbered, initial ?? "fresh")
                try await activeSelection(web, "One\nTwo\nThree")
                let count = try await js(web, "document.querySelectorAll('ol > li').length")
                XCTAssertEqual(count as? Int, 3)
                try historyKey(web)
                XCTAssertEqual(text.string, note)
                try await activeSelection(web, "One\nTwo\nThree")
                try historyKey(web, redo: true)
                XCTAssertEqual(text.string, numbered)
            }
        }
    }

    func testNativeDragFromEditingTaskBackwards() async throws {
        try await withDocument("- [x] One\n- [ ] Two\n- [ ] Three\n\nEnd") { web, text, _ in
            try await click(web, "li:last-child > span", x: 0.95)
            try await press(web, "x")
            let a = try await point(web, ".inline-editor", x: 0.9)
            let b = try await point(web, "li:first-child > span", x: 0.001)
            try await drag(web, from: a, to: b)
            try await activeSelection(web, "One\nTwo\nThreex")
            try await choose(web, "list", "numbers")
            XCTAssertEqual(text.string, "1. One\n2. Two\n3. Threex\n\nEnd")
            try await activeSelection(web, "One\nTwo\nThreex")
            try historyKey(web)
            XCTAssertEqual(text.string, "- [x] One\n- [ ] Two\n- [ ] Threex\n\nEnd")
        }
    }

    func testNativeShiftConvertMiddleOfList() async throws {
        let note = "- Leave\n- **Two**\n- Three\n- End"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child > span", x: 0.001)
            for _ in 0..<2 { try await press(web, "Up", .shift) }
            try await activeSelection(web, "Two\nThree")
            try await choose(web, "list", "numbers")
            XCTAssertEqual(text.string, "- Leave\n1. **Two**\n2. Three\n- End")
            try await activeSelection(web, "Two\nThree")
            try await choose(web, "list", "tasks")
            XCTAssertEqual(text.string, "- Leave\n- [ ] **Two**\n- [ ] Three\n- End")
            try await activeSelection(web, "Two\nThree")
            try await choose(web, "list", "bullets")
            XCTAssertEqual(text.string, note)
            try await choose(web, "list", "none")
            XCTAssertEqual(text.string, "- Leave\n\n**Two**\nThree\n\n- End")
            // With single line breaks hidden the paragraph reads as one line.
            try await activeSelection(web, "Two Three")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            try await activeSelection(web, "Two\nThree")
        }
    }

    func testNativeDragConvertNestedList() async throws {
        let note = "- Parent\n  - First\n  - Second\n- Last"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "li:first-child > span", x: 0.001)
            let b = try await point(web, "section > ul > li:last-child > span", x: 0.95)
            try await drag(web, from: a, to: b)
            try await choose(web, "list", "numbers")
            XCTAssertEqual(text.string, "1. Parent\n   1. First\n   2. Second\n2. Last")
            let count = try await js(web, "document.querySelectorAll('ol ol > li').length")
            XCTAssertEqual(count as? Int, 2)
            try await choose(web, "list", "bullets")
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeDragConvertAfterEditingMiddleRow() async throws {
        try await withDocument("- Before\n- First\n- Second\n- Third\n- After") { web, text, _ in
            try await click(web, "li:nth-child(3) > span", x: 0.99)
            try await press(web, "x")
            let a = try await point(web, "li:nth-child(4) > span", x: 0.95)
            let b = try await point(web, "li:nth-child(2) > span", x: -0.01)
            try await drag(web, from: a, to: b)
            try await activeSelection(web, "First\nSecondx\nThird")
            try await choose(web, "list", "numbers")
            XCTAssertEqual(text.string, "- Before\n1. First\n2. Secondx\n3. Third\n- After")
            try await activeSelection(web, "First\nSecondx\nThird")
            try await click(web, "ol > li:nth-child(2) > span", x: 0.99)
            try await press(web, "b")
            XCTAssertEqual(text.string, "- Before\n1. First\n2. Secondxb\n3. Third\n- After")
        }
    }

    func testNativeDragConvertParentKeepsItsUnselectedChildren() async throws {
        let note = "- First\n- Parent\n  - Child\n    - Grandchild\n  - Other\n- End"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "li:first-child > span", x: 0.001)
            let b = try await point(web, "li:nth-child(2) > span", x: 0.95)
            try await drag(web, from: a, to: b)
            try await choose(web, "list", "numbers")
            XCTAssertEqual(text.string, "1. First\n2. Parent\n   - Child\n     - Grandchild\n   - Other\n- End")
            try await activeSelection(web, "First\nParent")
            let count = try await js(web, "document.querySelectorAll('ol ul li').length")
            XCTAssertEqual(count as? Int, 3)
            try await choose(web, "list", "bullets")
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeDragReselectAndConvertPartialLabels() async throws {
        try await withDocument("- Before\n- First\n- Second\n- Third\n- After") { web, text, _ in
            let a = try await point(web, "li:nth-child(3) > span", x: 0.99)
            let b = try await point(web, "li:nth-child(2) > span", x: 0.001)
            try await drag(web, from: a, to: b)
            try await activeSelection(web, "First\nSecond")
            let c = try await point(web, "li:nth-child(4) > span", x: 0.024)
            let d = try await point(web, "li:nth-child(2) > span", x: 0.023)
            try await drag(web, from: c, to: d)
            let selected = try await js(web, "getSelection().toString()") as? String
            XCTAssertTrue(selected?.contains("\nSecond\n") == true)
            try await choose(web, "list", "numbers")
            XCTAssertEqual(text.string, "- Before\n1. First\n2. Second\n3. Third\n- After")
            try await activeSelection(web, try XCTUnwrap(selected))
        }
    }

    func testNativeDragPastLastBulletAndConvert() async throws {
        for (startEditing, backwards) in [(false, false), (true, false), (false, true), (true, true)] {
            try await withDocument("Intro\n\n- One\n- Two\n- Three\n\nAfter") { web, text, _ in
                if startEditing { try await click(web, "li:nth-child(2) > span") }
                let a = try await point(web, "li:first-child > span", x: -0.02, y: backwards ? -0.15 : 0.5)
                let b = try await point(web, "li:last-child > span", x: 0.6, y: backwards ? 0.5 : 1.15)
                try await drag(web, from: backwards ? b : a, to: backwards ? a : b)
                try await activeSelection(web, "One\nTwo\nThree")
                try await choose(web, "list", "numbers")
                XCTAssertEqual(text.string, "Intro\n\n1. One\n2. Two\n3. Three\n\nAfter")
            }
        }
    }

    func testNativeDragAcrossTasksThenCheckOne() async throws {
        try await withDocument("- [ ] One\n- [ ] Two\n- [ ] Three") { web, text, _ in
            let a = try await point(web, "li:first-child > span", x: 0.001)
            let b = try await point(web, "li:last-child > span", x: 0.9)
            try await drag(web, from: a, to: b)
            try await activeSelection(web, "One\nTwo\nThree")
            try await click(web, "li:nth-child(2) input")
            XCTAssertEqual(text.string, "- [ ] One\n- [x] Two\n- [ ] Three")
        }
    }

    func testNativeChangeOneNestedRowPreservesIndentation() async throws {
        try await withDocument("- Parent\n  - Child\n    - Leaf\n- End") { web, text, _ in
            try await click(web, "ul ul li > span")
            try await choose(web, "list", "numbers")
            XCTAssertEqual(text.string, "- Parent\n  1. Child\n     - Leaf\n- End")
            try await active(web, "Child")
            try await choose(web, "list", "bullets")
            XCTAssertEqual(text.string, "- Parent\n  - Child\n    - Leaf\n- End")
        }
    }

    func testNativeDragIncludesNewlyTypedItem() async throws {
        try await withDocument("- One\n- Two\n- End") { web, text, _ in
            try await click(web, "li:nth-child(2) > span", x: 0.99)
            try await press(web, "Enter")
            try await press(web, "x")
            let a = try await point(web, ".inline-editor", x: 0.9)
            let b = try await point(web, "li:first-child > span", x: 0.001)
            try await drag(web, from: a, to: b)
            try await activeSelection(web, "One\nTwo\nx")
            try await choose(web, "list", "numbers")
            XCTAssertEqual(text.string, "1. One\n2. Two\n3. x\n- End")
            try await activeSelection(web, "One\nTwo\nx")
            try historyKey(web)
            XCTAssertEqual(text.string, "- One\n- Two\n- x\n- End")
        }
    }

    // Also accepts an external Markdown example. Only the test window's
    // in-memory copy is edited, with a complete Undo after every click.
    func testNativeEditEachRenderedBlock() async throws {
        let sample = """
        # Examples

        See [this][local] and <https://example.com> for more.

        [local]: https://example.com "Title"

        Keep \\*literal\\*, &amp; and <kbd>K</kbd> here.<br>Second line.

        A small ![dot](dot.png) in the middle.

        Hard break\u{20}\u{20}
        then a soft
        break.

        | Ship | Test | Done |
        | :--- | :--: | ---: |
        | Mac | **Ready** | |
        | 🐦 | A \\| B | [link](https://example.com) |

        A sentence that was
        wrapped in the source with **bold**, \u{60}code\u{60} and a literal \u{60}\u{60} \u{60} \u{60}\u{60}.

        ----

        > First line
        > and a continuation.
        >
        > > Nested quote
        >
        > 1. First
        > 2. Next
        >
        >     let a = 1

        *   A long list item
            with a hanging indent.

            A second paragraph.

        *   Another item

                print("a")

            > Two lines
            > of quotation.

            let b = 2
                more()

        ~~~swift
        let c = 3
        ~~~

        ~~~
        Still writing code
        """
        let path = ProcessInfo.processInfo.environment["ITSYPAD_TEST_MARKDOWN_PATH"]
        let note = try path.map { try String(contentsOfFile: $0, encoding: .utf8) } ?? sample
        try await checkRenderedBlocks(note, width: 720, x: 0.99)
        if path != nil {
            try await checkRenderedBlocks(note, width: 390, x: 0.48)
            try await checkRenderedBlocks(note, width: 1050, x: 0.025)
        }
    }

    private func checkRenderedBlocks(_ note: String, width: CGFloat, x: Double) async throws {
        try await withDocument(note, size: NSSize(width: width, height: 480)) { web, text, _ in
            let count = try await js(web, """
                document.addEventListener('click', e => { if (e.target.closest('a')) e.preventDefault(); }, true);
                globalThis.editTargets = () => [...document.querySelectorAll(
                    'main h1, main h2, main h3, main h4, main h5, main h6, main p, main pre code, main th, main td, main li:not(:has(> p, > pre, > blockquote))'
                )].map(el => el.matches('li') ? (el.querySelector(':scope > span') ?? el) : el);
                editTargets().length
                """)
            let total = try XCTUnwrap(count as? Int)
            XCTAssertGreaterThan(total, 0)
            if try await js(web, "!!document.querySelector('main hr')") as? Bool == true {
                try await click(web, "main hr")
                let intact = try await js(web, "!!document.querySelector('main hr') && !document.querySelector('main textarea')")
                XCTAssertEqual(intact as? Bool, true)
                XCTAssertTrue(text.string == note)
            }
            for i in 0..<total {
                let info = try await js(web, """
                    (() => {
                        const el = editTargets()[\(i)];
                        el.dataset.probe = 'yes';
                        el.scrollIntoView({block:'center'});
                        const code = el.matches('pre code');
                        const text = el.innerText;
                        const {left, top, height, width} = el.getBoundingClientRect();
                        // Avoid following links. Click in the label's margin instead.
                        const y = Math.round(top + height / 2);
                        const point = Math.round(left + width * \(x));
                        const link = document.elementFromPoint(point, y)?.closest('a');
                        const caret = document.caretRangeFromPoint(link ? Math.round(left + 0.99 * width) : point, y);
                        const before = document.createRange();
                        before.selectNodeContents(el);
                        if (el.contains(caret?.startContainer)) before.setEnd(caret.startContainer, caret.startOffset);
                        // Range.toString() drops BR elements. Include the
                        // visible line break when comparing caret positions.
                        const fragment = before.cloneContents();
                        fragment.querySelectorAll('br').forEach(br => br.replaceWith('\\n'));
                        const prefix = fragment.textContent;
                        globalThis.checkProbe = () => {
                            const field = document.activeElement;
                            if (!el.contains(field)) return 'focus ' + field.tagName;
                            if (code !== field.matches('textarea')) return 'wrong editor';
                            if (code && !field.closest('pre')?.querySelector('header button')) return 'lost Copy';
                            const tidy = s => code ? s : s.replace(/\\s+/g,' ').trim();
                            if (tidy(field.value ?? field.innerText) !== tidy(text)) return 'changed visible text';
                            const typed = document.createRange();
                            typed.selectNodeContents(field);
                            if (!code) typed.setEnd(getSelection().focusNode, getSelection().focusOffset);
                            const actual = code ? field.value.slice(0,field.selectionStart) : typed.toString();
                            if (tidy(prefix) !== tidy(actual)) return 'caret moved from ' + prefix.length + ' to ' + actual.length;
                            const delta = el.getBoundingClientRect().height - height;
                            return Math.abs(delta) > 2 ? 'height changed by ' + delta : '';
                        };
                        return (link ? 'link ' : '') + el.tagName + ' at ' + el.closest('section').dataset.start;
                    })()
                    """)
                let target = "\(Int(width)) pt block \(i) \(info ?? "")"
                try await click(web, "[data-probe=yes]", x: (info as? String)?.hasPrefix("link ") == true ? 0.99 : x)
                let result = try await js(web, "checkProbe()")
                XCTAssertEqual(result as? String, "", target)
                XCTAssertTrue(text.string == note, "\(target) changed on click")
                if (result as? String)?.hasPrefix("focus ") == false {
                    let emptyCell = try await js(web, """
                        (() => {
                            const cell = document.activeElement.closest('td');
                            return cell && cell.dataset.start === cell.dataset.end ? +cell.dataset.start : null;
                        })()
                        """) as? Int
                    try await press(web, "x")
                    let after = text.string
                    if let offset = emptyCell {
                        // GFM fills in missing cells. Typing in one also inserts
                        // the missing separators at the end of that row.
                        let added = after.utf16.count - note.utf16.count
                        let range = NSRange(location: offset, length: max(0, added))
                        let inserted = NSMaxRange(range) <= after.utf16.count ? (after as NSString).substring(with: range) : ""
                        let expected = (note as NSString).replacingCharacters(in: NSRange(location: offset, length: 0), with: inserted)
                        XCTAssertTrue(inserted.range(of: #"^(?:x| ?(?:\|  )*\| x ?)$"#, options: .regularExpression) != nil, target)
                        XCTAssertTrue(after == expected, "\(target) changed unrelated source")
                        try await active(web, "x")
                    } else {
                        let difference = after.difference(from: note)
                        XCTAssertTrue(difference.removals.isEmpty && difference.insertions.count == 1, "\(target) changed unrelated source")
                    }
                    if after != note {
                        try historyKey(web)
                        XCTAssertTrue(text.string == note, "\(target) didn't undo")
                    }
                }
                try await press(web, "Escape")
                _ = try await js(web, "document.querySelector('[data-probe]')?.removeAttribute('data-probe')")
            }
            print("Checked \(total) editable blocks at \(Int(width)) pt")
        }
    }

    func testNativeEditNestedBlocksWithoutChangingSiblings() async throws {
        let note = "> **First**\r\n> line\r\n>\r\n> > Inside\r\n>\r\n> Back\r\n\r\n- Intro\r\n\r\n  Second\r\n  line\r\n\r\n      code()\r\n\r\n- End"
        try await withDocument(note) { web, text, _ in
            try await click(web, "blockquote p", x: 0.99)
            try await press(web, "Down", .command)
            try await press(web, "x")
            try await click(web, "blockquote blockquote p", x: 0.99)
            try await press(web, "a")
            try await click(web, "li p:nth-of-type(2)", x: 0.99)
            try await press(web, "Down", .command)
            try await press(web, "x")
            try await click(web, "li pre code", x: 0.99)
            try await active(web, "code()")
            try await press(web, "Enter")
            try await press(web, "b")
            try await press(web, "Escape")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "line", with: "linex")
                .replacingOccurrences(of: "Inside", with: "Insidea")
                .replacingOccurrences(of: "code()", with: "code()\r\n      b"))
        }
    }

    func testNativeLooseChecklistWithCodeAndContinuation() async throws {
        let note = "- [x] Before\r\n\r\n      code()\r\n\r\n- [ ] Next\r\n\r\n  After"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child p:first-child", x: 0.99)
            try await active(web, "Next")
            try await press(web, "b")
            try await click(web, "li:first-child input")
            let changed = note.replacingOccurrences(of: "Next", with: "Nextb")
                .replacingOccurrences(of: "[x]", with: "[ ]")
            XCTAssertEqual(text.string, changed)
            try await click(web, "li pre code", x: 0.99)
            try await active(web, "code()")
            try await press(web, "a")
            try await click(web, "li:last-child p:last-child", x: 0.99)
            try await active(web, "After")
            try await press(web, "x")
            try await click(web, "li:last-child input")
            let edited = changed.replacingOccurrences(of: "code()", with: "code()a") + "x"
            XCTAssertEqual(text.string, edited.replacingOccurrences(of: "[ ] Next", with: "[x] Next"))
            try historyKey(web)
            XCTAssertEqual(text.string, edited)
        }
    }

    func testNativeReturnAfterLooseTaskPlacesSiblingAfterChildren() async throws {
        for child in ["  Second paragraph", "      code()", "  ~~~swift\n  print(1)\n  ~~~", "  - [ ] Child\n\n  Last paragraph"] {
            let item = "- [x] First\n\n" + child
            let note = item + "\n\n- [ ] Last"
            try await withDocument(note) { web, text, _ in
                try await click(web, "li:first-child > p:first-child", x: 0.99)
                try await active(web, "First")
                try await press(web, "Enter")
                try await active(web, "")
                try await press(web, "Backspace")
                XCTAssertEqual(text.string, note)
                try await click(web, "li:first-child > p:first-child", x: 0.99)
                try await press(web, "Enter")
                try await press(web, "x")
                try await press(web, "Escape")
                let expected = item + "\n- [ ] x\n\n- [ ] Last"
                XCTAssertEqual(text.string, expected, child)
                let label = try await js(web, "document.querySelector('section > ul > li:nth-child(2)')?.innerText.trim()")
                XCTAssertEqual(label as? String, "x", child)
                try await click(web, "section > ul > li:nth-child(2) input")
                XCTAssertEqual(text.string, expected.replacingOccurrences(of: "[ ] x", with: "[x] x"))
            }
        }
    }

    func testNativeShiftSelectLooseTasksAcrossRows() async throws {
        let start = "- [x] Intro\n\n  Context\n\n"
        let end = "- [ ] Three\n\nAfter"
        let note = start + "- [x] One\n- [ ] Two\n" + end
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child p", x: 0.001)
            for _ in 0..<2 { try await press(web, "Up", .shift) }
            let selection = try await js(web, "getSelection().toString().trim()")
            XCTAssertEqual((selection as? String)?.split(separator: "\n"), ["One", "Two"])
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, start + end)
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            try await press(web, "a")
            XCTAssertEqual(text.string, start + "- [ ] aThree\n\nAfter")
        }
    }

    func testNativeEditQuotedParagraphWithReturnAndUndo() async throws {
        let note = "> First\n> continued\n>\n> Second\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "blockquote p", x: 0.99)
            try await press(web, "Enter")
            try await press(web, "x")
            XCTAssertEqual(text.string, "> First\n> continued\n> \n> x\n>\n> Second\n\nAfter")
            try await press(web, "Escape")
            try await click(web, "blockquote p:nth-child(3)", x: 0.99)
            try await press(web, "x")
            try historyKey(web)
            try await active(web, "Second")
            try await press(web, "a")
            XCTAssertTrue(text.string.hasSuffix("> Seconda\n\nAfter"))
        }
    }

    func testNativeKeepCodeIndentOnUndoRedoAndLanguageChange() async throws {
        let note = "Intro\n\n    foo()\n        bar()\n    end\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "pre code", x: 0.99)
            try await press(web, "x")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            try await active(web, "foo()\n    bar()\nend")
            try historyKey(web, redo: true)
            try await press(web, "b")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "bar()", with: "bar()xb"))
            try await choose(web, "styling", "fence")
            try await click(web, "#choices [data-action=swift]")
            let fence = String(repeating: "\u{60}", count: 3)
            XCTAssertEqual(text.string, "Intro\n\n\(fence)swift\nfoo()\n    bar()xb\nend\n\(fence)\n\nAfter")
        }
    }

    func testNativeHiddenSoftBreaksNavigateByVisibleLine() async throws {
        let note = "Start\n\nOne\nTwo\n\n> Three\n> Four\n\n- First\n  continuation\n- Last"
        try await withDocument(note) { web, text, _ in
            try await click(web, "section > p", x: 0.001)
            let stops = ["Start", "One\nTwo", "Three\nFour", "First\n  continuation", "Last"]
            for expected in stops.dropFirst() {
                try await press(web, "Down")
                try await active(web, expected)
            }
            for expected in stops.dropLast().reversed() {
                try await press(web, "Up")
                try await active(web, expected)
            }
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeReplaceParagraphThroughLooseList() async throws {
        let middle = "But here is the alternative:\n\n*   First\n*   Next\n\nList items have paragraphs:\n\n1.  A longer item\n\n    Another paragraph.\n\n2.  Last item."
        let prefix = "- Keep this list\n\n", suffix = "\n\nAfter"
        let note = prefix + middle + suffix
        for (initial, key) in [(nil, "Backspace"), ("section:nth-child(2) p", "x"), ("ol > li:last-child p", "Backspace")] {
            try await withDocument(note) { web, text, _ in
                if let initial { try await click(web, initial) }
                let start = try await point(web, "section:nth-child(2) p", x: 0.001)
                let end = try await point(web, "ol > li:last-child p", x: 0.95)
                let reverse = initial?.hasPrefix("ol") == true
                try await drag(web, from: reverse ? end : start, to: reverse ? start : end)
                let before = try await js(web, "getSelection().toString().trim()") as? String
                XCTAssertTrue(before?.hasPrefix("But here") == true && before?.hasSuffix("Last item.") == true)
                try await press(web, key)
                let expected = prefix + (key == "x" ? "x" + suffix : "After")
                XCTAssertEqual(text.string, expected)
                if text.string == note { return }
                try historyKey(web)
                XCTAssertEqual(text.string, note)
                try await activeSelection(web, try XCTUnwrap(before))
                try await press(web, "b")
                XCTAssertEqual(text.string, prefix + "b" + suffix)
                try await press(web, "a")
                XCTAssertEqual(text.string, prefix + "ba" + suffix)
            }
        }
    }

    func testNativeDragPartialParagraphsThroughAList() async throws {
        let note = "Intro\r\n\r\n**Keep** start\r\n\r\n- A\r\n- B\r\n\r\nend *here*\r\n\r\nLast"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "strong", x: 0.99)
            let b = try await point(web, "em", x: 0.001)
            try await drag(web, from: a, to: b)
            try await press(web, "x")
            XCTAssertEqual(text.string, "Intro\r\n\r\n**Keep**x*here*\r\n\r\nLast")
            try await press(web, "a")
            XCTAssertEqual(text.string, "Intro\r\n\r\n**Keep**xa*here*\r\n\r\nLast")
        }
    }

    func testNativeCollapseMixedSelectionAndKeepTyping() async throws {
        for key in ["Left", "Right", "click", "Escape"] {
            let note = "Intro\n\n- One\n- Two\n\nAfter"
            try await withDocument(note) { web, text, _ in
                try await click(web, "li:last-child > span")
                let a = try await point(web, "section > p", x: 0.001)
                let b = try await point(web, "li:last-child > span", x: 0.99)
                try await drag(web, from: a, to: b)
                let selection = try await js(web, "getSelection().toString().trim()") as? String
                XCTAssertTrue(selection?.hasSuffix("Two") == true, selection ?? "No selection")
                if key == "click" { try await click(web, "section:last-child > p", x: 0.99) }
                else { try await press(web, key) }
                try await press(web, "x")
                let expected = key == "Left" ? "x" + note : key == "click" ? note + "x" : note.replacingOccurrences(of: "Two", with: "Twox")
                XCTAssertEqual(text.string, expected, key)
            }
        }
    }

    func testNativeDeleteMixedSelectionAndContinueAtDraft() async throws {
        let note = "Before\n\n- One\n- Two\n\nAfter"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "li:first-child > span", x: 0.001)
            let b = try await point(web, "section:last-child p", x: 0.99)
            try await drag(web, from: a, to: b)
            try await press(web, "Backspace")
            try await active(web, "")
            try await press(web, "x")
            try await press(web, "a")
            XCTAssertEqual(text.string, "Before\n\nxa")
            // AppKit can coalesce the two keystrokes into a single undo group.
            for _ in 0..<3 where text.string != note {
                let previous = text.string
                try historyKey(web)
                XCTAssertNotEqual(text.string, previous)
            }
            XCTAssertEqual(text.string, note)
            let selection = try await js(web, "getSelection().toString()") as? String
            XCTAssertTrue(selection?.contains("One") == true && selection?.contains("After") == true)
        }
    }

    func testNativeMixedSelectionEndsAtStartOfNextHeading() async throws {
        let first = "Before\n\n", last = "## Keep *this*\n\nEnd"
        let note = first + "Intro\n\n- One\n- Two\n\n" + last
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "section:nth-child(2) p", x: 0.001)
            let b = try await point(web, "h2", x: 0.001)
            try await drag(web, from: a, to: b)
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, first + last)
            try await press(web, "x")
            XCTAssertEqual(text.string, first + "x\n\n" + last)
            if text.string != first + "x\n\n" + last { return }
            try historyKey(web)
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            try await press(web, "a")
            XCTAssertEqual(text.string, first + "a\n\n" + last)
        }
    }

    func testNativeMixedSelectionAcrossPartOfTwoLists() async throws {
        let note = "- Keep\n- One\n\nIntro\n\n1. Two\n2. Keep\n\nEnd"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "ul li:last-child > span", x: 0.001)
            let b = try await point(web, "ol li:first-child > span", x: 0.99)
            try await drag(web, from: a, to: b)
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, "- Keep\n\n2. Keep\n\nEnd")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            try await press(web, "x")
            XCTAssertEqual(text.string, "- Keep\n- x\n\n2. Keep\n\nEnd")
        }
    }

    func testNativeMixedSelectionPreservesPartialCodeFences() async throws {
        let note = "~~~\nleft\nold\n~~~\n\nold *tail*\n\nEnd"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "pre code", x: 0.9, y: 0.25)
            let b = try await point(web, "em", x: 0.001)
            try await drag(web, from: a, to: b)
            try await press(web, "x")
            try await press(web, "a")
            XCTAssertEqual(text.string, "~~~\nleftxa\n~~~\n\n*tail*\n\nEnd")
        }
        let inverse = "**Keep** old\n\n~~~\nold\nright\n~~~\n\nEnd"
        try await withDocument(inverse) { web, text, _ in
            let a = try await point(web, "strong", x: 0.99)
            let b = try await point(web, "pre code", x: 0.001, y: 0.65)
            try await drag(web, from: a, to: b)
            try await press(web, "x")
            XCTAssertEqual(text.string, "**Keep**x\n\n~~~\nright\n~~~\n\nEnd")
        }
    }

    func testNativeMixedSelectionPreservesTableDelimiters() async throws {
        let table = "| A | B |\n| --- | --- |\n"
        let note = table + "| **left** old | old |\n\nold *tail*\n\nEnd"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "strong", x: 0.99)
            let b = try await point(web, "em", x: 0.001)
            try await drag(web, from: a, to: b)
            try await press(web, "x")
            try await press(web, "a")
            XCTAssertEqual(text.string, table + "| **left**xa |  |\n\n*tail*\n\nEnd")
        }
        let inverse = "**Keep** old\n\n" + table + "| old *rest* | kept |\n\nEnd"
        try await withDocument(inverse) { web, text, _ in
            let a = try await point(web, "strong", x: 0.99)
            let b = try await point(web, "em", x: 0.001)
            try await drag(web, from: a, to: b)
            try await press(web, "x")
            XCTAssertEqual(text.string, "**Keep**x\n\n|  |  |\n| --- | --- |\n| *rest* | kept |\n\nEnd")
        }
    }

    func testNativeMarkdownScrollKeepsToolbarAndOutlineOutsideScrollArea() async throws {
        let note = "# April\n\n## Saturday\n\n" + String(repeating: "Another paragraph\n\n", count: 40)
        try await withDocument(note) { web, text, page in
            let screen = try XCTUnwrap(NSScreen.screens.first)
            let window = try XCTUnwrap(web.window)
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            try await Task.sleep(nanoseconds: 120_000_000)
            @MainActor func wheel(_ phase: CGScrollPhase, _ pixels: Int32) throws {
                let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                              wheelCount: 1, wheel1: pixels, wheel2: 0, wheel3: 0))
                cg.location = CGPoint(x: web.bounds.midX, y: screen.frame.height - web.bounds.midY)
                cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
                web.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: cg)))
            }
            let isolated = try await js(web, """
                const pane = document.querySelector('main').parentElement;
                const controls = [...document.querySelectorAll('aside, #outline, nav, #choices')];
                const controlTops = controls.map(el => el.getBoundingClientRect().top);
                globalThis.stationary = () => scrollY === 0 && controls.every((el,i) => el.getBoundingClientRect().top === controlTops[i]);
                getComputedStyle(document.documentElement).overscrollBehaviorY === 'none' &&
                    getComputedStyle(pane).overscrollBehaviorY === 'contain' && controls.every(el => !pane.contains(el))
                """)
            XCTAssertEqual(isolated as? Bool, true)
            // AppKit may suppress elasticity in offscreen windows. Verify both
            // the scroll boundary and the actual movement of the text.
            for delta: Int32 in [100, -100] {
                try wheel(.mayBegin, 0)
                try wheel(.began, delta)
                try wheel(.changed, delta)
                try await Task.sleep(nanoseconds: 50_000_000)
                let fixed = try await js(web, "stationary()")
                XCTAssertEqual(fixed as? Bool, true)
                try wheel(.ended, 0)
            }
            for _ in 0..<50 {
                if try await js(web, "pane.scrollTop > 0") as? Bool == true { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            let moved = try await js(web, "stationary() && pane.scrollTop > 0 && document.querySelector('h1').getBoundingClientRect().top < 0")
            XCTAssertEqual(moved as? Bool, true)
            page.reveal?(0)
            let reset = try await js(web, "stationary() && pane.scrollTop === 0")
            XCTAssertEqual(reset as? Bool, true)
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeFormatMultipleParagraphsAndUndo() async throws {
        let note = "Intro\r\n\r\nFirst\r\n\r\nSecond\r\n\r\nThird\r\n\r\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "section:nth-child(4) p")
            let a = try await point(web, "section:nth-child(2) p", x: 0.001)
            let b = try await point(web, "section:nth-child(4) p", x: 0.99)
            try await drag(web, from: b, to: a)
            let value = try await js(web, "getSelection().toString().trim()")
            let selection = try XCTUnwrap(value as? String)
            let dimmed = try await js(web, "document.querySelectorAll('aside button:disabled:not([hidden])').length")
            XCTAssertEqual(dimmed as? Int, 0)
            guard dimmed as? Int == 0 else { return }
            try await click(web, "[data-format=bold]")
            XCTAssertEqual(text.string, "Intro\r\n\r\n**First**\r\n\r\n**Second**\r\n\r\n**Third**\r\n\r\nAfter")
            try await activeSelection(web, selection)
            try await click(web, "[data-format=italic]")
            XCTAssertEqual(text.string, "Intro\r\n\r\n***First***\r\n\r\n***Second***\r\n\r\n***Third***\r\n\r\nAfter")
            try await activeSelection(web, selection)
            try historyKey(web)
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            try await activeSelection(web, selection)
            try await choose(web, "format", "h2")
            XCTAssertEqual(text.string, "Intro\r\n\r\n## First\r\n\r\n## Second\r\n\r\n## Third\r\n\r\nAfter")
            try await choose(web, "list", "numbers")
            XCTAssertEqual(text.string, "Intro\r\n\r\n1. First\r\n2. Second\r\n3. Third\r\n\r\nAfter")
            try await click(web, "[data-format=strike]")
            XCTAssertEqual(text.string, "Intro\r\n\r\n1. ~~First~~\r\n2. ~~Second~~\r\n3. ~~Third~~\r\n\r\nAfter")
        }
    }

    func testNativeFormatMixedParagraphListAndQuote() async throws {
        let note = "**Keep** word\n\n- One\n- [x] Two\n\n> Quote\n\nFinish *here*"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "strong", x: 0.99)
            let b = try await point(web, "em", x: 0.001)
            try await drag(web, from: a, to: b)
            try await click(web, "[data-format=strike]")
            XCTAssertEqual(text.string, "**Keep** ~~word~~\n\n- ~~One~~\n- [x] ~~Two~~\n\n> ~~Quote~~\n\n~~Finish~~ *here*")
            try await click(web, "[data-format=strike]")
            XCTAssertEqual(text.string, note)
            try await choose(web, "styling", "mark")
            XCTAssertEqual(text.string, "**Keep** ==word==\n\n- ==One==\n- [x] ==Two==\n\n> ==Quote==\n\n==Finish== *here*")
        }
    }

    func testNativeMultiParagraphLinksAndKeyboardFormatting() async throws {
        let note = "First\n\nSecond"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "p", x: 0.001)
            let b = try await point(web, "section:last-child p", x: 0.99)
            try await drag(web, from: a, to: b)
            let selected = try await js(web, "getSelection().toString().trim()")
            let selection = try XCTUnwrap(selected as? String)
            try await click(web, "[data-format=link]")
            try await press(web, "x")
            try await press(web, "Escape")
            try await activeSelection(web, selection)
            XCTAssertEqual(text.string, note)
            try await click(web, "[data-format=link]")
            _ = try await js(web, "document.querySelector('#choices input').value = 'https://example.org'")
            try await press(web, "Enter")
            XCTAssertEqual(text.string, "[First](https://example.org)\n\n[Second](https://example.org)")
            try historyKey(web)
            try await activeSelection(web, selection)
            let window = try XCTUnwrap(web.window)
            let bold = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
            XCTAssertTrue(web.performKeyEquivalent(with: bold))
            try await activeSelection(web, selection)
            XCTAssertEqual(text.string, "**First**\n\n**Second**")
            try await press(web, "a")
            XCTAssertEqual(text.string, "a")
        }
    }

    func testNativeMultiParagraphFormatPreservesCodeAndTable() async throws {
        let code = "\n\n~~~swift\nlet x = 1\n~~~\n\n"
        let note = "Start" + code + "| A | B |\n| --- | --- |\n| x | y |\n\nAfter"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "p", x: 0.001)
            let b = try await point(web, "section:last-child p", x: 0.99)
            try await drag(web, from: a, to: b)
            try await click(web, "[data-format=bold]")
            XCTAssertEqual(text.string, "**Start**" + code + "| **A** | **B** |\n| --- | --- |\n| **x** | **y** |\n\n**After**")
            try await click(web, "[data-format=bold]")
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeMultiParagraphQuoteAndBody() async throws {
        let note = "A\n\nB\n\nC"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "p", x: 0.001)
            let b = try await point(web, "section:last-child p", x: 0.99)
            try await drag(web, from: a, to: b)
            try await choose(web, "styling", "quote")
            XCTAssertEqual(text.string, "> A\n\n> B\n\n> C")
            try await choose(web, "format", "body")
            XCTAssertEqual(text.string, note)
            try await choose(web, "styling", "plain")
            let fence = String(repeating: "\u{60}", count: 3)
            XCTAssertEqual(text.string, fence + "\n" + note + "\n" + fence)
            try historyKey(web)
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeNumberedSelectionLeavesMarkersOutOfText() async throws {
        let note = "1.  Bird\n2.  McHale\n3.  Parish\n\nAfter\n\n3. A\n1. B\n   1. Nested"
        try await withDocument(note, theme: .dark) { web, text, _ in
            let a = try await point(web, "ol > li:first-child > span", x: 0.001)
            let b = try await point(web, "ol > li:nth-child(3) > span", x: 0.99)
            try await drag(web, from: a, to: b)
            try await activeSelection(web, "Bird\nMcHale\nParish")
            let stable = try await js(web, """
                const markers = [...document.querySelectorAll('ol > li')].map(li => getComputedStyle(li, '::before'));
                markers.length === 6 && markers.every(style => style.color === markers[0].color &&
                    style.pointerEvents === 'none' && style.content.includes('list-item')) &&
                    document.querySelectorAll('ol')[1].start === 3
                """)
            XCTAssertEqual(stable as? Bool, true)
            try await click(web, "[data-format=bold]")
            XCTAssertEqual(text.string, "1.  **Bird**\n2.  **McHale**\n3.  **Parish**\n\nAfter\n\n3. A\n1. B\n   1. Nested")
            try historyKey(web)
            try await activeSelection(web, "Bird\nMcHale\nParish")
            XCTAssertEqual(text.string, note)
        }
    }

    private func selectedCode(_ web: WKWebView) async throws -> String? {
        try await js(web, """
            (() => {
                const f = document.activeElement;
                if (!f.matches('pre textarea')) return f.tagName + ': ' + getSelection().toString();
                return f.value.slice(f.selectionStart, f.selectionEnd);
            })()
            """) as? String
    }

    func testNativeCodeSelectionSurvivesDragAndHover() async throws {
        let note = "Intro\n\n~~~bash\nadf\n~~~\n\n- [x] Download"
        for (initial, reverse, margin) in [(nil, false, false), ("p", true, false), ("pre code", false, false),
                                         ("pre code", true, true), ("pre code", false, true)] {
            try await withDocument(note) { web, text, _ in
                if let initial { try await click(web, initial) }
                let a = try await point(web, "pre code", x: margin ? 0.005 : 0.027)
                let b = try await point(web, "pre code", x: 0.43)
                try await drag(web, from: reverse ? b : a, to: reverse ? a : b)
                try await hover(web, "pre header button")
                try await Task.sleep(nanoseconds: 100_000_000)
                let selected = try await selectedCode(web)
                let label = "initial \(initial ?? "none"), reverse \(reverse), margin \(margin)"
                XCTAssertEqual(selected, "adf", label)
                try await press(web, "x")
                XCTAssertEqual(text.string, note.replacingOccurrences(of: "adf", with: "x"), label)
            }
        }
    }

    func testNativeRemoveCodeByDeletingFullSelection() async throws {
        let note = "Intro\r\n\r\n~~~bash\r\nadf\r\n~~~\r\n\r\n- [x] Download"
        try await withDocument(note) { web, text, _ in
            try await click(web, "pre code", x: 0.99)
            try await press(web, "Left", [.command, .shift])
            let selected = try await selectedCode(web)
            XCTAssertEqual(selected, "adf")
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, "Intro\r\n\r\n- [x] Download")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            let restored = try await selectedCode(web)
            XCTAssertEqual(restored, "adf")
        }
    }

    func testNativeEmptyCodeBackspaceAndKeepTyping() async throws {
        let note = "Before\n\n~~~bash\n~~~\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "pre code")
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, "Before\n\nAfter")
            try await press(web, "a")
            XCTAssertEqual(text.string, "Before\n\na\n\nAfter")
        }
    }

    func testNativeCodeSelectionOutsideLeftEdgeAndPartialDeletion() async throws {
        let note = "Intro\n\n~~~bash\necho 'hello'\n~~~\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "pre code")
            let origin = try await point(web, "pre textarea", x: 0.001)
            let start = NSPoint(x: origin.x + 48, y: origin.y)
            let end = NSPoint(x: origin.x - 16, y: origin.y)
            try await drag(web, from: start, to: end)
            let selected = try await selectedCode(web)
            XCTAssertEqual(selected, "echo")
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "echo", with: ""))
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            let restored = try await selectedCode(web)
            XCTAssertEqual(restored, "echo")
        }
    }

    func testNativeDeleteCodeFromHeaderAndUndo() async throws {
        let samples = [
            ("~~~bash\nadf\n~~~", ""),
            ("~~~bash\nadf\n~~~\n\nAfter", "After"),
            ("Before\n\n~~~bash\nadf\n~~~", "Before"),
            ("Before\r\n\r\n~~~bash\r\nadf\r\n~~~\r\n", "Before\r\n"),
            ("Before\n\n    adf\n    second\n\nAfter", "Before\n\nAfter"),
            ("- A\n\n      adf\n\n- B", "- A\n\n- B"),
            ("> Before\n>\n> ~~~bash\n> adf\n> ~~~\n>\n> After", "> Before\n>\n> After")
        ]
        for (note, expected) in samples {
            try await withDocument(note) { web, text, _ in
                try await click(web, "pre header [data-action=deleteCode]")
                XCTAssertEqual(text.string, expected, note)
                let gone = try await js(web, "document.querySelector('pre') === null")
                XCTAssertEqual(gone as? Bool, true, note)
                try historyKey(web)
                XCTAssertEqual(text.string, note)
                try await active(web, note.contains("second") ? "adf\nsecond" : "adf")
                try historyKey(web, redo: true)
                XCTAssertEqual(text.string, expected)
            }
        }
    }

    func testNativeDeleteCodeAfterTypingAndUndo() async throws {
        let note = "Intro\n\n~~~bash\nadf\n~~~\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "pre code", x: 0.99)
            try await press(web, "a")
            try await press(web, "b")
            try await press(web, "Left", .shift)
            try await click(web, "pre [data-action=deleteCode]")
            XCTAssertEqual(text.string, "Intro\n\nAfter")
            try historyKey(web)
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "adf", with: "adfab"))
            let selected = try await selectedCode(web)
            XCTAssertEqual(selected, "b")
        }
    }

    func testNativeCodeDoubleClickAndReplaceWord() async throws {
        let note = "Intro\n\n~~~bash\necho 'hello'\n~~~\n\nAfter"
        for editing in [false, true] {
            try await withDocument(note) { web, text, _ in
                if editing { try await click(web, "pre code", x: 0.99) }
                let location = try await point(web, "pre code", x: 0.052)
                web.window?.makeFirstResponder(web)
                for count in 1...2 {
                    try await expectEvent(web, "click")
                    try mouse(web, .leftMouseDown, at: location, count: count)
                    try mouse(web, .leftMouseUp, at: location, count: count)
                    try await settle(web, "code double click")
                }
                let selected = try await selectedCode(web)
                XCTAssertEqual(selected, "echo")
                try await press(web, "x")
                XCTAssertEqual(text.string, note.replacingOccurrences(of: "echo", with: "x"))
            }
        }
    }

    func testNativeRemoveCodeSelectAllAndForwardDelete() async throws {
        let note = "Intro\n\n~~~bash\nabc\ndef\n~~~\n\nAfter"
        try await withDocument(note) { web, text, _ in
            try await click(web, "pre code", x: 0.99)
            web.selectAll(nil)
            let selected = try await selectedCode(web)
            XCTAssertEqual(selected, "abc\ndef")
            try await press(web, "Delete")
            XCTAssertEqual(text.string, "Intro\n\nAfter")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            let restored = try await selectedCode(web)
            XCTAssertEqual(restored, "abc\ndef")
            try await press(web, "x")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "abc\ndef", with: "x"))
        }
    }

    func testNativeFirstDragEndsOutsideBlockAndReplacesText() async throws {
        let note = "Intro\n\n**Agenda**\n\n~~~bash\necho 'hi'\npwd\n~~~\n\n- [ ] Bring map"
        for (selector, label) in [("pre code", "echo 'hi'"), ("section:nth-child(2) p", "Agenda"),
                                  ("li span", "Bring map")] {
            try await withDocument(note) { web, text, _ in
                let origin = try await point(web, selector, x: 0.001, y: 0.38)
                let start = NSPoint(x: origin.x + 168, y: origin.y)
                let end = NSPoint(x: origin.x - 19, y: origin.y)
                try await drag(web, from: start, to: end)
                try await activeSelection(web, label)
                try await press(web, "x")
                XCTAssertEqual(text.string, note.replacingOccurrences(of: label, with: "x"), selector)
                try historyKey(web)
                XCTAssertEqual(text.string, note)
                try await activeSelection(web, label)
            }
        }
    }

    func testNativeCodeIndentThenTypeAndUndo() async throws {
        let note = "~~~bash\r\none\r\ntwo\r\n~~~\r\n\r\nEnd"
        try await withDocument(note) { web, text, _ in
            try await click(web, "pre code", x: 0.99)
            try await press(web, "Down", .command)
            try await press(web, "Enter")
            try await press(web, "Tab")
            try await press(web, "a")
            XCTAssertEqual(text.string, "~~~bash\r\none\r\ntwo\r\n    a\r\n~~~\r\n\r\nEnd")
            web.selectAll(nil)
            try await press(web, "Tab")
            try await active(web, "    one\n    two\n        a")
            try await press(web, "Tab", .shift)
            try await active(web, "one\ntwo\n    a")
            try historyKey(web)
            try await active(web, "    one\n    two\n        a")
            try historyKey(web)
            try await active(web, "one\ntwo\n    a")
        }
    }

    func testStabilityBorderlessTableUndoRestoresSelection() async throws {
        let source = "Day | Stop\n--- | ---\nFri | Station"
        try await withDocument(source) { web, text, _ in
            let a = try await point(web, "th", x: 0.03)
            let b = try await point(web, "td:last-child", x: 0.97)
            try await drag(web, from: a, to: b)
            let before = try await js(web, "getSelection().toString()") as? String
            XCTAssertTrue(before?.contains("Day") == true)
            try await press(web, "x")
            XCTAssertNotEqual(text.string, source)
            try historyKey(web)
            let restored = try await js(web, "getSelection().toString()") as? String
            XCTAssertEqual(text.string, source)
            XCTAssertEqual(restored, before)
        }
    }

    func testNativeReplaceCellsAndKeepTableStructure() async throws {
        let table = "| Day | Stop |\r\n| --- | :---: |\r\n| Fri | Station |\r\n| Sat | Park |"
        try await withDocument(table) { web, text, _ in
            let a = try await point(web, "tbody tr:first-child td", x: 0.03)
            let b = try await point(web, "tbody tr:last-child td:last-child", x: 0.97)
            try await drag(web, from: a, to: b)
            try await press(web, "a")
            XCTAssertEqual(text.string, "| Day | Stop |\r\n| --- | :---: |\r\n| a |  |\r\n|  |  |")
            try await active(web, "a")
            try historyKey(web)
            XCTAssertEqual(text.string, table)
            try await drag(web, from: b, to: a)
            try await press(web, "Backspace")
            try await press(web, "x")
            XCTAssertEqual(text.string, "| Day | Stop |\r\n| --- | :---: |\r\n| x |  |\r\n|  |  |")
        }
    }

    func testNativeJoinAfterSplittingInsideWord() async throws {
        for (prefix, selector) in [("", "p"), ("- [x] ", "li span"), ("1. ", "li span")] {
            let note = prefix + "**Market** today\r\n\r\nEnd"
            try await withDocument(note) { web, text, _ in
                try await click(web, selector, x: 0.001)
                for _ in 0..<3 { try await press(web, "Right") }
                try await press(web, "Enter")
                try await active(web, "ket today")
                let split = text.string
                try await press(web, "Backspace")
                XCTAssertEqual(text.string, note)
                try await active(web, "Market today")
                try historyKey(web)
                XCTAssertEqual(text.string, split)
                try await active(web, "ket today")
                try await press(web, "Left")
                try await press(web, "Delete")
                XCTAssertEqual(text.string, note)
                try await press(web, "x")
                XCTAssertEqual(text.string, prefix + "**Marxket** today\r\n\r\nEnd")
            }
        }
    }

    func testNativeJoinTypedDraftAndUndo() async throws {
        for (note, selector) in [("First", "p"), ("- [ ] First", "li span")] {
            try await withDocument(note + "\n\nAfter") { web, text, _ in
                try await click(web, selector, x: 0.99)
                for key in ["Enter", "a", "b", "Left", "Left", "Backspace"] { try await press(web, key) }
                XCTAssertEqual(text.string, note + "ab\n\nAfter")
                try await press(web, "x")
                XCTAssertEqual(text.string, note + "xab\n\nAfter")
                try historyKey(web)
                try historyKey(web)
                try await active(web, "ab")
            }
        }
    }

    func testNativeClearCellsAfterEditingEarlierBlock() async throws {
        let table = "| A | B |\n| --- | --- |\n| Fri | Station |\n| Sat | Park |"
        try await withDocument("Intro\n\n" + table + "\n\nAfter") { web, text, _ in
            try await click(web, "p", x: 0.99)
            for _ in 0..<8 { try await press(web, "a") }
            let a = try await point(web, "td", x: 0.02)
            let b = try await point(web, "tbody tr:last-child td:last-child", x: 0.98)
            try await drag(web, from: a, to: b)
            try await press(web, "Backspace")
            try await press(web, "x")
            try await press(web, "Tab")
            try await press(web, "b")
            XCTAssertEqual(text.string, "Introaaaaaaaa\n\n| A | B |\n| --- | --- |\n| x | b |\n|  |  |\n\nAfter")
        }
    }

    func testNativeDeleteTableAndKeepTyping() async throws {
        let table = "| From | To |\n| --- | --- |\n| A | B |"
        for (prefix, suffix) in [("", ""), ("Intro\n\n", "\n\nAfter"), ("Intro\n\n", "")] {
            let note = prefix + table + suffix
            try await withDocument(note) { web, text, _ in
                try await click(web, "td:last-child")
                try await choose(web, "table", "deleteTable")
                try await active(web, "")
                try await press(web, "x")
                XCTAssertEqual(text.string, prefix + "x" + suffix)
                try historyKey(web)
                try historyKey(web)
                XCTAssertEqual(text.string, note)
                try await active(web, "B")
            }
        }
    }

    func testNativeTypeFenceInsideCodeAndKeepFollowingBlocks() async throws {
        for (prefix, marker) in [("", "~~~"), ("", "\u{60}\u{60}\u{60}"), ("> ", "~~~")] {
            let note = "\(prefix)\(marker)bash\r\n\(prefix)echo\r\n\(prefix)\(marker)\r\n\r\n- [ ] After"
            try await withDocument(note) { web, text, _ in
                try await click(web, "pre code", x: 0.99)
                try await press(web, "Down", .command)
                try await press(web, "Enter")
                _ = try await js(web, "document.execCommand('insertText', false, '\(marker)')")
                let longer = marker + marker.prefix(1)
                let expected = "\(prefix)\(longer)bash\r\n\(prefix)echo\r\n\(prefix)\(marker)\r\n\(prefix)\(longer)\r\n\r\n- [ ] After"
                XCTAssertEqual(text.string, expected)
                try historyKey(web)
                XCTAssertEqual(text.string, note.replacingOccurrences(of: "echo", with: "echo\r\n" + prefix))
                try historyKey(web, redo: true)
                XCTAssertEqual(text.string, expected)
                try await click(web, "pre code", x: 0.99)
                try await press(web, "Down", .command)
                try await press(web, "Enter")
                try await press(web, "a")
                try await press(web, "Escape")
                let visible = try await js(web, "document.querySelectorAll('li input').length")
                XCTAssertEqual(visible as? Int, 1)
                XCTAssertEqual(text.string, expected.replacingOccurrences(of: "\(marker)\r\n\(prefix)\(longer)",
                    with: "\(marker)\r\n\(prefix)a\r\n\(prefix)\(longer)"))
            }
        }
    }

    // Keep a single document and undo stack through a writing session.
    // In particular, edit an earlier block immediately before a table drag.
    func testNativeReviseTripNotesInOneSession() async throws {
        let start = "# Trip notes\n\nMeet **Alex**\n\n- [x] Get tickets\n- [ ] Bring map"
        let code = "~~~bash\necho 'hi'\npwd\n~~~"
        let table = "| Day | Stop |\n| --- | --- |\n| Fri | Station |\n| Sat | Park |"
        let note = [start, code, table, "End"].joined(separator: "\n\n")
        try await withDocument(note, theme: .dark) { web, text, page in
            try await click(web, "li:last-child span", x: 0.99)
            for key in ["Enter", "a", "b", "Left", "Enter", "Backspace", "Right", "Enter", "Backspace"] {
                try await press(web, key)
            }
            try await active(web, "ab")
            try await click(web, "li:nth-child(2) input")
            let tasks = start.replacingOccurrences(of: "[ ] Bring", with: "[x] Bring") + "\n- [ ] ab"
            let before = [tasks, code, table, "End"].joined(separator: "\n\n")
            XCTAssertEqual(text.string, before)
            let edge = try await point(web, "pre code", x: 0, y: 0.35)
            try await drag(web, from: NSPoint(x: edge.x + 150, y: edge.y), to: NSPoint(x: edge.x - 12, y: edge.y))
            try await hover(web, "pre header button")
            try await press(web, "a")
            try await click(web, "pre [data-action=deleteCode]")
            XCTAssertEqual(text.string, [tasks, table, "End"].joined(separator: "\n\n"))
            try historyKey(web)
            try await active(web, "a\npwd")
            web.window?.setContentSize(NSSize(width: 380, height: 610))
            web.window?.layoutIfNeeded()
            try await click(web, "li:last-child span", x: 0.99)
            for _ in 0..<6 { try await press(web, "x") }
            let a = try await point(web, "td", x: 0.02)
            let b = try await point(web, "tbody tr:last-child td:last-child", x: 0.98)
            try await drag(web, from: b, to: a)
            for key in ["Backspace", "a", "Tab", "b", "Tab", "b", "Tab", "a"] { try await press(web, key) }
            let edited = [tasks + "xxxxxx", "~~~bash\na\npwd\n~~~",
                          "| Day | Stop |\n| --- | --- |\n| a | b |\n| b | a |", "End"].joined(separator: "\n\n")
            XCTAssertEqual(text.string, edited)
            try await choose(web, "table", "deleteTable")
            try await press(web, "a")
            try historyKey(web)
            try historyKey(web)
            try await active(web, "a")
            XCTAssertEqual(text.string, edited)
            XCTAssertEqual(page.mode, .document)
        }
    }

    func testNativeUndoRevealsCaretInLongCodeBlock() async throws {
        let line = String(repeating: "abc\t", count: 45) + "End"
        let code = String(repeating: "let value = 0\n", count: 44) + line
        let note = "Intro\n\n~~~swift\n" + code + "\n~~~\n\nAfter"
        try await withDocument(note, size: NSSize(width: 420, height: 345)) { web, text, _ in
            try await click(web, "pre code", x: 0.02, y: 0.075)
            try await press(web, "Down", .command)
            try await press(web, "x")
            try historyKey(web)
            try await active(web, code)
            XCTAssertEqual(text.string, note)
            let result = try await js(web, """
                (() => {
                    const f = document.activeElement;
                    const rect = f.getBoundingClientRect();
                    const bottom = rect.bottom - parseFloat(getComputedStyle(f).paddingBottom);
                    return [f.selectionStart === f.value.length, f.scrollLeft > 0,
                            f.scrollLeft + f.clientWidth >= f.scrollWidth - 24, bottom > 60 && bottom <= innerHeight+1];
                })()
                """)
            XCTAssertEqual(result as? [Bool], [true, true, true, true])
            try await press(web, "a")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "End", with: "Enda"))
        }
    }

    func testNativeClearBorderlessTableCellsKeepsNeighboursInPlace() async throws {
        for row in ["Red | Blue", "Red|Blue"] {
            let note = "First | Last\r\n:--- | ---:\r\n" + row + "\r\nPink | Grey"
            try await withDocument(note) { web, text, _ in
                try await click(web, "td", x: 0.02)
                try await press(web, "Right", [.command, .shift])
                try await press(web, "Backspace")
                try await press(web, "Tab")
                try await active(web, "Blue")
                try await press(web, "Escape")
                let values = try await js(web, "[...document.querySelectorAll('td')].map(e => e.textContent)")
                XCTAssertEqual(values as? [String], ["", "Blue", "Pink", "Grey"])
                try historyKey(web)
                XCTAssertEqual(text.string, note)
            }
        }
    }

    func testNativeEditShortTableRowAndTabIntoMissingCell() async throws {
        let header = "A | B | C\n--- | --- | ---\n"
        for row in ["| Red |", "Red", "Red | |"] {
            let note = header + row + "\nOne | Two | Three"
            try await withDocument(note) { web, text, _ in
                try await click(web, "td", x: 0.99)
                try await active(web, "Red")
                try await press(web, "Tab")
                try await active(web, "")
                try await press(web, "Tab")
                try await active(web, "")
                XCTAssertEqual(text.string, note)
                try await press(web, "x")
                try await press(web, "Escape")
                let values = try await js(web, "[...document.querySelectorAll('td')].map(e => e.textContent)")
                XCTAssertEqual(values as? [String], ["Red", "", "x", "One", "Two", "Three"])
                XCTAssertTrue(text.string.hasPrefix(header) && text.string.hasSuffix("\nOne | Two | Three"))
                try historyKey(web)
                XCTAssertEqual(text.string, note)
            }
        }
    }

    func testNativeClearSelectionAcrossBorderlessRowsAndUndo() async throws {
        let table = "A | B | C\r\n:--- | --- | ---:\r\nRed | Blue | Green\r\nOne | Two | Three\r\nInk | Ice | Sea"
        try await withDocument(table) { web, text, _ in
            let a = try await point(web, "tbody tr:first-child td", x: 0.02)
            let b = try await point(web, "tbody tr:last-child td:nth-child(2)", x: 0.98)
            try await drag(web, from: a, to: b)
            try await press(web, "Backspace")
            try await active(web, "")
            try await press(web, "x")
            try await press(web, "Escape")
            let values = try await js(web, "[...document.querySelectorAll('td')].map(e => e.textContent)")
            XCTAssertEqual(values as? [String], ["x", "", "", "", "", "", "", "", "Sea"])
            try historyKey(web)
            try historyKey(web)
            XCTAssertEqual(text.string, table)
        }
    }

    // Use an isolated DataTransfer so this exercises the actual paste
    // handler without ever reading or writing the user's clipboard.
    private func pasteText(_ value: String, into web: WKWebView) async throws {
        let literal = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        let handled = try await js(web, """
            (() => {
                const clipboardData = new DataTransfer();
                clipboardData.setData('text/plain', \(literal));
                return !document.activeElement.dispatchEvent(new ClipboardEvent('paste',
                    {clipboardData, cancelable:true, bubbles:true}));
            })()
            """)
        XCTAssertEqual(handled as? Bool, true)
    }

    func testNativePasteTableCellPreservesOtherRowsAndEscapedPipes() async throws {
        let note = "| First | Next |\r\n| --- | :---: |\r\n| Plain | A \\| B |\r\n| Done | Yes |"
        try await withDocument(note) { web, text, _ in
            try await click(web, "td", x: 0.01)
            try await press(web, "Tab")
            try await activeSelection(web, "A | B")
            try await pasteText("**One** | 🧑🏽‍💻\r\nNext", into: web)
            try await active(web, "One | 🧑🏽‍💻 Next")
            try await press(web, "Tab")
            try await activeSelection(web, "Done")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "A \\| B", with: "**One** \\| 🧑🏽‍💻 Next"))
            try historyKey(web)
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeKeepInlineSpellingWhenTypingAndDeleting() async throws {
        let start = "Read [this][ref], <https://example.com> and \\*stars\\* &amp; <kbd>Tab</kbd>"
        let end = "\r\n\r\n[ref]: https://example.com \"More\""
        try await withDocument(start + end) { web, text, _ in
            try await click(web, "p", x: 0.99)
            try await active(web, "Read this, https://example.com and *stars* & Tab")
            let tags = try await js(web, "document.activeElement.querySelectorAll('a,kbd').length")
            XCTAssertEqual(tags as? Int, 3)
            try await press(web, "Left", .command)
            try await press(web, "a")
            XCTAssertEqual(text.string, "a" + start + end)
            try historyKey(web)
            try await press(web, "Right", .command)
            for _ in 0..<4 { try await press(web, "Left") }
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, start.replacingOccurrences(of: "&amp;", with: "") + end)
            try historyKey(web)
            XCTAssertEqual(text.string, start + end)
        }
    }

    func testNativeDeleteInlineImageAsOneObjectAndUndo() async throws {
        let note = "Before ![Dot](dot.png \"Example\") after"
        try await withDocument(note) { web, text, _ in
            try await click(web, "p", x: 0.99)
            let image = try await js(web, "document.activeElement.querySelector('img')?.alt")
            XCTAssertEqual(image as? String, "Dot")
            try await press(web, "x")
            XCTAssertEqual(text.string, note + "x")
            try historyKey(web)
            try await press(web, "Left", .command)
            for _ in 0..<7 { try await press(web, "Right") }
            try await press(web, "Delete")
            XCTAssertEqual(text.string, "Before  after")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeMixedHardAndSoftBreaksKeepLayoutAndSpelling() async throws {
        for separator in ["  \r\n", "\\\r\n", "<br>"] {
            let note = "Before" + separator + "Next\r\nline"
            try await withDocument(note) { web, text, _ in
                let before = try await js(web, "document.querySelector('p').innerText")
                try await click(web, "p", x: 0.99, y: 0.75)
                let during = try await js(web, "document.activeElement.innerText")
                XCTAssertEqual(during as? String, before as? String)
                try await press(web, "x")
                XCTAssertEqual(text.string, note + "x")
                try await press(web, "Left", .command)
                try await press(web, "a")
                XCTAssertEqual(text.string, "Before" + separator + "aNext\r\nlinex")
            }
        }
    }

    func testNativePasteChecklistIntoDraftAndKeepEditing() async throws {
        let start = "- [x] Trip\r\n  - [ ] Train"
        let end = "\r\n- [ ] Next\r\n\r\nAfter"
        for (paste, inserted) in [
            ("- [x] Book\r\n- [ ] **Pack**\r\n", "  - [x] Book\r\n  - [ ] **Pack**"),
            ("Book\nPack", "  - [ ] Book\r\n  - [ ] Pack")
        ] {
            try await withDocument(start + end) { web, text, _ in
                try await click(web, "li li span", x: 0.99)
                try await press(web, "Enter")
                try await pasteText(paste, into: web)
                XCTAssertEqual(text.string, start + "\r\n" + inserted + end)
                try await active(web, "Pack")
                try await press(web, "Enter")
                try await press(web, "x")
                XCTAssertEqual(text.string, start + "\r\n" + inserted + "\r\n  - [ ] x" + end)
                try historyKey(web)
                try historyKey(web)
                XCTAssertEqual(text.string, start + end)
            }
        }
    }

    func testNativePasteOverMultipleNumberedItems() async throws {
        let note = "4. One\n5. Two\n6. Three\n\nAfter"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "li:first-child span", x: 0.001)
            let b = try await point(web, "li:nth-child(2) span", x: 0.999)
            try await drag(web, from: a, to: b)
            try await pasteText("Red\nBlue", into: web)
            XCTAssertEqual(text.string, "4. Red\n5. Blue\n6. Three\n\nAfter")
            try await active(web, "Blue")
            try await press(web, "a")
            XCTAssertEqual(text.string, "4. Red\n5. Bluea\n6. Three\n\nAfter")
            try historyKey(web)
            try historyKey(web)
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeShortRowKeepsColumnOnArrowsAndUndo() async throws {
        let note = "A | B | C\n--- | --- | ---\nRed\nOne | Two | Three"
        try await withDocument(note) { web, text, _ in
            try await click(web, "th:last-child")
            try await press(web, "Down")
            try await active(web, "")
            try await press(web, "x")
            try historyKey(web)
            try await active(web, "")
            XCTAssertEqual(text.string, note)
            try await press(web, "Down")
            try await active(web, "Three")
            try await press(web, "Up")
            try await press(web, "x")
            try await press(web, "Escape")
            let row = try await js(web, "[...document.querySelectorAll('tbody tr:first-child td')].map(e => e.textContent)")
            XCTAssertEqual(row as? [String], ["Red", "", "x"])
        }
    }

    func testNativeConvertSelectionFromNestedTasksToParentAndBack() async throws {
        let note = "- [ ] Parent\n  - [ ] One\n  - [ ] Two\n- [ ] Three\n- [ ] After"
        try await withDocument(note) { web, text, _ in
            let a = try await point(web, "li li:first-child > span", x: 0.001)
            let b = try await point(web, "section > ul > li:nth-child(2) > span", x: 0.999)
            try await drag(web, from: b, to: a)
            try await choose(web, "list", "numbers")
            XCTAssertEqual(text.string, "- [ ] Parent\n  1. One\n  2. Two\n1. Three\n- [ ] After")
            try await activeSelection(web, "One\nTwo\nThree")
            try await choose(web, "list", "tasks")
            XCTAssertEqual(text.string, note)
            try await activeSelection(web, "One\nTwo\nThree")
        }
    }

    func testNativeAdjacentAndNestedFormattingSurvivesReopening() async throws {
        for (note, visible, location, length, kind) in [
            ("**left**right", "leftright", 4, 5, "bold"),
            ("***both***", "both", 1, 1, "bold"),
            ("***both***", "both", 1, 1, "italic"),
            ("A **bold** move", "A bold move", 0, 11, "code"),
            ("**First** second *third*", "First second third", 0, 18, "code"),
            ("a __word__ here", "a word here", 2, 1, "bold"),
            ("é🙂 next", "é🙂 next", 1, 1, "bold"),
            ("**bold with *emphasis* inside**", "bold with emphasis inside", 0, 18, "strike"),
            ("A [link](https://example.com) here", "A link here", 0, 11, "code")
        ] {
            try await withDocument(note) { web, text, _ in
                try await click(web, "p", x: 0.001)
                for _ in 0..<location { try await press(web, "Right") }
                for _ in 0..<length { try await press(web, "Right", .shift) }
                if kind == "code" { try await choose(web, "styling", "code") }
                else { try await click(web, "[data-format=\(kind)]") }
                XCTAssertNotEqual(text.string, note)
                try await press(web, "Escape")
                let rendered = try await js(web, "document.querySelector('p').textContent")
                XCTAssertEqual(rendered as? String, visible, "\(note) became \(text.string)")
                if kind == "code" {
                    let content = try await js(web, "[...document.querySelectorAll('p code')].map(e => e.textContent).join('')")
                    XCTAssertEqual(content as? String, visible)
                    let intact = try await js(web, "!!document.querySelector('p strong, p a')")
                    XCTAssertEqual(intact as? Bool, true)
                }
                try await click(web, "p", x: 0.99)
                try await active(web, visible)
                try historyKey(web)
                XCTAssertEqual(text.string, note)
            }
        }
    }

    func testInlineFormatRangesRoundTripThroughDocumentRenderer() async throws {
        let examples = [
            "a **bold** move", "**test** *other*", "**bold with *emphasis* inside**", "**ab**cd", "**ab**_cd_",
            "a ~~word~~", "==mark==", "[label](#a)", "a \\*b\\*", "a <kbd>K</kbd> b", "é🙂🤖 **好**",
            "***both***", "[**linked**](#a)", "a \\_snake\\_ b", "a __word__ here", "a \u{60}code\u{60} b",
            "a \u{60}\u{60} c\u{60}d \u{60}\u{60} ok", "x **b** and *i* then **more**", "**First** second *third*", "1.2/3:4-5."
        ]
        let corpus = String(decoding: try JSONEncoder().encode(examples), as: UTF8.self)
        try await withDocument("Test") { web, _, _ in
            let failures = try await js(web, """
                (() => {
                    const failures = [];
                    const article = document.createElement('article');
                    for (const note of \(corpus)) {
                        const text = new MarkdownInline(note).text;
                        const boundaries = [...new Intl.Segmenter().segment(text)].map(g => g.index).concat(text.length);
                        for (const from of boundaries) for (const to of boundaries) {
                            if (to <= from || text.slice(from, to).trim() !== text.slice(from, to)) continue;
                            for (const kind of ['bold','italic','strike','mark','code']) {
                                const editor = new MarkdownInline(note);
                                editor.format(kind, from, to, !editor.covering(kind, from, to));
                                const md = editor.markdown();
                                article.innerHTML = markdownEngine.render(md);
                                if (new MarkdownInline(md).text !== text || article.textContent.trim() !== text) {
                                    failures.push([note,kind,from,to,md,article.textContent.trim()].join(' / '));
                                    if (failures.length >= 5) return failures;
                                }
                            }
                        }
                    }
                    return failures;
                })()
                """)
            XCTAssertEqual(failures as? [String], [])
        }
    }

    private func waitForMarkdown(in view: NSView, editable: Bool, ready: String) async throws -> WKWebView {
        func document(in parent: NSView) -> WKWebView? {
            if let web = parent as? WKWebView { return web }
            for child in parent.subviews where !child.isHidden {
                if let web = document(in: child) { return web }
            }
            return nil
        }
        for _ in 0..<150 {
            view.window?.layoutIfNeeded()
            if let web = document(in: view),
               (try? await js(web, """
                (\(ready)) && document.querySelector('main').matches('.editable') === \(editable)
                """)) as? Bool == true { return web }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        if let web = document(in: view) { await attachDocument(web) }
        throw InteractionError.missingDocument
    }

    // Exercise the file-backed editor, including mode and tab switches.
    // Always use a new temporary directory, even with an external fixture.
    func testNativeMarkdownFileRoundTrip() async throws {
        let env = ProcessInfo.processInfo.environment
        let rounds = max(1, Int(env["ITSYPAD_MARKDOWN_ROUNDS"] ?? "") ?? 1)
        let sample = try env["ITSYPAD_TEST_MARKDOWN_PATH"].map { try String(contentsOfFile: $0, encoding: .utf8) }
            ?? "## More\n\n> Keep \\*this\\* &amp; **that**.\n\n[Go back](#test)\n"
        for round in 0..<rounds {
            try await checkMarkdownFileRoundTrip(sample: sample, round: round)
        }
    }

    private func checkMarkdownFileRoundTrip(sample: String, round: Int) async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Scratch.md")
        let session = folder.appendingPathComponent("session.json")
        let store = TabStore(sessionURL: session)
        let newline = round.isMultiple(of: 2) ? "\r\n" : "\n"
        var tasks = "- [ ] Ticket\n- [x] Passport"
        var cells = [["Bird", "🍏", "Work"], ["One", "**Build**", "Road"]]
        var code = "let a = 1"
        func expected() -> String {
            func line(_ cells: [String]) -> String {
                let body = cells.joined(separator: " | ")
                return round.isMultiple(of: 3) ? body : "| " + body + " |"
            }
            let table = ([line(["Trip", "Owner", "Result"]), line([":---", "---:", ":---:"])] + cells.map(line))
                .joined(separator: "\n")
            let prefix = "# Test\n\n\(tasks)\n\n\(table)\n\n~~~swift\n\(code)\n~~~\n\n"
            return prefix.replacingOccurrences(of: "\n", with: newline) + sample
        }
        try Data(expected().utf8).write(to: file)
        let tab = try store.openFile(url: file)
        store.tabs.removeAll { $0.id != tab.id }
        store.tabs[0].markdownMode = .document
        let editor = EditorCoordinator(tabStore: store)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 610),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: BonsplitRootView(coordinator: editor))
        window.contentView = view
        defer { window.contentView = nil }
        let source = try XCTUnwrap(editor.activeTextView())
        let ready = "document.querySelector('table')?.rows.length === 3"
        var web = try await waitForMarkdown(in: view, editable: true, ready: ready)
        try await click(web, "li input")
        tasks = "- [x] Ticket\n- [x] Passport"
        try await click(web, "li:last-child span", x: 0.99)
        for key in ["Enter", "Backspace", "Enter", "x"] { try await press(web, key) }
        tasks += "\n- [ ] x"
        let widths = [375, 740, 1280, 435, 980, 530]
        for i in 0..<6 {
            let width = widths[(round + i) % widths.count]
            window.setContentSize(NSSize(width: width, height: i.isMultiple(of: 2) ? 445 : 646))
            window.layoutIfNeeded()
            let row = (round + i) % 2, col = (round * 2 + i) % 3
            let field = "table tbody tr:nth-child(\(row + 1)) td:nth-child(\(col + 1))"
            try await click(web, field, x: Double((round + i) % 9 + 1) / 10)
            try await press(web, "Right", .command)
            let key = ["a", "x", "b"][(round + i) % 3]
            let previous = expected()
            try await press(web, key)
            let value = cells[row][col]
            cells[row][col] = value.hasSuffix("**") ? String(value.dropLast(2)) + key + "**" : value + key
            XCTAssertTrue(source.string == expected(), "Round \(round), row \(row), column \(col)")
            if i.isMultiple(of: 2) {
                try historyKey(web)
                XCTAssertTrue(source.string == previous)
                try historyKey(web, redo: true)
            } else {
                try await choose(web, "table", i == 3 ? "columnBefore" : "rowBelow")
                XCTAssertFalse(source.string == expected())
                try historyKey(web)
            }
            XCTAssertTrue(source.string == expected())
            if i == 2 || i == 5 {
                try await click(web, "pre code")
                for key in ["Down", "Enter", "b"] { try await press(web, key, key == "Down" ? .command : []) }
                code += "\nb"
                guard store.selectedTab?.fileURL == file else { throw InteractionError.missingDocument }
                editor.saveFile()
                XCTAssertEqual(try Data(contentsOf: file), Data(expected().utf8))
                XCTAssertTrue(store.selectedTab?.content == expected())
                if i == 2 {
                    editor.setMarkdownMode(.split)
                    _ = try await waitForMarkdown(in: view, editable: false, ready: ready)
                    editor.setMarkdownMode(.document)
                } else {
                    editor.setMarkdownMode(.source)
                    editor.newTab()
                    editor.closeCurrentTab()
                    editor.setMarkdownMode(.document)
                }
                web = try await waitForMarkdown(in: view, editable: true, ready: ready)
            }
        }
        store.saveSession()
        let reopened = TabStore(sessionURL: session)
        XCTAssertTrue(reopened.selectedTab?.content == expected())
        XCTAssertEqual(reopened.selectedTab?.markdownMode, .document)
    }

    func testNativeScrolledPassageSurvivesModeSwitch() async throws {
        try await checkScrolledPassage(paragraph: "near the station", widths: [820, 820])
    }

    func testNativeWrappedPassageSurvivesResizeAndModeSwitch() async throws {
        try await checkScrolledPassage(
            paragraph: "near the station, near the station, near the station, near the station.",
            widths: [780, 403, 976, 560, 681, 1102])
    }

    private func checkScrolledPassage(paragraph: String, widths: [Int]) async throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = TabStore(sessionURL: url)
        let note = (1...80).map { "Paragraph \($0) \(paragraph)" }.joined(separator: "\n\n") +
            "\n\n- [ ] One\n- [ ] Two\n- [ ] Three\n- [ ] Four\n- [ ] Five\n\n~~~bash\necho hello\npwd\n~~~\n\n" +
            "> Two lines of a quotation.\n> Next line with **emphasis**.\n>\n> > Nested quotation.\n\nAfter the quote.\n\n---\n\nAnother paragraph."
        store.tabs[0].content = note
        store.tabs[0].language = "markdown"
        store.tabs[0].markdownMode = .document
        let editor = EditorCoordinator(tabStore: store)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 565),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: BonsplitRootView(coordinator: editor))
        window.contentView = view
        window.orderBack(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
            try? FileManager.default.removeItem(at: url)
        }
        let source = try XCTUnwrap(editor.activeTextView())
        let pane = try XCTUnwrap(editor.controller.focusedPaneId)
        let id = try XCTUnwrap(editor.controller.selectedTab(inPane: pane)?.id)
        let ready = "document.querySelectorAll('main p').length >= 80"
        let doc = try await waitForMarkdown(in: view, editable: true, ready: ready)
        let page = try XCTUnwrap(editor.markdownPage(for: id))
        try await Task.sleep(nanoseconds: 300_000_000)
        _ = try await js(doc, "document.querySelectorAll('main p')[49].scrollIntoView({block:'start'})")
        for _ in 0..<50 where page.anchor == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        let offset = (note as NSString).range(of: "Paragraph 50 ").location
        XCTAssertEqual(page.anchor, offset)
        for (index, width) in widths.enumerated() {
            let mode: MarkdownMode = index.isMultiple(of: 2) ? .split : .source
            if window.contentView?.bounds.width != CGFloat(width) {
                window.setContentSize(NSSize(width: width, height: 565))
                window.layoutIfNeeded()
                try await Task.sleep(nanoseconds: 150_000_000)
            }
            let current = try XCTUnwrap(editor.markdownPage(for: id))
            XCTAssertEqual(current.anchor, offset, "Document at \(width) pt")
            editor.setMarkdownMode(mode)
            if mode == .split { _ = try await waitForMarkdown(in: view, editable: false, ready: ready) }
            for _ in 0..<150 {
                if source.window != nil, source.pendingMarkdownAnchor == nil { break }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            XCTAssertNotNil(source.window)
            XCTAssertNil(source.pendingMarkdownAnchor)
            try await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertEqual(source.visibleSourceOffset, offset, "\(mode) at \(width) pt, anchor \(current.anchor)")
            editor.setMarkdownMode(.document)
            let restored = try await waitForMarkdown(in: view, editable: true, ready: ready)
            let visible = try await js(restored, """
                (() => {
                    const r = document.querySelectorAll('main p')[49].getBoundingClientRect();
                    return r.top >= 0 && r.bottom <= innerHeight;
                })()
                """)
            XCTAssertEqual(visible as? Bool, true, "Returning from \(mode)")
        }
        window.setContentSize(NSSize(width: 395, height: 370))
        window.layoutIfNeeded()
        let narrow = try await waitForMarkdown(in: view, editable: true, ready: ready)
        _ = try await js(narrow, """
            const pane = document.querySelector('#document-scroll');
            pane.scrollTop = pane.scrollHeight;
            """)
        try await Task.sleep(nanoseconds: 200_000_000)
        var firstTop: Double?
        for _ in 0..<3 {
            editor.setMarkdownMode(.split)
            _ = try await waitForMarkdown(in: view, editable: false, ready: ready)
            editor.setMarkdownMode(.document)
            let current = try await waitForMarkdown(in: view, editable: true, ready: ready)
            let quote = try await js(current, "document.querySelector('blockquote').getBoundingClientRect().top")
            let top = try XCTUnwrap(quote as? Double)
            XCTAssertLessThan(top, current.bounds.height / 2)
            if let firstTop { XCTAssertEqual(top, firstTop, accuracy: 1) }
            else { firstTop = top }
        }
        XCTAssertEqual(source.string, note)
    }

    func testNativeTabInTextKeepsFocus() async throws {
        for indent in ["    ", "\t"] {
            try await withDocument("# Title\n\nOne **two**", indent: indent) { web, text, _ in
                try await click(web, "p", x: 0.1)
                try await press(web, "Left", .command)
                try await press(web, "Right")
                try await press(web, "Tab")
                try await active(web, "O\(indent)ne two")
                try await press(web, "x")
                XCTAssertEqual(text.string, "# Title\n\nO\(indent)xne **two**")
                try historyKey(web)
                try await active(web, "O\(indent)ne two")
                try await press(web, "Tab", .shift)
                XCTAssertEqual(text.string, "# Title\n\nOne **two**")
                try await click(web, "h1")
                try await press(web, "Right", .command)
                try await press(web, "Tab")
                try await press(web, "a")
                XCTAssertEqual(text.string, "# Title\(indent)a\n\nOne **two**")
            }
        }
    }

    func testNativeTabMovesTaskAndChildren() async throws {
        let note = "- [x] One\r\n- [ ] **Two**\r\n  - Child\r\n- [x] Three\r\n\r\nEnd"
        let nested = "- [x] One\r\n  - [ ] **Two**\r\n    - Child\r\n- [x] Three\r\n\r\nEnd"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:nth-child(2) > span", x: 0.01)
            try await press(web, "Left", .command)
            try await press(web, "Right")
            try await press(web, "Tab")
            XCTAssertEqual(text.string, nested)
            try await active(web, "Two")
            let depth = try await js(web, "document.querySelectorAll('li li li').length")
            XCTAssertEqual(depth as? Int, 1)
            try await press(web, "Tab", .shift)
            XCTAssertEqual(text.string, note)
            try historyKey(web)
            try await active(web, "Two")
            XCTAssertEqual(text.string, nested)
            try await press(web, "a")
            XCTAssertEqual(text.string, nested.replacingOccurrences(of: "Two", with: "Tawo"))
        }
    }

    func testNativeTabMovesSelectedListRows() async throws {
        let note = "- Parent\n- **Two**\n- Three\n- End"
        let nested = "- Parent\n  - **Two**\n  - Three\n- End"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:last-child > span", x: 0.001)
            for _ in 0..<2 { try await press(web, "Up", .shift) }
            try await activeSelection(web, "Two\nThree")
            try await press(web, "Tab")
            XCTAssertEqual(text.string, nested)
            try await activeSelection(web, "Two\nThree")
            try await press(web, "Tab", .shift)
            XCTAssertEqual(text.string, note)
            try await activeSelection(web, "Two\nThree")
            try historyKey(web)
            XCTAssertEqual(text.string, nested)
            try await activeSelection(web, "Two\nThree")
        }
    }

    func testNativeTabAfterReturnCreatesNestedDraft() async throws {
        for (marker, child) in [("- ", "  - "), ("- [x] ", "  - [ ] "), ("1. ", "   1. ")] {
            let note = marker + "Parent\r\n\r\nEnd"
            try await withDocument(note) { web, text, _ in
                try await click(web, "li > span", x: 0.99)
                try await press(web, "Enter")
                try await press(web, "Tab")
                try await active(web, "")
                XCTAssertEqual(text.string, note)
                let nested = try await js(web, "!!document.activeElement.closest('li li')")
                XCTAssertEqual(nested as? Bool, true)
                try await press(web, "Tab", .shift)
                try await press(web, "Tab")
                try await press(web, "b")
                XCTAssertEqual(text.string, marker + "Parent\r\n" + child + "b\r\n\r\nEnd")
                try await press(web, "Tab", .shift)
                let sibling = marker == "1. " ? "2. " : marker.replacingOccurrences(of: "x", with: " ")
                XCTAssertEqual(text.string, marker + "Parent\r\n" + sibling + "b\r\n\r\nEnd")
                try await active(web, "b")
            }
        }
    }

    func testNativeTabMovesLooseTaskWithCodeAndContinuation() async throws {
        let note = "- [x] Trip\n\n- [ ] Pack\n\n  List\n\n  ~~~swift\n  x()\n  ~~~\n\n- [ ] Stay"
        let nested = "- [x] Trip\n\n  - [ ] Pack\n\n    List\n\n    ~~~swift\n    x()\n    ~~~\n\n- [ ] Stay"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:nth-child(2) > p:first-child", x: 0.95)
            try await press(web, "Tab")
            XCTAssertEqual(text.string, nested)
            try await active(web, "Pack")
            try await click(web, "li li pre code", x: 0.99)
            try await press(web, "Tab")
            try await active(web, "x()    ")
            XCTAssertEqual(text.string, nested.replacingOccurrences(of: "x()", with: "x()    "))
            try historyKey(web)
            try await click(web, "li li > p:nth-child(2)", x: 0.95)
            try await press(web, "Tab", .shift)
            try await active(web, "List")
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeTabRespectsFirstRowAndCancelsDraft() async throws {
        let note = "- [x] Parent\n  - [ ] Child\n- [ ] End"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li > span", x: 0.99)
            try await press(web, "Tab")
            try await press(web, "Tab", .shift)
            try await active(web, "Parent")
            XCTAssertEqual(text.string, note)
            try await press(web, "Enter")
            try await press(web, "Tab")
            try await press(web, "Backspace")
            try await active(web, "Child")
            XCTAssertEqual(text.string, note)
            try await click(web, "li > span", x: 0.99)
            try await press(web, "Enter")
            try await press(web, "Tab")
            try await press(web, "x")
            try await press(web, "Enter")
            try await press(web, "Tab")
            try await press(web, "a")
            XCTAssertEqual(text.string, "- [x] Parent\n  - [ ] Child\n  - [ ] x\n    - [ ] a\n- [ ] End")
        }
    }

    func testNativeTabAfterTypingAndDrag() async throws {
        let note = "9. First\n10. Second\n11. Third\n12. Fourth"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li:nth-child(2) > span", x: 0.99)
            try await press(web, "b")
            let a = try await point(web, ".inline-editor", x: 0.001)
            let b = try await point(web, "li:nth-child(3) > span", x: 0.9)
            try await drag(web, from: a, to: b)
            try await activeSelection(web, "Secondb\nThird")
            try await press(web, "Tab")
            XCTAssertEqual(text.string, "9. First\n   1. Secondb\n   2. Third\n12. Fourth")
            try await activeSelection(web, "Secondb\nThird")
            try await press(web, "Tab", .shift)
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "Second", with: "Secondb"))
            try await activeSelection(web, "Secondb\nThird")
        }
    }

    func testNativeTabPersistsBetweenWordsAndKeepsFormatting() async throws {
        for indent in ["  ", "\t"] {
            try await withDocument("> **One**Two\n\nEnd", indent: indent, tabWidth: 2) { web, text, _ in
                try await click(web, "blockquote p")
                try await press(web, "Right", .command)
                for _ in 0..<3 { try await press(web, "Left") }
                try await press(web, "Tab")
                try await active(web, "One\(indent)Two")
                try await press(web, "Escape")
                let visible = try await js(web, "document.querySelector('blockquote p').innerText")
                XCTAssertEqual(visible as? String, "One\(indent)Two")
                XCTAssertEqual(text.string, "> **One**\(indent)Two\n\nEnd")
                try await click(web, "blockquote p")
                try await press(web, "Right", .command)
                for _ in 0..<3 { try await press(web, "Left") }
                try await press(web, "Tab", .shift)
                XCTAssertEqual(text.string, "> **One**Two\n\nEnd")
            }
        }
    }

    func testNativeTabNeverDeletesWordSeparatorOrSplitsEmoji() async throws {
        let note = "Intro 🐈\n\nText"
        try await withDocument(note) { web, text, _ in
            try await click(web, "p", x: 0.99)
            try await press(web, "Left")
            try await press(web, "Tab", .shift)
            XCTAssertEqual(text.string, note)
            try await press(web, "Tab")
            try await press(web, "a")
            XCTAssertEqual(text.string, "Intro     a🐈\n\nText")
        }
    }

    func testNativeShiftDownAcrossParagraphsAndBack() async throws {
        let note = "First\n\nSecond\n\nThird\n\nFourth"
        try await withDocument(note) { web, text, _ in
            try await click(web, "p", x: 0.001)
            for (key, focus) in [("Down", 1), ("Down", 2), ("Down", 3), ("Up", 2), ("Up", 1), ("Up", 0)] {
                try await press(web, key, .shift)
                let endpoints = try await js(web, """
                    [getSelection().anchorNode, getSelection().focusNode].map(n =>
                        [...document.querySelectorAll('p')].findIndex(p => p.contains(n)))
                    """)
                XCTAssertEqual(endpoints as? [Int], [0, focus], key)
            }
            try await press(web, "x")
            XCTAssertEqual(text.string, "x" + note)
            try await active(web, "xFirst")
        }
    }

    func testNativeShiftUpAndDownEditFormattedParagraphs() async throws {
        let note = "Intro\r\n\r\n**First**\r\n\r\nSecond\r\n\r\nThird\r\n\r\nAfter"
        for backwards in [false, true] {
            try await withDocument(note) { web, text, _ in
                try await click(web, backwards ? "section:nth-child(4) p" : "section:nth-child(2) p", x: 0.001)
                for _ in 0..<2 { try await press(web, backwards ? "Up" : "Down", .shift) }
                let selected = try await js(web, "getSelection().toString().trim()") as? String
                XCTAssertEqual(selected?.split(separator: "\n"), ["First", "Second"])
                let disabled = try await js(web, "document.querySelector('[data-format=bold]').disabled")
                XCTAssertEqual(disabled as? Bool, false)
                try await press(web, "Backspace")
                XCTAssertEqual(text.string, "Intro\r\n\r\nThird\r\n\r\nAfter")
                try historyKey(web)
                XCTAssertEqual(text.string, note)
                try await activeSelection(web, try XCTUnwrap(selected))
                try await press(web, "b")
                XCTAssertEqual(text.string, "Intro\r\n\r\nb\r\n\r\nThird\r\n\r\nAfter")
                try await active(web, "b")
            }
        }
    }

    func testNativeShiftWrappedParagraphKeepsEditing() async throws {
        let long = String(repeating: "A few words to wrap. ", count: 10) + "End"
        let note = "First\n\n" + long + "\n\nLast"
        try await withDocument(note, size: .init(width: 380, height: 620)) { web, text, _ in
            try await click(web, "section:nth-child(2) p", x: 0.001, y: 0.01)
            try await press(web, "Down", .shift)
            let firstLine = try await js(web, "getSelection().toString()") as? String
            let part = try XCTUnwrap(firstLine)
            XCTAssertTrue(part.count > 0 && part.count < long.count && long.hasPrefix(part))
            try await press(web, "x")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: long, with: "x" + long.dropFirst(part.count)))
            try historyKey(web)
            try await click(web, "section:last-child p", x: 0.001)
            try await press(web, "Up", .shift)
            let tail = try await js(web, "getSelection().toString().trim()") as? String
            XCTAssertTrue(tail?.hasSuffix("End") == true)
            XCTAssertLessThan(try XCTUnwrap(tail).count, long.count)
            try await press(web, "Up", .shift)
            try await press(web, "Down", .shift)
            try await press(web, "Down", .shift)
            try await press(web, "a")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "Last", with: "aLast"))
        }
    }

    func testNativeShiftDownAfterReturnAndTyping() async throws {
        for key in ["Up", "Down"] {
            try await withDocument("First\r\n\r\nLast") { web, text, _ in
                try await click(web, "p", x: 0.99)
                try await press(web, "Enter")
                try await press(web, "x")
                try await press(web, "Left", .command)
                try await press(web, key, .shift)
                try await activeSelection(web, key == "Up" ? "First" : "x")
                try await press(web, "b")
                XCTAssertEqual(text.string, key == "Up" ? "b\r\n\r\nx\r\n\r\nLast" : "First\r\n\r\nb\r\n\r\nLast")
                try historyKey(web)
                XCTAssertEqual(text.string, "First\r\n\r\nx\r\n\r\nLast")
                try await activeSelection(web, key == "Up" ? "First" : "x")
            }
        }
    }

    func testNativeShiftDownThroughHeadingAndList() async throws {
        let note = "Intro\n\n## Title\n\n- One\n- Two\n\n> End"
        try await withDocument(note) { web, text, _ in
            try await click(web, "p", x: 0.001)
            for _ in 0..<4 { try await press(web, "Down", .shift) }
            let selected = try await js(web, "getSelection().toString().trim()") as? String
            XCTAssertEqual(selected?.split(separator: "\n"), ["Intro", "Title", "One", "Two"])
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, "> End")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
            try await activeSelection(web, try XCTUnwrap(selected))
            try await press(web, "Up", .shift)
            try await press(web, "Right")
            try await press(web, "x")
            XCTAssertEqual(text.string, note.replacingOccurrences(of: "Two", with: "xTwo"))
        }
    }

    func testNativeShiftDownThenShrinkInsideParagraphAfterUndo() async throws {
        let text1 = String(repeating: "A few words to wrap. ", count: 15) + "End"
        let note = text1 + "\n\nAfter"
        try await withDocument(note, size: .init(width: 380, height: 630)) { web, text, _ in
            try await click(web, "p", x: 0.001, y: 0.01)
            let lines = try await js(web, """
                (() => { const p = document.querySelector('.inline-editor');
                    return Math.round(p.offsetHeight / parseFloat(getComputedStyle(p).lineHeight)); })()
                """)
            for _ in 0..<(try XCTUnwrap(lines as? Int)) { try await press(web, "Down", .shift) }
            try await activeSelection(web, text1)
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, "After")
            try historyKey(web)
            try await activeSelection(web, text1)
            try await press(web, "Up", .shift)
            let part = try await js(web, "getSelection().toString()") as? String
            let selected = try XCTUnwrap(part)
            XCTAssertTrue(!selected.isEmpty && selected.count < text1.count && text1.hasPrefix(selected))
            try await press(web, "x")
            XCTAssertEqual(text.string, "x" + note.dropFirst(selected.count))
        }
    }

    private func selectionEndParagraph(_ web: WKWebView) async throws -> String? {
        // Section.innerText can include the HTML newline after </p> on macOS 15.
        // Check the paragraph at the moving end of a nonempty selection.
        try await js(web, """
            (() => {
                const s = getSelection();
                if (s.isCollapsed) return null;
                const node = s.focusNode;
                const element = node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
                return element.closest('p')?.textContent;
            })()
            """) as? String
    }

    func testNativeShiftFromEmptyParagraphAndBack() async throws {
        for key in ["Up", "Down"] {
            let note = "First\n\nLast"
            try await withDocument(note) { web, text, _ in
                try await click(web, "p", x: 0.99)
                try await press(web, "Enter")
                try await press(web, key, .shift)
                let end = try await selectionEndParagraph(web)
                XCTAssertEqual(end, key == "Up" ? "First" : "Last")
                XCTAssertEqual(text.string, note)
                try await press(web, key == "Up" ? "Down" : "Up", .shift)
                try await active(web, "")
                try await press(web, "x")
                XCTAssertEqual(text.string, "First\n\nx\n\nLast")
            }
        }
    }

    func testNativeShiftDownRapidSelectionAndReplacement() async throws {
        let note = "Top\n\nFirst\n\nSecond\n\nThird\n\nEnd"
        try await withDocument(note) { web, text, _ in
            try await click(web, "section:nth-child(2) p", x: 0.001)
            for key in ["Down", "Down", "Up", "Down"] { try sendKey(web, key, .shift) }
            try sendKey(web, "x")
            // Wait for the replacement, not a queued arrow's key-up.
            for _ in 0..<100 where text.string == note { try await Task.sleep(nanoseconds: 10_000_000) }
            try await active(web, "x")
            XCTAssertEqual(text.string, "Top\n\nx\n\nThird\n\nEnd")
            try historyKey(web)
            try await press(web, "Up", .shift)
            try await press(web, "Down", .shift)
            try await click(web, "[data-format=bold]")
            XCTAssertEqual(text.string, "Top\n\n**First**\n\n**Second**\n\nThird\n\nEnd")
        }
    }

    func testNativeShiftOutOfListAndBackToParagraph() async throws {
        let above = "First paragraph above the list"
        let note = above + "\n\n- One\n- Two\n\nLast"
        try await withDocument(note) { web, text, _ in
            try await click(web, "li > span", x: 0.001)
            for _ in 0..<2 { try await press(web, "Down", .shift) }
            let end = try await js(web, "document.querySelector('section:last-child').contains(getSelection().focusNode)")
            XCTAssertEqual(end as? Bool, true)
            try await press(web, "Up", .shift)
            try await activeSelection(web, "One")
            try await press(web, "Up", .shift)
            try await press(web, "Up", .shift)
            // WebKit retains the visual x coordinate of the indented
            // label, which is several glyphs into the paragraph above.
            let selected = try await js(web, "getSelection().toString().trim()") as? String
            let suffix = try XCTUnwrap(selected)
            XCTAssertTrue(!suffix.isEmpty && above.hasSuffix(suffix))
            try await press(web, "Backspace")
            XCTAssertEqual(text.string, above.dropLast(suffix.count) + "\n\n- One\n- Two\n\nLast")
            try historyKey(web)
            XCTAssertEqual(text.string, note)
        }
    }

    func testNativeShiftReplaceFromEmptyParagraphAndUndo() async throws {
        for key in ["Up", "Down"] {
            let note = "First\r\n\r\nLast"
            try await withDocument(note) { web, text, _ in
                try await click(web, "p", x: 0.99)
                try await press(web, "Enter")
                try await press(web, key, .shift)
                try await press(web, "b")
                XCTAssertEqual(text.string, key == "Up" ? "b\r\n\r\nLast" : "First\r\n\r\nb\r\n\r\nLast")
                try historyKey(web)
                XCTAssertEqual(text.string, note)
                let end = try await selectionEndParagraph(web)
                XCTAssertEqual(end, key == "Up" ? "First" : "Last")
                try await press(web, key == "Up" ? "Down" : "Up", .shift)
                try await press(web, "x")
                XCTAssertEqual(text.string, "First\r\n\r\nx\r\n\r\nLast")
            }
        }
    }
}
