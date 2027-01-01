import SwiftUI
import WhyTextCore

struct MemorySettingsView: View {
    private enum ExportState {
        case idle
        case failed(String)
    }

    @EnvironmentObject private var appModel: AppModel
    @State private var exportState: ExportState = .idle
    @State private var confirmingClear = false
    @State private var glossaryQuery = ""

    var body: some View {
        SettingsPage(.memory) {
            recentHistorySection
            recordingSection
            glossarySection
        }
    }

    private var hasData: Bool {
        appModel.readingMemory.recordCount > 0 || !appModel.readingMemory.glossary.isEmpty
    }

    private var clearMemoryConfirmationTitle: String {
        let records = appModel.readingMemory.recordCount
        let terms = appModel.readingMemory.glossary.count
        if terms > 0 && records > 0 {
            return L10n.t("清除阅读记忆与术语表？")
        }
        if terms > 0 {
            return L10n.f("清除全部 %@ 条术语？", terms.formatted())
        }
        return L10n.f("清除全部 %@ 条阅读记忆？", records.formatted())
    }

    private var clearMemoryConfirmationMessage: String {
        let records = appModel.readingMemory.recordCount
        let terms = appModel.readingMemory.glossary.count
        if terms > 0 && records > 0 {
            return L10n.f(
                "将永久清除 %1$@ 条查词记录和 %2$@ 条术语，无法恢复。已导出的文件不受影响。",
                records.formatted(),
                terms.formatted()
            )
        }
        return L10n.t("清除后无法恢复。已导出的文件不受影响。")
    }

    // MARK: - Recent history cache

    private var recentHistorySection: some View {
        Section(L10n.t("最近记录")) {
            Toggle(isOn: $appModel.settingsStore.saveHistory) {
                SettingsRowLabel(
                    L10n.t("保存最近的翻译"),
                    subtitle: L10n.t("在菜单栏的「最近」里重新打开，相同原文直接复用结果。")
                )
            }
            .toggleStyle(.switch)

            if !appModel.historyStore.entries.isEmpty {
                LabeledContent(L10n.f("已保存 %@ 条", appModel.historyStore.entries.count.formatted())) {
                    Button(L10n.t("清除记录")) {
                        appModel.clearHistory()
                    }
                }
            }
        }
    }

    // MARK: - Reading memory

    private var recordingSection: some View {
        Section(L10n.t("阅读记忆")) {
            Toggle(isOn: $appModel.settingsStore.saveReadingMemory) {
                SettingsRowLabel(
                    L10n.t("记录查过的词和段落"),
                    subtitle: L10n.t("累计查词次数与来源上下文，重复查词时自动提醒。")
                )
            }
            .toggleStyle(.switch)

            LabeledContent {
                HStack(spacing: Spacing.x2) {
                    Button(L10n.t("导出到文件夹…")) {
                        exportState = .idle
                        appModel.exportReadingMemory { error in
                            exportState = error.map(ExportState.failed) ?? .idle
                        }
                    }
                    .disabled(!hasData)

                    Button(L10n.t("清除阅读记忆…")) {
                        confirmingClear = true
                    }
                    .disabled(!hasData)
                }
            } label: {
                CaptionText(text: L10n.f("已记录 %@ 条，只保存在这台 Mac 上。", appModel.readingMemory.recordCount.formatted()))
            }

            if case .failed(let message) = exportState {
                CaptionText(text: message)
            }
        }
        .confirmationDialog(
            clearMemoryConfirmationTitle,
            isPresented: $confirmingClear
        ) {
            Button(L10n.t("清除"), role: .destructive) {
                appModel.clearReadingMemory()
            }
        } message: {
            Text(clearMemoryConfirmationMessage)
        }
    }

    // MARK: - Glossary

    private var glossarySection: some View {
        let count = appModel.readingMemory.glossary.count
        let headerTitle = count > 0
            ? L10n.f("术语表（%@）", count.formatted())
            : L10n.t("术语表")

        return Section(headerTitle) {
            if appModel.readingMemory.glossary.isEmpty {
                CaptionText(text: L10n.t("在翻译结果上点星标，就能记下这个词的译法；以后翻译到它时会照用。"))
            } else {
                TextField("", text: $glossaryQuery, prompt: Text(L10n.t("搜索术语或译法")))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(L10n.t("搜索术语或译法"))

                let entries = visibleGlossary
                if entries.isEmpty {
                    CaptionText(text: L10n.t("没有匹配的术语。"))
                }
                ForEach(entries) { entry in
                    GlossaryRow(entry: entry)
                }
                CaptionText(text: L10n.t("翻译时，用到的术语会随请求一起发给服务商。"))
            }
        }
    }

    /// Alphabetical by term; filtered by the search text on term or rendering.
    private var visibleGlossary: [GlossaryEntry] {
        let query = glossaryQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return appModel.readingMemory.glossary
            .filter { query.isEmpty || $0.term.localizedCaseInsensitiveContains(query) || $0.rendering.localizedCaseInsensitiveContains(query) }
            .sorted { $0.term.localizedStandardCompare($1.term) == .orderedAscending }
    }
}

private struct GlossaryRow: View {
    @EnvironmentObject private var appModel: AppModel
    let entry: GlossaryEntry

    var body: some View {
        HStack(spacing: Spacing.x2) {
            Text(entry.term)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 150, alignment: .leading)

            TextField(L10n.t("译法"), text: renderingBinding)
                .textFieldStyle(.roundedBorder)

            Text(TranslationLanguage(rawValue: entry.targetLanguage)?.displayName ?? entry.targetLanguage)
                .font(AstryxFont.caption)
                .foregroundStyle(AstryxColor.textSecondary)
                .lineLimit(1)

            Button {
                appModel.readingMemory.removeGlossary(id: entry.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AstryxColor.textSecondary)
                    .frame(width: 24, height: 24)
                    .quietButtonHover(cornerRadius: Radius.inner)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.quietIcon)
            .help(L10n.t("从术语表移除"))
            .accessibilityLabel(L10n.f("从术语表移除 %@", entry.term))
        }
    }

    private var renderingBinding: Binding<String> {
        Binding(
            get: { entry.rendering },
            set: { rendering in
                var updated = entry
                updated.rendering = rendering
                appModel.readingMemory.upsertGlossary(updated)
            }
        )
    }
}
