import AppKit
import Foundation
import WhyTextCore

@MainActor
final class SelectionAutoPopupCoordinator {
    private struct Monitors {
        var mouseDown: Any?
        var mouseDragged: Any?
        var mouseUp: Any?

        func removeAll() {
            if let mouseDown { NSEvent.removeMonitor(mouseDown) }
            if let mouseDragged { NSEvent.removeMonitor(mouseDragged) }
            if let mouseUp { NSEvent.removeMonitor(mouseUp) }
        }
    }

    private struct LastShown {
        var text: String
        var shownAt: Date
    }

    private enum MonitorState {
        case disabled
        case enabled(task: Task<Void, Never>?)

        var isEnabled: Bool {
            if case .enabled = self { return true }
            return false
        }

        var task: Task<Void, Never>? {
            if case .enabled(let task) = self { return task }
            return nil
        }
    }

    private enum SuppressionState {
        case active
        case suppressed(until: Date)

        func isSuppressed(at date: Date) -> Bool {
            if case .suppressed(let until) = self {
                return date < until
            }
            return false
        }
    }

    private let selectionReader: SelectionReader
    private let selectionBubbleController: SelectionBubbleController

    /// Kept outside `MonitorState` so `deinit` can detach global monitors nonisolatedly.
    private nonisolated(unsafe) var activeMonitors: Monitors?
    /// Off-main global monitors must not touch MainActor state; this box is the seam.
    private let gestureTracker = GestureTracker()
    private var monitorState: MonitorState = .disabled
    private var suppressionState: SuppressionState = .active
    private var lastShown: LastShown?
    private var pendingSelection = SelectionReader.Result(text: "", anchorRect: nil)

    private static let autoPopupDragThreshold: CGFloat = 4
    private static let autoPopupAnchorTolerance: CGFloat = 80

    /// Returns whether the translation panel is currently visible.
    var isPanelVisible: () -> Bool = { false }
    /// Called right when the bubble appears; lets the app prewarm the provider connection.
    var onBubbleShown: (() -> Void)?

    init(
        selectionReader: SelectionReader,
        selectionBubbleController: SelectionBubbleController
    ) {
        self.selectionReader = selectionReader
        self.selectionBubbleController = selectionBubbleController
    }

    deinit {
        activeMonitors?.removeAll()
        monitorState.task?.cancel()
    }

    var pendingResult: SelectionReader.Result {
        pendingSelection
    }

    var pendingText: String {
        pendingSelection.text
    }

    /// Where the pending selection is, in Accessibility coordinates.
    var pendingAnchorRect: CGRect? {
        pendingSelection.anchorRect
    }

    /// Captured with `pendingText`, before the bubble click moves focus around.
    var pendingSource: LookupSource? {
        pendingSelection.source
    }

    func setEnabled(_ enabled: Bool) {
        activeMonitors?.removeAll()
        activeMonitors = nil
        monitorState.task?.cancel()
        gestureTracker.clear()

        BubbleDebugLog.log("setEnabled(\(enabled))")

        guard enabled else {
            monitorState = .disabled
            clearPendingSelection()
            selectionBubbleController.hide()
            return
        }

        monitorState = .enabled(task: nil)

        // Record gesture state synchronously in the monitor callbacks (may be
        // off-main). Only hop to MainActor once we have a complete mouseUp.
        let mouseDown = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [gestureTracker] _ in
            let location = NSEvent.mouseLocation
            gestureTracker.mouseDown(at: location)
            BubbleDebugLog.log("mouseDown at \(location) main=\(Thread.isMainThread)")
        }

