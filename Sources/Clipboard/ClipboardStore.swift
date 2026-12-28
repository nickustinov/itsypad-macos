import Cocoa
import ImageIO
import UniformTypeIdentifiers

enum ClipboardContentKind: String, Codable {
    case text
    case image
}

struct ClipboardEntry: Identifiable, Codable, Equatable {
    let id: UUID
    let kind: ClipboardContentKind
    let text: String?
    let imageFileName: String?
    let timestamp: Date

    init(
        id: UUID = UUID(),
        kind: ClipboardContentKind = .text,
        text: String? = nil,
        imageFileName: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.imageFileName = imageFileName
        self.timestamp = timestamp
    }
}

class ClipboardStore {
    static let shared = ClipboardStore(cloud: CloudSyncEngine.shared)
    private let cloud: CloudChangeRecorder?

    var entries: [ClipboardEntry] = []
    private(set) var pins: [ClipboardEntry] = []
    private let pinsFile: JSONFile<[ClipboardEntry]>

    private var timer: Timer?
    private var lastChangeCount: Int
    private var lastApplication: String?
    private var captureGeneration = 0
    private var pendingCount = 0
    private(set) var pendingCapture: Task<Void, Never>?
    private var saveDebounceWork: DispatchWorkItem?
    private var lastPruneDate: Date = .distantPast
    private let historyFile: JSONFile<[ClipboardEntry]>
    let imagesDirectory: URL

    static let didChangeNotification = Notification.Name("clipboardStoreDidChange")
    static let clipboardTabSelectedNotification = Notification.Name("clipboardTabSelected")

    // Markers apps put on copies that shouldn't be kept, such as passwords – see nspasteboard.org
    private static let unrecordedTypes = [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
    ]

    private let maxEntries = 1000
    private var kvsMigration: KVSMigration?

    init(storageURL: URL? = nil, imagesDirectory: URL? = nil, cloud: CloudChangeRecorder? = nil) {
        self.cloud = cloud
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let itsypadDir = appSupport.appendingPathComponent("Itsypad")
        try? FileManager.default.createDirectory(at: itsypadDir, withIntermediateDirectories: true)

        let url = storageURL ?? itsypadDir.appendingPathComponent("clipboard.json")
        historyFile = JSONFile(url)
        pinsFile = JSONFile(url.appendingPathExtension("pins"))

        if let imagesDirectory {
            self.imagesDirectory = imagesDirectory
        } else {
            self.imagesDirectory = itsypadDir.appendingPathComponent("clipboard-images")
        }

        try? FileManager.default.createDirectory(at: self.imagesDirectory, withIntermediateDirectories: true)

        lastChangeCount = storageURL == nil ? NSPasteboard.general.changeCount : -1
        if storageURL == nil {
            ClipboardStore.migrateLegacyData(to: url, imagesDir: self.imagesDirectory)
        }
        entries = historyFile.restore() ?? []
        pins = pinsFile.restore() ?? []
        guard storageURL == nil else { return }
        kvsMigration = KVSMigration(flagKey: "kvsClipboardMigrated", key: "clipboard",
                                    deletedKey: "deletedClipboardIDs") { [weak self] data in
            guard let self else { throw CancellationError() }
            try self.importKVSClipboard(data)
        }
    }

    // MARK: - Monitoring

