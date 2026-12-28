import XCTest
@testable import ItsypadCore

final class KVSMigrationTests: XCTestCase {
    private let testFlagKey = "kvsTestMigrationFlag_\(UUID().uuidString)"

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: testFlagKey)
        super.tearDown()
    }

    private final class FakeKVS: NSObject, LegacyKeyValueStore {
        var values: [String: Data] = ["tabs": Data([1]), "deletedTabIDs": Data([2])]
        func data(forKey key: String) -> Data? { values[key] }
        func removeObject(forKey key: String) { values.removeValue(forKey: key) }
        func synchronize() -> Bool { true }

        func notify(_ key: String = "tabs") {
            NotificationCenter.default.post(name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                            object: self, userInfo: [NSUbiquitousKeyValueStoreChangedKeysKey: [key]])
        }
    }

    private let store = FakeKVS()

    @discardableResult
    private func migrate(_ importer: @escaping (Data) throws -> Void) -> KVSMigration {
        KVSMigration(flagKey: testFlagKey, key: "tabs", deletedKey: "deletedTabIDs", kvs: store, importData: importer)
    }

    func testSkipsWhenFlagAlreadySet() {
        UserDefaults.standard.set(true, forKey: testFlagKey)
        migrate { _ in XCTFail("Already imported") }
        XCTAssertEqual(store.values.count, 2)
    }

    func testRemovesKeysOnlyAfterImporterReturns() {
        var calls = 0
        migrate { data in
            calls += 1
            XCTAssertEqual(data, Data([1]))
            XCTAssertEqual(self.store.values.count, 2)
            XCTAssertFalse(UserDefaults.standard.bool(forKey: self.testFlagKey))
        }
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(store.values.isEmpty)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: testFlagKey))
    }

    func testImmediateFailureRetainsKeysAndAllowsRetry() {
        let before = store.values
        migrate { _ in throw CocoaError(.fileWriteOutOfSpace) }
        XCTAssertEqual(store.values, before)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: testFlagKey))
        migrate { _ in }
        XCTAssertTrue(store.values.isEmpty)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: testFlagKey))
    }

    func testDelayedFailureDoesNotMarkDone() {
        store.values.removeValue(forKey: "tabs")
        var calls = 0
        let migration = migrate { _ in
            calls += 1
            throw CocoaError(.fileWriteOutOfSpace)
        }
        withExtendedLifetime(migration) {
            store.notify("clipboard")
            XCTAssertFalse(UserDefaults.standard.bool(forKey: testFlagKey))
            store.values["tabs"] = Data([1])
            store.notify()
            store.notify()
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(store.values.count, 2)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: testFlagKey))
    }

    func testDeinitRemovesObserver() {
        store.values.removeValue(forKey: "tabs")
        var migration: KVSMigration? = migrate { _ in XCTFail("Observer leaked") }
        XCTAssertNotNil(migration)
        migration = nil
        store.values["tabs"] = Data([1])
        store.notify()
        XCTAssertEqual(store.values.count, 2)
    }
}
