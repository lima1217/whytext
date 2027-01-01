# Coding standards

Semantic review rubric for UI and copy diffs. Static lint and invariant checks live in automation instead: `scripts/ux-audit.py` (type-scale tokens, color tokens, WCAG 2.1 AA contrast, banned `NSVisualEffectView`/SwiftUI `Material` APIs, typographic style justifications, Foundation formatters, and non-activating panel hover/tooltip invariants) and `WhyTextCoreSmokeTests` (locale key parity and format-specifier parity). Apply every rule below to every changed line of UI code and microcopy; section numbers refer to `docs/design/guidelines.md`.

## Microcopy & Localization

- **Idiomatic L10n**: every locale reads natively and adopts canonical **Apple Localization Glossaries** terminology for macOS system concepts (§1 term table). Add a glossary row before introducing a new system concept.
- **Controlled action vocabulary (one verb per action)**: action labels reuse the canonical verb in the §1 verb table; register any new action category there first. Use neutral, descriptive imperative copy without urgency modifiers.
- **Zero-redundancy microcopy**: every helper or caption string passes the §2 necessity gate — omitting it would block user comprehension. Delete explanatory text redundant with the control's label or visual affordance.
- **Expansion-safe layout**: accommodate worst-case localization string expansion via wrapping or concise rewording; never clip with ellipsis truncation or downscale via `minimumScaleFactor` (§2).

## Interaction & State Coverage

- **Destructive-action confirmation only**: present a modal confirmation alert strictly for irreversible loss of user-authored data (§7). Execute reversible or low-cost actions immediately without confirmation friction.
- **Progressive disclosure with live state summaries**: encapsulate infrequent or power-user settings (prompt templates, raw base URLs/wire protocols, Accessibility diagnostics) inside a `DisclosureGroup` whose header surfaces a compact summary of the active configuration so state stays scannable while collapsed.
- **Exhaustive UI state coverage**: every new view or flow handles empty, loading, error, and missing-TCC-permission states, or documents in the diff why a state is unreachable.
- **Non-activating panel hover & tooltips**: never use SwiftUI `.onHover` in `.nonactivatingPanel` surfaces or shared controls embedded in them — use `onActiveAlwaysHover` / `ActiveAlwaysHoverTracker` (`NSTrackingArea` with `.activeAlways`). Every interactive `.nonactivatingPanel` must set `allowsToolTipsWhenApplicationIsInactive = true`; titlebar accessory icon buttons must use `TitlebarIconButton` + `PanelTooltipController` (never raw `.help(...)`) so hover feedback and tooltips work while the host app stays active and over disabled states.

## Rich Selection & Markdown Pipeline

- **Monotonic rich-selection matching**: changes to `HTMLToMarkdownConverter`, `RichSelectionMatcher`, `SelectionReader`, `ClipboardSelectionFallbackService`, or `MarkdownDisplayNormalizer` must preserve structure monotonicity (links > Markdown list items > paragraph breaks), antisymmetry, and browser-AX drift resilience (flattened inline bullets/numbers, curly vs. straight quotes). Update the fixture matrix in `WhyTextCoreSmokeTests` and the end-to-end `NSPasteboard` → `MarkdownRenderer` contract test in `StateMachineSelfTests.swift` whenever adding a new HTML/Markdown structure or selection heuristic.
- **CSS-aware HTML conversion & link-preserving reconciliation**: `HTMLToMarkdownConverter` must honor inherited inline CSS `white-space` / `white-space-collapse` (preserving literal newlines in `pre-wrap`/`pre-line` prose without emitting code fences) and `display: inline*` / `contents` (suppressing block breaks on inline-styled `<div>` wrappers). Never short-circuit `plainText` paragraph checks merely because HTML contains links or happens to match the total newline count via spurious inline-`<div>` breaks: route HTML/RTF clipboard extraction and AX-to-clipboard upgrades through `RichSelectionMatcher.reconcileWithPlainText` so browsers that omit computed styles (e.g. Firefox) or have minor DOM-vs-text drift (e.g. `<img alt="🚀">`, single-newline `\n> ` quotes) still recover paragraph/line breaks and inline flow without dropping links or overwriting Markdown lists/code fences.
- **Copy & pasteboard structure parity**: every Markdown block or inline decoration rendered in `MarkdownTextView` (headings, lists, blockquotes, code blocks, inline code, links, emphasis) must be exported consistently across all three pasteboard formats (`.string`, semantic UTF-8 `.html`, `.rtf`) in both Copy-button export (`MarkdownRenderer.writeToPasteboard`) and `SelectableMarkdownTextView.copy(_:)` (full and partial selection), without leaking private `WhyText*` attributes into RTF. Update the pasteboard export & HTML round-trip contract matrix in `StateMachineSelfTests.swift` whenever adding a new rendered Markdown construct.

## Persistence Backward Compatibility

- **Non-breaking schema evolution**: changes to `PersistedSettings` (`UserDefaults`), `HistoryCacheKey` (`recent-results.json`), `LookupRecord` (`memory/lookups.jsonl`), or `GlossaryEntry` (`memory/glossary.json`) must decode existing on-disk data without wiping valid user state or misrouting removed variants. Validate per-entry fallback or migration tests in `StateMachineSelfTests.swift` / `WhyTextCoreSmokeTests/main.swift`.

## Traceability

- Control, microcopy, or flow changes update the corresponding verification items in `docs/manual-checklist.md` (and `README.md` / `README.zh-CN.md` when user-facing features or Settings panes change).
- Any design trade-off resolving a guideline-vs.-macOS-HIG conflict is recorded as a dated decision row in `docs/design/guidelines.md` §8.
