import Foundation

/// Pure Markdown link helpers shared by capture, prompt building, language detection,
/// rendering, and unit tests.
public enum MarkdownLinkUtils {
    private static let allowedSchemes: Set<String> = ["http", "https", "mailto"]

    /// Only external web / mailto links are preserved and clickable.
    public static func isAllowedExternalURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), allowedSchemes.contains(scheme) else {
            return false
        }
        if scheme == "http" || scheme == "https" {
            return !(url.host?.isEmpty ?? true)
        }
        return !url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Resolves a raw `href` against an optional page `baseURL`, rejecting in-page
    /// anchors (`#...`), `javascript:`, `data:`, and other non-external URLs.
    public static func resolveExternalURL(_ raw: String, baseURL: URL? = nil) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }

        let candidateString = trimmed.hasPrefix("//") ? "https:\(trimmed)" : trimmed
        let resolved: URL?
        if let direct = URL(string: candidateString), direct.scheme != nil {
            resolved = direct
        } else if let baseURL,
                  let baseScheme = baseURL.scheme?.lowercased(),
                  baseScheme == "http" || baseScheme == "https" {
            resolved = URL(string: candidateString, relativeTo: baseURL)?.absoluteURL
        } else if let encoded = candidateString.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) {
            if let direct = URL(string: encoded), direct.scheme != nil {
                resolved = direct
            } else if let baseURL,
                      let baseScheme = baseURL.scheme?.lowercased(),
                      baseScheme == "http" || baseScheme == "https" {
                resolved = URL(string: encoded, relativeTo: baseURL)?.absoluteURL
            } else {
                resolved = nil
            }
        } else {
            resolved = nil
        }

        guard let resolved, isAllowedExternalURL(resolved) else { return nil }
        return resolved
    }

    /// Formats `label` and `url` as a Markdown link while keeping outer spaces outside
    /// brackets and escaping characters that would break CommonMark link parsing.
    public static func formatMarkdownLink(label: String, url: URL) -> String {
        let leadingSpaces = String(label.prefix(while: { $0 == " " || $0 == "\t" }))
        let withoutLeading = String(label.dropFirst(leadingSpaces.count))
        let trailingSpaces = String(withoutLeading.reversed().prefix(while: { $0 == " " || $0 == "\t" }).reversed())
        let core = String(withoutLeading.dropLast(trailingSpaces.count))
            .trimmingCharacters(in: .newlines)

        guard !core.isEmpty else { return label }

        let escapedLabel = core
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")

        let encodedURL = url.absoluteString
            .replacingOccurrences(of: " ", with: "%20")
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")

        return "\(leadingSpaces)[\(escapedLabel)](\(encodedURL))\(trailingSpaces)"
    }

    public static func containsMarkdownLinks(_ text: String) -> Bool {
        countMarkdownLinks(in: text) > 0
    }

    public static func countMarkdownLinks(in text: String) -> Int {
        var count = 0
        var index = text.startIndex
        while index < text.endIndex {
            if let match = matchMarkdownLink(in: text, at: index) {
                count += 1
                index = match.end
            } else {
                index = text.index(after: index)
            }
        }
        return count
    }

    /// Replaces `[label](https://...)` with `label` for previews, language detection,
    /// and plain-text comparison.
    public static func stripMarkdownLinks(in text: String) -> String {
        guard text.contains("](") else { return text }

        var output = ""
        output.reserveCapacity(text.count)
        var index = text.startIndex
        while index < text.endIndex {
            if let match = matchMarkdownLink(in: text, at: index) {
                output.append(match.label)
                index = match.end
            } else {
                output.append(text[index])
                index = text.index(after: index)
            }
        }
        return output
    }

    /// Finds bare `http(s)://...` URLs inside plain text (for runs not already linked).
    public static func bareExternalURLMatches(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        guard text.contains("http://") || text.contains("https://") else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var matches: [(Range<String.Index>, URL)] = []

        for match in bareURLRegex.matches(in: text, range: nsRange) {
            guard var range = Range(match.range, in: text) else { continue }
            range = trimTrailingURLPunctuation(in: text, range: range)
            let raw = String(text[range])
            if let url = URL(string: raw), isAllowedExternalURL(url) {
                matches.append((range, url))
            }
        }
        return matches
    }

    private static let bareURLRegex = try! NSRegularExpression(
        pattern: #"https?://[^\s<>\"'`\[\]{}\u3000\u3001\u3002\uFF0C\uFF1B\uFF1A\uFF01\uFF1F\uFF08\uFF09\u300A\u300B\u300C\u300D\u300E\u300F\u3010\u3011]+"#
    )

    private static func trimTrailingURLPunctuation(in text: String, range: Range<String.Index>) -> Range<String.Index> {
        var end = range.upperBound
        while end > range.lowerBound {
            let prev = text.index(before: end)
            let ch = text[prev]
            if ".,;:!?".contains(ch) {
                end = prev
                continue
            }
            if ch == ")" {
                let slice = text[range.lowerBound..<end]
                let opens = slice.filter { $0 == "(" }.count
                let closes = slice.filter { $0 == ")" }.count
                if closes > opens {
                    end = prev
                    continue
                }
            }
            break
        }
        return range.lowerBound..<end
    }

    private struct LinkMatch {
        var label: String
        var end: String.Index
    }

    private static func matchMarkdownLink(in text: String, at start: String.Index) -> LinkMatch? {
        guard text[start] == "[" else { return nil }
        // Skip image syntax `![alt](url)`.
        if start > text.startIndex, text[text.index(before: start)] == "!" {
            return nil
        }

        var cursor = text.index(after: start)
        var label = ""
        var foundCloseBracket = false

        while cursor < text.endIndex {
            let ch = text[cursor]
            if ch == "\n" { return nil }
            if ch == "\\" {
                let next = text.index(after: cursor)
                if next < text.endIndex {
                    label.append(text[next])
                    cursor = text.index(after: next)
                    continue
                }
            }
            if ch == "]" {
                foundCloseBracket = true
                cursor = text.index(after: cursor)
                break
            }
            label.append(ch)
            cursor = text.index(after: cursor)
        }

        guard foundCloseBracket, !label.isEmpty,
              cursor < text.endIndex, text[cursor] == "(" else {
            return nil
        }

        let urlStart = text.index(after: cursor)
        cursor = urlStart
        var parenDepth = 0
        var foundCloseParen = false

        while cursor < text.endIndex {
            let ch = text[cursor]
            if ch == "\n" || ch == " " || ch == "\t" { return nil }
            if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                if parenDepth == 0 {
                    foundCloseParen = true
                    break
                }
                parenDepth -= 1
            }
            cursor = text.index(after: cursor)
        }

        guard foundCloseParen else { return nil }
        let rawURL = String(text[urlStart..<cursor])
        guard let url = URL(string: rawURL), isAllowedExternalURL(url) else {
            return nil
        }

        return LinkMatch(label: label, end: text.index(after: cursor))
    }
}

