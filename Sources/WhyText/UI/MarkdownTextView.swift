import AppKit
import Foundation
import SwiftUI
import WhyTextCore

struct MarkdownTextView: NSViewRepresentable {
    var markdown: String
    var fontSize: CGFloat = 15

    func makeNSView(context: Context) -> SelectableMarkdownTextView {
        let textView = SelectableMarkdownTextView()
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.linkTextAttributes = [
            .foregroundColor: AstryxColor.accentTextNSColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
        return textView
    }

    func updateNSView(_ nsView: SelectableMarkdownTextView, context: Context) {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        nsView.setMarkdown(trimmed, fontSize: fontSize)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SelectableMarkdownTextView, context: Context) -> CGSize? {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        nsView.setMarkdown(trimmed, fontSize: fontSize)

        if let proposedWidth = proposal.width, proposedWidth.isFinite, proposedWidth > 0 {
            return CGSize(width: proposedWidth, height: nsView.measuredHeight(forWidth: proposedWidth))
        }
        if nsView.bounds.width > 1 {
            return CGSize(width: nsView.bounds.width, height: nsView.measuredHeight(forWidth: nsView.bounds.width))
        }
        return nil
    }
}

private extension NSAttributedString.Key {
    static let whyTextBlockquote = NSAttributedString.Key("WhyTextBlockquote")
    static let whyTextCodeBlock = NSAttributedString.Key("WhyTextCodeBlock")
    static let whyTextInlineCode = NSAttributedString.Key("WhyTextInlineCode")
}

final class SelectableMarkdownTextView: NSTextView {
    private var lastRenderedMarkdown: String = ""
    private var lastRenderedFontSize: CGFloat = 0

    override var acceptsFirstResponder: Bool { true }

    override var intrinsicContentSize: NSSize {
        guard let layoutManager, let textContainer else {
            return NSSize(width: NSView.noIntrinsicMetric, height: 0)
        }

        layoutManager.ensureLayout(for: textContainer)
        let usedRect = layoutManager.usedRect(for: textContainer)
        let height = ceil(usedRect.height + textContainerInset.height * 2)
        return NSSize(width: NSView.noIntrinsicMetric, height: max(0, height))
    }

    /// Computes the exact rendered height for a proposed width without corrupting
    /// the live container's wrapping when SwiftUI probes candidate widths.
    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        guard let layoutManager, let textContainer else { return 0 }
        let effectiveWidth = max(1, width)
        let previousSize = textContainer.containerSize
        let needsResize = abs(previousSize.width - effectiveWidth) > 0.5
            || previousSize.height != .greatestFiniteMagnitude
        if needsResize {
            textContainer.containerSize = NSSize(width: effectiveWidth, height: .greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
        let usedRect = layoutManager.usedRect(for: textContainer)
        if needsResize && bounds.width > 1 {
            textContainer.containerSize = previousSize
            layoutManager.ensureLayout(for: textContainer)
        }
        return ceil(max(0, usedRect.height + textContainerInset.height * 2))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        textContainer?.containerSize = NSSize(width: max(0, newSize.width), height: .greatestFiniteMagnitude)
        invalidateIntrinsicContentSize()
    }

    override func clicked(onLink link: Any, at charIndex: Int) {
        let url: URL?
        if let linkURL = link as? URL {
            url = linkURL
        } else if let linkString = link as? String {
            url = URL(string: linkString)
        } else {
            url = nil
        }
        guard let url, MarkdownLinkUtils.isAllowedExternalURL(url) else { return }
        NSWorkspace.shared.open(url)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let textStorage, let layoutManager, let textContainer, textStorage.length > 0 else { return }

        let fullRange = NSRange(location: 0, length: textStorage.length)
        let origin = textContainerOrigin
        let containerWidth = textContainer.containerSize.width

        // Blockquote left rules: quiet warm-gray vertical bars anchored to text height.
        textStorage.enumerateAttribute(.whyTextBlockquote, in: fullRange, options: []) { value, range, _ in
            guard (value as? Bool) == true else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }

            var topY = CGFloat.greatestFiniteMagnitude
            var bottomY: CGFloat = 0
            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, _, lineGlyphRange, _ in
                let charIndex = layoutManager.characterIndexForGlyph(at: lineGlyphRange.location)
                let style = textStorage.attribute(.paragraphStyle, at: charIndex, effectiveRange: nil) as? NSParagraphStyle
                let visibleHeight = Self.lineTextHeight(lineRect: lineRect, style: style)
                topY = min(topY, lineRect.minY)
                bottomY = max(bottomY, lineRect.minY + visibleHeight)
            }
            guard bottomY > topY else { return }

            let barRect = NSRect(
                x: origin.x + 1,
                y: origin.y + topY + 2,
                width: 2.5,
                height: max(4, bottomY - topY - 4)
            )
            AstryxColor.borderEmphasizedNSColor.setFill()
            NSBezierPath(roundedRect: barRect, xRadius: 1.25, yRadius: 1.25).fill()
        }

        // Code blocks: subtle warm-tinted well behind the contiguous block.
        textStorage.enumerateAttribute(.whyTextCodeBlock, in: fullRange, options: []) { value, range, _ in
            guard (value as? Bool) == true else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }

            var topY = CGFloat.greatestFiniteMagnitude
            var bottomY: CGFloat = 0
            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, _, lineGlyphRange, _ in
                let charIndex = layoutManager.characterIndexForGlyph(at: lineGlyphRange.location)
                let style = textStorage.attribute(.paragraphStyle, at: charIndex, effectiveRange: nil) as? NSParagraphStyle
                let visibleHeight = Self.lineTextHeight(lineRect: lineRect, style: style)
                topY = min(topY, lineRect.minY)
                bottomY = max(bottomY, lineRect.minY + visibleHeight)
            }
            guard bottomY > topY else { return }

