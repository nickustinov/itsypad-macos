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

    @MainActor
    func testRecordsImage() async throws {
        try copyImage()
        store.record(pasteboard)
        await store.pendingCapture?.value
        XCTAssertEqual(store.entries.map(\.kind), [.image])
    }

    @MainActor
    func testStabilityConsecutiveImagesAreDeduplicated() async throws {
        try copyImage()
        store.record(pasteboard)
        store.record(pasteboard)
        await store.pendingCapture?.value
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: imagesDirectory.path).count, 1)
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

    @MainActor
    func testSkipsConcealedImageAndWritesNoFile() async throws {
        try copyImage(markedAs: concealed)
        store.record(pasteboard)
        await store.pendingCapture?.value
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

    @MainActor
    func testStabilityExclusionAcrossQuickSwitch() {
        let excluded = ["private.app"]
        store.poll(pasteboard, frontmost: "private.app", excludedApps: excluded)
        copy("skip")
        store.poll(pasteboard, frontmost: "other.app", excludedApps: excluded)
        store.poll(pasteboard, frontmost: "other.app", excludedApps: excluded)
        XCTAssertTrue(store.entries.isEmpty)
        copy("marked")
        pasteboard.setString("private.app", forType: .init("org.nspasteboard.source"))
        store.poll(pasteboard, frontmost: "other.app", excludedApps: excluded)
        XCTAssertTrue(store.entries.isEmpty)
        copy("allowed")
        store.poll(pasteboard, frontmost: "other.app", excludedApps: excluded)
        XCTAssertEqual(store.entries.map(\.text), ["allowed"])
    }

    @MainActor
    func testStabilityTextAfterImageKeepsOrderAndClearCancelsCaptures() async throws {
        try copyImage()
        store.record(pasteboard)
        copy("after")
        store.record(pasteboard)
        await store.pendingCapture?.value
        XCTAssertEqual(store.entries.map(\.kind), [.text, .image])
        XCTAssertEqual(store.entries.first?.text, "after")
        try copyImage()
        store.record(pasteboard)
        let pending = store.pendingCapture
        store.clearAll()
        await pending?.value
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: imagesDirectory.path), [])
    }

    @MainActor
    func testStabilityCardThumbnailIsDownsampled() throws {
        let image = NSImage(size: .init(width: 1600, height: 800), flipped: false) { rect in
            NSColor.blue.setFill()
            rect.fill()
            return true
        }
        let file = imagesDirectory.appendingPathComponent("large.tiff")
        try XCTUnwrap(image.tiffRepresentation).write(to: file)
        let thumbnail = try XCTUnwrap(ClipboardCardView.thumbnail(at: file))
        XCTAssertEqual(thumbnail.width, 640)
        XCTAssertEqual(thumbnail.height, 320)
    }
}
