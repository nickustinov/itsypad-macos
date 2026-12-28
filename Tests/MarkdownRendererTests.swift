import XCTest
import JavaScriptCore
@testable import ItsypadCore

// Exercise the exact bundled parser and page template without a web process.
private extension MarkdownRenderer {
    static let context: JSContext = {
        let context = JSContext()!
        context.evaluateScript(engine)
        return context
    }()

    func run(_ method: String, _ source: String) -> String {
        Self.context.objectForKeyedSubscript("markdownEngine")!
            .invokeMethod(method, withArguments: [source]).toString()
    }

    func render(markdown: String, theme: EditorTheme) -> String {
        Self.html(body: run("render", markdown), themeCSS: themeCSS(theme, syntax: "auto", width: 680, fontSize: 14))
    }

    func stripFrontmatter(_ markdown: String) -> String { run("stripFrontmatter", markdown) }
}

final class MarkdownRendererTests: XCTestCase {
    private static let renderer = MarkdownRenderer()
    private let theme = EditorTheme.dark

    // MARK: - Basic markdown

    func testUntrustedContentCannotAddScriptsControlsOrEventHandlers() {
        let content = """
        <script>alert('hello')</script>

        <input type="checkbox" onclick="alert(1)">

        [unsafe](javascript:alert(1))

        ![alt](file:///outside.png)

        ![local](images/photo.png)
        """
        let html = Self.renderer.run("render", content)
        XCTAssertFalse(html.contains("<script"))
        XCTAssertFalse(html.contains("<input"))
        XCTAssertFalse(html.contains("href=\"javascript"))
        XCTAssertFalse(html.contains("file:///"))
        XCTAssertTrue(html.contains("itsypad-image://local/images/photo.png"))
    }

    func testRenderHeading() {
        let html = Self.renderer.render(markdown: "# Hello", theme: theme)
        XCTAssertTrue(html.contains("<h1>Hello</h1>"), "Expected <h1> tag in output")
    }

    func testRenderParagraph() {
        let html = Self.renderer.render(markdown: "Some text here.", theme: theme)
        XCTAssertTrue(html.contains("<p>Some text here.</p>"), "Expected <p> tag in output")
    }

    func testRenderBold() {
        let html = Self.renderer.render(markdown: "**bold**", theme: theme)
        XCTAssertTrue(html.contains("<strong>bold</strong>"), "Expected <strong> tag in output")
    }

    func testRenderItalic() {
        let html = Self.renderer.render(markdown: "*italic*", theme: theme)
        XCTAssertTrue(html.contains("<em>italic</em>"), "Expected <em> tag in output")
    }

    // MARK: - Code blocks

    func testRenderFencedCodeBlock() {
        let markdown = """
        ```swift
        let x = 42
        ```
        """
        let html = Self.renderer.render(markdown: markdown, theme: theme)
        XCTAssertTrue(html.contains("hljs"), "Expected hljs class in code block output")
        XCTAssertTrue(html.contains("let"), "Expected code content in output")
    }

    func testRenderInlineCode() {
        let html = Self.renderer.render(markdown: "Use `print()` here", theme: theme)
        XCTAssertTrue(html.contains("<code>print()</code>"), "Expected <code> tag for inline code")
    }

    // MARK: - Links

    func testRenderLinks() {
        let html = Self.renderer.render(markdown: "[Example](https://example.com)", theme: theme)
        XCTAssertTrue(html.contains("<a"), "Expected <a> tag in output")
        XCTAssertTrue(html.contains("https://example.com"), "Expected URL in output")
        XCTAssertTrue(html.contains("Example"), "Expected link text in output")
    }

    // MARK: - Empty content

    func testRenderEmptyString() {
        let html = Self.renderer.render(markdown: "", theme: theme)
        XCTAssertTrue(html.contains("<!DOCTYPE html>"), "Expected valid HTML wrapper")
        XCTAssertTrue(html.contains("<body>"), "Expected body tag")
    }

    // MARK: - HTML structure

    func testRenderIncludesThemeColors() {
        let html = Self.renderer.render(markdown: "test", theme: theme)
        // Dark theme background is #25252c
        XCTAssertTrue(html.contains("#25252c"), "Expected dark theme background color")
    }

