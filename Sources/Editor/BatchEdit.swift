import AppKit

/// All offsets refer to one immutable UTF-16 snapshot. A single splice covers
/// the selected occurrences so TextKit can undo the entire change at once.
struct BatchEdit {
    struct Hit {
        let range: NSRange
        let line: Int
        let context: NSRange
    }

    let source: NSString
    let lines: Bool
    let hits: [Hit]
    let startIndex: Int

    private static let word = try! NSRegularExpression(pattern: #"[\p{L}\p{M}\p{N}_]+"#)

    static func wordRange(in text: NSString, at caret: Int) -> NSRange? {
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        var found: NSRange?
        word.enumerateMatches(in: text as String, range: line) { match, _, stop in
            guard let range = match?.range, NSMaxRange(range) >= caret else { return }
            if range.location <= caret { found = range }
            stop.pointee = true
        }
        return found
    }

    init?(text: String, selection: NSRange, lines: Bool) {
        let source = text as NSString
        guard selection.location <= source.length, NSMaxRange(selection) <= source.length else { return nil }
        self.source = source
        self.lines = lines
        var ranges: [NSRange] = []
        var first = 0
        if lines {
            let span = source.lineRange(for: selection)
            var cursor = span.location
            repeat {
                var end = 0, contentEnd = 0
                source.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: cursor, length: 0))
                ranges.append(NSRange(location: cursor, length: contentEnd - cursor))
                cursor = end
            } while cursor < NSMaxRange(span)
        } else {
            let word = Self.wordRange(in: source, at: selection.location)
            guard let selected = selection.length > 0 ? selection : word else { return nil }
            let needle = source.substring(with: selected)
            let literal = NSRegularExpression.escapedPattern(for: needle)
            let pattern = selected == word ? #"(?<![\p{L}\p{M}\p{N}_])"# + literal + #"(?![\p{L}\p{M}\p{N}_])"# : literal
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            func collect(_ range: NSRange) {
                regex.enumerateMatches(in: text, options: .withTransparentBounds, range: range) { result, _, _ in
                    if let result { ranges.append(result.range) }
                }
            }
            // Anchor the original selection even for overlapping literals such as "aa" in "aaa".
            collect(NSRange(location: 0, length: selected.location))
            first = ranges.count
            ranges.append(selected)
            collect(NSRange(location: NSMaxRange(selected), length: source.length - NSMaxRange(selected)))
        }
        startIndex = first
        var line = 1, start = 0, end = 0, contentEnd = 0
        source.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: 0, length: 0))
        hits = ranges.map { range in
            while end <= range.location && contentEnd < end {
                line += 1
                start = end
                source.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: start, length: 0))
            }
            let left = max(start, range.location - 55)
            let right = min(source.length, min(max(contentEnd, NSMaxRange(range)), NSMaxRange(range) + 70))
            return Hit(range: range, line: line, context: NSRange(location: left, length: right - left))
        }
    }

    func index(after chosen: IndexSet) -> Int? {
        for offset in 0..<hits.count {
            let index = (startIndex + offset) % hits.count
            if !chosen.contains(index) { return index }
        }
        return nil
    }

    func edit(chosen: IndexSet, value: String, suffix: String) -> MarkdownEdit? {
        guard let first = chosen.first, let last = chosen.last, hits.indices.contains(last) else { return nil }
        let start = hits[first].range.location
        var cursor = start
        var replacement = ""
        for index in chosen {
            let range = hits[index].range
            replacement += source.substring(with: NSRange(location: cursor, length: range.location - cursor))
            replacement += value
            if lines { replacement += source.substring(with: range) + suffix }
            cursor = NSMaxRange(range)
        }
        let removed = source.substring(with: NSRange(location: start, length: cursor - start))
        guard !removed.utf16.elementsEqual(replacement.utf16) else { return nil }
        return MarkdownEdit(location: start, removed: removed, replacement: replacement)
    }
}

/// Validate first, then indent only whitespace outside strings. Re-encoding
/// Foundation objects would reorder keys and could round large numbers.
enum JSONIndent {
    static func format(_ text: String, indent: String) throws -> String {
        _ = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        var output = "", depth = 0, string = false, escaped = false, opened = false
        func newLine() { output += newline + String(repeating: indent, count: depth) }
        for scalar in text.unicodeScalars {
            if string {
                output.unicodeScalars.append(scalar)
                if escaped { escaped = false }
                else if scalar == "\\" { escaped = true }
                else if scalar == "\"" { string = false }
                continue
            }
            if [" ", "\r", "\n", "\t"].contains(scalar) { continue }
            let closing = scalar == "]" || scalar == "}"
            if opened && !closing { newLine() }
            if closing {
                depth -= 1
                if !opened { newLine() }
            }
            opened = scalar == "[" || scalar == "{"
            if opened { depth += 1 }
            output.unicodeScalars.append(scalar)
            if scalar == "\"" { string = true }
            if scalar == ":" { output += " " }
            if scalar == "," { newLine() }
        }
        if text.hasSuffix("\n") || text.hasSuffix("\r\n") { output += newline }
        return output
    }
}
