import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import WhyTextCore

final class ClipboardSelectionFallbackService {
    private struct PasteboardSnapshot {
        var typeData: [NSPasteboard.PasteboardType: Data]
        /// Multiple copied files (e.g. a Finder selection) live in separate items;
        /// the flattened `typeData` only keeps the first one.
        var fileURLs: [URL]
    }

    /// nspasteboard.org convention: clipboard managers skip transient writes,
    /// so restoring the user's clipboard does not add a duplicate history entry.
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// Serializes clipboard snapshot/copy/restore so concurrent callers never
    /// snapshot another caller's temporary copy as the user's original clipboard.
    @MainActor private var activeCopyTask: Task<String?, Never>?

    @MainActor
    func readSelectedTextViaCopy(
        timeout: TimeInterval = 0.35,
        baseURL: URL? = nil,
        allowKeyEventFallback: Bool = true
    ) async -> String? {
        while let existing = activeCopyTask {
            _ = await existing.value
            guard !Task.isCancelled else { return nil }
        }

        let task = Task { @MainActor [weak self] () -> String? in
            guard let self else { return nil }
            return await self.performReadSelectedTextViaCopy(
                timeout: timeout,
                baseURL: baseURL,
                allowKeyEventFallback: allowKeyEventFallback
            )
        }
        activeCopyTask = task
        defer {
            if activeCopyTask == task {
                activeCopyTask = nil
            }
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Reads the richest text representation on `pasteboard` as Markdown, preferring
    /// HTML (preserving `<p>` paragraphs and `<a href>` links), then RTF, then plain text.
    static func readRichMarkdown(from pasteboard: NSPasteboard, baseURL: URL? = nil) -> String? {
        let plainText = pasteboard.string(forType: .string)
            .map { AccessibilitySelectionHelpers.sanitizeSelectedText($0) }
            .flatMap { $0.isEmpty ? nil : $0 }

        if let htmlData = pasteboard.data(forType: .html),
           let html = decodeHTML(htmlData) {
            let markdown = HTMLToMarkdownConverter.convert(html, baseURL: baseURL)
            if !markdown.isEmpty {
                if MarkdownLinkUtils.containsMarkdownLinks(markdown) {
                    return markdown
                }
                if let plainText,
                   RichSelectionMatcher.shouldPreferRichCandidate(rich: plainText, over: markdown) {
                    return plainText
                }
                return markdown
            }
        }

        if let rtfData = pasteboard.data(forType: .rtf),
           let attributed = NSAttributedString(rtf: rtfData, documentAttributes: nil) {
            let markdown = AttributedStringMarkdownConverter.convert(attributed, baseURL: baseURL)
            if !markdown.isEmpty {
                if MarkdownLinkUtils.containsMarkdownLinks(markdown) {
                    return markdown
                }
                if let plainText,
                   RichSelectionMatcher.shouldPreferRichCandidate(rich: plainText, over: markdown) {
                    return plainText
                }
                return markdown
            }
        }

        return plainText
    }

    private static func decodeHTML(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        return String(data: data, encoding: .isoLatin1)
    }

    @MainActor
    private func performReadSelectedTextViaCopy(
        timeout: TimeInterval,
        baseURL: URL?,
        allowKeyEventFallback: Bool
    ) async -> String? {
        guard !Task.isCancelled else { return nil }

        let pasteboard = NSPasteboard.general
        let snapshot = capturePasteboardSnapshot(from: pasteboard)
        let initialChangeCount = pasteboard.changeCount

        // Prefer AX "Edit → Copy" — it does not synthesize ⌘C, so apps usually
        // stay quiet (no system alert beep). Fall back to a key event only if allowed.
        let viaMenu = performCopyViaMenuBar()
        let triggered = viaMenu || (allowKeyEventFallback && postCommandC())
        BubbleDebugLog.log("clipboard copy viaMenu=\(viaMenu) triggered=\(triggered) allowKeyFallback=\(allowKeyEventFallback)")
        guard triggered else { return nil }

        defer {
            // Untouched clipboard: rewriting it would only spam clipboard managers.
            if pasteboard.changeCount != initialChangeCount {
                restorePasteboardSnapshot(snapshot, to: pasteboard)
            }
        }

        let deadline = Date().addingTimeInterval(timeout)
        var didChange = false
        while Date() < deadline {
            if pasteboard.changeCount != initialChangeCount {
                didChange = true
                break
            }
            if Task.isCancelled {
                return nil
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }

        guard !Task.isCancelled, didChange else { return nil }

        return Self.readRichMarkdown(from: pasteboard, baseURL: baseURL)
    }

    /// Presses the frontmost app's Copy menu item through Accessibility.
    private func performCopyViaMenuBar() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)

        guard let menuBar = copyElement(kAXMenuBarAttribute as CFString, from: appElement),
              let menus = copyChildren(from: menuBar) else {
            return false
        }

        let editTitles: Set<String> = ["Edit", "编辑", "編輯", "編集", "편집"]
        let copyTitles: Set<String> = ["Copy", "拷贝", "复制", "拷貝", "コピー", "복사"]

        for menu in menus {
            let menuTitle = copyString(kAXTitleAttribute as CFString, from: menu) ?? ""
            let matchesEdit = editTitles.contains(menuTitle)

            // Some apps expose Copy on the first level; most nest it under Edit.
            if let copyItem = findMenuItem(titled: copyTitles, in: menu, depth: 0, maxDepth: matchesEdit ? 3 : 2) {
                let error = AXUIElementPerformAction(copyItem, kAXPressAction as CFString)
                return error == .success
            }
        }

        return false
    }

    private func findMenuItem(
        titled titles: Set<String>,
        in root: AXUIElement,
        depth: Int,
        maxDepth: Int
    ) -> AXUIElement? {
        if depth > maxDepth { return nil }

        let matchesTitle = copyString(kAXTitleAttribute as CFString, from: root).map { titles.contains($0) } ?? false
        let matchesCommandC = isCommandCMenuItem(root)
        if matchesTitle || matchesCommandC {
            // Prefer enabled items; still try press if enabled flag is unavailable.
            if copyBool(kAXEnabledAttribute as CFString, from: root) != false {
                return root
            }
        }

        guard let children = copyChildren(from: root) else { return nil }
        for child in children {
            if let match = findMenuItem(titled: titles, in: child, depth: depth + 1, maxDepth: maxDepth) {
                return match
            }
        }
        return nil
    }

    private func isCommandCMenuItem(_ element: AXUIElement) -> Bool {
        guard let cmdChar = copyString("AXMenuItemCmdChar" as CFString, from: element),
              cmdChar.caseInsensitiveCompare("C") == .orderedSame else {
            return false
        }
        // 0 means Command only (no Shift / Option / Control / NoCommand bit).
        let modifiers = copyInt("AXMenuItemCmdModifiers" as CFString, from: element) ?? 0
        return modifiers == 0
    }

    private func copyInt(_ attribute: CFString, from element: AXUIElement) -> Int? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard error == .success else { return nil }
        return (value as? NSNumber)?.intValue
    }

