import AppKit
import SwiftUI
import WhyTextCore

struct GeneralSettingsView: View {
    @EnvironmentObject private var appModel: AppModel
    @Binding var selection: SettingsPane
    @State private var launchAtLoginState = LaunchAtLogin.state
    @State private var launchAtLoginError: String?

    var body: some View {
        SettingsPage(.general) {
            readinessSection
            triggersSection
            appSection
            updatesSection
        }
        // The user can flip login items in System Settings while we're open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLoginState = LaunchAtLogin.state
        }
    }

    // MARK: - Getting started (collapses to one line once ready)

    private var readinessSection: some View {
        let accessibilityReady = appModel.accessibilityStatus() == .trusted
        let providerReady = appModel.hasUsableProvider
        let shortcut = appModel.settingsStore.hotKeyShortcut
        let hotKeyReady = shortcut != nil && appModel.hotKeyIssue == nil
        let allReady = accessibilityReady && providerReady && hotKeyReady

        return Section {
            if allReady, let shortcut {
                HStack(spacing: Spacing.x2) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AstryxColor.accent)
                        .accessibilityHidden(true)
                    Text(L10n.f("已就绪：在任意应用里选中文字，按 %@ 即可翻译。", shortcut.displayString))
                        .font(AstryxFont.body)
                        .foregroundStyle(AstryxColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            } else {
                overviewRow(
                    .permissions,
                    text: accessibilityReady ? L10n.t("已授权") : L10n.t("需要授权"),
                    ready: accessibilityReady
                )
                overviewRow(
                    .providers,
                    text: providerReady ? (appModel.settingsStore.selectedProvider?.name ?? "") : L10n.t("需要 API Key"),
                    ready: providerReady
                )
                if !hotKeyReady {
                    LabeledContent(L10n.t("翻译选中文本")) {
                        SetupStatus(
                            text: appModel.hotKeyIssue?.isBlocking == true
                                ? L10n.t("快捷键不可用")
                                : (appModel.hotKeyIssue != nil ? L10n.t("快捷键可能冲突") : L10n.t("未设置快捷键")),
                            ready: false
                        )
                    }
                }
            }
        } header: {
            if !allReady {
                Text(L10n.t("开始使用"))
            }
        }
    }

    private func overviewRow(_ pane: SettingsPane, text: String, ready: Bool) -> some View {
        Button {
            selection = pane
        } label: {
            HStack(spacing: Spacing.x2_5) {
                PaneIcon(pane: pane, size: 20)
                Text(pane.title)
                    .foregroundStyle(AstryxColor.textPrimary)
                Spacer()
                SetupStatus(text: text, ready: ready)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AstryxColor.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Triggers & shortcuts

    private var triggersSection: some View {
        Section(L10n.t("触发方式")) {
            Toggle(isOn: $appModel.settingsStore.autoPopupOnSelection) {
                SettingsRowLabel(
                    L10n.t("选中文本后显示操作气泡"),
                    subtitle: L10n.t("拖选或双击文字后在旁边弹出翻译按钮。")
                )
            }
            .toggleStyle(.switch)

            LabeledContent(L10n.t("翻译选中文本")) {
                HotKeyRecorderView(shortcut: $appModel.settingsStore.hotKeyShortcut)
            }
            HotKeyIssueRow(issue: appModel.hotKeyIssue)

            LabeledContent(L10n.t("截图翻译")) {
                HotKeyRecorderView(shortcut: $appModel.settingsStore.ocrHotKeyShortcut)
            }
            HotKeyIssueRow(issue: appModel.ocrHotKeyIssue)
        }
    }

    // MARK: - Language & startup

    private var appSection: some View {
        Section(L10n.t("常规")) {
            Picker(L10n.t("界面语言"), selection: $appModel.settingsStore.interfaceLanguage) {
                ForEach(InterfaceLanguage.allCases) { language in
                    Text(language.displayName).tag(language)
                }
            }

            Toggle(L10n.t("登录时自动启动"), isOn: launchAtLoginBinding)
                .toggleStyle(.switch)
                .disabled(launchAtLoginState == .unavailable)

            switch launchAtLoginState {
            case .requiresApproval:
                HStack(spacing: Spacing.x2) {
                    CaptionText(text: L10n.t("已在系统设置的「登录项」里被关闭，需要在那里重新允许。"))
                    Spacer()
                    Button(L10n.t("打开系统设置")) {
                        LaunchAtLogin.openSystemSettings()
                    }
                }
            case .unavailable:
                CaptionText(text: L10n.t("把 WhyText 移到「应用程序」文件夹后可用。"))
            case .enabled, .disabled:
                EmptyView()
            }

            if let launchAtLoginError {
                CaptionText(text: launchAtLoginError)
            }
        }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLoginState == .enabled || launchAtLoginState == .requiresApproval },
            set: { enabled in
                do {
                    try LaunchAtLogin.setEnabled(enabled)
                    launchAtLoginError = nil
                } catch {
                    launchAtLoginError = L10n.f("设置失败：%@", error.localizedDescription)
                }
                launchAtLoginState = LaunchAtLogin.state
            }
        )
    }

    // MARK: - Updates

    private var updatesSection: some View {
        let checker = appModel.updateChecker

        return Section(L10n.t("更新")) {
            LabeledContent {
                Button {
                    Task { await checker.check() }
                } label: {
                    PendingButtonLabel(
                        title: L10n.t("检查更新"),
                        pendingTitle: L10n.t("检查中…"),
                        isPending: checker.isChecking
                    )
                }
                .disabled(checker.isChecking)
            } label: {
                SettingsRowLabel(
                    L10n.f("当前版本 %@", checker.currentVersion?.description ?? L10n.t("开发版")),
                    subtitle: updateStatusText(checker)
                )
            }

            if case .updateAvailable(let update, _, let installState) = checker.state {
                LabeledContent {
                    HStack(spacing: Spacing.x2) {
                        Button(checker.canInstallUpdate ? L10n.t("查看更新内容") : L10n.t("前往下载")) {
                            checker.openDownloadPage()
                        }
                        if checker.canInstallUpdate {
                            Button(L10n.t("安装更新")) {
                                checker.installUpdate()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(installState != .idle && !isFailed(installState))
                        }
                    }
                } label: {
                    Label {
                        Text(L10n.f("发现新版本 %@", update.version.description))
                            .font(AstryxFont.bodyMedium)
                    } icon: {
                        Image(systemName: "sparkles")
                            .foregroundStyle(AstryxColor.accent)
                    }
                }
            }

            Toggle(L10n.t("每天自动检查更新"), isOn: $appModel.settingsStore.autoCheckForUpdates)
                .toggleStyle(.switch)
        }
    }

    private func isFailed(_ state: UpdateChecker.InstallState) -> Bool {
        if case .failed = state { return true }
        return false
    }

    private func updateStatusText(_ checker: UpdateChecker) -> String? {
        switch checker.state {
        case .idle, .checking:
            return nil
        case .upToDate:
            return L10n.t("已是最新版本")
        case .failed(let message):
            return L10n.f("检查失败：%@", message)
        case .updateAvailable(_, _, let installState):
            switch installState {
            case .downloading(let fraction):
                return L10n.f("正在下载更新（%@）…", fraction.formatted(.percent.precision(.fractionLength(0))))
            case .installing:
                return L10n.t("正在安装更新…")
            case .failed(let message):
                return L10n.f("更新失败：%@", message)
            case .idle:
                return nil
            }
        }
    }
}

private struct HotKeyIssueRow: View {
    var issue: HotKeyIssue?

    var body: some View {
        if let issue {
            let tone: Tone = issue.isBlocking ? .danger : .warning
            HStack(alignment: .firstTextBaseline, spacing: Spacing.x2) {
                Image(systemName: tone.icon)
                    .foregroundStyle(tone.color)
                    .accessibilityHidden(true)
                Text(issue.message)
                    .font(AstryxFont.caption)
                    .foregroundStyle(AstryxColor.textPrimary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }
}
