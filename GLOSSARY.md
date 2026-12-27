# Glossary

WhyText 双轨术语对齐表，用于对齐**人类发给 Agent 的中文提示词**、**模型/代码里的标准英文工程术语**以及**桌面端 UI 文案**：

- **Engineering Term**：macOS/AppKit、SwiftUI、LLM、排版学与 HCI 领域标准英文术语及代码标识符，供 Agent 激活对应领域的精确解空间。
- **中文工程术语（Prompt 用词）**：你给 Agent 下指令或讨论架构时直接使用的中文标准词，与左侧英文术语一一对齐。
- **UI 文案**：macOS 界面上呈现给用户的简洁中文文案（`—` 表示仅内部/协议层概念，不直接露面）。
- **_Avoid_**：仅列出**会引发错误数据模型、窗口焦点行为、存储生命周期或交互架构先验**的误导词。

| Engineering Term | 中文工程术语（Prompt 用词） | UI 文案 | 语义与不变量 | _Avoid_ |
|---|---|---|---|---|
| **Non-Activating Result Panel** (`FloatingPanelController` / `NSPanel`) | 非激活结果浮窗（NSPanel） | 结果窗口 / 译文窗口 | `.nonactivatingPanel` + `.floating` 层级浮窗；按需接收键盘输入（含 CJK IME），不激活 WhyText、不抢夺宿主应用焦点与文本选区 | 普通 `NSWindow`、抢焦点弹窗、Popover |
| **Selection HUD** (`SelectionBubbleController` / `SelectionBubbleBar`) | 选区悬浮 HUD | 操作气泡 | 无边框非激活瞬态浮层，锚定于 AX 选区边界（`AXBoundsForRangeParameterizedAttribute`，无边界时回退至光标坐标），提供翻译/解释入口并形变展开为结果浮窗 | 系统右键菜单、Tooltip、模态浮层 |
| **Status-Bar Extra** (`WhyTextApp` / `MenuBarExtra` / `MenuBarIcon`) | 状态栏菜单项（MenuBarExtra） | 菜单栏图标 / 菜单 | 常驻 macOS 顶部状态栏的模板图标（`NSStatusItem`）与菜单，提供快捷开关、服务商切换与最近缓存；仅在打开设置窗口时临时进入 Dock | 常驻 Dock 主窗口应用 |
| **Opaque Warm-Neutral Surface** (`DesignTokens`: `floatingBackground` / `sidebarBackground`) | 不透明暖中性灰表面 | — | 扁平不透明暖灰底色（sRGB 下 `R > G > B`）；仅跨应用浮窗通过 `NSWindow.hasShadow` 建立海拔层级 | 毛玻璃材质（`NSVisualEffectView` vibrancy、SwiftUI `Material`）、冷灰、嵌套卡片 |
| **Single-Accent Palette** (`AstryxColor.accent` / `accentText`) | 单一强调色体系 | — | 单页仅用唯一强调色（浅色黛绿 / 深色铜绿；深色表单行文字用天水碧 `accentText` 保证 WCAG ≥ 4.5:1 对比度）；侧边栏使用无底色单色图标 | 多彩系统设置图标底色、绿色就绪胶囊、大面积红底 |
| **Selection Acquisition Pipeline** (`SelectionReader` → `AccessibilitySelectionService` → `ClipboardSelectionFallbackService`) | 选区采集管线 | 选区读取 | 优先经 macOS Accessibility API 读取选中文本、选区坐标与宿主出处，仅在 AX 不可用时回退至无损剪贴板复制 | 仅靠剪贴板劫持（绕过 AX）、永久覆写用户剪贴板 |
| **On-Device Vision OCR Capture** (`ScreenTextRecognizer` / `OCRTextLayout`) | 本机 Vision OCR 截屏识别 | 截图翻译 | 框选屏幕区域后在本机用 Vision 框架识别文字，截图用完即弃、不落盘，仅将识别文本发给服务商（依赖「屏幕与系统录音」TCC 授权） | 上传截图至云端多模态模型、本地落盘截图 |
| **Global Carbon Hotkey** (`HotKeyManager` / `KeyboardShortcut`) | 全局 Carbon 热键 | 全局快捷键 | 系统级快捷键注册（主翻译热键 + 可选截屏翻译热键），内置热键冲突与 macOS 系统快捷键占用的检测告警 | 应用内局部快捷键（`.keyboardShortcut`） |
| **Automatic Translation Direction** (`TranslationDirection`: `primaryLanguage` / `secondaryLanguage`) | 自动译向路由 | 母语 / 第二语言 | 原文属 `primaryLanguage` 时自动译为 `secondaryLanguage`，其余语种均译为 `primaryLanguage`；单次结果面板内可临时覆写 | 固定单向英译中、每次手动选源语言 |
| **Translation vs. Contextual Explication** (`TranslationMode`: `.translate` \| `.explain`, `PanelAction`) | 翻译模式 / 语境释义模式 | 翻译 / 解释 | `.translate` 输出出版级目标语译文（支持分块、术语表约束，不发 `<context>`）；`.explain` 用 `primaryLanguage` 作语境释义（整段截断、带 `<context>`、支持服务端联网核实） | 逐词词典释义、语法拆解（对 `.explain`）、混用两模式约束 |
| **System/User Role Separation & Collision-Safe Tag** (`UnifiedTranslationRequest.renderedMessages`) | 系统/用户角色隔离与防碰撞标签 | — | 将指令拆入 `system` / `instructions`，把不可信原文包裹在防碰撞 XML 标签（`<source_text>` / `<text>`）内放入 `user` / `input`，防提示词注入并命中前缀缓存 | 单条拼接提示词、裸模板字符串替换 |
| **Disambiguation Context** (`UnifiedTranslationRequest.contextHint` / `<context>`) | 消歧上下文（`<context>`） | — | 仅在 `.explain` 模式下拼入 `user` 轮的可选出处（文档标题 + 宿主句，转义闭合 `</context>`）；`.translate` 模式绝不发送 | 整页全文上下文、跨模式默认外发上下文 |
| **Bounded Concurrent Chunking & In-Order Assembly** (`TextChunker` / `PromptRunner` / `ChunkAssembly`) | 有界并发分块与保序流式拼装 | 超长文本自动分段翻译 | `.translate` 输入超出 `maxInputCharacters`（字素簇计数）时自动分块，最多 3 路并发请求，节流并严格按原文顺序流式输出；任一分块失败即取消整次任务 | 串行逐段请求、乱序拼接、静默跳过失败分块 |
| **Provider Profile & Wire API Format** (`LLMProvider` / `LLMAPIMode`: `.chatCompletions` \| `.responses` / `ProviderEndpointBuilder`) | 服务商配置与接口协议格式 | 服务商 / 接口地址 / API 格式 | OpenAI 兼容配置档案（名称、Base URL、模型、接口协议格式、分服务商温度）；API Key 仅存于 macOS 钥匙串（`APIKeychainStore`） | 明文存储 API Key（`UserDefaults`）、把接口地址与底层 URL 字段混为一谈 |
| **Translation Reasoning Mode** (`enableTranslationReasoning`) | 翻译推理模式 | 翻译推理模式 | 面向 `.translate` 的可选思考/推理开关（在 `HistoryCacheKey` 中独立分键，思考型服务商自动省略 `temperature`）；与 `.explain` 推理互不干扰 | 全局强制推理、与标准模式共用缓存键 |
| **Multi-Turn Follow-Up Transcript** (`FollowUpTurn` / `ConversationMessage` / `PromptRunner.transcriptPrompt`) | 多轮追问重放记录 | 追问 | 追问时重放轻量任务摘要与前序助手回复，不重放「仅输出译文」等刚性系统约束；追问本身不写入阅读记忆 | 把刚性翻译系统指令原样重放到追问轮、写入阅读记忆 |
| **Result LRU Cache** (`HistoryStore` / `HistoryCacheKey` / `RecentList`) | 结果 LRU 缓存（HistoryStore） | 最近记录 | 上限 50 条的本地结果缓存（`recent-results.json`，`.completeFileProtection`），按完整请求参数分键（模式、服务商、模型、模板、术语约束、消歧上下文、温度、推理开关）实现秒级复用；与阅读记忆生命周期独立 | 无限增长的历史日志、与阅读记忆合库 |
| **Append-Only Reading Memory** (`ReadingMemoryStore` / `LookupRecord` / `LookupLog`) | 只追加阅读记忆日志（JSONL） | 阅读记忆 | 后台串行队列追加写入的 JSONL 日志（`memory/lookups.jsonl`，解码时跳过坏行），记录查词结果、出处（`LookupSource`）及按会话去重的复查计数（`sessionID`、`TermKey`） | 整文件覆写 JSON、结果缓存（`HistoryStore`）、双向同步笔记库 |
| **Host-Sentence Extraction** (`SentenceContext`) | 宿主句提取 | 原句采集 | 经 `kAXStringForRangeParameterizedAttribute` 截取选区周边有界窗口（合并 PDF 硬换行、用 `expectedSelection` 校验对齐）；仅存本地，只在 `.explain` 的 `<context>` 中发送 | 全量读取 `kAXValue`（大文档卡顿）、将原句外发至翻译接口 |
| **User-Curated Termbase (Glossary)** (`GlossaryEntry` / `GlossaryMatcher`) | 用户自建术语表（Termbase） | 术语表 | 用户手动星标收藏的 `(term, rendering, targetLanguage)` 条目（`memory/glossary.json`）；按分块最长优先匹配（拉丁词用 Unicode 环视词边界，CJK/韩文用子串匹配），仅注入 `.translate` 强约束 | 自动收录查词、整表硬塞进每个分块、在解释模式注入 |
| **Sentinel-Guarded One-Way Markdown Export** (`MemoryMarkdownExporter`) | 哨兵保护的单向 Markdown 导出 | 导出到文件夹… | 纯函数渲染为 `README.md`、`术语表.md`、`词条/`、`日志/`；仅当目标目录含 `.whytext-export` 哨兵文件时才允许原子替换，绝不误覆用户目录 | 双向磁盘同步、无标记直接覆写用户目录 |
| **Editorial Markdown Typography** (`MarkdownTextView` / `MarkdownRenderer` / `CJKLatinSpacer`) | 出版级 Markdown 排版管线 | 译文排版 | AppKit `NSTextView` 渲染管线：自适应最佳行长（480–640pt）、`minimumLineHeight`（不设截断性 `maximumLineHeight`）、`0.88×`/`0.86×` 代码光学尺寸校准、等宽数字（`monospacedDigit()`）与自动盘古空格 | SwiftUI 简易 `Text` 渲染、全等宽数字、截断性行高 |
| **Source-String-Keyed Localization** (`L10n` / `InterfaceLanguage`) | 源字符串键本地化（L10n） | 界面语言 | 以简体中文原文作唯一查询键（`L10n.t` / `L10n.f`），在 `zh-Hant`/`en`/`ja`/`ko` 四张对照表保持键集与格式占位符全等（由冒烟测试强校验）；系统用语对齐 Apple 本地化术语表 | 抽象点分 ID 键（`settings.foo.bar`）、硬编码裸文案 |
| **Progressive Disclosure with Live Summary** (`DisclosureSectionHeader` / `DisclosureGroup`) | 带实时摘要的渐进披露 | — | 将低频或高阶配置（提示词模板、原始 Base URL/接口协议、长文本分块）收入 `DisclosureGroup`，并在折叠标题栏展示当前生效值摘要，不展开即可读清状态 | 全量平铺高级表单、折叠后丢失状态可见性 |
| **Headless Visual Regression Harness** (`UISnapshotHarness` / `scripts/snapshot-at.sh`) | 无头视觉回归快照框架 | — | 隔离在临时 `UserDefaults` suite 下的确定性截图器，支持就绪握手（`WHYTEXT_SNAPSHOT_READY=1`）、稳定延迟与伪本地化，用于跨提交视觉对比 | 污染真实用户配置的手工截图 |
| **Stable Code-Signing Identity & TCC Preservation** (`scripts/build-app.sh` / `UpdateInstaller`) | 稳定代码签名身份与 TCC 授权保活 | — | 使用稳定证书签名（无开发者证书时复用 `WhyText Local Code Signing`），保持 macOS Designated Requirement 一致，使辅助功能 / 屏幕录制 TCC 授权跨重构建存活；应用内更新前校验签名身份一致 | 每次重建变更的 ad-hoc 签名（导致 TCC 授权失效） |
