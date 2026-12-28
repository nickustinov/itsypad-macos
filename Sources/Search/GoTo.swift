import Foundation
import JavaScriptCore

struct GoToResult: Equatable, Sendable {
    enum Target: Equatable, Sendable {
        case tab(UUID)
        case file(URL)
        case heading(UUID, Int)
        case line(UUID, Int)
        case match(UUID, NSRange)
    }

    let target: Target
    let name: String
    let detail: String
    let symbol: String
}

enum GoTo {
    struct Entry: Sendable {
        let result: GoToResult
        let name: String
        let path: String

        init(_ result: GoToResult) {
            self.result = result
            name = result.name.lowercased()
            path = result.detail.lowercased()
        }
    }

    static func tabs(_ tabs: [TabData], root: URL?) -> [Entry] {
        tabs.map { tab in
            let detail = tab.fileURL.map { relativePath($0, root: root) } ?? ""
            return Entry(GoToResult(target: .tab(tab.id), name: tab.name, detail: detail, symbol: "macwindow"))
        }
    }

    private static func relativePath(_ url: URL, root: URL?) -> String {
        guard let root else { return url.path }
        let base = root.standardizedFileURL.path
        let prefix = base == "/" ? "/" : base + "/"
        let path = url.standardizedFileURL.path
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    // Adapted from @TwisterMc's folder search (#128). Read names and metadata
    // only, keeping a failed subdirectory from hiding the rest of the folder.
    static func files(in root: URL, excluding open: Set<String>) -> [Entry] {
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let canonicalRoot = root.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: canonicalRoot, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { return [] }
        var entries: [Entry] = []
        for case let url as URL in enumerator {
            if Task.isCancelled { return [] }
            guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { continue }
            if !FileNode.shouldInclude(url.lastPathComponent, isHidden: false) {
                if values.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true, !open.contains(url.standardizedFileURL.path) else { continue }
            entries.append(Entry(GoToResult(target: .file(url), name: url.lastPathComponent,
                detail: relativePath(url, root: canonicalRoot), symbol: "doc")))
        }
        entries.sort { $0.path < $1.path }
        return entries
    }

    static func matches(_ query: String, tabs: [Entry], files: [Entry]) -> [GoToResult] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return tabs.map(\.result) }
        var groups = [[GoToResult]](repeating: [], count: 4)
        for entries in [tabs, files] {
            for entry in entries {
                if Task.isCancelled { return [] }
                if entry.name == key { groups[0].append(entry.result) }
                else if entry.name.hasPrefix(key) { groups[1].append(entry.result) }
                else if entry.name.contains(key) { groups[2].append(entry.result) }
                else if entry.path.contains(key) { groups[3].append(entry.result) }
            }
        }
        return groups.flatMap { $0 }
    }

    static func headings(tab: TabData) -> [GoToResult] {
        guard tab.language == "markdown", let context = JSContext() else { return [] }
        context.evaluateScript(MarkdownRenderer.engine)
        guard let items = context.objectForKeyedSubscript("markdownEngine")?
            .invokeMethod("headings", withArguments: [tab.content])?.toArray() as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let title = item["title"] as? String, !title.isEmpty,
                  let depth = item["depth"] as? Int, let offset = item["offset"] as? Int else { return nil }
            return GoToResult(target: .heading(tab.id, offset), name: title, detail: "H\(depth)", symbol: "number")
        }
    }

    static func line(_ value: String, tab: TabData) -> [GoToResult] {
        let source = tab.content as NSString
        guard let number = Int(value), number > 0, number - 1 <= source.length else { return [] }
        var offset = 0
        for _ in 1..<number {
            guard offset < source.length, !Task.isCancelled else { return [] }
            var end = 0, contentEnd = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: offset, length: 0))
            guard contentEnd < end else { return [] }
            offset = end
        }
        let range = source.lineRange(for: NSRange(location: offset, length: 0))
        let preview = source.substring(with: NSRange(location: offset, length: min(160, range.length))).trimmingCharacters(in: .whitespacesAndNewlines)
        return [GoToResult(target: .line(tab.id, offset), name: preview.isEmpty ? tab.name : preview,
                           detail: ":\(number)", symbol: "text.line.first.and.arrowtriangle.forward")]
    }
}