/// Converts HTML clipboard fragments (Chrome, Safari, Firefox, Electron) into clean
/// Markdown that preserves paragraphs, lists, code, and external hyperlinks.
public enum HTMLToMarkdownConverter {
    private static let ignoredContainers: Set<String> = [
        "script", "style", "noscript", "template", "svg", "head", "title", "iframe",
    ]
    private static let paragraphTags: Set<String> = [
        "p", "h1", "h2", "h3", "h4", "h5", "h6",
        "blockquote", "section", "article", "header", "footer", "figcaption", "dt", "dd",
    ]
    private static let lineBlockTags: Set<String> = [
        "div", "tr", "address", "main", "aside", "nav", "figure",
    ]
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr",
    ]

    private struct ListContext {
        var isOrdered: Bool
        var nextOrdinal: Int
    }

    private struct AnchorContext {
        var url: URL?
        var buffer: String
    }

    public static func convert(_ html: String, baseURL: URL? = nil) -> String {
        let fragment = extractFragment(from: html)
        guard !fragment.isEmpty else { return "" }

        var output = ""
        output.reserveCapacity(fragment.count)

        var ignoredDepth = 0
        var preDepth = 0
        var inlineCodeDepth = 0
        var listStack: [ListContext] = []
        var anchorStack: [AnchorContext] = []
        var blockquoteDepth = 0
        var justEmittedListPrefix = false

        func appendRaw(_ piece: String) {
            guard !piece.isEmpty else { return }
            if !anchorStack.isEmpty {
                anchorStack[anchorStack.count - 1].buffer.append(piece)
            } else {
                output.append(piece)
            }
            if piece.contains(where: { !$0.isWhitespace }) {
                justEmittedListPrefix = false
            }
        }

        func currentTail() -> String {
            if let last = anchorStack.last {
                return last.buffer
            }
            return output
        }

        func ensureNewlines(_ minimum: Int) {
            guard minimum > 0 else { return }
            if justEmittedListPrefix, minimum >= 1 {
                return
            }
            let target = currentTail()
            guard !target.isEmpty else { return }

            var trailingNewlines = 0
            for ch in target.reversed() {
                if ch == "\n" {
                    trailingNewlines += 1
                } else if ch == " " || ch == "\t" {
                    continue
                } else {
                    break
                }
            }

            // Trim trailing spaces before inserting a newline.
            if trailingNewlines == 0 {
                trimTrailingHorizontalWhitespace()
            }

            let needed = min(2, minimum) - trailingNewlines
            if needed > 0 {
                appendRaw(String(repeating: "\n", count: needed))
            }
        }

        func trimTrailingHorizontalWhitespace() {
            if !anchorStack.isEmpty {
                while let last = anchorStack[anchorStack.count - 1].buffer.last, last == " " || last == "\t" {
                    anchorStack[anchorStack.count - 1].buffer.removeLast()
                }
            } else {
                while let last = output.last, last == " " || last == "\t" {
                    output.removeLast()
                }
            }
        }

        func appendText(_ raw: String) {
            guard ignoredDepth == 0 else { return }
            let decoded = decodeEntities(raw)
            guard !decoded.isEmpty else { return }

            if preDepth > 0 {
                let normalized = decoded
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                appendRaw(normalized)
                return
            }

            var collapsed = ""
            collapsed.reserveCapacity(decoded.count)
            var lastWasSpace = currentTail().last == " " || currentTail().last == "\t"
            let atLineStart = currentTail().isEmpty || currentTail().last == "\n"

            for ch in decoded {
                if ch == "\u{00A0}" {
                    // Non-breaking space counts as a regular space in prose.
                    if !lastWasSpace && (!atLineStart || !collapsed.isEmpty) {
                        collapsed.append(" ")
                        lastWasSpace = true
                    }
                } else if ch.isWhitespace || ch.isNewline {
                    if !lastWasSpace && (!atLineStart || !collapsed.isEmpty) {
                        collapsed.append(" ")
                        lastWasSpace = true
                    }
                } else {
                    collapsed.append(ch)
                    lastWasSpace = false
                }
            }

            guard !collapsed.isEmpty else { return }
            if blockquoteDepth > 0, currentTail().last == "\n" || currentTail().isEmpty {
                appendRaw("> ")
            }
            appendRaw(collapsed)
        }

        func flushAnchor(_ anchor: AnchorContext) {
            let content = anchor.buffer
            guard !content.isEmpty else { return }
            guard let url = anchor.url else {
                appendRaw(content)
                return
            }

            if content.contains("\n") {
                let lines = content.components(separatedBy: "\n")
                let formatted = lines.map { line -> String in
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return "" }
                    return MarkdownLinkUtils.formatMarkdownLink(label: line, url: url)
                }.joined(separator: "\n")
                appendRaw(formatted)
            } else {
                appendRaw(MarkdownLinkUtils.formatMarkdownLink(label: content, url: url))
            }
        }

        var cursor = fragment.startIndex
        while cursor < fragment.endIndex {
            if fragment[cursor] == "<" {
                // HTML comment
                if fragment[cursor...].hasPrefix("<!--") {
                    if let commentEnd = fragment.range(of: "-->", range: fragment.index(cursor, offsetBy: 4)..<fragment.endIndex) {
                        cursor = commentEnd.upperBound
                        continue
                    } else {
                        break
                    }
                }

                // Parse tag up to matching '>' outside quotes.
                if let tagEnd = findTagEnd(in: fragment, from: cursor) {
                    let rawTag = String(fragment[fragment.index(after: cursor)..<tagEnd])
                    cursor = fragment.index(after: tagEnd)

                    let parsed = parseTag(rawTag)
                    guard !parsed.name.isEmpty else { continue }

                    if parsed.isClosing {
                        if ignoredContainers.contains(parsed.name) {
                            ignoredDepth = max(0, ignoredDepth - 1)
                            continue
                        }
                        guard ignoredDepth == 0 else { continue }

                        switch parsed.name {
                        case "a":
                            if let anchor = anchorStack.popLast() {
                                flushAnchor(anchor)
                            }
                        case "pre":
                            if preDepth > 0 {
                                preDepth -= 1
                                if preDepth == 0 {
                                    ensureNewlines(1)
                                    appendRaw("```")
                                    ensureNewlines(2)
                                }
                            }
                        case "code":
                            if preDepth == 0, inlineCodeDepth > 0 {
                                inlineCodeDepth -= 1
                                if inlineCodeDepth == 0 {
                                    appendRaw("`")
                                }
                            }
                        case "ul", "ol":
                            _ = listStack.popLast()
                            justEmittedListPrefix = false
                            ensureNewlines(2)
                        case "li":
                            justEmittedListPrefix = false
                            ensureNewlines(1)
                        case "blockquote":
                            blockquoteDepth = max(0, blockquoteDepth - 1)
                            ensureNewlines(2)
                        case "td", "th":
                            appendRaw(" ")
                        default:
                            if paragraphTags.contains(parsed.name) {
                                ensureNewlines(listStack.isEmpty ? 2 : 1)
                            } else if lineBlockTags.contains(parsed.name) {
                                ensureNewlines(1)
                            }
                        }
                    } else {
                        if ignoredContainers.contains(parsed.name) {
                            if !parsed.isSelfClosing {
                                ignoredDepth += 1
                            }
                            continue
                        }
                        guard ignoredDepth == 0 else { continue }

                        switch parsed.name {
                        case "br":
                            if currentTail().hasSuffix("\n") {
                                if !currentTail().hasSuffix("\n\n") {
                                    appendRaw("\n")
                                }
                            } else {
                                trimTrailingHorizontalWhitespace()
                                appendRaw("\n")
                            }
                        case "hr":
                            ensureNewlines(2)
                        case "a":
                            if !parsed.isSelfClosing {
                                let href = parsed.attributes["href"].flatMap { decodeEntities($0) }
                                let url = href.flatMap { MarkdownLinkUtils.resolveExternalURL($0, baseURL: baseURL) }
                                anchorStack.append(AnchorContext(url: url, buffer: ""))
                            }
                        case "pre":
                            if !parsed.isSelfClosing {
                                if preDepth == 0 {
                                    ensureNewlines(2)
                                    appendRaw("```\n")
                                }
                                preDepth += 1
                            }
                        case "code":
                            if !parsed.isSelfClosing, preDepth == 0 {
                                if inlineCodeDepth == 0 {
                                    appendRaw("`")
                                }
                                inlineCodeDepth += 1
                            }
                        case "ul":
                            if !parsed.isSelfClosing {
                                ensureNewlines(listStack.isEmpty ? 2 : 1)
                                listStack.append(ListContext(isOrdered: false, nextOrdinal: 1))
                            }
                        case "ol":
                            if !parsed.isSelfClosing {
                                ensureNewlines(listStack.isEmpty ? 2 : 1)
                                let start = parsed.attributes["start"].flatMap(Int.init) ?? 1
                                listStack.append(ListContext(isOrdered: true, nextOrdinal: max(1, start)))
                            }
                        case "li":
                            ensureNewlines(1)
                            let indent = String(repeating: "  ", count: max(0, listStack.count - 1))
                            if var top = listStack.popLast() {
                                let prefix = top.isOrdered ? "\(indent)\(top.nextOrdinal). " : "\(indent)- "
                                top.nextOrdinal += 1
                                listStack.append(top)
                                appendRaw(prefix)
                            } else {
                                appendRaw("- ")
                            }
                            justEmittedListPrefix = true
                        case "blockquote":
                            if !parsed.isSelfClosing {
                                ensureNewlines(2)
                                blockquoteDepth += 1
                            }
                        default:
                            if paragraphTags.contains(parsed.name) {
                                ensureNewlines(listStack.isEmpty ? 2 : 1)
                            } else if lineBlockTags.contains(parsed.name) {
                                ensureNewlines(1)
                            }
                        }
                    }
                    continue
                }
            }

            let nextTag = fragment[fragment.index(after: cursor)...].firstIndex(of: "<") ?? fragment.endIndex
            appendText(String(fragment[cursor..<nextTag]))
            cursor = nextTag
        }

        // Flush any unclosed anchors from truncated HTML fragments.
        while let anchor = anchorStack.popLast() {
            flushAnchor(anchor)
        }
        if preDepth > 0 {
            ensureNewlines(1)
            appendRaw("```")
        }

        return cleanupMarkdown(output)
    }

    private static func extractFragment(from html: String) -> String {
        let lower = html.lowercased()
        let startMarker = "<!--startfragment-->"
        let endMarker = "<!--endfragment-->"
        if let startRange = lower.range(of: startMarker),
           let endRange = lower.range(of: endMarker, range: startRange.upperBound..<lower.endIndex) {
            return String(html[startRange.upperBound..<endRange.lowerBound])
        }
        return html
    }

    private static func findTagEnd(in text: String, from start: String.Index) -> String.Index? {
        var cursor = text.index(after: start)
        var quote: Character?

        while cursor < text.endIndex {
            let ch = text[cursor]
            if let activeQuote = quote {
                if ch == activeQuote {
                    quote = nil
                }
            } else {
                if ch == "\"" || ch == "'" {
                    quote = ch
                } else if ch == ">" {
                    return cursor
                }
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }

    private struct ParsedTag {
        var name: String
        var isClosing: Bool
        var isSelfClosing: Bool
        var attributes: [String: String]
    }

    private static func parseTag(_ raw: String) -> ParsedTag {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("!"), !trimmed.hasPrefix("?") else {
            return ParsedTag(name: "", isClosing: false, isSelfClosing: false, attributes: [:])
        }

        var isClosing = false
        var body = trimmed
        if body.hasPrefix("/") {
            isClosing = true
            body.removeFirst()
        }

        var isSelfClosing = false
        if !isClosing, body.hasSuffix("/") {
            isSelfClosing = true
            body.removeLast()
        }

        body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            return ParsedTag(name: "", isClosing: isClosing, isSelfClosing: isSelfClosing, attributes: [:])
        }

        let nameEnd = body.firstIndex(where: { $0.isWhitespace || $0 == "/" }) ?? body.endIndex
        let name = String(body[..<nameEnd]).lowercased()
        if voidTags.contains(name) {
            isSelfClosing = true
        }

        var attributes: [String: String] = [:]
        if !isClosing, nameEnd < body.endIndex {
            attributes = parseAttributes(String(body[nameEnd...]))
        }

        return ParsedTag(name: name, isClosing: isClosing, isSelfClosing: isSelfClosing, attributes: attributes)
    }

    private static func parseAttributes(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        var cursor = raw.startIndex

        while cursor < raw.endIndex {
            while cursor < raw.endIndex, raw[cursor].isWhitespace || raw[cursor] == "/" {
                cursor = raw.index(after: cursor)
            }
            guard cursor < raw.endIndex else { break }

            let nameStart = cursor
            while cursor < raw.endIndex, !raw[cursor].isWhitespace, raw[cursor] != "=", raw[cursor] != "/" {
                cursor = raw.index(after: cursor)
            }
            let attrName = String(raw[nameStart..<cursor]).lowercased()

            while cursor < raw.endIndex, raw[cursor].isWhitespace {
                cursor = raw.index(after: cursor)
            }

            if cursor < raw.endIndex, raw[cursor] == "=" {
                cursor = raw.index(after: cursor)
                while cursor < raw.endIndex, raw[cursor].isWhitespace {
                    cursor = raw.index(after: cursor)
                }
                guard cursor < raw.endIndex else { break }

                let value: String
                if raw[cursor] == "\"" || raw[cursor] == "'" {
                    let quote = raw[cursor]
                    cursor = raw.index(after: cursor)
                    let valueStart = cursor
                    while cursor < raw.endIndex, raw[cursor] != quote {
                        cursor = raw.index(after: cursor)
                    }
                    value = String(raw[valueStart..<cursor])
                    if cursor < raw.endIndex {
                        cursor = raw.index(after: cursor)
                    }
                } else {
                    let valueStart = cursor
                    while cursor < raw.endIndex, !raw[cursor].isWhitespace {
                        cursor = raw.index(after: cursor)
                    }
                    value = String(raw[valueStart..<cursor])
                }

                if !attrName.isEmpty {
                    result[attrName] = value
                }
            }
        }

        return result
    }

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }

        var output = ""
        output.reserveCapacity(text.count)
        var cursor = text.startIndex

        while cursor < text.endIndex {
            if text[cursor] == "&",
               let semi = text[cursor...].firstIndex(of: ";"),
               text.distance(from: cursor, to: semi) <= 12 {
                let entity = String(text[text.index(after: cursor)..<semi])
                if let decoded = decodeEntity(entity) {
                    output.append(decoded)
                    cursor = text.index(after: semi)
                    continue
                }
            }
            output.append(text[cursor])
            cursor = text.index(after: cursor)
        }

        return output
    }

    private static func decodeEntity(_ entity: String) -> String? {
        if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
            let hex = String(entity.dropFirst(2))
            if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                return String(scalar)
            }
            return nil
        }
        if entity.hasPrefix("#") {
            let dec = String(entity.dropFirst())
            if let code = UInt32(dec, radix: 10), let scalar = UnicodeScalar(code) {
                return String(scalar)
            }
            return nil
        }

        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return " "
        case "ensp", "emsp", "thinsp": return " "
        case "mdash": return "—"
        case "ndash": return "–"
        case "hellip": return "…"
        case "lsquo": return "‘"
        case "rsquo": return "’"
        case "ldquo": return "“"
        case "rdquo": return "”"
        case "middot": return "\u{00B7}"
        case "bull": return "•"
        case "copy": return "©"
        case "reg": return "®"
        case "trade": return "™"
        case "times": return "×"
        case "rarr": return "→"
        case "larr": return "←"
        default: return nil
        }
    }

    private static func cleanupMarkdown(_ raw: String) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var inFence = false
        var cleanedLines: [String] = []
        cleanedLines.reserveCapacity(lines.count)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                cleanedLines.append(trimmed)
                continue
            }
            if inFence {
                cleanedLines.append(line)
            } else {
                // Trim trailing spaces and collapse empty inline code pairs ``.
                var normalized = line.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
                if normalized.trimmingCharacters(in: .whitespaces) == "``" {
                    normalized = ""
                }
                cleanedLines.append(normalized)
            }
        }

        let joined = cleanedLines.joined(separator: "\n")
        return AccessibilitySelectionHelpers.sanitizeSelectedText(joined)
    }
}