    private func postCommandC() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false) else {
            return false
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            keyDown.postToPid(pid)
            keyUp.postToPid(pid)
        } else {
            keyDown.post(tap: .cghidEventTap)
            keyUp.post(tap: .cghidEventTap)
        }
        return true
    }

    private func copyElement(_ attribute: CFString, from element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard error == .success, let value else { return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private func copyChildren(from element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
        guard error == .success, let value else { return nil }
        guard CFGetTypeID(value) == CFArrayGetTypeID() else { return nil }

        let array = unsafeBitCast(value, to: CFArray.self)
        let count = CFArrayGetCount(array)
        var result: [AXUIElement] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(array, index) else { continue }
            let candidate = unsafeBitCast(raw, to: CFTypeRef.self)
            guard CFGetTypeID(candidate) == AXUIElementGetTypeID() else { continue }
            result.append(unsafeBitCast(candidate, to: AXUIElement.self))
        }
        return result
    }

    private func copyString(_ attribute: CFString, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard error == .success else { return nil }
        return value as? String
    }

    private func copyBool(_ attribute: CFString, from element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard error == .success else { return nil }
        return value as? Bool
    }

    private func capturePasteboardSnapshot(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
        // Avoid `pasteboardItems`: on newer macOS versions it can raise ObjC exceptions
        // when the pasteboard mutates while being enumerated.
        var typeData: [NSPasteboard.PasteboardType: Data] = [:]

        for type in pasteboard.types ?? [] {
            if let data = pasteboard.data(forType: type) {
                typeData[type] = data
            }
        }

        // Read before triggering Copy, while nothing else is mutating the pasteboard.
        let fileURLs = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []

        return PasteboardSnapshot(typeData: typeData, fileURLs: fileURLs)
    }

    private func restorePasteboardSnapshot(_ snapshot: PasteboardSnapshot, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()

        guard !snapshot.typeData.isEmpty else {
            return
        }

        if snapshot.fileURLs.count > 1 {
            let items = snapshot.fileURLs.map { url -> NSPasteboardItem in
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                item.setData(Data(), forType: Self.transientType)
                return item
            }
            pasteboard.writeObjects(items)
            return
        }

        let item = NSPasteboardItem()
        for (type, data) in snapshot.typeData {
            item.setData(data, forType: type)
        }
        item.setData(Data(), forType: Self.transientType)

        pasteboard.writeObjects([item])
    }
}
