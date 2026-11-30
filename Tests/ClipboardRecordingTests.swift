import XCTest
@testable import ItsypadCore

final class ClipboardRecordingTests: XCTestCase {
    private var store: ClipboardStore!
    private var pasteboard: NSPasteboard!
    private var storageURL: URL!
    private var imagesDirectory: URL!

    private let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    override func setUp() {
        super.setUp()
        let temporary = FileManager.default.temporaryDirectory
        storageURL = temporary.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        imagesDirectory = temporary.appendingPathComponent(UUID().uuidString)
        store = ClipboardStore(storageURL: storageURL, imagesDirectory: imagesDirectory)
        // A private pasteboard, so the tests never touch what the user copied.
        pasteboard = NSPasteboard.withUniqueName()
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
        store.stopMonitoring()
        try? FileManager.default.removeItem(at: storageURL)
        try? FileManager.default.removeItem(at: imagesDirectory)
        store = nil
        super.tearDown()
    }

    private func copy(_ text: String, markedAs marker: NSPasteboard.PasteboardType? = nil) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if let marker { pasteboard.setData(Data(), forType: marker) }
    }

    private func copyImage(markedAs marker: NSPasteboard.PasteboardType? = nil) throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        pasteboard.clearContents()
        pasteboard.setData(try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), forType: .png)
        if let marker { pasteboard.setData(Data(), forType: marker) }
    }

    func testRecordsText() {
        copy("hello")
        store.record(pasteboard)
        XCTAssertEqual(store.entries.map(\.text), ["hello"])
    }

    func testRecordsImage() throws {
        try copyImage()
        store.record(pasteboard)
        XCTAssertEqual(store.entries.map(\.kind), [.image])
    }

    func testSkipsConcealedText() {
        copy("hunter2", markedAs: concealed)
        store.record(pasteboard)
        XCTAssertEqual(store.entries, [])
    }

    func testSkipsTransientText() {
        copy("one-time", markedAs: transient)
        store.record(pasteboard)
        XCTAssertEqual(store.entries, [])
    }

    func testSkipsConcealedImageAndWritesNoFile() throws {
        try copyImage(markedAs: concealed)
        store.record(pasteboard)
        XCTAssertEqual(store.entries, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: imagesDirectory.path), [])
    }

    func testRecordsTheNextOrdinaryCopy() {
        copy("hunter2", markedAs: concealed)
        store.record(pasteboard)
        copy("hello")
        store.record(pasteboard)
        XCTAssertEqual(store.entries.map(\.text), ["hello"])
    }
}