        let mouseDragged = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [gestureTracker] _ in
            gestureTracker.mouseDragged()
        }

        let mouseUp = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self, gestureTracker] event in
            let clickCount = event.clickCount
            let upLocation = NSEvent.mouseLocation
            guard let gesture = gestureTracker.consumeMouseUp(
                at: upLocation,
                dragThreshold: Self.autoPopupDragThreshold
            ) else {
                BubbleDebugLog.log("mouseUp clicks=\(clickCount) gate: no mouseDownLocation")
                return
            }

            BubbleDebugLog.log(
                "mouseUp clicks=\(clickCount) distance=\(String(format: "%.1f", gesture.distance)) draggedEvent=\(gesture.sawDragEvent) drag=\(gesture.didDragSelect) multi=\(clickCount >= 2)"
            )

            DispatchQueue.main.async {
                guard let self, self.monitorState.isEnabled else { return }
                self.monitorState.task?.cancel()
                let task = Task { @MainActor in
                    await self.autoPopupOnSelectionIfNeeded(
                        mouseUpClickCount: clickCount,
                        mouseUpLocation: upLocation,
                        didDragSelect: gesture.didDragSelect
                    )
                }
                self.monitorState = .enabled(task: task)
            }
        }

        activeMonitors = Monitors(mouseDown: mouseDown, mouseDragged: mouseDragged, mouseUp: mouseUp)
        BubbleDebugLog.log(
            "monitors installed down=\(mouseDown != nil) drag=\(mouseDragged != nil) up=\(mouseUp != nil)"
        )
    }

    func handlePanelDidClose() {
        if case .enabled(let task) = monitorState {
            task?.cancel()
            monitorState = .enabled(task: nil)
        }
        clearPendingSelection()
        selectionBubbleController.hide()
        suppressionState = .suppressed(until: Date().addingTimeInterval(0.9))
    }

    func hideBubble() {
        selectionBubbleController.hide()
    }

    private func clearPendingSelection() {
        pendingSelection = SelectionReader.Result(text: "", anchorRect: nil)
        gestureTracker.clear()
    }

    private func autoPopupOnSelectionIfNeeded(
        mouseUpClickCount: Int,
        mouseUpLocation: NSPoint,
        didDragSelect: Bool
    ) async {
        if isPanelVisible() {
            BubbleDebugLog.log("gate: panel visible")
            return
        }

        let now = Date()
        if suppressionState.isSuppressed(at: now) {
            BubbleDebugLog.log("gate: suppressed")
            return
        }

        let didMultiClickSelect = mouseUpClickCount >= 2
        if !didDragSelect && !didMultiClickSelect {
            BubbleDebugLog.log("gate: not an intentional selection gesture")
            return
        }

        // Prefer AX text (with or without a trustworthy anchor). When AX is empty,
        // intentional gestures may use the clipboard Cmd+C fallback — same as the
        // pre-778c115 path that users relied on in Chrome / Electron / PDF viewers.
        let allowMissingAnchor = didDragSelect || didMultiClickSelect
        let selection = await readSelectionForAutoPopup(
            near: mouseUpLocation,
            allowMissingAnchor: allowMissingAnchor
        )
        guard monitorState.isEnabled, !Task.isCancelled else {
            BubbleDebugLog.log("gate: task cancelled or disabled after read")
            return
        }
        let completedAt = Date()
        if isPanelVisible() || suppressionState.isSuppressed(at: completedAt) {
            BubbleDebugLog.log("gate: panel visible or suppressed after read")
            return
        }

        let trimmed = selection.text
        guard trimmed.count >= SelectionAutoPopupPolicy.minimumTextLength else {
            BubbleDebugLog.log("gate: final text too short len=\(trimmed.count)")
            pendingSelection = SelectionReader.Result(text: "", anchorRect: nil)
            return
        }

        if let lastShown, lastShown.text == trimmed, completedAt.timeIntervalSince(lastShown.shownAt) < 0.6 {
            BubbleDebugLog.log("gate: dedupe same text within 0.6s")
            return
        }

        lastShown = LastShown(text: trimmed, shownAt: completedAt)
        pendingSelection = selection

        let point = NSEvent.mouseLocation
        BubbleDebugLog.log("SHOW bubble at \(point) anchor=\(selection.anchorRect?.debugDescription ?? "nil") textLen=\(trimmed.count)")
        selectionBubbleController.show(at: point, anchorRect: selection.anchorRect)
        onBubbleShown?()
    }

    private func readSelectionForAutoPopup(
        near mouseLocation: NSPoint,
        allowMissingAnchor: Bool
    ) async -> SelectionReader.Result {
        // Try immediately, then back off — stop as soon as AX exposes a usable selection.
        let delays: [UInt64] = [0, 50_000_000, 120_000_000, 250_000_000]

        for delay in delays {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else {
                BubbleDebugLog.log("read[\(delay / 1_000_000)ms]: task cancelled")
                return SelectionReader.Result(text: "", anchorRect: nil)
            }

            var selection: SelectionReader.Result?
            var readError: String?
            do {
                selection = try await selectionReader.readSelectedText(allowClipboardFallback: false)
            } catch {
                readError = String(describing: error)
            }
            let trimmed = AccessibilitySelectionHelpers.sanitizeSelectedText(selection?.text ?? "")
            let anchorRect = selection?.anchorRect
            let nearMouse = anchorRect.map {
                isAutoPopupSelectionNearMouse(anchorRect: $0, mouseLocation: mouseLocation)
            } ?? false

            let accepted = SelectionAutoPopupPolicy.acceptsAXSelection(
                textLength: trimmed.count,
                hasAnchorRect: anchorRect != nil,
                anchorNearMouse: nearMouse,
                allowMissingAnchor: allowMissingAnchor
            )
            BubbleDebugLog.log(
                "read[\(delay / 1_000_000)ms]: error=\(readError ?? "nil") textLen=\(trimmed.count) anchor=\(anchorRect != nil) nearMouse=\(nearMouse) allowMissingAnchor=\(allowMissingAnchor) accepted=\(accepted)"
            )

            if accepted {
                // Drop untrustworthy anchors so the bubble parks near the mouse.
                let usableAnchor = nearMouse ? anchorRect : nil
                return SelectionReader.Result(
                    text: trimmed,
                    anchorRect: usableAnchor,
                    source: selection?.source,
                    isRichTextCandidate: selection?.isRichTextCandidate ?? false,
                    didReadFromClipboard: selection?.didReadFromClipboard ?? false
                )
            }
        }

        if allowMissingAnchor {
            BubbleDebugLog.log("read: trying clipboard fallback")
            if let fallback = try? await selectionReader.readSelectedText(allowClipboardFallback: true) {
                let fallbackText = AccessibilitySelectionHelpers.sanitizeSelectedText(fallback.text)
                if fallbackText.count >= SelectionAutoPopupPolicy.minimumTextLength {
                    BubbleDebugLog.log("read: clipboard fallback ok textLen=\(fallbackText.count)")
                    return SelectionReader.Result(
                        text: fallbackText,
                        anchorRect: nil,
                        source: fallback.source,
                        isRichTextCandidate: fallback.isRichTextCandidate,
                        didReadFromClipboard: fallback.didReadFromClipboard
                    )
                }
            }
            BubbleDebugLog.log("read: clipboard fallback empty")
        }

        BubbleDebugLog.log("read: all attempts rejected")
        return SelectionReader.Result(text: "", anchorRect: nil)
    }

    private func isAutoPopupSelectionNearMouse(anchorRect: CGRect, mouseLocation: NSPoint) -> Bool {
        let raw = NSRect(x: anchorRect.origin.x, y: anchorRect.origin.y, width: anchorRect.width, height: anchorRect.height)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let flipped = NSRect(
            x: anchorRect.origin.x,
            y: screenFrame.maxY - anchorRect.maxY,
            width: anchorRect.width,
            height: anchorRect.height
        )

        return [raw, flipped].contains { rect in
            rect.insetBy(dx: -Self.autoPopupAnchorTolerance, dy: -Self.autoPopupAnchorTolerance).contains(mouseLocation)
        }
    }
}

