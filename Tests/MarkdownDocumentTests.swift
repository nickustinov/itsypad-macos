import AppKit
import Bonsplit
import XCTest
@testable import ItsypadCore

final class MarkdownDocumentTests: XCTestCase {
    func testImageDropsUseRelativeEscapedPathsAndNeverOverwriteFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("notes")
        let subfolder = folder.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let inner = subfolder.appendingPathComponent("My [pic] (#1).png")
        let outer = root.appendingPathComponent("Photo.png")
        let existing = folder.appendingPathComponent("Photo.png")
        try Data([1]).write(to: inner)
        try Data([2]).write(to: outer)
        try Data([3]).write(to: existing)
        let markdown = try MarkdownImageDrop.links([inner, outer], in: folder, separator: "\n")
        XCTAssertEqual(markdown, #"![My \[pic\] (#1)](assets/My%20%5Bpic%5D%20%28%231%29.png)"# + "\n![Photo](Photo%202.png)")
        XCTAssertEqual(try Data(contentsOf: existing), Data([3]))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Photo 2.png")), Data([2]))
        XCTAssertThrowsError(try MarkdownImageDrop.links([outer, root.appendingPathComponent("missing.png")], in: folder, separator: "\n"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Photo 3.png").path))
        XCTAssertFalse(MarkdownImageDrop.accepts([folder.appendingPathComponent("note.md")]))
    }

    func testImageResolverConfinesPathsToNoteFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notes = folder.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let outside = folder.appendingPathComponent("outside.png")
        try Data().write(to: outside)
        try FileManager.default.createSymbolicLink(at: notes.appendingPathComponent("redirect.png"), withDestinationURL: outside)
        let images = MarkdownImages()
        images.folder = notes
        XCTAssertEqual(images.resolve(URL(string: "itsypad-image://local/nested/a%20b.png")!)?.lastPathComponent, "a b.png")
        XCTAssertNil(images.resolve(URL(string: "itsypad-image://local/../outside.png")!))
        XCTAssertNil(images.resolve(URL(string: "itsypad-image://local/redirect.png")!))
        XCTAssertNil(images.resolve(URL(string: "itsypad-image://local/other.md")!))
        XCTAssertNil(images.resolve(URL(string: "itsypad-image://elsewhere/photo.png")!))
    }

    func testSplitReturnsToPreviousModeAndTabsStayIndependent() {
        let manager = MarkdownPreviewManager()
        let a = TabID(), b = TabID()
        manager.setMode(.document, for: a)
        manager.setMode(manager.splitTarget(for: a), for: a)
        XCTAssertEqual(manager.mode(for: a), .split)
        XCTAssertEqual(manager.mode(for: b), .source)
        manager.setMode(manager.splitTarget(for: a), for: a)
        XCTAssertEqual(manager.mode(for: a), .document)
        manager.removeTab(a)
        XCTAssertEqual(manager.mode(for: a), .source)
    }

    func testModeIsLocalSessionState() throws {
        var tab = TabData(content: "Hello", language: "markdown")
        let bytes = try JSONEncoder().encode(tab)
        XCTAssertNil(try JSONDecoder().decode(TabData.self, from: bytes).markdownMode)
        tab.markdownMode = .document
        tab.markdownAnchor = 4
        let restored = try JSONDecoder().decode(TabData.self, from: JSONEncoder().encode(tab))
        XCTAssertEqual(restored.markdownMode, .document)
        XCTAssertEqual(restored.markdownAnchor, 4)
        XCTAssertEqual(restored.cursorPosition, 0)
        XCTAssertEqual(restored.lastModified, tab.lastModified)
        XCTAssertFalse(restored.isDirty)
    }

    @MainActor
    func testDocumentEditsUseSourceUndoAndRejectStaleText() {
        _ = NSApplication.shared
        let text = EditorTextView(frame: .zero)
        text.allowsUndo = true
        text.isRichText = false
        let original = "---\r\ntitle: 🍏\r\n---\r\n- [ ] hello\r\n- [ ] hello\r\n"
        text.string = original
        let offset = (original as NSString).range(of: "[ ]", options: .backwards).location + 1
        let edit = MarkdownEdit(location: offset, removed: " ", replacement: "x")
        XCTAssertTrue(edit.apply(to: text))
        XCTAssertEqual(text.string, "---\r\ntitle: 🍏\r\n---\r\n- [ ] hello\r\n- [x] hello\r\n")
        XCTAssertFalse(edit.apply(to: text))
        text.undoManager?.undo()
        XCTAssertEqual(text.string, original)
        text.undoManager?.redo()
        XCTAssertTrue(text.string.hasSuffix("- [x] hello\r\n"))
        XCTAssertFalse(MarkdownEdit(location: Int.max, removed: "", replacement: "?").apply(to: text))
    }
}
