import Foundation

/// Line-level formatting (headings, lists, tasks, numbered lists, quotes) and per-line inline wrapping.
///
/// A line is `indent + quote + block + content`. The *block* (heading or list/task marker) is a single
/// exclusive slot, so applying a block format replaces the existing one instead of stacking another on top.
/// The *quote* is an independent layer, so it combines with any block (`> - [ ] item`). Everything works on
/// each selected line, and only that prefix is rewritten: content, indentation and line endings are kept.
extension MarkdownEditing {
    public enum BlockFormat: Equatable, Sendable {
        case heading(Int)
        case bullet
        case task
        case numbered
        case quote
    }

    struct BlockLine {
        var indent = ""
        var quote = ""
        /// Raw heading or list-marker text between the quote and the content (including its spaces).
        var block = ""
        var heading: Int?
        var marker: String?
        var checkbox = false
        var content = ""
        var isThematicBreak = false

        var isOrdered: Bool { marker.map { $0.hasSuffix(".") || $0.hasSuffix(")") } ?? false }
        var prefixLength: Int { (indent + quote + block).utf16.count }
        var isBlank: Bool { (indent + quote + block + content).trimmingCharacters(in: .whitespaces).isEmpty }

        func has(_ format: BlockFormat) -> Bool {
            switch format {
            case .heading(let level): heading == level
            case .bullet: marker != nil && !isOrdered && !checkbox
            case .task: marker != nil && checkbox
            case .numbered: marker != nil && isOrdered
            case .quote: !quote.isEmpty
            }
        }
    }

    static func parseBlockLine(_ line: String) -> BlockLine {
        let u = Array(line.utf16)
        var i = 0
        func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 }
        func text(_ from: Int, _ to: Int) -> String {
            String(utf16CodeUnits: Array(u[from..<to]), count: to - from)
        }
        func skipSpaces() { while i < u.count, isSpace(u[i]) { i += 1 } }

        var result = BlockLine()
        skipSpaces()
        result.indent = text(0, i)

        let quoteStart = i
        while i < u.count, u[i] == 0x3E {
            i += 1
            if i < u.count, isSpace(u[i]) { i += 1 }
        }
        result.quote = text(quoteStart, i)

        let rest = text(i, u.count).trimmingCharacters(in: .whitespaces)
        if rest.count >= 3, let first = rest.first, "-*_".contains(first),
            rest.allSatisfy({ $0 == first || $0 == " " })
        {
            result.isThematicBreak = true
            result.content = text(i, u.count)
            return result
        }

