import Foundation
import WhyTextCore

final class SelectionReader {
    private let accessibility: AccessibilitySelectionService
    private let clipboardFallback: ClipboardSelectionFallbackService

    init(
        accessibility: AccessibilitySelectionService = AccessibilitySelectionService(),
        clipboardFallback: ClipboardSelectionFallbackService = ClipboardSelectionFallbackService()
    ) {
        self.accessibility = accessibility
        self.clipboardFallback = clipboardFallback
    }

    struct Result: Equatable {
        var text: String
        var anchorRect: CGRect?
        /// Where the selection was read; nil when nothing was read.
        var source: LookupSource?
        /// Whether the selection came from web / rich content where AX plain text may
        /// omit paragraph breaks or external links.
        var isRichTextCandidate: Bool = false
        /// True when `text` was already extracted from rich clipboard HTML/RTF.
        var didReadFromClipboard: Bool = false
    }

    @MainActor
    func readSelectedText(
        allowClipboardFallback: Bool = true,
        preferRichFormatting: Bool = false
    ) async throws -> Result {
        if accessibility.status() == .trusted {
            if let selection = try? accessibility.getSelectedTextResult(), !selection.text.isEmpty {
                var source = accessibility.captureSource()
                source.sentence = selection.sentence
                let initial = Result(
                    text: selection.text,
                    anchorRect: selection.anchorRect,
                    source: source,
                    isRichTextCandidate: selection.isRichTextCandidate || isHTTPDocument(source),
                    didReadFromClipboard: false
                )
                if preferRichFormatting {
                    return await enrichSelectionIfNeeded(initial)
                }
                return initial
            }

            if allowClipboardFallback {
                let source = accessibility.captureSource()
                let baseURL = source.documentURL.flatMap(URL.init(string:))
                if let fallbackText = await clipboardFallback.readSelectedTextViaCopy(baseURL: baseURL),
                   !fallbackText.isEmpty {
                    return Result(
                        text: fallbackText,
                        anchorRect: nil,
                        source: source,
                        isRichTextCandidate: true,
                        didReadFromClipboard: true
                    )
                }
            }

            throw SelectionError.noSelection
        }

        throw SelectionError.notTrusted
    }

    /// When a user explicitly commits a translation/explanation on web or rich content
    /// whose Accessibility text lacks paragraph breaks or Markdown links, silently read
    /// `Edit → Copy` HTML/RTF to recover structure and external links, then restore the
    /// clipboard. Never synthesizes `⌘C` so non-copyable controls stay silent.
    @MainActor
    func enrichSelectionIfNeeded(_ selection: Result) async -> Result {
        guard !selection.didReadFromClipboard,
              shouldUpgradeWithClipboard(selection) else {
            return selection
        }

        let baseURL = selection.source?.documentURL.flatMap(URL.init(string:))
        guard let richText = await clipboardFallback.readSelectedTextViaCopy(
            timeout: 0.22,
            baseURL: baseURL,
            allowKeyEventFallback: false
        ), !richText.isEmpty else {
            return selection
        }

        let reconciled = RichSelectionMatcher.reconcileWithPlainText(
            markdown: richText,
            plainText: selection.text
        )

        guard RichSelectionMatcher.shouldPreferRichCandidate(rich: reconciled, over: selection.text) else {
            return selection
        }

        var upgraded = selection
        upgraded.text = reconciled
        upgraded.didReadFromClipboard = true
        return upgraded
    }

    func shouldUpgradeWithClipboard(_ selection: Result) -> Bool {
        guard selection.isRichTextCandidate || isHTTPDocument(selection.source) else {
            return false
        }

        let text = AccessibilitySelectionHelpers.sanitizeSelectedText(selection.text)
        guard !text.isEmpty else { return false }

        // If AX already preserved Markdown links, blank-line paragraphs, and no raw bullets,
        // nothing to recover from the clipboard.
        let hasLinks = MarkdownLinkUtils.containsMarkdownLinks(text)
        let hasParagraphBreaks = text.contains("\n\n")
        if hasLinks && hasParagraphBreaks && !text.contains("•") {
            return false
        }

        // Skip single-word lookups so vocabulary checks stay instant and never touch the clipboard.
        let isSingleShortToken = text.count < 12 && !text.contains(" ") && !text.contains("\n")
        return !isSingleShortToken
    }

    private func isHTTPDocument(_ source: LookupSource?) -> Bool {
        guard let urlString = source?.documentURL?.lowercased() else { return false }
        return urlString.hasPrefix("http://") || urlString.hasPrefix("https://")
    }
}
