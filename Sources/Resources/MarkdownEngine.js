// Shared by the WebKit document and renderer tests. All offsets are UTF-16, as in NSTextView.
(() => {
    const escape = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;")
        .replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;");

    function imageSource(href) {
        if (/^(?:\/|[a-z][\w+.-]*:)/i.test(href) && !/^https?:\/\//i.test(href)) return null;
        return /^https?:\/\//i.test(href) ? href : "itsypad-image://local/" + href;
    }

    marked.use({
        extensions: [{
            name: "highlight", level: "inline",
            start: src => src.indexOf("=="),
            tokenizer(src) {
                const m = src.match(/^==([^=](?:[^=]|=[^=])*?)==/);
                if (!m) return;
                const token = {type: "highlight", raw: m[0], text: m[1], tokens: []};
                this.lexer.inline(token.text, token.tokens);
                return token;
            },
            renderer(token) { return "<mark>" + this.parser.parseInline(token.tokens) + "</mark>"; }
        }],
        renderer: {
            // Only our renderer can emit controls and source position attributes.
            html({text}) {
                return /^<\/?(?:br|kbd|sup|sub|em|strong|del|u|s|mark|details|summary)\s*\/?>$/i.test(text)
                    ? text : escape(text);
            },
            code({text, lang}) {
                const language = (lang || "").split(/\s+/)[0].replace(/[^\w.+#-]/g, "");
                let body = escape(text);
                if (language && typeof hljs !== "undefined" && hljs.getLanguage(language)) {
                    try { body = hljs.highlight(text, {language, ignoreIllegals: true}).value; } catch {}
                }
                return '<pre data-language="' + language + '"><code class="hljs language-' +
                    language + '">' + body + '</code></pre>\n';
            },
            link(token) {
                const href = token.href.trim();
                const label = this.parser.parseInline(token.tokens);
                if (!/^(https?:\/\/|mailto:|#)/i.test(href)) return label;
                return '<a href="' + escape(href) + '">' + label + '</a>';
            },
            image({href, text}) {
                const src = imageSource(href);
                if (!src) return escape(text);
                return '<img src="' + escape(src) + '" alt="' + escape(text) + '">';
            }
        }
    });

    // The active paragraph uses the same reference definitions as the
    // rendered document. Outline queries must never replace them.
    let links;
    function inlineTokens(source) {
        const lexer = new marked.Lexer();
        if (links) lexer.tokens.links = links;
        return lexer.inlineTokens(source);
    }

    function stripFrontmatter(source) {
        const header = source.match(/^---\r?\n((?:[\s\S]*?\r?\n)?)---(?:\r?\n|$)/);
        if (!header) return source;
        // Two horizontal rules can also surround ordinary Markdown. Require
        // a top-level metadata key before hiding any of the document.
        const first = header[1].split(/\r?\n/).find(line => !/^\s*(?:#.*)?$/.test(line));
        return first && /^(?:[\p{L}\d_.-]+|"[^"]+"|'[^']+'):(?:\s|$)/u.test(first)
            ? source.slice(header[0].length) : source;
    }

    // Marked normalizes line endings. Map each block back to the original string
    // and leave all blank separators, reference definitions and frontmatter alone.
    function render(source, breaks = false, outline = null, containers = null) {
        const raw = stripFrontmatter(source);
        const base = source.length - raw.length;
        const crlf = [];
        const normalized = raw.replace(/\r\n?/g, (eol, offset) => {
            if (eol.length === 2) crlf.push(offset - crlf.length);
            return "\n";
        });
        let extra = 0;
        function offset(i) {
            while (extra < crlf.length && crlf[extra] < i) extra++;
            return base + i + extra;
        }
        const options = {...marked.defaults, breaks};
        const lexer = new marked.Lexer(options);
        const tokens = lexer.lex(normalized);
        if (!outline) links = tokens.links;
        let cursor = 0;
        return tokens.map(token => {
            if (token.type === "space") return "";
            // Marked prepends synthetic checkbox tokens to loose task items
            // while producing HTML. Capture only the original source leaves.
            const container = containers && ["list", "blockquote", "code"].includes(token.type);
            const leaves = container && sourceLeaves(token);
            const body = outline ? "" : marked.parser([token], options);
            // Marked consumes definitions without emitting a block token.
            // Skip the same syntax, including multiline titles, before
            // locating the next visible block. Never match inside a title.
            while (cursor < normalized.length) {
                const rest = normalized.slice(cursor);
                const skipped = lexer.tokenizer.space(rest) || lexer.tokenizer.def(rest);
                if (!skipped) break;
                cursor += skipped.raw.length;
            }
            // Marked can replace a final empty item's trailing spaces with
            // a synthetic newline. Locate just the block content in the file.
            const content = token.raw.replace(/\n+$/, "");
            const start = cursor;
            if (!normalized.startsWith(content, start)) return outline ? "" : '<section>' + body + '</section>';
            cursor = start + content.length;
            if (!outline && !body) return "";
            if (outline) {
                if (token.type === "heading") {
                    const plain = tokens => tokens.map(t => t.tokens ? plain(t.tokens) : t.text ?? t.raw).join("");
                    outline.push({title: plain(token.tokens).trim(), depth: token.depth, offset: offset(start)});
                }
                return "";
            }
            if (container) {
                const {type, text, codeBlockStyle} = token;
                containers.set(offset(start), {type, text, codeBlockStyle, leaves});
            }
            // Preserve a typed Tab between words after leaving the editor.
            // Soft line breaks still follow the document's reading setting.
            const spaced = ["paragraph", "heading", "blockquote"].includes(token.type) &&
                !content.includes("\n") && /\t| {2}/.test(content);
            return '<section data-kind="' + token.type + '" data-start="' + offset(start) +
                '" data-end="' + offset(cursor) + '"' + (spaced ? ' data-spaced' : '') + '>' + body + '</section>';
        }).join("\n");
    }

    // A textarea exposes LF regardless of the file's line endings. Only replace
    // the changed interval, preserving untouched CRLFs and complete surrogate pairs.
    function change(original, value) {
        const previous = original.replace(/\r\n?/g, "\n");
        if (previous === value) return null;
        let left = 0, right = 0;
        while (left < previous.length && previous[left] === value[left]) left++;
        if (/[\uD800-\uDBFF]/.test(previous.charAt(left - 1))) left--;
        while (right < Math.min(previous.length, value.length) - left &&
               previous[previous.length - right - 1] === value[value.length - right - 1]) right++;
        if (/[\uDC00-\uDFFF]/.test(previous.charAt(previous.length - right))) right--;
        let start = 0, end = original.length;
        for (let i = 0; i < left; i++) start += original.startsWith("\r\n", start) ? 2 : 1;
        for (let i = 0; i < right; i++) end -= original.slice(end - 2, end) === "\r\n" ? 2 : 1;
        return {start, end, text: value.slice(left, value.length - right)};
    }

    function headings(source) {
        const outline = [];
        render(source, false, outline);
        return outline;
    }

    function sourceLeaves(token) {
        const leaves = [];
        function visit(t) {
            if (t.type === "list") t.items.forEach(visit);
            else if (t.type === "blockquote" || t.type === "list_item") t.tokens.forEach(visit);
            else if (t.type !== "space") leaves.push({type: t.type, text: t.text, codeBlockStyle: t.codeBlockStyle});
        }
        visit(token);
        return leaves;
    }

    // The parser removes quote marks, list indentation and the four spaces
    // (or tab) of an indented code block. Map each leaf back to the lines it
    // came from, keeping the exact prefix of each continuation, even on lazy
    // lines where the author omitted the marker.
    function editableParts({leaves}, source, start) {
        const lines = [...source.matchAll(/[^\r\n]*(?:\r\n?|\n|$)/g)];
        const parts = [];
        let i = 0;
        const line = () => lines[i]?.[0].replace(/[\r\n]+$/, "");
        for (const leaf of leaves) {
            if (!["text", "paragraph", "heading", "code"].includes(leaf.type)) return [];
            while (i < lines.length && /^[\s>]*$/.test(line())) i++;
            const code = leaf.type === "code";
            const fenced = code && leaf.codeBlockStyle !== "indented";
            const blockStart = code && lines[i] ? start + lines[i].index : null;
            if (fenced) i++;
            const prefixes = [];
            let left, right;
            for (const text of leaf.text.split("\n")) {
                let raw = line();
                if (raw === undefined) return [];
                if (leaf.type === "heading") raw = raw.replace(/[ \t]+#+[ \t]*$/, "");
                if (!raw.endsWith(text)) return [];
                const prefix = raw.slice(0, raw.length - text.length);
                if (!/^[\t >]*(?:(?:#{1,6}|[-+*]|\d+[.)])[ \t]+)?(?:\[[ xX]\][ \t]+)?$/.test(prefix)) return [];
                prefixes.push(prefix);
                left ??= start + lines[i].index + prefix.length;
                right = start + lines[i].index + raw.length;
                i++;
            }
            // Removing a nested code block must include its indentation and
            // fences, but never a neighbouring quote or list paragraph.
            let blockEnd = right;
            if (fenced && /^[\t >]*(?:\x60{3,}|~{3,})[ \t]*$/.test(line())) {
                blockEnd = start + lines[i].index + line().length;
                i++;
            }
            const first = prefixes.shift();
            const task = first.match(/\[[ xX]\][ \t]+$/);
            const checkbox = task ? left - task[0].length + 1 : null;
            // Task syntax belongs to the label. Indenting a continuation by
            // those extra four spaces would turn it into a code block.
            const indent = first.replace(/\[[ xX]\][ \t]+$/, "")
                .replace(/(?:#{1,6}|[-+*]|\d+[.)])[ \t]+$/, m => " ".repeat(m.length));
            parts.push({start: left, end: right, code, indented: code && !fenced, text: leaf.text,
                prefixes, indent, blockStart, blockEnd, checkbox});
        }
        return parts;
    }

    // When lines are inserted or joined, splice only their prefixes. Unedited
    // lines retain their own indentation, including mixed tabs and spaces.
    function encodePart(part, value) {
        const diff = change(part.text, value);
        if (diff) {
            const count = text => text.split("\n").length - 1;
            const first = count(part.text.slice(0, diff.start));
            const removed = count(part.text.slice(diff.start, diff.end));
            const added = count(diff.text);
            if (removed !== added) {
                part.prefixes = part.prefixes.slice(0, first)
                    .concat(Array(added).fill(part.indent), part.prefixes.slice(first + removed));
            }
            if (part.indented) {
                // Blank code lines may have no indentation in the source.
                // As soon as they contain text they need the block prefix.
                const lines = value.split("\n");
                const old = part.text.split("\n");
                part.prefixes = part.prefixes.map((prefix, i) => {
                    const previous = i < first ? i + 1 : i + 1 + removed - added;
                    return !old[previous] && lines[i + 1] ? part.indent : prefix;
                });
            }
            part.text = value;
        }
        let i = 0;
        return value.replace(/\n/g, () => "\n" + part.prefixes[i++]);
    }

    globalThis.markdownEngine = {render, stripFrontmatter, change, headings, editableParts, encodePart, inlineTokens, imageSource};
})();
