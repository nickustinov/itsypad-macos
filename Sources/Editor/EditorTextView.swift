import AppKit

final class EditorTextView: NSTextView {
    // Keep undo attached to the tab, even while the document view has focus.
    private let tabUndoManager = UndoManager()
    override var undoManager: UndoManager? { tabUndoManager }
    @objc func undo(_ sender: Any?) { tabUndoManager.undo() }
    @objc func redo(_ sender: Any?) { tabUndoManager.redo() }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(undo(_:)) { return tabUndoManager.canUndo }
        if menuItem.action == #selector(redo(_:)) { return tabUndoManager.canRedo }
        return super.validateMenuItem(menuItem)
    }

    static let fileDropNotification = Notification.Name("editorTextViewFileDrop")
    static let didReceiveClickNotification = Notification.Name("editorTextViewDidReceiveClick")

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var isOpaque: Bool { false }

    // Keep an offset until the source surface is attached at its new width.
    // The old layout can still belong to the previous split pane.
    var pendingMarkdownAnchor: Int?

    func restoreMarkdownAnchorIfNeeded() {
        guard let anchor = pendingMarkdownAnchor, let window else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        guard !visibleRect.isEmpty else { return }
        pendingMarkdownAnchor = nil
        scrollToSourceOffset(anchor)
    }

    var visibleSourceOffset: Int {
        guard visibleRect.minY > 0 else { return 0 }
        // scrollToSourceOffset aligns a line in text-container coordinates.
        // Hit testing takes view coordinates, including the text inset.
        let origin = textContainerOrigin
        return characterIndexForInsertion(at: NSPoint(x: origin.x, y: visibleRect.minY + origin.y + 2))
    }

    func scrollToSourceOffset(_ offset: Int) {
        guard let layout = layoutManager, let scrollView = enclosingScrollView else { return }
        var y: CGFloat = 0
        if offset > 0, !string.isEmpty {
            let index = min(offset, (string as NSString).length - 1)
            let glyph = layout.glyphIndexForCharacter(at: index)
            y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
            // After a width change TextKit may have measured only up to the
            // anchor. Lay out the destination viewport before clamping to
            // the bottom, or a narrow split can jump several paragraphs up.
            if let container = textContainer, y + visibleRect.height > bounds.height {
                let viewport = NSRect(x: 0, y: y, width: container.size.width, height: visibleRect.height)
                layout.ensureLayout(forBoundingRect: viewport, in: container)
            }
        }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: max(0, min(y, bounds.height - visibleRect.height))))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: - Current line highlight

    private var highlightView: NSView?

    func updateLineHighlight() {
        guard SettingsStore.shared.highlightCurrentLine else {
            highlightView?.isHidden = true
            return
        }

        guard let layoutManager else { return }

        let ns = string as NSString
        let sel = selectedRange()
        let location = min(sel.location, ns.length)

        var lineRect: NSRect

        if ns.length == 0 {
            lineRect = NSRect(x: 0, y: textContainerOrigin.y, width: bounds.width, height: font?.pointSize ?? 14)
        } else if location == ns.length, ns.character(at: ns.length - 1) == 0x0A {
            let extra = layoutManager.extraLineFragmentRect
            guard extra.height > 0 else { return }
            lineRect = extra
            lineRect.origin.y += textContainerOrigin.y
        } else {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            let lineGlyphRange = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            lineRect = .null
            layoutManager.enumerateLineFragments(forGlyphRange: lineGlyphRange) { fragRect, _, _, _, _ in
                lineRect = lineRect.union(fragRect)
            }
            guard !lineRect.isNull else { return }
            lineRect.origin.y += textContainerOrigin.y
        }

        lineRect.origin.x = bounds.minX
        lineRect.size.width = bounds.width

        if highlightView == nil {
            let v = NSView()
            v.wantsLayer = true
            v.layer?.backgroundColor = NSColor.selectedTextBackgroundColor.withAlphaComponent(0.12).cgColor
            addSubview(v, positioned: .below, relativeTo: nil)
            highlightView = v
        }

        highlightView?.frame = lineRect
        highlightView?.layer?.backgroundColor = NSColor.selectedTextBackgroundColor.withAlphaComponent(0.12).cgColor
        highlightView?.isHidden = false
    }

    var onTextChange: ((String) -> Void)?
    var onMarkdownUndo: (([String: Int]) -> Void)?
    var isActiveTab: Bool = true

    private var listsAllowed: Bool {
        guard let coordinator = delegate as? SyntaxHighlightCoordinator else { return true }
        let lang = coordinator.language
        return lang == "plain" || lang == "markdown"
    }

    override func mouseDown(with event: NSEvent) {
        NotificationCenter.default.post(name: Self.didReceiveClickNotification, object: self)

        // Cmd+click on a highlighted link — open in browser. A plain click
        // must fall through to normal text editing, otherwise link text can
        // never be selected or receive the cursor.
        if event.modifierFlags.contains(.command), handleLinkClick(event: event) { return }

        // Check if click lands on a checkbox region
        if listsAllowed, SettingsStore.shared.checklistsEnabled, handleCheckboxClick(event: event) { return }

        super.mouseDown(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes([.fileURL])
        updateLinkTrackingArea()
        // SwiftUI can attach a reused source view after the selection update.
        if window != nil, pendingMarkdownAnchor != nil {
            DispatchQueue.main.async { [weak self] in self?.restoreMarkdownAnchorIfNeeded() }
        }
    }

    // MARK: - Link hover cursor

    private var linkTrackingArea: NSTrackingArea?

    private func updateLinkTrackingArea() {
        if let existing = linkTrackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        linkTrackingArea = area
    }

    private func isOverLink(at point: NSPoint) -> Bool {
        guard SettingsStore.shared.clickableLinks else { return false }
        let charIndex = characterIndexForInsertion(at: point)
        guard let storage = textStorage, charIndex < storage.length else { return false }
        return storage.attribute(SyntaxHighlightCoordinator.linkURLKey, at: charIndex, effectiveRange: nil) != nil
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if isOverLink(at: point) {
            NSCursor.pointingHand.set()
        } else {
            super.mouseMoved(with: event)
        }
    }

    // MARK: - Word wrap

    var wrapsLines: Bool {
        get { textContainer?.widthTracksTextView ?? false }
        set {
            guard newValue != wrapsLines,
                  let textContainer,
                  let scrollView = enclosingScrollView else { return }

            let visibleRange = self.visibleRange

            scrollView.hasHorizontalScroller = !newValue
            isHorizontallyResizable = !newValue

            if newValue {
                let clipWidth = scrollView.contentView.bounds.width
                frame.size.width = clipWidth
                textContainer.size.width = clipWidth
                textContainer.widthTracksTextView = true
            } else {
                textContainer.widthTracksTextView = false
                textContainer.size = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            }

            // Reset horizontal scroll and force layout recalculation
            let clipOrigin = scrollView.contentView.bounds.origin
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: clipOrigin.y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            needsLayout = true
            needsDisplay = true

            if let visibleRange {
                scrollRangeToVisible(visibleRange)
            }
        }
    }

    private var visibleRange: NSRange? {
        guard let layoutManager, let textContainer else { return nil }
        let visibleRect = self.visibleRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        let glyphRange = layoutManager.glyphRange(forBoundingRectWithoutAdditionalLayout: visibleRect, in: textContainer)
        return layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
    }

    // MARK: - File drop from Finder

    var markdownFolder: (() -> URL?)?

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard isFileURLDrag(sender) else { return [] }
        return .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isFileURLDrag(sender) else { return false }
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL] ?? []
        if MarkdownImageDrop.accepts(urls), let folder = markdownFolder?() {
            let point = convert(sender.draggingLocation, from: nil)
            let offset = characterIndexForInsertion(at: point)
            return MarkdownImageDrop.insert(urls, folder: folder, view: self, offset: offset, block: false)
        }
        if !urls.isEmpty {
            NotificationCenter.default.post(name: Self.fileDropNotification, object: nil, userInfo: ["urls": urls])
        }
        return !urls.isEmpty
    }

    private func isFileURLDrag(_ sender: any NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ])
    }

    // MARK: - Layout fix for word-wrapped lines

    override func didChangeText() {
        super.didChangeText()
        if wrapsLines, let layoutManager, let textContainer {
            let t0 = CFAbsoluteTimeGetCurrent()
            // Only force layout for visible region — full-document ensureLayout is O(n) and blocks the main thread
            let visibleRect = self.visibleRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
            let glyphRange = layoutManager.glyphRange(forBoundingRectWithoutAdditionalLayout: visibleRect, in: textContainer)
            let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            // Extend slightly past visible to avoid flicker during fast scrolling
            let end = min(charRange.location + charRange.length + 2000, (string as NSString).length)
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: charRange.location, length: end - charRange.location))
            // Invalidate from the top of the visible region downward so deleted-line
            // ghost pixels are cleared without a full-view repaint.
            let dirtyRect = NSRect(x: bounds.minX, y: visibleRect.minY + textContainerOrigin.y,
                                   width: bounds.width, height: bounds.maxY - (visibleRect.minY + textContainerOrigin.y))
            setNeedsDisplay(dirtyRect)
            let elapsed = (CFAbsoluteTimeGetCurrent() - t0) * 1000
            if elapsed > 4 {
                NSLog("[Perf] didChangeText ensureLayout: %.1fms (range %d-%d of %d)", elapsed, charRange.location, end, (string as NSString).length)
            }
        }
    }

    // MARK: - Typing helpers

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        guard let s = insertString as? String else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }

        // Auto-indent on newline (list-aware)
        if s == "\n" {
            let ns = (string as NSString)
            let sel = selectedRange()
            let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
            let currentLine = ns.substring(with: NSRange(
                location: lineRange.location,
                length: max(0, sel.location - lineRange.location)
            ))

            if listsAllowed, let match = ListHelper.parseLine(currentLine), ListHelper.isKindEnabled(match.kind) {
                if sel.length == 0 && ListHelper.isEmptyItem(currentLine, match: match) {
                    // Empty list item — remove prefix, exit list mode
                    let prefixRange = NSRange(location: lineRange.location, length: currentLine.utf16.count)
                    if shouldChangeText(in: prefixRange, replacementString: "") {
                        textStorage?.replaceCharacters(in: prefixRange, with: "")
                        didChangeText()
                        setSelectedRange(NSRange(location: lineRange.location, length: 0))
                    }
                } else {
                    // Continue list with next prefix
                    let next = ListHelper.nextPrefix(for: match)
                    super.insertText(ns.preferredLineEnding(at: sel.location) + next, replacementRange: replacementRange)
                }
                return
            }

            let indent = currentLine.prefix { $0 == " " || $0 == "\t" }
            super.insertText(ns.preferredLineEnding(at: sel.location) + indent, replacementRange: replacementRange)
            return
        }

        // Tab key — indent selection or indent list line
        if s == "\t" {
            let sel = selectedRange()
            if sel.length > 0 {
                shiftSelectedLines(outdent: false)
                return
            }
            // On a list line, indent the whole line instead of inserting a tab
            let ns = string as NSString
            let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
            let cleanLine = ns.lineParts(lineRange).body
            if listsAllowed, let listMatch = ListHelper.parseLine(cleanLine), ListHelper.isKindEnabled(listMatch.kind) {
                let indent = SettingsStore.shared.indentString
                if case .ordered(let n) = listMatch.kind, n != 1 {
                    // Indent and reset number to 1 (new sub-list)
                    let numStr = "\(n)"
                    let prefixLen = listMatch.indent.count + numStr.count
                    let replaceRange = NSRange(location: lineRange.location, length: prefixLen)
                    let replacement = listMatch.indent + indent + "1"
                    if shouldChangeText(in: replaceRange, replacementString: replacement) {
                        textStorage?.replaceCharacters(in: replaceRange, with: replacement)
                        didChangeText()
                        setSelectedRange(NSRange(location: sel.location + replacement.count - prefixLen, length: 0))
                    }
                } else {
                    let insertRange = NSRange(location: lineRange.location, length: 0)
                    if shouldChangeText(in: insertRange, replacementString: indent) {
                        textStorage?.replaceCharacters(in: insertRange, with: indent)
                        didChangeText()
                        setSelectedRange(NSRange(location: sel.location + indent.count, length: 0))
                    }
                }
                return
            }
            let store = SettingsStore.shared
            if store.indentUsingSpaces {
                let spaces = String(repeating: " ", count: store.tabWidth)
                super.insertText(spaces, replacementRange: replacementRange)
            } else {
                super.insertText("\t", replacementRange: replacementRange)
            }
            return
        }

        // Auto-close bracket pairs — only when inserting at end of line or before
        // whitespace/punctuation, so typing "(" in front of existing text doesn't
        // inject an unwanted ")".
        let pairs: [String: String] = ["(": ")", "[": "]", "{": "}"]
        if let closing = pairs[s], shouldAutoClosePair(at: selectedRange()) {
            let sel = selectedRange()
            super.insertText(s + closing, replacementRange: replacementRange)
            setSelectedRange(NSRange(location: sel.location + 1, length: 0))
            return
        }

        super.insertText(insertString, replacementRange: replacementRange)
    }

    private func shouldAutoClosePair(at sel: NSRange) -> Bool {
        if sel.length > 0 { return false }
        let ns = string as NSString
        if sel.location >= ns.length { return true }
        let next = ns.character(at: sel.location)
        guard let scalar = Unicode.Scalar(next) else { return true }
        return !CharacterSet.alphanumerics.contains(scalar) && scalar != "_"
    }

    override func deleteBackward(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length == 0, sel.location > 0 else {
            super.deleteBackward(sender)
            return
        }

        let ns = string as NSString
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let columnOffset = sel.location - lineRange.location

        // Check if cursor is at content start of a list item — remove the prefix
        let cleanLine = ns.lineParts(lineRange).body
        if listsAllowed, let match = ListHelper.parseLine(cleanLine), ListHelper.isKindEnabled(match.kind), columnOffset == match.contentStart {
            let prefixRange = NSRange(location: lineRange.location, length: match.contentStart)
            if shouldChangeText(in: prefixRange, replacementString: match.indent) {
                textStorage?.replaceCharacters(in: prefixRange, with: match.indent)
                didChangeText()
                setSelectedRange(NSRange(location: lineRange.location + match.indent.count, length: 0))
            }
            return
        }

        let store = SettingsStore.shared
        guard store.indentUsingSpaces else {
            super.deleteBackward(sender)
            return
        }

        let textBeforeCursor = ns.substring(with: NSRange(location: lineRange.location, length: columnOffset))

        // Only act if everything before cursor on this line is spaces
        guard !textBeforeCursor.isEmpty, textBeforeCursor.allSatisfy({ $0 == " " }) else {
            super.deleteBackward(sender)
            return
        }

        let width = store.tabWidth
        let toDelete = ((columnOffset - 1) % width) + 1
        let deleteRange = NSRange(location: sel.location - toDelete, length: toDelete)
        if shouldChangeText(in: deleteRange, replacementString: "") {
            textStorage?.replaceCharacters(in: deleteRange, with: "")
            didChangeText()
            setSelectedRange(NSRange(location: deleteRange.location, length: 0))
        }
    }

    // MARK: - Block indent / unindent

    override func insertBacktab(_ sender: Any?) {
        outdentLines()
    }

    func indentLines() {
        let sel = selectedRange()
        if sel.length > 0 {
            shiftSelectedLines(outdent: false)
        } else {
            indentCurrentLine()
        }
    }

    func outdentLines() {
        let sel = selectedRange()
        if sel.length > 0 {
            shiftSelectedLines(outdent: true)
        } else {
            unindentCurrentLine()
        }
    }

    private func indentCurrentLine() {
        let indent = SettingsStore.shared.indentString
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let insertRange = NSRange(location: lineRange.location, length: 0)

        if shouldChangeText(in: insertRange, replacementString: indent) {
            textStorage?.replaceCharacters(in: insertRange, with: indent)
            didChangeText()
            setSelectedRange(NSRange(location: sel.location + indent.utf16.count, length: 0))
        }
    }

    private func shiftSelectedLines(outdent: Bool) {
        let settings = SettingsStore.shared
        let indent = settings.indentString
        let ns = string as NSString
        let lineRange = ns.lineRange(for: selectedRange())
        let original = ns.substring(with: lineRange)
        var newText = ""
        // Keep each line's original terminator, including mixed LF and CRLF.
        original.enumerateSubstrings(in: original.startIndex..., options: .byLines) { _, _, range, _ in
            let line = original[range]
            if outdent {
                let count = line.first == "\t" ? 1 : line.prefix(settings.tabWidth).prefix { $0 == " " }.count
                newText += line.dropFirst(count)
            } else {
                newText += indent
                newText += line
            }
        }
        guard original != newText else { return }
        if shouldChangeText(in: lineRange, replacementString: newText) {
            textStorage?.replaceCharacters(in: lineRange, with: newText)
            didChangeText()
            setSelectedRange(NSRange(location: lineRange.location, length: newText.utf16.count))
        }
    }

    private func unindentCurrentLine() {
        let store = SettingsStore.shared
        let width = store.tabWidth
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let line = ns.substring(with: lineRange)

        let toRemove: Int
        if line.hasPrefix("\t") {
            toRemove = 1
        } else {
            let spaces = line.prefix { $0 == " " }
            toRemove = min(spaces.count, width)
        }
        guard toRemove > 0 else { return }

        let removeRange = NSRange(location: lineRange.location, length: toRemove)
        if shouldChangeText(in: removeRange, replacementString: "") {
            textStorage?.replaceCharacters(in: removeRange, with: "")
            didChangeText()
            setSelectedRange(NSRange(location: max(lineRange.location, sel.location - toRemove), length: 0))
        }
    }

    // MARK: - Fn+Up / Fn+Down: move cursor, not just scroll

    override func scrollPageDown(_ sender: Any?) {
        guard let scrollView = enclosingScrollView else { return }
        let clip = scrollView.contentView
        let pageHeight = clip.bounds.height
        let newY = min(clip.bounds.origin.y + pageHeight, frame.height - pageHeight)
        clip.scroll(to: NSPoint(x: 0, y: max(0, newY)))
        scrollView.reflectScrolledClipView(clip)
        let cursorY = clip.bounds.origin.y + textContainerOrigin.y
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: NSPoint(x: textContainerOrigin.x, y: cursorY)), length: 0))
    }

    override func scrollPageUp(_ sender: Any?) {
        guard let scrollView = enclosingScrollView else { return }
        let clip = scrollView.contentView
        let pageHeight = clip.bounds.height
        let newY = max(clip.bounds.origin.y - pageHeight, 0)
        clip.scroll(to: NSPoint(x: 0, y: newY))
        scrollView.reflectScrolledClipView(clip)
        let cursorY = clip.bounds.origin.y + textContainerOrigin.y
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: NSPoint(x: textContainerOrigin.x, y: cursorY)), length: 0))
    }

    // MARK: - Key commands

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers ?? ""

        // Some input sources deliver Shift-Tab as an ordinary insertTab:.
        if mods == .shift, event.keyCode == 48, isEditable, !hasMarkedText() {
            outdentLines()
            return
        }

        // Cmd+D — duplicate line
        if mods == .command, key == "d" {
            duplicateLine()
            return
        }

        // Cmd+Return — toggle checkbox
        if mods == .command, event.keyCode == 36, listsAllowed, SettingsStore.shared.checklistsEnabled {
            toggleCheckbox()
            return
        }

        // Cmd+Shift+L — toggle checklist
        if mods == [.command, .shift], key.lowercased() == "l", listsAllowed, SettingsStore.shared.checklistsEnabled {
            toggleChecklist()
            return
        }

        // Cmd+Option+Up — move line up
        if mods == [.command, .option], event.keyCode == 126 {
            moveLine(.up)
            return
        }

        // Cmd+Option+Down — move line down
        if mods == [.command, .option], event.keyCode == 125 {
            moveLine(.down)
            return
        }

        super.keyDown(with: event)
    }

    // MARK: - List helpers

    private func handleLinkClick(event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        let charIndex = characterIndexForInsertion(at: point)
        guard let storage = textStorage, charIndex < storage.length else { return false }

        guard let urlString = storage.attribute(SyntaxHighlightCoordinator.linkURLKey, at: charIndex, effectiveRange: nil) as? String,
              let url = URL(string: urlString) else { return false }

        NSWorkspace.shared.open(url)
        return true
    }

    private func handleCheckboxClick(event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        let charIndex = characterIndexForInsertion(at: point)
        let ns = string as NSString
        guard charIndex < ns.length else { return false }

        let lineRange = ns.lineRange(for: NSRange(location: charIndex, length: 0))
        let cleanLine = ns.lineParts(lineRange).body

        guard let match = ListHelper.parseLine(cleanLine) else { return false }
        guard match.kind == .unchecked || match.kind == .checked else { return false }

        // Check if click is in the bracket region "[ ]" or "[x]"
        let bracketStart = lineRange.location + match.contentStart - 4 // "[ ] " → bracket starts 4 chars before content
        let bracketEnd = bracketStart + 3 // 3 chars: "[", " "/" x", "]"
        guard charIndex >= bracketStart && charIndex < bracketEnd else { return false }

        let toggled = ListHelper.toggleCheckbox(in: cleanLine)
        let replaceRange = NSRange(location: lineRange.location, length: cleanLine.utf16.count)
        if shouldChangeText(in: replaceRange, replacementString: toggled) {
            textStorage?.replaceCharacters(in: replaceRange, with: toggled)
            didChangeText()
        }
        return true
    }

    private func toggleCheckbox() {
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let cleanLine = ns.lineParts(lineRange).body

        let toggled = ListHelper.toggleCheckbox(in: cleanLine)
        guard toggled != cleanLine else { return }

        let replaceRange = NSRange(location: lineRange.location, length: cleanLine.utf16.count)
        if shouldChangeText(in: replaceRange, replacementString: toggled) {
            textStorage?.replaceCharacters(in: replaceRange, with: toggled)
            didChangeText()
            let safeLoc = min(sel.location, lineRange.location + toggled.utf16.count)
            setSelectedRange(NSRange(location: safeLoc, length: 0))
        }
    }

    func toggleChecklist() {
        guard listsAllowed, SettingsStore.shared.checklistsEnabled else { return }
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: sel)

        var newText = ""
        var cursor = lineRange.location
        var selectionLength = 0
        while cursor < NSMaxRange(lineRange) {
            let range = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let line = ns.lineParts(range)
            newText += ListHelper.toggleChecklist(line: line.body)
            selectionLength = newText.utf16.count
            newText += line.ending
            cursor = NSMaxRange(range)
        }

        if shouldChangeText(in: lineRange, replacementString: newText) {
            textStorage?.replaceCharacters(in: lineRange, with: newText)
            didChangeText()
            setSelectedRange(NSRange(location: lineRange.location, length: selectionLength))
        }
    }

    func moveLine(_ direction: MoveDirection) {
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))

        guard let result = ListHelper.swapLines(string, lineRange: lineRange, direction: direction) else { return }

        let fullRange = NSRange(location: 0, length: ns.length)
        if shouldChangeText(in: fullRange, replacementString: result.newText) {
            textStorage?.replaceCharacters(in: fullRange, with: result.newText)
            didChangeText()
            let cursorOffset = sel.location - lineRange.location
            setSelectedRange(NSRange(location: result.newSelection.location + cursorOffset, length: 0))
        }
    }

    // MARK: - Duplicate line (Cmd+D)

    func duplicateLine() {
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: sel)
        let lineText = ns.substring(with: lineRange)

        let insertAt = NSMaxRange(lineRange)
        let insertion = lineText.last?.isNewline == true ? lineText : ns.preferredLineEnding(at: sel.location) + lineText

        let insertRange = NSRange(location: insertAt, length: 0)
        if shouldChangeText(in: insertRange, replacementString: insertion) {
            textStorage?.replaceCharacters(in: insertRange, with: insertion)
            didChangeText()
            let newCursorPos = sel.location + insertion.utf16.count
            setSelectedRange(NSRange(location: newCursorPos, length: sel.length))
        }
    }
}
