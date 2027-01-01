import AppKit
import SwiftUI
import WhyTextCore

struct PermissionsSettingsView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var showsTroubleshooting = UISnapshotHarness.expandsDisclosures
    @State private var accessibilityTrusted = false
    @State private var screenRecordingGranted = false

    // Poll: macOS doesn't notify us when the user flips the switch.
    private let permissionPollTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        SettingsPage(.permissions) {
            Section(L10n.t("系统权限")) {
                LabeledContent {
                    if accessibilityTrusted {
                        SetupStatus(text: L10n.t("已授权"), ready: true)
                    } else {
                        Button(L10n.t("打开系统设置")) {
                            appModel.requestAccessibilityPermissionPrompt()
                            appModel.openAccessibilitySettings()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } label: {
                    SettingsRowLabel(
                        L10n.t("辅助功能"),
                        subtitle: accessibilityTrusted
                            ? L10n.t("用来读取你在其他应用里选中的文字。")
                            : L10n.t("用来读取你在其他应用里选中的文字。在「辅助功能」列表里打开 WhyText 的开关即可。")
                    )
                }

                LabeledContent {
                    if screenRecordingGranted {
                        SetupStatus(text: L10n.t("已授权"), ready: true)
                    } else {
                        Button(L10n.t("打开系统设置")) {
                            appModel.openScreenRecordingSettings()
                        }
                    }
                } label: {
                    SettingsRowLabel(
                        L10n.t("屏幕与系统录音"),
                        subtitle: L10n.t("仅在「截图翻译」识别屏幕文字时使用。")
                    )
                }
            }

            diagnosticsSection
        }
        .onAppear { refreshPermissions() }
        .onReceive(permissionPollTimer) { _ in refreshPermissions() }
    }

    private func refreshPermissions() {
        accessibilityTrusted = appModel.accessibilityStatus() == .trusted
        screenRecordingGranted = appModel.screenRecordingAuthorized()
    }

    private var diagnosticsSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showsTroubleshooting) {
                troubleshootingContent
            } label: {
                DisclosureSectionHeader(
                    title: L10n.t("故障排查"),
                    subtitle: L10n.t("无法读取选中文字或授权未生效时使用")
                )
            }
        }
    }

    @ViewBuilder
    private var troubleshootingContent: some View {
        LabeledContent {
            Button(L10n.t("重新打开 WhyText")) {
                appModel.relaunchApp()
            }
        } label: {
            SettingsRowLabel(
                L10n.t("开关已打开，这里仍显示未授权"),
                subtitle: L10n.t("重新打开 WhyText 让授权生效。")
            )
        }

        LabeledContent("Bundle ID") {
            Text(Bundle.main.bundleIdentifier ?? "(unknown)")
                .textSelection(.enabled)
        }

        LabeledContent(L10n.t("路径")) {
            Text(Bundle.main.bundleURL.path)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }

        HStack(spacing: Spacing.x2) {
            Spacer()

            if case .completed(let report, _, _) = appModel.selectionDiagnostics, !report.isEmpty {
                Button(L10n.t("复制诊断结果")) {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(report, forType: .string)
                }
            }

            // Clicking here makes WhyText frontmost, so sampling waits for the user
            // to switch back to the app whose selection fails.
            Button {
                appModel.runSelectionDiagnosticsWithDelay(seconds: 2.0)
            } label: {
                PendingButtonLabel(
                    title: L10n.t("2 秒后读取选中文字"),
                    isPending: isDiagnosticsPending
                )
            }
            .disabled(isDiagnosticsPending)
        }

        switch appModel.selectionDiagnostics {
        case .idle:
            EmptyView()
        case .pending(let message, _):
            ScrollView {
                Text(message)
                    .font(AstryxFont.microMono)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 200)
            .settingsWell(padding: Spacing.x2)
        case .completed(let report, let textPreview, _):
            VStack(alignment: .leading, spacing: Spacing.x2) {
                if !textPreview.isEmpty {
                    Text(L10n.f("选中文本预览：%@", textPreview))
                        .font(AstryxFont.caption)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }

                if !report.isEmpty {
                    ScrollView {
                        Text(report)
                            .font(AstryxFont.microMono)
                            .lineSpacing(2)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 200)
                    .settingsWell(padding: Spacing.x2)
                }
            }
        }
    }

    private var isDiagnosticsPending: Bool {
        if case .pending = appModel.selectionDiagnostics { return true }
        return false
    }
}