/// Converts an `NSAttributedString` (from Accessibility or RTF pasteboard) into Markdown,
/// merging contiguous runs with the same link URL into single `[text](url)` spans.
public enum AttributedStringMarkdownConverter {
    public static func defaultLinkURL(from value: Any) -> URL? {
        if let url = value as? URL {
            return MarkdownLinkUtils.isAllowedExternalURL(url) ? url : nil
        }
        if let string = value as? String {
            return MarkdownLinkUtils.resolveExternalURL(string)
        }
        return nil
    }

    public static func convert(
        _ attributed: NSAttributedString,
        baseURL: URL? = nil,
        linkURLResolver: (Any) -> URL? = defaultLinkURL
    ) -> String {
        let fullLength = attributed.length
        guard fullLength > 0 else { return "" }

        let nsText = attributed.string as NSString
        let axLinkKey = NSAttributedString.Key("AXLink")
        let nsLinkKey = NSAttributedString.Key("NSLink")

        struct Segment {
            var text: String
            var url: URL?
        }

        var segments: [Segment] = []

        attributed.enumerateAttributes(
            in: NSRange(location: 0, length: fullLength),
            options: []
        ) { attributes, range, _ in
            let chunk = nsText.substring(with: range)
            guard !chunk.isEmpty else { return }

            var resolvedURL: URL?
            if let rawLink = attributes[nsLinkKey] {
                resolvedURL = resolve(rawLink, baseURL: baseURL, resolver: linkURLResolver)
            }
            if resolvedURL == nil, let rawAXLink = attributes[axLinkKey] {
                resolvedURL = resolve(rawAXLink, baseURL: baseURL, resolver: linkURLResolver)
            }

            if var last = segments.last, last.url == resolvedURL {
                last.text.append(chunk)
                segments[segments.count - 1] = last
            } else {
                segments.append(Segment(text: chunk, url: resolvedURL))
            }
        }

        var output = ""
        output.reserveCapacity(fullLength)

        for segment in segments {
            let normalizedText = segment.text
                .replacingOccurrences(of: "\u{2029}", with: "\n\n")
                .replacingOccurrences(of: "\u{2028}", with: "\n")
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")

            guard let url = segment.url else {
                output.append(normalizedText)
                continue
            }

            if normalizedText.contains("\n") {
                let pieces = normalizedText.components(separatedBy: "\n")
                let formatted = pieces.map { piece -> String in
                    let trimmed = piece.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return "" }
                    return MarkdownLinkUtils.formatMarkdownLink(label: piece, url: url)
                }.joined(separator: "\n")
                output.append(formatted)
            } else {
                output.append(MarkdownLinkUtils.formatMarkdownLink(label: normalizedText, url: url))
            }
        }

