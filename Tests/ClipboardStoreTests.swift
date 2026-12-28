import XCTest
import AppKit
@testable import ItsypadCore

final class ClipboardStoreTests: XCTestCase {
    private var store: ClipboardStore!
    private var tempURL: URL!
    private var tempImagesDir: URL!

    override func setUp() {
        super.setUp()
        tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        tempImagesDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        store = ClipboardStore(storageURL: tempURL, imagesDirectory: tempImagesDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempURL.appendingPathExtension("pins"))
        try? FileManager.default.removeItem(at: tempURL)
        try? FileManager.default.removeItem(at: tempImagesDir)
        store = nil
        super.tearDown()
    }

    func testLegacyClipboardRetryKeepsImagesAndIndexUntilBothAreSaved() throws {
        let fm = FileManager.default
        let old = tempURL.appendingPathExtension("legacy")
        defer { try? fm.removeItem(at: old) }
        let oldIndex = old.appendingPathComponent("clipboard.json")
        let oldImages = old.appendingPathComponent("clipboard-images")
        try fm.createDirectory(at: oldImages, withIntermediateDirectories: true)
        let picture = ClipboardEntry(kind: .image, imageFileName: "photo.png")
        let original = try JSONEncoder().encode([picture])
        let bytes = Data([0, 1, 2, 3])
        let src = oldImages.appendingPathComponent("photo.png")
        let dst = tempImagesDir.appendingPathComponent("photo.png")
        try bytes.write(to: src)
        try original.write(to: oldIndex)
        let corrupt = Data("truncated".utf8)
        try corrupt.write(to: tempURL)
        ClipboardStore.migrateLegacyData(from: old, to: tempURL, imagesDir: tempImagesDir)
        XCTAssertEqual(try Data(contentsOf: tempURL), corrupt)
        XCTAssertEqual(try Data(contentsOf: oldIndex), original)
        XCTAssertEqual(try Data(contentsOf: src), bytes)

        let local = ClipboardEntry(text: "Keep locally")
        try JSONEncoder().encode([local]).write(to: tempURL)
        try Data([42]).write(to: dst)
        ClipboardStore.migrateLegacyData(from: old, to: tempURL, imagesDir: tempImagesDir)
        XCTAssertEqual(try Data(contentsOf: dst), Data([42]))
        XCTAssertEqual(try Data(contentsOf: src), bytes)
        XCTAssertEqual(try Data(contentsOf: oldIndex), original)
        try fm.removeItem(at: dst)
        ClipboardStore.migrateLegacyData(from: old, to: tempURL, imagesDir: tempImagesDir)
        XCTAssertFalse(fm.fileExists(atPath: oldIndex.path))
        XCTAssertEqual(try Data(contentsOf: dst), bytes)
        let reopened = ClipboardStore(storageURL: tempURL, imagesDirectory: tempImagesDir)
        XCTAssertEqual(Set(reopened.entries.map(\.id)), [picture.id, local.id])
    }

    func testLegacyCloudClipboardImportRetriesFailedWrites() throws {
        let dir = tempURL.appendingPathExtension("missing")
        let url = dir.appendingPathComponent("clipboard.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cloud = CloudSyncEngineTests.Recorder()
        let target = ClipboardStore(storageURL: url, imagesDirectory: tempImagesDir, cloud: cloud)
        let original = ClipboardEntry(text: "Keep locally", timestamp: .distantPast)
        let item = ClipboardEntry(text: "Another device")
        let payload = try JSONEncoder().encode([item, item, ClipboardEntry(text: original.text)])
        target.entries = [original]
        XCTAssertThrowsError(try target.importKVSClipboard(payload))
        XCTAssertEqual(target.entries, [original])
        XCTAssertTrue(cloud.saved.isEmpty)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try target.importKVSClipboard(payload)
        try target.importKVSClipboard(payload)
        let reopened = ClipboardStore(storageURL: url, imagesDirectory: tempImagesDir)
        XCTAssertEqual(reopened.entries.map(\.id), [item.id, original.id])
        XCTAssertEqual(cloud.saved, [item.id])
    }

    func testPinSurvivesHistoryChangesAndNeverJoinsCloudEntries() throws {
        let entry = ClipboardEntry(text: "Keep me", timestamp: .distantPast)
        store.entries = [entry]
        try store.togglePin(entry)
        let pin = try XCTUnwrap(store.pins.first)
        XCTAssertNotEqual(entry.id, pin.id)
        XCTAssertEqual(store.search(query: ""), [pin])
        store.removeCloudClipboardEntry(id: entry.id)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.search(query: "keep", pinnedOnly: true), [pin])
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        store.copyToClipboard(pin, to: board)
        XCTAssertEqual(board.string(forType: .string), entry.text)
        XCTAssertTrue(store.entries.isEmpty)
        store.record(board)
        XCTAssertEqual(store.search(query: ""), [pin])
        store.entries = Array(repeating: ClipboardEntry(text: "other"), count: 999) + [entry]
        store.applyCloudClipboardEntry(.init(id: UUID(), text: "new", timestamp: Date()))
        XCTAssertFalse(store.entries.contains(entry))
        store.entries = [entry]
        store.pruneExpiredEntries(setting: "1h")
        XCTAssertTrue(store.entries.isEmpty)
        store.clearAll()
        let restored = ClipboardStore(storageURL: tempURL, imagesDirectory: tempImagesDir)
        XCTAssertEqual(restored.pins.first?.id, pin.id)
        try restored.togglePin(pin)
        XCTAssertTrue(ClipboardStore(storageURL: tempURL, imagesDirectory: tempImagesDir).pins.isEmpty)
    }

