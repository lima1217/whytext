import SwiftUI
import WhyTextCore

private enum PromptKind: String, CaseIterable, Identifiable {
    case translate
    case explain

    var id: String { rawValue }

    var title: String {
        switch self {
        case .translate: L10n.t("翻译提示词")
        case .explain: L10n.t("解释提示词")
        }
    }
}

struct TranslationSettingsView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var showsPrompts = false
    @State private var selectedPromptKind: PromptKind = .translate
    @State private var showsTransferOptions = false
    @State private var confirmingReset = false

    private static let characterLimitOptions = [2000, 4000, 8000, 12000]

    var body: some View {
        SettingsPage(.translation) {
            directionSection
            typographySection
            promptsDisclosureSection
            transferDisclosureSection
        }
        .onAppear {
            if !translateHasPlaceholder {
                selectedPromptKind = .translate
                showsPrompts = true
            } else if !explainHasPlaceholder {
                selectedPromptKind = .explain
                showsPrompts = true
            }
        }
    }

    // MARK: - Direction

    private var directionSection: some View {
        Section {
            languagePicker(L10n.t("母语"), selection: $appModel.settingsStore.primaryLanguage)
            languagePicker(L10n.t("第二语言"), selection: $appModel.settingsStore.secondaryLanguage)
        } header: {
            Text(L10n.t("翻译方向"))
        } footer: {
            CaptionText(text: L10n.f(
                "「%1$@」的文字译成「%2$@」，其他语言都译成「%1$@」。",
                appModel.settingsStore.primaryLanguage.displayName,
                appModel.settingsStore.secondaryLanguage.displayName
            ))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Typography + live preview

    private var typographySection: some View {
        let previewSize = CGFloat(appModel.settingsStore.translationFontSize)

        return Section(L10n.t("译文外观")) {
            LabeledContent(L10n.t("文字大小")) {
                HStack(spacing: Spacing.x3) {
                    Image(systemName: "textformat.size.smaller")
                        .foregroundStyle(AstryxColor.textSecondary)
                        .accessibilityHidden(true)
                    Slider(value: $appModel.settingsStore.translationFontSize, in: 13...24, step: 1)
                        .frame(width: 200)
                    Image(systemName: "textformat.size.larger")
                        .foregroundStyle(AstryxColor.textSecondary)
                        .accessibilityHidden(true)
                    Text(appModel.settingsStore.translationFontSize.formatted(.number.precision(.fractionLength(0))) + "\u{00A0}pt")
                        .font(AstryxFont.caption)
                        .monospacedDigit()
                        .foregroundStyle(AstryxColor.textSecondary)
                        .frame(width: 42, alignment: .trailing)
                }
            }

            // Live sample rendered with the real panel renderer so users judge exact
            // font size, warm ink, and line rhythm without leaving Settings.
            MarkdownTextView(
                markdown: L10n.t("意外之喜：指偶然发生、结果令人愉快或有益的事情。"),
                fontSize: previewSize
            )
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsWell(padding: Spacing.x3_5)
        }
    }

    // MARK: - Prompts (Progressive Disclosure)

    private var promptsDisclosureSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showsPrompts) {
                VStack(alignment: .leading, spacing: Spacing.x2_5) {
                    Picker(L10n.t("提示词"), selection: $selectedPromptKind) {
                        ForEach(PromptKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    TextEditor(text: activeTemplateBinding)
                        .font(AstryxFont.mono)
                        .lineSpacing(3)
                        .scrollContentBackground(.hidden)
                        .frame(height: 172)
                        .settingsWell(padding: Spacing.x2)

                    HStack(spacing: Spacing.x2) {
                        if !activeHasPlaceholder {
                            StatusBadge(text: L10n.t("缺少 {{text}}"), tone: .danger)
                        } else {
                            CaptionText(text: L10n.t("支持占位符：{{text}} 原文、{{target}} 目标语言。"))
                        }

                        Spacer()

                        if !activeHasPlaceholder {
                            Button(L10n.t("插入 {{text}}")) {
                                insertTextPlaceholder()
                            }
                        }

                        Button(L10n.t("恢复默认…")) {
                            confirmingReset = true
                        }
                        .disabled(activeIsDefault)
                        .confirmationDialog(
                            L10n.f("恢复默认的%@？", selectedPromptKind.title),
                            isPresented: $confirmingReset
                        ) {
                            Button(L10n.t("恢复")) { resetActiveTemplate() }
                        } message: {
                            Text(L10n.t("你改过的内容会被替换，无法撤销。"))
                        }
                    }
                }
                .padding(.top, Spacing.x2)
            } label: {
                DisclosureSectionHeader(
                    title: L10n.t("提示词"),
                    subtitle: L10n.t("自定义翻译与解释的发送指令"),
                    summary: promptSummaryText,
                    summaryTone: promptSummaryTone
                )
            }
        }
    }

    // MARK: - Long text & streaming (Progressive Disclosure)

    private var transferDisclosureSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showsTransferOptions) {
                Toggle(isOn: $appModel.settingsStore.enableStreaming) {
                    SettingsRowLabel(
                        L10n.t("流式输出译文"),
                        subtitle: L10n.t("边生成边显示，减少等待感。")
                    )
                }
                .toggleStyle(.switch)

                Toggle(isOn: $appModel.settingsStore.splitLongInput) {
                    SettingsRowLabel(
                        L10n.t("超长文本自动分段翻译"),
                        subtitle: L10n.t("关闭时超出上限的部分会被截断。")
                    )
                }
                .toggleStyle(.switch)

                Picker(L10n.t("单次字符上限"), selection: $appModel.settingsStore.maxInputCharacters) {
                    ForEach(characterLimitsForPicker, id: \.self) { limit in
                        Text(L10n.f("%@ 字", limit.formatted())).tag(limit)
                    }
                }
            } label: {
                DisclosureSectionHeader(
                    title: L10n.t("长文本与传输"),
                    subtitle: L10n.t("流式输出与超长文本分段方式"),
                    summary: transferSummaryText
                )
            }
        }
    }

    // MARK: - Helpers

    private func languagePicker(_ title: String, selection: Binding<TranslationLanguage>) -> some View {
        Picker(title, selection: selection) {
            ForEach(TranslationLanguage.allCases) { language in
                Text(language.displayName).tag(language)
            }
        }
    }

    private var characterLimitsForPicker: [Int] {
        let current = appModel.settingsStore.maxInputCharacters
        if Self.characterLimitOptions.contains(current) {
            return Self.characterLimitOptions
        }
        return (Self.characterLimitOptions + [current]).sorted()
    }

    private var translateHasPlaceholder: Bool {
        appModel.settingsStore.translatePromptTemplate.contains("{{text}}")
    }

    private var explainHasPlaceholder: Bool {
        appModel.settingsStore.explainPromptTemplate.contains("{{text}}")
    }

    private var promptSummaryText: String {
        if !translateHasPlaceholder || !explainHasPlaceholder {
            return L10n.t("缺少 {{text}}")
        }
        let store = appModel.settingsStore
        let isDefault =
            store.translatePromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            == SettingsStore.defaultTranslatePromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            && store.explainPromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            == SettingsStore.defaultExplainPromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        return isDefault ? L10n.t("默认") : L10n.t("已自定义")
    }

    private var promptSummaryTone: Tone {
        (!translateHasPlaceholder || !explainHasPlaceholder) ? .danger : .neutral
    }

    private var transferSummaryText: String {
        let store = appModel.settingsStore
        let limit = store.maxInputCharacters.formatted()
        if store.enableStreaming {
            return store.splitLongInput
                ? L10n.f("流式输出，超 %@ 字分段", limit)
                : L10n.f("流式输出，超 %@ 字截断", limit)
        }
        return store.splitLongInput
            ? L10n.f("完整输出，超 %@ 字分段", limit)
            : L10n.f("完整输出，超 %@ 字截断", limit)
    }

    private var activeTemplateBinding: Binding<String> {
        switch selectedPromptKind {
        case .translate: $appModel.settingsStore.translatePromptTemplate
        case .explain: $appModel.settingsStore.explainPromptTemplate
        }
    }

    private var activeHasPlaceholder: Bool {
        switch selectedPromptKind {
        case .translate: translateHasPlaceholder
        case .explain: explainHasPlaceholder
        }
    }

    private var activeIsDefault: Bool {
        switch selectedPromptKind {
        case .translate:
            appModel.settingsStore.translatePromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
                == SettingsStore.defaultTranslatePromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        case .explain:
            appModel.settingsStore.explainPromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
                == SettingsStore.defaultExplainPromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func resetActiveTemplate() {
        switch selectedPromptKind {
        case .translate:
            appModel.settingsStore.resetTranslatePromptTemplateToDefault()
        case .explain:
            appModel.settingsStore.resetExplainPromptTemplateToDefault()
        }
    }

    private func insertTextPlaceholder() {
        let token = "{{text}}"
        let current = activeTemplateBinding.wrappedValue
        guard !current.contains(token) else { return }
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        activeTemplateBinding.wrappedValue = trimmed.isEmpty ? token : "\(trimmed)\n\n\(token)"
    }
}
