#!/usr/bin/env python3
"""UI audit for WhyText: font sizes per view, styling that needs a reason,
color contrast of the design tokens, number formatting smells, and APIs the
design rules ban (system accent and hues, translucent materials).
Rules and reasons: docs/design/guidelines.md.

Run from the repo root:  python3 scripts/ux-audit.py [--verbose]
Prints a single summary line when clean; prints the full report on violations or --verbose.
Exit code is the number of hard violations (0 = clean).
"""
import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UI = ROOT / "Sources/WhyText"
CORE = ROOT / "Sources/WhyTextCore"

# Views whose fonts are resolved through tokens; map token -> size.
TOKEN_SIZES = {}
tokens_src = (UI / "UI/DesignTokens.swift").read_text()
for name, size in re.findall(r"static let (\w+) = Font\.system\(size: ([\d.]+)", tokens_src):
    TOKEN_SIZES[name] = float(size)
panel_src = (UI / "UI/FloatingPanelView.swift").read_text()
PANEL_SIZES = {n: float(v) for n, v in re.findall(r"static let (\w+FontSize|iconSize): CGFloat = ([\d.]+)", panel_src)}

# A "view" here = one file, which is one screen or one surface in this codebase.
# Auto-discover every `*SettingsView.swift` so new or merged panes never escape audit.
SETTINGS_FILES = sorted(
    {
        "UI/SettingsDesignSystem.swift",
        "UI/SettingsView.swift",
        "UI/HotKeyRecorderView.swift",
        *(str(p.relative_to(UI)) for p in (UI / "UI").glob("*SettingsView.swift")),
    }
)

SURFACES = {
    "Settings (all panes share chrome)": SETTINGS_FILES,
    "Floating panel": ["UI/FloatingPanelView.swift", "UI/DesignControls.swift", "Services/PanelTooltipController.swift"],
    "Selection bubble": ["Services/SelectionBubbleController.swift", "UI/DesignControls.swift"],
}

TEXT_ICON_HINT = re.compile(r"Image\(systemName|chevron|symbol", re.I)


def text_font_sizes(path: Path):
    """Sizes applied to text (icons excluded by a nearby Image(systemName:) heuristic)."""
    sizes = []
    lines = path.read_text().splitlines()
    for i, line in enumerate(lines):
        context = "\n".join(lines[max(0, i - 3): i + 1])
        is_icon = bool(TEXT_ICON_HINT.search(context)) and "Text(" not in context
        for m in re.finditer(r"\.system\(size: ([\w.]+)", line):
            raw = m.group(1)
            val = PANEL_SIZES.get(raw.split(".")[-1]) if not raw[0].isdigit() else float(raw)
            if val is None:
                continue
            sizes.append((val, i + 1, "icon" if is_icon else "text"))
        for m in re.finditer(r"AstryxFont\.(\w+)", line):
            if m.group(1) in TOKEN_SIZES:
                sizes.append((TOKEN_SIZES[m.group(1)], i + 1, "text"))
        if re.search(r"\.font\(\.(body|headline|title\d?|callout|caption2?|footnote|subheadline)\b", line):
            sizes.append((13.0, i + 1, "text"))
    return sizes


def srgb_lum(hex_):
    h = hex_.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))
    a = int(h[6:8], 16) / 255 if len(h) == 8 else 1.0
    return (r, g, b), a


def blend(fg, a, bg):
    return tuple(f * a + b * (1 - a) for f, b in zip(fg, bg))


