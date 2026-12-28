import AppKit
import Observation

@Observable
class SyntaxHighlightCoordinator: NSObject, NSTextViewDelegate {
    weak var textView: EditorTextView?
    var language: String = "plain" {
        didSet {
            if language != oldValue { setLanguage(language) }
        }
    }
    var font: NSFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)

    // Shared across all coordinators — JSContext created lazily on first highlight call.
    // All access serialized via highlightQueue.
    private static let highlightJS = HighlightJS.shared
    private static let highlightQueue = DispatchQueue(label: "Itsypad.SyntaxHighlight", qos: .userInitiated)

    private(set) var theme: EditorTheme = EditorTheme.current(for: SettingsStore.shared.appearanceOverride)
    private(set) var themeBackgroundColor: NSColor = EditorTheme.current(for: SettingsStore.shared.appearanceOverride).background
    private(set) var themeIsDark: Bool = EditorTheme.current(for: SettingsStore.shared.appearanceOverride).isDark

    @ObservationIgnored private var pendingHighlight: DispatchWorkItem?
    @ObservationIgnored private var highlightGeneration = 0
    @ObservationIgnored private var lastHighlightedText: String = ""
    @ObservationIgnored private var lastLanguage: String?
    @ObservationIgnored private var lastAppearance: String?

    override init() {
        super.init()
        applyTheme()
        setLanguage(language)
    }

    func updateTheme() {
        theme = EditorTheme.current(for: SettingsStore.shared.appearanceOverride)
        applyTheme()

        // Immediately replace stale per-character background/foreground attributes
        // so the editor doesn't flash the old theme while async rehighlight runs.
        if let tv = textView, let storage = tv.textStorage {
            let len = storage.length
            if len > 0 {
                let fullRange = NSRange(location: 0, length: len)
                storage.beginEditing()
                storage.removeAttribute(.backgroundColor, range: fullRange)
                storage.addAttribute(.foregroundColor, value: theme.foreground, range: fullRange)
                storage.endEditing()
            }
        }

        lastAppearance = nil
        rehighlight()
    }

    private func applyTheme() {
        let isDark = theme.isDark
        let themeId = SettingsStore.shared.syntaxTheme
        let themeName = SyntaxThemeRegistry.cssResource(for: themeId, isDark: isDark)
        let currentFont = font

        // Cancel any queued highlight so this sync hop only ever waits for a
        // job that is already mid-flight, not a whole backlog.
        pendingHighlight?.cancel()
        Self.highlightQueue.sync {
            if Self.highlightJS.loadTheme(named: themeName) {
                NSLog("[SyntaxHighlight] Loaded theme '%@'", themeName)
            } else {
                NSLog("[SyntaxHighlight] FAILED to load theme '%@'", themeName)
            }
            Self.highlightJS.setCodeFont(currentFont)
        }

        themeBackgroundColor = Self.highlightJS.backgroundColor
        if let srgb = themeBackgroundColor.usingColorSpace(.sRGB) {
            let luminance = 0.2126 * srgb.redComponent + 0.7152 * srgb.greenComponent + 0.0722 * srgb.blueComponent
            themeIsDark = luminance < 0.5
        } else {
            themeIsDark = isDark
        }

        theme = EditorTheme(
            isDark: themeIsDark,
            background: themeBackgroundColor,
            foreground: Self.highlightJS.foregroundColor
        )
    }

    private func setLanguage(_ lang: String) {
        scheduleHighlightIfNeeded()
    }

    func scheduleHighlightIfNeeded(text: String? = nil) {
        guard let tv = textView else { return }
        let text = text ?? tv.string
        let lang = language
        let appearance = SettingsStore.shared.appearanceOverride

        if (text as NSString).length > 200_000 {
            lastHighlightedText = text
            lastLanguage = lang
            lastAppearance = appearance
            return
        }

        if text == lastHighlightedText && lastLanguage == lang
            && lastAppearance == appearance {
            return
        }

        rehighlight()
    }

    func rehighlight() {
        guard let tv = textView else { return }
        let textSnapshot = tv.string
        // Same cap as scheduleHighlightIfNeeded – theme changes must not run
        // a full JS highlight over documents the normal path refuses
        guard (textSnapshot as NSString).length <= 200_000 else { return }
        let userFont = font
        let currentTheme = theme
        let hlLang = LanguageDetector.shared.highlightrLanguage(for: language)

        pendingHighlight?.cancel()

        // No language — plain text with bullet dash highlighting only
        guard let hlLang else {
            applyPlainText(tv: tv, text: textSnapshot, font: userFont, theme: currentTheme)
            return
        }

        let highlightJS = Self.highlightJS

        // Generation counter instead of checking work.isCancelled inside the
        // block: a work item whose closure references the item itself is a
        // permanent retain cycle that leaks the item plus its full-document
        // text snapshot on every keystroke.
        highlightGeneration &+= 1
        let generation = highlightGeneration

        let work = DispatchWorkItem { [weak self] in
            guard self != nil else { return }
            highlightJS.setCodeFont(userFont)
            let highlighted = highlightJS.highlight(textSnapshot, as: hlLang)
            if highlighted == nil {
                NSLog("[SyntaxHighlight] highlight() returned nil for language '%@'", hlLang)
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, self.highlightGeneration == generation, let tv = self.textView else { return }
                guard tv.string == textSnapshot else { return }

                let ns = textSnapshot as NSString
                let fullRange = NSRange(location: 0, length: ns.length)

                tv.textStorage?.beginEditing()

                // Apply attributes without replacing text – preserves scroll and selection
                let kern = SettingsStore.shared.letterSpacing
                var baseAttrs: [NSAttributedString.Key: Any] = [
                    .font: userFont,
                    .foregroundColor: currentTheme.foreground,
                ]
                if kern != 0 { baseAttrs[.kern] = kern }
                tv.textStorage?.setAttributes(baseAttrs, range: fullRange)

                // Apply syntax colors from highlight.js
                if let highlighted {
                    highlighted.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: highlighted.length)) { value, range, _ in
                        if let color = value as? NSColor, range.location + range.length <= fullRange.length {
                            tv.textStorage?.addAttribute(.foregroundColor, value: color, range: range)
                        }
                    }
                }

                self.applyListMarkers(tv: tv, text: textSnapshot, theme: currentTheme)
                self.applyLinkHighlighting(tv: tv, text: textSnapshot, theme: currentTheme)
                self.applyHighlightMarkers(tv: tv, text: textSnapshot, theme: currentTheme)

                tv.textStorage?.endEditing()
                self.applyWrapIndent(to: tv, font: userFont)

                self.lastHighlightedText = textSnapshot
                self.lastLanguage = self.language
                self.lastAppearance = SettingsStore.shared.appearanceOverride
            }
        }

        pendingHighlight = work
        Self.highlightQueue.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private func applyPlainText(tv: EditorTextView, text: String, font: NSFont, theme: EditorTheme) {
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        let kern = SettingsStore.shared.letterSpacing
        tv.textStorage?.beginEditing()
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: theme.foreground,
        ]
        if kern != 0 { attrs[.kern] = kern }
        tv.textStorage?.setAttributes(attrs, range: fullRange)

        applyListMarkers(tv: tv, text: text, theme: theme)
        applyLinkHighlighting(tv: tv, text: text, theme: theme)
        applyHighlightMarkers(tv: tv, text: text, theme: theme)

        tv.textStorage?.endEditing()
        applyWrapIndent(to: tv, font: font)

        lastHighlightedText = text
        lastLanguage = language
        lastAppearance = SettingsStore.shared.appearanceOverride
    }

    // Custom attribute key for clickable link URLs
    static let linkURLKey = NSAttributedString.Key("ItsypadLinkURL")

    // Pre-compiled regex for URL highlighting
    private static let urlRegex = try! NSRegularExpression(
        pattern: "https?://\\S*[a-zA-Z0-9/\\-_~=#%&]", options: []
    )

    // Pre-compiled regex for list marker highlighting
    private static let bulletMarkerRegex = try! NSRegularExpression(
        pattern: "^[ \\t]*[-*](?= )", options: .anchorsMatchLines
    )
    private static let orderedMarkerRegex = try! NSRegularExpression(
        pattern: "^[ \\t]*\\d+\\.(?= )", options: .anchorsMatchLines
    )
    private static let checkboxRegex = try! NSRegularExpression(
        pattern: "^([ \\t]*[-*] )(\\[[ x]\\])( )(.*)",
        options: .anchorsMatchLines
    )

    // Pre-compiled regex for ==highlight== markers
    private static let highlightMarkerRegex = try! NSRegularExpression(
        pattern: "==[^=](?:[^=]|=[^=])*?==", options: []
    )

    private func applyListMarkers(tv: EditorTextView, text: String, theme: EditorTheme) {
        guard language == "plain" || language == "markdown" else { return }

        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let dashColor = theme.bulletDashColor
        let checkboxColor = theme.checkboxColor

        let store = SettingsStore.shared

        // Bullet dashes and asterisks
        if store.bulletListsEnabled {
            for match in Self.bulletMarkerRegex.matches(in: text, range: fullRange) {
                let r = match.range
                let markerRange = NSRange(location: r.location + r.length - 1, length: 1)
                tv.textStorage?.addAttribute(.foregroundColor, value: dashColor, range: markerRange)
            }
        }

        // Ordered numbers
        if store.numberedListsEnabled {
            for match in Self.orderedMarkerRegex.matches(in: text, range: fullRange) {
                let r = match.range
                tv.textStorage?.addAttribute(.foregroundColor, value: dashColor, range: r)
            }
        }

        // Checkbox styling
        guard store.checklistsEnabled else { return }
        for match in Self.checkboxRegex.matches(in: text, range: fullRange) {
            let bracketRange = match.range(at: 2)
            tv.textStorage?.addAttribute(.foregroundColor, value: checkboxColor, range: bracketRange)

            let bracketText = ns.substring(with: bracketRange)
            if bracketText == "[x]" {
                // Dim the entire line (prefix + content) for checked items
                let lineRange = match.range
                tv.textStorage?.addAttribute(.foregroundColor, value: theme.foreground.withAlphaComponent(0.4), range: lineRange)
                // Re-apply checkbox color on brackets so they stay visible
                tv.textStorage?.addAttribute(.foregroundColor, value: checkboxColor.withAlphaComponent(0.4), range: bracketRange)
                // Strikethrough on content
                let contentRange = match.range(at: 4)
                if contentRange.length > 0 {
                    tv.textStorage?.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: contentRange)
                    tv.textStorage?.addAttribute(.strikethroughColor, value: theme.foreground.withAlphaComponent(0.4), range: contentRange)
                }
            }
        }
    }

    private func applyHighlightMarkers(tv: EditorTextView, text: String, theme: EditorTheme) {
        guard language == "plain" || language == "markdown" else { return }

        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let bgColor = theme.highlightMarkerBackground

        for match in Self.highlightMarkerRegex.matches(in: text, range: fullRange) {
            tv.textStorage?.addAttribute(.backgroundColor, value: bgColor, range: match.range)
        }
    }

    private func applyLinkHighlighting(tv: EditorTextView, text: String, theme: EditorTheme) {
        guard SettingsStore.shared.clickableLinks else { return }
        guard language == "plain" || language == "markdown" else { return }

        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let linkColor = theme.linkColor

        for match in Self.urlRegex.matches(in: text, range: fullRange) {
            let r = match.range
            tv.textStorage?.addAttribute(.foregroundColor, value: linkColor, range: r)
            tv.textStorage?.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r)
            tv.textStorage?.addAttribute(.underlineColor, value: linkColor, range: r)
            let urlString = ns.substring(with: r)
            tv.textStorage?.addAttribute(Self.linkURLKey, value: urlString, range: r)
        }
    }

    func applyWrapIndent(to textView: EditorTextView, font: NSFont) {
        guard let storage = textView.textStorage else { return }
        let ns = storage.string as NSString
        let totalLength = ns.length
        guard totalLength > 0 else { return }
        let wrapStart = CFAbsoluteTimeGetCurrent()

        let settings = SettingsStore.shared
        let tabWidth = settings.tabWidth
        let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
        let tabPixelWidth = spaceWidth * CGFloat(tabWidth)

        let lineSpacingMultiplier = settings.lineSpacing
        let naturalLineHeight = ceil(font.ascender - font.descender + font.leading)
        let extraLineSpacing = (lineSpacingMultiplier - 1.0) * naturalLineHeight

        // Set default paragraph style so newly typed lines inherit correct spacing
        let defaultPara = NSMutableParagraphStyle()
        if extraLineSpacing > 0 { defaultPara.lineSpacing = extraLineSpacing }
        textView.defaultParagraphStyle = defaultPara
        var typingAttrs = textView.typingAttributes
        typingAttrs[.paragraphStyle] = defaultPara
        textView.typingAttributes = typingAttrs

        storage.beginEditing()
        var pos = 0
        while pos < totalLength {
            let lineRange = ns.lineRange(for: NSRange(location: pos, length: 0))
            let lineText = ns.substring(with: lineRange)

            var indent: CGFloat = 0
            var i = lineRange.location
            let lineEnd = lineRange.location + lineRange.length
            while i < lineEnd {
                let ch = ns.character(at: i)
                if ch == 0x20 { indent += spaceWidth }
                else if ch == 0x09 { indent += tabPixelWidth }
                else { break }
                i += 1
            }

            // For list lines, indent wrapped text to content start (past the prefix)
            var headIndent = indent
            let cleanLine = lineText.hasSuffix("\n") ? String(lineText.dropLast()) : lineText
            if (language == "plain" || language == "markdown"),
               let match = ListHelper.parseLine(cleanLine), ListHelper.isKindEnabled(match.kind) {
                headIndent = CGFloat(match.contentStart) * spaceWidth
            }

            let para = NSMutableParagraphStyle()
            para.headIndent = headIndent
            if extraLineSpacing > 0 {
                para.lineSpacing = extraLineSpacing
            }
            storage.addAttribute(.paragraphStyle, value: para, range: lineRange)

            pos = lineRange.location + lineRange.length
        }
        storage.endEditing()
        let wrapElapsed = (CFAbsoluteTimeGetCurrent() - wrapStart) * 1000
        if wrapElapsed > 4 {
            NSLog("[Perf] applyWrapIndent: %.1fms (%d chars)", wrapElapsed, totalLength)
        }
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        guard let tv = notification.object as? EditorTextView else { return }
        let text = tv.string
        tv.onTextChange?(text)
        tv.updateLineHighlight()
        scheduleHighlightIfNeeded(text: text)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        textView?.updateLineHighlight()
    }
}
