import AppKit
import Foundation
import SwiftUI
import WhyTextCore

struct MarkdownTextView: NSViewRepresentable {
    var markdown: String
    var fontSize: CGFloat = 16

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

    func setMarkdown(_ markdown: String, fontSize: CGFloat) {
        guard markdown != lastRenderedMarkdown || fontSize != lastRenderedFontSize else { return }
        lastRenderedMarkdown = markdown
        lastRenderedFontSize = fontSize

        let rendered = markdown.isEmpty
            ? NSAttributedString(string: "")
            : MarkdownRenderer.renderNSAttributedString(markdown, fontSize: fontSize)

        textStorage?.setAttributedString(rendered)
        invalidateIntrinsicContentSize()
    }
}

enum MarkdownRenderer {
    /// Body reading rhythm for translation / explanation copy (unitless ~1.5–1.6).
    private static let bodyLineHeightMultiple: CGFloat = 1.55
    /// Space after a paragraph. Blocks are joined with a single `\n`, so this
    /// alone owns inter-paragraph rhythm (do not also insert blank lines).
    private static func bodyParagraphSpacing(for fontSize: CGFloat) -> CGFloat {
        max(Spacing.x2, fontSize * 0.55)
    }

    private enum ColorMode {
        case display
        /// Concrete colors so RTF/HTML paste looks correct in light-document apps.
        case pasteboard
    }

    static func render(_ markdown: String) -> AttributedString {
        AttributedString(renderNSAttributedString(markdown))
    }

    static func renderNSAttributedString(_ markdown: String, fontSize: CGFloat = 16) -> NSAttributedString {
        renderNSAttributedString(markdown, fontSize: fontSize, colorMode: .display)
    }

    /// Styled attributed string for clipboard export (RTF).
    static func pasteboardAttributedString(_ markdown: String, fontSize: CGFloat = 16) -> NSAttributedString {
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
        mutable.addAttribute(.font, value: NSFont.systemFont(ofSize: fontSize), range: fullRange)
        mutable.addAttribute(.foregroundColor, value: bodyColor(colorMode), range: fullRange)
        mutable.addAttribute(.paragraphStyle, value: bodyParagraphStyle(fontSize: fontSize), range: fullRange)
        return mutable
    }

    /// Foundation markdown yields presentation intents without fonts or newlines.
    /// Materialize them into an NSTextView-friendly attributed string.
    private static func materialize(
        _ attributed: AttributedString,
        fontSize: CGFloat,
        colorMode: ColorMode
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let paragraphStyle = bodyParagraphStyle(fontSize: fontSize)
        var previousBlock: BlockContext?
        var previousListItemID: Int?
        var didEmitListPrefixForItem = false

        for run in attributed.runs {
            let text = String(attributed[run.range].characters)
            guard !text.isEmpty else { continue }

            // Direct attribute-type subscripting avoids dynamic-member KeyPath Sendable warnings.
            let presentationIntent = run[AttributeScopes.FoundationAttributes.PresentationIntentAttribute.self]
            let inlineIntent = run[AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.self]
            let link = run[AttributeScopes.FoundationAttributes.LinkAttribute.self]

            let block = blockContext(from: presentationIntent)
            if let previousBlock, previousBlock.id != block.id {
                let separator = blockSeparator(from: previousBlock, to: block)
                if !separator.isEmpty {
                    result.append(NSAttributedString(
                        string: separator,
                        attributes: [
                            .font: NSFont.systemFont(ofSize: fontSize),
                            .foregroundColor: bodyColor(colorMode),
                            .paragraphStyle: paragraphStyle,
                        ]
                    ))
                }
            }

            if let listItemID = block.listItemID {
                if previousListItemID != listItemID {
                    previousListItemID = listItemID
                    didEmitListPrefixForItem = false
                }
                if !didEmitListPrefixForItem {
                    let prefix = listPrefix(for: block)
                    result.append(NSAttributedString(
                        string: prefix,
                        attributes: [
                            .font: NSFont.systemFont(ofSize: fontSize),
                            .foregroundColor: bodyColor(colorMode),
                            .paragraphStyle: paragraphStyle,
                        ]
                    ))
                    didEmitListPrefixForItem = true
                }
            } else {
                previousListItemID = nil
                didEmitListPrefixForItem = false
            }

            let font = font(
                bodySize: fontSize,
                inlineIntent: inlineIntent,
                headerLevel: block.headerLevel,
                isCodeBlock: block.isCodeBlock
            )
            let isCodeRun = block.isCodeBlock || isCode(inlineIntent)
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: isCodeRun ? codeColor(colorMode) : bodyColor(colorMode),
                .paragraphStyle: paragraphStyle,
            ]
            if isStrikethrough(inlineIntent) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }

