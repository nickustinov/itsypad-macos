// Visible offsets are UTF-16 offsets into the editable block. Keep each pair
// of source delimiters so typing beside an existing link or emphasis leaves
// its exact spelling intact. Only the active block ever goes through this model.
class MarkdownInline {
    static kinds = {strong: "bold", em: "italic", del: "strike", highlight: "mark", codespan: "code", link: "link"};
    static tags = {bold: "strong", italic: "em", strike: "del", mark: "mark", code: "code", link: "a"};
    static markers = {bold: "**", italic: "*", strike: "~~", mark: "==", code: "\x60"};

    constructor(raw) {
        this.text = "";
        this.marks = [];
        this.read(raw);
    }

    // Escapes, entities, images and hard breaks have a visible length
    // different from their source spelling. Keep that spelling until the
    // object itself is removed, even when surrounding text changes style.
    literal(raw, visible, image) {
        const from = this.text.length;
        this.text += visible;
        this.marks.push({kind: "literal", raw, image, from, to: this.text.length, open: "", close: ""});
    }

    readText(raw) {
        let at = 0;
        for (const match of raw.matchAll(/&(?:#[0-9]+|#x[\da-f]+|[a-z][a-z0-9]*);/gi)) {
            const decoder = document.createElement("textarea");
            decoder.innerHTML = match[0];
            if (decoder.value === match[0]) continue;
            this.text += raw.slice(at, match.index);
            this.literal(match[0], decoder.value);
            at = match.index + match[0].length;
        }
        this.text += raw.slice(at);
    }

    read(source) {
        const tokens = markdownEngine.inlineTokens(source);
        if (tokens.map(token => token.raw).join("") !== source) {
            this.text += source;
            return;
        }
        for (let i = 0; i < tokens.length; i++) {
            const {type, text, raw, href} = tokens[i];
            if (type === "text") {
                this.readText(raw);
                continue;
            }
            if (type === "escape") {
                this.literal(raw, text);
                continue;
            }
            if (type === "br" || (type === "html" && /^<br\s*\/?>$/i.test(raw))) {
                this.literal(raw, "\n");
                continue;
            }
            if (type === "image") {
                const src = markdownEngine.imageSource(href);
                if (src) this.literal(raw, "\uFFFC", {src, alt: text});
                else this.text += raw;
                continue;
            }
            // Only paired, attribute-free inline tags allowed by the renderer.
            const tag = type === "html" && raw.match(/^<(kbd|sup|sub|em|strong|del|u|s|mark)\s*>$/i)?.[1];
            if (tag) {
                const closing = "</" + tag.toLowerCase() + ">";
                const end = tokens.findIndex((t, j) => j > i && t.type === "html" && t.raw.toLowerCase() === closing);
                if (end > i + 1) {
                    const kind = {strong: "bold", em: "italic", del: "strike", mark: "mark"}[tag.toLowerCase()] || "html";
                    const mark = {kind, tag, open: raw, close: tokens[end].raw, from: this.text.length};
                    this.marks.push(mark);
                    this.read(tokens.slice(i + 1, end).map(t => t.raw).join(""));
                    mark.to = this.text.length;
                    i = end;
                    continue;
                }
            }
            const kind = MarkdownInline.kinds[type];
            // A literal backtick inside a code span also occurs in the
            // opening delimiter. Search only after the opening run.
            const skip = kind === "code" ? raw.match(/^\x60+/)[0].length : 0;
            const index = kind && text ? raw.indexOf(text, skip) : -1;
            if (index < 0 || (index === 0 && kind !== "link")) {
                this.text += raw;
                continue;
            }
            const mark = {kind, from: this.text.length, open: raw.slice(0, index), close: raw.slice(index + text.length)};
            this.marks.push(mark);
            if (kind === "link") mark.href = href;
            if (kind === "code" || (kind === "link" && !raw.startsWith("["))) this.text += text;
            else this.read(text);
            mark.to = this.text.length;
        }
    }

    covering(kind, from, to) {
        const first = this.marks.find(mark => mark.kind === kind && mark.from <= from && to <= mark.to);
        if (first || kind === "link" || from === to) return first;
        // A style may need several consecutive spans to coexist with
        // another style. It still toggles off as one selection.
        let edge = from;
        for (const mark of this.marks) {
            if (mark.kind !== kind || mark.from > edge || mark.to <= edge) continue;
            edge = mark.to;
            if (edge >= to) return mark;
        }
    }

    // Walk nested ranges in the same order for both Markdown and styled DOM.
    walk(plain, open, close) {
        const stack = [];
        let at = 0;
        const advance = end => {
            if (end > at) plain(this.text.slice(at, end), stack.at(-1), stack.at(-2));
            at = end;
        };
        const pop = () => {
            const mark = stack.at(-1);
            advance(mark.to);
            stack.pop();
            close(mark);
        };
        const inner = m => m.kind === "literal" ? 2 : m.kind === "code" ? 1 : 0;
        for (const mark of this.marks.sort((a, b) => a.from - b.from || b.to - a.to || inner(a) - inner(b))) {
            while (stack.length && stack.at(-1).to <= mark.from) pop();
            advance(mark.from);
            open(mark);
            stack.push(mark);
        }
        while (stack.length) pop();
        advance(this.text.length);
    }

    markdown() {
        let value = "";
        this.walk((s, m, parent) => value += parent?.kind === "code" ? s : m?.raw ?? s,
            m => value += m.open, m => value += m.close);
        return value;
    }

    visibleOffset(sourceOffset) {
        let visible = 0;
        this.walk((text, mark, parent) => {
            const length = parent?.kind === "code" ? text.length : mark?.raw?.length ?? text.length;
            visible += sourceOffset >= length ? text.length : mark?.raw ? 0 : Math.max(0, sourceOffset);
            sourceOffset -= length;
        }, mark => sourceOffset -= mark.open.length, mark => sourceOffset -= mark.close.length);
        return visible;
    }

    // Close and reopen any styles crossing a paragraph or list item split.
    fragment(from, to) {
        const part = new MarkdownInline("");
        part.text = this.text.slice(from, to);
        for (const mark of this.marks) {
            const clipped = {...mark, from: Math.max(mark.from - from, 0), to: Math.min(mark.to, to) - from};
            part.trim(clipped);
            if (clipped.from < clipped.to) part.marks.push(clipped);
        }
        return part.markdown();
    }

    draw(field) {
        let parent = document.createDocumentFragment();
        this.walk((text, mark) => {
            if (mark?.image) {
                const img = document.createElement("img");
                img.src = mark.image.src;
                img.alt = mark.image.alt;
                parent.append(img);
            } else if (mark?.raw && text === "\n") {
                const hardBreak = document.createElement("span");
                hardBreak.style.whiteSpace = "pre-wrap";
                hardBreak.textContent = text;
                parent.append(hardBreak);
            } else parent.append(text);
        }, mark => {
            if (mark.kind === "literal") return;
            const node = document.createElement(mark.tag || MarkdownInline.tags[mark.kind]);
            parent.append(node);
            parent = node;
        }, mark => {
            if (mark.kind !== "literal") parent = parent.parentNode;
        });
        field.replaceChildren(parent);
        // WebKit places the caret before a trailing newline unless there
        // is a line box after it. A br has no text or source offset.
        if (this.text.endsWith("\n")) field.append(document.createElement("br"));
    }

    trim(mark) {
        if (["link", "code", "literal", "html"].includes(mark.kind)) return;
        while (mark.from < mark.to && /\s/.test(this.text[mark.from])) mark.from++;
        while (mark.to > mark.from && /\s/.test(this.text[mark.to - 1])) mark.to--;
    }

    // Code delimiters must be longer than any run in the content. The
    // parser strips one space from both ends of a padded nonblank span.
    codeFence(mark) {
        const text = this.text.slice(mark.from, mark.to);
        const length = (text.match(/\x60+/g) || []).reduce((n, run) => Math.max(n, run.length + 1), 1);
        const fence = "\x60".repeat(length);
        const pad = /^\x60|\x60$/.test(text) || (text.trim() && text.startsWith(" ") && text.endsWith(" ")) ? " " : "";
        mark.open = fence + pad;
        mark.close = pad + fence;
    }

    edit(from, to, inserted) {
        const delta = inserted.length - (to - from);
        this.text = this.text.slice(0, from) + inserted + this.text.slice(to);
        // A link, code or HTML span needs a way back to plain text on both
        // sides. Other styles continue when splitting a formatted list item.
        for (const mark of this.marks) {
            if (mark.kind === "literal") {
                if (to <= mark.from) {
                    mark.from += delta;
                    mark.to += delta;
                } else if (from < mark.to) mark.to = mark.from;
                continue;
            }
            const isolated = ["link", "code", "html"].includes(mark.kind);
            if (mark.to < from || (mark.to === from && (to > from || isolated))) continue;
            if (mark.from > to || (mark.from === to && (to > 0 || isolated))) {
                mark.from += delta;
                mark.to += delta;
                continue;
            }
            // Keep a style on a replacement inside it. Clip partially deleted
            // styles to the surviving text on either side of the edit.
            if (mark.from > from) mark.from = to + delta;
            mark.to = mark.to >= to ? mark.to + delta : from;
            this.trim(mark);
            if (mark.kind === "code") this.codeFence(mark);
        }
        this.marks = this.marks.filter(m => m.from < m.to);
    }

    format(kind, from, to, enable, href) {
        const next = [];
        const pieces = [];
        for (const mark of this.marks) {
            const adjacent = enable && kind !== "link" && (mark.to === from || mark.from === to);
            if (mark.kind !== kind || (!adjacent && (mark.to <= from || mark.from >= to))) {
                next.push(mark);
            } else if (enable) {
                from = Math.min(from, mark.from);
                to = Math.max(to, mark.to);
            } else {
                if (mark.from < from) pieces.push({...mark, to: from});
                if (mark.to > to) pieces.push({...mark, from: to});
            }
        }
        if (enable) {
            const marker = MarkdownInline.markers[kind];
            const style = kind === "link" ? {open: "[", close: "](" + href + ")"} : {open: marker, close: marker};
            pieces.push({kind, from, to, ...style});
        }
        this.marks = next.slice();
        // Both applying and removing part of a style can leave ranges crossing
        // one another. Keep them nested so closing a tag never rewinds the text.
        for (const style of pieces) {
            const {from, to} = style;
            const cuts = [from, to];
            for (const m of next) {
                if (m.from < from && m.to > from && m.to < to) cuts.push(m.to);
                if (m.to > to && m.from > from && m.from < to) cuts.push(m.from);
            }
            cuts.sort((a, b) => a - b);
            for (let i = 1; i < cuts.length; i++) {
                const part = {...style, from: cuts[i - 1], to: cuts[i]};
                this.trim(part);
                if (part.from < part.to) this.marks.push(part);
            }
        }
        // Markdown does not interpret delimiters inside backticks. Put
        // code inside links and other styles, splitting at their edges.
        const affected = m => m.to >= from && m.from <= to;
        if (this.marks.some(m => m.kind === "code" && affected(m))) {
            this.splitAtStyles(m => m.kind === "code" && affected(m));
            for (const mark of this.marks) {
                if (mark.kind === "code" && affected(mark)) this.codeFence(mark);
            }
        }
        const matches = () => new MarkdownInline(this.markdown()).text === this.text;
        if (matches()) return;
        if (kind === "code" && !enable) {
            // A literal closing tick or a pair of stars used to be
            // protected by the code span. Keep them literal on removal.
            for (let i = from; i < to; i++) {
                if (/[\x60\\*_[\]~=<>&]/.test(this.text[i]) && !this.covering("literal", i, i + 1)) {
                    this.marks.push({kind: "literal", raw: "\\" + this.text[i], from: i, to: i + 1, open: "", close: ""});
                }
            }
            if (matches()) return;
        }
        const styles = this.marks.filter(m => affected(m) && ["bold", "italic", "strike", "mark"].includes(m.kind));
        if (!styles.length) return;
        // Underscores may no longer delimit a word after a partial edit.
        for (const m of styles) {
            if (m.open.startsWith("_")) m.open = m.close = MarkdownInline.markers[m.kind];
        }
        if (matches()) return;
        // Some nested * runs are ambiguous after toggling just part of a
        // word. Separate the runs only when the parser exposes delimiters.
        if (styles.some(m => m.kind === "bold") && styles.some(m => m.kind === "italic")) {
            const original = this.marks;
            this.splitAtStyles(m => affected(m) && ["bold", "italic"].includes(m.kind));
            if (matches()) return;
            this.marks = original;
        }
        // Punctuation beside a letter can make Markdown delimiters literal.
        // Use the renderer's paired inline tags just for the affected runs.
        for (const mark of styles) {
            const tag = MarkdownInline.tags[mark.kind];
            mark.open = "<" + tag + ">";
            mark.close = "</" + tag + ">";
        }
    }

    splitAtStyles(shouldSplit) {
        const edges = [...new Set(this.marks.filter(m => m.kind !== "literal")
            .flatMap(m => [m.from, m.to]))].sort((a, b) => a - b);
        const positions = new Map(edges.map((edge, i) => [edge, i]));
        this.marks = this.marks.flatMap(mark => {
            if (!shouldSplit(mark)) return mark;
            const pieces = [];
            for (let i = positions.get(mark.from); i < positions.get(mark.to); i++) {
                pieces.push({...mark, from: edges[i], to: edges[i + 1]});
            }
            return pieces;
        });
    }
}
