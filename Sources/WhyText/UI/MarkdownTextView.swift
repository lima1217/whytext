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

    /// Plain text for clipboard export: keeps `\n\n` paragraph breaks between blocks
    /// (and single `\n` between tight list items) so pasting into plain-text apps never
    /// merges paragraphs.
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
        var result = ""
        var previousBlock: BlockContext?
        var previousListItemID: Int?
        var didEmitListPrefixForItem = false

        for run in attributed.runs {
            let text = String(attributed[run.range].characters)
            guard !text.isEmpty else { continue }

            let presentationIntent = run[AttributeScopes.FoundationAttributes.PresentationIntentAttribute.self]
            let block = blockContext(from: presentationIntent)

            if let previousBlock, previousBlock.id != block.id {
                let isAdjacentListItem = previousBlock.listItemID != nil
                    && block.listItemID != nil
                    && previousBlock.listItemID != block.listItemID
                result.append(isAdjacentListItem ? "\n" : "\n\n")
            }

            if let listItemID = block.listItemID {
                if previousListItemID != listItemID {
                    previousListItemID = listItemID
                    didEmitListPrefixForItem = false
                }
                if !didEmitListPrefixForItem {
                    result.append(listPrefix(for: block))
                    didEmitListPrefixForItem = true
                }
            } else {
                previousListItemID = nil
                didEmitListPrefixForItem = false
            }

            result.append(text)
            previousBlock = block
        }

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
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
        var isBlockQuote: Bool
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
                isBlockQuote: false
            )
        }

        var headerLevel: Int?
        var listItemID: Int?
        var listOrdinal: Int?
        var isOrderedList = false
        var isCodeBlock = false
        var isBlockQuote = false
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
                isBlockQuote = true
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
            isBlockQuote: isBlockQuote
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