/// Thread-safe mouse gesture state for global event monitors.
private final class GestureTracker: @unchecked Sendable {
    private enum State {
        case idle
        case pointerDown(location: NSPoint, sawDragEvent: Bool)
    }

    private let lock = NSLock()
    private var state: State = .idle

    struct Outcome {
        var distance: CGFloat
        var sawDragEvent: Bool
        var didDragSelect: Bool
    }

    func mouseDown(at point: NSPoint) {
        lock.lock()
        state = .pointerDown(location: point, sawDragEvent: false)
        lock.unlock()
    }

    func mouseDragged() {
        lock.lock()
        if case .pointerDown(let location, _) = state {
            state = .pointerDown(location: location, sawDragEvent: true)
        }
        lock.unlock()
    }

    func consumeMouseUp(at point: NSPoint, dragThreshold: CGFloat) -> Outcome? {
        lock.lock()
        defer { lock.unlock() }

        guard case .pointerDown(let down, let dragged) = state else { return nil }
        state = .idle
        let dx = point.x - down.x
        let dy = point.y - down.y
        let distance = sqrt(dx * dx + dy * dy)
        // Require real pointer travel. A lone leftMouseDragged with ~0 distance
        // (trackpad noise / click jitter) must not count as text selection —
        // that falsely triggers clipboard fallback and a system beep.
        return Outcome(
            distance: distance,
            sawDragEvent: dragged,
            didDragSelect: distance >= dragThreshold
        )
    }

    func clear() {
        lock.lock()
        state = .idle
        lock.unlock()
    }
}
