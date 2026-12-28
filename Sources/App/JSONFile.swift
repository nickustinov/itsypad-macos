import Foundation

/// Session and clipboard files can contain the only copy of a user's work.
final class JSONFile<Value: Codable> {
    let url: URL
    private var needsBackup = false

    init(_ url: URL) {
        self.url = url
    }

    /// Migrations may start with an absent destination, but must stop on bad data.
    func readIfPresent() throws -> Value? {
        do {
            return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    /// On launch we can keep working with an empty store. Protect the original
    /// before the first save, even if a previous recovery copy already exists.
    func restore() -> Value? {
        do {
            return try readIfPresent()
        } catch {
            needsBackup = true
            NSLog("Could not restore \(url.lastPathComponent): \(error)")
            return nil
        }
    }

    func write(_ value: Value) throws {
        let data = try JSONEncoder().encode(value)
        if needsBackup {
            var backup = url.appendingPathExtension("bak")
            if FileManager.default.fileExists(atPath: backup.path) {
                backup = url.appendingPathExtension(UUID().uuidString).appendingPathExtension("bak")
            }
            let original: Data?
            do {
                original = try Data(contentsOf: url)
            } catch CocoaError.fileReadNoSuchFile {
                // A user may have moved the corrupt file away after launch.
                original = nil
            }
            try original?.write(to: backup, options: .withoutOverwriting)
            needsBackup = false
        }
        try data.write(to: url, options: .atomic)
    }
}