    func testRenderIncludesSyntaxCSS() {
        let html = Self.renderer.render(markdown: "```swift\nlet x = 1\n```", theme: theme)
        XCTAssertTrue(html.contains(".hljs"), "Expected syntax highlight CSS in output")
    }

    // MARK: - Lists

    func testRenderUnorderedList() {
        let markdown = "- Item one\n- Item two\n- Item three"
        let html = Self.renderer.render(markdown: markdown, theme: theme)
        XCTAssertTrue(html.contains("<ul>"), "Expected <ul> tag")
        XCTAssertTrue(html.contains("<li>"), "Expected <li> tags")
    }

    func testRenderOrderedList() {
        let markdown = "1. First\n2. Second\n3. Third"
        let html = Self.renderer.render(markdown: markdown, theme: theme)
        XCTAssertTrue(html.contains("<ol>"), "Expected <ol> tag")
    }

    // MARK: - Other elements

    func testRenderBlockquote() {
        let html = Self.renderer.render(markdown: "> A quote", theme: theme)
        XCTAssertTrue(html.contains("<blockquote>"), "Expected <blockquote> tag")
    }

    func testRenderHorizontalRule() {
        let html = Self.renderer.render(markdown: "---", theme: theme)
        XCTAssertTrue(html.contains("<hr"), "Expected <hr> tag")
    }

    // MARK: - Frontmatter stripping

    func testStripFrontmatter() {
        let result = Self.renderer.stripFrontmatter("---\ntitle: Test\n---\n# Hello")
        XCTAssertEqual(result, "# Hello")
    }

    func testStripFrontmatterPreservesContent() {
        let result = Self.renderer.stripFrontmatter("# No frontmatter here")
        XCTAssertEqual(result, "# No frontmatter here")
    }

    func testStripFrontmatterMultipleFields() {
        let markdown = "---\ntitle: Test\ndate: 2026-01-01\ntags: [swift]\n---\nContent"
        let result = Self.renderer.stripFrontmatter(markdown)
        XCTAssertEqual(result, "Content")
    }

    func testStripFrontmatterOnlyFrontmatter() {
        let result = Self.renderer.stripFrontmatter("---\ntitle: Test\n---")
        XCTAssertEqual(result, "")
    }

    func testStripFrontmatterNotAtStart() {
        let markdown = "Some text\n---\ntitle: Test\n---\n"
        let result = Self.renderer.stripFrontmatter(markdown)
        XCTAssertEqual(result, markdown, "Should not strip frontmatter that doesn't start at beginning")
    }

    // MARK: - Highlight markers

    func testRenderHighlightMarker() {
        let html = Self.renderer.render(markdown: "This is ==highlighted== text", theme: theme)
        XCTAssertTrue(html.contains("<mark>highlighted</mark>"), "Expected <mark> tag for ==highlighted== syntax")
    }

    func testRenderHighlightMarkerMultiple() {
        let html = Self.renderer.render(markdown: "==one== and ==two==", theme: theme)
        XCTAssertTrue(html.contains("<mark>one</mark>"), "Expected first <mark> tag")
        XCTAssertTrue(html.contains("<mark>two</mark>"), "Expected second <mark> tag")
    }

    func testRenderHighlightMarkerWithInlineFormatting() {
        let html = Self.renderer.render(markdown: "==**bold** inside==", theme: theme)
        XCTAssertTrue(html.contains("<mark>"), "Expected <mark> tag")
        XCTAssertTrue(html.contains("<strong>bold</strong>"), "Expected nested bold inside highlight")
    }

    func testRenderHighlightMarkerNotTriggeredBySingleEquals() {
        let html = Self.renderer.run("render", "a = b and c = d")
        XCTAssertFalse(html.contains("<mark>"), "Single equals should not trigger highlight")
    }

    func testRenderHighlightCSS() {
        let html = Self.renderer.render(markdown: "==test==", theme: theme)
        XCTAssertTrue(html.contains("mark {"), "Expected mark CSS in output")
    }

    func testRenderFrontmatterDocument() {
        let markdown = "---\ntitle: My Post\ndate: 2026-01-01\n---\n# Hello world"
        let html = Self.renderer.render(markdown: markdown, theme: theme)
        XCTAssertTrue(html.contains("<h1>Hello world</h1>"), "Expected content after frontmatter")
        XCTAssertFalse(html.contains("title: My Post"), "Frontmatter should be stripped from output")
    }
}