        return AccessibilitySelectionHelpers.sanitizeSelectedText(output)
    }

    private static func resolve(_ raw: Any, baseURL: URL?, resolver: (Any) -> URL?) -> URL? {
        if let url = resolver(raw), MarkdownLinkUtils.isAllowedExternalURL(url) {
            return url
        }
        if let string = raw as? String {
            return MarkdownLinkUtils.resolveExternalURL(string, baseURL: baseURL)
        }
        return nil
    }
}

/// Compares a clipboard-copied rich selection against an Accessibility baseline so we
/// only adopt the clipboard version when it represents the same selection and adds real
/// structure (paragraph breaks or external links).
public enum RichSelectionMatcher {
    public static func shouldPreferRichCandidate(rich: String, over baseline: String) -> Bool {
        let cleanRich = AccessibilitySelectionHelpers.sanitizeSelectedText(rich)
        let cleanBaseline = AccessibilitySelectionHelpers.sanitizeSelectedText(baseline)
        guard !cleanRich.isEmpty else { return false }
        guard !cleanBaseline.isEmpty else { return true }

        guard matchesSameSelection(rich: cleanRich, baseline: cleanBaseline) else {
            return false
        }

        let richLinks = MarkdownLinkUtils.countMarkdownLinks(in: cleanRich)
        let baseLinks = MarkdownLinkUtils.countMarkdownLinks(in: cleanBaseline)
        if richLinks > baseLinks {
            return true
        }
        if baseLinks > richLinks {
            return false
        }

        let richListItems = countMarkdownListItems(in: cleanRich)
        let baseListItems = countMarkdownListItems(in: cleanBaseline)
        if richListItems > baseListItems {
            return true
        }
        if baseListItems > richListItems {
            return false
        }

        let richBlankParagraphs = countMatches(of: "\n\n", in: cleanRich)
        let baseBlankParagraphs = countMatches(of: "\n\n", in: cleanBaseline)
        if richBlankParagraphs > baseBlankParagraphs {
            return true
        }

        let richNewlines = cleanRich.filter { $0 == "\n" }.count
        let baseNewlines = cleanBaseline.filter { $0 == "\n" }.count
        if richNewlines > baseNewlines {
            return true
        }

        return false
    }

