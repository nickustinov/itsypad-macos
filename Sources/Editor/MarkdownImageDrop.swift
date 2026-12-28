import AppKit
import UniformTypeIdentifiers

enum MarkdownImageDrop {
    static func accepts(_ urls: [URL]) -> Bool {
        !urls.isEmpty && urls.allSatisfy {
            $0.isFileURL && UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true
        }
    }

    private static func relative(_ url: URL, to folder: URL) -> String? {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = root == "/" ? root : root + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    /// Keep existing images in place and never overwrite another attachment.
    static func links(_ urls: [URL], in folder: URL, separator: String) throws -> String {
        guard accepts(urls) else { throw CocoaError(.fileReadUnsupportedScheme) }
        var copies: [URL] = []
        do {
            return try urls.map { url in
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw CocoaError(.fileReadInvalidFileName)
                }
                let relativePath: String
                if let path = relative(url, to: folder) {
                    relativePath = path
                } else {
                    let name = url.deletingPathExtension().lastPathComponent
                    var destination = folder.appendingPathComponent(url.lastPathComponent)
                    var counter = 2
                    while FileManager.default.fileExists(atPath: destination.path) {
                        destination = folder.appendingPathComponent("\(name) \(counter)").appendingPathExtension(url.pathExtension)
                        counter += 1
                    }
                    try FileManager.default.copyItem(at: url, to: destination)
                    copies.append(destination)
                    relativePath = destination.lastPathComponent
                }
                var allowed = CharacterSet.alphanumerics
                allowed.insert(charactersIn: "-._~/")
                guard let path = relativePath.addingPercentEncoding(withAllowedCharacters: allowed) else {
                    throw CocoaError(.fileReadInvalidFileName)
                }
                let alt = url.deletingPathExtension().lastPathComponent
                    .replacingOccurrences(of: #"([\\\[\]\x60*_<>])"#, with: #"\\$1"#, options: .regularExpression)
                    .components(separatedBy: .newlines).joined(separator: " ")
                return "![\(alt)](\(path))"
            }.joined(separator: separator)
        } catch {
            for copy in copies { try? FileManager.default.removeItem(at: copy) }
            throw error
        }
    }

    @MainActor
    static func insert(_ urls: [URL], folder: URL, view: EditorTextView, offset: Int, block: Bool) -> Bool {
        let snapshot = view.string
        guard offset >= 0, offset <= snapshot.utf16.count, !view.hasMarkedText() else { return false }
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
        var destination = folder
        if urls.contains(where: { relative($0, to: folder) == nil }) {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = false
            panel.directoryURL = folder
            panel.message = String(localized: "markdown.image.folder", defaultValue: "Choose the note’s folder to copy images there and insert relative links.")
            guard panel.runModal() == .OK, let selected = panel.url else { return false }
            guard selected.resolvingSymlinksInPath().standardizedFileURL.path == folder.resolvingSymlinksInPath().standardizedFileURL.path else {
                let alert = NSAlert()
                alert.messageText = panel.message
                alert.informativeText = folder.path
                alert.runModal()
                return false
            }
            destination = selected
        }
        let access = destination.startAccessingSecurityScopedResource()
        defer { if access { destination.stopAccessingSecurityScopedResource() } }
        guard snapshot.utf16.elementsEqual(view.string.utf16) else { return false }
        do {
            let eol = snapshot.contains("\r\n") ? "\r\n" : "\n"
            let links = try links(urls, in: destination, separator: eol + eol)
            let prefix = block && offset > 0 ? eol + eol : ""
            return MarkdownEdit(location: offset, removed: "", replacement: prefix + links).apply(to: view)
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }
}
