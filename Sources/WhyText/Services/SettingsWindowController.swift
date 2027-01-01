import AppKit
import SwiftUI
import WhyTextCore

@MainActor
final class SettingsWindowController {
    private enum WindowState {
        case closed
        case open(window: NSWindow, closeObserver: NSObjectProtocol)

        var window: NSWindow? {
            if case .open(let window, _) = self { return window }
            return nil
        }
    }

    private nonisolated(unsafe) var windowState: WindowState = .closed

    deinit {
        if case .open(_, let closeObserver) = windowState {
            NotificationCenter.default.removeObserver(closeObserver)
        }
    }

    private static var title: String { L10n.t("WhyText 设置") }

    /// Re-applies the window title after the interface language changes.
    func refreshTitle() {
        windowState.window?.title = Self.title
    }

    func show<V: View>(@ViewBuilder content: () -> V) {
        let rootView = AnyView(content())

        if let existing = windowState.window {
            (existing.contentView as? NSHostingView<AnyView>)?.rootView = rootView
            Self.showInDock(true)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingView(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = Self.title
        // The sidebar runs to the top edge; each page draws its own title.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentMinSize = NSSize(width: 760, height: 520)
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = hosting
        window.setFrameAutosaveName("WhyText.SettingsWindow.v2")

        let closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self,
                      case .open(let current, let observer) = self.windowState,
                      current === window else { return }
                NotificationCenter.default.removeObserver(observer)
                self.windowState = .closed
                Self.showInDock(false)
            }
        }

        windowState = .open(window: window, closeObserver: closeObserver)

        Self.showInDock(true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// WhyText is a menu bar app with no Dock icon, so once another app covers
    /// Settings there's no way back to it and it looks closed. While Settings is
    /// open, WhyText shows in the Dock and ⌘Tab like a normal app.
    private static func showInDock(_ visible: Bool) {
        let policy: NSApplication.ActivationPolicy = visible ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
    }
}
