import AppKit
import Bonsplit

enum MarkdownMode: String, Codable, CaseIterable {
    case source, document, split

    var title: String {
        switch self {
        case .source: return String(localized: "markdown.source", defaultValue: "Source")
        case .document: return String(localized: "markdown.document", defaultValue: "Document")
        case .split: return String(localized: "markdown.split", defaultValue: "Split")
        }
    }

    var symbol: String {
        switch self {
        case .source: return "chevron.left.forwardslash.chevron.right"
        case .document: return "doc.richtext"
        case .split: return "rectangle.split.2x1"
        }
    }
}

/// One snapshot per tab. Document edits go directly to the source text view.
/// Only updates from the source editor need a debounced trip back to WebKit.
@Observable
final class MarkdownPage {
    var source: String
    var folder: URL?
    var mode: MarkdownMode
    var returnMode: MarkdownMode = .source
    @ObservationIgnored var anchor = 0
    @ObservationIgnored var reveal: ((Int) -> Void)?
    @ObservationIgnored var pending: DispatchWorkItem?

    init(source: String, fileURL: URL?, mode: MarkdownMode) {
        self.source = source
        self.folder = fileURL?.deletingLastPathComponent()
        self.mode = mode
    }

    func update(source: String, fileURL: URL?) {
        pending?.cancel()
        pending = nil
        self.source = source
        folder = fileURL?.deletingLastPathComponent()
    }

    deinit { pending?.cancel() }
}

@Observable
final class MarkdownPreviewManager {
    private var pages: [TabID: MarkdownPage] = [:]

    func page(for id: TabID) -> MarkdownPage? { pages[id] }
    func mode(for id: TabID) -> MarkdownMode { pages[id]?.mode ?? .source }

    func setMode(_ mode: MarkdownMode, for id: TabID, content: String = "", fileURL: URL? = nil) {
        guard mode != .source else {
            removeTab(id)
            return
        }
        let previous = self.mode(for: id)
        let page = pages[id] ?? MarkdownPage(source: content, fileURL: fileURL, mode: mode)
        if mode == .split && previous != .split { page.returnMode = previous }
        page.mode = mode
        page.update(source: content, fileURL: fileURL)
        pages[id] = page
    }

    func splitTarget(for id: TabID) -> MarkdownMode {
        guard let page = pages[id], page.mode == .split else { return .split }
        return page.returnMode
    }

    func scheduleUpdate(for id: TabID, content: String, fileURL: URL?) {
        guard let page = pages[id] else { return }
        page.pending?.cancel()
        let work = DispatchWorkItem { [weak page] in
            page?.update(source: content, fileURL: fileURL)
        }
        page.pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    func removeTab(_ id: TabID) {
        pages.removeValue(forKey: id)?.pending?.cancel()
    }

    func exitIfNotMarkdown(for id: TabID, language: String) {
        if language != "markdown" { removeTab(id) }
    }
}

struct MarkdownEdit {
    let location: Int
    let removed: String
    let replacement: String

    @MainActor
    func apply(to view: EditorTextView) -> Bool {
        let source = view.string as NSString
        let range = NSRange(location: location, length: removed.utf16.count)
        guard location >= 0, location <= source.length, range.length <= source.length - location,
              source.substring(with: range).utf16.elementsEqual(removed.utf16),
              view.shouldChangeText(in: range, replacementString: replacement) else { return false }
        view.textStorage?.replaceCharacters(in: range, with: replacement)
        view.setSelectedRange(NSRange(location: location + replacement.utf16.count, length: 0))
        view.didChangeText()
        return true
    }
}
