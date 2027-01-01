# WhyText Manual QA Checklist

Run through applicable items before installing a local build into `/Applications`.

## Build & Automated Checks

- Run `./scripts/check.sh` (SwiftPM build, `WhyTextCoreSmokeTests`, `WhyTextStateMachineTests`, `ux-audit.py`, shell lint).
- Run `./scripts/build-app.sh` when verifying a signed `.app` bundle.

## Settings Window

- Open Settings: activation policy promotes WhyText into the Dock and ⌘Tab switcher. Focus another app to occlude Settings, then click the Dock icon or ⌘Tab back: Settings resurfaces on the same pane. Close Settings: the Dock icon disappears.
- Open `WhyText -> 设置…`: initial frame is ~820×600, minimum content size is 760×520, with a transparent unified titlebar (`titlebarAppearsTransparent`).
- Sidebar lists 通用, 翻译, 服务商, 阅读记忆, 权限. Icons render as monochrome glyphs in `textSecondary` on an opaque warm-neutral `sidebarBackground` (no `NSVisualEffectView` vibrancy); the selected row uses the accent fill with white glyph and label. Panes without alerts display quiet state summaries (active provider name, memory entry count).
- Sidebar alert dots use the single accent color: 通用 when a shortcut is unset, unavailable, or colliding, or when a release update is available; 翻译 when a prompt template omits `{{text}}`; 服务商 when the active provider has no Keychain API key; 权限 when Accessibility TCC permission is absent. VoiceOver announces 需要处理 on alerted rows.
- First launch with no API key or no Accessibility grant: Settings opens automatically on 通用. The 开始使用 group lists 权限 and 服务商 (plus shortcut status when needed), each deep-linking to its pane. Once all prerequisites are satisfied, it collapses to a single-line reminder naming the active global shortcut.
- Switch macOS preferred language to Japanese and clear preferences (`defaults delete <bundle id>`): on cold start, 母语 defaults to 日本語 and 第二语言 defaults to English.

### 通用（触发方式与更新）

- Record a global shortcut (recorder shows active focus ring while capturing), clear it, and record it again.
- Toggle 选中文本后显示操作气泡 and verify persistence across relaunch.
- Assign ⌘Space: an amber advisory notes macOS system shortcut contention. Assign 截图翻译 to the same chord as the primary shortcut: a red collision error appears, and the status-bar menu displays 快捷键有冲突 (clicking opens Settings on 通用).
- Under 界面语言, cycle through 繁體中文 / English / 日本語 / 한국어 with Settings open: every pane, sidebar row, window title, status-bar menu, and floating panel re-renders live. 跟随系统 resolves to the macOS preferred locale (falling back to English when unsupported).
- In the signed `.app` bundle, toggle 登录时自动启动 (`SMAppService`) and verify WhyText appears under System Settings → General → Login Items.
- Under 更新, click 检查更新 and verify it reports 已是最新版本 (or shows the target release with 安装更新 / 前往下载 when an update exists).

### 翻译（方向、字号与渐进披露）

- Change 母语 / 第二语言 and verify automatic translation-direction routing in the panel follows.
- Adjust 文字大小 and verify both the inline typography sample and `MarkdownRenderer` result text resize proportionally.
- Expand 提示词 (collapsed `DisclosureGroup` by default with 默认 / 已自定义 summary): edit the translation prompt template and run 恢复默认… (requires modal confirmation). Delete `{{text}}` from the template: inline validation shows 缺少 `{{text}}`, 插入 `{{text}}` appears, the sidebar alert dot lights on 翻译, and reopening 翻译 auto-expands 提示词.
- Expand 长文本与传输 (collapsed by default with streaming/limit summary): toggling 流式输出译文, 超长文本自动分段翻译, and 单次字符上限 updates the collapsed header summary and persists.

### 服务商

- Add a provider from a preset template via the button beside the picker (presets surface default model/host cues), switch active provider, and remove the current one: a destructive confirmation alert warns that the Keychain API key will also be deleted.
- With an empty key on DeepSeek or OpenAI, 获取 API Key opens the provider's API console URL. Paste an API key, toggle secret visibility, verify 已保存到钥匙串 appears, then clear it.
- Verify 翻译温度 defaults to 1.0 on DeepSeek and 0.5 on other providers, steps in 0.1 increments across 0.0–1.5, exposes 恢复默认 when customized, and persists per provider profile.
- Verify 连接参数 (display name, Base URL, wire API format) starts collapsed for known presets with the host summary visible, and auto-expands for custom/empty endpoints or Base URL validation failures.
- Run 测试连接: a progress spinner appears while probing, then each diagnostic row reports status plus round-trip latency in ms on success.

### 权限

