# WhyText 界面规范

所有界面与微文案修改以本规范为单一真源（Single Source of Truth）；变更规则先修订本文档，再改代码。静态审计脚本：`python3 scripts/ux-audit.py`。

## 1. 受控词表与动词规范（Controlled Vocabulary）

全产品实行双轨术语管理：代码、规格与审校使用标准工程术语（完整双轨词表见根目录 `GLOSSARY.md`），界面文案则通过下表显式映射并锁定唯一译名，杜绝同义词漂移。中文以 macOS 简体中文系统用语为准，其他语种以 **Apple 本地化术语表（Apple Localization Glossaries）** 对应词条为准。

| 工程概念 | 简中 | 繁中 | English | 日本語 | 한국어 | 依据 |
|---|---|---|---|---|---|---|
| Keychain | 钥匙串 | 鑰匙圈 | Keychain | キーチェーン | 키체인 | macOS「钥匙串访问」 |
| Accessibility | 辅助功能 | 輔助使用 | Accessibility | アクセシビリティ | 손쉬운 사용 | 系统设置 › 隐私与安全性 |
| Screen Recording | 屏幕与系统录音 | 螢幕與系統錄音 | Screen & System Audio Recording | 画面収録とシステムオーディオ録音 | 화면 및 시스템 오디오 녹음 | macOS 15 系统设置 |
| Login Items | 登录项 | 登入項目 | Login Items | ログイン項目 | 로그인 항목 | 系统设置 › 通用 |
| Provider | 服务商 | 服務商 | Provider | プロバイダ | 제공자 | 产品自有 |
| Base URL | 接口地址 | 介面位址 | Base URL | ベース URL | 기본 URL | 面向终端用户的中文软化映射 |
| API Key | API Key | API Key | API key（句中）/ API Key（标题式） | API キー | API 키 | 各语言开发者文档惯例 |
| Model | 模型 | 模型 | Model | モデル | 모델 | — |

| 动作类别 | 简中动词 | 适用场景 | 禁用同义词 |
|---|---|---|---|
| 清空整类数据 | 清除 | 清除记录、清除阅读记忆 | 清空、删除 |
| 移除列表条目 | 移除 | 移除服务商、从术语表移除 | 删除 |
| 跳转系统设置页 | 打开系统设置 | 所有系统设置深链按钮 | 前往、去设置 |
| 检查 / 安装更新 | 检查更新 / 安装更新 | 更新页、菜单栏 | 立即检查、立即更新 |
| 探测服务商连通性 | 测试连接 | 服务商页 | 测试连通性 |

- **中性祈使动词**：禁用「立即」「马上」「赶快」等催促修饰语。
- **标点与混排**：中文用全角标点，引用 UI 元素用直角引号「」；英文用 “ ”；日文用「」。导航面包屑用 `›`（英文用 `→`，与 Apple 支持文档一致）。
- **盘古空格**：中西文及数字间保留半角空格（模型输出由 `CJKLatinSpacer` 统一规范化；手写 UI 文案同步遵循）。
- **句末标点**：完整陈述句带句号；按钮、标签、标题与短状态不带句号。
- **分隔符禁用**：不用间隔号 `·`（middle dot）拼接界面文案。

## 2. 微文案精简与抗膨胀布局（Microcopy & L10n Layout）

- **零冗余原则**：控件标签、视觉可供性（affordance）或当前状态已自明时，不加辅助说明。每条微文案必须通过必要性测试：移除后用户是否会受阻？否则删除。
- **行动导向**：辅助说明只交代下一步可执行动作（actionable next step），不解释底层实现原理。
- **抗文本膨胀（string expansion resilience）**：按本地化后最长语种校核布局，允许折行或精简改写，禁止尾部截断（ellipsis truncation）与字号压缩（`minimumScaleFactor`）。

## 3. 字号阶梯与版式排版（Type Scale & Typography）

每个视图层级最多使用 4 级字号阶梯（不含用户可调的译文正文）。

### 界面字号阶梯

