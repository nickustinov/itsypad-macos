import AppKit

struct MarkdownRenderer {
    private static func resource(_ name: String, _ ext: String) -> String {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: name, withExtension: ext),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("Missing Markdown resource \(name).\(ext)")
            return ""
        }
        return text
    }

    static let engine = ["marked.min", "highlight.min", "MarkdownEngine"]
        .map { resource($0, "js") }.joined(separator: "\n;\n")
    static let script = [engine, resource("MarkdownInline", "js"), resource("MarkdownTable", "js"), resource("MarkdownDocument", "js")]
        .joined(separator: "\n;\n")
    private static let styles = resource("MarkdownDocument", "css")
    private static let syntaxStyles = NSCache<NSString, NSString>()

    private static func syntaxCSS(_ name: String) -> String {
        if let cached = syntaxStyles.object(forKey: name as NSString) { return cached as String }
        let css = resource(name, "css")
        syntaxStyles.setObject(css as NSString, forKey: name as NSString)
        return css
    }

    static let labels = [
        "document": MarkdownMode.document.title,
        "outline": String(localized: "markdown.outline", defaultValue: "Outline"),
        "bold": String(localized: "markdown.bold", defaultValue: "Bold"),
        "italic": String(localized: "markdown.italic", defaultValue: "Italic"),
        "strike": String(localized: "markdown.strike", defaultValue: "Strikethrough"),
        "format": String(localized: "markdown.format", defaultValue: "Format"),
        "body": String(localized: "markdown.body", defaultValue: "Body"),
        "heading": String(localized: "markdown.heading", defaultValue: "Heading"),
        "list": String(localized: "markdown.list", defaultValue: "List"),
        "none": String(localized: "markdown.none", defaultValue: "None"),
        "bullets": String(localized: "markdown.bullets", defaultValue: "Bulleted list"),
        "numbers": String(localized: "markdown.numbers", defaultValue: "Numbered list"),
        "tasks": String(localized: "markdown.tasks", defaultValue: "Task list"),
        "styling": String(localized: "markdown.styling", defaultValue: "Styling"),
        "quote": String(localized: "markdown.quote", defaultValue: "Blockquote"),
        "plain": String(localized: "markdown.plain", defaultValue: "Plain text block"),
        "fence": String(localized: "markdown.fence", defaultValue: "Code block"),
        "table": String(localized: "markdown.table", defaultValue: "Table"),
        "column": String(localized: "markdown.table.column", defaultValue: "Column"),
        "rowAbove": String(localized: "markdown.table.row_above", defaultValue: "Add row above"),
        "rowBelow": String(localized: "markdown.table.row_below", defaultValue: "Add row below"),
        "deleteRow": String(localized: "markdown.table.delete_row", defaultValue: "Delete row"),
        "columnBefore": String(localized: "markdown.table.column_before", defaultValue: "Add column before"),
        "columnAfter": String(localized: "markdown.table.column_after", defaultValue: "Add column after"),
        "deleteColumn": String(localized: "markdown.table.delete_column", defaultValue: "Delete column"),
        "deleteTable": String(localized: "markdown.table.delete", defaultValue: "Delete table"),
        "insertTable": String(localized: "markdown.table.insert", defaultValue: "Insert table"),
        "showSource": String(localized: "markdown.show_source", defaultValue: "Show source"),
        "formatting": String(localized: "markdown.formatting", defaultValue: "Formatting"),
        "insertLink": String(localized: "markdown.insert_link", defaultValue: "Insert link"),
        "cut": String(localized: "menu.edit.cut", defaultValue: "Cut"),
        "paste": String(localized: "menu.edit.paste", defaultValue: "Paste"),
        "link": String(localized: "markdown.link", defaultValue: "Link"),
        "code": String(localized: "markdown.code", defaultValue: "Inline code"),
        "deleteCode": String(localized: "markdown.code.delete", defaultValue: "Delete code block"),
        "mark": String(localized: "markdown.highlight", defaultValue: "Highlight"),
        "copy": String(localized: "clipboard.preview.copy", defaultValue: "Copy"),
        "copied": String(localized: "clipboard.copied", defaultValue: "Copied"),
        "empty": String(localized: "markdown.empty", defaultValue: "Click to start writing")
    ]

    // Only the bundled script runs, in an isolated WebKit content world.
    // The user's Markdown never becomes part of an executable script.
    static func html(body: String = "", themeCSS: String = "") -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src itsypad-image: https: http:; base-uri 'none'; form-action 'none'">
        <style id="theme">\(themeCSS)</style>
        <style>\(styles)</style>
        </head>
        <body>
        <div id="document-scroll"><main>\(body)</main></div>
        <button id="outline" aria-expanded="false" hidden>
        <svg width="16" height="16" viewBox="0 0 18 18" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" fill="none">
        <path d="M2 4h.3M2 9h.3M2 14h.3M6 4h10M6 9h10M6 14h10"/>
        </svg>
        </button>
        <nav hidden></nav>
        <aside role="toolbar" hidden>
        <button data-menu="format"><span></span></button>
        <div class="group">
            <button data-format="bold"><b>B</b></button>
            <button data-format="italic"><i>I</i></button>
            <button data-format="strike"><s>S</s></button>
        </div>
        <button data-format="link"><svg width="16" height="16" viewBox="0 0 18 18" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" fill="none"><path d="M7 6l3-3a3.54 3.54 0 0 1 5 5l-3 3m-1 1-3 3a3.54 3.54 0 0 1-5-5l3-3m0 6 6-6"/></svg></button>
        <button data-menu="list"><svg width="16" height="16" viewBox="0 0 18 18" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" fill="none"><path d="M2 4h.3M2 9h.3M2 14h.3M6 4h10M6 9h10M6 14h10"/></svg></button>
        <button data-menu="table" hidden><svg width="16" height="16" viewBox="0 0 18 18" stroke="currentColor" stroke-width="1.4" fill="none"><rect x="1.5" y="3" width="15" height="12" rx="2"/><path d="M2 7h14M2 11h14M9 3v12"/></svg></button>
        <button data-menu="styling"><svg width="15" height="15" viewBox="0 0 16 16" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><path d="M2 8h12M8 2v12"/></svg></button>
        </aside>
        <div id="choices" hidden></div>
        </body></html>
        """
    }

    func themeCSS(_ theme: EditorTheme, syntax: String, width: Int, fontSize: Double) -> String {
        let cssName = SyntaxThemeRegistry.cssResource(for: syntax, isDark: theme.isDark)
        return """
        :root {
            color-scheme: \(theme.isDark ? "dark" : "light");
            --paper: \(hexString(theme.background));
            --ink: \(hexString(theme.foreground));
            --accent: \(hexString(theme.linkColor));
            --width: \(width > 0 ? "\(width)px" : "none");
            --page-edge: \(width > 0 ? "clamp(18px, 6vw, 52px)" : "clamp(16px, 3vw, 36px)");
            --size: \(max(12, fontSize + 2))px;
        }
        \(Self.syntaxCSS(cssName))
        """
    }

    private func hexString(_ color: NSColor) -> String {
        guard let srgb = color.usingColorSpace(.sRGB) else { return "#808080" }
        let r = Int(round(srgb.redComponent * 255))
        let g = Int(round(srgb.greenComponent * 255))
        let b = Int(round(srgb.blueComponent * 255))
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}
