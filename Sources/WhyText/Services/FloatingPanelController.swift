import AppKit
import SwiftUI
import WhyTextCore

@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    var onDidClose: (() -> Void)?
    /// Called for a mouse-down in another app while the panel is open.
    var onOutsideClick: (() -> Void)?
    /// Checked before `onOutsideClick`; returning false keeps the panel open (pinned).
    var shouldCloseOnOutsideClick: () -> Bool = { true }

    private struct WindowContext {
        var panel: NSPanel
        var titlebarAccessory: NSTitlebarAccessoryViewController
        var titlebarHostingView: NSHostingView<AnyView>
        var placement: PanelPlacement
        /// Where the panel is headed; it may still be gliding there.
        var targetFrame: NSRect
        var outsideClickMonitor: Any?
        /// Set when the user starts dragging the panel; their position then wins.
        var isUserMoving: Bool = false
    }

    private enum WindowState {
        case closed
        case open(id: Int, context: WindowContext)
        case closing(id: Int, context: WindowContext)

        var context: WindowContext? {
            switch self {
            case .closed:
                nil
            case .open(_, let context), .closing(_, let context):
                context
            }
        }

        var openContext: WindowContext? {
            if case .open(_, let context) = self { return context }
            return nil
        }
    }

    private enum RefitState {
        case idle
        case scheduled(workItem: DispatchWorkItem, force: Bool)
    }

    private var windowState: WindowState = .closed
    /// Bumped by every show and close, so a dismiss that finishes after the panel was
    /// shown again doesn't close the new one.
    private var nextPresentationID = 0
    private var refitState: RefitState = .idle
    private var lastResizeTime: CFAbsoluteTime = 0

    /// Cap the reading column near ~60–65 Latin / ~31–36 CJK glyphs across 13–24pt body sizes.
    private let maxWidth: CGFloat = 640
    private let minWidth: CGFloat = 280
    private let minimumPreferredMaxHeight: CGFloat = 560
    private let preferredScreenHeightFraction: CGFloat = 0.78
    private let minHeight: CGFloat = 60
    private let streamingResizeInterval: TimeInterval = 0.05
    private static let isDebugLoggingEnabled = ProcessInfo.processInfo.environment["WHYTEXT_DEBUG_PANEL"] == "1"

    var currentFrame: NSRect? {
        guard let context = windowState.context else { return nil }
        return context.targetFrame
    }

    var currentMaxHeight: CGFloat? {
        windowState.context?.placement.maxHeight
    }

    var currentFittingSize: NSSize? {
        guard let hostingView = windowState.context?.panel.contentView as? NSHostingView<AnyView> else { return nil }
        hostingView.layoutSubtreeIfNeeded()
        return hostingView.fittingSize
    }

    func scrollViewportMetrics() -> (clipHeight: CGFloat, documentHeight: CGFloat)? {
        guard let root = windowState.context?.panel.contentView else { return nil }
        func findScrollView(in view: NSView) -> NSScrollView? {
            if let sv = view as? NSScrollView { return sv }
            for sub in view.subviews {
                if let found = findScrollView(in: sub) { return found }
            }
            return nil
        }
        guard let sv = findScrollView(in: root), let doc = sv.documentView else { return nil }
        return (sv.contentView.bounds.height, doc.bounds.height)
    }

    private func debugLog(_ message: @autoclosure () -> String) {
        guard Self.isDebugLoggingEnabled else { return }
        fputs("[WhyTextPanel] \(message())\n", stderr)
    }

    /// Shows the panel beside `selectionRect` (Accessibility coordinates), or beside
    /// the pointer when the selection's position is unknown. With `sourceFrame` (the
    /// selection bubble, in screen coordinates) the panel emerges from it.
    func show<Content: View, Titlebar: View>(
        at mouseLocation: NSPoint,
        selectionRect: CGRect? = nil,
        emergingFrom sourceFrame: NSRect? = nil,
        @ViewBuilder titlebar: () -> Titlebar,
        @ViewBuilder content: () -> Content
    ) {
        nextPresentationID += 1
        let id = nextPresentationID
        cancelPendingRefit()
        lastResizeTime = 0
        PanelTooltipController.shared.dismissAll()

        let hostingView = NSHostingView(rootView: AnyView(content()))
        prepareHostingView(hostingView)
        let titlebarView = AnyView(titlebar())

        let panel: NSPanel
        let accessory: NSTitlebarAccessoryViewController
        let titlebarHostingView: NSHostingView<AnyView>
        let existingMonitor: Any?
        if let existing = windowState.context {
            panel = existing.panel
            accessory = existing.titlebarAccessory
            titlebarHostingView = existing.titlebarHostingView
            existingMonitor = existing.outsideClickMonitor
            panel.contentView = hostingView
            titlebarHostingView.rootView = titlebarView
        } else {
            let created = makePanel()
            created.contentView = hostingView
            let installed = installTitlebarAccessory(panel: created, rootView: titlebarView)
            panel = created
            accessory = installed.accessory
            titlebarHostingView = installed.hostingView
            existingMonitor = nil
        }

        let placement = makePlacement(mouseLocation: mouseLocation, selectionRect: selectionRect)
        let size = fittingSize(of: hostingView, placement: placement)
        let finalFrame = placement.frame(for: size)
        debugLog("show growth=\(placement.growth) fixedY=\(Int(placement.fixedEdgeY)) maxH=\(Int(placement.maxHeight)) frame=\(finalFrame)")

        // Slide away from the text, or fly out of the bubble.
        let startOrigin: NSPoint
        if let sourceFrame {
            startOrigin = placement.origin(for: size, emergingFrom: sourceFrame)
        } else {
            let toward: CGFloat = placement.growth == .down ? PanelChromeMotion.slideDistance : -PanelChromeMotion.slideDistance
            startOrigin = NSPoint(x: finalFrame.minX, y: finalFrame.minY + toward)
        }
        PanelChromeMotion.present(panel: panel, to: finalFrame, from: startOrigin)

        // Key, but WhyText stays in the background: the app being read keeps its
        // focus and selection, and gets the keyboard back as soon as the panel closes.
        panel.makeKey()
        let monitor = existingMonitor ?? makeOutsideClickMonitor()
        windowState = .open(
            id: id,
            context: WindowContext(
                panel: panel,
                titlebarAccessory: accessory,
                titlebarHostingView: titlebarHostingView,
                placement: placement,
                targetFrame: finalFrame,
                outsideClickMonitor: monitor
            )
        )
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: NSSize(width: minWidth, height: minHeight)),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone]
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.title = "WhyText"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.delegate = self
        configureWindowButtons(panel)
        return panel
    }

    private func makePlacement(mouseLocation: NSPoint, selectionRect: CGRect?) -> PanelPlacement {
        let screens = NSScreen.screens
        let primaryHeight = screens.first?.frame.maxY ?? 900
        // Without a selection rectangle, treat the pointer as sitting on the line being read.
        let anchor = selectionRect.flatMap {
            AXGeometry.cocoaRect(fromAX: $0, primaryScreenHeight: primaryHeight, screens: screens.map(\.frame), near: mouseLocation)
        } ?? NSRect(x: mouseLocation.x, y: mouseLocation.y - 12, width: 1, height: 24)

        let screen = screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }
            ?? screens.first { $0.frame.contains(mouseLocation) }
            ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return PanelPlacement.make(
            anchor: anchor,
            visibleFrame: visibleFrame,
            preferredMaxHeight: preferredMaxHeight(for: visibleFrame)
        )
    }

    private func preferredMaxHeight(for visibleFrame: NSRect) -> CGFloat {
        let available = max(minHeight, visibleFrame.height - 16)
        let scaled = max(minimumPreferredMaxHeight, round(visibleFrame.height * preferredScreenHeightFraction))
        return min(available, scaled)
    }

    private func fittingSize(of hostingView: NSHostingView<AnyView>, placement: PanelPlacement) -> NSSize {
        let fitting = hostingView.fittingSize
        return NSSize(
            width: min(max(fitting.width, minWidth), maxWidth),
            height: min(max(fitting.height, minHeight), placement.maxHeight)
        )
    }

    /// A global monitor sees events bound for other apps, so clicks on the selection
    /// bubble or Settings never close the panel. Clicks on the panel itself do reach it:
    /// WhyText stays inactive, and a mouse-down on an inactive app's non-activating
    /// panel (a title-bar drag, say) is reported globally, hence the frame check.
    private func makeOutsideClickMonitor() -> Any? {
        NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            let point = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                guard let self, case .open(_, let context) = self.windowState,
                      context.panel.isVisible,
                      !context.panel.frame.contains(point),
                      self.shouldCloseOnOutsideClick() else { return }
                self.onOutsideClick?()
            }
        }
    }

    private func removeMonitor(_ monitor: Any?) {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    /// Coalesces rapid streaming refits onto the next main-queue layout turn so SwiftUI
    /// finishes measuring updated text before AppKit reads `fittingSize`.
    func scheduleRefit(force: Bool = false) {
        let shouldForce: Bool
        switch refitState {
        case .idle:
            shouldForce = force
        case .scheduled(let workItem, let existingForce):
            shouldForce = existingForce || force
            if force {
                workItem.cancel()
            } else {
                return
            }
        }

        let now = CFAbsoluteTimeGetCurrent()
        let delay: TimeInterval = shouldForce
            ? 0
            : max(0, streamingResizeInterval - (now - lastResizeTime))

        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, case .scheduled(_, let scheduledForce) = self.refitState else { return }
                self.refitState = .idle
                self.refit(force: scheduledForce)
            }
        }
        refitState = .scheduled(workItem: workItem, force: shouldForce)
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        } else {
            DispatchQueue.main.async(execute: workItem)
        }
    }

    private func cancelPendingRefit() {
        if case .scheduled(let workItem, _) = refitState {
            workItem.cancel()
        }
        refitState = .idle
    }

    /// Refit the panel to its current content size, keeping the edge next to the
    /// selection fixed. Without `force`, a panel already at its tallest is left alone:
    /// streamed text only grows, and measuring `fittingSize` lays out the whole result.
    func refit(force: Bool = false) {
        guard case .open(let id, var context) = windowState,
              let hostingView = context.panel.contentView as? NSHostingView<AnyView> else { return }
        let target = context.targetFrame
        if !force, target.height >= context.placement.maxHeight - 1 { return }

        hostingView.layoutSubtreeIfNeeded()
        let fitted = fittingSize(of: hostingView, placement: context.placement)
        let frame = context.placement.frame(for: fitted)
        guard abs(target.width - frame.width) > 1 || abs(target.height - frame.height) > 1
            || abs(target.minY - frame.minY) > 1 else { return }
        context.targetFrame = frame
        windowState = .open(id: id, context: context)
        lastResizeTime = CFAbsoluteTimeGetCurrent()
        debugLog("refit force=\(force) fitted=\(Int(fitted.width))x\(Int(fitted.height)) maxH=\(Int(context.placement.maxHeight)) frame=\(frame)")
        PanelTooltipController.shared.dismissAll()
        // Glide, even mid-present: the animation retargets instead of waiting.
        PanelChromeMotion.resize(panel: context.panel, to: frame)
    }

    func close() {
        cancelPendingRefit()
        PanelTooltipController.shared.dismissAll()
        guard case .open(_, var context) = windowState else { return }
        removeMonitor(context.outsideClickMonitor)
        context.outsideClickMonitor = nil

        nextPresentationID += 1
        let id = nextPresentationID
        windowState = .closing(id: id, context: context)
        // Leave toward the text it came from, mirroring the way it arrived.
        let toward: CGFloat = context.placement.growth == .up ? -PanelChromeMotion.slideDistance : PanelChromeMotion.slideDistance
        PanelChromeMotion.dismiss(panel: context.panel, offset: CGVector(dx: 0, dy: toward)) { [weak self] in
            // Shown again before the dismiss finished: that panel stays.
            guard let self, case .closing(let activeID, let closingContext) = self.windowState,
                  activeID == id else { return }
            closingContext.panel.close()
            self.windowState = .closed
        }

        onDidClose?()
    }

    var isVisible: Bool {
        if case .open(_, let context) = windowState {
            return context.panel.isVisible
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        let wasClosingProgrammatically: Bool
        switch windowState {
        case .closing:
            wasClosingProgrammatically = true
        case .open(_, let context):
            removeMonitor(context.outsideClickMonitor)
            wasClosingProgrammatically = false
        case .closed:
            wasClosingProgrammatically = true
        }
        cancelPendingRefit()
        PanelTooltipController.shared.dismissAll()
        nextPresentationID += 1
        windowState = .closed
        if !wasClosingProgrammatically {
            onDidClose?()
        }
    }

    /// Only user drags send this; programmatic frame changes don't.
    func windowWillMove(_ notification: Notification) {
        guard case .open(let id, var context) = windowState else { return }
        context.isUserMoving = true
        windowState = .open(id: id, context: context)
        PanelTooltipController.shared.dismissAll()
    }

    func windowDidMove(_ notification: Notification) {
        guard case .open(let id, var context) = windowState, context.isUserMoving else { return }
        context.isUserMoving = false
        context.placement = context.placement.moved(
            to: context.panel.frame,
            preferredMaxHeight: preferredMaxHeight(for: context.placement.visibleFrame)
        )
        context.targetFrame = context.panel.frame
        windowState = .open(id: id, context: context)
    }

    func windowDidResignKey(_ notification: Notification) {
    }

    func windowDidResize(_ notification: Notification) {
        PanelTooltipController.shared.dismissAll()
    }

    func bringToFrontIfVisible() {
        guard case .open(_, let context) = windowState, context.panel.isVisible else { return }
        context.panel.orderFrontRegardless()
    }

    private func installTitlebarAccessory(
        panel: NSPanel,
        rootView: AnyView
    ) -> (accessory: NSTitlebarAccessoryViewController, hostingView: NSHostingView<AnyView>) {
        let hostingView = NSHostingView(rootView: rootView)
        prepareHostingView(hostingView)
        let fitting = hostingView.fittingSize
        // Reserve room for up to 4 titlebar buttons (Star, Reasoning, Copy, Pin)
        // so dynamically revealed actions never clip inside the AppKit accessory slot.
        hostingView.frame = NSRect(origin: .zero, size: NSSize(width: max(fitting.width, 136), height: 28))

        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        accessory.view = hostingView

        panel.addTitlebarAccessoryViewController(accessory)
        return (accessory, hostingView)
    }

    private func prepareHostingView(_ hostingView: NSHostingView<AnyView>) {
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        // The panel is sized by `show`/`refit` from `fittingSize`. A minimum-size
        // constraint would instead measure wrapping text at its narrowest and force the
        // window far too tall (seen with two-line Japanese hints).
        hostingView.sizingOptions = [.intrinsicContentSize]
    }

    private func configureWindowButtons(_ panel: NSPanel) {
        for kind: NSWindow.ButtonType in [.miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(kind)?.isEnabled = false
            panel.standardWindowButton(kind)?.isHidden = true
        }
        // Align the close button's outer edge with the panel cards' 16pt horizontal inset
        // (`PanelTokens.horizontalPadding`), mirroring the trailing pin icon on the right.
        if let closeButton = panel.standardWindowButton(.closeButton),
           let titlebarView = closeButton.superview {
            closeButton.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                closeButton.leadingAnchor.constraint(equalTo: titlebarView.leadingAnchor, constant: Spacing.x4),
                closeButton.centerYAnchor.constraint(equalTo: titlebarView.centerYAnchor),
            ])
        }
    }
}
