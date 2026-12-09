# WhyText

macOS menu bar app (SwiftUI + AppKit, SwiftPM). `Sources/WhyTextCore` holds pure logic and interface strings; `Sources/WhyText` holds the app and UI.

## Checks & git

- `./scripts/check.sh` — single source of truth for local checks (build, `WhyTextCoreSmokeTests`, `WhyTextStateMachineTests`, `scripts/ux-audit.py`, `bash -n` + `shellcheck`).
- Optional fast pre-commit guardrail: `git config core.hooksPath .githooks`.
- **After code changes**: once `./scripts/check.sh` passes, proactively commit and push.

## Where things live

- **Translation pipeline**: `Sources/WhyText/AppModel.swift` → `Services/TranslationSession.swift` → `Services/PromptRunner.swift` → `Services/LLMClient.swift`.
- **Floating panel & bubble**: `UI/FloatingPanelView.swift`, `Services/FloatingPanelController.swift`, `Services/SelectionBubbleController.swift`.
- **Settings**: `UI/SettingsDesignSystem.swift` (`SettingsPane`), `UI/SettingsView.swift`, and `UI/*SettingsView.swift` (auto-discovered by `scripts/ux-audit.py`; pane changes also touch `docs/manual-checklist.md`).

## Interface work

- **Before changing UI or copy**, read `docs/design/guidelines.md`: one accent, warm grays, flat surfaces, type scale, one verb per action, number formatting, when to confirm.
- **Strings**: the key is the Simplified Chinese text itself (`L10n.t("…")`); add the same key to all four tables in `Sources/WhyTextCore/Localization/`.
- **Seeing the UI**: snapshot mode renders settings pages, panel states, and the bubble with throwaway settings, then quits.
  `WHYTEXT_SNAPSHOT_DIR=/tmp/shots .build/debug/WhyText` — filters, `WHYTEXT_SNAPSHOT_READY=1`, `WHYTEXT_SNAPSHOT_SETTLE_MS`, and pseudo-language live in the header of `Sources/WhyText/Utils/UISnapshotHarness.swift`.
- **Before/after for the user**: `scripts/snapshot-at.sh <git-ref> <dir>` captures any commit; compare with `uv run scripts/compare-report.py spec.json out.pdf`.
- **Menu bar icon**: `scripts/menubar-icon-preview.sh out.png [git-ref]` previews it beside system icons.

## Reviewing

- **Review stage only**: apply `CODING_STANDARDS.md` to the diff.

## Releasing

- Local build & replace `/Applications/WhyText.app`: `scripts/build-app.sh --install` (keeps the stable `WhyText Local Code Signing` identity so TCC grants survive).
- GitHub release: `scripts/release.sh <version> <build> <changes.md>` — runs local checks, bumps VERSION, builds, verifies the zip against the previous release, publishes. Try `--dry-run` first.
