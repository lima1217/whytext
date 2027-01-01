import AppKit
import SwiftUI
import WhyTextCore

/// Presents a crisp, warm-neutral tooltip in a dedicated non-activating `NSPanel`
/// above the floating panel's titlebar buttons. Works reliably while WhyText stays
/// inactive, never clips against the 28pt titlebar accessory frame, and updates
/// live when a hovered button's state changes (e.g. Copy -> Copied, Pin -> Unpin).
@MainActor
final class PanelTooltipController {
    static let shared = PanelTooltipController()

    static let maxTooltipWidth: CGFloat = 320

    private struct TooltipTarget {
        var token: UUID
        var text: String
        var anchorRect: NSRect
        var appearance: NSAppearance?
    }

    private enum State {
        case cold
        case warmCooldown(until: Date)
        case pendingShow(target: TooltipTarget, task: Task<Void, Never>)
        case visible(target: TooltipTarget)

        var activeTarget: TooltipTarget? {
            switch self {
            case .cold, .warmCooldown:
                nil
            case .pendingShow(let target, _), .visible(let target):
                target
            }
        }
    }

    private var panel: NSPanel?
    private var hostingView: NSHostingView<PanelTooltipContent>?
    private var state: State = .cold

    /// Brief cold-enter delay so sweeping across the titlebar to drag or close
    /// doesn't flash tooltips, while gliding between sibling buttons is instant.
    private let showDelayNanoseconds: UInt64
    private let warmHandoffWindow: TimeInterval = 0.25

    init(showDelayNanoseconds: UInt64 = 320_000_000) {
        self.showDelayNanoseconds = showDelayNanoseconds
    }

    var hasActiveHover: Bool { state.activeTarget != nil }
    var activeTooltipText: String { state.activeTarget?.text ?? "" }
    var isTooltipVisible: Bool {
        if case .visible = state { return panel?.isVisible == true }
        return false
    }

    static func measuredSize(
        for text: String,
        maxWidth: CGFloat = maxTooltipWidth,
        appearance: NSAppearance? = nil
    ) -> NSSize {
        let hostingView = NSHostingView(rootView: PanelTooltipContent(text: text))
        hostingView.sizingOptions = [.intrinsicContentSize]
        hostingView.appearance = appearance
        return fittedSize(in: hostingView, text: text, maxWidth: maxWidth)
    }

    func hoverEntered(
        token: UUID,
        text: String,
        anchorRect: NSRect,
        appearance: NSAppearance?
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hoverExited(token: token)
            return
        }

        let isWarm: Bool
        switch state {
        case .visible:
            isWarm = true
        case .warmCooldown(let until):
            isWarm = Date() <= until
        case .pendingShow(_, let task):
            task.cancel()
            isWarm = false
        case .cold:
            isWarm = false
        }

        let target = TooltipTarget(
            token: token,
            text: trimmed,
            anchorRect: anchorRect,
            appearance: appearance
        )

        if isWarm {
            state = .visible(target: target)
            present(target, animated: false)
            return
        }

