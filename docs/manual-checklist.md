# WhyText Manual Checklist

Use this checklist before replacing the local app in `/Applications`.

## Build

- Run `swift build --cache-path /tmp/swiftpm-cache`.
- Run `swift run WhyTextCoreSmokeTests --cache-path /tmp/swiftpm-cache`.
- Run `./scripts/build-app.sh` when a packaged app is needed.

## Settings Window

- Open Settings: WhyText appears in the Dock and ⌘Tab. Click another app so it covers Settings, then click the Dock icon or ⌘Tab back: Settings returns on the same page. Close Settings: the Dock icon goes away.
- Open `WhyText -> 设置`. The window opens at about 820×600, can't shrink below 760×520, and has a transparent title bar.
- The sidebar lists 通用, 翻译, 服务商, 阅读记忆, 权限. Icons are bare glyphs in the secondary text color on a flat warm sidebar (no translucency); the selected row is the accent color with a white icon and title. Selecting a row switches the pane, and panes without alerts show quiet cues (current provider name, memory count).
- Sidebar dots are one color (the accent): 通用 when a shortcut is missing, unavailable, may conflict, or an update is available; 翻译 when a template is missing `{{text}}`; 服务商 when the current provider has no API key; 权限 without Accessibility. VoiceOver reads 需要处理 on those rows.
- First launch with no API key or no Accessibility: Settings opens by itself on 通用. The 开始使用 group lists 权限 and 服务商 (plus shortcut status when needed); each row jumps to its page. Once all three are ready, it collapses to a single-line reminder naming the active shortcut.
- Change the macOS language to Japanese and delete the settings (`defaults delete <bundle id>`): on first launch 母语 is 日本語 and 第二语言 is English.

### 通用（触发方式与更新）

- Record a shortcut (the recorder highlights while recording), clear it, then record it again.
- Toggle 选中文本后显示操作气泡 and confirm it persists after reopening settings.
- Set a shortcut to ⌘Space: a yellow note says macOS uses it. Set 截图翻译 to the same combination as the main shortcut: a red note says they're the same, and the menu bar shows 快捷键有冲突, which opens Settings on 通用.
- In 界面语言, switch through 繁體中文 / English / 日本語 / 한국어 with Settings open: every pane, the sidebar, the window title, the menu bar menu, and the panel follow immediately. 跟随系统 matches the macOS language (English if unsupported).
- In the packaged app, toggle 登录时自动启动 and confirm WhyText appears in System Settings → General → Login Items.
- In 更新, click 检查更新 and confirm it reports 已是最新版本 (or the newer version with 安装更新 / 前往下载 when one exists).

### 翻译（方向、字号与高阶披露）

- Change 母语 / 第二语言 and confirm the panel's translation direction follows.
- Change 文字大小 and confirm both the inline preview sample and the result panel text resize.
- Expand 提示词 (collapsed by default with a 默认 / 已自定义 summary): switch between 翻译提示词 and 解释提示词, edit both, then use 恢复默认… (it asks first). Remove `{{text}}` from a template: it shows 缺少 `{{text}}`, 插入 `{{text}}` appears, the sidebar dot shows on 翻译, and reopening 翻译 auto-expands 提示词 on the affected template.
- Expand 长文本与传输 (collapsed by default with a streaming/limit summary): confirm toggling 流式输出译文, 超长文本自动分段翻译, and 单次字符上限 updates the summary and persists.

### 服务商

- Add a provider from a template with the button next to the picker (templates show their default model/endpoint cue), switch provider, and remove the current one: a dialog asks first and says the API key is deleted too.
- With an empty key on DeepSeek or OpenAI, 获取 API Key opens the provider's key page. Paste an API key, show/hide it, and confirm it shows 已保存到钥匙串. Clear it.
- Confirm 翻译温度 defaults to 1.2 on DeepSeek and 0.5 on other providers, adjusts in 0.1 steps from 0.0 to 1.5, shows 恢复默认 when customized, and persists per provider.
- Confirm 连接参数 (name, Base URL, API format) starts collapsed for known presets with the host summary visible, and auto-expands for custom/empty endpoints or Base URL failures.
- Run 测试连接: a spinner shows while testing, then each row reports its result along with latency in ms on success.

