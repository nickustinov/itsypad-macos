// Runs in the app's isolated WKContentWorld. Source positions refer to the
// last render. While typing, only the active range changes length.
(() => {
    const main = document.querySelector("main");
    const scroller = document.querySelector("#document-scroll");
    const outline = document.querySelector("#outline");
    const nav = document.querySelector("nav");
    const tools = document.querySelector("aside");
    const choices = document.querySelector("#choices");
    let source = "", generation = 0, labels, editable, breaks, active;
    let indent, tabWidth;
    let lastAnchor = 0, lastTop = 0, viewportWidth = scroller.clientWidth;

    const post = (kind, data = {}) => webkit.messageHandlers.itsypad.postMessage({kind, generation, ...data});
    const eol = () => source.match(/\r\n?|\n/)?.[0] || "\n";
    const original = element => source.slice(+element.dataset.start, +element.dataset.end);
    const blocks = () => [...main.querySelectorAll("section[data-start]")];
    const blockAt = offset => blocks().find(block => +block.dataset.end >= offset) || main.lastElementChild;
    const setLabel = (el, text) => { el.title = text; el.setAttribute("aria-label", text); };

    function visibleAnchor() {
        if (scroller.scrollTop <= 0) return 0;
        const items = blocks();
        let low = 0, high = items.length;
        while (low < high) {
            const mid = (low + high) >>> 1;
            if (items[mid].getBoundingClientRect().bottom < 12) low = mid + 1;
            else high = mid;
        }
        const block = items[low] || items.at(-1);
        return block ? adjusted(+block.dataset.start) : 0;
    }

    function syncAnchor() {
        if (restoreAfterReflow()) return;
        lastTop = scroller.scrollTop;
        // A mode switch can hide this view before WebKit delivers its
        // next animation frame. Record the passage on the scroll event.
        const offset = visibleAnchor();
        if (offset === lastAnchor) return;
        lastAnchor = offset;
        post("anchor", {offset});
    }

    function reveal(offset) {
        const block = blockAt(offset);
        if (!block) return;
        if (offset === 0 || block === main.firstElementChild) scroller.scrollTo(0, 0);
        else block.scrollIntoView({block: "start"});
        // Suppress the matching scroll event without ignoring the next
        // user scroll when the source position already matched.
        lastTop = scroller.scrollTop;
        lastAnchor = visibleAnchor();
    }

    function jump(block) {
        closeOutline();
        const offset = adjusted(+block.dataset.start);
        finish();
        reveal(offset);
        post("anchor", {offset});
    }

    function closeOutline() {
        nav.hidden = true;
        outline.setAttribute("aria-expanded", "false");
    }

    outline.onclick = () => {
        closeMenu();
        if (!nav.hidden) return closeOutline();
        finish();
        nav.hidden = false;
        outline.setAttribute("aria-expanded", "true");
        const entries = [...nav.children];
        const current = entries.filter(item => +item.dataset.offset <= lastAnchor).pop() || entries[0];
        for (const item of entries) item.classList.toggle("current", item === current);
        current?.scrollIntoView({block: "nearest"});
    };

    function buildOutline() {
        nav.replaceChildren();
        const slugs = new Set();
        const headings = main.querySelectorAll("section[data-kind=heading]");
        const level = block => Number(block.firstElementChild.tagName[1]);
        const root = Math.min(...Array.from(headings, level));
        for (const block of headings) {
            const title = block.firstElementChild.textContent.trim();
            if (!title) continue;
            const slug = title.toLowerCase().replace(/[^\p{L}\p{N}_ -]/gu, "").replace(/ /g, "-");
            let id = slug, i = 0;
            while (slugs.has(id)) id = slug + "-" + (++i);
            slugs.add(id);
            block.dataset.slug = id;
            const item = document.createElement("button");
            item.textContent = item.title = title;
            item.style.paddingLeft = (9 + (level(block) - root) * 13) + "px";
            item.dataset.offset = block.dataset.start;
            item.onclick = () => jump(block);
            nav.append(item);
        }
        outline.hidden = nav.childElementCount < 2;
    }

    function enableTask(checkbox, offset, label) {
        checkbox.contentEditable = "false";
        checkbox.disabled = false;
        checkbox.dataset.offset = offset;
        setLabel(checkbox, label.trim());
    }

    function decorateList(block) {
        const rows = [...block.querySelectorAll("li")];
        // Marked trims the last row's trailing space from token.raw, even
        // when that space belongs to an empty task's checkbox marker.
        const trailing = source.slice(+block.dataset.end).match(/^[ \t]*/)[0];
        const raw = original(block) + trailing;
        const matches = [...raw.matchAll(/^([ \t]*(?:[-+*]|\d+[.)])(?:[ \t]+|(?=\r?$)))(?:\[([ xX])\][ \t]+)?([^\r\n]*)/gm)];
        // A list may contain a code fence with list-like text. Never guess a checkbox position.
        if (matches.length !== rows.length) return;
        for (const [i, row] of rows.entries()) {
            const match = matches[i];
            const checkbox = row.querySelector(":scope > input, :scope > p:first-child > input");
            if (checkbox && match[2] && checkbox.checked === (match[2] !== " ")) {
                enableTask(checkbox, +block.dataset.start + match.index + match[1].length + 1, row.textContent);
            }
            const end = match.index + match[0].length;
            const next = matches[i + 1]?.index ?? raw.length;
            // A soft line break still belongs to this label. Keep complex
            // multi-block items in the source editor.
            const continuation = raw.slice(end, next).replace(/[\r\n]+$/, "");
            if (continuation && (/\n[ \t]*\r?\n/.test(continuation) ||
                row.querySelector(":scope > pre, :scope > blockquote, :scope > table, :scope > p ~ p"))) continue;
            const label = row.querySelector(":scope > p:first-child") || row;
            const span = document.createElement("span");
            const start = +block.dataset.start + end - match[3].length;
            span.dataset.start = start;
            span.dataset.end = Math.max(start, Math.min(+block.dataset.end, +block.dataset.start + end + continuation.length));
            const children = label.querySelector(":scope > ul, :scope > ol");
            for (const node of [...label.childNodes]) {
                if (node === children) break;
                if (node !== checkbox) span.append(node);
            }
            if (checkbox && span.firstChild?.nodeType === Node.TEXT_NODE) {
                span.firstChild.data = span.firstChild.data.trimStart();
            }
            label.insertBefore(span, children);
        }
    }

    const mappedParts = new WeakMap();

    // Keep the rendered container in place. Only the clicked text or code
    // becomes editable, never an entire multi-paragraph quotation or list.
    function decorateParts(block, token) {
        block.dataset.parts = "";
        const parts = markdownEngine.editableParts(token, original(block), +block.dataset.start);
        const targets = block.querySelectorAll("p, h1, h2, h3, h4, h5, h6, pre code, li:not(:has(> p, > pre, > blockquote))");
        if (parts.length !== targets.length || parts.some((p, i) => p.code !== targets[i].matches("pre code"))) return;
        for (const [i, part] of parts.entries()) {
            let target = targets[i];
            // Tight list items may also own a checkbox or a child list.
            // Preserve those siblings while replacing the label.
            if (target.matches("li, p") && target.querySelector(":scope > :is(ul,ol,input)")) {
                const label = document.createElement("span");
                const children = target.querySelector(":scope > :is(ul,ol)");
                for (const node of [...target.childNodes]) {
                    if (node === children) break;
                    if (node.nodeName !== "INPUT") label.append(node);
                }
                target.insertBefore(label, children);
                const checkbox = target.querySelector(":scope > input");
                if (checkbox && part.checkbox != null && checkbox.checked === (source[part.checkbox] !== " ")) {
                    if (label.firstChild?.nodeType === Node.TEXT_NODE) {
                        label.firstChild.data = label.firstChild.data.trimStart();
                    }
                    enableTask(checkbox, part.checkbox, label.textContent);
                }
                target = label;
            }
            target.dataset.start = part.start;
            target.dataset.end = part.end;
            mappedParts.set(target, part);
        }
    }

    function render() {
        releaseDocument();
        closeOutline();
        closeMenu();
        contextField = null;
        if (active?.inline) post("inline", {enabled: false});
        active = null;
        updateTools();
        main.classList.toggle("editable", editable);
        const containers = new Map();
        main.innerHTML = markdownEngine.render(source, breaks, null, containers);
        if (editable && !main.childElementCount) {
            const empty = document.createElement("div");
            empty.id = "empty";
            empty.textContent = labels.empty;
            main.append(empty);
        }
        for (const block of main.querySelectorAll("section[data-kind]")) {
            const token = containers.get(+block.dataset.start);
            if (!token) continue;
            if (token.type === "list" && !block.querySelector("li > p ~ p, li > blockquote, li > pre")) {
                decorateList(block);
            } else if (token.codeBlockStyle === "indented" || token.type === "list" ||
                       (token.type === "blockquote" && (token.text.includes("\n") || !block.querySelector("blockquote > p")))) {
                decorateParts(block, token);
            }
        }
        for (const block of main.querySelectorAll("section[data-kind=table]")) decorateTable(block);
        for (const pre of main.querySelectorAll("pre")) {
            const header = document.createElement("header");
            header.textContent = pre.dataset.language;
            const copy = document.createElement("button");
            copy.textContent = labels.copy;
            copy.onmousedown = event => event.preventDefault();
            copy.onclick = () => {
                post("copy", {text: pre.querySelector("textarea")?.value ?? pre.querySelector("code").textContent});
                copy.textContent = labels.copied;
                setTimeout(() => { copy.textContent = labels.copy; }, 1400);
            };
            header.append(copy);
            if (editable && codeBounds(pre)) {
                const remove = document.createElement("button");
                remove.dataset.action = "deleteCode";
                setLabel(remove, labels.deleteCode);
                remove.innerHTML = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round"><path d="M2 4h12M6 4V2h4v2M3.5 4l.7 9a1 1 0 0 0 1 1h5.6a1 1 0 0 0 1-1l.7-9M6.5 7v4M9.5 7v4"/></svg>';
                remove.onmousedown = event => event.preventDefault();
                remove.onclick = () => deleteCode(pre);
                header.append(remove);
            }
            pre.prepend(header);
        }
        buildOutline();
    }

    function replace(start, end, text, separate, selection = editingSelection()) {
        const removed = source.slice(start, end);
        if (removed === text) return;
        source = source.slice(0, start) + text + source.slice(end);
        post("edit", {start, removed, text, separate, selection});
    }

    // Keep source anchors for the editable labels, and visible UTF-16
    // offsets within each. Hidden Markdown delimiters aren't caret stops.
    function editingSelection() {
        if (documentSelection) {
            const range = documentRange();
            return range && documentHistory(range);
        }
        if (!active) return null;
        if (active.list) {
            const range = listRange();
            if (!range) return null;
            const {first, last, backwards} = range;
            return {start: first.start, from: first.index, last: last.start, to: last.index, backwards: Number(backwards)};
        }
        return active.before || fieldSelection();
    }

    function fieldSelection() {
        const [from, to] = selectionOffsets();
        const s = getSelection();
        const reversed = active.inline
            ? !s.isCollapsed && s.anchorNode === s.getRangeAt(0).endContainer && s.anchorOffset === s.getRangeAt(0).endOffset
            : active.field.selectionDirection === "backward";
        const selection = {start: active.start, from, to, backwards: Number(reversed)};
        const cell = activeCell();
        if (cell) selection.column = cell.cellIndex;
        return selection;
    }

    // Move a target in the old DOM past changes in the active paragraph.
    function adjusted(offset) {
        if (!active || offset <= active.originalStart) return offset;
        return offset + active.end - active.originalEnd + (active.end > active.start ? active.suffix.length : 0);
    }

    function finish() {
        if (!active) return;
        const {start, field} = active;
        const section = field.closest("section");
        const top = section.getBoundingClientRect().top;
        render();
        // A temporary paragraph has no matching block. Anchoring to the
        // preceding list would scroll back by the entire height of that list.
        if (!section.hasAttribute("data-start")) return;
        const block = blockAt(start);
        if (block) scroller.scrollBy(0, block.getBoundingClientRect().top - top);
    }

    function resize() {
        if (!active || active.inline) return;
        const field = active.field;
        field.style.height = "0px";
        field.style.height = field.scrollHeight + "px";
    }

    // A closing fence typed or pasted as example code must not turn
    // everything following the block into code on the next render.
    function extendFence(value) {
        const {field, start, end, prefix} = active;
        const bounds = codeBounds(field.closest("pre"));
        if (!bounds) return false;
        const left = bounds.start, right = adjusted(bounds.end);
        const opening = source.slice(left, start) + prefix;
        const marker = opening.match(/^[\t >]*(\x60{3,}|~{3,})[^\r\n]*\r?\n/)?.[1];
        if (!marker) return false;
        let size = marker.length;
        for (const [, run] of field.value.matchAll(/^ {0,3}(\x60{3,}|~{3,})[ \t]*$/gm)) {
            if (run[0] === marker[0]) size = Math.max(size, run.length + 1);
        }
        if (size === marker.length) return false;
        const fence = marker[0].repeat(size);
        const closing = source.slice(end, right).replace(/(\x60{3,}|~{3,})(?=[ \t]*$)/,
            run => run.length < size ? fence : run);
        const head = opening.replace(marker, fence);
        const selection = fieldSelection();
        replace(left, right, head + value.replace(/\n/g, eol()) + closing, true);
        render();
        restoreHistory({...selection, start: left + head.length});
        return true;
    }

    function saveValue(value) {
        const {start, end} = active;
        if (active.part) value = markdownEngine.encodePart(active.part, value);
        if (!active.inline && /(?:\x60{3}|~{3})/.test(value) && extendFence(value)) return;
        // Erasing the only character typed in a draft also undoes its
        // separator and list marker. Navigation can then discard it cleanly.
        if (!value && start < end && (active.originalStart < start || active.suffix) && active.originalStart === active.originalEnd) {
            active.prefix = source.slice(active.originalStart, start);
            replace(active.originalStart, end + active.suffix.length, "", true);
            active.start = active.end = active.originalStart;
            active.separate = true;
            return;
        }
        const change = markdownEngine.change(source.slice(start, end), value);
        if (!change) return;
        const prefix = active.prefix;
        const text = prefix + change.text.replace(/\n/g, eol());
        replace(start + change.start, start + change.end, text + (start === end ? active.suffix : ""), active.separate);
        active.separate = false;
        active.start += prefix.length;
        active.prefix = "";
        active.end += text.length - (change.end - change.start);
    }

    // Range.toString() and textContent omit replaced elements. Count
    // rendered breaks and images in the same units as MarkdownInline.
    // WebKit's placeholder BR in an empty editor has no source offset.
    function inlineText(element, range) {
        const objects = element.matches(".inline-editor") ? "img" : "br,img";
        if (!element.querySelector(objects)) return range ? range.toString() : element.textContent;
        const fragment = range ? range.cloneContents() : element.cloneNode(true);
        for (const node of fragment.querySelectorAll(objects)) node.replaceWith(node.matches("img") ? "\uFFFC" : "\n");
        return fragment.textContent;
    }

    function selectionOffsets() {
        if (!active) return [0, 0];
        const {field, inline} = active;
        if (!inline) return [field.selectionStart, field.selectionEnd];
        const selection = getSelection();
        if (!selection.rangeCount || !field.contains(selection.anchorNode) || !field.contains(selection.focusNode)) {
            return active.selection;
        }
        const range = selection.getRangeAt(0);
        const prefix = document.createRange();
        prefix.selectNodeContents(field);
        prefix.setEnd(range.startContainer, range.startOffset);
        const start = inlineText(field, prefix).length;
        return [start, start + inlineText(field, range).length];
    }

    function textPoint(field, index) {
        const walker = document.createTreeWalker(field, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
            if (node.nodeType === Node.TEXT_NODE) {
                if (index <= node.length) return [node, index];
                index -= node.length;
            } else if (node.matches("img,br")) {
                if (index <= 1) return [node.parentNode, [...node.parentNode.childNodes].indexOf(node) + index];
                index--;
            }
        }
        return [field, field.childNodes.length];
    }

    function selectText(from, to, backwards = false) {
        const {field, inline} = active;
        field.focus({preventScroll: true});
        if (!inline) return field.setSelectionRange(from, to, backwards ? "backward" : "forward");
        getSelection().setBaseAndExtent(...textPoint(field, backwards ? to : from), ...textPoint(field, backwards ? from : to));
        active.selection = [from, to];
        updateTools();
    }

    function selectedStyle(kind, from, to) {
        return active?.pending.get(kind) ?? !!active?.inline?.covering(kind, from, to);
    }

    // A block command replaces the entire section. A nested paragraph
    // shares its section with siblings and only supports inline commands.
    function nestedPart() {
        return active?.part && active.field.closest("section").dataset.kind !== "code";
    }

    function updateTools() {
        tools.hidden = !editable;
        if (!editable) return;
        const [from, to] = selectionOffsets();
        if (active) {
            if (active.selection[0] !== from || active.selection[1] !== to) active.pending.clear();
            active.selection = [from, to];
        }
        const parts = documentSelection ? selectedDocumentParts() : active?.list ? selectedListParts() : [];
        const heading = documentSelection ? commonHeading(parts) : active?.field.closest("h1,h2,h3,h4,h5,h6");
        const level = heading?.tagName.slice(1);
        const format = tools.querySelector("[data-menu=format] span");
        const inTable = !documentSelection && !!activeCell();
        const title = inTable ? labels.table : level ? "H" + level : labels.body;
        tools.querySelector("[data-menu=table]").hidden = !inTable;
        const multi = documentSelection || !!active?.list;
        const canConvert = documentSelection && canChangeBlocks(parts);
        tools.querySelector("[data-menu=list]").disabled = documentSelection ? !canConvert && !listOnly(parts) :
            inTable || nestedPart() || (multi && !parts.length);
        tools.querySelector("[data-menu=format]").disabled = multi && !canConvert;
        tools.querySelector("[data-menu=styling]").disabled = multi && !parts.length;
        if (format.textContent !== title) format.textContent = title;
        for (const button of tools.querySelectorAll("[data-format]")) {
            const kind = button.dataset.format;
            button.setAttribute("aria-pressed", multi ? selectionHasStyle(parts, kind) : selectedStyle(kind, from, to));
            button.disabled = multi ? !parts.length : !!active && !active.inline;
        }
    }

    function applyInline(from, to, reparse = false) {
        const value = active.inline.markdown();
        const cell = activeCell();
        if (cell && active.inline.text.length > 40) cell.classList.remove("compact");
        const encoded = cell ? value.replaceAll("|", "\\|") : value;
        const shape = cell && cellShape.get(cell);
        if (shape && (value && shape.prefix || !value && shape.empty && active.end > active.start)) {
            // Inserting delimiters changes the mapping for the rest of the
            // row. Refresh it in the same undo step as the user's edit.
            const start = +cell.closest("section").dataset.start;
            const row = cell.parentElement.rowIndex, column = cell.cellIndex;
            replace(active.start, active.end, value ? shape.prefix + encoded + shape.suffix : shape.empty, true);
            render();
            focusCell(start, row, column);
            if (!active) return;
        } else saveValue(encoded);
        if (reparse) {
            const parsed = new MarkdownInline(value);
            const removed = active.inline.text.length - parsed.text.length;
            active.inline = parsed;
            from = Math.max(0, from - removed);
            to = Math.max(0, to - removed);
        }
        active.inline.draw(active.field);
        selectText(from, to);
    }

    function editText(from, to, text) {
        if (activeCell()) text = text.replace(/[\r\n]+/g, " ");
        // A newly inserted line must have its own caret position, including
        // at the end of a paragraph containing collapsed soft breaks.
        if (text.includes("\n")) active.field.style.whiteSpace = "";
        const {inline, pending} = active;
        inline.edit(from, to, text);
        const caret = from + text.length;
        if (text.trim()) {
            for (const [kind, enable] of pending) inline.format(kind, from, caret, enable);
            pending.clear();
        }
        applyInline(caret, caret, /[*_~=\x60\]]/.test(text));
    }

    function input(event) {
        const {field, inline} = active;
        if (!inline) {
            saveValue(field.value);
            resize();
            return;
        }
        if (event.isComposing) return;
        const value = inlineText(field);
        if (inline.text === value) return;
        const {from, to} = active.before || {from: active.selection[0], to: active.selection[1]};
        // WebKit can also replace neighbouring whitespace or smart quotes
        // in the DOM. Only insert what the user typed at the saved caret.
        if (active.before && event.inputType === "insertText" && event.data != null &&
            value.length === inline.text.length - (to - from) + event.data.length) {
            editText(from, to, event.data);
            return;
        }
        // Prefer the actual edit range when repeated text makes a diff ambiguous.
        const end = value.length - (inline.text.length - to);
        if (end >= from && value.startsWith(inline.text.slice(0, from)) && value.endsWith(inline.text.slice(to))) {
            editText(from, to, value.slice(from, end));
        } else {
            const change = markdownEngine.change(inline.text, value);
            if (change) editText(change.start, change.end, change.text);
        }
    }

    function format(kind) {
        if (documentSelection) return formatDocument(kind);
        if (!active) appendParagraph();
        if (active.list) return formatList(kind);
        if (!active.inline) return;
        const [from, to] = selectionOffsets();
        const enable = !selectedStyle(kind, from, to);
        if (kind === "link") return linkEditor(from, to);
        if (from === to) {
            active.pending.set(kind, enable);
            selectText(from, to);
            return;
        }
        active.inline.format(kind, from, to, enable);
        active.separate = true;
        applyInline(from, to);
        active.separate = true;
    }

    function closeMenu() {
        if (choices.querySelector("input")) post("linkField", {enabled: false});
        choices.hidden = true;
        choices.replaceChildren();
        for (const button of tools.querySelectorAll("[aria-expanded]")) button.setAttribute("aria-expanded", "false");
    }

    function popover(button, title) {
        closeMenu();
        closeOutline();
        const body = document.createElement("div");
        const caption = document.createElement("h6");
        caption.textContent = title;
        body.append(caption);
        choices.append(body);
        button.setAttribute("aria-expanded", "true");
        choices.hidden = false;
        const rect = button.getBoundingClientRect();
        const center = rect.left + rect.width / 2;
        const left = Math.max(5, Math.min(center - choices.offsetWidth / 2, innerWidth - choices.offsetWidth - 5));
        choices.style.left = left + "px";
        choices.style.top = (rect.bottom + 11) + "px";
        choices.style.setProperty("--pointer", (center - left) + "px");
        return body;
    }

    function linkEditor(from, to) {
        const {inline} = active;
        const existing = inline.covering("link", from, to);
        if (existing) ({from, to} = existing);
        linkPopover(existing, url => {
            if (from === to && url) {
                inline.edit(from, to, url);
                to += url.length;
            }
            if (to > from) inline.format("link", from, to, !!url, url);
            active.separate = true;
            applyInline(from, to);
            active.separate = true;
        }, () => selectText(from, to));
    }

    function linkPopover(existing, applyURL, cancel) {
        const menu = popover(tools.querySelector("[data-format=link]"), labels.link);
        const controls = document.createElement("div");
        controls.className = "link-controls";
        const input = document.createElement("input");
        input.setAttribute("aria-label", labels.link);
        input.placeholder = "https://";
        input.value = existing?.href ?? existing?.close.match(/^\]\((.*)\)$/)?.[1] ?? "";
        const apply = document.createElement("button");
        apply.textContent = "✓";
        setLabel(apply, labels.link);
        function confirm() {
            const url = input.value.trim().replace(/[\s()]/g, c => "%" + c.charCodeAt(0).toString(16).padStart(2, "0"));
            closeMenu();
            applyURL(url);
        }
        apply.onclick = confirm;
        input.onkeydown = e => {
            // Confirming restores the selection in the document. Don't let
            // WebKit insert the same Return into that restored selection.
            if (e.key === "Enter" || e.key === "Escape") e.preventDefault();
            if (e.key === "Enter") confirm();
            if (e.key === "Escape") { closeMenu(); cancel(); }
            e.stopPropagation();
        };
        controls.append(input, apply);
        menu.append(controls);
        post("linkField", {enabled: true});
        input.focus();
        input.select();
    }

    const languages = {
        swift: "Swift", javascript: "JavaScript", typescript: "TypeScript", python: "Python",
        bash: "Shell", json: "JSON", html: "HTML", css: "CSS", sql: "SQL", c: "C",
        cpp: "C++", csharp: "C#", java: "Java", go: "Go", rust: "Rust", yaml: "YAML"
    };

    function listStyle(row) {
        if (!row) return "none";
        if (row.querySelector(":scope > input, :scope > p:first-child > input")) return "tasks";
        return row.parentElement.tagName === "OL" ? "numbers" : "bullets";
    }

    function listOnly(parts) {
        return parts.length > 0 && parts.every(p => p.block.matches("[data-kind=list]:not([data-parts])") &&
            p.target.matches("span[data-start]"));
    }

    function currentList() {
        if (!active?.list) return listStyle(active?.field.closest("li"));
        const styles = new Set(selectedListParts().map(part => listStyle(part.label.closest("li"))));
        return styles.size === 1 ? styles.values().next().value : null;
    }

    function showMenu(button, menu = button.dataset.menu) {
        const field = documentSelection ? null : active?.field;
        const parts = documentSelection ? selectedDocumentParts() : active?.list ? selectedListParts() : null;
        const canConvert = documentSelection && canChangeBlocks(parts);
        if (menu === "table" && !activeCell()) return;
        if (menu === "format" && !documentSelection && activeCell()) menu = "table";
        const code = field?.closest("pre");
        const heading = documentSelection ? commonHeading(parts) : field?.closest("h1,h2,h3,h4,h5,h6");
        const list = documentSelection ? (listOnly(parts) ? listStyle(parts[0].target.closest("li")) : "none") : currentList();
        const body = popover(button, labels[menu]);
        if (menu === "table") {
            const {model, row, column} = tableSelection();
            for (const group of MarkdownTable.groups) {
                if (group !== MarkdownTable.groups[0]) body.append(document.createElement("hr"));
                for (const action of group) {
                    const item = document.createElement("button");
                    item.dataset.action = action;
                    item.textContent = labels[action];
                    item.disabled = !model.canEdit(action, row, column);
                    item.onclick = () => { closeMenu(); editTable(action); };
                    body.append(item);
                }
            }
            return;
        }
        const [from, to] = selectionOffsets();
        function item(action, icon, checked, text = labels[action]) {
            const option = document.createElement("button");
            option.dataset.action = action;
            option.setAttribute("aria-checked", !!checked);
            if (icon) {
                const symbol = document.createElement("small");
                symbol.textContent = icon;
                option.append(symbol);
            }
            option.append(text);
            const inline = action === "code" || action === "mark";
            option.disabled = parts ? menu !== "list" && !inline && action !== "table" && !canConvert :
                inline ? !!active && !active.inline : action !== "table" &&
                (nestedPart() || !!field?.closest("td, th") || (!!active && !active.inline && !code));
            option.onclick = () => {
                if (action === "fence") return showMenu(button, "fence");
                closeMenu();
                if (action === "code" || action === "mark") format(action);
                else if (action === "table") insertTable();
                else if (!checked) changeBlock(action);
            };
            body.append(option);
        }
        if (menu === "fence") {
            for (const [lang, title] of Object.entries(languages)) item(lang, "", code?.dataset.language === lang, title);
        } else if (menu === "list") {
            item("none", "¶", list === "none");
            item("bullets", "☷", list === "bullets");
            item("numbers", "1.", list === "numbers");
            item("tasks", "☑", list === "tasks");
        } else {
            if (menu === "format") {
                item("body", "", documentSelection ? parts.every(p => p.block.dataset.kind === "paragraph") :
                    !heading && !code && !field?.closest("blockquote"));
                for (let i = 1; i <= 6; i++) item("h" + i, "", heading?.tagName === "H" + i, labels.heading + " " + i);
            } else {
                const quoted = documentSelection ? parts.every(p => p.block.dataset.kind === "blockquote") : !!field?.closest("blockquote");
                item("none", "¶", documentSelection ? parts.every(p => p.block.dataset.kind === "paragraph") :
                    !quoted && !code && list === "none" && !heading);
                item("quote", "❝", quoted);
                item("code", "{ }", parts ? selectionHasStyle(parts, "code") : selectedStyle("code", from, to));
                item("mark", "▰", parts ? selectionHasStyle(parts, "mark") : selectedStyle("mark", from, to));
            }
            item("plain", "≡", code?.dataset.language === "");
            item("fence", "⟪⟫", !!code?.dataset.language);
            body.append(document.createElement("hr"));
            item("table", "⊞", false, activeCell() ? labels.insertTable : labels.table);
        }
    }

    tools.onmousedown = e => e.preventDefault();
    choices.onmousedown = e => { if (!e.target.matches("input")) e.preventDefault(); };
    tools.onclick = e => {
        const button = e.target.closest("button");
        if (!button) return;
        // A drag in the rendered page can end without a click. Adopt that
        // selection before a toolbar action, even if a different block had focus.
        const selection = getSelection();
        if (!documentSelection && !active?.list && !selection.isCollapsed && main.contains(selection.anchorNode) &&
            !active?.field.contains(selection.anchorNode)) {
            const node = selection.anchorNode;
            const element = node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
            const block = element.closest("section[data-start]");
            if (!block || !block.contains(selection.focusNode)) return;
            editBlock(block, element, e);
        }
        const wasOpen = button.getAttribute("aria-expanded") === "true";
        closeMenu();
        if (wasOpen) return;
        if (button.dataset.menu) showMenu(button);
        else format(button.dataset.format);
    };

    function currentBlockEnd() {
        if (documentSelection) return adjusted(+documentRange().last.block.dataset.end);
        const block = active?.field.closest("section");
        if (!block?.hasAttribute("data-end")) return active?.end ?? source.length;
        return Math.max(active.end, adjusted(+block.dataset.end));
    }

    function insertTable() {
        const end = currentBlockEnd();
        const gap = paragraphGap(end);
        const table = ["| " + labels.column + " 1 | " + labels.column + " 2 |", "| --- | --- |", "|  |  |"].join(eol());
        // A paragraph following a heading may have only one newline before it.
        // Leave a blank line so the parser doesn't consume it as a table row.
        replace(end, end, gap + table + trailingGap(end), true);
        render();
        focusCell(end + gap.length, 0, 0);
    }

    function activeCell() {
        return active?.field.closest("th[data-start],td[data-start]");
    }

    function tableSelection() {
        const cell = activeCell();
        const block = cell.closest("section");
        const start = +block.dataset.start, end = adjusted(+block.dataset.end);
        return {start, end, model: new MarkdownTable(source.slice(start, end)),
            row: cell.parentElement.rowIndex, column: cell.cellIndex};
    }

    function focusCell(start, row, column) {
        const block = blockAt(start);
        const cell = block?.querySelector("table")?.rows[row]?.cells[column];
        if (!cell?.hasAttribute("data-start")) return;
        activate(block, cell, null, [0, +cell.dataset.end - +cell.dataset.start]);
        cell.scrollIntoView({block: "nearest", inline: "nearest"});
    }

    function editTable(action, nextColumn) {
        if (!activeCell()) return;
        const {start, end, model, row, column} = tableSelection();
        const edit = model.edit(action, row, column, labels.column + " " + (model.width + 1));
        if (!edit) return;
        if (!edit.text) return removeBlock(activeCell().closest("section"), start, end, fieldSelection());
        replace(start, end, edit.text, true);
        render();
        focusCell(start, edit.row, nextColumn ?? edit.column);
    }

    function moveCell(key, backwards) {
        const cell = activeCell();
        const step = backwards ? -1 : 1;
        const table = cell.closest("table");
        const width = table.rows[0].cells.length;
        const index = cell.parentElement.rowIndex * width + cell.cellIndex + step * (key === "Tab" ? 1 : width);
        if (index < 0) {
            const previous = neighbour(active.field, true, true);
            return previous ? moveTo(previous, true) : finish();
        }
        const row = Math.floor(index / width), column = index % width;
        if (row === table.rows.length) return editTable("rowBelow", column);
        const start = +cell.closest("section").dataset.start;
        render();
        focusCell(start, row, column);
    }

    function fencedBlock(body, language) {
        const fence = "\x60".repeat(Math.max(3, ...[...body.matchAll(/\x60+/g)].map(m => m[0].length + 1)));
        return fence + (language === "plain" ? "" : language) + eol() + body + eol() + fence;
    }

    function blockMarker(action, number = 1) {
        if (/^h[1-6]$/.test(action)) return "#".repeat(Number(action[1])) + " ";
        return {bullets: "- ", numbers: number + ". ", tasks: "- [ ] ", quote: "> "}[action] || "";
    }

    function changeBlock(action) {
        if (documentSelection) {
            const parts = selectedDocumentParts();
            if (listOnly(parts)) return changeSelectedList(action, parts);
            return changeDocumentBlocks(action);
        }
        if (!active) appendParagraph();
        if (nestedPart()) return;
        const {field, start, end, prefix} = active;
        const block = field.closest("section");
        const row = field.closest("li");
        const list = ["bullets", "numbers", "tasks"].includes(action);
        if (active.list || (list && row && field.closest("span[data-start]"))) return changeSelectedList(action);
        const selection = selectionOffsets();
        const lineStart = Math.max(source.lastIndexOf("\n", start - 1), source.lastIndexOf("\r", start - 1)) + 1;
        const draft = !block.hasAttribute("data-start");
        // A missing space after a list marker and the newline of an empty
        // fence are placeholders for typing, not uncommitted blocks.
        const draftRow = row && prefix && !field.closest("span[data-start]");
        const left = draftRow || (draft && prefix) ? start : row || draft ? lineStart : +block.dataset.start;
        const right = !row && !draft ? adjusted(+block.dataset.end) : end;
        const newline = eol();
        const body = active.part ? active.part.text.replace(/\n/g, newline) : source.slice(start, end);
        const marker = blockMarker(action);
        const fenced = action === "plain" || Object.hasOwn(languages, action);
        let value = marker + body;
        let gap = draft || draftRow ? prefix.match(/^[\r\n]*/)[0] : "";
        if (row && !draft && !list) {
            if (left > +block.dataset.start) gap = draftRow ? newline.repeat(2) : newline;
            if (right < adjusted(+block.dataset.end)) value += newline;
        }
        if (fenced) value = fencedBlock(body, action);
        if (!body && !fenced) {
            if (!draft && !draftRow) {
                replace(left, right, "", true);
                render();
                gap = paragraphGap(left);
            }
            // A new paragraph stays a draft until the first character is typed.
            const container = draft ? block : draftSection(left);
            let target = document.createElement("p");
            if (list) {
                const wrapper = document.createElement(action === "numbers" ? "ol" : "ul");
                const item = document.createElement("li");
                if (action === "tasks") {
                    const checkbox = document.createElement("input");
                    checkbox.disabled = true;
                    checkbox.type = "checkbox";
                    item.append(checkbox);
                }
                target = document.createElement("span");
                item.append(target);
                wrapper.append(item);
                container.replaceChildren(wrapper);
            } else {
                if (action === "quote") target = document.createElement("blockquote");
                if (/^h[1-6]$/.test(action)) target = document.createElement(action);
                container.replaceChildren(target);
            }
            begin(target, left, left, [0, 0], false, gap + marker, list ? "" : trailingGap(left));
            target.scrollIntoView({block: "nearest"});
            return;
        }
        replace(left, right, gap + value, true);
        render();
        const offset = left + gap.length;
        const current = blockAt(offset);
        if (!current?.hasAttribute("data-start")) return;
        const part = current.querySelector('span[data-start="' + (offset + marker.length) + '"]');
        activate(current, part, null, selection);
        active?.field.scrollIntoView({block: "nearest"});
    }

    // Let WebKit extend its own selection across visual lines. The editing
    // host must contain both endpoints, including those in nested lists.
    function extendListSelection() {
        const {field} = active;
        const list = field.closest("section[data-kind=list]");
        if (!list || !field.closest("li") || active.list) return;
        const selection = getSelection();
        const {anchorNode, anchorOffset, focusNode, focusOffset} = selection;
        if (!field.contains(anchorNode) || !field.contains(focusNode)) return;
        // A loose list can contain paragraphs and code between labels.
        // Use the same source-aware selection as a drag across those parts.
        if (active.part) {
            selectDocument(anchorNode, anchorOffset, focusNode, focusOffset);
            return;
        }
        active.list = list;
        list.contentEditable = "plaintext-only";
        list.focus({preventScroll: true});
        selection.setBaseAndExtent(anchorNode, anchorOffset, focusNode, focusOffset);
        list.onkeydown = event => {
            if (event.target !== list || event.isComposing) return;
            if (isVerticalSelection(event)) extendVerticalSelection(event);
            if (event.key === "Escape") {
                event.preventDefault();
                finish();
            }
        };
        list.onbeforeinput = event => {
            // Never let WebKit rewrite the list DOM behind the source model.
            event.preventDefault();
            if (event.inputType.startsWith("delete")) replaceListRange("");
            else if (event.inputType === "insertText" && event.data != null) replaceListRange(event.data);
            else if (event.inputType === "insertParagraph" || event.inputType === "insertLineBreak") {
                if (replaceListRange("") && active) continueBlock();
            }
        };
        list.onpaste = event => {
            event.preventDefault();
            const text = event.clipboardData.getData("text/plain").replace(/\r\n?/g, "\n");
            if (!pasteRows(text)) replaceListRange(text);
        };
    }

    function listPoint(node, offset, list = active?.list) {
        const element = node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
        const row = element.closest("li");
        const label = row?.querySelector(":scope > span, :scope > p:first-child > span");
        if (!label || !list?.contains(label)) return;
        const current = active && label.contains(active.field);
        if (!current && !label.hasAttribute("data-start")) return;
        const start = current ? active.start : adjusted(+label.dataset.start);
        const end = current ? active.end : adjusted(+label.dataset.end);
        const inline = current ? active.inline : new MarkdownInline(source.slice(start, end).replace(/\r\n?/g, "\n"));
        const prefix = document.createRange();
        prefix.selectNodeContents(label);
        if (label.contains(node)) prefix.setEnd(node, offset);
        else if (prefix.comparePoint(node, offset) < 0) prefix.collapse(true);
        return {label, start, end, inline, index: Math.min(inlineText(label, prefix).length, inline.text.length)};
    }

    function focusListLabel(start, from, to = from) {
        const label = main.querySelector('li span[data-start="' + start + '"]');
        if (!label) return;
        activate(label.closest("section"), label, null, [from, to]);
        active.field.scrollIntoView({block: "nearest"});
    }

    function listRange(list = active?.list) {
        const selection = getSelection();
        if (!selection.rangeCount) return;
        const range = selection.getRangeAt(0);
        const first = listPoint(range.startContainer, range.startOffset, list);
        const last = listPoint(range.endContainer, range.endOffset, list);
        if (!first || !last) return;
        const backwards = selection.anchorNode === range.endContainer && selection.anchorOffset === range.endOffset;
        return {first, last, backwards, domRange: range};
    }

    // Return inserts a draft row. Once typed, it has real source offsets in
    // the editor but won't get data-start on the label until the next render.
    const listLabels = list => list.querySelectorAll("span[data-start], li > span:has(> .inline-editor)");

    function selectedListParts(range = listRange(), wholeRows = false) {
        if (!range) return [];
        const {first, last} = range;
        if ([first, last].some(item => !item.label.hasAttribute("data-start") && item.start === item.end)) return [];
        const parts = [];
        for (const label of listLabels(active.list)) {
            if (!range.domRange.intersectsNode(label)) continue;
            const item = label === first.label ? first : label === last.label ? last : listPoint(label, 0);
            const from = label === first.label ? first.index : 0;
            const to = label === last.label ? last.index : item.inline.text.length;
            if (to > from || (wholeRows && label !== last.label)) parts.push({...item, from, to});
            if (label === last.label) break;
        }
        return parts;
    }

    function selectionHasStyle(parts, kind) {
        return parts.length > 0 && parts.every(p => p.inline.covering(kind, p.from, p.to));
    }

    // Rewrite the prefixes in one source edit. Keep the content between
    // markers verbatim, including inline Markdown and original line endings.
    function changeSelectedList(action, across) {
        if (!["none", "bullets", "numbers", "tasks"].includes(action)) return;
        const block = across ? across[0].block : active.field.closest("section");
        const range = across ? documentRange() : active.list && listRange();
        const [from, to] = selectionOffsets();
        const parts = across ? across.map(p => ({...p, label: p.target})) : active.list ? selectedListParts(range, true) : [{
            label: active.field.closest("span[data-start]"), start: active.start,
            end: active.end, from, to
        }];
        if (!parts.length) return;
        const first = parts[0], last = parts.at(-1);
        const lineStart = at => Math.max(source.lastIndexOf("\n", at - 1), source.lastIndexOf("\r", at - 1)) + 1;
        const left = lineStart(first.start);
        const plain = action === "none";
        const selected = new Set(parts.map(item => item.label));
        const counters = new Map(), shifts = new Map();
        let value = plain && left > +block.dataset.start ? eol() : "";
        let cursor = left, firstStart, lastStart;
        for (const label of listLabels(across ? main : block)) {
            const row = label.closest("li");
            if (!row) continue;
            const group = row.parentElement;
            const shift = shifts.get(group.closest("li")) || 0;
            // Preserve the nesting of unselected children when the new
            // marker changes the column where the parent text starts.
            if (!selected.has(label) && (!shift || plain)) continue;
            const start = active && label.contains(active.field) ? active.start : adjusted(+label.dataset.start);
            const line = lineStart(start);
            const prefix = source.slice(line, start).match(/^([ \t]*)((?:[-+*]|\d+[.)])[ \t]*)(?:\[([ xX])\][ \t]+)?$/);
            if (!prefix) return;
            const indent = shift < 0 ? prefix[1].slice(0, shift) : prefix[1] + " ".repeat(shift);
            value += source.slice(cursor, line) + (plain ? "" : indent);
            if (!selected.has(label)) {
                shifts.set(row, shift);
                cursor = line + prefix[1].length;
                continue;
            }
            const number = (counters.get(group) || 0) + 1;
            counters.set(group, number);
            const marker = action === "numbers" ? number + ". " : plain ? "" : "- ";
            const task = action === "tasks" ? "[" + (prefix[3] || " ") + "] " : "";
            shifts.set(row, shift + marker.length - prefix[2].length);
            value += marker + task;
            lastStart = left + value.length;
            firstStart ??= lastStart;
            cursor = start;
        }
        if (plain && last.end < adjusted(+last.label.closest("section").dataset.end)) {
            value += source.slice(cursor, last.end) + eol();
            cursor = last.end;
        }
        replace(left, cursor, value, true);
        render();
        if (plain) {
            const block = blockAt(firstStart);
            if (block?.dataset.kind === "paragraph") {
                const beforeLast = new MarkdownInline(source.slice(firstStart, lastStart).replace(/\r\n?/g, "\n")).text;
                activate(block, null, null, [first.from, beforeLast.length + last.to]);
            }
        } else if (first === last) {
            focusListLabel(firstStart, first.from, first.to);
        } else {
            selectListRange(firstStart, first.from, lastStart, last.to, range.backwards);
        }
    }

    function formatList(kind) {
        const range = listRange();
        const parts = selectedListParts(range);
        if (parts.length) formatParts(kind, parts, editingSelection());
    }

    function selectListRange(start, from, last, to, backwards) {
        const target = main.querySelector('li span[data-start="' + (backwards ? start : last) + '"]');
        if (!target) return;
        // Changing only part of a nested list may split it into two
        // top-level lists. Both endpoints still belong to the selection.
        const anchor = main.querySelector('li span[data-start="' + (backwards ? last : start) + '"]');
        if (anchor && anchor.closest("section") !== target.closest("section")) {
            return restoreDocument({start, from, last, to, backwards});
        }
        focusListLabel(backwards ? last : start, backwards ? to : from);
        if (!active) return;
        extendListSelection();
        getSelection().extend(...textPoint(target, backwards ? from : to));
    }

    const listPrefix = /^([ \t]*)([-+*]|\d+[.)])([ \t]+)(\[[ xX]\][ \t]+)?/;

    function nextMarker(list, distance) {
        const bullet = list[2].replace(/^\d+/, n => String(Number(n) + distance));
        return list[1] + bullet + list[3] + (list[4]?.replace(/[xX]/, " ") || "");
    }

    // A draft's marker isn't in the source yet. Insert a pasted list once,
    // keeping explicit check states and the destination's nesting. Plain
    // lines behave like consecutive Returns in the current list.
    function pasteRows(text) {
        if (!active.field.closest("li") || active.part) return false;
        const rows = text.replace(/\n$/, "").split("\n");
        if (rows.some(row => !row.trim())) return false;
        const marked = rows.every(row => listPrefix.test(row));
        if (!marked && (rows.length === 1 || rows.some(row => listPrefix.test(row)))) return false;
        const range = active.list && listRange();
        if (active.list && !range) return false;
        const {start, inline, prefix} = active;
        const [from, to] = selectionOffsets();
        const first = range ? range.first : {start, inline, index: from};
        const last = range ? range.last : {end: active.end, inline, index: to};
        const draft = first.start === start && prefix;
        const line = draft ? start : source.lastIndexOf("\n", first.start - 1) + 1;
        const marker = draft ? prefix.replace(/^[\r\n]+/, "") : source.slice(line, first.start);
        const list = marker.match(listPrefix);
        if (!list || marker !== list[0]) return false;
        const head = first.inline.fragment(0, first.index);
        const tail = last.inline.fragment(last.index, last.inline.text.length);
        if (marked && (head || tail)) return false;
        const indent = marked ? rows.reduce((min, row) => Math.min(min, row.match(listPrefix)[1].length), Infinity) : 0;
        const lines = rows.map((row, i) => marked ? list[1] + row.slice(indent) :
            (i ? nextMarker(list, i) : marker + head) + row);
        const body = (draft ? prefix.slice(0, -marker.length) : "") + lines.join(eol());
        replace(line, last.end, body + tail.replace(/\n/g, eol()), true);
        render();
        restoreHistory({offset: line + body.length});
        return true;
    }

    // A selection from one label's start to the next excludes the final
    // item's own number, indentation and checked state. Both simple lists
    // and lists containing paragraphs use the same source boundaries.
    function replaceWholeItems(first, last, value, selection) {
        if (first.index || last.index || first.start === last.start) return null;
        const lineStart = at => source.lastIndexOf("\n", at - 1) + 1;
        const left = lineStart(first.start), right = lineStart(last.start);
        const marker = source.slice(right, last.start);
        const prefix = source.slice(left, first.start);
        if (prefix.match(listPrefix)?.[0] !== prefix || marker.match(listPrefix)?.[0] !== marker) return null;
        replace(left, last.start, marker + value.replace(/\n/g, eol()), true, selection);
        return left + marker.length;
    }

    function replaceListRange(value) {
        const range = listRange();
        if (!range) return false;
        const {first, last} = range;
        let start = last.label.hasAttribute("data-start") ? replaceWholeItems(first, last, value) : null;
        if (start === null) {
            start = first.start;
            const left = first.inline.fragment(0, first.index);
            const right = last.inline.fragment(last.index, last.inline.text.length);
            replace(start, last.end, (left + value + right).replace(/\n/g, eol()), true);
        }
        render();
        focusListLabel(start, first.index + value.length);
        return true;
    }

    function restoreSingleLabel() {
        const {field, list} = active;
        const s = getSelection();
        if (!list.contains(s.anchorNode) || !list.contains(s.focusNode)) return;
        if (field.contains(s.anchorNode) && field.contains(s.focusNode)) {
            const {anchorNode, anchorOffset, focusNode, focusOffset} = s;
            active.list = null;
            list.removeAttribute("contenteditable");
            list.onkeydown = list.onbeforeinput = list.onpaste = null;
            field.focus({preventScroll: true});
            s.setBaseAndExtent(anchorNode, anchorOffset, focusNode, focusOffset);
        } else if (s.isCollapsed) {
            const point = listPoint(s.focusNode, s.focusOffset);
            if (!point) return;
            finish();
            focusListLabel(point.start, point.index);
        }
    }

    // At visual edges transfer editing to the next label, cell or block.
    function neighbour(field, backwards, vertical) {
        const cell = activeCell();
        if (vertical && cell) {
            const row = cell.parentElement.rowIndex + (backwards ? -1 : 1);
            const next = cell.closest("table").rows[row]?.cells[cell.cellIndex];
            if (next?.hasAttribute("data-start")) return next;
        }
        const current = field.closest("section");
        const sibling = backwards ? "previousElementSibling" : "nextElementSibling";
        for (let block = current; block; block = block[sibling]) {
            if (block.dataset.kind === "hr") continue;
            if (block === current && vertical && cell) continue;
            const parts = [...block.querySelectorAll("[data-start]")];
            if (!parts.length) {
                if (block.matches("[data-kind=list],[data-kind=table],[data-parts]")) continue;
                if (block !== current && block.hasAttribute("data-start")) return block;
                continue;
            }
            if (backwards) parts.reverse();
            if (block !== current) return parts[0];
            const side = backwards ? Node.DOCUMENT_POSITION_PRECEDING : Node.DOCUMENT_POSITION_FOLLOWING;
            const next = parts.find(el => !el.contains(field) && field.compareDocumentPosition(el) & side);
            if (next) return next;
        }
    }

    function wraps(field) {
        return field.offsetHeight > 1.5 * parseFloat(getComputedStyle(field).lineHeight);
    }

    function revealEditor() {
        const {field, inline} = active;
        field.scrollIntoView({block: "nearest", inline: "nearest"});
        if (inline || !field.closest("pre")) return;
        // The textarea grows to its content height. Revealing the element
        // alone can leave a restored caret offscreen in either direction.
        const at = field.selectionDirection === "backward" ? field.selectionStart : field.selectionEnd;
        const before = field.value.slice(0, at);
        const style = getComputedStyle(field);
        if (field.scrollWidth > field.clientWidth) {
            const measure = document.createElement("span");
            measure.style.cssText = "position:absolute;visibility:hidden;white-space:pre";
            measure.textContent = before.slice(before.lastIndexOf("\n") + 1);
            field.parentElement.append(measure);
            const x = measure.getBoundingClientRect().width + parseFloat(style.paddingLeft);
            measure.remove();
            if (x < field.scrollLeft || x > field.scrollLeft + field.clientWidth - 4) {
                field.scrollLeft = Math.max(0, x - field.clientWidth / 2);
            }
        }
        const height = parseFloat(style.lineHeight);
        const top = field.getBoundingClientRect().top + parseFloat(style.paddingTop) +
            (before.split("\n").length - 1) * height;
        const margin = parseFloat(style.scrollMarginTop);
        if (top < margin) scroller.scrollBy(0, top - margin);
        else if (top + height > innerHeight) scroller.scrollBy(0, top + height - innerHeight + 8);
    }

    function moveTo(target, backwards, column = null) {
        const offset = adjusted(+target.dataset.start);
        const isPart = !target.matches("section");
        finish();
        const selector = (isPart ? "section " : "section") + '[data-start="' + offset + '"]';
        const next = main.querySelector(selector + cellSelector(target.cellIndex));
        if (!next) return;
        activate(next.closest("section"), isPart ? next : null, null, [0, 0]);
        if (!active) return;
        const {field, inline} = active;
        const value = inline ? inline.text : field.value;
        let at = backwards ? value.length : 0;
        if (column !== null) {
            const flowing = field.style.whiteSpace === "normal";
            let start = backwards && !flowing ? value.lastIndexOf("\n") + 1 : 0;
            let end = backwards || flowing ? value.length : value.split("\n", 1)[0].length;
            // Enter a wrapped paragraph on the visual line nearest the old caret.
            if (inline && wraps(field)) {
                selectText(at, at);
                getSelection().modify("move", backwards ? "backward" : "forward", "lineboundary");
                if (backwards) start = selectionOffsets()[0];
                else end = selectionOffsets()[0];
            }
            at = Math.min(start + column, end);
            if (/[\uDC00-\uDFFF]/.test(value.charAt(at))) at--;
        }
        selectText(at, at);
        revealEditor();
    }

    function navigate(key) {
        const {field, inline} = active;
        const [from, to] = selectionOffsets();
        const value = inline ? inline.text : field.value;
        const backwards = key === "ArrowLeft" || key === "ArrowUp";
        const vertical = key === "ArrowUp" || key === "ArrowDown";
        if (from !== to && !(vertical && activeCell())) return false;
        let column = null;
        if (!vertical) {
            if (from !== (backwards ? 0 : value.length)) return false;
        } else {
            const flowing = field.style.whiteSpace === "normal";
            if (!flowing && (backwards ? value.slice(0, from) : value.slice(to)).includes("\n")) return false;
            if (inline && value.length && getSelection().rangeCount) {
                const caret = getSelection().getRangeAt(0).getBoundingClientRect();
                const box = field.getBoundingClientRect();
                const gap = backwards ? caret.top - box.top : box.bottom - caret.bottom;
                if (caret.height && gap > parseFloat(getComputedStyle(field).lineHeight) / 2) return false;
            }
            column = flowing ? from : from - value.slice(0, from).lastIndexOf("\n") - 1;
        }
        const target = neighbour(field, backwards, vertical);
        if (!target && key === "ArrowDown") {
            // Return grows a table. Down also lets the writer leave a table
            // at the end of the document without adding another row.
            if (activeCell()) {
                paragraphDraft(currentBlockEnd());
                return true;
            }
            if (field.closest("li") && !field.closest("span[data-start]")) return leaveEmpty("Enter");
        }
        if (!target) return false;
        if (vertical && inline && wraps(field) && from === to) {
            getSelection().modify("extend", "backward", "lineboundary");
            column = getSelection().toString().length;
        }
        moveTo(target, backwards, column);
        return true;
    }

    function codeBounds(pre) {
        const block = pre?.closest("section[data-start]");
        if (!block) return;
        if (block.dataset.kind === "code") {
            return {start: +block.dataset.start, end: +block.dataset.end, block};
        }
        const part = mappedParts.get(pre.querySelector("code"));
        if (part?.blockStart != null) return {start: part.blockStart, end: part.blockEnd, block, nested: true};
    }

    function deleteCode(pre) {
        const bounds = codeBounds(pre);
        if (!bounds) return false;
        const {block, nested} = bounds;
        const editing = active && pre.contains(active.field);
        let left = adjusted(bounds.start), right = adjusted(bounds.end);
        if (editing) right = Math.max(right, active.end);
        const code = pre.querySelector("code");
        const selection = editing ? fieldSelection() : {
            start: adjusted(+(code.dataset.start ?? block.dataset.start)), from: 0, to: 0
        };
        return removeBlock(block, left, right, selection, nested);
    }

    function removeBlock(block, left, right, selection, nested = false) {
        let gap = "";
        if (nested) {
            right += source.slice(right).match(/^(?:\r\n?|\n)?/)[0].length;
            // Adjacent blank lines may also carry a quote marker. Leave
            // exactly one when the block was surrounded by matching gaps.
            const blank = source.slice(0, left).match(/(?:^|[\r\n])([ \t>]*\r?\n)$/)?.[1];
            if (blank && source.startsWith(blank, right)) right += blank.length;
        } else {
            // Consume only the blank separator after this block. At EOF
            // keep the note's original final newline, if it had one.
            const next = block.nextElementSibling;
            const boundary = next?.hasAttribute("data-start") ? adjusted(+next.dataset.start) : source.length;
            if (!source.slice(right, boundary).trim()) right = boundary;
            const previous = block.previousElementSibling;
            if (right < source.length) gap = paragraphGap(left);
            else if (previous?.hasAttribute("data-end")) {
                const end = adjusted(+previous.dataset.end);
                if (!source.slice(end, left).trim()) {
                    left = end;
                    gap = source.match(/(?:\r\n?|\n)$/)?.[0] || "";
                }
            }
        }
        replace(left, right, gap, true, selection);
        render();
        if (!nested || !restoreHistory({offset: left})) paragraphDraft(left + gap.length);
        return true;
    }

    function leaveEmpty(key) {
        const {field, inline, start, end} = active;
        if (!inline || inline.text || activeCell() || active.part) return false;
        const row = field.closest("li");
        const block = field.closest("section");
        const draft = !block.hasAttribute("data-start") ||
            (row && !field.closest("span[data-start]"));
        if (!draft && !row) return false;
        const previous = neighbour(field, true, false);
        let offset = start;
        if (!draft) {
            // A previously saved empty item has a real marker in the source.
            const left = source.lastIndexOf("\n", start - 1) + 1;
            offset = left > 0 ? left - (source.endsWith("\r\n", left) ? 2 : 1) : 0;
            replace(offset, end, "", true);
        }
        if (key === "Backspace" && previous) {
            moveTo(previous, true);
        } else {
            paragraphDraft(offset);
        }
        return true;
    }

    // Each paragraph and list label has its own editing host. WebKit
    // cannot delete the separator between them, even just after Return.
    function joinAdjacent(backwards) {
        const {field, inline} = active;
        if (!inline || active.part || activeCell() || active.list) return false;
        const [from, to] = selectionOffsets();
        if (from !== to || from !== (backwards ? 0 : inline.text.length)) return false;
        const row = field.closest("li");
        const block = field.closest("section");
        const sibling = backwards ? "previousElementSibling" : "nextElementSibling";
        const adjacent = (row || block)[sibling];
        if (!adjacent) return false;
        let other;
        if (row) {
            const label = adjacent.querySelector(":scope > span[data-start], :scope > p > span[data-start]");
            if (!label || adjacent.querySelector("ul,ol") || row.querySelector("ul,ol")) return false;
            other = editorInfo(block, label);
        } else {
            if (block.dataset.kind && block.dataset.kind !== "paragraph" ||
                adjacent.dataset.kind !== "paragraph") return false;
            other = editorInfo(adjacent, null);
        }
        other.inline = new MarkdownInline(other.value);
        const [left, right] = backwards ? [other, active] : [active, other];
        const separator = source.slice(left.end, right.start);
        if (row ? !/^[ \t]*(?:\r?\n[ \t]*)+(?:[-+*]|\d+[.)])[ \t]+(?:\[[ xX]\][ \t]+)?$/.test(separator)
                : !/^\s+$/.test(separator)) return false;
        let start = left.end, end = right.start;
        // Splitting inside emphasis closes and reopens it. Remove only
        // matching delimiters, leaving links with different URLs intact.
        const caret = left.inline.text.length;
        const closing = left.inline.marks.filter(m => m.to === caret);
        const opening = right.inline.marks.filter(m => m.from === 0);
        for (const [i, mark] of closing.entries()) {
            if (mark.open !== opening[i]?.open || mark.close !== opening[i].close) break;
            start -= mark.close.length;
            end += mark.open.length;
        }
        replace(start, end, "", true);
        render();
        restoreHistory({start: left.start, from: caret, to: caret});
        return true;
    }

    // At the end of a block, Return creates a new editing surface. Defer
    // inserting its separator until the first keystroke, so Escape is clean.
    function continueBlock() {
        const {field, inline, start, end} = active;
        const [from, to] = selectionOffsets();
        if (!inline?.text || activeCell()) return false;
        const isRow = !!field.closest("li");
        const lineStart = source.lastIndexOf("\n", start - 1) + 1;
        const prefix = source.slice(lineStart, start);
        const list = isRow && prefix.match(listPrefix);
        // A loose item's label can start a sibling. A continuation paragraph
        // or a quote inside the item should stay within that part.
        if (active.part && !list) return false;
        if (isRow && list?.[0] !== prefix) return false;
        const marker = list ? nextMarker(list, 1) : "";
        const blockEnd = currentBlockEnd();
        if (to < inline.text.length) {
            // Whitespace at the split would otherwise become part of the
            // new list marker and move the editable label past its offset.
            const head = inline.fragment(0, from).replace(/[ \t]+$/, "").replace(/\n/g, eol());
            const tail = inline.fragment(to, inline.text.length).replace(/^[ \t]+/, "").replace(/\n/g, eol());
            const suffix = isRow ? "" : source.slice(end, blockEnd);
            const left = head + suffix + eol() + (marker || eol());
            const offset = start + left.length;
            replace(start, end + suffix.length, left + tail, true);
            render();
            const block = blockAt(offset);
            const part = block?.querySelector('[data-start="' + offset + '"]');
            if (block && (!list || part)) {
                activate(block, part, null, [0, 0]);
                active?.field.scrollIntoView({block: "nearest"});
            }
            return true;
        }
        if (from !== to) {
            editText(from, to, "");
            return continueBlock() || leaveEmpty("Enter");
        }
        if (!list) {
            paragraphDraft(blockEnd);
            return true;
        }
        finish();
        const row = main.querySelector('li [data-end="' + end + '"]')?.closest("li");
        if (!row) return true;
        // Insert after all children, including a code block's closing fence.
        const last = [...row.querySelectorAll("[data-end]")].at(-1);
        const offset = mappedParts.get(last)?.blockEnd ?? +last.dataset.end;
        const next = document.createElement("li");
        if (list[4]) {
            const checkbox = document.createElement("input");
            checkbox.type = "checkbox";
            checkbox.disabled = true;
            checkbox.contentEditable = "false";
            next.append(checkbox);
        }
        const span = document.createElement("span");
        next.append(span);
        row.after(next);
        begin(span, offset, offset, [0, 0], false, eol() + marker);
        active.field.scrollIntoView({block: "nearest"});
        return true;
    }

    // A list level follows its parent's content column. In particular,
    // "- [ ] " has the same nesting width as "- ", not six spaces.
    function rowMarker(row) {
        if (!row) return;
        const label = row.matches("[data-start]") ? row : row.querySelector("[data-start], .inline-editor");
        if (!label || label.closest("li") !== row) return;
        const at = active && label.contains(active.field) ? active.start : adjusted(+label.dataset.start);
        const line = source.lastIndexOf("\n", at - 1) + 1;
        const match = source.slice(line, at).match(listPrefix);
        if (match) return {line, pad: match[1], bullet: match[2], gap: match[3]};
    }

    function indentList(outdent, first, last, selection) {
        const group = first.parentElement;
        // Move whole sibling items, including an unselected child list,
        // continuation paragraph or fenced block in the final item.
        while (last && last.parentElement !== group) last = last.parentElement.closest("li");
        if (!last) return;
        const parent = outdent ? group.closest("li") : first.previousElementSibling;
        const marker = rowMarker(parent);
        if (!marker) return;
        const children = !outdent && parent.lastElementChild?.matches("ol,ul") ? parent.lastElementChild : null;
        const previous = outdent ? marker : rowMarker(children?.lastElementChild);
        const pad = outdent ? marker.pad : previous?.pad ?? marker.pad + " ".repeat(marker.bullet.length + marker.gap.length);
        let number = (parseInt(previous?.bullet, 10) || 0) + 1;
        const renumber = bullet => bullet.replace(/^\d+/, () => String(number++));

        if (active?.prefix && active.start === active.end && first === last && first.contains(active.field)) {
            // Return hasn't written this row yet. Keep Backspace and click
            // away free of empty markers, even after several Tab presses.
            const draft = active.prefix.trimStart().match(listPrefix);
            if (!draft) return;
            active.prefix = eol() + pad + renumber(draft[2]) + draft[3] + (draft[4] || "");
            if (outdent) {
                parent.after(first);
                if (!group.childElementCount) group.remove();
            } else {
                const list = children?.tagName === group.tagName ? children : document.createElement(group.tagName);
                if (!list.parentNode) parent.append(list);
                list.append(first);
            }
            selectText(0, 0);
            revealEditor();
            return;
        }

        const roots = new Map();
        for (let row = first; row; row = row.nextElementSibling) {
            const item = rowMarker(row);
            if (!item) return;
            roots.set(item.line, item);
            if (row === last) break;
        }
        const tail = [...last.querySelectorAll("[data-end], .inline-editor")].at(-1) || last;
        const end = active && tail.contains(active.field) ? active.end :
            adjusted(mappedParts.get(tail)?.blockEnd ?? +tail.dataset.end);
        const start = roots.keys().next().value;
        if (!(end > start)) return;
        const saved = {...selection};
        let oldPad, newPad;
        const value = source.slice(start, end).replace(/^[ \t]*(?=\S)(?:(?:\d+[.)]|[-+*])(?=[ \t]))?/gm, (prefix, index) => {
            const line = start + index;
            const item = roots.get(line);
            let replacement = prefix;
            if (item) {
                const bullet = renumber(item.bullet);
                replacement = pad + bullet;
                oldPad = item.pad + " ".repeat(item.bullet.length + item.gap.length);
                newPad = pad + " ".repeat(bullet.length + item.gap.length);
            } else if (prefix.startsWith(oldPad)) {
                replacement = newPad + prefix.slice(oldPad.length);
            }
            for (const key of ["start", "last"]) {
                if (selection[key] >= line) saved[key] += replacement.length - prefix.length;
            }
            return replacement;
        });
        replace(start, end, value, true, selection);
        render();
        restoreHistory(saved);
    }

    main.addEventListener("keydown", event => {
        if (event.key !== "Tab" || event.isComposing || event.metaKey || event.ctrlKey || event.altKey) return;
        if (event.target !== (documentSelection ? main : active?.list || active?.field)) return;
        event.preventDefault();
        const outdent = event.shiftKey;
        if (documentSelection || active.list) {
            const parts = documentSelection ? selectedDocumentParts() : selectedListParts(listRange(), true);
            const rows = parts.map(p => (p.label || p.target).closest("li"));
            if (rows.length && rows.every(Boolean)) indentList(outdent, rows[0], rows.at(-1), editingSelection());
        } else if (activeCell()) {
            moveCell("Tab", outdent);
        } else {
            const row = active.inline && active.field.closest("li");
            if (row) indentList(outdent, row, row, fieldSelection());
            else indentText(outdent);
        }
    }, {capture: true});

    // Text and code use the editor's indentation preference. Change the
    // leading whitespace in place so inline marks keep their delimiters.
    function indentText(outdent) {
        const {field, inline} = active;
        const value = inline?.text ?? field.value;
        active.before = fieldSelection();
        const {from, to, backwards} = active.before;
        let left = from, right = to;
        function edit(start, end, text) {
            if (inline) inline.edit(start, end, text);
            else field.setRangeText(text, start, end);
            const shift = at => at < start ? at : Math.max(start, at + text.length - (end - start));
            left = shift(left);
            right = shift(right);
        }
        if (from === to && !outdent) {
            edit(from, from, indent);
        } else if (from === to && inline && value.endsWith(indent, from)) {
            edit(from - indent.length, from, "");
        } else {
            const start = from ? value.lastIndexOf("\n", from - 1) + 1 : 0;
            const lines = [start];
            for (let i = start; i < to - 1; i++) if (value[i] === "\n") lines.push(i + 1);
            for (const at of lines.reverse()) {
                if (!outdent) edit(at, at, indent);
                else {
                    const count = value[at] === "\t" ? 1 : Math.min(tabWidth, value.slice(at).match(/^ */)[0].length);
                    if (count) edit(at, at + count, "");
                }
            }
        }
        if (value === (inline?.text ?? field.value)) {
            active.before = null;
            return;
        }
        active.separate = true;
        if (inline) {
            field.style.whiteSpace = "";
            applyInline(left, right);
            if (backwards) selectText(left, right, true);
        } else {
            selectText(left, right, backwards);
            saveValue(field.value);
        }
        active.separate = true;
        active.before = null;
        resize();
    }

    function begin(target, start, end, selection, raw = false, prefix = "", suffix = "") {
        const field = document.createElement(raw ? "textarea" : "span");
        const part = mappedParts.get(target);
        let value = part?.text ?? source.slice(start, end).replace(/\r\n?/g, "\n");
        if (target.matches("td,th")) value = value.replaceAll("\\|", "|");
        const inline = raw ? null : new MarkdownInline(value);
        if (!!active?.inline !== !!inline) post("inline", {enabled: !!inline});
        active = {start, end, originalStart: start, originalEnd: end, field, part, prefix, suffix, separate: true, inline, selection, pending: new Map()};
        if (raw) {
            field.className = "raw";
            if (target.matches("pre code")) field.wrap = "off";
            field.value = value;
        } else {
            field.contentEditable = "plaintext-only";
            field.className = "inline-editor";
            if (!breaks && value.includes("\n") && !value.includes("\n\n")) field.style.whiteSpace = "normal";
            field.setAttribute("role", "textbox");
            inline.draw(field);
            field.onpaste = event => {
                event.preventDefault();
                const text = event.clipboardData.getData("text/plain").replace(/\r\n?/g, "\n");
                if (!pasteRows(text)) editText(...selectionOffsets(), text);
            };
            field.oncompositionend = () => {
                if (active?.field === field) {
                    input({});
                    active.before = null;
                }
            };
        }
        field.spellcheck = !raw;
        field.setAttribute("autocorrect", "off");
        field.autocapitalize = "off";
        field.setAttribute("aria-label", labels.document);
        field.onbeforeinput = () => { active.before = fieldSelection(); };
        field.oninput = event => {
            input(event);
            if (!event.isComposing && active?.field === field) active.before = null;
        };
        field.onkeydown = e => {
            if (e.isComposing) return;
            if (inline && isVerticalSelection(e)) extendVerticalSelection(e);
            if (!e.metaKey && !e.ctrlKey && !e.altKey && !e.shiftKey) {
                const deleteAll = raw && (e.key === "Backspace" || e.key === "Delete") &&
                    field.selectionStart === 0 && field.selectionEnd === field.value.length;
                if ((deleteAll && deleteCode(field.closest("pre"))) ||
                    (e.key.startsWith("Arrow") && navigate(e.key)) ||
                    ((e.key === "Backspace" || e.key === "Enter") && leaveEmpty(e.key)) ||
                    ((e.key === "Backspace" || e.key === "Delete") && joinAdjacent(e.key === "Backspace"))) {
                    e.preventDefault();
                    return;
                }
            }
            if (e.key === "Escape" && !choices.hidden) {
                e.preventDefault();
                closeMenu();
            } else if (e.key === "Escape" || (e.metaKey && e.key === "Enter")) {
                e.preventDefault();
                finish();
            } else if (e.key === "Enter" && activeCell()) {
                e.preventDefault();
                moveCell(e.key, e.shiftKey);
            } else if (e.key === "Enter" && !raw) {
                e.preventDefault();
                if (e.shiftKey || !continueBlock()) {
                    editText(...selectionOffsets(), e.shiftKey ? "\n" : "\n\n");
                }
            } else if (e.metaKey && ["b", "i", "k"].includes(e.key)) {
                e.preventDefault();
                format({b: "bold", i: "italic", k: "link"}[e.key]);
            }
        };
        target.replaceChildren(field);
        resize();
        selectText(...selection);
        if (raw) updateTools();
    }

    // Map rendered text to the source by walking past Markdown punctuation.
    function selectionFor(element, text, event) {
        const range = document.createRange();
        const code = element.matches("pre code");
        const visible = code ? element.textContent : inlineText(element).trimStart();
        const selection = getSelection();
        function index(node, offset) {
            if (!node || !element.contains(node)) return text.length;
            range.selectNodeContents(element);
            range.setEnd(node, offset);
            const count = code ? range.toString().length : inlineText(element, range).trimStart().length;
            let position = 0;
            for (let i = 0; i < count; i++) {
                const next = text.indexOf(visible[i], position);
                if (next !== -1) position = next + 1;
            }
            return position;
        }
        if (!selection.isCollapsed && element.contains(selection.anchorNode) && element.contains(selection.focusNode)) {
            const start = index(selection.anchorNode, selection.anchorOffset);
            const end = index(selection.focusNode, selection.focusOffset);
            const selected = selection.toString();
            const exact = text.indexOf(selected, Math.min(start, end));
            if (exact !== -1 && exact <= Math.max(start, end)) return [exact, exact + selected.length];
            return [Math.min(start, end), Math.max(start, end)];
        }
        // Hits on a marker or between rows belong to the nearest line of
        // its label. Ask WebKit for a caret *inside* that label.
        let {clientX: x, clientY: y} = event;
        if (element.closest("li,td,th")) {
            const box = element.getBoundingClientRect();
            const inset = Math.min(box.height, parseFloat(getComputedStyle(element).lineHeight)) / 2;
            x = Math.max(box.left + 1, Math.min(box.right - 1, x));
            y = Math.max(box.top + inset, Math.min(box.bottom - inset, y));
        }
        const caret = document.caretRangeFromPoint(x, y);
        const point = index(caret?.startContainer, caret?.startOffset);
        return [point, point];
    }

    function paragraphGap(end) {
        const ends = source.slice(Math.max(0, end - 4), end).replace(/\r\n?/g, "\n");
        return !end || ends.endsWith("\n\n") ? "" : eol().repeat(ends.endsWith("\n") ? 1 : 2);
    }

    function trailingGap(offset) {
        const tail = source.slice(offset);
        if (!tail.trim()) return "";
        const breaks = tail.slice(0, 4).replace(/\r\n?/g, "\n");
        return breaks.startsWith("\n\n") ? "" : eol().repeat(breaks.startsWith("\n") ? 1 : 2);
    }

    // Exiting a list between two items also splits its visual wrapper.
    // Keep both halves navigable without committing an empty paragraph.
    function draftSection(offset) {
        finish();
        document.querySelector("#empty")?.remove();
        const next = document.createElement("section");
        const block = blockAt(offset);
        if (!block || offset <= +block.dataset.start) {
            if (block) block.before(next);
            else main.append(next);
        } else {
            block.after(next);
            if (block.dataset.kind === "list" && offset < +block.dataset.end) {
                const item = block.querySelector('span[data-end="' + offset + '"]')?.closest("li");
                if (item) {
                    const rest = document.createRange();
                    rest.setStartAfter(item);
                    rest.setEnd(block, block.childNodes.length);
                    const following = block.cloneNode(false);
                    following.append(rest.extractContents());
                    next.after(following);
                }
            }
        }
        return next;
    }

    function paragraphDraft(offset) {
        const block = draftSection(offset);
        begin(block, offset, offset, [0, 0], false, paragraphGap(offset), trailingGap(offset));
        block.scrollIntoView({block: "nearest"});
    }

    function appendParagraph() {
        paragraphDraft(source.length);
    }

    const cellShape = new WeakMap();
    // Implicit cells at the end of a short row share a source offset.
    const cellSelector = index => index === undefined ? "" : ":nth-child(" + (index + 1) + ")";
    function decorateTable(block) {
        const model = new MarkdownTable(original(block));
        const rows = block.querySelectorAll("tr");
        if (model.height !== rows.length) return;
        for (const [i, row] of rows.entries()) {
            for (const [j, cell] of [...row.cells].entries()) {
                // Short labels and link groups should size their own column.
                // Allow prose and unusually long labels to wrap instead.
                const length = cell.textContent.trim().length;
                const links = cell.querySelector("a") && [...cell.childNodes].every(node =>
                    node.nodeName === "A" || /^[\s\p{P}\p{S}]*$/u.test(node.textContent));
                cell.classList.toggle("compact", length <= (links ? 40 : i === 0 ? 24 : 14));
                const shape = model.cell(i, j);
                cellShape.set(cell, shape);
                cell.dataset.start = +block.dataset.start + shape.start;
                cell.dataset.end = +block.dataset.start + shape.end;
            }
        }
    }

    function editorInfo(block, part) {
        const kind = block.dataset.kind;
        // Editing a collection requires a mapped row or cell. A missed hit
        // must never replace the whole list or table with its Markdown.
        if (kind === "hr" || !part && (kind === "list" || kind === "table" || block.hasAttribute("data-parts"))) return;
        const fragment = part || block;
        let start = adjusted(+fragment.dataset.start), end = adjusted(+fragment.dataset.end);
        const text = source.slice(start, end);
        let target = block.firstElementChild, raw = false, prefix = "";
        if (part) {
            target = part;
            raw = part.matches("pre code");
        } else if (kind === "heading") {
            start += text.match(/^ {0,3}#{1,6}[ \t]+/)?.[0].length || 0;
            end -= text.match(/(?:[ \t]+#+[ \t]*|\r?\n[=-]+[ \t]*)$/)?.[0].length || 0;
        } else if (kind === "blockquote" && !/[\n\r]/.test(text)) {
            start += text.match(/^ {0,3}>[ \t]?/)?.[0].length || 0;
            target = block.querySelector("blockquote p") || target;
        } else if (kind === "code") {
            const open = text.match(/^ {0,3}(\x60{3,}|~{3,})[^\r\n]*\r?\n/);
            const close = text.match(/\r?\n {0,3}(\x60{3,}|~{3,})[ \t]*$/);
            if (open) {
                if (close && close[1][0] === open[1][0] && close[1].length >= open[1].length) end -= close[0].length;
                start += open[0].length;
                // Empty fences share a single newline until the first edit.
                if (start > end) {
                    start = end;
                    prefix = eol();
                }
                target = block.querySelector("pre code");
            } else {
                start = end;
                prefix = eol();
                target = block.querySelector("pre code");
            }
            raw = true;
        } else if (kind !== "paragraph") {
            target = block;
            raw = true;
        }
        let value = mappedParts.get(target)?.text ?? source.slice(start, end).replace(/\r\n?/g, "\n");
        if (target.matches("td,th")) value = value.replaceAll("\\|", "|");
        return {target, start, end, value, raw, prefix};
    }

    function activate(block, part, event, saved) {
        const info = editorInfo(block, part);
        if (!info) return;
        const {target, start, end, value, raw, prefix} = info;
        const visible = raw ? value : new MarkdownInline(value).text;
        const selection = saved || selectionFor(target, visible, event);
        const needsSpace = part?.matches("span") && start === end && !/[ \t]/.test(source.charAt(start - 1));
        begin(target, start, end, selection.map(i => Math.min(i, visible.length)), raw, needsSpace ? " " : prefix);
    }

    // A native selection can extend across several independently edited
    // paragraphs. Give WebKit one editing host while it spans those blocks,
    // and translate beforeinput to a single edit in the Markdown source.
    let documentSelection = false, draggingText = false;

    function releaseDocument() {
        if (documentSelection && !active?.inline) post("inline", {enabled: false});
        if (active?.draftBlock) {
            const {dataset} = active.draftBlock;
            delete dataset.start;
            delete dataset.end;
            delete dataset.kind;
            active.draftBlock = null;
        }
        documentSelection = false;
        draggingText = false;
        main.removeAttribute("contenteditable");
    }

    function documentPoint(node, offset) {
        const el = node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
        const block = el.closest("section[data-start]");
        if (!block) return;
        const part = el.closest("section [data-start]");
        const info = editorInfo(block, part);
        if (!info) return;
        const {target, raw, value} = info;
        const current = active && target.contains(active.field);
        const inline = raw ? null : current ? active.inline : new MarkdownInline(value);
        const text = inline?.text ?? value;
        const prefix = document.createRange();
        prefix.selectNodeContents(target);
        if (target.contains(node)) prefix.setEnd(node, offset);
        else if (prefix.comparePoint(node, offset) < 0) prefix.collapse(true);
        const dom = inlineText(target, prefix).length;
        const visible = inlineText(target);
        let index = 0;
        // A rendered list continuation has no hanging indentation.
        if (visible === text) index = dom;
        else if (dom === visible.length) index = text.length;
        else for (let i = 0; i < dom; i++) {
            const next = text.indexOf(visible[i], index);
            if (next >= 0) index = next + 1;
        }
        return {...info, block, part, inline, text, dom, index,
            anchor: adjusted(+(part || block).dataset.start)};
    }

    function documentRange() {
        const s = getSelection();
        if (!s.rangeCount || s.isCollapsed || !main.contains(s.anchorNode) || !main.contains(s.focusNode)) return;
        const range = s.getRangeAt(0);
        const first = documentPoint(range.startContainer, range.startOffset);
        const last = documentPoint(range.endContainer, range.endOffset);
        if (!first || !last || first.target === last.target) return;
        if (first.block === last.block && !first.block.matches("[data-parts],[data-kind=table]") &&
            !(documentSelection && !active)) return;
        const backwards = s.anchorNode === range.endContainer && s.anchorOffset === range.endOffset;
        return {first, last, backwards};
    }

    function selectDocument(anchor, from, focus, to) {
        if (!active?.inline) post("inline", {enabled: true});
        documentSelection = true;
        main.contentEditable = "plaintext-only";
        main.focus({preventScroll: true});
        getSelection().setBaseAndExtent(anchor, from, focus, to);
        updateTools();
    }

    function isVerticalSelection(event) {
        return event.shiftKey && !event.metaKey && !event.ctrlKey && !event.altKey &&
            (event.key === "ArrowUp" || event.key === "ArrowDown");
    }

    // An empty draft is a zero-length endpoint between blocks. Map it only
    // while extending a selection, without writing a separator to the note.
    function mapEmptyDraft() {
        active.draftBlock = active.field.closest("section");
        Object.assign(active.draftBlock.dataset, {start: active.start, end: active.start, kind: "paragraph"});
    }

    // Let WebKit extend by one visual line. The editing host must include
    // the next paragraph before WebKit handles this key.
    function extendVerticalSelection(event) {
        if (activeCell()) return;
        const s = getSelection();
        const up = event.key === "ArrowUp";
        if (active.field.closest("li")) {
            extendListSelection();
            if (!active.list) return;
            const labels = listLabels(active.list);
            const edge = labels[up ? 0 : labels.length - 1];
            if (!edge?.contains(s.focusNode) || !edge.hasAttribute("data-start") ||
                !(up ? active.list.previousElementSibling : active.list.nextElementSibling)) return;
        }
        const draft = !active.field.closest("section[data-start]");
        const remap = draft && active.start !== active.end;
        if (remap) {
            // Return creates a temporary paragraph. Once it contains text,
            // map its real source range before extending beyond it.
            const selection = fieldSelection();
            render();
            restoreHistory(selection);
            if (!active?.inline) return;
        } else if (draft) mapEmptyDraft();
        const host = active.list || active.field;
        if (!host.contains(s.anchorNode) || !host.contains(s.focusNode)) return;
        selectDocument(s.anchorNode, s.anchorOffset, s.focusNode, s.focusOffset);
        if (remap) {
            // The original target of the key event is no longer in the DOM.
            event.preventDefault();
            s.modify("extend", up ? "backward" : "forward", "line");
        }
    }

    function restoreDocument({start, from, last, to, backwards, draft, column, lastColumn}) {
        if (draft !== undefined) {
            paragraphDraft(draft);
            mapEmptyDraft();
        }
        function point(at, index, cell) {
            const selector = '[data-start="' + at + '"]';
            const el = main.querySelector("section " + selector + cellSelector(cell)) ||
                main.querySelector("section" + selector);
            if (!el) return;
            const info = editorInfo(el.closest("section"), el.matches("section") ? null : el);
            return info && textPoint(info.target, index);
        }
        const a = point(start, from, column), b = point(last, to, lastColumn);
        if (!a || !b) return false;
        if (backwards) selectDocument(...b, ...a);
        else selectDocument(...a, ...b);
        return true;
    }

    function documentHistory({first, last, backwards}) {
        const saved = {document: 1, start: first.anchor, from: first.dom, last: last.anchor, to: last.dom, backwards: Number(backwards)};
        if (first.target.cellIndex !== undefined) saved.column = first.target.cellIndex;
        if (last.target.cellIndex !== undefined) saved.lastColumn = last.target.cellIndex;
        if (active?.draftBlock) saved.draft = active.start;
        return saved;
    }

    // The endpoints may be partial. Each intervening paragraph, list label
    // or table cell has its own inline syntax and its own Markdown offsets.
    function selectedDocumentParts(range = documentRange()) {
        if (!range) return [];
        const {first, last} = range;
        const parts = [];
        for (let block = first.block; block; block = block.nextElementSibling) {
            const labels = block.querySelectorAll("[data-start]");
            for (const el of labels.length ? labels : [block]) {
                const anchor = adjusted(+el.dataset.start);
                if (anchor < first.anchor || anchor > last.anchor) continue;
                const p = el === (first.part || first.block) ? first :
                    el === (last.part || last.block) ? last : documentPoint(el, 0);
                if (!p?.inline) continue;
                let from = p === first ? p.index : 0;
                let to = p === last ? p.index : p.text.length;
                while (from < to && /\s/.test(p.text[from])) from++;
                while (from < to && /\s/.test(p.text[to - 1])) to--;
                if (from < to) parts.push({...p, from, to});
            }
            if (block === last.block) break;
        }
        return parts;
    }

    function formatDocument(kind) {
        const range = documentRange();
        const parts = selectedDocumentParts(range);
        if (parts.length) formatParts(kind, parts, documentHistory(range));
    }

    // Save the range before the URL field takes focus. Each selected run
    // gets its own pair of delimiters, with one Undo for the entire edit.
    function formatParts(kind, parts, selection) {
        function restore(saved) {
            if (saved.document) restoreDocument(saved);
            else selectListRange(saved.start, saved.from, saved.last, saved.to, saved.backwards);
        }
        const enabled = selectionHasStyle(parts, kind);
        function apply(href) {
            const left = parts[0].start;
            let value = "", cursor = left, last = selection.last;
            for (const part of parts) {
                const {start, end, inline, from, to} = part;
                inline.format(kind, from, to, kind === "link" ? !!href : !enabled, href);
                const text = encodeFragment(part, inline.markdown());
                if (start < selection.last) last += text.length - (end - start);
                value += source.slice(cursor, start) + text;
                cursor = end;
            }
            replace(left, cursor, value, true, selection);
            render();
            restore({...selection, last});
        }
        if (kind === "link") {
            const first = parts[0];
            const link = enabled ? first.inline.covering(kind, first.from, first.to) : null;
            linkPopover(link, apply, () => restore(selection));
        } else apply();
    }

    function commonHeading(parts) {
        const tag = parts[0]?.target.tagName;
        if (/^H[1-6]$/.test(tag) && parts.every(p => p.target.tagName === tag)) return parts[0].target;
    }

    function canChangeBlocks(parts) {
        return parts.length > 0 && parts.every((p, i) => !p.part &&
            (!i || !source.slice(adjusted(+parts[i - 1].block.dataset.end), adjusted(+p.block.dataset.start)).trim()));
    }

    function changeDocumentBlocks(action) {
        const range = documentRange();
        const parts = selectedDocumentParts(range);
        if (!canChangeBlocks(parts)) return;
        const first = parts[0], last = parts.at(-1);
        const start = first.anchor, end = adjusted(+last.block.dataset.end);
        const list = ["bullets", "numbers", "tasks"].includes(action);
        const fenced = action === "plain" || Object.hasOwn(languages, action);
        let value = "", firstStart, lastStart;
        for (const [i, p] of parts.entries()) {
            if (i) value += eol().repeat(list ? 1 : 2);
            const marker = blockMarker(action, i + 1);
            lastStart = start + value.length + (list ? marker.length : 0);
            firstStart ??= lastStart;
            let body = source.slice(p.start, p.end);
            if (list) body = body.replace(/\r\n?|\n/g, eol() + " ".repeat(marker.length));
            if (action === "quote") body = body.replace(/\r\n?|\n/g, eol() + "> ");
            if (/^h[1-6]$/.test(action)) body = body.replace(/\r\n?|\n/g, " ");
            value += marker + body;
        }
        if (fenced) value = fencedBlock(value, action);
        replace(start, end, value, true, documentHistory(range));
        render();
        const from = first.from;
        if (fenced) activate(blockAt(start), null, null, [0, value.length]);
        else if (first === last) {
            const block = blockAt(start);
            activate(block, list ? block.querySelector("span[data-start]") : null, null, [from, last.to]);
        } else if (list) selectListRange(firstStart, from, lastStart, last.to, range.backwards);
        else restoreDocument({start, from, last: lastStart, to: last.to, backwards: range.backwards});
    }

    // Keep the frame of a partially selected table or code block. For a
    // table, clear cell contents inside the range but retain all separators.
    function structureBetween(block, start, end) {
        let text = "";
        for (const cell of block.querySelectorAll("th[data-start],td[data-start]")) {
            const from = adjusted(+cell.dataset.start), to = adjusted(+cell.dataset.end);
            if (from < start || to > end) continue;
            text += source.slice(start, from) + (from < to ? cellShape.get(cell).empty : "");
            start = to;
        }
        return text + source.slice(start, end);
    }

    function documentFragment(point, from, to) {
        return encodeFragment(point, point.inline ? point.inline.fragment(from, to) : point.text.slice(from, to));
    }

    function encodeFragment(point, text) {
        const part = mappedParts.get(point.target);
        if (part) text = markdownEngine.encodePart({...part}, text);
        if (point.target?.matches("th,td")) text = text.replaceAll("|", "\\|");
        return text.replace(/\n/g, eol());
    }

    function replaceDocumentRange(value) {
        const range = documentRange();
        if (!range) return;
        const {first, last} = range;
        if (first.block === last.block && first.block.dataset.kind === "list") {
            const start = replaceWholeItems(first, last, value, documentHistory(range));
            if (start !== null) {
                render();
                restoreHistory({offset: start + value.replace(/\n/g, eol()).length});
                return;
            }
        }
        // A text selection within a table spans cells in reading order.
        // Clear their selected contents, keeping the grid and alignment row.
        if (first.block === last.block && first.block.dataset.kind === "table") {
            const head = documentFragment(first, 0, first.index);
            const tail = documentFragment(last, last.index, last.text.length);
            const between = structureBetween(first.block, first.end, last.start);
            const insert = value.replace(/[\r\n]+/g, " ").replaceAll("|", "\\|");
            const row = first.target.parentElement.rowIndex, column = first.target.cellIndex;
            const left = head + insert || cellShape.get(first.target).empty || "";
            const right = tail || cellShape.get(last.target).empty || "";
            replace(first.start, last.end, left + between + right, true, documentHistory(range));
            const start = adjusted(+first.block.dataset.start);
            render();
            focusCell(start, row, column);
            if (active) {
                const caret = active.inline.visibleOffset(head.length + insert.length);
                selectText(caret, caret);
            }
            return;
        }
        const before = !first.index && (!first.part || first.part === first.block.querySelector("[data-start]"));
        // A release at the left edge of the next block includes its line
        // break, but none of its text, heading prefix or list markers.
        const atNext = !last.index && first.block !== last.block &&
            (!last.part || last.part === last.block.querySelector("[data-start]"));
        const after = last.index === last.text.length &&
            (!last.part || last.part === [...last.block.querySelectorAll("[data-start]")].at(-1));
        const throughRow = last.index === last.text.length && last.part?.closest("li") &&
            first.block !== last.block && !after;
        let left = before ? adjusted(+first.block.dataset.start) : first.start;
        let right = atNext ? adjusted(+last.block.dataset.start) : after ? adjusted(+last.block.dataset.end) : last.end;
        if (last.block === active?.draftBlock) right = +(last.block.nextElementSibling?.dataset.start ?? source.length);
        const head = documentFragment(first, 0, first.index);
        const tail = atNext ? "" : documentFragment(last, last.index, last.text.length);
        const wholeRow = !first.index && first.part?.closest("li") && first.block !== last.block;
        if (value === "\n" && before && (after || atNext)) value = "";
        const empty = !value && (before || wholeRow) && (after || atNext || throughRow);
        const framed = point => point.block.matches("[data-kind=table],[data-kind=code]");
        const keepFirst = !before && framed(first);
        const keepLast = !after && !atNext && framed(last);
        if (keepFirst && first.target.matches("th,td")) value = value.replace(/\n/g, " ").replaceAll("|", "\\|");
        let insert = head + value.replace(/\n/g, eol());
        let suffix = tail;
        if (empty) {
            if (wholeRow) left = source.lastIndexOf("\n", left - 1) + 1;
            const next = atNext ? last.block : last.block.nextElementSibling;
            const boundary = next ? adjusted(+next.dataset.start) : source.length;
            if (throughRow) right += source.slice(right).match(/^(?:[ \t]*\r?\n)*/)[0].length;
            else if (!source.slice(right, boundary).trim()) right = boundary;
            if (right < source.length) insert = paragraphGap(left);
        } else {
            if (first.block === active?.draftBlock) insert = paragraphGap(left) + insert;
            if (atNext || throughRow) suffix = trailingGap(right);
            if (keepFirst || keepLast) {
                if (keepFirst && !insert) insert = cellShape.get(first.target)?.empty || "";
                if (keepLast && !suffix) suffix = cellShape.get(last.target)?.empty || "";
                const closing = keepFirst ? structureBetween(first.block, first.end, adjusted(+first.block.dataset.end)) : "";
                const opening = keepLast ? structureBetween(last.block, adjusted(+last.block.dataset.start), last.start) : "";
                const gap = (insert || closing) && (opening || tail) ? eol().repeat(2) : "";
                suffix = closing + gap + opening + suffix;
            }
        }
        replace(left, right, insert + suffix, true, documentHistory(range));
        render();
        if (empty) paragraphDraft(left + insert.length);
        else restoreHistory({offset: left + insert.length});
    }

    function focusDocumentPoint(point) {
        render();
        restoreHistory({start: point.start, offset: point.start, from: point.index, to: point.index});
    }

    main.addEventListener("keydown", event => {
        if (!documentSelection || event.target !== main || event.shiftKey || event.metaKey ||
            event.ctrlKey || event.altKey || !["ArrowLeft", "ArrowRight", "Escape"].includes(event.key)) return;
        const range = documentRange();
        if (!range) return;
        event.preventDefault();
        const start = event.key === "Escape" ? range.backwards : event.key === "ArrowLeft";
        focusDocumentPoint(start ? range.first : range.last);
    });

    main.addEventListener("beforeinput", event => {
        if (event.target !== main) return;
        event.preventDefault();
        if (event.inputType.startsWith("delete")) replaceDocumentRange("");
        else if (event.inputType === "insertText" && event.data != null) replaceDocumentRange(event.data);
        else if (event.inputType === "insertParagraph" || event.inputType === "insertLineBreak") replaceDocumentRange("\n");
    });
    main.addEventListener("paste", event => {
        if (event.target !== main) return;
        event.preventDefault();
        replaceDocumentRange(event.clipboardData.getData("text/plain").replace(/\r\n?/g, "\n"));
    });

    // WebKit confines a drag to the editing host where it started. Let it
    // span the list before the default mouse-down places the first caret.
    let pressedList, pressedCode, transferredSelection;
    document.addEventListener("mousedown", event => {
        post("focus");
        transferredSelection = false;
        pressedCode = event.target.closest("pre textarea");
        if (!event.target.closest("#outline,nav")) closeOutline();
        if (!event.target.closest("aside,#choices")) closeMenu();
        if (documentSelection && event.button === 0 && main.contains(event.target)) {
            releaseDocument();
            updateTools();
        }
        pressedList = editable && event.button === 0 && !event.target.closest("input,button,a") &&
            event.target.closest("section[data-kind=list]:not([data-parts])");
        if (pressedList && active && pressedList.contains(active.field)) extendListSelection();
        draggingText = editable && event.button === 0 && main.contains(event.target) &&
            !event.target.closest("button,input,textarea,a");
        // The drag may start OR end inside the previous editing host.
        if (draggingText && active?.inline) {
            main.contentEditable = "plaintext-only";
        }
    });

    document.addEventListener("mouseup", event => {
        const list = pressedList;
        pressedList = null;
        if (!draggingText) return;
        draggingText = false;
        const selection = getSelection();
        // WebKit can stop extending at the last mousemove before entering
        // a checkbox. A release to the left of its label includes the start.
        const row = list && event.target.closest("li");
        const label = row?.querySelector(":scope > span[data-start], :scope > p > span[data-start]");
        if (label && label.contains(selection.anchorNode) && !selection.isCollapsed &&
            event.clientX < label.getBoundingClientRect().left) selection.extend(label, 0);
        // A release in the margin can land at offset zero in the next
        // paragraph. Only snap back if the drag selected no text outside.
        if (list?.contains(selection.anchorNode) && !list.contains(selection.focusNode)) {
            const outside = selection.getRangeAt(0).cloneRange();
            const forward = list.contains(outside.startContainer);
            if (forward) outside.setStartAfter(list);
            else outside.setEndBefore(list);
            const labels = listLabels(list);
            const edge = labels[forward ? labels.length - 1 : 0];
            if (edge && !outside.toString().trim()) selection.extend(edge, forward ? edge.childNodes.length : 0);
        }
        if (documentRange()) {
            selectDocument(selection.anchorNode, selection.anchorOffset, selection.focusNode, selection.focusOffset);
            return;
        }
        if (main.isContentEditable) {
            const {anchorNode, anchorOffset, focusNode, focusOffset} = selection;
            releaseDocument();
            if (active && (active.list || active.field).contains(anchorNode)) {
                (active.list || active.field).focus({preventScroll: true});
                selection.setBaseAndExtent(anchorNode, anchorOffset, focusNode, focusOffset);
            }
        }
        // A drag can start on rendered text and end in the margin. The
        // subsequent click then targets main (or never fires). Transfer the
        // actual selection on mouseup instead of relying on the click.
        if (!selection.isCollapsed && main.contains(selection.anchorNode) && main.contains(selection.focusNode)) {
            const a = documentPoint(selection.anchorNode, selection.anchorOffset);
            const b = documentPoint(selection.focusNode, selection.focusOffset);
            if (a && a.target === b?.target && a.index !== b.index && !a.target.contains(active?.field ?? null)) {
                const from = Math.min(a.index, b.index), to = Math.max(a.index, b.index);
                finish();
                if (restoreHistory({start: a.start, from, to, backwards: a.index > b.index})) {
                    transferredSelection = true;
                    return;
                }
            }
        }
        if (!list) return;
        const range = !selection.isCollapsed && listRange(list);
        if (range && range.first.label !== range.last.label) {
            // A drag can also start in a rendered list while another block
            // owns the editor. Transfer both endpoints before rerendering it.
            if (active?.list !== list) {
                const {first, last, backwards} = range;
                finish();
                selectListRange(first.start, first.index, last.start, last.index, backwards);
            }
        } else if (active?.list === list && active.field.contains(selection.anchorNode)) {
            restoreSingleLabel();
        }
        updateTools();
    });

    document.addEventListener("click", event => {
        const el = event.target;
        // A drag out of a textarea produces a click on the nearest common
        // ancestor. The page selection is collapsed, but the code isn't.
        const code = pressedCode;
        pressedCode = null;
        if (transferredSelection && event.detail) return;
        if (code && code === active?.field && code.selectionStart !== code.selectionEnd) return;
        if (documentSelection && !getSelection().isCollapsed) return;
        if (el.closest("button,textarea,nav,aside,header,#choices,.inline-editor")) return;
        const link = el.closest("a");
        if (link) {
            const href = link.getAttribute("href");
            if (href.startsWith("#")) {
                event.preventDefault();
                let slug;
                try { slug = decodeURIComponent(href.slice(1)); } catch { return; }
                const target = blocks().find(block => block.dataset.slug === slug);
                if (target) jump(target);
            }
            return;
        }
        if (el.matches("input[data-offset]")) {
            event.preventDefault();
            const offset = adjusted(+el.dataset.offset);
            const checked = el.checked;
            if (!/[ xX]/.test(source.charAt(offset))) return;
            replace(offset, offset + 1, checked ? "x" : " ", true);
            render();
            return;
        }
        if (active?.list && !getSelection().isCollapsed) return;
        const block = el.closest("section[data-start]");
        if (!block) {
            if (editable && getSelection().isCollapsed && (el.id === "empty" ||
                el === main && event.clientY > (main.lastElementChild?.getBoundingClientRect().bottom ?? 0))) {
                appendParagraph();
            } else if (getSelection().isCollapsed) finish();
            return;
        }
        const offset = adjusted(+block.dataset.start);
        if (!editable) {
            if (getSelection().isCollapsed) post("reveal", {offset});
            return;
        }
        editBlock(block, el, event);
    });

    function partAtPoint(block, el, event) {
        const mapped = block.hasAttribute("data-parts");
        if (mapped) {
            const part = el.closest("section [data-start]");
            if (part) return part;
        }
        const list = block.dataset.kind === "list";
        if (!mapped && !list && block.dataset.kind !== "table") return null;
        const hit = el.closest(mapped ? "li,blockquote,pre" : list ? "li,ul,ol" : "th,td");
        if (hit?.matches("th,td")) return hit.hasAttribute("data-start") ? hit : null;
        if (!mapped && hit?.matches("li")) return hit.querySelector(":scope > span, :scope > p:first-child > span");
        if (!mapped && !list && !el.closest("table")) return null;

        // The browser targets the list itself in the gutter and between
        // items, and the table wrapper on borders. Resolve before reflow.
        const selector = mapped ? "[data-start]" : list ? "li > span, li > p:first-child > span" : "th[data-start],td[data-start]";
        let best = null, distance = Infinity;
        for (const part of (hit || block).querySelectorAll(selector)) {
            const rect = part.getBoundingClientRect();
            const dx = list ? 0 : Math.max(0, rect.left - event.clientX, event.clientX - rect.right);
            const dy = Math.max(0, rect.top - event.clientY, event.clientY - rect.bottom);
            const gap = dx * dx + dy * dy;
            if (gap < distance) {
                best = part;
                distance = gap;
                if (!gap) break;
            }
        }
        return best;
    }

    function editBlock(block, el, event, part = partAtPoint(block, el, event)) {
        const offset = adjusted(+block.dataset.start);
        if (!part && block.matches("[data-kind=list],[data-kind=table],[data-parts]")) {
            if (getSelection().isCollapsed) finish();
            return;
        }
        if (part && active?.inline && part.contains(active.field)) {
            // A new list item has no source offsets until the first keystroke.
            selectText(...selectionFor(active.field, active.inline.text, event));
            // A click in the gutter can leave the list as the editing host
            // until selectionchange, swallowing an immediate keystroke.
            if (active.list) restoreSingleLabel();
            return;
        }
        if (part && !part.hasAttribute("data-start")) return;
        const element = part || block.querySelector("pre code") || block.firstElementChild || block;
        const selection = getSelection();
        if (!selection.isCollapsed && (!element.contains(selection.anchorNode) || !element.contains(selection.focusNode))) return;
        const partStart = part && adjusted(+part.dataset.start);
        // Resolve even a single click before removing a draft moves the target.
        const saved = active ? selectionFor(element, element.matches("pre code") ? element.textContent : inlineText(element).trimStart(), event) : null;
        finish();
        const currentPart = part && main.querySelector('section [data-start="' + partStart + '"]' + cellSelector(part.cellIndex));
        const current = part ? currentPart?.closest("section") : main.querySelector('section[data-start="' + offset + '"]');
        if (current) activate(current, currentPart, event, saved);
    }

    // Both the native context menu and toolbar operate on the active editor.
    // Keep an old menu from acting on a different block after a tab switch.
    let contextID = 0, contextField;
    document.addEventListener("contextmenu", event => {
        if (documentSelection) return;
        const el = event.target;
        const block = el.closest("section[data-start]");
        if (!editable || !block || el.closest("button,header,input,img") ||
            (el.closest("a[href]") && !el.closest("td,th"))) return;
        const part = partAtPoint(block, el, event);
        if (!part && block.matches("[data-kind=list],[data-kind=table],[data-parts]")) return;
        const target = part || block;
        const selection = getSelection();
        if (!selection.isCollapsed && target.contains(selection.anchorNode) !== target.contains(selection.focusNode)) return;
        if (!target.contains(active?.field ?? null)) {
            if (!target.contains(selection.anchorNode)) selection.removeAllRanges();
            editBlock(block, el, event, part);
        }
        if (!active) return;
        event.preventDefault();
        closeMenu();
        closeOutline();
        const {field, inline} = active;
        contextField = field;
        if (inline && getSelection().isCollapsed) {
            const caret = document.caretRangeFromPoint(event.clientX, event.clientY);
            if (caret && field.contains(caret.startContainer)) {
                getSelection().setBaseAndExtent(caret.startContainer, caret.startOffset, caret.startContainer, caret.startOffset);
                const [index] = selectionOffsets();
                const word = new Intl.Segmenter(undefined, {granularity: "word"}).segment(inline.text).containing(index);
                if (word?.isWordLike) selectText(word.index, word.index + word.segment.length);
            }
        }
        const [from, to] = selectionOffsets();
        const table = activeCell() && tableSelection();
        const code = field.closest("pre");
        const blocksAllowed = !table && !nestedPart() && !!(inline || code);
        const item = (action, title = labels[action], enabled = true, checked = false) =>
            ({action, title, enabled, checked});
        const submenu = (title, items) => ({title, items});
        const blockItem = (action, title) => item(action, title, blocksAllowed);
        const styles = ["bold", "italic", "strike", "code"].map(kind =>
            item(kind, labels[kind], !!inline, selectedStyle(kind, from, to)));
        const tableItems = [];
        if (table) {
            for (const group of MarkdownTable.groups) {
                if (tableItems.length) tableItems.push({});
                for (const action of group) {
                    tableItems.push(item(action, labels[action], table.model.canEdit(action, table.row, table.column)));
                }
            }
        }
        const codeMenu = submenu(labels.fence, Object.entries(languages).map(([lang, title]) =>
            item(lang, title, blocksAllowed, code?.dataset.language === lang)));
        const formatting = [
            blockItem("body"), ...[1, 2, 3, 4, 5, 6].map(i => blockItem("h" + i, labels.heading + " " + i)), {},
            blockItem("bullets"), blockItem("numbers"), blockItem("tasks"), {},
            blockItem("quote"), blockItem("plain"), codeMenu, item("insertTable"),
            ...(table ? [submenu(labels.table, tableItems)] : []), {},
            ...styles, item("mark", labels.mark, !!inline, selectedStyle("mark", from, to)), {},
            item("link", labels.insertLink, !!inline)
        ];
        const items = [
            item("showSource"), {}, submenu(labels.formatting, formatting), {},
            item("cut", labels.cut, to > from), item("copy", labels.copy, to > from), item("paste"), {},
            ...styles, {},
            ...(table ? tableItems : [blockItem("plain"), codeMenu, {}, item("insertTable")])
        ];
        if (codeBounds(code)) items.push({}, item("deleteCode"));
        post("contextMenu", {id: ++contextID, items, x: event.clientX, y: event.clientY});
    });

    function contextAction(id, action) {
        if (!active || active.field !== contextField || contextID !== id) return;
        contextField = null;
        if (action === "showSource") return post("showSource", {offset: active.start});
        if (action === "deleteCode") return deleteCode(active.field.closest("pre"));
        if (action === "insertTable") return insertTable();
        if (Object.hasOwn(MarkdownInline.tags, action)) return format(action);
        if (activeCell()) return editTable(action);
        changeBlock(action);
    }

    document.addEventListener("keydown", event => {
        if (event.key === "Escape") {
            closeOutline();
            closeMenu();
        }
        if (event.metaKey && event.key.toLowerCase() === "z") {
            event.preventDefault();
            post(event.shiftKey ? "redo" : "undo");
        }
    });
    document.addEventListener("selectionchange", () => {
        if (draggingText) return;
        // Select All without an active editing host initially selects the
        // WebKit page, including controls outside the document.
        if (editable && !active && !documentSelection && document.activeElement === document.body) {
            const s = getSelection();
            if (!s.isCollapsed && main.contains(s.anchorNode) && main.contains(s.focusNode)) {
                selectDocument(s.anchorNode, s.anchorOffset, s.focusNode, s.focusOffset);
            } else if (!s.isCollapsed && s.getRangeAt(0).intersectsNode(main)) {
                // Some WebKit versions start Select All at the first text
                // node and end in the toolbar. Clip only the outside endpoint
                // so a partial selection keeps its original start and direction.
                const range = s.getRangeAt(0);
                const first = main.querySelector("section[data-start]");
                const last = main.querySelector("section[data-start]:last-child");
                if (first && last) {
                    const a = first.querySelector("[data-start]") || first.firstElementChild;
                    const b = [...last.querySelectorAll("[data-start]")].at(-1) || last.firstElementChild;
                    const start = main.contains(range.startContainer) ? [range.startContainer, range.startOffset] : [a, 0];
                    const end = main.contains(range.endContainer) ? [range.endContainer, range.endOffset] : [b, b.childNodes.length];
                    if (s.anchorNode === range.endContainer) selectDocument(...end, ...start);
                    else selectDocument(...start, ...end);
                }
            }
        }
        if (documentSelection) {
            const s = getSelection();
            const host = active?.list || active?.field;
            if (active?.inline && host.contains(s.anchorNode) && host.contains(s.focusNode)) {
                const {anchorNode, anchorOffset, focusNode, focusOffset} = s;
                releaseDocument();
                host.focus({preventScroll: true});
                s.setBaseAndExtent(anchorNode, anchorOffset, focusNode, focusOffset);
                if (active.list) restoreSingleLabel();
                updateTools();
                return;
            }
            // After Undo or formatting there may be no original field.
            // Shrinking back to one paragraph must still allow typing.
            if (document.activeElement === main && main.contains(s.anchorNode)) {
                const a = documentPoint(s.anchorNode, s.anchorOffset);
                const b = s.isCollapsed ? a : documentPoint(s.focusNode, s.focusOffset);
                if (a && a.target === b?.target) {
                    if (s.isCollapsed) return focusDocumentPoint(a);
                    render();
                    restoreHistory({start: a.start, from: Math.min(a.index, b.index),
                        to: Math.max(a.index, b.index), backwards: a.index > b.index});
                    return;
                }
            }
            updateTools();
            return;
        }
        if (active?.list) restoreSingleLabel();
        updateTools();
    });
    // Narrowing or widening a long note rewraps the paragraphs above the
    // viewport. WebKit may clamp scrollTop and send scroll before resize.
    // Keep that automatic scroll from replacing the remembered passage.
    function restoreAfterReflow() {
        const width = scroller.clientWidth;
        if (!width || width === viewportWidth) return false;
        viewportWidth = width;
        if (!editable || !lastAnchor || active || documentSelection) return false;
        // A scroll gesture can arrive in the same frame as the resize.
        // Preserve it unless the old scroll position was merely clamped.
        const clamped = Math.min(lastTop, scroller.scrollHeight - scroller.clientHeight);
        if (Math.abs(scroller.scrollTop - clamped) > 1 || visibleAnchor() === lastAnchor) return false;
        reveal(lastAnchor);
        return true;
    }

    window.addEventListener("resize", () => { closeMenu(); resize(); restoreAfterReflow(); });
    scroller.addEventListener("scroll", syncAnchor);

    function restoreHistory(selection) {
        if (selection.document) return restoreDocument(selection);
        const {start, last, from, to, backwards, offset} = selection;
        if (last !== undefined && last !== start) {
            selectListRange(start, from, last, to, backwards);
            if (active) return true;
        }
        if (main.querySelector("#empty")) {
            appendParagraph();
            return true;
        }
        const at = start ?? offset;
        const label = main.querySelector('section [data-start="' + at + '"]' + cellSelector(selection.column));
        const block = label?.closest("section") || blockAt(at);
        if (!block?.hasAttribute("data-start") || block.dataset.kind === "hr") return false;
        const parts = [...block.querySelectorAll("[data-start]")];
        const part = label || parts.find(el => +el.dataset.end >= at) || parts.at(-1);
        activate(block, part, null, [0, 0]);
        if (!active) return false;
        if (start === active.start) {
            const length = active.inline?.text.length ?? active.field.value.length;
            selectText(Math.min(from, length), Math.min(to, length), backwards);
        } else {
            // Redo and edits made outside this view supply the source caret.
            let prefix = source.slice(active.start, Math.min(offset, active.end)).replace(/\r\n?/g, "\n");
            if (active.part) prefix = prefix.split("\n").map((line, i) =>
                i ? line.slice(active.part.prefixes[i - 1].length) : line).join("\n");
            if (activeCell()) prefix = prefix.replaceAll("\\|", "|");
            const index = active.inline?.visibleOffset(prefix.length) ?? prefix.length;
            selectText(index, index);
        }
        revealEditor();
        return true;
    }

    globalThis.markdownDocument = {
        dropOffset(x, y) {
            const section = document.elementFromPoint(x, y)?.closest("section[data-end]");
            return section ? adjusted(+section.dataset.end) : source.length;
        },
        reveal,
        contextAction,
        format(kind) {
            if (documentSelection && document.activeElement === main) format(kind);
            else if (active?.inline && document.activeElement === (active.list || active.field)) format(kind);
        },
        configure(options) {
            labels = options.labels;
            indent = options.indent;
            tabWidth = options.tabWidth;
            main.style.setProperty("--tab-width", tabWidth);
            editable = options.editable;
            document.querySelector("#theme").textContent = options.css;
            setLabel(outline, labels.outline);
            for (const button of tools.querySelectorAll("button")) setLabel(button, labels[button.dataset.format || button.dataset.menu]);
            updateTools();
            if (breaks !== options.breaks && generation) {
                finish();
                breaks = options.breaks;
                render();
            }
            breaks = options.breaks;
            resize();
        },
        load(value, revision, anchor, selection) {
            source = value;
            generation = revision;
            render();
            if (editable && selection?.offset !== undefined && restoreHistory(selection)) return;
            reveal(anchor);
        }
    };
})();
