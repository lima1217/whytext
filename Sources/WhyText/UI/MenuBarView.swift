import AppKit
import SwiftUI
import WhyTextCore

struct MenuBarView: View {
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        let accessibilityReady = appModel.accessibilityStatus() == .trusted

        Button {
            appModel.openPanelFromMenu()
        } label: {
            Label(L10n.t("翻译选中文本"), systemImage: "text.cursor")
        }

        Button {
            appModel.openManualInput()
        } label: {
            Label(L10n.t("输入文字翻译"), systemImage: "keyboard")
        }

        Button {
            appModel.startScreenTextCapture()
        } label: {
            Label(L10n.t("截图翻译"), systemImage: "text.viewfinder")
        }

        if !appModel.historyStore.entries.isEmpty {
            Menu {
                ForEach(appModel.historyStore.entries.prefix(Self.recentMenuLimit)) { entry in
                    Button {
                        appModel.showHistoryEntry(entry)
                    } label: {
                        Label(Self.menuTitle(for: entry), systemImage: entry.key.action == .translate ? "character.bubble" : "questionmark.circle")
                    }
                }

                Divider()

                Button {
                    appModel.clearHistory()
                } label: {
                    Label(L10n.t("清除最近记录"), systemImage: "trash")
                }
            } label: {
                Label(L10n.t("最近"), systemImage: "clock.arrow.circlepath")
            }
        }

        Divider()

        Toggle(isOn: $appModel.settingsStore.autoPopupOnSelection) {
            Label(L10n.t("显示操作气泡"), systemImage: "text.bubble")
        }

        Toggle(isOn: $appModel.settingsStore.enableTranslationReasoning) {
            Label(L10n.t("翻译推理模式"), systemImage: "brain")
        }

        if appModel.hasUsableProvider {
            Menu {
                ForEach(appModel.settingsStore.providers) { provider in
                    Button {
                        appModel.selectProvider(id: provider.id)
                    } label: {
                        let title = Self.providerMenuLabel(provider)
                        if provider.id == appModel.settingsStore.selectedProviderID {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }

                Divider()

                Button {
                    appModel.openSettingsWindow(pane: .providers)
                } label: {
                    Label(L10n.t("管理服务商"), systemImage: "slider.horizontal.3")
                }
            } label: {
                Label(activeProviderMenuTitle, systemImage: "network")
            }
        } else {
            Button {
                appModel.openSettingsWindow(pane: .providers)
            } label: {
                Label(L10n.t("需要 API Key"), systemImage: "key")
            }
        }

        if !accessibilityReady {
            Button {
                appModel.openSettingsWindow(pane: .permissions)
            } label: {
                Label(L10n.t("需要辅助功能权限"), systemImage: "exclamationmark.shield")
            }
        }

        if appModel.hotKeyIssue != nil || appModel.ocrHotKeyIssue != nil {
            Button {
                appModel.openSettingsWindow(pane: .general)
            } label: {
                Label(L10n.t("快捷键有冲突"), systemImage: "exclamationmark.triangle")
            }
        }

        Divider()

        if let update = appModel.updateChecker.availableUpdate {
            updateMenuItem(update)
        }

        Button {
            appModel.openSettingsWindow()
        } label: {
            Label(L10n.t("设置"), systemImage: "gearshape")
        }
        .keyboardShortcut(",", modifiers: .command)

        Button {
            NSApp.terminate(nil)
        } label: {
            Label(L10n.t("退出"), systemImage: "power")
        }
        .keyboardShortcut("q", modifiers: .command)
    }

    @ViewBuilder
    private func updateMenuItem(_ update: UpdateChecker.AvailableUpdate) -> some View {
        let checker = appModel.updateChecker
        switch checker.installState {
        case .downloading(let fraction):
            Button {} label: {
                Label(L10n.f("正在下载更新（%@）…", fraction.formatted(.percent.precision(.fractionLength(0)))), systemImage: "arrow.down.circle")
            }
            .disabled(true)
        case .installing:
            Button {} label: {
                Label(L10n.t("正在安装更新…"), systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(true)
        case .failed:
            Button {
                checker.openDownloadPage()
            } label: {
                Label(L10n.t("更新失败，打开下载页"), systemImage: "exclamationmark.arrow.circlepath")
            }
        case .idle:
            if checker.canInstallUpdate {
                Button {
                    checker.installUpdate()
                } label: {
                    Label(L10n.f("安装更新 %@", update.version.description), systemImage: "sparkles")
                }
            } else {
                Button {
                    checker.openDownloadPage()
                } label: {
                    Label(L10n.f("下载新版本 %@", update.version.description), systemImage: "sparkles")
                }
            }
        }
    }

    private var activeProviderMenuTitle: String {
        guard let provider = appModel.settingsStore.selectedProvider else {
            return L10n.f("服务商：%@", L10n.t("未配置"))
        }
        let trimmedName = provider.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? L10n.t("未命名") : trimmedName
        return L10n.f("服务商：%@", name)
    }

    private static func providerMenuLabel(_ provider: LLMProvider) -> String {
        MenuBarFormatting.providerLabel(
            name: provider.name,
            model: provider.model,
            untitled: L10n.t("未命名")
        )
    }

    private static let recentMenuLimit = 20

    private static func menuTitle(for entry: HistoryEntry) -> String {
        MenuBarFormatting.historyMenuTitle(
            source: entry.sourceText,
            result: entry.resultText
        )
    }
}
