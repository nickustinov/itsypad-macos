import XCTest
import CloudKit
@testable import ItsypadCore

final class CloudSyncEngineTests: XCTestCase {

    final class Recorder: CloudChangeRecorder {
        var saved: [UUID] = []
        var deleted: [UUID] = []
        func recordChanged(_ id: UUID) { saved.append(id) }
        func recordDeleted(_ id: UUID) { deleted.append(id) }
    }

    func testStabilityFlushSupersedesPendingMetadata() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = CloudMetadataWriter(url: url)
        writer.save(["old": Data([1])])
        let latest = ["new": Data([2])]
        writer.save(latest, immediately: true)
        let file = JSONFile<[String: Data]>(url)
        XCTAssertEqual(try file.readIfPresent(), latest)
        try await Task.sleep(nanoseconds: 650_000_000)
        XCTAssertEqual(try file.readIfPresent(), latest)
        writer.save([:], immediately: true)
        XCTAssertEqual(try file.readIfPresent(), [:])
    }

    @MainActor
    func testStabilityImportQueuesOnlyCommittedScratchChanges() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cloud = Recorder()
        let store = TabStore(sessionURL: dir.appendingPathComponent("session.json"), cloud: cloud)
        let placeholder = TabData()
        store.tabs = [placeholder]
        cloud.saved.removeAll()
        let note = TabData(content: "Migrated")
        let payload = try JSONEncoder().encode([note, note, TabData(fileURL: dir.appendingPathComponent("local"))])
        XCTAssertThrowsError(try store.importKVSTabs(payload))
        XCTAssertTrue(cloud.saved.isEmpty)
        XCTAssertTrue(cloud.deleted.isEmpty)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try store.importKVSTabs(payload)
        try store.importKVSTabs(payload)
        XCTAssertEqual(cloud.saved, [note.id])
        XCTAssertEqual(cloud.deleted, [placeholder.id])
    }

    @MainActor
    func testStabilityServerTieBreakCannotOverwriteANewerEdit() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TabStore(sessionURL: url)
        let local = TabData(content: "Local")
        store.tabs = [local]
        let record = CloudTabRecord(id: local.id, name: "Note", content: "Server", language: "plain",
                                    languageLocked: false, lastModified: local.lastModified)
        store.applyCloudTab(record)
        XCTAssertEqual(store.tabs[0].content, "Local")
        store.applyCloudTab(record, serverWonConflict: true)
        XCTAssertEqual(store.tabs[0].content, "Server")
        store.updateContent(id: local.id, content: "Newer")
        store.applyCloudTab(record, serverWonConflict: true)
        XCTAssertEqual(store.tabs[0].content, "Newer")
    }

    // MARK: - CloudTabRecord

    func testCloudTabRecordHoldsAllFields() {
        let id = UUID()
        let now = Date()
        let record = CloudTabRecord(
            id: id,
            name: "Test",
            content: "hello",
            language: "swift",
            languageLocked: true,
            lastModified: now
        )
        XCTAssertEqual(record.id, id)
        XCTAssertEqual(record.name, "Test")
        XCTAssertEqual(record.content, "hello")
        XCTAssertEqual(record.language, "swift")
        XCTAssertTrue(record.languageLocked)
        XCTAssertEqual(record.lastModified, now)
    }

    // MARK: - CloudClipboardRecord

    func testCloudClipboardRecordHoldsAllFields() {
        let id = UUID()
        let now = Date()
        let record = CloudClipboardRecord(id: id, text: "copied text", timestamp: now)
        XCTAssertEqual(record.id, id)
        XCTAssertEqual(record.text, "copied text")
        XCTAssertEqual(record.timestamp, now)
    }

    // MARK: - RecordType raw values

    func testRecordTypeRawValues() {
        XCTAssertEqual(CloudSyncEngine.RecordType.scratchTab.rawValue, "ScratchTab")
        XCTAssertEqual(CloudSyncEngine.RecordType.clipboardEntry.rawValue, "ClipboardEntry")
    }
}