struct SearchQuery: Equatable, Sendable {
    enum Scope: String, CaseIterable, Sendable {
        case all = ""
        case text = ">"
        case headings = "#"
        case line = ":"
    }

    let scope: Scope
    let value: String

    init(_ input: String, scope: Scope = .all) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // An explicit Text search can look for literal Markdown such as "# Title".
        if scope == .all, let first = trimmed.first, let prefix = Scope(rawValue: String(first)) {
            self.scope = prefix
            value = trimmed.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            self.scope = scope
            value = trimmed
        }
    }
}

@MainActor
final class GoToSearch {
    var onResults: (([GoToResult], [GlobalSearchTabResult], Bool) -> Void)?
    private var indexing: Task<[GoTo.Entry], Never>?
    private var outline: Task<[GoToResult], Never>?
    private var matching: Task<Void, Never>?
    private var scanning: Task<Void, Never>?
    private var tabs: [TabData] = []
    private var entries: [GoTo.Entry] = []
    private var root: URL?
    private var current: TabData?
    private var revision = 0
    private var destinations: [GoToResult] = []
    private var groups: [GlobalSearchTabResult] = []

    func start(tabs: [TabData], current: TabData?, root: URL?) {
        stop()
        self.current = current
        self.tabs = tabs
        self.root = root
        entries = GoTo.tabs(tabs, root: root)
    }

    func stop() {
        cancelQuery()
        indexing?.cancel()
        outline?.cancel()
        indexing = nil
        outline = nil
        root = nil
        current = nil
        tabs = []
        entries = []
    }

    private func cancelQuery() {
        revision += 1
        matching?.cancel()
        scanning?.cancel()
        matching = nil
        scanning = nil
        destinations = []
        groups = []
    }

    func search(_ query: SearchQuery) {
        cancelQuery()
        let value = query.value
        if query.scope == .all {
            destinations = GoTo.matches(value, tabs: entries, files: [])
            if !value.isEmpty, let root, indexing == nil {
                let open = Set(tabs.compactMap { $0.fileURL?.standardizedFileURL.path })
                indexing = Task.detached(priority: .utility) { GoTo.files(in: root, excluding: open) }
            }
        }
        if query.scope == .headings, let current, outline == nil {
            outline = Task.detached(priority: .userInitiated) { GoTo.headings(tab: current) }
        }

        // A slow folder must never block content matches, or vice versa.
        if !value.isEmpty, query.scope == .all || query.scope == .text {
            let matchedTabs = Set(destinations.compactMap { result -> UUID? in
                if case .tab(let id) = result.target { return id }
                return nil
            })
            scanning = Task.detached(priority: .userInitiated) { [weak self, tabs, revision] in
                let groups = GlobalSearch.run(query: value, in: tabs, omittingTitleLinesFor: matchedTabs)
                await self?.publish(revision, groups: groups)
            }
        }
        switch query.scope {
        case .all:
            if !value.isEmpty, let indexing {
                matching = Task.detached(priority: .userInitiated) { [weak self, entries, revision] in
                    let files = await indexing.value
                    guard !Task.isCancelled else { return }
                    let results = GoTo.matches(value, tabs: entries, files: files)
                    await self?.publish(revision, destinations: results)
                }
            }
        case .headings:
            matching = Task.detached(priority: .userInitiated) { [weak self, outline, revision] in
                let headings = await outline?.value ?? []
                guard !Task.isCancelled else { return }
                let results = headings.filter { value.isEmpty || $0.name.localizedCaseInsensitiveContains(value) }
                await self?.publish(revision, destinations: results)
            }
        case .line:
            if let current, !value.isEmpty {
                matching = Task.detached(priority: .userInitiated) { [weak self, revision] in
                    await self?.publish(revision, destinations: GoTo.line(value, tab: current))
                }
            }
        case .text: break
        }
        publish(revision)
    }

    private func publish(_ revision: Int, destinations: [GoToResult]? = nil, groups: [GlobalSearchTabResult]? = nil) {
        guard revision == self.revision else { return }
        if let destinations {
            self.destinations = destinations
            matching = nil
        }
        if let groups {
            self.groups = groups
            scanning = nil
        }
        onResults?(self.destinations, self.groups, matching != nil || scanning != nil)
    }
}