### 权限

- Without Accessibility permission the page shows one primary button, 打开系统设置; with it, 已授权 and no button. 屏幕与系统录音 also reports its status with 打开系统设置 when not yet granted. 故障排查 holds 重新打开 WhyText, Bundle ID, path, and 2 秒后读取选中文字, whose report 复制诊断结果 copies.

## Selection Bubble

- The bubble and the result panel are flat and opaque (warm gray, no translucency): move them over a colorful window and confirm nothing shows through.
- Select text: the bubble is a rounded rectangle with labeled 翻译 and 解释 actions (gray outline icons) and sizes to the localized labels in every interface language.
- Confirm the bubble appears near the selection when the app provides selection bounds, and still appears near the mouse as fallback. It auto-dismisses, and hovering pauses dismissal.
- Click 翻译 and confirm the panel opens in translate mode; click 解释 and confirm explain mode and the explain prompt are used.
- The panel grows out of the bubble: it starts where the bubble was and glides to its place below the selection while the bubble fades. Nothing pops or jumps.
- Show the bubble, let it start fading (click elsewhere), and select again right away: the new bubble fades back in and stays.

## Result Panel

- Select text in a native text editor and trigger the shortcut; repeat in a browser.
- The title bar shows a segmented 翻译 / 解释 control, the target language as a chip, and loading or failure as badges. Source text, result, loading skeleton, errors, and manual input sit in rounded cards.
- Translate English text and confirm the chip shows 简体中文; translate Chinese text and confirm English.
- Pick another language from the target-language chip and confirm it retranslates.
- Switch 翻译 / 解释 and confirm it reruns on the same selection.
- Expand 原文 and confirm the panel grows; collapse it again.
- Ask a follow-up question (Return sends, Esc closes the panel); confirm the answer uses the earlier result as context and copy includes it.
- Confirm the copy button copies rich text (bold/headings/lists) into Notes/Pages, with plain-text fallback.
- While a translation is loading or streaming, the copy button stays next to the pin, dimmed and unclickable; it becomes clickable once the result finishes.
- Click outside the panel and confirm it closes; pin it, click outside, and confirm it stays open.
- Translate the same text twice; the second time shows 来自最近记录，未重新请求 instantly, and 重新生成 requests again.
- Translate text longer than 4000 characters and confirm chunks appear in order.

### Placement, focus, and motion

- Select a word mid-paragraph and press the shortcut with the mouse elsewhere on screen: the panel opens just below the selected line, left-aligned with the selection, regardless of where the mouse is. As the answer streams in, it grows downward and never covers the selected line.
- Select a word near the bottom of the screen: the panel opens above the line and grows upward.
- After the panel opens, the source app keeps its focus: its window still looks active and the selection stays highlighted. Press Esc, then type: the text goes into the document without clicking it first. Clicking into the follow-up field still lets you type (including with a Chinese/Japanese input method).
- Watch a long streaming answer: the bottom edge glides as it grows instead of jumping in steps, and text doesn't rewrap while the panel appears or closes. Record at 60fps and step through if unsure.
- Drag the panel somewhere else while an answer is still streaming: it stays where you put it and keeps growing from there.
- Press Esc and the shortcut again immediately (within a fraction of a second): the new panel opens and stays open.
- With Reduce Motion on (System Settings → Accessibility → Display), the panel and bubble only fade, and resizes are instant.

## Other Entry Points