            if let link, MarkdownLinkUtils.isAllowedExternalURL(link) {
                // Foundation's GFM autolinker can swallow trailing CJK punctuation (e.g. `。`)
                // into bare URLs and percent-encode it (`%E3%80%82`). When the run's visible
                // text is itself a bare URL, re-split with our boundary-aware matcher so the
                // punctuation stays plain text and the URL stays valid.
                if (text.hasPrefix("http://") || text.hasPrefix("https://")),
                   !MarkdownLinkUtils.bareExternalURLMatches(in: text).isEmpty {
                    appendTextWithBareLinks(text, baseAttributes: attributes, colorMode: colorMode, to: result)
                } else {
                    var linkedAttributes = attributes
                    linkedAttributes[.link] = link
                    linkedAttributes[.foregroundColor] = linkColor(colorMode)
                    linkedAttributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    if colorMode == .display {
                        linkedAttributes[.toolTip] = link.absoluteString
                    }
                    result.append(NSAttributedString(string: text, attributes: linkedAttributes))
                }
            } else if !isCodeRun {
                appendTextWithBareLinks(text, baseAttributes: attributes, colorMode: colorMode, to: result)
            } else {
                result.append(NSAttributedString(string: text, attributes: attributes))
            }

            previousBlock = block
        }

        return result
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

    private static func bodyColor(_ mode: ColorMode) -> NSColor {
        switch mode {
        case .display: return NSColor.labelColor
        case .pasteboard: return NSColor.black
        }
    }

    private static func codeColor(_ mode: ColorMode) -> NSColor {
        switch mode {
        case .display: return NSColor.secondaryLabelColor
        case .pasteboard: return NSColor(calibratedWhite: 0.35, alpha: 1)
        }
    }

    private static func linkColor(_ mode: ColorMode) -> NSColor {
        switch mode {
        case .display: return AstryxColor.accentTextNSColor
        case .pasteboard: return NSColor(calibratedRed: 0.0, green: 0.4, blue: 0.85, alpha: 1)
        }
    }

    private static func bodyParagraphStyle(fontSize: CGFloat) -> NSMutableParagraphStyle {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = bodyLineHeightMultiple
        paragraphStyle.paragraphSpacing = bodyParagraphSpacing(for: fontSize)
        paragraphStyle.lineBreakMode = .byWordWrapping
        paragraphStyle.alignment = .natural
        paragraphStyle.hyphenationFactor = 0.35
        return paragraphStyle
    }

    private struct BlockContext {
        var id: Int
        var headerLevel: Int?
        var listItemID: Int?
        var listOrdinal: Int?
        var isOrderedList: Bool
        var isCodeBlock: Bool
    }

    private static func blockContext(from intent: PresentationIntent?) -> BlockContext {
        guard let intent else {
            return BlockContext(
                id: 0,
                headerLevel: nil,
                listItemID: nil,
                listOrdinal: nil,
                isOrderedList: false,
                isCodeBlock: false
            )
        }

        var headerLevel: Int?
        var listItemID: Int?
        var listOrdinal: Int?
        var isOrderedList = false
        var isCodeBlock = false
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
                continue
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
            isCodeBlock: isCodeBlock
        )
    }

    private static func blockSeparator(from _: BlockContext, to _: BlockContext) -> String {
        // Single newline between blocks; `paragraphSpacing` provides the gap.
        // A blank `\n\n` line would become its own paragraph and double the space.
        "\n"
    }

    private static func listPrefix(for block: BlockContext) -> String {
        if block.isOrderedList, let ordinal = block.listOrdinal {
            return "\(ordinal). "
        }
        return "• "
    }

    private static func font(
        bodySize: CGFloat,
        inlineIntent: InlinePresentationIntent?,
        headerLevel: Int?,
        isCodeBlock: Bool
    ) -> NSFont {
        // Monospaced: code spans and blocks in the model's output.
        if isCodeBlock || isCode(inlineIntent) {
            let size = bodySize * 0.94
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }

        let size: CGFloat
        var weight: NSFont.Weight = .regular
        if let headerLevel {
            switch headerLevel {
            case 1:
                size = bodySize * 1.35
                weight = .bold
            case 2:
                size = bodySize * 1.22
                weight = .bold
            case 3:
                size = bodySize * 1.12
                weight = .semibold
            default:
                size = bodySize * 1.06
                weight = .semibold
            }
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
