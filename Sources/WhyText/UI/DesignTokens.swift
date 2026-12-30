import AppKit
import SwiftUI

// MARK: - Dynamic color helpers

extension NSColor {
    /// A dynamic `NSColor` that adapts to light and dark appearances on each draw.
    static func dynamic(light: String, dark: String) -> NSColor {
        NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastVibrantDark]) != nil {
                return NSColor(hex: dark)
            }
            return NSColor(hex: light)
        }
    }

    /// Parse a hex string into an opaque or alpha-blended `NSColor`.
    /// Accepts `#RGB`, `#RRGGBB`, or `#RRGGBBAA`. Does not adapt to appearance on its own;
    /// pair with `Color.dynamic(light:dark:)` for automatic light/dark switching.
    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var rgb: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgb)

        let r, g, b, a: CGFloat
        switch cleaned.count {
        case 3: // #RGB → #RRGGBBFF
            r = CGFloat((rgb >> 8 & 0xF) * 17) / 255
            g = CGFloat((rgb >> 4 & 0xF) * 17) / 255
            b = CGFloat((rgb & 0xF) * 17) / 255
            a = 1
        case 6: // #RRGGBB
            r = CGFloat((rgb >> 16) & 0xFF) / 255
            g = CGFloat((rgb >> 8) & 0xFF) / 255
            b = CGFloat(rgb & 0xFF) / 255
            a = 1
        case 8: // #RRGGBBAA
            r = CGFloat((rgb >> 24) & 0xFF) / 255
            g = CGFloat((rgb >> 16) & 0xFF) / 255
            b = CGFloat((rgb >> 8) & 0xFF) / 255
            a = CGFloat(rgb & 0xFF) / 255
        default:
            r = 0; g = 0; b = 0; a = 1
        }

        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

extension Color {
    /// A `Color` that resolves differently in light and dark appearances.
    /// The SwiftUI port of CSS `light-dark()`: the dynamic provider is evaluated on each draw,
    /// so the color tracks `System Settings → Appearance` without a re-launch.
    static func dynamic(light: String, dark: String) -> Color {
        Color(nsColor: NSColor.dynamic(light: light, dark: dark))
    }
}

// MARK: - Semantic colors
// Grays lean warm (R > G > B); see docs/design/guidelines.md §4 for contrast figures.
// Windows and controls keep macOS semantic backgrounds (windowBackgroundColor etc.)
// because those carry vibrancy and automatic light/dark adaptation the hex values can't.

enum AstryxColor {
    // Text
    static let textPrimary = Color.dynamic(light: "#1D1B18", dark: "#F4F1EC")
    static let textSecondary = Color.dynamic(light: "#66625C", dark: "#ADA79F")
    static let textDisabled = Color.dynamic(light: "#A39E96", dark: "#5A5650")

    /// AppKit ink counterparts matching the warm-gray palette for `NSTextView`.
    static let textPrimaryNSColor = NSColor.dynamic(light: "#1D1B18", dark: "#F4F1EC")
    static let textSecondaryNSColor = NSColor.dynamic(light: "#66625C", dark: "#ADA79F")
    static let codeFillNSColor = NSColor.dynamic(light: "#3C28140D", dark: "#FFF5E612")
    static let borderEmphasizedNSColor = NSColor.dynamic(light: "#D3CEC6", dark: "#57534D")

    /// The one emphasis color: 黛绿 (light) / 铜绿 (dark), from the Chinese traditional palette.
    /// Selection, switches, primary buttons, attention dots, active star/pin.
    static let accent = Color.dynamic(light: "#426666", dark: "#549688")
    /// Accent as text on a surface: 天水碧 in dark mode keeps 4.5:1 on form rows,
    /// where 铜绿 drops to 4.2. Same hue family, so it still reads as one color.
    static let accentText = Color.dynamic(light: "#426666", dark: "#5AA4AE")
    /// AppKit counterpart for `NSTextView` links, using the same `accentText` palette.
    static let accentTextNSColor = NSColor.dynamic(light: "#426666", dark: "#5AA4AE")

    /// Settings sidebar: a step warmer and darker than the window, flat (no material).
    static let sidebarBackground = Color.dynamic(light: "#EFECE7", dark: "#262421")

    /// Floating panel and selection bubble: flat and opaque, a touch lighter than the
    /// settings sidebar so content cards still read as wells.
    static let floatingBackground = Color.dynamic(light: "#F4F1EC", dark: "#2A2724")

    // Borders
    static let border = Color.dynamic(light: "#E8E4DE", dark: "#FFFFFF1A")
    static let borderEmphasized = Color.dynamic(light: "#D3CEC6", dark: "#57534D")

    // Overlays / fills
    static let overlayHover = Color.dynamic(light: "#3C28140D", dark: "#FFF5E60D")
    /// Slightly stronger warm plate for titlebar icon buttons over `floatingBackground`.
    static let titlebarHover = Color.dynamic(light: "#3C281417", dark: "#FFF5E61A")
    static let overlayPressed = Color.dynamic(light: "#3C28141A", dark: "#FFF5E61A")
    /// Scroll indicator knob in the result panel (`ThinScroller`).
    static let scrollerKnob = Color.dynamic(light: "#3C281452", dark: "#FFF5E647")