- With nothing selected, press the shortcut (or choose 输入文字翻译 in the menu bar): the panel shows a text box with the cursor in it. Type, ⌘↩ translates, 解释 explains, Esc closes.
- Without Accessibility permission, the text box shows the 未授权 hint and 打开系统设置 opens System Settings.
- Use 截图翻译 from the menu bar (and the shortcut, if set): the first time, the Screen Recording prompt appears and the panel offers 打开系统设置. After granting and relaunching, drag a region with text and confirm it's recognized and translated; Esc cancels without opening the panel.
- Open 最近 in the menu bar (entries preview `source → result`), pick an entry, and confirm the panel shows it and accepts a follow-up. Clear it and confirm the menu disappears.
- In the menu bar, toggle 显示操作气泡 and 翻译推理模式 (confirm translations use reasoning mode and bypass standard-mode cached history), confirm the top-level row shows `服务商：<name>` without the model, and open the 服务商 submenu to verify each provider's model name, quick provider switching, and 管理服务商. Also confirm no Accessibility status row appears once Accessibility is granted.
- Turn off 保存最近的翻译和解释 in 阅读记忆: existing records stay (已保存 N 条 and 清除记录 remain), and repeated text is requested again.

## Reading Memory

- Select a word in TextEdit and translate it; in Safari, select a word and translate it. Open 设置 → 阅读记忆 and confirm the count went up by 2.
- 导出到文件夹…: pick a folder, confirm Finder opens WhyText 阅读记忆 with README.md, 词条/ and 日志/. The Safari term file shows the page title and address; the TextEdit one shows the window title.
- Look up the same word again from a new panel: the panel shows 第 2 次查这个词. Switching 翻译/解释 in the same panel does not raise the number.
- Export again into the same parent: the folder is replaced. Create an unrelated folder named WhyText 阅读记忆 elsewhere and export there: the export is refused and the folder is untouched.
- Turn off 记录查过的词和段落, translate something, and confirm the count doesn't change. 清除阅读记忆… asks first (the title includes the count), then the count drops to 0.
- Typed text (输入文字翻译) and 截图翻译 are recorded with only the app name.
- Sentence capture: select one word mid-sentence and export. In TextEdit and Notes the term file quotes the full sentence with the word in bold; in a PDF in Preview the quoted sentence spans the wrapped lines. Note the result for Safari, Chrome, and one Electron app (VS Code or Slack).
- Glossary: translate a single word (e.g. moat). A star appears next to the pin; it doesn't appear for explanations, long passages, or while loading. Star it and confirm 设置 → 阅读记忆 → 术语表 lists it with the result's first line as the rendering.
- Translate a sentence containing that word: the translation uses the glossary rendering. Change the rendering in Settings and translate the same sentence again: it is requested again (no 来自最近记录) and uses the new rendering. Unstar it and translate again: requested again.
- With several glossary entries: 导出 / 清除 sit above the glossary; the list is alphabetical (case-insensitive, numbers in natural order); typing in the search field filters by term or rendering, and a search with no hits says 没有匹配的术语。
- Export with a glossary entry: 术语表.md lists it, and the term's file says in_glossary: true. 清除阅读记忆… also empties the glossary.
- 权限 → 故障排查 → 2 秒后读取选中文字 on a word in TextEdit shows sentenceCaptured: true and a sentencePreview; on a whole selected sentence it shows false.

## Updates

- One-click update (needs an older installed version and a newer release): 安装更新 x.x.x in the menu bar (or 安装更新 in 更新) shows download progress, then WhyText quits and reopens as the new version from the same location. A copy run from a read-only folder or Downloads (translocated) offers the download page instead.

## Failure Cases

- Remove API Key and trigger translation. The panel should show a clear API Key error with 打开设置, which opens Settings on 服务商. The menu bar shows 需要 API Key instead of the provider name.
- Use an invalid model and run 服务商 → 测试连接. The 模型 row should show unavailable with a useful message.
- Revoke Accessibility permission and trigger translation. The app should show the no-permission or no-selection path without crashing.

## Packaging

- Build with `./scripts/build-app.sh`.
- Verify `codesign --verify --deep --strict --verbose=2 dist/WhyText.app`.
- Replace `/Applications/WhyText.app` only after the checks above pass.
