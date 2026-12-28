import WebKit
import XCTest
@testable import ItsypadCore

extension MarkdownWebViewTests {
    // Derive the expected file independently of WebKit. Each edit stays in the
    // ASCII word at the end of one block, leaving all surrounding syntax intact.
    func testNativeVariedEditsAcrossBlocks() async throws {
        let env = ProcessInfo.processInfo.environment
        let first = UInt64(env["ITSYPAD_MARKDOWN_SEED"] ?? "") ?? 1
        let rounds = max(1, Int(env["ITSYPAD_MARKDOWN_SEEDS"] ?? "") ?? 1)
        for i in 0..<rounds {
            try await exerciseEdits(seed: first &+ UInt64(i))
        }
    }

    private func exerciseEdits(seed: UInt64) async throws {
        var state = seed
        func pick(_ count: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(state >> 24) % count
        }
        let eol = seed.isMultiple(of: 2) ? "\r\n" : "\n"
        let fields = ["h1", "section > p", "ul li:first-child span", "ul li:last-child span", "ol li span",
                      "blockquote p", "pre code", "th:first-child", "td:first-child", "td:last-child"]
        var words = ["Miles", "Morning", "Tickets", "Book", "Train", "Depart", "price", "Station", "Faro", "Lagos"]
        func markdown() -> String {
            """
            ---
            title: "guard"
            ---

            # \(words[0])

            Trip **Lisbon** *day* 🧑🏻‍💻 \(words[1])

            - [x] \(words[2])
            - [ ] \(words[3])

            1. \(words[4])

            > \(words[5])

            ~~~swift
            \(words[6])
            ~~~

            | \(words[7]) | 端 |
            |:---|---:|
            | \(words[8]) | \(words[9]) |

            Last guard 🐈.
            """.replacingOccurrences(of: "\n", with: eol)
        }
        func size() -> NSSize {
            let widths = [365, 402, 490, 535, 620, 1040]
            return NSSize(width: widths[pick(widths.count)], height: 490 + pick(320))
        }
        try await withDocument(markdown(), focus: pick(2) == 0, theme: pick(2) == 0 ? .light : .dark,
                               breaks: pick(2) == 0, size: size()) { web, text, _ in
            var previous: Int?
            for step in 0..<25 {
                var index = pick(fields.count)
                if index == previous { index = (index + 1) % fields.count }
                previous = index
                let field = fields[index]
                let before = markdown()
                let label = "seed \(seed), edit \(step), \(field)"
                try await click(web, field, x: (3 + Double(pick(93))) / 100)
                try await press(web, "Right", .command)
                let offset = pick(words[index].count)
                let length = pick(words[index].count - offset + 1)
                for _ in 0..<offset { try await press(web, "Left") }
                for _ in 0..<length { try await press(web, "Left", .shift) }

                let key = ["a", "b", "x"][pick(3)]
                var word = Array(words[index])
                let end = word.count - offset
                word.replaceSubrange((end - length)..<end, with: key)
                words[index] = String(word)
                let expected = markdown()
                try await press(web, key)
                guard text.string.utf8.elementsEqual(expected.utf8) else {
                    XCTFail("\(label) expected \(expected) but got \(text.string)")
                    return
                }
                if pick(3) == 0 && before != expected {
                    try historyKey(web)
                    XCTAssertEqual(text.string, before, "Undo \(label)")
                    try historyKey(web, redo: true)
                    XCTAssertEqual(text.string, expected, "Redo \(label)")
                    _ = try await js(web, "true") // Wait for WebKit to restore the active block.
                }
                if pick(4) == 0 {
                    web.window?.setContentSize(size())
                    web.window?.layoutIfNeeded()
                }
            }
            try await press(web, "Escape")
            XCTAssertEqual(text.string, markdown(), "seed \(seed)")
        }
    }

    func testNativeQueuedTypingUndoAndRedo() async throws {
        for (selector, pattern) in [("p", "One@"), ("h1", "# Two@"), ("li span", "- [ ] Three@"),
                                    ("pre code", "~~~swift\nlet four@\n~~~"), ("blockquote p", "> Five@"),
                                    ("td:last-child", "| A | B |\n| --- | --- |\n| Left | Right@ |")] {
            func note(_ value: String) -> String {
                pattern.replacingOccurrences(of: "@", with: value) + "\n\nAfter 🐱"
            }
            try await withDocument(note(""), size: NSSize(width: 372, height: 540)) { web, text, _ in
                try await click(web, selector)
                try await press(web, "Right", .command)
                // Queue real key events without waiting for the DOM between them.
                let keys = ["a", "b", "x", "Backspace", "a", "b", "a", "Left", "b", "Right", "x"]
                let expected = note(String(repeating: "ababbax", count: 4))
                for _ in 0..<4 {
                    for key in keys { try sendKey(web, key) }
                }
                for _ in 0..<100 where text.string != expected {
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
                XCTAssertEqual(text.string, expected, selector)
                let history = try XCTUnwrap(text.undoManager)
                var steps = 0
                while history.canUndo && steps < keys.count * 4 {
                    try historyKey(web)
                    steps += 1
                }
                XCTAssertEqual(text.string, note(""), selector)
                for _ in 0..<steps { try historyKey(web, redo: true) }
                XCTAssertEqual(text.string, expected, selector)
            }
        }
    }
}