    static func matchesSameSelection(rich: String, baseline: String) -> Bool {
        let a = fingerprint(rich)
        let b = fingerprint(baseline)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }

        let shorterCount = min(a.count, b.count)
        let longerCount = max(a.count, b.count)
        guard Double(shorterCount) / Double(longerCount) >= 0.85 else { return false }

        // Common prefix + suffix cover minor formatting differences (list markers,
        // typographic quotes, or trailing punctuation) while rejecting unrelated text.
        let aChars = Array(a)
        let bChars = Array(b)
        var prefixLen = 0
        while prefixLen < shorterCount && aChars[prefixLen] == bChars[prefixLen] {
            prefixLen += 1
        }
        var suffixLen = 0
        while suffixLen < (shorterCount - prefixLen)
            && aChars[aChars.count - 1 - suffixLen] == bChars[bChars.count - 1 - suffixLen] {
            suffixLen += 1
        }

        if Double(prefixLen + suffixLen) / Double(longerCount) >= 0.8 {
            return true
        }

        // Multiple small differences (e.g. inline ordered-list markers `1.`/`2.` in
        // flattened AX text or repeated typographic quotes) break prefix+suffix matching
        // even when almost every character aligns in order.
        let aMid = aChars[prefixLen..<(aChars.count - suffixLen)]
        let bMid = bChars[prefixLen..<(bChars.count - suffixLen)]
        let midMatched = alignedCharacterCount(aMid, bMid)
        return Double(prefixLen + suffixLen + midMatched) / Double(longerCount) >= 0.85
    }

    private static func alignedCharacterCount(_ a: ArraySlice<Character>, _ b: ArraySlice<Character>) -> Int {
        let aArr = Array(a)
        let bArr = Array(b)
        var i = 0
        var j = 0
        var matched = 0
        let window = 16

        while i < aArr.count && j < bArr.count {
            if aArr[i] == bArr[j] {
                matched += 1
                i += 1
                j += 1
                continue
            }

            var bestSkip = Int.max
            var advanceA = 0
            var advanceB = 0
            let anchorLen = min(3, min(aArr.count - i, bArr.count - j))

            let maxDA = min(window, aArr.count - i - anchorLen)
            if maxDA >= 1 {
                for da in 1...maxDA {
                    if slicesEqual(aArr, i + da, bArr, j, length: anchorLen) {
                        bestSkip = da
                        advanceA = da
                        advanceB = 0
                        break
                    }
                }
            }

            let maxDB = min(window, bArr.count - j - anchorLen)
            if maxDB >= 1 {
                for db in 1...maxDB {
                    if db >= bestSkip { break }
                    if slicesEqual(aArr, i, bArr, j + db, length: anchorLen) {
                        bestSkip = db
                        advanceA = 0
                        advanceB = db
                        break
                    }
                }
            }

            if bestSkip < Int.max {
                i += advanceA
                j += advanceB
            } else {
                i += 1
                j += 1
            }
        }

        return matched
    }

    private static func slicesEqual(
        _ a: [Character],
        _ aStart: Int,
        _ b: [Character],
        _ bStart: Int,
        length: Int
    ) -> Bool {
        for offset in 0..<length {
            if a[aStart + offset] != b[bStart + offset] {
                return false
            }
        }
        return true
    }

    private static func fingerprint(_ text: String) -> String {
        let withoutLinks = MarkdownLinkUtils.stripMarkdownLinks(in: text)
        let strippedLines = withoutLinks
            .components(separatedBy: "\n")
            .map { line -> String in
                line.replacingOccurrences(
                    of: #"^\s*(?:[-*+•]\s+|\d+[.)]\s+|>\s*|#{1,6}\s+|```.*)"#,
                    with: "",
                    options: .regularExpression
                )
            }
            .joined()

        var result = ""
        result.reserveCapacity(strippedLines.count)
        for scalar in strippedLines.lowercased().unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            if scalar == "`" || scalar == "\u{200B}" || scalar == "\u{FEFF}" { continue }
            // Chromium/WebKit AX can flatten `<ul><li>` onto one line with inline bullets.
            if scalar == "\u{2022}" || scalar == "\u{25E6}" || scalar == "\u{25AA}"
                || scalar == "\u{25AB}" || scalar == "\u{2023}" || scalar == "\u{2043}" {
                continue
            }
            // Normalize typographic quotes so AX vs HTML quote-style drift stays aligned.
            if scalar == "\u{2018}" || scalar == "\u{2019}" {
                result.unicodeScalars.append("'")
                continue
            }
            if scalar == "\u{201C}" || scalar == "\u{201D}" {
                result.unicodeScalars.append("\"")
                continue
            }
            result.unicodeScalars.append(scalar)
        }
        return result
    }

    private static func countMarkdownListItems(in text: String) -> Int {
        var count = 0
        text.enumerateLines { line, _ in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                count += 1
                return
            }
            var cursor = trimmed.startIndex
            var digits = 0
            while cursor < trimmed.endIndex, trimmed[cursor].isASCII, trimmed[cursor].isNumber {
                digits += 1
                cursor = trimmed.index(after: cursor)
            }
            guard digits > 0, cursor < trimmed.endIndex else { return }
            let punct = trimmed[cursor]
            guard punct == "." || punct == ")" else { return }
            let afterPunct = trimmed.index(after: cursor)
            if afterPunct < trimmed.endIndex && trimmed[afterPunct] == " " {
                count += 1
            }
        }
        return count
    }

    private static func countMatches(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var searchStart = haystack.startIndex
        while let found = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            count += 1
            searchStart = found.upperBound
        }
        return count
    }
}