        let blockStart = i
        var hashes = 0
        while i + hashes < u.count, u[i + hashes] == 0x23 { hashes += 1 }
        if (1...6).contains(hashes), i + hashes < u.count, isSpace(u[i + hashes]) {
            i += hashes
            skipSpaces()
            result.heading = hashes
        } else {
            // Stray repeated markers ("- [ ] - [ ] * text", left by pasting or toggling) collapse into one.
            func markerEnd(at p: Int) -> Int? {
                var j = p
                if j < u.count, [0x2D, 0x2A, 0x2B].contains(u[j]) {
                    j += 1
                } else {
                    let digits = j
                    while j < u.count, u[j] >= 0x30, u[j] <= 0x39 { j += 1 }
                    guard j > digits, j < u.count, u[j] == 0x2E || u[j] == 0x29 else { return nil }
                    j += 1
                }
                guard j < u.count, isSpace(u[j]) else { return nil }
                return j
            }
            func boxEnd(at p: Int) -> Int? {
                guard p + 2 < u.count, u[p] == 0x5B, [0x20, 0x78, 0x58].contains(u[p + 1]), u[p + 2] == 0x5D
                else { return nil }
                guard p + 3 == u.count || isSpace(u[p + 3]) else { return nil }
                return p + 3
            }
            while true {
                if let end = markerEnd(at: i) {
                    if result.marker == nil { result.marker = text(i, end) }
                    i = end
                    skipSpaces()
                } else if result.marker != nil, let end = boxEnd(at: i) {
                    result.checkbox = true
                    i = end
                    skipSpaces()
                } else {
                    break
                }
            }
        }
        result.block = text(blockStart, i)
        result.content = text(i, u.count)
        return result
    }

    private static func isNewline(_ c: unichar) -> Bool { c == 0x0A || c == 0x0D }

    private struct SelectedLine {
        var location: Int
        var body: String
        var terminator: String
        var parsed: BlockLine
        var fenced: Bool
        var applicable = true
    }

    /// The selected lines, widened to whole lines, with fenced-code lines flagged. A selection that ends at the
    /// very start of a line does not include that line.
    private static func selectedLines(in text: String, selection: NSRange) -> (lines: [SelectedLine], block: NSRange) {
        let ns = text as NSString
        let location = min(selection.location, ns.length)
        let length = min(selection.length, ns.length - location)
        let first = ns.lineRange(for: NSRange(location: location, length: 0))
        var endLocation = location + length
        if length > 0, isNewline(ns.character(at: endLocation - 1)) { endLocation -= 1 }
        let last = ns.lineRange(for: NSRange(location: max(endLocation, first.location), length: 0))
        let block = NSRange(location: first.location, length: max(0, NSMaxRange(last) - first.location))

        var fencedStarts = Set<Int>()
        var inFence = false
        var position = 0
        while position < ns.length {
            let range = ns.lineRange(for: NSRange(location: position, length: 0))
            let body = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            let isFence = body.hasPrefix("```") || body.hasPrefix("~~~")
            if isFence { inFence.toggle(); fencedStarts.insert(range.location) } else if inFence { fencedStarts.insert(range.location) }
            if range.location >= NSMaxRange(block) { break }
            position = NSMaxRange(range)
        }

        var lines: [SelectedLine] = []
        var cursor = block.location
        while cursor < NSMaxRange(block) {
            let range = ns.lineRange(for: NSRange(location: cursor, length: 0))
            var bodyRange = range
            while bodyRange.length > 0, isNewline(ns.character(at: NSMaxRange(bodyRange) - 1)) { bodyRange.length -= 1 }
            let body = ns.substring(with: bodyRange)
            lines.append(SelectedLine(
                location: range.location, body: body,
                terminator: ns.substring(with: NSRange(location: NSMaxRange(bodyRange), length: NSMaxRange(range) - NSMaxRange(bodyRange))),
                parsed: parseBlockLine(body), fenced: fencedStarts.contains(range.location)))
            if range.length == 0 { break }
            cursor = NSMaxRange(range)
        }
        if lines.isEmpty {
            lines.append(SelectedLine(location: block.location, body: "", terminator: "", parsed: parseBlockLine(""),
                                      fenced: fencedStarts.contains(block.location)))
        }
        let single = lines.count == 1
        for index in lines.indices {
            let line = lines[index]
            // Blank lines between paragraphs stay as they are, but a lone empty line can still start a list.
            lines[index].applicable = !line.fenced && !line.parsed.isThematicBreak && (single || !line.parsed.isBlank)
        }
        return (lines, block)
    }

    private static func dropOuterQuote(_ quote: String) -> String {
        var chars = Array(quote)
        guard let index = chars.firstIndex(of: ">") else { return quote }
        chars.remove(at: index)
        if index < chars.count, chars[index] == " " || chars[index] == "\t" { chars.remove(at: index) }
        return String(chars)
    }

    /// Applies `format` to every selected line. Clicking it again on lines that already have it removes it; a
    /// different heading, list, task or numbered format replaces the current one; the quote layer is independent.
    public static func setBlockFormat(in text: String, selection: NSRange, format: BlockFormat) -> TextEdit {
        let (lines, block) = selectedLines(in: text, selection: selection)
        let targets = lines.filter(\.applicable)
        let remove = targets.allSatisfy { $0.parsed.has(format) }

        var number = 0
        var pieces: [String] = []
        // Per line: where it starts before/after, and how long its prefix was/is, to carry the selection across.
        var map: [(old: Int, new: Int, oldPrefix: Int, newPrefix: Int, oldLength: Int)] = []
        var newStart = block.location
        for (index, line) in lines.enumerated() {
            var parsed = line.parsed
            if line.applicable {
                switch format {
                case .quote:
                    if remove { parsed.quote = dropOuterQuote(parsed.quote) } else if parsed.quote.isEmpty { parsed.quote = "> " }
                case .heading(let level):
                    parsed.block = remove ? "" : String(repeating: "#", count: level) + " "
                case .bullet:
                    parsed.block = remove ? "" : "- "
                case .task:
                    parsed.block = remove ? "" : "- [ ] "
                case .numbered:
                    number += 1
                    parsed.block = remove ? "" : "\(number). "
                }
            }
            let newPrefix = parsed.indent + parsed.quote + parsed.block
            let piece = newPrefix + parsed.content + (index == lines.count - 1 ? "" : line.terminator)
            pieces.append(piece)
            map.append((line.location, newStart, line.parsed.prefixLength, newPrefix.utf16.count,
                        (line.body + line.terminator).utf16.count))
            newStart += piece.utf16.count
        }
        let replacement = pieces.joined()

        func carry(_ location: Int) -> Int {
            for entry in map where location >= entry.old && location <= entry.old + entry.oldLength {
                let inLine = location - entry.old
                if inLine >= entry.oldPrefix { return entry.new + entry.newPrefix + (inLine - entry.oldPrefix) }
                return entry.new + entry.newPrefix
            }
            return block.location + replacement.utf16.count
        }
        let start = carry(selection.location)
        let end = selection.length == 0 ? start : max(start, carry(NSMaxRange(selection)))

        let lastTerminator = lines[lines.count - 1].terminator.utf16.count
        let range = NSRange(location: block.location, length: max(0, block.length - lastTerminator))
        return TextEdit(range: range, replacement: replacement, selection: NSRange(location: start, length: end - start))
    }

    /// Wraps (or unwraps) each selected line's content with `marker`, leaving list/quote/heading prefixes outside the
    /// markers. Used when an inline format is applied to a selection spanning several lines.
    static func toggleWrapPerLine(in text: String, selection: NSRange, marker: String) -> TextEdit? {
        let ns = text as NSString
        guard selection.length > 0 else { return nil }
        let selected = ns.substring(with: NSRange(location: selection.location, length: min(selection.length, ns.length - selection.location)))
        guard selected.contains(where: \.isNewline) else { return nil }

        let (lines, _) = selectedLines(in: text, selection: selection)
        let m = (marker as NSString).length
        let selectionEnd = NSMaxRange(selection)

        struct Region { var range: NSRange; var text: String }
        var regions: [Region] = []
        for line in lines where line.applicable && !line.parsed.isBlank {
            let contentStart = line.location + line.parsed.prefixLength
            let contentEnd = line.location + (line.body as NSString).length
            let start = max(contentStart, selection.location)
            let end = min(contentEnd, selectionEnd)
            guard end > start else { continue }
            var range = NSRange(location: start, length: end - start)
            let value = ns.substring(with: range)
            let leading = value.prefix { $0 == " " || $0 == "\t" }.utf16.count
            let trailing = String(value.reversed().prefix { $0 == " " || $0 == "\t" }).utf16.count
            guard leading + trailing < range.length else { continue }
            range = NSRange(location: range.location + leading, length: range.length - leading - trailing)
            regions.append(Region(range: range, text: ns.substring(with: range)))
        }
        guard !regions.isEmpty else { return nil }

        func wrapped(_ region: Region) -> Bool {
            region.text.hasPrefix(marker) && region.text.hasSuffix(marker) && region.range.length >= 2 * m
        }
        let remove = regions.allSatisfy(wrapped)

        var output = ""
        var cursor = regions[0].range.location
        for region in regions {
            output += ns.substring(with: NSRange(location: cursor, length: region.range.location - cursor))
            if remove {
                output += (region.text as NSString).substring(with: NSRange(location: m, length: region.range.length - 2 * m))
            } else if wrapped(region) {
                output += region.text
            } else {
                output += marker + region.text + marker
            }
            cursor = NSMaxRange(region.range)
        }
        let span = NSRange(location: regions[0].range.location, length: cursor - regions[0].range.location)
        return TextEdit(
            range: span, replacement: output,
            selection: NSRange(location: span.location, length: (output as NSString).length))
    }
}
