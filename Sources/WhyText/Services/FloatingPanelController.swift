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

    private var panel: NSPanel?
    private var titlebarAccessory: NSTitlebarAccessoryViewController?
    private var titlebarHostingView: NSHostingView<AnyView>?
    private var placement: PanelPlacement?
    /// Where the panel is headed; it may still be gliding there.
    private var targetFrame: NSRect?
    private var isClosingProgrammatically = false
    private var outsideClickMonitor: Any?
    /// Set when the user starts dragging the panel; their position then wins.
    private var isUserMoving = false
    /// Bumped by every show and close, so a dismiss that finishes after the panel was
    /// shown again doesn't close the new one.
    private var presentationID = 0
    private var pendingRefitWorkItem: DispatchWorkItem?
    private var pendingRefitForce = false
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
        targetFrame ?? panel?.frame
    }

    var currentMaxHeight: CGFloat? {
        placement?.maxHeight
    }

    var currentFittingSize: NSSize? {
        guard let hostingView = panel?.contentView as? NSHostingView<AnyView> else { return nil }
        hostingView.layoutSubtreeIfNeeded()
        return hostingView.fittingSize
    }

    func scrollViewportMetrics() -> (clipHeight: CGFloat, documentHeight: CGFloat)? {
        guard let root = panel?.contentView else { return nil }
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
        presentationID += 1
        isClosingProgrammatically = false
        cancelPendingRefit()
        lastResizeTime = 0
        PanelTooltipController.shared.dismissAll()

        let hostingView = NSHostingView(rootView: AnyView(content()))
        prepareHostingView(hostingView)
        let titlebarView = AnyView(titlebar())

        let panel = self.panel ?? makePanel()
        let isNew = self.panel == nil
        self.panel = panel
        panel.contentView = hostingView
        if isNew {
            installTitlebarAccessory(panel: panel, rootView: titlebarView)
        } else {
            updateTitlebarAccessory(panel: panel, rootView: titlebarView)
        }

        let placement = makePlacement(mouseLocation: mouseLocation, selectionRect: selectionRect)
        self.placement = placement
        let size = fittingSize(of: hostingView, placement: placement)
        let finalFrame = placement.frame(for: size)
        targetFrame = finalFrame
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
        installOutsideClickMonitor()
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
    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            let point = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel, panel.isVisible,
                      !self.isClosingProgrammatically,
                      !panel.frame.contains(point),
                      self.shouldCloseOnOutsideClick() else { return }
                self.onOutsideClick?()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        outsideClickMonitor = nil
    }

    /// Coalesces rapid streaming refits onto the next main-queue layout turn so SwiftUI
    /// finishes measuring updated text before AppKit reads `fittingSize`.
    func scheduleRefit(force: Bool = false) {
        pendingRefitForce = pendingRefitForce || force
        if force {
            pendingRefitWorkItem?.cancel()
            pendingRefitWorkItem = nil
        }
        guard pendingRefitWorkItem == nil else { return }

        let now = CFAbsoluteTimeGetCurrent()
        let delay: TimeInterval = pendingRefitForce
            ? 0
            : max(0, streamingResizeInterval - (now - lastResizeTime))

        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let shouldForce = self.pendingRefitForce
                self.pendingRefitForce = false
                self.pendingRefitWorkItem = nil
                self.refit(force: shouldForce)
            }
        }
        pendingRefitWorkItem = workItem
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        } else {
            DispatchQueue.main.async(execute: workItem)
        }
    }

    private func cancelPendingRefit() {
        pendingRefitWorkItem?.cancel()
        pendingRefitWorkItem = nil
        pendingRefitForce = false
    }

    /// Refit the panel to its current content size, keeping the edge next to the
    /// selection fixed. Without `force`, a panel already at its tallest is left alone:
    /// streamed text only grows, and measuring `fittingSize` lays out the whole result.
    func refit(force: Bool = false) {
        guard let panel, let placement, let hostingView = panel.contentView as? NSHostingView<AnyView> else { return }
        let target = targetFrame ?? panel.frame
        if !force, target.height >= placement.maxHeight - 1 { return }

        hostingView.layoutSubtreeIfNeeded()
        let fitted = fittingSize(of: hostingView, placement: placement)
        let frame = placement.frame(for: fitted)
        guard abs(target.width - frame.width) > 1 || abs(target.height - frame.height) > 1
            || abs(target.minY - frame.minY) > 1 else { return }
        targetFrame = frame
        lastResizeTime = CFAbsoluteTimeGetCurrent()
        debugLog("refit force=\(force) fitted=\(Int(fitted.width))x\(Int(fitted.height)) maxH=\(Int(placement.maxHeight)) frame=\(frame)")
        PanelTooltipController.shared.dismissAll()
        // Glide, even mid-present: the animation retargets instead of waiting.
        PanelChromeMotion.resize(panel: panel, to: frame)
    }

    func close() {
        cancelPendingRefit()
        removeOutsideClickMonitor()
        PanelTooltipController.shared.dismissAll()
        guard let panel, !isClosingProgrammatically else { return }

        presentationID += 1
        let id = presentationID
        isClosingProgrammatically = true
        // Leave toward the text it came from, mirroring the way it arrived.
        let toward: CGFloat = placement?.growth == .up ? -PanelChromeMotion.slideDistance : PanelChromeMotion.slideDistance
        PanelChromeMotion.dismiss(panel: panel, offset: CGVector(dx: 0, dy: toward)) { [weak self] in
            // Shown again before the dismiss finished: that panel stays.
            guard let self, self.presentationID == id else { return }
            self.panel?.close()
            self.panel = nil
            self.titlebarAccessory = nil
            self.titlebarHostingView = nil
            self.placement = nil
            self.targetFrame = nil
            self.isClosingProgrammatically = false
        }

        onDidClose?()
    }

    var isVisible: Bool {
        panel?.isVisible == true && !isClosingProgrammatically
    }

    func windowWillClose(_ notification: Notification) {
        let wasClosingProgrammatically = isClosingProgrammatically
        isClosingProgrammatically = false
        cancelPendingRefit()
        removeOutsideClickMonitor()
        PanelTooltipController.shared.dismissAll()
        panel = nil
        titlebarAccessory = nil
        titlebarHostingView = nil
        placement = nil
        targetFrame = nil
        if !wasClosingProgrammatically {
            onDidClose?()
        }
    }

    /// Only user drags send this; programmatic frame changes don't.
    func windowWillMove(_ notification: Notification) {
        isUserMoving = true
        PanelTooltipController.shared.dismissAll()
    }

    func windowDidMove(_ notification: Notification) {
        guard isUserMoving, let panel, let placement else { return }
        isUserMoving = false
        self.placement = placement.moved(
            to: panel.frame,
            preferredMaxHeight: preferredMaxHeight(for: placement.visibleFrame)
        )
        targetFrame = panel.frame
    }

    func windowDidResignKey(_ notification: Notification) {
    }

    func windowDidResize(_ notification: Notification) {
        PanelTooltipController.shared.dismissAll()
    }

    func bringToFrontIfVisible() {
        guard let panel, panel.isVisible else { return }
        panel.orderFrontRegardless()
    }

    private func installTitlebarAccessory(panel: NSPanel, rootView: AnyView) {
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
        titlebarAccessory = accessory
        titlebarHostingView = hostingView
    }

    private func updateTitlebarAccessory(panel: NSPanel, rootView: AnyView) {
        if titlebarAccessory == nil {
            installTitlebarAccessory(panel: panel, rootView: rootView)
            return
        }

        titlebarHostingView?.rootView = rootView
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