/// Normalizes LLM Markdown output so single-newline prose breaks are rendered as distinct
/// paragraphs instead of being collapsed by CommonMark soft-break rules.
public enum MarkdownDisplayNormalizer {
    public static func normalizeForDisplay(_ markdown: String) -> String {
        let normalizedLineEndings = markdown
            .replacingOccurrences(of: "\u{2029}", with: "\n\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard normalizedLineEndings.contains("\n") else {
            return normalizedLineEndings
        }

        let lines = normalizedLineEndings.components(separatedBy: "\n")
        var result: [String] = []
        result.reserveCapacity(lines.count * 2)

        var inFence = false
        var fenceChar: Character = "`"
        var previousNormalizedLine: String?

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            let isFenceToggle: Bool
            if !inFence {
                if trimmed.hasPrefix("```") {
                    inFence = true
                    fenceChar = "`"
                    isFenceToggle = true
                } else if trimmed.hasPrefix("~~~") {
                    inFence = true
                    fenceChar = "~"
                    isFenceToggle = true
                } else {
                    isFenceToggle = false
                }
            } else {
                let closingPrefix = String(repeating: fenceChar, count: 3)
                if trimmed.hasPrefix(closingPrefix) {
                    inFence = false
                    isFenceToggle = true
                } else {
                    isFenceToggle = false
                }
            }

            let line = (!inFence && !isFenceToggle) ? normalizeUnicodeBulletLine(rawLine) : rawLine

            if let previous = previousNormalizedLine {
                let needsBlankLine = shouldPromoteSingleNewline(
                    between: previous,
                    and: line,
                    inFence: inFence,
                    isFenceToggle: isFenceToggle
                )
                if needsBlankLine {
                    result.append("")
                }
            }

            result.append(line)
            previousNormalizedLine = line
        }

