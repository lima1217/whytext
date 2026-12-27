# Coding standards

Semantic review rubric for UI and copy diffs. Static lint and invariant checks live in automation instead: `scripts/ux-audit.py` (type-scale tokens, color tokens, WCAG 2.1 AA contrast, banned `NSVisualEffectView`/SwiftUI `Material` APIs, typographic style justifications, Foundation formatters) and `WhyTextCoreSmokeTests` (locale key parity and format-specifier parity). Apply every rule below to every changed line of UI code and microcopy; section numbers refer to `docs/design/guidelines.md`.

## Microcopy & Localization

- **Idiomatic L10n**: every locale reads natively and adopts canonical **Apple Localization Glossaries** terminology for macOS system concepts (§1 term table). Add a glossary row before introducing a new system concept.
- **Controlled action vocabulary (one verb per action)**: action labels reuse the canonical verb in the §1 verb table; register any new action category there first. Use neutral, descriptive imperative copy without urgency modifiers.
- **Zero-redundancy microcopy**: every helper or caption string passes the §2 necessity gate — omitting it would block user comprehension. Delete explanatory text redundant with the control's label or visual affordance.
- **Expansion-safe layout**: accommodate worst-case localization string expansion via wrapping or concise rewording; never clip with ellipsis truncation or downscale via `minimumScaleFactor` (§2).

## Interaction & State Coverage

- **Destructive-action confirmation only**: present a modal confirmation alert strictly for irreversible loss of user-authored data (§7). Execute reversible or low-cost actions immediately without confirmation friction.
- **Progressive disclosure with live state summaries**: encapsulate infrequent or power-user settings (prompt templates, raw base URLs/wire protocols, Accessibility diagnostics) inside a `DisclosureGroup` whose header surfaces a compact summary of the active configuration so state stays scannable while collapsed.
- **Exhaustive UI state coverage**: every new view or flow handles empty, loading, error, and missing-TCC-permission states, or documents in the diff why a state is unreachable.

## Traceability

- Control, microcopy, or flow changes update the corresponding verification items in `docs/manual-checklist.md`.
- Any design trade-off resolving a guideline-vs.-macOS-HIG conflict is recorded as a dated decision row in `docs/design/guidelines.md` §8.
