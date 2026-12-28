import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct MarkdownPreviewView: NSViewRepresentable {
    let page: MarkdownPage
    let textView: EditorTextView
    let theme: EditorTheme
    let showSource: (Int) -> Void
    @ObservedObject private var settings = SettingsStore.shared

    func makeCoordinator() -> Coordinator { Coordinator(page: page, textView: textView, showSource: showSource) }

    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.makeWebView()
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        webView.window?.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        context.coordinator.update(source: page.source, folder: page.folder, theme: theme,
            syntax: settings.syntaxTheme, width: settings.focusMode ? settings.focusWidth : settings.markdownWidth,
            fontSize: settings.editorFontSize, breaks: settings.markdownBreaks, focus: settings.focusMode,
            indent: settings.indentString, tabWidth: settings.tabWidth)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private weak var webView: WKWebView?
        private let page: MarkdownPage
        private let textView: EditorTextView
        private let pasteboard: NSPasteboard
        private let showSource: (Int) -> Void
        var presentMenu: (NSMenu, NSPoint, WKWebView) -> Void = { menu, point, view in
            menu.popUp(positioning: nil, at: point, in: view)
        }
        private let images = MarkdownImages()
        private var ready = false
        private var retrying = false
        private var generation = 0
        private var displayed: String?
        private var style = ""
        private var breaks = false
        private var indent = "    "
        private var tabWidth = 4
        private var syncingScroll = false
        private var lastSourceOffset = 0
        private var undoSelection: [String: Int]?

        init(page: MarkdownPage, textView: EditorTextView, pasteboard: NSPasteboard = .general,
             showSource: @escaping (Int) -> Void = { _ in }) {
            self.page = page
            self.textView = textView
            self.pasteboard = pasteboard
            self.showSource = showSource
        }

        func makeWebView() -> WKWebView {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.defaultWebpagePreferences.allowsContentJavaScript = false
            config.userContentController.addUserScript(WKUserScript(source: MarkdownRenderer.script,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
            config.userContentController.add(self, contentWorld: .defaultClient, name: "itsypad")
            images.folder = page.folder
            config.setURLSchemeHandler(images, forURLScheme: "itsypad-image")
            let view = MarkdownWebView(frame: .zero, configuration: config)
            view.sourceView = textView
            if page.mode == .document {
                textView.onMarkdownUndo = { [weak self] in self?.undoSelection = $0 }
                for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                    NotificationCenter.default.addObserver(self, selector: #selector(historyChanged),
                                                           name: name, object: textView.undoManager)
                }
                view.registerForDraggedTypes([.fileURL])
                view.dropImages = { [weak self] urls, point in
                    self?.dropImages(urls, at: point)
                }
            }
            view.navigationDelegate = self
            view.setValue(false, forKey: "drawsBackground")
            view.allowsMagnification = true
            webView = view
            page.reveal = { [weak self] offset in
                guard let self, self.ready else { return }
                self.run("markdownDocument.reveal(offset)", ["offset": offset])
                self.webView?.window?.makeFirstResponder(self.webView)
            }
            if page.mode == .split, let clip = textView.enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(sourceScrolled),
                    name: NSView.boundsDidChangeNotification, object: clip)
            }
            view.loadHTMLString(MarkdownRenderer.html(), baseURL: nil)
            return view
        }

        func stop() {
            ready = false
            webView?.configuration.userContentController.removeScriptMessageHandler(forName: "itsypad", contentWorld: .defaultClient)
            webView?.navigationDelegate = nil
            NotificationCenter.default.removeObserver(self)
        }

        func update(source: String, folder: URL?, theme: EditorTheme, syntax: String, width: Int,
                    fontSize: Double, breaks: Bool, focus: Bool = false, indent: String = "    ", tabWidth: Int = 4) {
            var css = MarkdownRenderer().themeCSS(theme, syntax: syntax, width: width, fontSize: fontSize)
            if focus {
                css += """
                aside, #outline, nav { display: none !important }
                main { padding-top: 2em !important }
                """
            }
            if style != css || self.breaks != breaks || self.indent != indent || self.tabWidth != tabWidth {
                style = css
                self.indent = indent
                self.tabWidth = tabWidth
                self.breaks = breaks
                if ready { configure() }
            }
            if images.folder != folder {
                images.folder = folder
                displayed = nil
            }
            // A debounced source update may already have been superseded by typing.
            if ready, displayed?.utf16.elementsEqual(source.utf16) != true,
               textView.string.utf16.elementsEqual(source.utf16) {
                loadSource()
            }
        }

        private func run(_ code: String, _ arguments: [String: Any]) {
            webView?.callAsyncJavaScript(code, arguments: arguments, in: nil, in: .defaultClient) { result in
                if case .failure(let error) = result { NSLog("Markdown: %@", error.localizedDescription) }
            }
        }

        private func configure() {
            let options: [String: Any] = ["labels": MarkdownRenderer.labels, "css": style,
                                          "indent": indent, "tabWidth": tabWidth,
                                          "breaks": breaks, "editable": page.mode == .document]
            run("markdownDocument.configure(options)", ["options": options])
        }

        private func dropImages(_ urls: [URL], at point: CGPoint) {
            guard ready, let folder = images.folder, let snapshot = displayed else { return }
            let revision = generation
            webView?.callAsyncJavaScript("""
                return markdownDocument.dropOffset(x, y);
                """, arguments: ["x": point.x, "y": point.y], in: nil, in: .defaultClient) { [weak self] result in
                guard let self, case .success(let value) = result, self.ready, self.generation == revision,
                      let offset = value as? Int, self.images.folder == folder,
                      snapshot.utf16.elementsEqual(self.textView.string.utf16) else { return }
                if MarkdownImageDrop.insert(urls, folder: folder, view: self.textView, offset: offset, block: true) {
                    self.page.anchor = offset
                    self.loadSource()
                }
            }
        }

        @objc private func historyChanged() {
            defer { undoSelection = nil }
            guard ready, page.mode == .document, let webView,
                  webView.window?.firstResponder === webView,
                  displayed?.utf16.elementsEqual(textView.string.utf16) != true else { return }
            // Handle keyboard, Edit menu and responder-chain actions before
            // the next keystroke or the debounced source update arrives.
            var position = undoSelection ?? [:]
            position["offset"] = NSMaxRange(textView.selectedRange())
            loadSource(restoring: position)
        }

        private func loadSource(restoring selection: [String: Int] = [:]) {
            let source = textView.string
            displayed = source
            generation += 1
            run("markdownDocument.load(source, revision, anchor, selection)",
                ["source": source, "revision": generation, "anchor": page.anchor, "selection": selection])
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            retrying = false
            ready = true
            configure()
            loadSource()
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            ready = false
            guard !retrying else { return }
            retrying = true
            webView.loadHTMLString(MarkdownRenderer.html(), baseURL: nil)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            if action.navigationType == .linkActivated, let url,
               ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(url?.absoluteString == "about:blank" ? .allow : .cancel)
        }

        @objc private func sourceScrolled() {
            guard ready, !syncingScroll, textView.window != nil else { return }
            let offset = textView.visibleSourceOffset
            guard lastSourceOffset != offset else { return }
            lastSourceOffset = offset
            page.anchor = offset
            run("markdownDocument.reveal(offset)", ["offset": offset])
        }

        private func scrollSource(to offset: Int, select: Bool) {
            syncingScroll = true
            defer { syncingScroll = false }
            if select {
                textView.setSelectedRange(NSRange(location: offset, length: 0))
                textView.window?.makeFirstResponder(textView)
            }
            textView.scrollToSourceOffset(offset)
            lastSourceOffset = textView.visibleSourceOffset
        }

        private struct MenuCommand {
            let generation: Int
            let id: Int
            let action: String
        }

        private func contextMenu(_ entries: [[String: Any]], id: Int) -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for entry in entries {
                guard let title = entry["title"] as? String else {
                    menu.addItem(.separator())
                    continue
                }
                let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                item.isEnabled = entry["enabled"] as? Bool ?? true
                item.state = entry["checked"] as? Bool == true ? .on : .off
                if let children = entry["items"] as? [[String: Any]] {
                    item.submenu = contextMenu(children, id: id)
                } else if let action = entry["action"] as? String {
                    item.target = self
                    item.action = #selector(performMenuCommand(_:))
                    item.representedObject = MenuCommand(generation: generation, id: id, action: action)
                }
            }
            return menu
        }

        @objc private func performMenuCommand(_ sender: NSMenuItem) {
            guard ready, let webView, let command = sender.representedObject as? MenuCommand,
                  command.generation == generation, page.mode == .document,
                  displayed?.utf16.elementsEqual(textView.string.utf16) == true else { return }
            let clipboardActions = ["cut": #selector(NSText.cut(_:)), "copy": #selector(NSText.copy(_:)),
                                    "paste": #selector(NSText.paste(_:))]
            if let selector = clipboardActions[command.action] {
                NSApp.sendAction(selector, to: webView, from: sender)
            } else {
                run("markdownDocument.contextAction(id, action)", ["id": command.id, "action": command.action])
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard ready, message.frameInfo.isMainFrame, message.webView === webView,
                  let data = message.body as? [String: Any], data["generation"] as? Int == generation,
                  let kind = data["kind"] as? String else { return }
            switch kind {
            case "edit":
                if data["separate"] as? Bool == true {
                    textView.breakUndoCoalescing()
                    // Several WebKit messages can arrive in one AppKit event.
                    // Split the automatic group at a new edit boundary, keeping
                    // one group open for the event loop to close as usual.
                    if let manager = textView.undoManager, manager.groupsByEvent, manager.groupingLevel == 1,
                       !manager.isUndoing, !manager.isRedoing {
                        manager.endUndoGrouping()
                        manager.beginUndoGrouping()
                    }
                }
                guard let location = data["start"] as? Int, let removed = data["removed"] as? String,
                      let replacement = data["text"] as? String,
                      displayed?.utf16.elementsEqual(textView.string.utf16) == true,
                      MarkdownEdit(location: location, removed: removed, replacement: replacement).apply(to: textView) else {
                    loadSource()
                    return
                }
                displayed = textView.string
                if let selection = data["selection"] as? [String: Int] {
                    textView.recordMarkdownSelection(selection)
                }
            case "undo", "redo":
                if kind == "undo" { textView.undoManager?.undo() } else { textView.undoManager?.redo() }
            case "focus":
                NotificationCenter.default.post(name: EditorTextView.didReceiveClickNotification, object: textView)
            case "inline":
                (webView as? MarkdownWebView)?.editingInline = page.mode == .document && data["enabled"] as? Bool == true
            case "linkField":
                (webView as? MarkdownWebView)?.linkUndo = data["enabled"] as? Bool == true ? UndoManager() : nil
            case "contextMenu":
                guard page.mode == .document, let webView, let items = data["items"] as? [[String: Any]],
                      let id = data["id"] as? Int, let x = data["x"] as? Double, let y = data["y"] as? Double else { return }
                let scale = webView.magnification * webView.pageZoom
                let point = NSPoint(x: x * scale, y: webView.isFlipped ? y * scale : webView.bounds.height - y * scale)
                presentMenu(contextMenu(items, id: id), point, webView)
            case "showSource":
                guard page.mode == .document, let offset = data["offset"] as? Int,
                      (0...textView.string.utf16.count).contains(offset) else { return }
                showSource(offset)
            case "anchor", "reveal":
                guard let offset = data["offset"] as? Int, (0...textView.string.utf16.count).contains(offset) else { return }
                page.anchor = offset
                if page.mode == .split { scrollSource(to: offset, select: kind == "reveal") }
            case "copy":
                guard let text = data["text"] as? String else { return }
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
            default: break
            }
        }
    }
}

