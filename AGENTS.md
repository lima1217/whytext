# WhyText

macOS menu bar utility (SwiftUI `MenuBarExtra` + AppKit non-activating `NSPanel`, SwiftPM). `Sources/WhyTextCore` holds pure domain logic and localization tables; `Sources/WhyText` holds the macOS host target and UI.

## Checks & git

- `./scripts/check.sh` — single source of truth for local verification (SwiftPM build, `WhyTextCoreSmokeTests`, `WhyTextStateMachineTests`, `scripts/ux-audit.py`, `bash -n` + `shellcheck`).
- Optional pre-commit hook: `git config core.hooksPath .githooks`.
- **After code changes**: once `./scripts/check.sh` passes, proactively commit and push.

## Architecture & vocabulary

- **Vocabulary**: `GLOSSARY.md` — dual-track engineering & UI vocabulary (canonical macOS/AppKit/LLM/HCI terms, UI copy, invariants, and semantic `_Avoid_` list).
- **Translation pipeline**: `Sources/WhyText/AppModel.swift` → `Services/TranslationSession.swift` → `Services/PromptRunner.swift` → `Services/LLMClient.swift`.
- **Non-activating `NSPanel` & selection HUD**: `UI/FloatingPanelView.swift`, `Services/FloatingPanelController.swift`, `Services/SelectionBubbleController.swift`.
- **Settings**: `UI/SettingsDesignSystem.swift` (`SettingsPane`), `UI/SettingsView.swift`, and `UI/*SettingsView.swift` (auto-discovered by `scripts/ux-audit.py`; pane changes also update `docs/manual-checklist.md`).

## Interface & localization

- **Before changing UI or microcopy**, read `docs/design/guidelines.md`: single-accent palette, warm-neutral opaque surfaces (no `NSVisualEffectView` vibrancy), type scale, controlled UI vocabulary, Foundation formatters, and destructive-action confirmation criteria.
- **Localization (`L10n`)**: `zh-Hans` source-string-keyed lookup (`L10n.t("…")`, `L10n.f("…", …)`); add matching entries across all four sibling locale tables (`zh-Hant`, `en`, `ja`, `ko`) in `Sources/WhyTextCore/Localization/`.
- **Visual regression snapshots**: headless snapshot harness renders settings panes, panel states, and selection HUD against an ephemeral `UserDefaults` suite, then exits:
  `WHYTEXT_SNAPSHOT_DIR=/tmp/shots .build/debug/WhyText` — filter flags, readiness handshake (`WHYTEXT_SNAPSHOT_READY=1`), settle delay (`WHYTEXT_SNAPSHOT_SETTLE_MS`), and pseudolocalization live in the header of `Sources/WhyText/Utils/UISnapshotHarness.swift`.
- **Commit-to-commit visual diff**: `scripts/snapshot-at.sh <git-ref> <dir>` captures a baseline revision; assemble a side-by-side comparison PDF with `uv run scripts/compare-report.py spec.json out.pdf`.
- **Status-item template icon (`NSStatusItem`)**: `scripts/menubar-icon-preview.sh out.png [git-ref]` composites it beside macOS system status items.

## Reviewing

- **Review stage only**: apply the semantic review rubric in `CODING_STANDARDS.md` to the diff.

## Releasing

- Local build & install to `/Applications/WhyText.app`: `scripts/build-app.sh --install` (preserves the stable `WhyText Local Code Signing` designated requirement so Accessibility / Screen Recording TCC grants survive rebuilds).
- GitHub release: `scripts/release.sh <version> <build> <changes.md>` — runs local checks, bumps `VERSION`, builds and signs the bundle, diffs the archive against the previous release, and publishes. Run with `--dry-run` first.