            let boxRect = NSRect(
                x: origin.x,
                y: origin.y + topY - 3,
                width: max(0, containerWidth),
                height: (bottomY - topY) + 6
            )
            AstryxColor.codeFillNSColor.setFill()
            NSBezierPath(roundedRect: boxRect, xRadius: Radius.inner + 2, yRadius: Radius.inner + 2).fill()
        }

        // Inline code spans: compact rounded highlight hugging the glyph metrics rather than the full line box.
        textStorage.enumerateAttribute(.whyTextInlineCode, in: fullRange, options: []) { value, range, _ in
            guard (value as? Bool) == true else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }
            // Monospaced: fallback metrics for inline code spans in model output.
            let font = (textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
                ?? NSFont.monospacedSystemFont(ofSize: max(11, lastRenderedFontSize * 0.88), weight: .regular)
            let baselineShift = (textStorage.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat) ?? 0

            AstryxColor.codeFillNSColor.setFill()
            layoutManager.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: textContainer
            ) { enclosingRect, _ in
                let glyphIndex = layoutManager.glyphIndex(
                    for: NSPoint(x: enclosingRect.minX + 1, y: enclosingRect.midY),
                    in: textContainer
                )
                let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
                let usedRect = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: nil)
                let clipped = enclosingRect.intersection(usedRect)
                guard !clipped.isEmpty else { return }

                let glyphLocation = layoutManager.location(forGlyphAt: glyphIndex)
                let baselineY = origin.y + lineRect.minY + glyphLocation.y - baselineShift
                let pillTop = baselineY - font.ascender - 1.5
                let pillHeight = (font.ascender - font.descender) + 3
                let pillRect = NSRect(
                    x: origin.x + clipped.minX - 2,
                    y: pillTop,
                    width: clipped.width + 4,
                    height: pillHeight
                )
                NSBezierPath(roundedRect: pillRect, xRadius: 3.5, yRadius: 3.5).fill()
            }
        }
    }

    /// Excludes trailing `paragraphSpacing` so block decorations end cleanly below the last text line.
    private static func lineTextHeight(lineRect: NSRect, style: NSParagraphStyle?) -> CGFloat {
        guard let style, style.minimumLineHeight > 0 else { return lineRect.height }
        return min(lineRect.height, max(style.minimumLineHeight, lineRect.height - style.paragraphSpacing))
    }

    func setMarkdown(_ markdown: String, fontSize: CGFloat) {
        guard markdown != lastRenderedMarkdown || fontSize != lastRenderedFontSize else { return }
        lastRenderedMarkdown = markdown
        lastRenderedFontSize = fontSize

        let rendered = markdown.isEmpty
            ? NSAttributedString(string: "")
            : MarkdownRenderer.renderNSAttributedString(markdown, fontSize: fontSize)

        textStorage?.setAttributedString(rendered)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func copy(_ sender: Any?) {
        guard let textStorage, textStorage.length > 0 else {
            super.copy(sender)
            return
        }

        let range = selectedRange()
        guard range.location != NSNotFound, range.length > 0 else {
            super.copy(sender)
            return
        }

        if selectedRanges.count == 1,
           range.location == 0,
           range.length == textStorage.length,
           !lastRenderedMarkdown.isEmpty {
            MarkdownRenderer.writeToPasteboard(lastRenderedMarkdown, fontSize: lastRenderedFontSize)
            return
        }

        let slice = textStorage.attributedSubstring(from: range)
        MarkdownRenderer.writeSelectionToPasteboard(slice)
    }
}

enum MarkdownRenderer {
    /// Size-adaptive line height for body prose: ~1.62× at 13pt, 1.60× at 15pt, tapering to
    /// 1.50× at 24pt. Using `minimumLineHeight` keeps mixed CJK/Latin lines on a uniform
    /// baseline grid without clipping descenders.
    static func bodyLineHeight(for fontSize: CGFloat) -> CGFloat {
        let t = min(max((fontSize - 13) / 11, 0), 1)
        let multiple = 1.62 - 0.12 * t
        return round(fontSize * multiple)
    }

    /// Half-leading baseline lift so extra `minimumLineHeight` space splits evenly above
    /// and below the glyphs (matching CSS `line-height` centering).
    private static func halfLeadingBaselineOffset(for fontSize: CGFloat, lineHeight: CGFloat) -> CGFloat {
        let cjkReferenceHeight = round(fontSize * 1.38)
        let extra = max(0, lineHeight - cjkReferenceHeight)
        return round((extra / 2) * 2) / 2
    }

    /// Paragraph style shared with `ManualInputTextView` so typing matches reading rhythm.
    static func inputParagraphStyle(fontSize: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = bodyLineHeight(for: fontSize)
        style.lineBreakMode = .byWordWrapping
        style.alignment = .natural
        return style
    }

    private enum ColorMode {
        case display
        /// Concrete colors so RTF/HTML paste looks correct in light-document apps.
        case pasteboard
    }

    static func render(_ markdown: String) -> AttributedString {
        AttributedString(renderNSAttributedString(markdown))
    }

    static func renderNSAttributedString(_ markdown: String, fontSize: CGFloat = 15) -> NSAttributedString {
        renderNSAttributedString(markdown, fontSize: fontSize, colorMode: .display)
    }

    /// Styled attributed string for clipboard export (RTF).
    static func pasteboardAttributedString(_ markdown: String, fontSize: CGFloat = 15) -> NSAttributedString {
        renderNSAttributedString(markdown, fontSize: fontSize, colorMode: .pasteboard)
    }