def lum(rgb):
    def ch(c):
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (ch(c) for c in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(c1, c2):
    l1, l2 = sorted((lum(c1), lum(c2)), reverse=True)
    return (l1 + 0.05) / (l2 + 0.05)


DECL = re.compile(r"\s*(@\w+(\([^)]*\))?\s+)*((public|private|fileprivate|internal|static|final|override|mutating|nonisolated)\s+)*(func|var|let|struct|enum|class|extension|init)\b")


def reason_scope(lines, idx):
    """Lines that may carry a "<Kind>: reason" comment for the hit at lines[idx]: the hit
    line itself (trailing comment), the enclosing declaration down to the hit, and the
    comments directly above that declaration."""
    indent = len(lines[idx]) - len(lines[idx].lstrip())
    start = max(0, idx - 80)
    for j in range(idx - 1, start - 1, -1):
        line = lines[j]
        if line.strip() and len(line) - len(line.lstrip()) < indent and DECL.match(line):
            start = j
            while start > 0 and lines[start - 1].strip().startswith("//"):
                start -= 1
            break
    return lines[start: idx + 1]


def main(verbose: bool = False):
    violations = 0
    report: list[str] = []

    def emit(line: str = ""):
        report.append(line)

    emit("# WhyText UI audit\n")

    emit("## Text font sizes per surface (limit 4)\n")
    for surface, files in SURFACES.items():
        found = {}
        for f in files:
            for size, line, kind in text_font_sizes(UI / f):
                if kind == "text":
                    found.setdefault(size, []).append(f"{Path(f).name}:{line}")
        sizes = sorted(found)
        flag = "OK" if len(sizes) <= 4 else "OVER"
        if flag == "OVER":
            violations += 1
        emit(f"- {surface}: {len(sizes)} sizes {sizes} [{flag}]")
        for s in sizes:
            emit(f"    {s:g}pt: {', '.join(found[s][:6])}{' …' if len(found[s]) > 6 else ''}")
    emit()

    emit("## Styling that needs a written reason\n")
    patterns = {
        "italic": r"\.italic\(|\bitalic\b\)",
        "uppercase": r"uppercased\(\)|textCase\(\.upper",
        "middle dot": r"·",
        "monospaced": r"monospaced|\.monospaced\b|design: \.monospaced",
    }
    allowed_mono = re.compile(r"monospacedDigit|Base URL|baseURL|model|apiKey|API Key|TextEditor|bodyMono|Bundle|report|Diagnostics|path", re.I)
    for name, pat in patterns.items():
        hits = []
        for path in list(UI.rglob("*.swift")) + list(CORE.rglob("*.swift")):
            if "Localization" in str(path) and name == "middle dot":
                continue
            lines = path.read_text().splitlines()
            for i, line in enumerate(lines, 1):
                if line.strip().startswith("//"):
                    continue
                if re.search(pat, line):
                    ctx = reason_scope(lines, i - 1)
                    reason = {"monospaced": "Monospaced:", "italic": "Italic:", "middle dot": "Middle dot:", "uppercase": "Uppercase:"}[name]
                    justified = any(reason in c for c in ctx) or (name == "monospaced" and any(allowed_mono.search(c) for c in ctx))
                    hits.append((path.relative_to(ROOT), i, justified, line.strip()[:90]))
        unjustified = [h for h in hits if not h[2]]  # a "<Kind>: reason" comment in reason_scope justifies a hit
        violations += len(unjustified)
        emit(f"- {name}: {len(hits)} hits, {len(unjustified)} without an obvious reason")
        for p, i, ok, text in hits:
            emit(f"    {'  ' if ok else '! '}{p}:{i}  {text}")
    # Middle dots in user-facing strings
    dots = []
    for path in CORE.glob("Localization/*.swift"):
        for i, line in enumerate(path.read_text().splitlines(), 1):
            if "·" in line:
                dots.append(f"{path.name}:{i}")
    emit(f"- middle dot in strings: {len(dots)} {dots[:8]}")
    violations += len(dots)
    emit()

    emit("## Token contrast (WCAG 2.2: text >= 4.5, large text/icons >= 3)\n")
    colors = dict(re.findall(r'static let (\w+) = Color\.dynamic\(light: "(#\w+)", dark: "#\w+"\)', tokens_src))
    dark = dict(re.findall(r'static let (\w+) = Color\.dynamic\(light: "#\w+", dark: "(#\w+)"\)', tokens_src))
    # macOS windowBackgroundColor (Sonoma): light #ECECEC, dark #1E1E1E; grouped form rows are #FFFFFF / #2A2A2A.
    surfaces = {"light window": "#ECECEC", "light row": "#FFFFFF", "dark window": "#1E1E1E", "dark row": "#2A2A2A"}
    text_tokens = [t for t in ("textPrimary", "textSecondary", "textDisabled", "success", "error", "warning", "accentText") if t in colors]
    for t in text_tokens:
        row = []
        for sname, shex in surfaces.items():
            src = colors[t] if sname.startswith("light") else dark[t]
            fg, a = srgb_lum(src)
            bg, _ = srgb_lum(shex)
            ratio = contrast(blend(fg, a, bg), bg)
            need = 3.0 if t == "textDisabled" else 4.5
            mark = "" if ratio >= need else " !"
            if ratio < need and t != "textDisabled":
                violations += 1
            row.append(f"{sname} {ratio:.2f}{mark}")
        emit(f"- {t}: " + ", ".join(row))
    # Warm-gray check: neutral grays should lean warm (R >= B).
    emit()
    emit("## Gray temperature (R-B > 0 is warm; COOL is a violation)\n")
    for t in ("textPrimary", "textSecondary", "textDisabled", "borderEmphasized", "border", "sidebarBackground", "floatingBackground"):
        for mode, table in (("light", colors), ("dark", dark)):
            if t in table:
                (r, g, b), _ = srgb_lum(table[t])
                d = round((r - b) * 255)
                tag = "warm" if d > 0 else ("neutral" if d == 0 else "COOL")
                if d < 0:
                    violations += 1
                emit(f"- {t} {mode} {table[t]}: R-B={d} {tag}")
    emit()

    emit("## Numbers built by string interpolation (should use a formatter)\n")
    num = re.compile(r'L10n\.f\([^)]*String\((?!localized)[^)]*\)|"\\\(Int\([^)]*\* ?100\)\)%"|"\\\(Int\([^)]*\)\) pt"|String\(format: "%\.')
    for path in UI.rglob("*.swift"):
        for i, line in enumerate(path.read_text().splitlines(), 1):
            # HTTP status codes are identifiers, never grouped; debug logs aren't UI.
            if num.search(line) and "HTTP" not in line and "DebugLog" not in path.read_text().splitlines()[max(0, i - 3)] and "mouseUp" not in line:
                emit(f"  ! {path.relative_to(ROOT)}:{i}  {line.strip()[:100]}")
                violations += 1
    emit()

    emit("## Banned APIs (guidelines §4 one accent, §5 flat surfaces)\n")
    banned = {
        "system accent / hue (use AstryxColor.accent or a token)": re.compile(
            r"Color\.accentColor|controlAccentColor|\.system(Blue|Orange|Pink|Purple|Teal|Indigo|Green|Yellow|Brown|Mint|Cyan)\b"),
        "translucent material (surfaces are flat and opaque)": re.compile(
            r"NSVisualEffectView|VisualEffectView|\.(ultraThin|thin|regular|thick|ultraThick)Material\b"),
    }
    for label, pat in banned.items():
        hits = []
        for path in UI.rglob("*.swift"):
            for i, line in enumerate(path.read_text().splitlines(), 1):
                if not line.strip().startswith("//") and pat.search(line):
                    hits.append(f"{path.relative_to(ROOT)}:{i}  {line.strip()[:90]}")
        violations += len(hits)
        emit(f"- {label}: {len(hits)}")
        for h in hits:
            emit(f"  ! {h}")
    emit()

    emit("## Non-activating panel hover & tooltip invariants\n")
    # SwiftUI's `.onHover` stops firing when WhyText stays inactive (`.nonactivatingPanel`),
    # native tooltips are suppressed unless `allowsToolTipsWhenApplicationIsInactive = true`,
    # and `.help(...)` inside `NSTitlebarAccessoryViewController` fails on inactive/disabled buttons.
    floating_hover_files = [
        "UI/FloatingPanelView.swift",
        "Services/SelectionBubbleController.swift",
        "UI/DesignControls.swift",
        "Services/PanelTooltipController.swift",
    ]
    raw_on_hover_hits = []
    for rel in floating_hover_files:
        path = UI / rel
        for i, line in enumerate(path.read_text().splitlines(), 1):
            if not line.strip().startswith("//") and re.search(r"\.onHover\b", line):
                raw_on_hover_hits.append(f"{path.relative_to(ROOT)}:{i}  {line.strip()[:90]}")
    violations += len(raw_on_hover_hits)
    emit(f"- raw `.onHover` in non-activating panel / shared control files (use `onActiveAlwaysHover`): {len(raw_on_hover_hits)}")
    for h in raw_on_hover_hits:
        emit(f"  ! {h}")

    missing_inactive_tooltips = []
    for path in sorted(UI.rglob("*.swift")):
        src = path.read_text()
        if ".nonactivatingPanel" in src and "ignoresMouseEvents = true" not in src:
            if "allowsToolTipsWhenApplicationIsInactive = true" not in src:
                missing_inactive_tooltips.append(str(path.relative_to(ROOT)))
    violations += len(missing_inactive_tooltips)
    emit(f"- interactive `.nonactivatingPanel` missing `allowsToolTipsWhenApplicationIsInactive = true`: {len(missing_inactive_tooltips)}")
    for h in missing_inactive_tooltips:
        emit(f"  ! {h}")

    titlebar_help_hits = []
    panel_path = UI / "UI/FloatingPanelView.swift"
    panel_lines = panel_path.read_text().splitlines()
    idx = 0
    while idx < len(panel_lines):
        if re.search(r"\bstruct\s+FloatingPanelTitlebarView\b", panel_lines[idx]):
            depth = panel_lines[idx].count("{") - panel_lines[idx].count("}")
            idx += 1
            while idx < len(panel_lines) and depth > 0:
                line = panel_lines[idx]
                depth += line.count("{") - line.count("}")
                if not line.strip().startswith("//") and re.search(r"\.help\(", line):
                    titlebar_help_hits.append(f"{panel_path.relative_to(ROOT)}:{idx + 1}  {line.strip()[:90]}")
                idx += 1
        else:
            idx += 1
    violations += len(titlebar_help_hits)
    emit(f"- raw `.help(...)` in `FloatingPanelTitlebarView` (use `TitlebarIconButton` + `PanelTooltipController`): {len(titlebar_help_hits)}")
    for h in titlebar_help_hits:
        emit(f"  ! {h}")
    emit()

    emit("## SwiftUI Form layout smells\n")
    # Wrapping multiple LabeledContent rows inside one TimelineView in a grouped Form
    # collapses them into a single row and drops native macOS row dividers.
    timeline_hits = []
    for rel in SETTINGS_FILES:
        path = UI / rel
        lines = path.read_text().splitlines()
        i = 0
        while i < len(lines):
            if "TimelineView(" in lines[i]:
                depth = lines[i].count("{") - lines[i].count("}")
                start = i
                labeled = 0
                i += 1
                while i < len(lines) and depth > 0:
                    depth += lines[i].count("{") - lines[i].count("}")
                    if re.search(r"\bLabeledContent\b", lines[i]):
                        labeled += 1
                    i += 1
                if labeled >= 2:
                    timeline_hits.append(f"{path.relative_to(ROOT)}:{start + 1}  TimelineView wraps {labeled} LabeledContent rows")
            else:
                i += 1
    violations += len(timeline_hits)
    emit(f"- TimelineView wrapping multiple Form rows: {len(timeline_hits)}")
    for h in timeline_hits:
        emit(f"  ! {h}")
    emit()
    emit(f"Hard violations: {violations}")
    if verbose or violations > 0:
        print("\n".join(report))
    else:
        print("UI audit: OK (0 hard violations)")
    return violations


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="WhyText UI audit")
    parser.add_argument("-v", "--verbose", action="store_true", help="Print the full audit report even when there are no violations")
    args = parser.parse_args()
    sys.exit(min(main(verbose=args.verbose), 255))