信息密集型桌面界面在 11–16pt 区间精细分档，每档职责单一，统一经 `AstryxFont` 语义 Token 引用，禁止视图层硬编码裸字号。

| 级别 | Token | 字号 / 字重 | 字追踪（Tracking） | 用途 |
|---|---|---|---|---|
| 页面标题 | `pageTitle` | 16 semibold | −0.25pt | 设置页标题 |
| 正文 | `body` / `bodyMedium` / `bodySemibold` | 13 regular / medium / semibold | 系统默认 | 表单行、侧边栏、按钮、面板展开原文与追问 |
| 说明 / 等宽 | `caption` / `captionMedium` / `mono` | 12 regular / medium / monospaced | 系统默认 | 行下微文案、副标题、状态文案、面板辅助信息；等宽字体降一档补偿光学尺寸 |
| 辅助 | `micro` / `microMedium` / `microMono` | 11 regular / medium / monospaced | +0.1pt（胶囊徽章） | 面板标题栏胶囊、字数计数、快捷键提示、状态徽章、诊断报告 |

### 译文窗口版式（`MarkdownRenderer`）

- **行长（optimal measure）**：译文正文 13–24pt（默认 15pt，用户可调）；阅读栏宽随字号按 32–36 汉字（55–65 西文字符）比例自适应（480–640pt）。
- **行距比（leading）**：随字号非线性收敛（13pt 约 1.62× → 15pt 1.60× → 24pt 1.50×）；以 `minimumLineHeight` 统一中西文基线节奏，不设截断性 `maximumLineHeight`，避免裁切西文降部（descender）与变音符号（diacritics）。
- **格式塔接近律（Law of Proximity）与标题层级**：标题段前距（`paragraphSpacingBefore`）约 2.5–3 倍于段后距（内紧外松）；H1–H4 字号倍率依次为 1.26× / 1.16× / 1.07× / 1.0×（均 `semibold`，大标题收紧行距并施加负字追踪），H4 仅凭字重与留白比例区分归属；首块去上距、末块去下距保持容器垂直内边距对称。
- **列表与引用块**：列表项使用精确悬挂缩进（hanging indent），续行与正文左对齐；同组列表项紧凑排列、列表末尾恢复段距；有序序号使用等宽数字对齐；引用块采用左缩进配暖灰指示竖线（accent rule）与次级墨色。
- **光学尺寸校准与版面灰度**：行内代码 `0.88×`（代码块 `0.86×`）配暖灰衬底，抵消等宽字体 x-height 偏大的视觉重心；正文用暖墨色（`textPrimaryNSColor`）而非纯黑，控制整体版面灰度（typographic color）。
- **西文断词与不换行绑定**：正文与列表启用适度西文连字符断词（`hyphenationFactor: 0.30`），标题与代码块禁用断词；数值与单位间用不换行空格（NBSP，`\u{00A0}`）绑定，防止孤立折行。
- **斜体**：仅用于渲染模型输出中的 Markdown 强调，UI 微文案禁用斜体。
- **等宽字体与等宽数字**：全等宽字体（monospace）仅用于接口地址、模型名、API Key、快捷键、提示词模板、诊断报告及代码块；数值列使用等宽数字（tabular figures，`monospacedDigit()`）而非全等宽字体。
- **全大写（ALL CAPS）**：禁用。

## 4. 色彩体系与对比度（Color System & Contrast）

- **单一强调色（single-accent palette）**：每页仅用唯一强调色，专用于选中态、开关、主操作按钮、待处理指示点、星标与固定激活态。
- **强调色 Token**：`accent` 为浅色**黛绿**、深色**铜绿**；深色表单行上的强调文字改用 `accentText`（深色为**天水碧**），以补偿铜绿在该表面仅 4.2:1 的对比度。色名出处：《色谱》（中国科学院科技情报编委会名词室，1957）。
- **语义状态色**：红色仅在错误态下用于小尺寸图标，禁用大面积红底。
- **就绪与待处理态**：「已就绪」以次要文字色配勾选图标表达，不用绿色胶囊；「需要处理」使用强调色。
- **暖中性灰阶**：全部中性灰在 sRGB 下满足 R > G > B。
- **WCAG 2.1 AA 对比度**：`textPrimary`、`textSecondary`、`accentText` 在窗口底色与表单行表面上均满足相对亮度对比度 ≥ 4.5:1；`textDisabled` 仅限禁用态（WCAG 非活跃控件豁免）。
- **单一色值真源**：全部语义色 Token 集中定义于 `Sources/WhyText/UI/DesignTokens.swift`；`python3 scripts/ux-audit.py` 自动核算对比度与暖色偏移并在违规时报错。