    /// Plain text for clipboard export: keeps `\n\n` paragraph breaks between blocks,
    /// single `\n` between tight list items, and `> ` prefixes for blockquotes so pasting
    /// into plain-text or Markdown apps preserves document structure.
    static func pasteboardPlainText(_ markdown: String) -> String {
        let normalizedText = CJKLatinSpacer.apply(
            toPlainText: MarkdownDisplayNormalizer.normalizeForDisplay(markdown)
        )
        guard !normalizedText.isEmpty else { return "" }

        guard let attributed = parseMarkdown(normalizedText) else {
            return normalizedText
        }
        return materializePlainText(attributed)
    }

    /// Clean semantic UTF-8 HTML for clipboard export so rich-text apps (Notes, Notion,
    /// Craft, Feishu, Word, Mail, etc.) preserve native blockquotes, lists, code, and links.
    static func pasteboardHTML(_ markdown: String) -> String {
        let normalizedText = CJKLatinSpacer.apply(
            toPlainText: MarkdownDisplayNormalizer.normalizeForDisplay(markdown)
        )
        guard !normalizedText.isEmpty else { return "" }

        guard let attributed = parseMarkdown(normalizedText) else {
            let escaped = escapeHTML(normalizedText).replacingOccurrences(of: "\n", with: "<br>")
            return "<meta charset=\"utf-8\"><p>\(escaped)</p>"
        }
        return materializeHTML(attributed)
    }