    @MainActor
    func testPinnedImageOwnsItsFileAndRecopyKeepsOneCard() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let img = NSImage(size: .init(width: 4, height: 4), flipped: false) { rect in
            NSColor.blue.setFill()
            rect.fill()
            return true
        }
        board.setData(try XCTUnwrap(img.tiffRepresentation), forType: .tiff)
        store.record(board, limit: 1)
        await store.pendingCapture?.value
        XCTAssertTrue(store.entries.isEmpty)
        store.record(board)
        await store.pendingCapture?.value
        let entry = try XCTUnwrap(store.entries.first)
        try store.togglePin(entry)
        let pin = try XCTUnwrap(store.pins.first)
        XCTAssertNotEqual(pin.imageFileName, entry.imageFileName)
        XCTAssertEqual(store.search(query: "", imagesOnly: true), [pin])
        store.clearAll()
        store.record(board)
        await store.pendingCapture?.value
        XCTAssertEqual(store.search(query: "", imagesOnly: true), [pin])
        let url = tempImagesDir.appendingPathComponent(try XCTUnwrap(pin.imageFileName))
        XCTAssertNotNil(NSImage(contentsOf: url))
        try store.togglePin(pin)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testExclusionsAndUTF8ByteLimit() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("🐈", forType: .string)
        store.record(board, source: "app.ignore", excludedApps: ["app.ignore"])
        store.record(board, limit: 3)
        XCTAssertTrue(store.entries.isEmpty)
        store.record(board, limit: 4)
        XCTAssertEqual(store.entries.first?.text, "🐈")
    }

    // MARK: - search

    func testSearchEmptyQueryReturnsAll() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "hello"),
            ClipboardEntry(kind: .text, text: "world"),
        ]
        let results = store.search(query: "")
        XCTAssertEqual(results.count, 2)
    }

    func testSearchMatchingFilters() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "hello world"),
            ClipboardEntry(kind: .text, text: "goodbye"),
        ]
        let results = store.search(query: "hello")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.text, "hello world")
    }

    func testSearchNoMatch() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "hello"),
        ]
        let results = store.search(query: "xyz")
        XCTAssertTrue(results.isEmpty)
    }

    func testSearchCaseInsensitive() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "Hello World"),
        ]
        let results = store.search(query: "hello")
        XCTAssertEqual(results.count, 1)
    }

    func testSearchImageByKeyword() {
        store.entries = [
            ClipboardEntry(kind: .image, imageFileName: "test.png"),
            ClipboardEntry(kind: .text, text: "hello"),
        ]
        let results = store.search(query: "image")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.kind, .image)
    }

    func testSearchImagesOnlyEmptyQueryReturnsOnlyImages() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "hello"),
            ClipboardEntry(kind: .image, imageFileName: "test.png"),
            ClipboardEntry(kind: .image, imageFileName: "test-2.png"),
        ]
        let results = store.search(query: "", imagesOnly: true)
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results.allSatisfy { $0.kind == .image })
    }

    func testSearchImagesOnlyComposesWithQuery() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "image in text"),
            ClipboardEntry(kind: .image, imageFileName: "shot.png"),
            ClipboardEntry(kind: .image, imageFileName: "diagram.png"),
        ]
        let results = store.search(query: "image", imagesOnly: true)
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results.allSatisfy { $0.kind == .image })
    }

    func testSearchImagesOnlyIgnoresMatchingTextEntries() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "image notes"),
            ClipboardEntry(kind: .image, imageFileName: "shot.png"),
        ]
        let results = store.search(query: "image", imagesOnly: true)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.kind, .image)
    }

    func testSearchImagesOnlyReturnsEmptyWhenThereAreNoImages() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "hello"),
            ClipboardEntry(kind: .text, text: "world"),
        ]
        let results = store.search(query: "", imagesOnly: true)
        XCTAssertTrue(results.isEmpty)
    }

    func testSearchWithoutImagesOnlyStillReturnsMixedResults() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "image notes"),
            ClipboardEntry(kind: .image, imageFileName: "shot.png"),
        ]
        let results = store.search(query: "image", imagesOnly: false)
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results.contains(where: { $0.kind == .text }))
        XCTAssertTrue(results.contains(where: { $0.kind == .image }))
    }

    func testSearchNonImageQueryDoesNotMatchImageEntriesWithoutMetadata() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "diagram notes"),
            ClipboardEntry(kind: .image, imageFileName: "diagram.png"),
        ]
        let results = store.search(query: "diagram", imagesOnly: false)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.kind, .text)
    }

    func testSearchImagesOnlyPreservesEntryOrder() {
        let newestImage = ClipboardEntry(kind: .image, imageFileName: "newest.png")
        let middleText = ClipboardEntry(kind: .text, text: "middle")
        let oldestImage = ClipboardEntry(kind: .image, imageFileName: "oldest.png")
        store.entries = [newestImage, middleText, oldestImage]
        let results = store.search(query: "", imagesOnly: true)
        XCTAssertEqual(results, [newestImage, oldestImage])
    }

    func testSearchImagesOnlyNonImageQueryReturnsNoMatches() {
        store.entries = [
            ClipboardEntry(kind: .image, imageFileName: "shot.png"),
            ClipboardEntry(kind: .image, imageFileName: "diagram.png"),
        ]
        let results = store.search(query: "diagram", imagesOnly: true)
        XCTAssertTrue(results.isEmpty)
    }

    // MARK: - deleteEntry

    func testDeleteEntry() {
        let entry = ClipboardEntry(kind: .text, text: "to delete")
        store.entries = [entry, ClipboardEntry(kind: .text, text: "keep")]
        store.deleteEntry(id: entry.id)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.entries.first?.text, "keep")
    }

    func testDeleteNonexistentIDNoOp() {
        let entry = ClipboardEntry(kind: .text, text: "keep")
        store.entries = [entry]
        store.deleteEntry(id: UUID())
        XCTAssertEqual(store.entries.count, 1)
    }

    func testDeleteImageEntryRemovesFile() throws {
        let fileName = "test-delete.png"
        let fileURL = tempImagesDir.appendingPathComponent(fileName)
        try Data([0x89, 0x50]).write(to: fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        let entry = ClipboardEntry(kind: .image, imageFileName: fileName)
        store.entries = [entry]
        store.deleteEntry(id: entry.id)

        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertTrue(store.entries.isEmpty)
    }

    // MARK: - clearAll

    func testClearAllRemovesAllEntries() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "one"),
            ClipboardEntry(kind: .text, text: "two"),
        ]
        store.clearAll()
        XCTAssertTrue(store.entries.isEmpty)
    }

    func testClearAllRemovesImageFiles() throws {
        let fileName = "test-clear.png"
        let fileURL = tempImagesDir.appendingPathComponent(fileName)
        try Data([0x89, 0x50]).write(to: fileURL)

        store.entries = [ClipboardEntry(kind: .image, imageFileName: fileName)]
        store.clearAll()

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testClearAllOnEmptyIsNoOp() {
        store.clearAll()
        XCTAssertTrue(store.entries.isEmpty)
    }

    // MARK: - Persistence

    func testPersistenceRoundtrip() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "persisted"),
        ]
        store.saveEntries()

        let restored = ClipboardStore(storageURL: tempURL, imagesDirectory: tempImagesDir)
        XCTAssertEqual(restored.entries.count, 1)
        XCTAssertEqual(restored.entries.first?.text, "persisted")
    }

    func testMissingFileStartsEmpty() {
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        let freshStore = ClipboardStore(storageURL: missingURL, imagesDirectory: tempImagesDir)
        XCTAssertTrue(freshStore.entries.isEmpty)
    }

    // MARK: - ClipboardEntry Codable

    func testClipboardEntryCodableRoundtrip() throws {
        let entry = ClipboardEntry(kind: .text, text: "test content")
        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(ClipboardEntry.self, from: data)
        XCTAssertEqual(entry, decoded)
    }

    func testClipboardContentKindCodableRoundtrip() throws {
        for kind in [ClipboardContentKind.text, .image] {
            let data = try JSONEncoder().encode(kind)
            let decoded = try JSONDecoder().decode(ClipboardContentKind.self, from: data)
            XCTAssertEqual(kind, decoded)
        }
    }

    func testImageEntryCodableRoundtrip() throws {
        let entry = ClipboardEntry(kind: .image, imageFileName: "abc123.png")
        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(ClipboardEntry.self, from: data)
        XCTAssertEqual(entry, decoded)
        XCTAssertEqual(decoded.kind, .image)
        XCTAssertEqual(decoded.imageFileName, "abc123.png")
        XCTAssertNil(decoded.text)
    }

    // MARK: - Cloud sync (applyCloudClipboardEntry / removeCloudClipboardEntry)

    func testApplyCloudClipboardEntryInsertsNewEntry() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "local"),
        ]

        let record = CloudClipboardRecord(id: UUID(), text: "from cloud", timestamp: Date())
        store.applyCloudClipboardEntry(record)

        XCTAssertEqual(store.entries.count, 2)
        XCTAssertTrue(store.entries.contains(where: { $0.text == "from cloud" }))
    }

    func testApplyCloudClipboardEntrySkipsDuplicateUUID() {
        let sharedID = UUID()
        store.entries = [
            ClipboardEntry(id: sharedID, kind: .text, text: "local version"),
        ]

        let record = CloudClipboardRecord(id: sharedID, text: "cloud version", timestamp: Date())
        store.applyCloudClipboardEntry(record)

        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.entries.first?.text, "local version")
    }

    func testApplyCloudClipboardEntrySkipsDuplicateText() {
        store.entries = [
            ClipboardEntry(kind: .text, text: "same text"),
        ]

        let record = CloudClipboardRecord(id: UUID(), text: "same text", timestamp: Date())
        store.applyCloudClipboardEntry(record)

        XCTAssertEqual(store.entries.count, 1)
    }

    func testApplyCloudClipboardEntryMaintainsChronologicalOrder() {
        let now = Date()
        store.entries = [
            ClipboardEntry(kind: .text, text: "newest", timestamp: now),
            ClipboardEntry(kind: .text, text: "oldest", timestamp: now.addingTimeInterval(-100)),
        ]

        let record = CloudClipboardRecord(id: UUID(), text: "middle", timestamp: now.addingTimeInterval(-50))
        store.applyCloudClipboardEntry(record)

        XCTAssertEqual(store.entries.count, 3)
        XCTAssertEqual(store.entries[0].text, "newest")
        XCTAssertEqual(store.entries[1].text, "middle")
        XCTAssertEqual(store.entries[2].text, "oldest")
    }

    func testRemoveCloudClipboardEntryRemovesEntry() {
        let entry = ClipboardEntry(kind: .text, text: "will be removed")
        store.entries = [entry]

        store.removeCloudClipboardEntry(id: entry.id)

        XCTAssertTrue(store.entries.isEmpty)
    }

    func testRemoveCloudClipboardEntryIgnoresUnknownID() {
        store.entries = [ClipboardEntry(kind: .text, text: "keep")]

        store.removeCloudClipboardEntry(id: UUID())

        XCTAssertEqual(store.entries.count, 1)
    }

    func testRemoveCloudClipboardEntryCleansUpImageFile() throws {
        let fileName = "cloud-delete-test.png"
        let fileURL = tempImagesDir.appendingPathComponent(fileName)
        try Data([0x89, 0x50]).write(to: fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        let entry = ClipboardEntry(kind: .image, imageFileName: fileName)
        store.entries = [entry]

        store.removeCloudClipboardEntry(id: entry.id)

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    // MARK: - pruneExpiredEntries

    func testPruneRemovesExpiredEntries() {
        let now = Date()
        store.entries = [
            ClipboardEntry(kind: .text, text: "recent", timestamp: now),
            ClipboardEntry(kind: .text, text: "old", timestamp: now.addingTimeInterval(-7200)),
        ]
        store.pruneExpiredEntries(setting: "1h")
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.entries.first?.text, "recent")
    }

    func testPruneKeepsEntriesWithinThreshold() {
        let now = Date()
        store.entries = [
            ClipboardEntry(kind: .text, text: "recent1", timestamp: now.addingTimeInterval(-3600)),
            ClipboardEntry(kind: .text, text: "recent2", timestamp: now.addingTimeInterval(-43200)),
        ]
        store.pruneExpiredEntries(setting: "1d")
        XCTAssertEqual(store.entries.count, 2)
    }

    func testPruneNeverRemovesNothing() {
        let now = Date()
        store.entries = [
            ClipboardEntry(kind: .text, text: "ancient", timestamp: now.addingTimeInterval(-999999)),
        ]
        store.pruneExpiredEntries(setting: "never")
        XCTAssertEqual(store.entries.count, 1)
    }

    func testPruneCleansUpImageFiles() throws {
        let fileName = "prune-test.png"
        let fileURL = tempImagesDir.appendingPathComponent(fileName)
        try Data([0x89, 0x50]).write(to: fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        store.entries = [
            ClipboardEntry(kind: .image, imageFileName: fileName, timestamp: Date().addingTimeInterval(-7200)),
        ]
        store.pruneExpiredEntries(setting: "1h")

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }
}
