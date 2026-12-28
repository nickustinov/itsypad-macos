import AppKit
import XCTest
@testable import ItsypadCore

final class BatchEditTests: XCTestCase {
    @MainActor
    func testWordsWrapAndApplyWithOneUndo() throws {
        _ = NSApplication.shared
        let text = "🍎 café\r\ncaféine café!\ncafé café_2"
        let view = EditorTextView(frame: .zero)
        view.isRichText = false
        view.allowsUndo = true
        view.string = text
        let caret = (text as NSString).range(of: "café!").location + 1
        let batch = try XCTUnwrap(BatchEdit(text: text, selection: NSRange(location: caret, length: 0), lines: false))
        XCTAssertEqual(batch.hits.map(\.line), [1, 2, 3])
        XCTAssertEqual(batch.startIndex, 1)
        XCTAssertEqual(batch.index(after: [1]), 2)
        XCTAssertEqual(batch.index(after: [1, 2]), 0)
        let edit = try XCTUnwrap(batch.edit(chosen: [0, 2], value: "茶", suffix: ""))
        XCTAssertTrue(edit.apply(to: view))
        let changed = "🍎 茶\r\ncaféine café!\n茶 café_2"
        XCTAssertEqual(view.string, changed)
        view.undoManager?.undo()
        XCTAssertEqual(view.string, text)
        view.undoManager?.redo()
        XCTAssertEqual(view.string, changed)
    }

    func testPartialOverlappingLiteralKeepsSelectedOccurrence() throws {
        let batch = try XCTUnwrap(BatchEdit(text: "aaa aaa", selection: NSRange(location: 1, length: 2), lines: false))
        XCTAssertEqual(batch.hits.map(\.range.location), [1, 4])
        XCTAssertNil(batch.edit(chosen: [], value: "b", suffix: ""))
        XCTAssertEqual(batch.edit(chosen: [0, 1], value: "b", suffix: "")?.replacement, "b b")
        XCTAssertNil(BatchEdit(text: " ", selection: NSRange(location: 0, length: 0), lines: false))
    }

    func testPrefixSuffixPreserveBlankLinesAndTrailingSeparators() throws {
        let text = "🍎 first\r\n\r\nthird\nlast"
        let end = (text as NSString).range(of: "last").location
        let batch = try XCTUnwrap(BatchEdit(text: text, selection: NSRange(location: 3, length: end - 3), lines: true))
        XCTAssertEqual(batch.hits.map(\.line), [1, 2, 3])
        let edit = try XCTUnwrap(batch.edit(chosen: [0, 1, 2], value: "[", suffix: "]"))
        XCTAssertEqual(edit.removed, "🍎 first\r\n\r\nthird")
        XCTAssertEqual(edit.replacement, "[🍎 first]\r\n[]\r\n[third]")
    }

    func testJSONWhitespaceOnly() throws {
        let text = #"{"z": [1.2300, "a , \"🦋"],"a":{},"a":[]}"# + "\r\n"
        let result = try JSONIndent.format(text, indent: "  ")
        XCTAssertEqual(result, [
            "{", #"  "z": ["#, "    1.2300,", #"    "a , \"🦋""#, "  ],",
            #"  "a": {},"#, #"  "a": []"#, "}", ""
        ].joined(separator: "\r\n"))
        XCTAssertThrowsError(try JSONIndent.format("{?", indent: "\t"))
    }
}
