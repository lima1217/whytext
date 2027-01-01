import AppKit
import SwiftUI
import WhyTextCore

@MainActor
final class SelectionBubbleController: NSObject, NSWindowDelegate {
    /// Receive the bubble's frame, so the panel can grow out of where it was.
    var onTranslate: ((NSRect?) -> Void)?

    private enum DismissTimer {
        case armed(Task<Void, Never>)
        case pausedByHover

        func cancel() {
            if case .armed(let task) = self {
                task.cancel()
            }
        }
    }

    private enum Lifecycle {
        case hidden
        case visible(panel: NSPanel, id: Int, dismissTimer: DismissTimer, outsideMonitor: Any?)
        case dismissing(panel: NSPanel, id: Int)

        var panel: NSPanel? {
            switch self {
            case .hidden:
                nil
            case .visible(let panel, _, _, _), .dismissing(let panel, _):
                panel
            }
        }
    }

    private var lifecycle: Lifecycle = .hidden
    /// Bumped by every show, hide, and close so a stale fade-out completion never closes a newer bubble.
    private var nextPresentationID = 0

    func show(at mouseLocation: NSPoint, anchorRect: CGRect? = nil) {
        tearDownActiveInteraction()
        nextPresentationID += 1
        let id = nextPresentationID

        let hostingView = NSHostingView(rootView: SelectionBubbleBar(
            onTranslate: { [weak self] in
                self?.handleAction(self?.onTranslate)
            },
            onHoverChange: { [weak self] hovering in
                self?.setHoverPaused(hovering)
            }
        ))
        Self.prepareHostingView(hostingView)
        // Labels are localized, so the bubble takes the width its content needs.
        let size = hostingView.fittingSize

        let panel: NSPanel
        if let existing = lifecycle.panel {
            existing.setContentSize(size)
            existing.contentView = hostingView
            panel = existing
        } else {
            let created = NSPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isReleasedWhenClosed = false
            created.backgroundColor = .clear
            created.isOpaque = false
            // Window shadow follows opaque content alpha — use this instead of a SwiftUI
            // `.shadow` clipped by the rectangular panel frame (which left sharp corners).
            created.hasShadow = true
            created.level = .floating
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            created.hidesOnDeactivate = false
            created.ignoresMouseEvents = false
            created.allowsToolTipsWhenApplicationIsInactive = true
            created.contentView = hostingView
            created.delegate = self
            panel = created
        }

        positionBubble(panel: panel, at: mouseLocation, anchorRect: anchorRect, size: size)
        // Picks up from a half-finished fade-out instead of popping to full opacity.
        PanelChromeMotion.present(panel: panel, to: panel.frame)
        panel.invalidateShadow()

        let monitor = makeOutsideEventMonitor()
        let timer = makeAutoDismissTask(presentationID: id)
        lifecycle = .visible(panel: panel, id: id, dismissTimer: .armed(timer), outsideMonitor: monitor)
    }

    func hide() {
        guard case .visible(let panel, _, let dismissTimer, let outsideMonitor) = lifecycle else {
            return
        }
        dismissTimer.cancel()
        removeMonitor(outsideMonitor)

        nextPresentationID += 1
        let id = nextPresentationID
        lifecycle = .dismissing(panel: panel, id: id)
        PanelChromeMotion.dismiss(panel: panel) { [weak self] in
            guard let self, case .dismissing(let activePanel, let activeID) = self.lifecycle,
                  activeID == id else { return }
            activePanel.close()
            self.lifecycle = .hidden
        }
    }