private extension EditorTextView {
    // The tab owns both the text and its undo manager. A Document coordinator
    // can disappear while edits are still on the stack, so only the persistent
    // text view can be the undo target. Notify whichever view is now active.
    func recordMarkdownSelection(_ selection: [String: Int]) {
        guard let manager = undoManager, manager.groupingLevel > 0 else { return }
        manager.registerUndo(withTarget: self) { view in
            if view.undoManager?.isUndoing == true { view.onMarkdownUndo?(selection) }
            view.recordMarkdownSelection(selection)
        }
    }
}

final class MarkdownWebView: WKWebView {
    var dropImages: (([URL], CGPoint) -> Void)?

    private func imageURLs(_ sender: NSDraggingInfo) -> [URL]? {
        guard dropImages != nil, sourceView?.markdownFolder?() != nil,
              let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                  options: [.urlReadingFileURLsOnly: true]) as? [URL],
              MarkdownImageDrop.accepts(urls) else { return nil }
        return urls
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        imageURLs(sender) == nil ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        imageURLs(sender) == nil ? super.draggingUpdated(sender) : .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        imageURLs(sender) != nil || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = imageURLs(sender) else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        dropImages?(urls, documentPoint(point))
        return true
    }

    func documentPoint(_ point: CGPoint) -> CGPoint {
        let scale = magnification * pageZoom
        return CGPoint(x: point.x / scale, y: (isFlipped ? point.y : bounds.height - point.y) / scale)
    }

    weak var sourceView: EditorTextView?
    var editingInline = false
    // WebKit registers its own edits for contenteditable nodes. Those nodes
    // are temporary and the source text view already records each change.
    // The URL input is transient and has no corresponding source edits.
    var linkUndo: UndoManager?
    override var undoManager: UndoManager? { linkUndo }
    @objc func undo(_ sender: Any?) {
        if let linkUndo { linkUndo.undo() } else { sourceView?.undo(sender) }
    }
    @objc func redo(_ sender: Any?) {
        if let linkUndo { linkUndo.redo() } else { sourceView?.redo(sender) }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        let manager = linkUndo ?? sourceView?.undoManager
        if item.action == #selector(undo(_:)) { return manager?.canUndo == true }
        if item.action == #selector(redo(_:)) { return manager?.canRedo == true }
        return super.validateUserInterfaceItem(item)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // The app also uses ⌘B for its sidebar. Claim it only when the user
        // is actually editing rendered text in this view.
        if editingInline, linkUndo == nil, window?.firstResponder === self, flags == .command,
           let key = event.charactersIgnoringModifiers?.lowercased(),
           let kind = ["b": "bold", "i": "italic", "k": "link"][key] {
            callAsyncJavaScript("markdownDocument.format(kind)", arguments: ["kind": kind], in: nil, in: .defaultClient)
            return true
        }
        if window?.firstResponder === self, event.charactersIgnoringModifiers?.lowercased() == "z",
           flags == .command || flags == [.command, .shift] {
            if flags.contains(.shift) { redo(self) } else { undo(self) }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Read images from the document's own directory without writing HTML beside the file.
final class MarkdownImages: NSObject, WKURLSchemeHandler {
    var folder: URL?

    func resolve(_ url: URL) -> URL? {
        guard url.host == "local", let root = folder?.standardizedFileURL.resolvingSymlinksInPath() else { return nil }
        let file = root.appendingPathComponent(url.path).standardizedFileURL.resolvingSymlinksInPath()
        let prefix = root.path == "/" ? "/" : root.path + "/"
        guard file.path.hasPrefix(prefix), UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true
        else { return nil }
        return file
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let file = resolve(url),
              let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType,
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
