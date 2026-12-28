import Cocoa

// Shared scaffolding for one-shot NSUbiquitousKeyValueStore migration.
//
// Background: versions up to 1.6.0 used NSUbiquitousKeyValueStore (iCloud KVS)
// for syncing tabs and clipboard entries. In 1.8.0 we migrated to CloudKit via
// CKSyncEngine and stripped all KVS code. However, users who had KVS sync
// enabled still have data sitting in iCloud KVS.
//
// When a user switches from the direct-download version to the App Store
// version, the sandboxed build can't read the old local session.json. CloudKit
// users are fine, but KVS-era users (v1.6.0 and earlier) would lose their data.
// Both distributions share the same KVS identifier, so we can import from KVS.
//
// This class handles: check flag, synchronize KVS, try immediate import,
// register one-shot observer fallback. The actual data import logic is provided
// by the caller via the `importData` closure.
//
// This migration can be removed once we're confident no users remain on <=1.6.0.

protocol LegacyKeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    func removeObject(forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: LegacyKeyValueStore {}

final class KVSMigration {
    private var observer: NSObjectProtocol?

    /// The importer must persist the result before returning. A decoding or
    /// write failure keeps both KVS keys and allows a retry on the next launch.
    init(flagKey: String, key: String, deletedKey: String,
         kvs: LegacyKeyValueStore = NSUbiquitousKeyValueStore.default,
         importData: @escaping (Data) throws -> Void) {
        guard !UserDefaults.standard.bool(forKey: flagKey) else { return }

        func importIfAvailable() -> Bool {
            guard let data = kvs.data(forKey: key) else { return false }
            do {
                try importData(data)
                kvs.removeObject(forKey: key)
                kvs.removeObject(forKey: deletedKey)
                kvs.synchronize()
                UserDefaults.standard.set(true, forKey: flagKey)
            } catch {
                NSLog("[KVS Migration] Failed to import \(key): \(error)")
            }
            return true
        }

        kvs.synchronize()
        if importIfAvailable() { return }

        // Initial sync can arrive after launch. A failed import must not be
        // confused with an empty store when recording the migration flag.
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: kvs, queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            if let keys = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String],
               !keys.contains(key) { return }
            if let observer = self.observer {
                NotificationCenter.default.removeObserver(observer)
                self.observer = nil
            }
            guard !UserDefaults.standard.bool(forKey: flagKey) else { return }
            if !importIfAvailable() {
                UserDefaults.standard.set(true, forKey: flagKey)
            }
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