    var isVisible: Bool {
        if case .visible(let panel, _, _, _) = lifecycle {
            return panel.isVisible
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        tearDownActiveInteraction()
        nextPresentationID += 1
        lifecycle = .hidden
    }

    /// The bubble fades where it is while the panel grows out of its frame.
    private func handleAction(_ action: ((NSRect?) -> Void)?) {
        let frame = lifecycle.panel?.frame
        hide()
        action?(frame)
    }

    private func positionBubble(panel: NSPanel, at mouseLocation: NSPoint, anchorRect: CGRect?, size: NSSize) {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let offsetX: CGFloat = 8
        let offsetY: CGFloat = 6

        var x: CGFloat
        var y: CGFloat

        if let anchor = normalizedAnchorRect(anchorRect, near: mouseLocation) {
            x = anchor.maxX + offsetX
            y = anchor.midY - size.height / 2

            if x + size.width > visibleFrame.maxX {
                x = anchor.minX - size.width - offsetX
            }
            if y + size.height > visibleFrame.maxY {
                y = anchor.maxY - size.height
            }
            if y < visibleFrame.minY {
                y = anchor.minY
            }
        } else {
            x = mouseLocation.x + offsetX
            y = mouseLocation.y + offsetY
        }

        if x + size.width > visibleFrame.maxX {
            x = mouseLocation.x - size.width - offsetX
        }
        if y + size.height > visibleFrame.maxY {
            y = mouseLocation.y - size.height - offsetY
        }

        x = min(max(x, visibleFrame.minX), visibleFrame.maxX - size.width)
        y = min(max(y, visibleFrame.minY), visibleFrame.maxY - size.height)

        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func normalizedAnchorRect(_ rect: CGRect?, near mouseLocation: NSPoint) -> CGRect? {
        guard let rect else { return nil }
        let screens = NSScreen.screens
        return AXGeometry.cocoaRect(
            fromAX: rect,
            primaryScreenHeight: screens.first?.frame.maxY ?? 900,
            screens: screens.map(\.frame),
            near: mouseLocation
        )
    }

    /// Auto-dismiss after 6 seconds unless the pointer is over the bubble (pause/resume).
    private func makeAutoDismissTask(presentationID: Int) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard case .visible(_, let activeID, .armed, _) = self.lifecycle,
                  activeID == presentationID else { return }
            self.hide()
        }
    }

    private func setHoverPaused(_ hovering: Bool) {
        guard case .visible(let panel, let id, let dismissTimer, let outsideMonitor) = lifecycle else {
            return
        }
        if hovering {
            dismissTimer.cancel()
            lifecycle = .visible(panel: panel, id: id, dismissTimer: .pausedByHover, outsideMonitor: outsideMonitor)
        } else if case .pausedByHover = dismissTimer {
            let task = makeAutoDismissTask(presentationID: id)
            lifecycle = .visible(panel: panel, id: id, dismissTimer: .armed(task), outsideMonitor: outsideMonitor)
        }
    }

    private func makeOutsideEventMonitor() -> Any? {
        NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        ) { [weak self] _ in
            let point = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                guard let self, case .visible(let panel, _, _, _) = self.lifecycle else { return }
                if panel.frame.insetBy(dx: -6, dy: -6).contains(point) {
                    return
                }
                self.hide()
            }
        }
    }

    private func tearDownActiveInteraction() {
        if case .visible(_, _, let dismissTimer, let outsideMonitor) = lifecycle {
            dismissTimer.cancel()
            removeMonitor(outsideMonitor)
        }
    }

    private func removeMonitor(_ monitor: Any?) {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private static func prepareHostingView<Content: View>(_ hostingView: NSHostingView<Content>) {
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
    }
}

// MARK: - Bubble View

/// Compact translate action pill near the selected text.
/// Opaque warm-neutral surface with the result panel's quiet icon button, so it
/// reads as WhyText without stealing focus from the selection.
struct SelectionBubbleBar: View {
    var onTranslate: () -> Void
    var onHoverChange: (Bool) -> Void

    @State private var appeared = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        QuietLabelButton(
            title: L10n.t("翻译"),
            systemName: "character.bubble",
            action: onTranslate
        )
        .help(L10n.t("翻译选中文本"))
        .padding(Metrics.padding)
        .background(bubbleSurface)
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                .strokeBorder(materialEdgeHighlight, lineWidth: 0.5)
        )
        // No SwiftUI drop shadow — the panel uses `hasShadow` so the silhouette
        // follows the rounded alpha instead of the rectangular window bounds.
        .scaleEffect(appeared || MotionPreference.reduceMotion ? 1.0 : 0.94)
        .opacity(appeared || MotionPreference.reduceMotion ? 1 : 0)
        .onActiveAlwaysHover { onHoverChange($0) }
        .onAppear {
            guard !MotionPreference.reduceMotion else {
                appeared = true
                return
            }
            // Critically damped — no bounce on chrome that simply appears.
            withAnimation(AstryxMotion.present) {
                appeared = true
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.t("WhyText 操作"))
    }

    /// Flat, opaque surface; the panel's window shadow lifts it off the page.
    private var bubbleSurface: some View {
        RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
            .fill(AstryxColor.floatingBackground)
    }

    /// Hairline edge so the bubble holds its shape on pages of a similar color.
    private var materialEdgeHighlight: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.16)
            : Color.black.opacity(0.08)
    }
}

private enum Metrics {
    /// Concentric with the button hover fill: radius = `Radius.element` + padding.
    static let radius: CGFloat = Radius.element + padding
    static let padding: CGFloat = 4
}
