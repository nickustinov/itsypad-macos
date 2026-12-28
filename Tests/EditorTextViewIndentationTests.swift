import AppKit
import XCTest
@testable import ItsypadCore

final class EditorTextViewIndentationTests: XCTestCase {
    private var originalIndentUsingSpaces = true
    private var originalTabWidth = 4

    override func setUp() {
        super.setUp()
        originalIndentUsingSpaces = SettingsStore.shared.indentUsingSpaces
        originalTabWidth = SettingsStore.shared.tabWidth
        SettingsStore.shared.indentUsingSpaces = true
        SettingsStore.shared.tabWidth = 4
    }

    override func tearDown() {
        SettingsStore.shared.indentUsingSpaces = originalIndentUsingSpaces
        SettingsStore.shared.tabWidth = originalTabWidth
        super.tearDown()
    }

    @MainActor
    func testMarkdownSourceTabAndBacktab() throws {
        let bullets = SettingsStore.shared.bulletListsEnabled
        SettingsStore.shared.bulletListsEnabled = true
        defer { SettingsStore.shared.bulletListsEnabled = bullets }
        let text = makeTextView(text: "- One\n- Two", selection: NSRange(location: 11, length: 0))
        let window = NSWindow(contentRect: text.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = text
        defer { window.contentView = nil }
        XCTAssertTrue(window.makeFirstResponder(text))
        text.setSelectedRange(NSRange(location: 11, length: 0))
        for back in [false, true] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: back ? .shift : [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: back ? "\u{19}" : "\t",
                charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
            window.sendEvent(event)
            XCTAssertEqual(text.string, back ? "- One\n- Two" : "- One\n    - Two")
            XCTAssertEqual(text.selectedRange().location, back ? 11 : 15)
        }
    }

    func testIndentSelectionPreservesMixedTerminatorsAndEmoji() {
        let note = "A🐈\r\n\r\nB\n👩🏾‍🔬\r\nEnd"
        let text = makeTextView(text: note, selection: NSRange(location: 0, length: note.utf16.count))
        text.indentLines()
        XCTAssertEqual(text.string, "    A🐈\r\n    \r\n    B\n    👩🏾‍🔬\r\n    End")
        text.outdentLines()
        XCTAssertEqual(Data(text.string.utf8), Data(note.utf8))
    }

    func testIndentCurrentLinePreservesCaretOffset() {
        let textView = makeTextView(text: "one\ntwo\nthree", selection: NSRange(location: 6, length: 0))

        textView.indentLines()

        XCTAssertEqual(textView.string, "one\n    two\nthree")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 10, length: 0))
    }

    func testOutdentCurrentLinePreservesCaretOffset() {
        let textView = makeTextView(text: "one\n    two\nthree", selection: NSRange(location: 10, length: 0))

        textView.outdentLines()

        XCTAssertEqual(textView.string, "one\ntwo\nthree")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 6, length: 0))
    }

    func testIndentSelectedLines() {
        let textView = makeTextView(text: "one\ntwo\nthree", selection: NSRange(location: 0, length: 7))

        textView.indentLines()

        XCTAssertEqual(textView.string, "    one\n    two\nthree")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: 16))
    }

    func testOutdentSelectedLinesWithMixedIndentation() {
        let textView = makeTextView(text: "\tone\n  two\nthree", selection: NSRange(location: 0, length: 11))

        textView.outdentLines()

        XCTAssertEqual(textView.string, "one\ntwo\nthree")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: 8))
    }

    func testIndentAndOutdentUsingTabs() {
        SettingsStore.shared.indentUsingSpaces = false
        let textView = makeTextView(text: "one", selection: NSRange(location: 2, length: 0))

        textView.indentLines()
        XCTAssertEqual(textView.string, "\tone")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 3, length: 0))

        textView.outdentLines()
        XCTAssertEqual(textView.string, "one")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 2, length: 0))
    }

    func testOutdentUnindentedLineIsNoOp() {
        let textView = makeTextView(text: "one", selection: NSRange(location: 2, length: 0))

        textView.outdentLines()

        XCTAssertEqual(textView.string, "one")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 2, length: 0))
    }

    private func makeTextView(text: String, selection: NSRange) -> EditorTextView {
        let textView = EditorTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        textView.string = text
        textView.setSelectedRange(selection)
        return textView
    }
}