        let delay = showDelayNanoseconds
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled else { return }
            guard case .pendingShow(let pending, _) = self.state, pending.token == token else { return }
            self.state = .visible(target: pending)
            self.present(pending, animated: true)
        }
        state = .pendingShow(target: target, task: task)
    }

    func update(
        token: UUID,
        text: String,
        anchorRect: NSRect,
        appearance: NSAppearance?
    ) {
        guard state.activeTarget?.token == token else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hoverExited(token: token)
            return
        }

        let target = TooltipTarget(
            token: token,
            text: trimmed,
            anchorRect: anchorRect,
            appearance: appearance
        )

        switch state {
        case .visible:
            state = .visible(target: target)
            present(target, animated: false)
        case .pendingShow(_, let task):
            state = .pendingShow(target: target, task: task)
        case .cold, .warmCooldown:
            break
        }
    }

    func hoverExited(token: UUID) {
        switch state {
        case .pendingShow(let target, let task) where target.token == token:
            task.cancel()
            state = .cold
        case .visible(let target) where target.token == token:
            panel?.orderOut(nil)
            state = .warmCooldown(until: Date().addingTimeInterval(warmHandoffWindow))
        default:
            break
        }
    }

    func dismissAll() {
        if case .pendingShow(_, let task) = state {
            task.cancel()
        }
        state = .cold
        panel?.orderOut(nil)
    }

    private func present(_ target: TooltipTarget, animated: Bool) {
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let hostingView: NSHostingView<PanelTooltipContent>
        if let existing = self.hostingView {
            hostingView = existing
        } else {
            let created = NSHostingView(rootView: PanelTooltipContent(text: target.text))
            created.wantsLayer = true
            created.layer?.backgroundColor = NSColor.clear.cgColor
            created.sizingOptions = [.intrinsicContentSize]
            panel.contentView = created
            self.hostingView = created
            hostingView = created
        }

        panel.appearance = target.appearance
        hostingView.appearance = target.appearance

        let size = Self.fittedSize(
            in: hostingView,
            text: target.text,
            maxWidth: Self.maxTooltipWidth
        )
        guard size.width > 0, size.height > 0 else { return }

        let anchorCenter = NSPoint(x: target.anchorRect.midX, y: target.anchorRect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(anchorCenter) } ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = PanelTooltipPlacement.frame(
            for: size,
            anchor: target.anchorRect,
            visibleFrame: visibleFrame
        )

        hostingView.frame = NSRect(origin: .zero, size: frame.size)
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()

        let shouldFade = animated && !MotionPreference.reduceMotion && !panel.isVisible
        if shouldFade {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    private static func fittedSize(
        in hostingView: NSHostingView<PanelTooltipContent>,
        text: String,
        maxWidth: CGFloat
    ) -> NSSize {
        hostingView.rootView = PanelTooltipContent(text: text)
        hostingView.invalidateIntrinsicContentSize()
        hostingView.layoutSubtreeIfNeeded()

        var size = hostingView.fittingSize
        if size.width > maxWidth {
            hostingView.rootView = PanelTooltipContent(
                text: text,
                wrappedWidth: maxWidth - Spacing.x2 * 2
            )
            hostingView.invalidateIntrinsicContentSize()
            hostingView.layoutSubtreeIfNeeded()
            size = hostingView.fittingSize
        }
        return size
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 10, height: 10)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return panel
    }
}

private struct PanelTooltipContent: View {
    var text: String
    var wrappedWidth: CGFloat? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(text)
            .font(AstryxFont.micro)
            .foregroundStyle(AstryxColor.textPrimary)
            .fixedSize(horizontal: wrappedWidth == nil, vertical: true)
            .frame(width: wrappedWidth, alignment: .leading)
            .padding(.horizontal, Spacing.x2)
            .padding(.vertical, Spacing.x1)
            .background(
                RoundedRectangle(cornerRadius: Radius.element, style: .continuous)
                    .fill(AstryxColor.floatingBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.element, style: .continuous)
                    .strokeBorder(edgeHighlight, lineWidth: 0.5)
            )
    }

    private var edgeHighlight: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.16)
            : Color.black.opacity(0.10)
    }
}

/// AppKit hover tracker using `.activeAlways` so hover feedback and tooltips work
/// in non-activating panels even while WhyText remains inactive in the background,
/// and even over disabled controls. Passes all mouse clicks through (`hitTest` = nil).
struct ActiveAlwaysHoverTracker: NSViewRepresentable {
    var onHoverChange: @MainActor (Bool, NSRect?, NSAppearance?) -> Void

    func makeNSView(context: Context) -> HoverTrackingNSView {
        let view = HoverTrackingNSView()
        view.onHoverChange = onHoverChange
        return view
    }

    func updateNSView(_ nsView: HoverTrackingNSView, context: Context) {
        nsView.onHoverChange = onHoverChange
    }

    final class HoverTrackingNSView: NSView {
        var onHoverChange: (@MainActor (Bool, NSRect?, NSAppearance?) -> Void)?
        private var trackingArea: NSTrackingArea?
        private var isHovering = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            guard let window, window.isVisible, window.alphaValue > 0.05 else { return }
            setHovering(true)
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            setHovering(false)
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil, isHovering {
                isHovering = false
                let callback = onHoverChange
                Task { @MainActor in
                    callback?(false, nil, nil)
                }
            }
        }

        private func setHovering(_ hovering: Bool) {
            guard hovering != isHovering else { return }
            isHovering = hovering
            let rect = hovering ? currentScreenRect() : nil
            let appearance = hovering ? window?.effectiveAppearance : nil
            onHoverChange?(hovering, rect, appearance)
        }

        private func currentScreenRect() -> NSRect? {
            guard let window else { return nil }
            let rectInWindow = convert(bounds, to: nil)
            return window.convertToScreen(rectInWindow)
        }
    }
}

extension View {
    /// Hover tracking backed by `NSTrackingArea(.activeAlways)` so hover feedback works
    /// reliably inside `.nonactivatingPanel` windows even while WhyText stays inactive.
    func onActiveAlwaysHover(_ perform: @escaping @MainActor (Bool) -> Void) -> some View {
        background(
            ActiveAlwaysHoverTracker { hovering, _, _ in
                perform(hovering)
            }
        )
    }
}