## 5. 几何、海拔与动效（Geometry, Elevation & Motion）

- **圆角阶梯**：4pt（内嵌元素）、8pt（控件）、12pt（容器卡片）；窗口圆角交由系统管理。
- **同心圆角（concentric corner radius）**：嵌套圆角满足 `r_inner = r_outer − padding`（`Radius.concentric`）。
- **4pt 空间栅格**：间距以 4pt 为基准模数，仅控件内部微调允许 2 / 6 / 10 / 14pt。
- **不透明扁平表面与海拔层级（elevation）**：默认禁用 `NSVisualEffectView` 毛玻璃与 SwiftUI `Material`；仅跨应用浮窗（非激活 `NSPanel` 浮动面板与选区 HUD）保留系统窗口级投射阴影（`NSWindow.hasShadow`）。
- **禁止嵌套卡片**：不出现卡片套卡片（no nested cards）。
- **动效语义与无障碍降级**：入场用 `AstryxMotion.present`，状态过渡用 `smooth`，流式首字（TTFT）替换骨架屏（skeleton screen）用 `quick` 纯透明度淡入（零位移，防止版面抖动 / layout shift）；响应系统 **Reduce Motion（「减弱动态效果」）**，降级为纯淡入淡出与瞬时尺寸变更。

## 6. 本地化格式化与字素计数（Locale-Aware Formatting & Grapheme Counting）

- 一律使用 **Foundation 本地化格式化器**：计数 `formatted()`、百分比 `formatted(.percent)`、日期时间 `formatted(date:time:)`、相对时间 `RelativeDateTimeFormatter`、字节大小 `ByteCountFormatter`。
- 每个数值均须附带清晰的语义对象与单位。
- 字符数按 **Unicode 扩展字素簇（extended grapheme cluster，`String.count`）** 计算，与用户感知的字数一致，不按 UTF-8 / UTF-16 码元计数。

## 7. 破坏性操作确认准则（Destructive-Action Confirmation）

- 可逆或低成本恢复的操作立即执行，不设确认摩擦。
- 仅在操作会造成**不可逆的用户自建数据丢失**时弹出模态确认框：移除服务商（连带清除 Keychain 凭据）、清除阅读记忆、将提示词模板重置为默认。
- 确认框明确说明将丢失的数据范围；确认按钮使用动作本身的具体动词（「移除」「清除」「恢复」）。
- 表单内禁用大面积红色警示底色；模态框中破坏性操作按钮沿用系统原生 `destructive` 角色样式。

## 8. 规范与 macOS HIG 冲突裁决记录（Design Decision Log）

| 决策项 | 本规范要求 | macOS HIG 平台惯例 | 裁决结论 |
|---|---|---|---|
| 设置侧边栏图标底色 | 单一强调色 | 系统设置使用彩色圆角底图标 | 已定（2026-11-07）：方案 C，移除底色，常态用次要文字色裸图标，选中行图标反白 |
| 设置侧边栏表面材质 | 不透明扁平表面（禁 vibrancy） | 侧边栏默认 `NSVisualEffectView` 半透明材质 | 已定（2026-11-07）：不透明暖中性灰表面 `sidebarBackground` |
| 非激活浮窗 / 选区 HUD 材质 | 不透明扁平表面（禁 vibrancy） | Popover / HUD 默认半透明材质 | 已定（2026-11-07）：不透明暖中性灰表面 `floatingBackground`，仅靠 `NSWindow.hasShadow` 建立海拔层级 |