        return result
            .joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func shouldPromoteSingleNewline(
        between previous: String,
        and current: String,
        inFence: Bool,
        isFenceToggle: Bool
    ) -> Bool {
        // Keep everything verbatim inside a fenced code block.
        if inFence && !isFenceToggle {
            return false
        }
        // Opening fence after prose starts a new block; closing fence stays attached to code.
        if isFenceToggle {
            return inFence && !previous.trimmingCharacters(in: .whitespaces).isEmpty
        }

        let prevTrimmed = previous.trimmingCharacters(in: .whitespaces)
        let currTrimmed = current.trimmingCharacters(in: .whitespaces)

        // Already a blank line boundary.
        if prevTrimmed.isEmpty || currTrimmed.isEmpty {
            return false
        }

        // Keep tight lists together (item -> item or item -> indented continuation).
        if isListLine(prevTrimmed) && (isListLine(currTrimmed) || isIndentedContinuation(current)) {
            return false
        }
        if isIndentedContinuation(previous) && isListLine(currTrimmed) {
            return false
        }

        // Keep multi-line blockquotes together.
        if prevTrimmed.hasPrefix(">") && currTrimmed.hasPrefix(">") {
            return false
        }

        // Keep Markdown tables intact.
        if isTableLine(prevTrimmed) && isTableLine(currTrimmed) {
            return false
        }

        // Everything else (prose paragraphs, title + body, etc.) gets an explicit blank line
        // so CommonMark does not fold the single newline into a soft space.
        return true
    }