    func startMonitoring() {
        // Called on every settings change – invalidate the previous timer or
        // each call leaks another poller that keeps recording clipboard
        // history even after monitoring is turned off
        if timer == nil {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationActivated),
                name: NSWorkspace.didActivateApplicationNotification, object: nil)
        }
        timer?.invalidate()
        lastChangeCount = NSPasteboard.general.changeCount
        lastApplication = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        pruneExpiredEntries()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.checkPasteboard()
        }
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        cancelCaptures()
        saveEntries()
    }

    @objc private func applicationActivated(_ notification: Notification) {
        let current = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let settings = SettingsStore.shared
        guard !settings.clipboardExcludedApps.isEmpty else { return }
        poll(.general, frontmost: current?.bundleIdentifier, excludedApps: settings.clipboardExcludedApps,
             limit: settings.clipboardMaxMB * 1_000_000)
    }

    private func checkPasteboard() {
        if Date().timeIntervalSince(lastPruneDate) >= 900 {
            lastPruneDate = Date()
            pruneExpiredEntries()
        }

        let settings = SettingsStore.shared
        poll(.general, frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
             excludedApps: settings.clipboardExcludedApps, limit: settings.clipboardMaxMB * 1_000_000)
    }

    func poll(_ pasteboard: NSPasteboard, frontmost: String?, excludedApps: [String], limit: Int = 0) {
        let previous = lastApplication
        lastApplication = frontmost
        let currentCount = pasteboard.changeCount
        guard currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        // A copy followed by an app switch can land between timer ticks.
        // For unmarked copies, reject an ambiguous change across either
        // boundary of an excluded app before reading the pasteboard body.
        let source = pasteboard.string(forType: .init("org.nspasteboard.source")) ?? ""
        if source.isEmpty, let previous, excludedApps.contains(previous) { return }
        guard currentCount == pasteboard.changeCount else { return }
        record(pasteboard, source: source.isEmpty ? frontmost : source, excludedApps: excludedApps, limit: limit)
    }

    /// Adds what's on the pasteboard to the history, unless the app it came from asks for it not to be kept.
    func record(_ pasteboard: NSPasteboard, source: String? = nil, excludedApps: [String] = [], limit: Int = 0) {
        let count = pasteboard.changeCount
        if let source, excludedApps.contains(source) { return }
        guard pasteboard.availableType(from: Self.unrecordedTypes) == nil else { return }

        // Snapshot the bytes while the pasteboard still belongs to this copy.
        // Common image types never pass through an uncompressed NSImage on main.
        let image = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
            ?? NSImage(pasteboard: pasteboard)?.tiffRepresentation
        let text = image == nil ? pasteboard.string(forType: .string) : nil
        guard count == pasteboard.changeCount else { return }
        if image == nil {
            guard let text, limit <= 0 || text.utf8.count <= limit,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if pendingCapture == nil {
                if entries.first?.text != text { insertEntry(ClipboardEntry(text: text)) }
                return
            }
        }

        // Preserve copy order even when a large screenshot is followed by
        // text. Consecutive images compare against the last committed entry.
        let previous = pendingCapture
        let generation = captureGeneration
        let timestamp = Date()
        pendingCount += 1
        pendingCapture = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, generation == self.captureGeneration else { return }
            defer {
                if generation == self.captureGeneration {
                    self.pendingCount -= 1
                    if self.pendingCount == 0 { self.pendingCapture = nil }
                }
            }
            if let image {
                let folder = self.imagesDirectory
                var candidates = self.pins.compactMap(\.imageFileName)
                if let name = self.entries.first?.imageFileName { candidates.append(name) }
                let filename = await Task.detached(priority: .utility) { [candidates] in
                    Self.saveImage(image, in: folder, comparing: candidates, limit: limit)
                }.value
                if let filename {
                    guard generation == self.captureGeneration else {
                        try? FileManager.default.removeItem(at: folder.appendingPathComponent(filename))
                        return
                    }
                    self.insertEntry(ClipboardEntry(kind: .image, imageFileName: filename, timestamp: timestamp))
                }
            } else if let text, self.entries.first?.text != text {
                self.insertEntry(ClipboardEntry(text: text, timestamp: timestamp))
            }
        }
    }

    private static func saveImage(_ data: Data, in folder: URL, comparing names: [String], limit: Int) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let png: Data
        if CGImageSourceGetType(source) as String? == UTType.png.identifier {
            png = data
        } else {
            let buffer = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImageFromSource(destination, source, 0, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
            png = buffer as Data
        }
        guard limit <= 0 || png.count <= limit else { return nil }
        for name in names {
            let url = folder.appendingPathComponent(name)
            guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == png.count else { continue }
            if (try? Data(contentsOf: url, options: .mappedIfSafe)) == png { return nil }
        }
        let name = UUID().uuidString + ".png"
        do {
            try png.write(to: folder.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            NSLog("Failed to save clipboard image: \(error)")
            return nil
        }
    }

    private func cancelCaptures() {
        captureGeneration += 1
        pendingCount = 0
        pendingCapture = nil
    }

    private func insertEntry(_ entry: ClipboardEntry) {
        entries.insert(entry, at: 0)

        // FIFO eviction – also delete synced records or CloudKit grows forever
        while entries.count > maxEntries {
            let evicted = entries.removeLast()
            if evicted.kind == .text {
                cloud?.recordDeleted(evicted.id)
            }
            cleanupImageFile(for: evicted)
        }

        if entry.kind == .text {
            cloud?.recordChanged(entry.id)
        }

        scheduleSave()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    // MARK: - Actions

    // Pins have independent IDs and image files. Only entries participate in
    // CloudKit, retention, and Clear history. Commit the local index atomically.
    private func savePins(_ updated: [ClipboardEntry]) throws {
        try pinsFile.write(updated)
        pins = updated
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func isPinned(_ id: UUID) -> Bool {
        pins.contains { $0.id == id }
    }

    func togglePin(_ entry: ClipboardEntry) throws {
        if isPinned(entry.id) {
            try savePins(pins.filter { $0.id != entry.id })
            cleanupImageFile(for: entry)
            return
        }
        guard entries.contains(where: { $0.id == entry.id }) else { return }
        var imageName: String?
        if let name = entry.imageFileName {
            guard !pins.contains(where: { $0.imageFileName == "pin-" + name }) else { return }
            let copy = "pin-" + name
            try FileManager.default.copyItem(at: imagesDirectory.appendingPathComponent(name),
                                             to: imagesDirectory.appendingPathComponent(copy))
            imageName = copy
        } else if pins.contains(where: { $0.text == entry.text }) { return }
        let pin = ClipboardEntry(kind: entry.kind, text: entry.text, imageFileName: imageName, timestamp: entry.timestamp)
        do {
            try savePins([pin] + pins)
        } catch {
            cleanupImageFile(for: pin)
            throw error
        }
    }

    func copyToClipboard(_ entry: ClipboardEntry, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()

        switch entry.kind {
        case .text:
            if let text = entry.text {
                pasteboard.setString(text, forType: .string)
            }
        case .image:
            if let fileName = entry.imageFileName {
                let fileURL = imagesDirectory.appendingPathComponent(fileName)
                if let data = try? Data(contentsOf: fileURL) {
                    pasteboard.setData(data, forType: .png)
                }
            }
        }

        if pasteboard.name == .general { lastChangeCount = pasteboard.changeCount }
        guard !isPinned(entry.id) else { return }

        // Re-add as newest entry if this isn't already the most recent,
        // so iCloud sync picks it up as the latest across devices.
        let alreadyFirst: Bool
        if let first = entries.first, first.kind == entry.kind {
            switch entry.kind {
            case .text: alreadyFirst = first.text == entry.text
            case .image: alreadyFirst = first.imageFileName == entry.imageFileName
            }
        } else {
            alreadyFirst = false
        }
        if !alreadyFirst {
            let copy = ClipboardEntry(
                kind: entry.kind,
                text: entry.text,
                imageFileName: entry.imageFileName
            )
            insertEntry(copy)
        }
    }

    func clearAll() {
        cancelCaptures()
        // Remove from the array first – cleanupImageFile skips files that a
        // surviving entry still references
        let removed = entries
        entries.removeAll()
        for entry in removed {
            if entry.kind == .text {
                cloud?.recordDeleted(entry.id)
            }
            cleanupImageFile(for: entry)
        }
        scheduleSave()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func deleteEntry(id: UUID) {
        guard !isPinned(id) else { return }
        if let index = entries.firstIndex(where: { $0.id == id }) {
            let entry = entries.remove(at: index)
            cleanupImageFile(for: entry)
        }
        cloud?.recordDeleted(id)
        scheduleSave()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func search(query: String, imagesOnly: Bool = false, pinnedOnly: Bool = false) -> [ClipboardEntry] {
        var sourceEntries = pins
        if !pinnedOnly {
            let texts = Set(pins.compactMap(\.text))
            let images = Set(pins.compactMap(\.imageFileName))
            sourceEntries += entries.filter { item in
                if let text = item.text { return texts.isEmpty || !texts.contains(text) }
                if let name = item.imageFileName { return !images.contains("pin-" + name) }
                return true
            }
        }
        if imagesOnly { sourceEntries.removeAll { $0.kind != .image } }
        guard !query.isEmpty else { return sourceEntries }
        return sourceEntries.filter { entry in
            switch entry.kind {
            case .text:
                return entry.text?.localizedCaseInsensitiveContains(query) ?? false
            case .image:
                // Image entries do not currently store OCR text or filename metadata.
                // The only searchable token for them is the generic "image" label.
                return "image".localizedCaseInsensitiveContains(query)
            }
        }
    }

    // MARK: - Auto-delete

    static func autoDeleteInterval(for setting: String) -> TimeInterval? {
        switch setting {
        case "1h": return 3600
        case "12h": return 43200
        case "1d": return 86400
        case "7d": return 604800
        case "14d": return 1209600
        case "30d": return 2592000
        default: return nil
        }
    }

    func pruneExpiredEntries(setting: String? = nil) {
        let autoDelete = setting ?? SettingsStore.shared.clipboardAutoDelete
        guard let interval = Self.autoDeleteInterval(for: autoDelete) else { return }

        let cutoff = Date().addingTimeInterval(-interval)
        let expired = entries.filter { $0.timestamp < cutoff }
        guard !expired.isEmpty else { return }

        entries.removeAll { $0.timestamp < cutoff }
        for entry in expired {
            cleanupImageFile(for: entry)
            if entry.kind == .text {
                cloud?.recordDeleted(entry.id)
            }
        }
        saveEntries()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    // MARK: - Image cleanup

    func cleanupImageFile(for entry: ClipboardEntry) {
        guard entry.kind == .image, let fileName = entry.imageFileName else { return }
        // Re-copied image entries share the file – only delete it once no
        // surviving entry references it, or the remaining card renders blank
        guard !entries.contains(where: { $0.imageFileName == fileName }) else { return }
        let fileURL = imagesDirectory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - Cloud sync

    func applyCloudClipboardEntry(_ data: CloudClipboardRecord) {
        // Skip if this entry already exists locally (by UUID or identical text)
        guard !entries.contains(where: { $0.id == data.id }) else { return }
        guard !entries.contains(where: { $0.text == data.text }) else { return }

        let entry = ClipboardEntry(
            id: data.id,
            kind: .text,
            text: data.text,
            timestamp: data.timestamp
        )
        // Insert in chronological position (entries are sorted newest-first)
        let insertIndex = entries.firstIndex(where: { $0.timestamp < entry.timestamp }) ?? entries.endIndex
        entries.insert(entry, at: insertIndex)

        // Evict if over maxEntries
        while entries.count > maxEntries {
            let evicted = entries.removeLast()
            cleanupImageFile(for: evicted)
        }

        scheduleSave()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func removeCloudClipboardEntry(id: UUID) {
        guard entries.contains(where: { $0.id == id }) else { return }
        if let index = entries.firstIndex(where: { $0.id == id }) {
            let entry = entries.remove(at: index)
            cleanupImageFile(for: entry)
        }
        scheduleSave()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    // MARK: - KVS migration (v1.6.0 iCloud sync → App Store)

    // The original struct was called ClipboardCloudEntry and was deleted in the
    // CloudKit migration (commit ddaf107). We need it back to decode KVS payloads.
    private struct LegacyCloudClipboardEntry: Codable {
        let id: UUID
        let text: String
        let timestamp: Date
    }

    func importKVSClipboard(_ data: Data) throws {
        let legacy = try JSONDecoder().decode([LegacyCloudClipboardEntry].self, from: data)
        guard !legacy.isEmpty else { return }
        var ids = Set(entries.map(\.id))
        var texts = Set(entries.compactMap(\.text))
        var merged = entries
        for item in legacy {
            // Universal Clipboard can create identical text under different IDs.
            guard ids.insert(item.id).inserted, texts.insert(item.text).inserted else { continue }
            merged.append(ClipboardEntry(id: item.id, text: item.text, timestamp: item.timestamp))
        }
        merged.sort { $0.timestamp > $1.timestamp }
        let retained = Array(merged.prefix(maxEntries))
        try historyFile.write(retained)
        let existing = Set(entries.map(\.id))
        entries = retained
        for entry in retained where !existing.contains(entry.id) { cloud?.recordChanged(entry.id) }
        for entry in merged.dropFirst(maxEntries) {
            if entry.kind == .text && existing.contains(entry.id) { cloud?.recordDeleted(entry.id) }
            cleanupImageFile(for: entry)
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    // MARK: - Legacy data migration (non-sandboxed → sandboxed path)
    //
    // Same situation as TabStore.migrateLegacyData – see detailed comment there.
    //
    // Migrates clipboard.json and the clipboard-images/ directory from the old
    // non-sandboxed path (~/Library/Application Support/Itsypad/) into the
    // sandboxed container. Only works in the direct-download build which has the
    // temporary-exception entitlement for the old path. The App Store build can't
    // reach these files – clipboard recovery for App Store users coming from ≤1.6.0
    // is handled by the KVS migration above (text entries only; images were never
    // synced via KVS due to the 1MB size limit).

    private static func migrateLegacyData(to sandboxedURL: URL, imagesDir: URL) {
        guard let pw = getpwuid(getuid()), let home = pw.pointee.pw_dir else { return }
        let realHome = String(cString: home)
        migrateLegacyData(from: URL(fileURLWithPath: "\(realHome)/Library/Application Support/Itsypad"),
                          to: sandboxedURL, imagesDir: imagesDir)
    }

    static func migrateLegacyData(from legacyDirectory: URL, to sandboxedURL: URL, imagesDir: URL) {
        let fm = FileManager.default
        let oldFile = legacyDirectory.appendingPathComponent("clipboard.json")
        let oldImages = legacyDirectory.appendingPathComponent("clipboard-images")
        guard oldFile.resolvingSymlinksInPath() != sandboxedURL.resolvingSymlinksInPath(),
              oldImages.resolvingSymlinksInPath() != imagesDir.resolvingSymlinksInPath(),
              fm.fileExists(atPath: oldFile.path) || fm.fileExists(atPath: oldImages.path) else { return }

        do {
            let legacy = try JSONFile<[ClipboardEntry]>(oldFile).readIfPresent()
            let destination = JSONFile<[ClipboardEntry]>(sandboxedURL)
            let current = try destination.readIfPresent() ?? []
            var copied: [URL] = []
            if fm.fileExists(atPath: oldImages.path) {
                try fm.createDirectory(at: imagesDir, withIntermediateDirectories: true)
                for source in try fm.contentsOfDirectory(at: oldImages, includingPropertiesForKeys: [.isRegularFileKey]) {
                    guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                    let target = imagesDir.appendingPathComponent(source.lastPathComponent)
                    if fm.fileExists(atPath: target.path) {
                        // A retry can find a file copied before a failed index write.
                        guard fm.contentsEqual(atPath: source.path, andPath: target.path) else {
                            throw CocoaError(.fileWriteFileExists)
                        }
                    } else {
                        try fm.copyItem(at: source, to: target)
                    }
                    copied.append(source)
                }
            }

            // Commit the index before removing any originals. An interrupted
            // migration can safely retry without duplicating entries.
            if let legacy {
                var ids = Set(current.map(\.id))
                let additions = legacy.filter { ids.insert($0.id).inserted }
                try destination.write((current + additions).sorted { $0.timestamp > $1.timestamp })
                try fm.removeItem(at: oldFile)
            }
            for source in copied { try fm.removeItem(at: source) }
            // Never recursively delete an unexpected or newly added file.
            _ = rmdir(oldImages.path)
        } catch {
            NSLog("[Migration] Failed to migrate clipboard history: \(error)")
        }
    }

    // MARK: - Persistence

    private func scheduleSave() {
        saveDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.saveEntries()
        }
        saveDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    func saveEntries() {
        do {
            try historyFile.write(entries)
        } catch {
            NSLog("Failed to save clipboard history: \(error)")
        }
    }
}
