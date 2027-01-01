# WhyText

macOS menu bar utility (SwiftUI `MenuBarExtra` + AppKit non-activating `NSPanel`, SwiftPM). `Sources/WhyTextCore` holds pure domain logic and localization tables; `Sources/WhyText` holds the macOS host target and UI.

## Checks & git

- `./scripts/check.sh` — single source of truth for local verification (SwiftPM build, `WhyTextCoreSmokeTests`, `WhyTextStateMachineTests`, `scripts/ux-audit.py`, `scripts/state-audit.py`, `bash -n` + `shellcheck`).
- Local git hooks (`.githooks/pre-commit`, `.githooks/pre-push`): enable with `git config core.hooksPath .githooks`.
- **Before committing UI, microcopy, persistence schema, or multi-file lifecycle/state-machine changes**: dispatch a review pass against `CODING_STANDARDS.md`.
- **After code changes**: once `./scripts/check.sh` passes (and the diff passes review), proactively commit and push.

## Architecture & navigation

- **Vocabulary**: `GLOSSARY.md` — dual-track engineering & UI vocabulary (canonical macOS/AppKit/LLM/HCI terms, UI copy, invariants, `_Avoid_` list).
- **Translation pipeline**: `Sources/WhyText/AppModel.swift` → `Services/TranslationSession.swift` → `Services/PromptRunner.swift` → `Services/LLMClient.swift`.
- **Floating panel, selection HUD & menu bar**: `UI/FloatingPanelView.swift`, `Services/FloatingPanelController.swift`, `Services/SelectionBubbleController.swift`, `UI/MenuBarView.swift`.
- **Settings**: `UI/SettingsDesignSystem.swift` (`SettingsPane`), `UI/SettingsView.swift`, and `UI/*SettingsView.swift` (auto-discovered by `scripts/ux-audit.py`).
- **Persistence stores**: `Stores/SettingsStore.swift` (+ `SettingsStore+PromptDefaults.swift`), `Stores/HistoryStore.swift`, `Stores/ReadingMemoryStore.swift` (runtime data: `~/Library/Application Support/<bundle-id>/recent-results.json` & `memory/`).
- **Tests** (executable SwiftPM targets, not `Tests/`): `Sources/WhyTextCoreSmokeTests/main.swift` and `Sources/WhyText/Utils/StateMachineSelfTests.swift`.

## Interface & localization

- **Before adding or modifying UI layout, styling, or microcopy**, read `docs/design/guidelines.md`: single-accent palette, warm-neutral opaque surfaces, type scale, controlled UI vocabulary, Foundation formatters, and destructive-action confirmation criteria.
- **Localization (`L10n`)**: `zh-Hans` source-string-keyed lookup (`L10n.t("…")`, `L10n.f("…", …)`); keep all four sibling locale tables (`zh-Hant`, `en`, `ja`, `ko`) in `Sources/WhyTextCore/Localization/` in sync (`WhyTextCoreSmokeTests` fails on missing, unused, or mismatched-placeholder keys).
- **Visual verification & previews**: headless snapshots in `Sources/WhyText/Utils/UISnapshotHarness.swift` (env flags and expanded-disclosure option in file header); commit-to-commit visual diff via `scripts/snapshot-at.sh` + `scripts/compare-report.py`; status-item icon preview via `scripts/menubar-icon-preview.sh`.

## Releasing

- Local install to `/Applications/WhyText.app` (preserves TCC grants via stable code-signing identity): `scripts/build-app.sh --install`. When finishing a user-facing fix that the user will test in the running app, commit first and then run `--install` so `/Applications/WhyText.app`'s stamped `WhyTextGitCommit` matches repo `HEAD`.
- GitHub release: `scripts/release.sh` (run with `--dry-run` first; see script header for arguments).