    private static func isListLine(_ trimmed: String) -> Bool {
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            return true
        }
        // Ordered list: digits followed by `. ` or `) `.
        var cursor = trimmed.startIndex
        var digits = 0
        while cursor < trimmed.endIndex, trimmed[cursor].isASCII, trimmed[cursor].isNumber {
            digits += 1
            cursor = trimmed.index(after: cursor)
        }
        guard digits > 0, cursor < trimmed.endIndex else { return false }
        let punct = trimmed[cursor]
        guard punct == "." || punct == ")" else { return false }
        let afterPunct = trimmed.index(after: cursor)
        return afterPunct < trimmed.endIndex && trimmed[afterPunct] == " "
    }

    private static func isIndentedContinuation(_ rawLine: String) -> Bool {
        rawLine.hasPrefix("  ") || rawLine.hasPrefix("\t")
    }

    private static func normalizeUnicodeBulletLine(_ line: String) -> String {
        var cursor = line.startIndex
        while cursor < line.endIndex && (line[cursor] == " " || line[cursor] == "\t") {
            cursor = line.index(after: cursor)
        }
        guard cursor < line.endIndex, line[cursor] == "•" else { return line }
        let afterBullet = line.index(after: cursor)
        guard afterBullet < line.endIndex, line[afterBullet] == " " || line[afterBullet] == "\t" else {
            return line
        }
        var contentStart = afterBullet
        while contentStart < line.endIndex && (line[contentStart] == " " || line[contentStart] == "\t") {
            contentStart = line.index(after: contentStart)
        }
        guard contentStart < line.endIndex else { return line }
        return "\(line[..<cursor])- \(line[contentStart...])"
    }

    private static func isTableLine(_ trimmed: String) -> Bool {
        trimmed.contains("|") && (trimmed.hasPrefix("|") || trimmed.hasSuffix("|"))
    }
}