    // Status
    static let success = Color.dynamic(light: "#007004", dark: "#9fe59b")
    static let error = Color.dynamic(light: "#a50c25", dark: "#ffc6c1")
    static let warning = Color.dynamic(light: "#745b00", dark: "#fdcf4f")

    static let successMuted = Color.dynamic(light: "#c5e5c0", dark: "#84C9803D")
    static let errorMuted = Color.dynamic(light: "#facecb", dark: "#ff9e973D")
    static let warningMuted = Color.dynamic(light: "#f8da9d", dark: "#deb4333D")

    // Shadow tint
    static let shadow = Color.dynamic(light: "#0000001A", dark: "#0000004D")

    /// Pure black/white ring — never a tinted neutral (reads as dirt on the edge).
    static let outlineRing = Color.dynamic(light: "#0000001A", dark: "#FFFFFF1A")
    static let outlineRingHover = Color.dynamic(light: "#00000014", dark: "#FFFFFF21")
}

// MARK: - Spacing
// 4px base-unit scale mirroring Astryx `--spacing-*`.

enum Spacing {
    static let zero: CGFloat = 0
    static let half: CGFloat = 2
    static let x1: CGFloat = 4
    static let x1_5: CGFloat = 6
    static let x2: CGFloat = 8
    static let x2_5: CGFloat = 10
    static let x3: CGFloat = 12
    static let x3_5: CGFloat = 14
    static let x4: CGFloat = 16
    static let x5: CGFloat = 20
    static let x6: CGFloat = 24
    static let x7: CGFloat = 28
    static let x8: CGFloat = 32
}

// MARK: - Radius
// Semantic scale: inner → element → container → page. `--radius-full` is expressed
// via `Capsule` rather than a numeric value.

enum Radius {
    static let none: CGFloat = 0
    static let inner: CGFloat = 4
    static let element: CGFloat = 8
    static let container: CGFloat = 12
    /// Card outer radius sized for ~16pt padding + `element` inner (16 + 8 = 24).
    static let card: CGFloat = 24
    static let page: CGFloat = 28

    /// Concentric radius: when a rounded container has padding, inner elements need a
    /// smaller radius to appear concentric with the outer corner. Ported from Astryx Card.
    /// When padding exceeds 24pt, layers read as separate surfaces — pick radii independently.
    static func concentric(outer: CGFloat, padding: CGFloat) -> CGFloat {
        max(0, outer - padding)
    }
}

// MARK: - Typography
// Four-step UI type scale (11 / 12 / 13 / 16 pt); see docs/design/guidelines.md §3.
// Translation / explanation body size stays user-controlled (`translationFontSize`,
// default 15pt); its line-height, heading proximity, and paragraph rhythm live in
// `MarkdownRenderer`.

enum AstryxFont {
    static let micro = Font.system(size: 11)
    static let microMedium = Font.system(size: 11, weight: .medium)
    // Monospaced: diagnostics reports in compact 11pt slots.
    static let microMono = Font.system(size: 11, weight: .regular, design: .monospaced)

    static let caption = Font.system(size: 12)
    static let captionMedium = Font.system(size: 12, weight: .medium)
    // Monospaced: API keys, URLs, model IDs, shortcuts, and prompt editors.
    // Sized one step below 13pt proportional body so monospaced glyphs match visually.
    static let mono = Font.system(size: 12, weight: .regular, design: .monospaced)

    static let body = Font.system(size: 13)
    static let bodyMedium = Font.system(size: 13, weight: .medium)
    static let bodySemibold = Font.system(size: 13, weight: .semibold)

    static let pageTitle = Font.system(size: 16, weight: .semibold)
}

// MARK: - Type rhythm
// Tracking is size-specific: larger headings tighten slightly; small pills open slightly.

enum TypeRhythm {
    /// Page titles tighten slightly so larger glyphs stay cohesive.
    static let titleTracking: CGFloat = -0.25
    /// Compact 11pt badges and pills open slightly for legibility.
    static let microTracking: CGFloat = 0.1
}

// MARK: - Unified semantic tone
// Collapses the three duplicate tone definitions that existed across
// `StatusBadge.Tone`, `ProvidersSettingsView.statusColor`, and FloatingPanel inline colors.

enum Tone {
    case success
    case warning
    case neutral
    case danger

    var color: Color {
        switch self {
        case .success: AstryxColor.success
        case .warning: AstryxColor.warning
        case .neutral: AstryxColor.textSecondary
        case .danger: AstryxColor.error
        }
    }

    var mutedFill: Color {
        switch self {
        case .success: AstryxColor.successMuted
        case .warning: AstryxColor.warningMuted
        case .neutral: AstryxColor.overlayHover
        case .danger: AstryxColor.errorMuted
        }
    }

    var icon: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .neutral: "circle.fill"
        case .danger: "xmark.circle.fill"
        }
    }
}