    /// Writes semantic HTML, RTF, and structured plain text onto `pasteboard`.
    static func writeToPasteboard(
        _ markdown: String,
        fontSize: CGFloat,
        pasteboard: NSPasteboard = .general
    ) {
        let attributed = pasteboardAttributedString(markdown, fontSize: fontSize)
        let range = NSRange(location: 0, length: attributed.length)
        let plainText = pasteboardPlainText(markdown)
        let html = pasteboardHTML(markdown)

        let item = NSPasteboardItem()
        item.setString(plainText.isEmpty ? attributed.string : plainText, forType: .string)

        if !html.isEmpty, let htmlData = html.data(using: .utf8) {
            item.setData(htmlData, forType: .html)
        }

        if let rtf = try? attributed.data(
            from: range,
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        ) {
            item.setData(rtf, forType: .rtf)
        }

        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    /// Writes a partial `NSTextView` selection onto `pasteboard`, preserving blockquotes
    /// in both plain text (`> `) and HTML (`<blockquote>`) alongside RTF.
    static func writeSelectionToPasteboard(
        _ selection: NSAttributedString,
        pasteboard: NSPasteboard = .general
    ) {
        let nsString = selection.string as NSString
        guard nsString.length > 0 else { return }

        var plainLines: [String] = []
        var htmlParts: [String] = []
        var inBlockquote = false

        var cursor = 0
        while cursor < nsString.length {
            let lineRange = nsString.lineRange(for: NSRange(location: cursor, length: 0))
            var contentEnd = NSMaxRange(lineRange)
            while contentEnd > lineRange.location {
                let ch = nsString.character(at: contentEnd - 1)
                if ch == 0x0A || ch == 0x0D {
                    contentEnd -= 1
                } else {
                    break
                }
            }
            let contentRange = NSRange(location: lineRange.location, length: contentEnd - lineRange.location)
            let isQuote = contentRange.length > 0
                && (selection.attribute(.whyTextBlockquote, at: contentRange.location, effectiveRange: nil) as? Bool) == true
            let lineText = nsString.substring(with: contentRange)

            plainLines.append(isQuote ? "> \(lineText)" : lineText)

            if isQuote && !inBlockquote {
                htmlParts.append(blockquoteOpenTag)
                inBlockquote = true
            } else if !isQuote && inBlockquote {
                htmlParts.append("</blockquote>")
                inBlockquote = false
            }

            let lineHTML = htmlForAttributedRange(selection, range: contentRange)
            htmlParts.append("<p>\(lineHTML)</p>")

            cursor = NSMaxRange(lineRange)
        }

        if inBlockquote {
            htmlParts.append("</blockquote>")
        }

        let plainText = plainLines.joined(separator: "\n")
        let html = "<meta charset=\"utf-8\">" + htmlParts.joined()

        let sanitized = NSMutableAttributedString(attributedString: selection)
        let fullRange = NSRange(location: 0, length: sanitized.length)
        var privateKeys: Set<NSAttributedString.Key> = []
        sanitized.enumerateAttributes(in: fullRange, options: []) { attrs, _, _ in
            for key in attrs.keys where key.rawValue.hasPrefix("WhyText") {
                privateKeys.insert(key)
            }
        }
        for key in privateKeys {
            sanitized.removeAttribute(key, range: fullRange)
        }
        sanitized.removeAttribute(.baselineOffset, range: fullRange)

        let item = NSPasteboardItem()
        item.setString(plainText, forType: .string)
        if let htmlData = html.data(using: .utf8) {
            item.setData(htmlData, forType: .html)
        }
        if let rtf = try? sanitized.data(
            from: fullRange,
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        ) {
            item.setData(rtf, forType: .rtf)
        }

        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    private static func renderNSAttributedString(
        _ markdown: String,
        fontSize: CGFloat,
        colorMode: ColorMode
    ) -> NSAttributedString {
        let normalizedText = CJKLatinSpacer.apply(
            toPlainText: MarkdownDisplayNormalizer.normalizeForDisplay(markdown)
        )
        guard !normalizedText.isEmpty else {
            return NSAttributedString(string: "")
        }

        guard let attributed = parseMarkdown(normalizedText) else {
            return styledPlainString(normalizedText, fontSize: fontSize, colorMode: colorMode)
        }
        return materialize(attributed, fontSize: fontSize, colorMode: colorMode)
    }

    private static func parseMarkdown(_ text: String) -> AttributedString? {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .full
        options.failurePolicy = .returnPartiallyParsedIfPossible
        return try? AttributedString(markdown: text, options: options)
    }

    private static func styledPlainString(
        _ text: String,
        fontSize: CGFloat,
        colorMode: ColorMode
    ) -> NSAttributedString {
        let mutable = NSMutableAttributedString(string: text)
        let fullRange = NSRange(location: 0, length: mutable.length)
        let lineHeight = bodyLineHeight(for: fontSize)
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.paragraphSpacing = round(fontSize * 0.65)
        style.lineBreakMode = .byWordWrapping
        style.alignment = .natural
        style.hyphenationFactor = 0.30

        mutable.addAttribute(.font, value: NSFont.systemFont(ofSize: fontSize), range: fullRange)
        mutable.addAttribute(.foregroundColor, value: bodyColor(colorMode), range: fullRange)
        mutable.addAttribute(.paragraphStyle, value: style, range: fullRange)
        if colorMode == .display {
            mutable.addAttribute(.baselineOffset, value: halfLeadingBaselineOffset(for: fontSize, lineHeight: lineHeight), range: fullRange)
        }
        return mutable
    }

    private struct TextRun {
        var text: String
        var inlineIntent: InlinePresentationIntent?
        var link: URL?
    }

    private struct MaterializedBlock {
        var context: BlockContext
        var runs: [TextRun]
        /// True for the second and later paragraphs inside a single multi-paragraph list item.
        var isListContinuation: Bool
    }

    /// Foundation markdown yields presentation intents without fonts or newlines.
    /// Group runs into blocks first so inter-block proximity spacing (tight below headings,
    /// generous above; tight sibling list items; zero trailing space on the last block)
    /// can be computed accurately without double-stacked margins.
    private static func materialize(
        _ attributed: AttributedString,
        fontSize: CGFloat,
        colorMode: ColorMode
    ) -> NSAttributedString {
        let blocks = collectBlocks(from: attributed)
        guard !blocks.isEmpty else { return NSAttributedString(string: "") }

        let result = NSMutableAttributedString()

        for index in blocks.indices {
            let block = blocks[index]
            let nextBlock = index + 1 < blocks.count ? blocks[index + 1] : nil
            let spacingAfter = nextBlock.map {
                interBlockSpacing(from: block, to: $0, fontSize: fontSize)
            } ?? 0

            let listPrefixText: String? = (block.context.listItemID != nil && !block.isListContinuation)
                ? listPrefix(for: block.context)
                : nil
            let markerFont = listMarkerFont(for: block.context, bodySize: fontSize)
            let listHangingIndent: CGFloat = {
                guard block.context.listItemID != nil else { return 0 }
                let sample = listPrefix(for: block.context)
                return ceil((sample as NSString).size(withAttributes: [.font: markerFont]).width)
            }()

            let paragraphStyle = paragraphStyle(
                for: block,
                fontSize: fontSize,
                spacingAfter: spacingAfter,
                listHangingIndent: listHangingIndent
            )
            let baselineOffset = baselineOffset(for: block.context, fontSize: fontSize, colorMode: colorMode)

            let blockStartLocation = result.length

            if let listPrefixText {
                var markerAttributes: [NSAttributedString.Key: Any] = [
                    .font: markerFont,
                    .foregroundColor: markerColor(colorMode),
                    .paragraphStyle: paragraphStyle,
                ]
                if baselineOffset != 0 {
                    markerAttributes[.baselineOffset] = baselineOffset
                }
                result.append(NSAttributedString(string: listPrefixText, attributes: markerAttributes))
            }

            for run in block.runs {
                let runFont = font(
                    bodySize: fontSize,
                    inlineIntent: run.inlineIntent,
                    headerLevel: block.context.headerLevel,
                    isCodeBlock: block.context.isCodeBlock
                )
                let isInlineCodeRun = !block.context.isCodeBlock && isCode(run.inlineIntent)
                let isCodeRun = block.context.isCodeBlock || isInlineCodeRun

                var attributes: [NSAttributedString.Key: Any] = [
                    .font: runFont,
                    .foregroundColor: foregroundColor(
                        for: block.context,
                        isCodeRun: isCodeRun,
                        isInlineCode: isInlineCodeRun,
                        mode: colorMode
                    ),
                    .paragraphStyle: paragraphStyle,
                ]
                if baselineOffset != 0 {
                    attributes[.baselineOffset] = baselineOffset
                }
                if let kern = headingKern(for: block.context.headerLevel, fontSize: runFont.pointSize) {
                    attributes[.kern] = kern
                }
                if isStrikethrough(run.inlineIntent) {
                    attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
                if colorMode == .display && isInlineCodeRun {
                    attributes[.whyTextInlineCode] = true
                }

                if let link = run.link, MarkdownLinkUtils.isAllowedExternalURL(link) {
                    // Foundation's GFM autolinker can swallow trailing CJK punctuation (e.g. `。`)
                    // into bare URLs and percent-encode it (`%E3%80%82`). When the run's visible
                    // text is itself a bare URL, re-split with our boundary-aware matcher so the
                    // punctuation stays plain text and the URL stays valid.
                    if (run.text.hasPrefix("http://") || run.text.hasPrefix("https://")),
                       !MarkdownLinkUtils.bareExternalURLMatches(in: run.text).isEmpty {
                        appendTextWithBareLinks(run.text, baseAttributes: attributes, colorMode: colorMode, to: result)
                    } else {
                        var linkedAttributes = attributes
                        linkedAttributes[.link] = link
                        linkedAttributes[.foregroundColor] = linkColor(colorMode)
                        linkedAttributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                        if colorMode == .display {
                            linkedAttributes[.toolTip] = link.absoluteString
                        }
                        result.append(NSAttributedString(string: run.text, attributes: linkedAttributes))
                    }
                } else if !isCodeRun {
                    appendTextWithBareLinks(run.text, baseAttributes: attributes, colorMode: colorMode, to: result)
                } else {
                    result.append(NSAttributedString(string: run.text, attributes: attributes))
                }
            }

            if colorMode == .display {
                let blockRange = NSRange(location: blockStartLocation, length: result.length - blockStartLocation)
                if blockRange.length > 0 {
                    if block.context.isBlockQuote {
                        result.addAttribute(.whyTextBlockquote, value: true, range: blockRange)
                    }
                    if block.context.isCodeBlock {
                        result.addAttribute(.whyTextCodeBlock, value: true, range: blockRange)
                    }
                }
            }

            if nextBlock != nil {
                // Single newline between blocks; `paragraphSpacing` owns the exact gap.
                var separatorAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: fontSize),
                    .foregroundColor: bodyColor(colorMode),
                    .paragraphStyle: paragraphStyle,
                ]
                // Keep contiguous blockquote/code-block decoration connected across sibling lines.
                if colorMode == .display, let nextBlock {
                    if block.context.isBlockQuote && nextBlock.context.isBlockQuote {
                        separatorAttributes[.whyTextBlockquote] = true
                    }
                    if block.context.isCodeBlock && nextBlock.context.isCodeBlock {
                        separatorAttributes[.whyTextCodeBlock] = true
                    }
                }
                result.append(NSAttributedString(string: "\n", attributes: separatorAttributes))
            }
        }

        return result
    }

    private static func collectBlocks(from attributed: AttributedString) -> [MaterializedBlock] {
        var blocks: [MaterializedBlock] = []
        var seenListItemIDs: Set<Int> = []

        for run in attributed.runs {
            let text = String(attributed[run.range].characters)
            guard !text.isEmpty else { continue }

            // Direct attribute-type subscripting avoids dynamic-member KeyPath Sendable warnings.
            let presentationIntent = run[AttributeScopes.FoundationAttributes.PresentationIntentAttribute.self]
            let inlineIntent = run[AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.self]
            let link = run[AttributeScopes.FoundationAttributes.LinkAttribute.self]
            let context = blockContext(from: presentationIntent)
            let textRun = TextRun(text: text, inlineIntent: inlineIntent, link: link)

            if let lastIndex = blocks.indices.last, blocks[lastIndex].context.id == context.id {
                blocks[lastIndex].runs.append(textRun)
            } else {
                let isContinuation: Bool
                if let listItemID = context.listItemID {
                    isContinuation = seenListItemIDs.contains(listItemID)
                    seenListItemIDs.insert(listItemID)
                } else {
                    isContinuation = false
                }
                blocks.append(MaterializedBlock(
                    context: context,
                    runs: [textRun],
                    isListContinuation: isContinuation
                ))
            }
        }

        return blocks
    }

    private static func appendTextWithBareLinks(
        _ text: String,
        baseAttributes: [NSAttributedString.Key: Any],
        colorMode: ColorMode,
        to result: NSMutableAttributedString
    ) {
        let matches = MarkdownLinkUtils.bareExternalURLMatches(in: text)
        guard !matches.isEmpty else {
            result.append(NSAttributedString(string: text, attributes: baseAttributes))
            return
        }

        var cursor = text.startIndex
        for match in matches {
            if cursor < match.range.lowerBound {
                let prefix = String(text[cursor..<match.range.lowerBound])
                result.append(NSAttributedString(string: prefix, attributes: baseAttributes))
            }
            var linkedAttributes = baseAttributes
            linkedAttributes[.link] = match.url
            linkedAttributes[.foregroundColor] = linkColor(colorMode)
            linkedAttributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            if colorMode == .display {
                linkedAttributes[.toolTip] = match.url.absoluteString
            }
            result.append(NSAttributedString(string: String(text[match.range]), attributes: linkedAttributes))
            cursor = match.range.upperBound
        }

        if cursor < text.endIndex {
            result.append(NSAttributedString(string: String(text[cursor...]), attributes: baseAttributes))
        }
    }

    private static func materializePlainText(_ attributed: AttributedString) -> String {
        let blocks = collectBlocks(from: attributed)
        guard !blocks.isEmpty else { return "" }

        var result = ""
        for index in blocks.indices {
            let block = blocks[index]
            if index > 0 {
                let previous = blocks[index - 1]
                let isAdjacentListItem = previous.context.listItemID != nil
                    && block.context.listItemID != nil
                    && previous.context.listItemID != block.context.listItemID
                let isAdjacentQuote = previous.context.isBlockQuote && block.context.isBlockQuote
                if isAdjacentListItem {
                    result.append("\n")
                } else if isAdjacentQuote {
                    let sharedDepth = min(previous.context.blockQuoteDepth, block.context.blockQuoteDepth)
                    result.append("\n" + String(repeating: ">", count: sharedDepth) + "\n")
                } else {
                    result.append("\n\n")
                }
            }

            let quotePrefix = block.context.isBlockQuote
                ? String(repeating: "> ", count: block.context.blockQuoteDepth)
                : ""
            if !quotePrefix.isEmpty {
                result.append(quotePrefix)
            }
            if block.context.listItemID != nil && !block.isListContinuation {
                result.append(listPrefix(for: block.context))
            }
            for run in block.runs {
                if quotePrefix.isEmpty {
                    result.append(run.text)
                } else {
                    result.append(run.text.replacingOccurrences(of: "\n", with: "\n" + quotePrefix))
                }
            }
        }

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let blockquoteOpenTag = "<blockquote style=\"margin:0.5em 0;padding-left:12px;border-left:3px solid #c7c3ba;color:#555;\">"

    private static func materializeHTML(_ attributed: AttributedString) -> String {
        let blocks = collectBlocks(from: attributed)
        guard !blocks.isEmpty else { return "" }

        var html = "<meta charset=\"utf-8\">"
        var openQuoteDepth = 0
        var openListTag: String?
        var openListItemID: Int?

        func closeList() {
            if openListItemID != nil {
                html.append("</li>")
                openListItemID = nil
            }
            if let listTag = openListTag {
                html.append("</\(listTag)>")
                openListTag = nil
            }
        }

        func adjustQuoteDepth(to targetDepth: Int) {
            if openQuoteDepth != targetDepth {
                closeList()
            }
            while openQuoteDepth > targetDepth {
                html.append("</blockquote>")
                openQuoteDepth -= 1
            }
            while openQuoteDepth < targetDepth {
                html.append(blockquoteOpenTag)
                openQuoteDepth += 1
            }
        }

        for block in blocks {
            adjustQuoteDepth(to: block.context.blockQuoteDepth)

            if let listItemID = block.context.listItemID {
                let desiredListTag = block.context.isOrderedList ? "ol" : "ul"
                if openListTag != desiredListTag {
                    closeList()
                    html.append("<\(desiredListTag)>")
                    openListTag = desiredListTag
                }
                if openListItemID != listItemID {
                    if openListItemID != nil {
                        html.append("</li>")
                    }
                    html.append("<li>")
                    openListItemID = listItemID
                } else {
                    html.append("<br>")
                }
                html.append(renderHTMLRuns(block.runs, isCodeBlock: block.context.isCodeBlock))
                continue
            }

            closeList()

            if let level = block.context.headerLevel {
                let tag = "h\(min(max(level, 1), 6))"
                html.append("<\(tag)>\(renderHTMLRuns(block.runs, isCodeBlock: false))</\(tag)>")
            } else if block.context.isCodeBlock {
                let rawCode = block.runs.map(\.text).joined()
                html.append("<pre><code>\(escapeHTML(rawCode))</code></pre>")
            } else {
                html.append("<p>\(renderHTMLRuns(block.runs, isCodeBlock: false))</p>")
            }
        }

        closeList()
        adjustQuoteDepth(to: 0)
        return html
    }

    private static func renderHTMLRuns(_ runs: [TextRun], isCodeBlock: Bool) -> String {
        var result = ""
        for run in runs {
            let isInlineCode = !isCodeBlock && isCode(run.inlineIntent)
            var piece: String
            if let link = run.link, MarkdownLinkUtils.isAllowedExternalURL(link) {
                if (run.text.hasPrefix("http://") || run.text.hasPrefix("https://")),
                   !MarkdownLinkUtils.bareExternalURLMatches(in: run.text).isEmpty {
                    piece = htmlWithBareLinks(run.text)
                } else {
                    let href = escapeHTML(link.absoluteString)
                    let label = escapeHTML(run.text).replacingOccurrences(of: "\n", with: "<br>")
                    piece = "<a href=\"\(href)\">\(label)</a>"
                }
            } else if isInlineCode {
                piece = "<code>\(escapeHTML(run.text))</code>"
            } else {
                piece = htmlWithBareLinks(run.text)
            }

            if !isInlineCode && !isCodeBlock {
                if isStrikethrough(run.inlineIntent) {
                    piece = "<del>\(piece)</del>"
                }
                if isEmphasis(run.inlineIntent) {
                    piece = "<em>\(piece)</em>"
                }
                if isStrong(run.inlineIntent) {
                    piece = "<strong>\(piece)</strong>"
                }
            }
            result.append(piece)
        }
        return result
    }

    private static func htmlWithBareLinks(_ text: String) -> String {
        let matches = MarkdownLinkUtils.bareExternalURLMatches(in: text)
        guard !matches.isEmpty else {
            return escapeHTML(text).replacingOccurrences(of: "\n", with: "<br>")
        }

        var result = ""
        var cursor = text.startIndex
        for match in matches {
            if cursor < match.range.lowerBound {
                let prefix = String(text[cursor..<match.range.lowerBound])
                result.append(escapeHTML(prefix).replacingOccurrences(of: "\n", with: "<br>"))
            }
            let href = escapeHTML(match.url.absoluteString)
            let label = escapeHTML(String(text[match.range]))
            result.append("<a href=\"\(href)\">\(label)</a>")
            cursor = match.range.upperBound
        }
        if cursor < text.endIndex {
            let suffix = String(text[cursor...])
            result.append(escapeHTML(suffix).replacingOccurrences(of: "\n", with: "<br>"))
        }
        return result
    }

    private static func htmlForAttributedRange(_ attributed: NSAttributedString, range: NSRange) -> String {
        guard range.length > 0 else { return "" }
        let nsString = attributed.string as NSString
        var result = ""
        attributed.enumerateAttributes(in: range, options: []) { attrs, subRange, _ in
            let text = nsString.substring(with: subRange)
            var piece = escapeHTML(text)
            if let linkValue = attrs[.link] {
                let url: URL? = (linkValue as? URL) ?? (linkValue as? String).flatMap(URL.init(string:))
                if let url, MarkdownLinkUtils.isAllowedExternalURL(url) {
                    piece = "<a href=\"\(escapeHTML(url.absoluteString))\">\(piece)</a>"
                }
            }
            if (attrs[.whyTextInlineCode] as? Bool) == true {
                piece = "<code>\(piece)</code>"
            } else {
                if let strike = attrs[.strikethroughStyle] as? Int, strike != 0 {
                    piece = "<del>\(piece)</del>"
                }
                if let font = attrs[.font] as? NSFont {
                    let traits = font.fontDescriptor.symbolicTraits
                    // Italic: preserve the model's Markdown *emphasis* when exporting a selection to HTML.
                    if traits.contains(.italic) {
                        piece = "<em>\(piece)</em>"
                    }
                    if traits.contains(.bold) {
                        piece = "<strong>\(piece)</strong>"
                    }
                }
            }
            result.append(piece)
        }
        return result
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Colors

    private static func bodyColor(_ mode: ColorMode) -> NSColor {
        switch mode {
        case .display: return AstryxColor.textPrimaryNSColor
        case .pasteboard: return NSColor.black
        }
    }

    private static func markerColor(_ mode: ColorMode) -> NSColor {
        switch mode {
        case .display: return AstryxColor.textSecondaryNSColor
        case .pasteboard: return NSColor(calibratedWhite: 0.4, alpha: 1)
        }
    }

    private static func codeColor(_ mode: ColorMode) -> NSColor {
        switch mode {
        case .display: return AstryxColor.textPrimaryNSColor
        case .pasteboard: return NSColor(calibratedWhite: 0.25, alpha: 1)
        }
    }

    private static func foregroundColor(
        for context: BlockContext,
        isCodeRun: Bool,
        isInlineCode: Bool,
        mode: ColorMode
    ) -> NSColor {
        if isCodeRun {
            return isInlineCode ? bodyColor(mode) : codeColor(mode)
        }
        if context.isBlockQuote {
            return markerColor(mode)
        }
        return bodyColor(mode)
    }

    private static func linkColor(_ mode: ColorMode) -> NSColor {
        switch mode {
        case .display: return AstryxColor.accentTextNSColor
        case .pasteboard: return NSColor(calibratedRed: 0.0, green: 0.4, blue: 0.85, alpha: 1)
        }
    }

    // MARK: - Proximity spacing & paragraph styles

    /// Proximity rhythm ("内紧外松"):
    /// - Headings sit 2.5–3× closer to the paragraph they introduce than to what came before.
    /// - Sibling list items stay compact; the end of a list opens back to full paragraph rhythm.
    /// - Code blocks and blockquotes breathe cleanly from surrounding prose.
    private static func interBlockSpacing(
        from current: MaterializedBlock,
        to next: MaterializedBlock,
        fontSize: CGFloat
    ) -> CGFloat {
        // Heading introducing the following block: stay tight below.
        if let level = current.context.headerLevel {
            if next.context.headerLevel != nil {
                return round(fontSize * 0.45)
            }
            switch level {
            case 1: return round(fontSize * 0.38)
            case 2: return round(fontSize * 0.34)
            case 3: return round(fontSize * 0.28)
            default: return round(fontSize * 0.24)
            }
        }

        // Next block is a heading: open up above so section boundaries read at a glance.
        if let nextLevel = next.context.headerLevel {
            switch nextLevel {
            case 1: return round(fontSize * 1.15)
            case 2: return round(fontSize * 1.00)
            case 3: return round(fontSize * 0.85)
            default: return round(fontSize * 0.75)
            }
        }

        // Tight sibling items within a list (and continuation paragraphs within an item).
        if current.context.listItemID != nil && next.context.listItemID != nil {
            if current.context.listItemID == next.context.listItemID {
                return round(fontSize * 0.35)
            }
            return round(fontSize * 0.30)
        }

        // Contiguous blockquote paragraphs stay grouped.
        if current.context.isBlockQuote && next.context.isBlockQuote {
            return round(fontSize * 0.45)
        }

        // Entering or leaving a code block leaves room for its subtle container.
        if current.context.isCodeBlock || next.context.isCodeBlock {
            return round(fontSize * 0.75)
        }

        // Exiting a list or blockquote separates the group cleanly from following prose.
        if current.context.listItemID != nil || current.context.isBlockQuote {
            return round(fontSize * 0.70)
        }

        // Standard prose paragraph gap (~10pt at 15pt).
        return round(fontSize * 0.65)
    }

    private static func paragraphStyle(
        for block: MaterializedBlock,
        fontSize: CGFloat,
        spacingAfter: CGFloat,
        listHangingIndent: CGFloat
    ) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = spacingAfter
        style.lineBreakMode = .byWordWrapping
        style.alignment = .natural

        if let level = block.context.headerLevel {
            let headingSize = headingFontSize(bodySize: fontSize, level: level)
            style.minimumLineHeight = round(headingSize * 1.32)
            style.hyphenationFactor = 0
            return style
        }

        if block.context.isCodeBlock {
            let codeSize = codeBlockFontSize(bodySize: fontSize)
            style.minimumLineHeight = round(codeSize * 1.48)
            style.firstLineHeadIndent = Spacing.x2_5
            style.headIndent = Spacing.x2_5
            style.tailIndent = -Spacing.x2_5
            style.hyphenationFactor = 0
            return style
        }

        style.minimumLineHeight = bodyLineHeight(for: fontSize)
        style.hyphenationFactor = 0.30

        var baseIndent: CGFloat = 0
        if block.context.isBlockQuote {
            baseIndent += Spacing.x3_5
            style.tailIndent = -Spacing.x1
        }

        if block.context.listItemID != nil {
            style.firstLineHeadIndent = baseIndent + (block.isListContinuation ? listHangingIndent : 0)
            style.headIndent = baseIndent + listHangingIndent
        } else if baseIndent > 0 {
            style.firstLineHeadIndent = baseIndent
            style.headIndent = baseIndent
        }

        return style
    }

    private static func baselineOffset(
        for context: BlockContext,
        fontSize: CGFloat,
        colorMode: ColorMode
    ) -> CGFloat {
        guard colorMode == .display else { return 0 }
        if context.headerLevel != nil || context.isCodeBlock {
            return 0
        }
        return halfLeadingBaselineOffset(for: fontSize, lineHeight: bodyLineHeight(for: fontSize))
    }

    private static func headingKern(for level: Int?, fontSize: CGFloat) -> CGFloat? {
        guard let level else { return nil }
        switch level {
        case 1: return -round(fontSize * 0.018 * 10) / 10
        case 2: return -round(fontSize * 0.012 * 10) / 10
        case 3: return -round(fontSize * 0.008 * 10) / 10
        default: return nil
        }
    }

    private struct BlockContext {
        var id: Int
        var headerLevel: Int?
        var listItemID: Int?
        var listOrdinal: Int?
        var isOrderedList: Bool
        var isCodeBlock: Bool
        var blockQuoteDepth: Int

        var isBlockQuote: Bool { blockQuoteDepth > 0 }
    }

    private static func blockContext(from intent: PresentationIntent?) -> BlockContext {
        guard let intent else {
            return BlockContext(
                id: 0,
                headerLevel: nil,
                listItemID: nil,
                listOrdinal: nil,
                isOrderedList: false,
                isCodeBlock: false,
                blockQuoteDepth: 0
            )
        }

        var headerLevel: Int?
        var listItemID: Int?
        var listOrdinal: Int?
        var isOrderedList = false
        var isCodeBlock = false
        var blockQuoteDepth = 0
        // `intent.components` is ordered innermost-first, so capture the innermost leaf
        // block identity once rather than letting outer containers (blockQuote/listItem)
        // overwrite it and merge sibling paragraphs.
        var leafBlockID: Int?

        for component in intent.components {
            switch component.kind {
            case .header(let level):
                headerLevel = level
                if leafBlockID == nil { leafBlockID = component.identity }
            case .codeBlock:
                isCodeBlock = true
                if leafBlockID == nil { leafBlockID = component.identity }
            case .paragraph, .thematicBreak:
                if leafBlockID == nil { leafBlockID = component.identity }
            case .listItem(let ordinal):
                if listItemID == nil {
                    listItemID = component.identity
                    listOrdinal = ordinal
                }
            case .orderedList:
                isOrderedList = true
            case .unorderedList:
                isOrderedList = false
            case .blockQuote:
                blockQuoteDepth += 1
            default:
                continue
            }
        }

        let blockID = leafBlockID ?? intent.components.first?.identity ?? 0

        return BlockContext(
            id: blockID,
            headerLevel: headerLevel,
            listItemID: listItemID,
            listOrdinal: listOrdinal,
            isOrderedList: isOrderedList,
            isCodeBlock: isCodeBlock,
            blockQuoteDepth: blockQuoteDepth
        )
    }

    private static func listPrefix(for block: BlockContext) -> String {
        if block.isOrderedList, let ordinal = block.listOrdinal {
            return "\(ordinal). "
        }
        return "• "
    }

    private static func listMarkerFont(for block: BlockContext, bodySize: CGFloat) -> NSFont {
        if block.isOrderedList {
            return NSFont.monospacedDigitSystemFont(ofSize: bodySize, weight: .regular)
        }
        return NSFont.systemFont(ofSize: bodySize, weight: .medium)
    }

    private static func headingFontSize(bodySize: CGFloat, level: Int) -> CGFloat {
        switch level {
        case 1: return round(bodySize * 1.26)
        case 2: return round(bodySize * 1.16)
        case 3: return round(bodySize * 1.07)
        default: return bodySize // H4+ distinguishes itself via weight and proximity spacing.
        }
    }

    private static func inlineCodeFontSize(bodySize: CGFloat) -> CGFloat {
        round(bodySize * 0.88 * 2) / 2
    }

    private static func codeBlockFontSize(bodySize: CGFloat) -> CGFloat {
        round(bodySize * 0.86 * 2) / 2
    }

    private static func font(
        bodySize: CGFloat,
        inlineIntent: InlinePresentationIntent?,
        headerLevel: Int?,
        isCodeBlock: Bool
    ) -> NSFont {
        // Monospaced: code spans and blocks in the model's output, calibrated smaller
        // than body prose so wider fixed-width glyphs match visually.
        if isCodeBlock {
            return NSFont.monospacedSystemFont(ofSize: codeBlockFontSize(bodySize: bodySize), weight: .regular)
        }
        if isCode(inlineIntent) {
            return NSFont.monospacedSystemFont(ofSize: inlineCodeFontSize(bodySize: bodySize), weight: .regular)
        }

        let size: CGFloat
        var weight: NSFont.Weight = .regular
        if let headerLevel {
            size = headingFontSize(bodySize: bodySize, level: headerLevel)
            weight = .semibold
        } else {
            size = bodySize
        }

        if isStrong(inlineIntent) {
            weight = weight == .regular ? .semibold : .bold
        }

        let base = NSFont.systemFont(ofSize: size, weight: weight)
        // Italic: the model's own Markdown *emphasis*; interface text never uses it.
        if isEmphasis(inlineIntent) {
            let italic = base.fontDescriptor.withSymbolicTraits(.italic)
            return NSFont(descriptor: italic, size: size) ?? base
        }
        return base
    }

    private static func isStrong(_ intent: InlinePresentationIntent?) -> Bool {
        guard let intent else { return false }
        return intent.contains(.stronglyEmphasized)
    }

    private static func isEmphasis(_ intent: InlinePresentationIntent?) -> Bool {
        guard let intent else { return false }
        return intent.contains(.emphasized)
    }

    private static func isCode(_ intent: InlinePresentationIntent?) -> Bool {
        guard let intent else { return false }
        return intent.contains(.code)
    }

    private static func isStrikethrough(_ intent: InlinePresentationIntent?) -> Bool {
        guard let intent else { return false }
        return intent.contains(.strikethrough)
    }
}
