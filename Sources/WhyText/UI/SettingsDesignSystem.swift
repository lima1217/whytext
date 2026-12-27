import SwiftUI
import WhyTextCore

/// Shared layout constants for the settings window.
enum SettingsUI {
    static let sidebarWidth: CGFloat = 212
    static let headerHeight: CGFloat = 52
    static let fieldRadius: CGFloat = Radius.element
    static let fieldBackground = AstryxColor.overlayHover
}

// MARK: - Panes

enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case translation
    case providers
    case memory
    case permissions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: L10n.t("通用")
        case .translation: L10n.t("翻译")
        case .providers: L10n.t("服务商")
        case .memory: L10n.t("阅读记忆")
        case .permissions: L10n.t("权限")
        }
    }

    var subtitle: String {
        switch self {
        case .general: L10n.t("触发方式、界面语言与更新")
        case .translation: L10n.t("译文语言、字号与提示词")
        case .providers: L10n.t("模型连接与 API Key")
        case .memory: L10n.t("最近记录、查词记忆与术语表")
        case .permissions: L10n.t("系统授权与读取诊断")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .translation: "character.bubble.fill"
        case .providers: "server.rack"
        case .memory: "books.vertical.fill"
        case .permissions: "hand.raised.fill"
        }
    }
}

/// A bare glyph in a fixed-width slot, so row titles line up. No colored tile:
/// the page keeps a single accent, which is the selected row itself.
struct PaneIcon: View {
    var pane: SettingsPane
    var size: CGFloat = 22
    var isSelected = false

    var body: some View {
        Image(systemName: pane.symbol)
            .font(.system(size: size * 0.62, weight: .medium))
            .foregroundStyle(isSelected ? Color.white : AstryxColor.textSecondary)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Page scaffolding

/// A settings page: a title bar aligned with the window's traffic lights over a grouped form.
struct SettingsPage<Content: View>: View {
    var pane: SettingsPane
    let content: Content

    init(_ pane: SettingsPane, @ViewBuilder content: () -> Content) {
        self.pane = pane
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.x3) {
                Text(pane.title)
                    .font(AstryxFont.pageTitle)
                    .tracking(TypeRhythm.titleTracking)
                    .foregroundStyle(AstryxColor.textPrimary)
                Text(pane.subtitle)
                    .font(AstryxFont.caption)
                    .foregroundStyle(AstryxColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
            }
            .padding(.horizontal, Spacing.x6)
            .frame(height: SettingsUI.headerHeight)

            Form {
                content
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Row label with an optional secondary line, for use as a `LabeledContent` / `Toggle` label.
struct SettingsRowLabel: View {
    var title: String
    var subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x1) {
            Text(title)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(AstryxFont.caption)
                    .foregroundStyle(AstryxColor.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Shared pieces

/// Setup status: quiet text with a check when done, the accent color when it needs doing.
/// One emphasis color per page, so "ready" never competes with "needs you".
struct SetupStatus: View {
    var text: String
    var ready: Bool

    var body: some View {
        HStack(spacing: Spacing.x1) {
            if ready {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
            } else {
                Circle()
                    .fill(AstryxColor.accent)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(AstryxFont.caption)
        }
        .foregroundStyle(ready ? AstryxColor.textSecondary : AstryxColor.accentText)
        .fixedSize()
    }
}

struct StatusBadge: View {
    var text: String
    var tone: Tone

    var body: some View {
        Label(text, systemImage: tone.icon)
            .font(AstryxFont.microMedium)
            .tracking(TypeRhythm.microTracking)
            .labelStyle(.titleAndIcon)
            .foregroundStyle(tone.color)
            .padding(.horizontal, Spacing.x2)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(tone.mutedFill)
            )
            .fixedSize()
    }
}

struct CaptionText: View {
    var text: String

    var body: some View {
        Text(text)
            .font(AstryxFont.caption)
            .foregroundStyle(AstryxColor.textSecondary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Progressive-disclosure header that previews the current setting even while collapsed.
struct DisclosureSectionHeader: View {
    var title: String
    var subtitle: String? = nil
    var summary: String? = nil
    var summaryTone: Tone = .neutral

    var body: some View {
        HStack(spacing: Spacing.x2) {
            SettingsRowLabel(title, subtitle: subtitle)
            Spacer(minLength: Spacing.x2)
            if let summary, !summary.isEmpty {
                if summaryTone == .danger {
                    StatusBadge(text: summary, tone: .danger)
                } else {
                    Text(summary)
                        .font(AstryxFont.caption)
                        .foregroundStyle(summaryTone == .warning ? AstryxColor.accentText : AstryxColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .monospacedDigit()
                }
            }
        }
        .contentShape(Rectangle())
    }
}

/// Inset well used for monospaced reports and editors inside a form row.
extension View {
    func settingsWell(padding: CGFloat = Spacing.x2_5) -> some View {
        self
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: SettingsUI.fieldRadius, style: .continuous)
                    .fill(SettingsUI.fieldBackground)
            )
            .hairlineBorder(cornerRadius: SettingsUI.fieldRadius)
    }
}
