import AppKit
import SwiftUI
import WhyTextCore

struct HotKeyRecorderView: View {
    private enum RecordingState {
        case idle
        case recording

        var isRecording: Bool { self == .recording }
    }

    @Binding var shortcut: KeyboardShortcut?
    @State private var recordingState: RecordingState = .idle

    var body: some View {
        let isRecording = recordingState.isRecording
        HStack(spacing: Spacing.x2) {
            // Monospaced: shortcut keycaps read cleanly with uniform glyph width.
            Text(isRecording ? L10n.t("按键中…") : (shortcut?.displayString ?? L10n.t("未设置")))
                .font(AstryxFont.mono)
                .foregroundStyle(shortcut == nil || isRecording ? AstryxColor.textSecondary : AstryxColor.textPrimary)
                .padding(.horizontal, Spacing.x2_5)
                .padding(.vertical, Spacing.x1)
                .frame(minWidth: 120)
                .background(
                    RoundedRectangle(cornerRadius: Radius.element - 2, style: .continuous)
                        .fill(SettingsUI.fieldBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.element - 2, style: .continuous)
                        .strokeBorder(isRecording ? AstryxColor.accent : AstryxColor.border, lineWidth: isRecording ? 1.5 : 0.5)
                )
                .animation(.easeOut(duration: 0.15), value: isRecording)
                .accessibilityLabel(L10n.t("当前快捷键"))
                .accessibilityValue(shortcut?.displayString ?? L10n.t("未设置"))

            Button(isRecording ? L10n.t("取消") : L10n.t("录制")) {
                recordingState = isRecording ? .idle : .recording
            }
            .accessibilityLabel(isRecording ? L10n.t("正在录制快捷键，请按下组合键，按 Esc 取消") : L10n.t("录制快捷键"))

            Button {
                shortcut = nil
                recordingState = .idle
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AstryxColor.textSecondary)
                    .frame(width: 24, height: 24)
                    .quietButtonHover(cornerRadius: Radius.inner)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.quietIcon)
            .help(L10n.t("清除"))
            .disabled(shortcut == nil)
            .opacity(shortcut == nil ? 0.4 : 1)
            .accessibilityLabel(L10n.t("清除快捷键"))
        }
        .background {
            if isRecording {
                KeyCaptureView { captured in
                    shortcut = captured
                    recordingState = .idle
                } onCancel: {
                    recordingState = .idle
                }
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct KeyCaptureView: NSViewRepresentable {
    var onCapture: (KeyboardShortcut) -> Void
    var onCancel: () -> Void

    init(onCapture: @escaping (KeyboardShortcut) -> Void, onCancel: @escaping () -> Void) {
        self.onCapture = onCapture
        self.onCancel = onCancel
    }

    func makeNSView(context: Context) -> KeyCaptureNSView {
        let view = KeyCaptureNSView()
        view.onCapture = onCapture
        view.onCancel = onCancel
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
        return view
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        DispatchQueue.main.async {
            nsView.window?.makeFirstResponder(nsView)
        }
    }
}

private final class KeyCaptureNSView: NSView {
    var onCapture: ((KeyboardShortcut) -> Void)?
    var onCancel: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result {
            DispatchQueue.main.async { [weak self] in
                self?.onCancel?()
            }
        }
        return result
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

        if event.keyCode == 53 {
            onCancel?()
            return
        }

        if flags.isEmpty {
            // Avoid registering plain keys as global hotkeys.
            NSSound.beep()
            return
        }

        let shortcut = KeyboardShortcut(
            keyCode: UInt32(event.keyCode),
            modifierFlagsRaw: flags.rawValue
        )
        onCapture?(shortcut)
    }
}
