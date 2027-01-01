# Coding standards

Semantic review rubric for UI, copy, persistence, and lifecycle diffs. Static lint and invariant checks live in automation instead: `scripts/ux-audit.py` (type-scale tokens, color tokens, WCAG 2.1 AA contrast, banned `NSVisualEffectView`/SwiftUI `Material` APIs, typographic style justifications, Foundation formatters, and non-activating panel hover/tooltip invariants), `scripts/state-audit.py` (uncancellable `asyncAfter` closures and unjustified `didSet` observers), and `WhyTextCoreSmokeTests` (locale key parity and format-specifier parity). Apply every rule below to every changed line in scope; section numbers refer to `docs/design/guidelines.md`.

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
- **Floating panel sizing & placement**: changes to `PanelPlacement`, `FloatingPanelController`, `FloatingPanelView`, or `MarkdownTextView` sizing must verify cramped-edge anchors (`.down`, `.up`, and post-drag `moved`), streaming `onFinished` height settle (reclaiming transient streaming chrome with zero scroll when below `maxHeight`), and `UISnapshotHarness` pre-layout `fittingSize` renders.

## Rich Selection & Markdown Pipeline

- **Monotonic rich-selection matching**: changes to `HTMLToMarkdownConverter`, `RichSelectionMatcher`, `SelectionReader`, `ClipboardSelectionFallbackService`, or `MarkdownDisplayNormalizer` must preserve structure monotonicity (links > Markdown list items > paragraph breaks), antisymmetry, and browser-AX drift resilience (flattened inline bullets/numbers, curly vs. straight quotes). Update the fixture matrix in `WhyTextCoreSmokeTests` and the end-to-end `NSPasteboard` → `MarkdownRenderer` contract test in `StateMachineSelfTests.swift` whenever adding a new HTML/Markdown structure or selection heuristic.
- **CSS-aware HTML conversion & link-preserving reconciliation**: route HTML/RTF clipboard extraction and AX-to-clipboard upgrades through `RichSelectionMatcher.reconcileWithPlainText` so browsers omitting computed CSS (`white-space`, `display: inline*`) or exhibiting minor DOM-vs-text drift still recover paragraph/line breaks without dropping links or overwriting Markdown lists/code fences; add a regression fixture to `WhyTextCoreSmokeTests` whenever changing selection heuristics.
- **Copy & pasteboard structure parity**: every Markdown block or inline style rendered in `MarkdownTextView` must stay consistent across `.string`, semantic UTF-8 `.html`, and `.rtf` in both Copy-button export (`MarkdownRenderer.writeToPasteboard`) and `SelectableMarkdownTextView.copy(_:)`, with coverage in the pasteboard export & HTML round-trip contract in `StateMachineSelfTests.swift`.

## Persistence Backward Compatibility

- **Non-breaking schema evolution**: changes to `PersistedSettings` (`UserDefaults`), `HistoryCacheKey` (`recent-results.json`), `LookupRecord` (`memory/lookups.jsonl`), or `GlossaryEntry` (`memory/glossary.json`) must decode existing on-disk data without wiping valid user state or misrouting removed variants. Validate per-entry fallback or migration tests in `StateMachineSelfTests.swift` / `WhyTextCoreSmokeTests/main.swift`.

## Lifecycle & State Modeling

- **Explicit tagged states**: model async, window, request, and retry lifecycles with tagged enums rather than sibling booleans, optionals, or sentinel values (`""`, `0`, `[]`). Keep cancellation distinct from empty success.
- **Preserve prior data across transient re-checks**: when folding status and payload into one enum, decide explicitly whether transitional/error states (e.g. `.checking`, `.failed`) keep the last valid value (e.g. a previously discovered update) instead of wiping it. If a transitional state exposes prior payload data, guard or disable mutating actions during the transition and re-read current state after `await` rather than writing back a stale pre-`await` snapshot.
- **No dead shims or duplicated busy checks**: delete zero-caller compatibility computed properties after migrating callers, and reuse model predicates (e.g. `isInstalling`) instead of re-deriving them in views.
- **Symmetric generation guards**: every external close/dismiss path (e.g. `windowWillClose`) must bump the presentation/run generation just like programmatic close/cancel so late animation completions stay inert.
- **Test changed transitions**: every new or refactored lifecycle adds deterministic transition assertions to `StateMachineSelfTests.swift` (or `WhyTextCoreSmokeTests/main.swift` for pure core machines).

## Traceability

- Control, microcopy, or flow changes update the corresponding verification items in `docs/manual-checklist.md` (and `README.md` / `README.zh-CN.md` when user-facing features or Settings panes change).
- Any design trade-off resolving a guideline-vs.-macOS-HIG conflict is recorded as a dated decision row in `docs/design/guidelines.md` §8.