- Without Accessibility TCC grant, the page shows one primary action, 打开系统设置; once granted, it shows 已授权 with no redundant button. 屏幕与系统录音 reports its TCC status with 打开系统设置 when ungranted. 故障排查 houses 重新打开 WhyText, Bundle ID, bundle path, and 2 秒后读取选中文字 (with 复制诊断结果 copying the full AX diagnostic report).

## Selection HUD (Bubble)

- Both the selection HUD and floating panel use opaque warm-neutral surfaces (no `NSVisualEffectView` vibrancy): drag or position them over high-contrast colorful windows and confirm zero bleed-through.
- Select text: the selection HUD renders as a rounded capsule with a labeled 翻译 action (monochrome outline glyph) sized cleanly for every locale without truncation.
- Confirm the HUD anchors to the Accessibility selection bounds (`AXBoundsForRangeParameterizedAttribute`) when exposed by the host app, falling back to pointer coordinates otherwise. It auto-dismisses on timeout, and pointer hover pauses the timer.
- Click 翻译 to open the panel and translate the selection.
- Morph transition: the floating `NSPanel` expands smoothly from the HUD's frame into its anchored position below the selection while the HUD cross-fades out—no discrete frame jumps.
- Trigger the HUD, let fade-out begin (click elsewhere), and immediately select again: the new HUD cancels dismissal, fades back in, and stays visible.

## Floating Result Panel (`NSPanel`)

- Select text in a native AppKit text view (e.g., TextEdit) and trigger the hotkey; repeat in a browser (WebKit/Chromium).
- Select a web heading followed by a bulleted or numbered list (e.g., docs page `<h2>` + `<ul><li>`) in Chromium/WebKit: confirm the translated result renders proper hanging-indent list items rather than collapsing bullets into a single paragraph.
- Select a multi-paragraph social post that uses `white-space: pre-wrap` and inline `@mention` links (e.g., X/Twitter) in Chromium, WebKit, or Firefox: confirm the translated result preserves all paragraph breaks and keeps `@mention` links inline without spurious line breaks.
- Title bar displays result actions (Star for short terms, Reasoning re-translate, Copy) beside Pin on the trailing edge. Source text, rendered output, loading skeleton, errors, and manual input reside in rounded cards (no nested cards).
- Hovering the trailing title bar buttons while the host app remains active shows a warm rounded hover plate with brighter icon ink and displays a floating tooltip above each button (flipping below near the top screen edge, switching immediately when gliding between sibling buttons, updating live on click, and still explaining disabled states such as 模型正在思考…).
- Translate English text and confirm automatic routing selects 简体中文; translate Chinese text and confirm it selects English.
- Expand 原文 and confirm the panel grows smoothly; collapse it back.
- Submit a multi-turn follow-up question (`Return` sends, `Esc` dismisses); confirm the answer retains prior turns as conversation context and Copy includes follow-up output.
- Verify both the Copy button and manual `⌘C` selection inside the panel write semantic HTML (`<blockquote>`, lists, links, code), RTF, and structured plain text (`> ` blockquotes, blank-line paragraphs) so pasting into Notes/Notion/Pages preserves native quote bars and pasting into Markdown/plain-text apps preserves `> ` markers, and the Copy button crossfades to an accented checkmark briefly on click.
- Click the Reasoning re-translate button (`lightbulb`) on a standard result: confirm it re-translates with reasoning enabled, lights up in the accent color (`lightbulb.fill`) while thinking and once finished, and leaves the global 翻译推理模式 menu toggle unchanged.
- During loading or SSE streaming, the Reasoning and Copy buttons stay adjacent to Pin in a disabled, dimmed state (with Reasoning accented while thinking) and re-enable once generation completes. In manual input or error states, only Pin appears.
- Click outside the panel to dismiss; enable Pin, click outside, and verify the panel stays open.
- Translate identical text twice: the second run resolves from `HistoryStore` cache immediately with 来自最近记录，未重新请求, and 重新生成 bypasses cache.
- Translate input exceeding 4,000 grapheme clusters and confirm concurrent chunks stream in deterministic document order.

### Placement, non-activating focus, and motion

- Select a word mid-paragraph with the cursor elsewhere on screen and press the hotkey: the panel anchors directly below the selection's bounding box, left-aligned with the selection (independent of pointer location), and expands downward without occluding the selected line.
- Select a word near the lower display edge: `ScreenClamp` flips placement above the selection line and grows upward.
- Non-activating focus: after opening, the host application retains key-window focus and active text highlight. Press `Esc` and type immediately—keystrokes go straight into the host document without refocusing. Clicking the follow-up text field activates key input on demand, including CJK IME composition.
- During long SSE streaming responses, the bottom edge tracks smoothly via incremental height expansion without discrete jumps or horizontal text reflow during appear/dismiss (verify at 60 fps if uncertain).
- Drag the panel mid-stream: user-repositioned origin is preserved while subsequent streaming growth continues from the new anchor.
- Press `Esc` and immediately re-trigger the hotkey: the new panel cancels the prior close animation and stays open.
- With Reduce Motion enabled (System Settings → Accessibility → Display), the panel and HUD degrade to opacity fades with instant frame resizing.

