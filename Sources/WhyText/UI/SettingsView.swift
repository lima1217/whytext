import SwiftUI
import WhyTextCore

struct SettingsView: View {
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: $appModel.settingsPane)
                .frame(width: SettingsUI.sidebarWidth)

            Divider()

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Rebuild every page when the interface language changes; child views that
        // only take bindings wouldn't otherwise re-render their own strings.
        .id(appModel.settingsStore.interfaceLanguage)
        .frame(minWidth: 760, idealWidth: 820, minHeight: 520, idealHeight: 600)
        .ignoresSafeArea()
        .tint(AstryxColor.accent)
        .environmentObject(appModel)
    }

    @ViewBuilder
    private var detail: some View {
        switch appModel.settingsPane {
        case .general: GeneralSettingsView(selection: $appModel.settingsPane)
        case .translation: TranslationSettingsView()
        case .providers: ProvidersSettingsView()
        case .memory: MemorySettingsView()
        case .permissions: PermissionsSettingsView()
        }
    }
}

// MARK: - Sidebar

private struct SettingsSidebar: View {
    @EnvironmentObject private var appModel: AppModel
    @Binding var selection: SettingsPane

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Clears the traffic lights; the window uses a full-size content view.
            Color.clear.frame(height: SettingsUI.headerHeight)

            HStack(spacing: Spacing.x2_5) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("WhyText")
                        .font(AstryxFont.bodySemibold)
                        .foregroundStyle(AstryxColor.textPrimary)
                    Text(appModel.updateChecker.currentVersion?.description ?? L10n.t("开发版"))
                        .font(AstryxFont.captionM)
                        .monospacedDigit()
                        .foregroundStyle(AstryxColor.textSecondary)
                }
            }
            .padding(.horizontal, Spacing.x4)
            .padding(.bottom, Spacing.x4)

            VStack(spacing: Spacing.half) {
                ForEach(SettingsPane.allCases) { pane in
                    SidebarRow(
                        pane: pane,
                        isSelected: pane == selection,
                        attention: attention(for: pane),
                        scent: scent(for: pane)
                    ) {
                        selection = pane
                    }
                }
            }
            .padding(.horizontal, Spacing.x2_5)

            Spacer()
        }
        // Flat warm surface: no material, so the sidebar reads the same over any wallpaper.
        .background(AstryxColor.sidebarBackground)
    }

    /// Panes that need the user's attention get a dot in the sidebar.
    private func attention(for pane: SettingsPane) -> Tone? {
        switch pane {
        case .general:
            if appModel.hotKeyIssue?.isBlocking == true || appModel.ocrHotKeyIssue?.isBlocking == true { return .danger }
            if appModel.settingsStore.hotKeyShortcut == nil || appModel.hotKeyIssue != nil || appModel.ocrHotKeyIssue != nil { return .warning }
            if appModel.updateChecker.availableUpdate != nil { return .success }
            return nil
        case .translation:
            let store = appModel.settingsStore
            let valid = store.translatePromptTemplate.contains("{{text}}") && store.explainPromptTemplate.contains("{{text}}")
            return valid ? nil : .danger
        case .providers:
            return appModel.hasUsableProvider ? nil : .warning
        case .permissions:
            return appModel.accessibilityStatus() == .trusted ? nil : .warning
        case .memory:
            return nil
        }
    }

    /// Quiet trailing cue when a pane needs no attention, giving at-a-glance scent.
    private func scent(for pane: SettingsPane) -> String? {
        switch pane {
        case .providers:
            guard appModel.hasUsableProvider,
                  let name = appModel.settingsStore.selectedProvider?.name,
                  !name.isEmpty else { return nil }
            return name
        case .memory:
            let count = appModel.readingMemory.recordCount
            return count > 0 ? count.formatted() : nil
        case .general, .translation, .permissions:
            return nil
        }
    }
}

private struct SidebarRow: View {
    var pane: SettingsPane
    var isSelected: Bool
    var attention: Tone?
    var scent: String?
    var action: () -> Void

    @State private var isHovered = false


    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.x2) {
                PaneIcon(pane: pane, isSelected: isSelected)
                Text(pane.title)
                    .font(AstryxFont.body)
                    .foregroundStyle(isSelected ? Color.white : AstryxColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Spacing.x1)
                if attention != nil {
                    Circle()
                        .fill(isSelected ? Color.white : AstryxColor.accent)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                } else if let scent {
                    Text(scent)
                        .font(AstryxFont.captionM)
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : AstryxColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 74, alignment: .trailing)
                }
            }
            .padding(.horizontal, Spacing.x1_5)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Radius.element - 2, style: .continuous)
                    .fill(isSelected ? AstryxColor.accent : (isHovered ? AstryxColor.overlayHover : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(pane.subtitle)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(attention == nil ? (scent ?? "") : L10n.t("需要处理"))
    }
}