## Other Entry Points

- With an empty selection, press the hotkey (or choose 输入文字翻译… in the status-bar menu): the panel focuses an empty input editor. Type text, `⌘↩` translates, `Esc` dismisses.
- Without Accessibility permission, the input view surfaces the 未授权 advisory and 打开系统设置 deep-links to System Settings.
- Trigger 截图翻译 from the status-bar menu (or dedicated hotkey): on first use without Screen Recording TCC grant, the panel offers 打开系统设置. Once granted and relaunched, drag a screen region to run on-device Vision OCR and translate; `Esc` cancels without opening the panel.
- Open 最近 in the status-bar menu (entries preview `source → result`), reopen an entry, and confirm follow-up works. Clear history and confirm the submenu disappears.
- In the status-bar menu, toggle 显示操作气泡 and 翻译推理模式 (verify reasoning mode bypasses standard-mode cache keys), confirm the top-level row reads `服务商：<name>` without model noise, and open the 服务商 submenu to verify model names, quick switching, and 管理服务商. Confirm the Accessibility warning row disappears once granted.
- Disable 保存最近的翻译 under 阅读记忆: existing cache entries remain (已保存 N 条 and 清除记录 stay visible), and repeated lookups bypass cache.

## Reading Memory & Termbase

- Translate a word in TextEdit and another in Safari; open 设置 → 阅读记忆 and confirm the lookup count increments by 2.
- Run 导出到文件夹…: choose a parent directory, confirm Finder reveals `WhyText 阅读记忆` containing `README.md`, `词条/`, and `日志/`. Safari entries record page title and URL; TextEdit entries record window title.
- Look up the same term in a fresh panel session: notice bar shows 第 2 次查这个词. Re-running within the same session does not double-count.
- Re-export into the same parent directory: atomic replace succeeds via the `.whytext-export` sentinel. Create an unrelated folder named `WhyText 阅读记忆` elsewhere and attempt export: refused without modifying user files.
- Disable 记录查过的词和段落, run a lookup, and confirm the count stays constant. 清除阅读记忆… requires modal confirmation (naming both lookup and glossary counts when glossary entries exist) and resets the count to 0.
- Manual input (输入文字翻译…) and 截图翻译 record only `appName` as provenance.
- Host-sentence capture: select a word mid-sentence and export. In TextEdit and Notes, the term file quotes the host sentence with the target term bolded; in Preview PDFs, line-wrapped sentences join cleanly across hard line breaks. Record capture status for Safari, Chrome, and one Electron app (VS Code or Slack).
- Glossary (termbase): translate a single short term (e.g., `moat`). A star toggle appears beside Pin (hidden for long passages and in-flight requests). Star it and confirm 设置 → 阅读记忆 → 术语表 lists it with the first output line as the locked rendering.
- Translate a sentence containing that term: output honors the locked glossary rendering. Edit the rendering in Settings and re-translate the same sentence: cache key invalidates (no 来自最近记录) and output adopts the new rendering. Unstar and re-translate: cache invalidates again.
- With multiple glossary entries: 导出 / 清除 sit above the termbase list; entries sort naturally (case-insensitive, numeric order); search filters by source term or rendering, showing 没有匹配的术语 on zero matches.
- Export with a glossary entry: `术语表.md` includes it and the term file frontmatter sets `in_glossary: true`. 清除阅读记忆… empties both lookup logs and the termbase.
- 权限 → 故障排查 → 2 秒后读取选中文字 on a word in TextEdit reports `sentenceCaptured: true` with `sentencePreview`; on an entire selected sentence it reports `false`.

## In-App Updates

- In-place update (requires an older signed build and a newer GitHub release): 安装更新 x.x.x in the status-bar menu (or 安装更新 under 更新) shows download progress, verifies matching code-signing identity, quits, and relaunches the new version in place. Running from a read-only volume or Gatekeeper App Translocation (`Downloads`) falls back to opening the release download page.

## Failure Modes

- Clear the API Key and trigger translation: the panel displays a structured API-key error with 打开设置 (deep-linking to 服务商), and the status-bar menu shows 需要 API Key in place of the provider name.
- Configure an invalid model identifier and run 服务商 → 测试连接: the 模型 diagnostic row reports unavailable with the provider's error detail.
- Revoke Accessibility TCC permission and trigger translation: app routes cleanly to the no-permission or manual-input fallback without crashing.

## Packaging & Code Signing

- Build with `./scripts/build-app.sh`.
- Verify `codesign --verify --deep --strict --verbose=2 dist/WhyText.app`.
- Install into `/Applications/WhyText.app` only after all checks above pass.
