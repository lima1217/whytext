import AppKit
import SwiftUI
import WhyTextCore

private enum PanelTokens {
    static let horizontalPadding: CGFloat = Spacing.x4   // 16
    static let bottomPadding: CGFloat = Spacing.x4       // 16
    static let iconSize: CGFloat = 13
    /// Reading column scales with user body font size (~31–34 CJK / ~58–65 Latin glyphs),
    /// bounded so small sizes stay balanced and large sizes don't overrun the screen.
    static let minWidth: CGFloat = 360
    static let minContentHeight: CGFloat = 72
    /// Fallback height cap before the first `GeometryReader` pass measures `resultView`
    /// (e.g. headless snapshots that query `fittingSize` before presenting the window).
    static let initialFallbackMaxHeight: CGFloat = 440
    static let sourceMaxHeight: CGFloat = 128
    /// Matches the grouped-form sections in Settings.
    static let cardRadius: CGFloat = 10
    static let cardPadding: CGFloat = Spacing.x3
    static let readingHorizontalPadding: CGFloat = Spacing.x4
    static let readingVerticalPadding: CGFloat = Spacing.x3_5
    static let cardFill = Color.dynamic(light: "#FFFFFFA6", dark: "#FFFFFF0F")

    static func idealWidth(for fontSize: CGFloat) -> CGFloat {
        let readingColumn = fontSize * 31
        let chromeWidth = (horizontalPadding + readingHorizontalPadding) * 2
        return min(max(round(readingColumn + chromeWidth), 480), 640)
    }
}

private extension View {
    /// Content card in the style of a Settings form section.
    func panelCard(padding: CGFloat = PanelTokens.cardPadding) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: PanelTokens.cardRadius, style: .continuous)
                    .fill(PanelTokens.cardFill)
            )
            .hairlineBorder(cornerRadius: PanelTokens.cardRadius)
    }
}

private struct ResultContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

struct FloatingPanelView: View {
    private enum ResultHeightMeasurement: Equatable {
        case unmeasured
        case measured(CGFloat)

        var value: CGFloat? {
            if case .measured(let height) = self { return height }
            return nil
        }
    }

    @EnvironmentObject private var appModel: AppModel
    @State private var shakeOffset: CGFloat = 0
    @State private var shakeTask: Task<Void, Never>?
    @State private var resultHeightMeasurement: ResultHeightMeasurement = .unmeasured

    var body: some View {
        ZStack {
            // Flat, opaque surface: no material, so text reads the same over any window behind.
            // The window's own shadow is what lifts the panel.
            AstryxColor.floatingBackground
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: Spacing.x2) {
                    if !appModel.panelState.selectedText.isEmpty {
                        SourceTextDisclosure(text: appModel.panelState.selectedText)
                    }

                    Group {
                        content
                    }
                    .animation(AstryxMotion.quick, value: contentStateKey)

                    if showsHistoryNote {
                        HistoryNoteRow()
                            .transition(.opacity)
                    }

                    if showsFollowUpField {
                        FollowUpInputBar()
                            .transition(.opacity)
                    }
                }
                .animation(AstryxMotion.quick, value: showsFollowUpField)
                .padding(.top, Spacing.x2)
                .padding(.horizontal, PanelTokens.horizontalPadding)
                .padding(.bottom, PanelTokens.bottomPadding)

                if let footerMeta = footerMetaRow {
                    Label {
                        Text(footerMeta.text)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: footerMeta.icon)
                    }
                    .font(AstryxFont.caption)
                    .foregroundStyle(AstryxColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PanelTokens.horizontalPadding + Spacing.x1)
                    .padding(.top, -Spacing.x2)
                    .padding(.bottom, PanelTokens.bottomPadding)
                    .accessibilityAddTraits(.updatesFrequently)
                    .transition(.opacity)
                }
            }
            .animation(AstryxMotion.quick, value: footerMetaRow?.text)
        }
        .offset(x: shakeOffset)
        .tint(AstryxColor.accent)
        .onChange(of: appModel.panelState.lookupSessionID) { _ in
            resultHeightMeasurement = .unmeasured
            shakeTask?.cancel()
            shakeTask = nil
            shakeOffset = 0
        }
        .onDisappear {
            shakeTask?.cancel()
            shakeTask = nil
        }
        .onChange(of: footerMetaRow) { _ in
            appModel.schedulePanelRefit(force: true)
        }
        .onChange(of: showsFollowUpField) { _ in
            appModel.schedulePanelRefit(force: true)
        }
        .onChange(of: showsHistoryNote) { _ in
            appModel.schedulePanelRefit(force: true)
        }
        .onExitCommand { appModel.closePanel() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch appModel.panelState.content {
        case .error(let error):
            errorView(error)
                .transition(panelContentTransition)
        case .input(let hint, let needsAccessibility):
            ManualInputView(hint: hint, needsAccessibility: needsAccessibility)
                .transition(panelContentTransition)
        case .loading(let loading):
            loadingView(loading)
                .transition(panelContentTransition)
        case .result(let result):
            resultView(result)
                .transition(panelContentTransition)
        }
    }

    private var panelContentTransition: AnyTransition {
        // Pure opacity swap avoids vertical jump when first streamed tokens arrive.
        .opacity
    }

    private func resultView(_ result: PanelResultState) -> some View {
        let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let textToRender = trimmed.isEmpty ? " " : trimmed
        let isTranslating: Bool
        let progress: ChunkProgressSnapshot?
        if case .translating(let chunkProgress) = result.streaming {
            isTranslating = true
            progress = chunkProgress
        } else {
            isTranslating = false
            progress = nil
        }

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: Spacing.x3) {
                        MarkdownTextView(markdown: textToRender, fontSize: fontSize)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if isTranslating && result.followUps.isEmpty {
                            StreamingIndicatorRow(chunkProgress: progress)
                                .transition(.opacity)
                        }

                        ForEach(result.followUps) { turn in
                            FollowUpTurnView(turn: turn, fontSize: fontSize)
                        }
                    }

                    Color.clear
                        .frame(height: 0)
                        .id(Self.scrollBottomID)
                }
                .padding(.horizontal, PanelTokens.readingHorizontalPadding)
                .padding(.vertical, PanelTokens.readingVerticalPadding)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ResultContentHeightKey.self,
                            value: ceil(proxy.size.height)
                        )
                    }
                )
                .thinScroller()
            }
            .background(
                RoundedRectangle(cornerRadius: PanelTokens.cardRadius, style: .continuous)
                    .fill(PanelTokens.cardFill)
            )
            .clipShape(RoundedRectangle(cornerRadius: PanelTokens.cardRadius, style: .continuous))
            .hairlineBorder(cornerRadius: PanelTokens.cardRadius)
            .onPreferenceChange(ResultContentHeightKey.self) { measuredHeight in
                guard measuredHeight > 0 else { return }
                let hadMeasurement: Bool
                if case .measured(let previousHeight) = resultHeightMeasurement {
                    guard abs(measuredHeight - previousHeight) > 0.5 else { return }
                    hadMeasurement = true
                } else {
                    hadMeasurement = false
                }
                resultHeightMeasurement = .measured(measuredHeight)
                // Force refit on first measurement (may shrink from previous tall panel)
                // and once loading completes (reclaims streaming indicator height).
                let shouldForce = !hadMeasurement || !appModel.panelState.isLoading
                appModel.schedulePanelRefit(force: shouldForce)
            }
            .onChange(of: result.followUps) { _ in
                proxy.scrollTo(Self.scrollBottomID, anchor: .bottom)
            }
        }
        .frame(
            minWidth: PanelTokens.minWidth,
            idealWidth: PanelTokens.idealWidth(for: fontSize),
            minHeight: 0,
            idealHeight: resultHeightMeasurement.value,
            maxHeight: resultHeightMeasurement.value ?? PanelTokens.initialFallbackMaxHeight
        )
    }

    private static let scrollBottomID = "result-bottom"

    private var fontSize: CGFloat {
        CGFloat(appModel.settingsStore.translationFontSize)
    }

    private var showsHistoryNote: Bool {
        appModel.panelState.isFromHistory && !appModel.panelState.isLoading && hasResult
    }

    private var showsFollowUpField: Bool {
        if case .result(let result) = appModel.panelState.content {
            return !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && appModel.panelState.lastInputText != nil
        }
        return false
    }

    private func loadingView(_ loading: PanelLoadingState) -> some View {
        VStack(alignment: .leading, spacing: Spacing.x2_5) {
            HStack(spacing: Spacing.x2) {
                LoadingStageLabel(
                    activity: loading.activity,
                    targetLanguage: appModel.panelState.targetLanguage,
                    providerName: appModel.panelState.activeProviderName,
                    chunkProgress: loading.chunkProgress,
                    startedAt: loading.startedAt
                )
                Spacer(minLength: 0)
                PanelIconButton(systemName: "stop.circle", label: L10n.t("停止")) {
                    appModel.cancelCurrentRequest()
                }
            }

            if let progress = loading.chunkProgress, progress.total > 1 {
                ChunkProgressBar(completed: progress.completed, total: progress.total)
            }

            ForEach(Array(skeletonLineRatios.enumerated()), id: \.offset) { _, ratio in
                skeletonBar(widthRatio: ratio)
            }
        }
        .frame(
            minWidth: PanelTokens.minWidth - PanelTokens.cardPadding * 2,
            idealWidth: PanelTokens.idealWidth(for: fontSize),
            minHeight: PanelTokens.minContentHeight - PanelTokens.cardPadding * 2,
            alignment: .top
        )
        .panelCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// Size the skeleton to match the source length so the panel rarely jumps on TTFT.
    private var skeletonLineRatios: [CGFloat] {
        let count = appModel.panelState.selectedText.count
        switch count {
        case ..<25:
            return [0.56]
        case 25..<100:
            return [0.92, 0.54]
        case 100..<320:
            return [1.0, 0.86, 0.60]
        default:
            return [1.0, 0.94, 0.86, 0.62]
        }
    }

    private func skeletonBar(widthRatio: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
            .fill(AstryxColor.overlayHover)
            .frame(height: 8)
            .frame(maxWidth: .infinity)
            .overlay(
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
                        .fill(AstryxColor.borderEmphasized.opacity(0.5))
                        .frame(width: geo.size.width * 0.35, height: 8)
                        .modifier(SkeletonShimmerModifier(width: geo.size.width))
                }
            )
            .mask(
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
                        .frame(width: geo.size.width * widthRatio, height: 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            )
    }

    /// Error: a card with the message and recovery actions. Shake animation on appear.
    private func errorView(_ error: PanelError) -> some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.x2) {
                Image(systemName: Tone.danger.icon)
                    .foregroundStyle(Color(nsColor: .systemRed))
                    .accessibilityHidden(true)
                Text(error.message)
                    .foregroundStyle(AstryxColor.textPrimary)
                    .font(AstryxFont.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Spacing.x2) {
                Spacer(minLength: 0)

                switch error.action {
                case .openSystemSettings:
                    Button(L10n.t("打开系统设置")) { appModel.openErrorSystemSettings() }
                case .openSettings:
                    Button(L10n.t("打开设置")) { appModel.openSettingsWindow() }
                case .none:
                    EmptyView()
                }

                if canRetry {
                    PanelIconButton(systemName: "arrow.clockwise", label: L10n.t("重试")) {
                        appModel.retryLastAction()
                    }
                }
            }
            .controlSize(.small)
        }
        .panelCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.t("翻译失败"))
        .accessibilityValue(error.message)
        .onAppear {
            guard !MotionPreference.reduceMotion else { return }
            triggerShake()
        }
    }

    // MARK: - Shake Animation

    private func triggerShake() {
        shakeTask?.cancel()
        let steps: [(delayMs: UInt64, offset: CGFloat, isSettle: Bool)] = [
            (0, 6, false),
            (80, -5, false),
            (80, 3, false),
            (80, -2, false),
            (60, 0, true),
        ]
        shakeTask = Task { @MainActor in
            for step in steps {
                if step.delayMs > 0 {
                    try? await Task.sleep(nanoseconds: step.delayMs * 1_000_000)
                }
                guard !Task.isCancelled else { return }
                let animation: Animation = step.isSettle
                    ? .astryxSpring(response: 0.18, damping: 0.82)
                    : AstryxMotion.quick
                withAnimation(animation) {
                    shakeOffset = step.offset
                }
            }
            shakeTask = nil
        }
    }

    // MARK: - Helpers

    private var contentStateKey: String {
        switch appModel.panelState.content {
        case .error: "error"
        case .input: "input"
        case .loading: "loading"
        case .result: "result:\(hasResult)"
        }
    }

    private var hasResult: Bool {
        appModel.panelState.hasVisibleResult
    }

    private struct FooterMeta: Equatable {
        var icon: String
        var text: String
    }

    private var footerMetaRow: FooterMeta? {
        if let notice = appModel.panelState.noticeMessage?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !notice.isEmpty {
            // Avoid duplicating the live chunk progress bar during loading, while
            // still showing truncation notices immediately.
            let hidesChunkNotice = appModel.panelState.isLoading
                && (appModel.panelState.chunkProgress?.total ?? 0) > 1
            if !hidesChunkNotice {
                return FooterMeta(icon: "info.circle", text: notice)
            }
        }

        guard !appModel.panelState.isLoading,
              hasResult,
              appModel.panelState.errorMessage?.isEmpty ?? true else {
            return nil
        }

        if appModel.panelState.appliedGlossaryCount > 0 {
            let count = appModel.panelState.appliedGlossaryCount
            return FooterMeta(
                icon: "star.fill",
                text: count == 1
                    ? L10n.t("已套用 1 条术语")
                    : L10n.f("已套用 %@ 条术语", count.formatted())
            )
        }

        return nil
    }

    private var noticeText: String? {
        footerMetaRow?.text
    }

    private var accessibilityLabel: String {
        switch appModel.panelState.content {
        case .loading:
            L10n.t("正在翻译")
        case .error:
            L10n.t("翻译失败")
        case .result(let result):
            result.isBusy
                ? L10n.t("正在翻译")
                : (hasResult ? L10n.t("翻译结果") : L10n.t("翻译窗口"))
        case .input:
            L10n.t("翻译窗口")
        }
    }

    private var accessibilityValue: String {
        if let error = appModel.panelState.errorMessage, !error.isEmpty {
            return error
        }
        if let noticeText, !noticeText.isEmpty {
            return noticeText
        }
        if hasResult {
            let trimmed = appModel.panelState.resultText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count > 120 {
                return String(trimmed.prefix(120)) + "…"
            }
            return trimmed
        }
        return ""
    }

    private var canRetry: Bool {
        appModel.panelState.lastInputText != nil
    }
}

struct FloatingPanelTitlebarView: View {
    private enum CopyFeedback {
        case idle
        case copied(resetTask: Task<Void, Never>)

        var isCopied: Bool {
            if case .copied = self { return true }
            return false
        }
    }

    @EnvironmentObject private var appModel: AppModel
    @State private var copyFeedback: CopyFeedback = .idle

    private var didCopy: Bool { copyFeedback.isCopied }

    var body: some View {
        let pinned = appModel.isPanelPinned
        let reduceMotion = MotionPreference.reduceMotion
        let showsResultActions = appModel.panelState.showsResultTitlebarActions

        HStack(spacing: Spacing.x1) {
            if showsResultActions {
                if appModel.canStarResult {
                    starButton
                        .transition(.opacity)
                }

                reasoningButton(reduceMotion: reduceMotion)
                    .transition(.opacity)

                copyButton(reduceMotion: reduceMotion)
                    .transition(.opacity)
            }

            pinButton(pinned: pinned, reduceMotion: reduceMotion)
        }
        .animation(AstryxMotion.quick, value: showsResultActions)
        .animation(AstryxMotion.quick, value: appModel.canStarResult)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .frame(minHeight: 28, maxHeight: .infinity)
        // Compensate for the 6pt horizontal hover bleed inside the 26pt button so the pin
        // glyph's outer edge aligns with the 16pt card margin and mirrors the close button.
        .padding(.trailing, PanelTokens.horizontalPadding - Spacing.x1_5)
        .tint(AstryxColor.accent)
        .accessibilityElement(children: .contain)
        .onChange(of: appModel.panelState.lookupSessionID) { _ in resetCopyFeedback() }
        .onChange(of: appModel.panelState.resultText) { _ in
            if didCopy { resetCopyFeedback() }
        }
        .onDisappear { resetCopyFeedback() }
    }

    private var starButton: some View {
        let starred = appModel.isResultStarred
        return TitlebarIconButton(
            tooltip: starred ? L10n.t("不再记住这个译法") : L10n.t("记住这个译法，以后翻译照用"),
            accessibilityLabel: starred ? L10n.t("从术语表移除") : L10n.t("加入术语表"),
            action: { appModel.toggleResultStarred() }
        ) { isHovered in
            ZStack {
                Image(systemName: "star")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isHovered ? AstryxColor.textPrimary : AstryxColor.textSecondary)
                    .opacity(starred ? 0 : 1)
                Image(systemName: "star.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AstryxColor.accent)
                    .opacity(starred ? 1 : 0)
            }
            .animation(AstryxMotion.quick, value: starred)
        }
    }

    private func reasoningButton(reduceMotion: Bool) -> some View {
        let usedReasoning = appModel.panelState.usedReasoning
        let isThinking = appModel.panelState.isLoading && usedReasoning
        let enabled = appModel.panelState.canRetranslateWithReasoning

        let helpText: String
        if isThinking {
            helpText = L10n.t("模型正在思考…")
        } else if usedReasoning {
            helpText = L10n.t("已用思考模型翻译，点击重新生成")
        } else {
            helpText = L10n.t("用思考模型重新翻译")
        }

        return TitlebarIconButton(
            tooltip: helpText,
            accessibilityLabel: L10n.t("用思考模型重新翻译"),
            isEnabled: enabled,
            action: { appModel.retranslateWithReasoning() }
        ) { isHovered in
            ReasoningTitlebarIcon(
                usedReasoning: usedReasoning,
                isThinking: isThinking,
                isEnabled: enabled,
                isHovered: isHovered,
                reduceMotion: reduceMotion
            )
        }
    }

    private func copyButton(reduceMotion: Bool) -> some View {
        let enabled = appModel.panelState.canCopyResult
        return TitlebarIconButton(
            tooltip: didCopy ? L10n.t("已复制") : L10n.t("复制"),
            accessibilityLabel: didCopy ? L10n.t("已复制") : L10n.t("复制结果"),
            isEnabled: enabled,
            action: copyResult
        ) { isHovered in
            ZStack {
                CopyGlyph()
                    .stroke(
                        enabled
                            ? (isHovered ? AstryxColor.textPrimary : AstryxColor.textSecondary)
                            : AstryxColor.textDisabled,
                        style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)
                    )
                    .frame(width: 11, height: 12)
                    .opacity(didCopy ? 0 : 1)
                    .scaleEffect(reduceMotion ? 1 : (didCopy ? 0.88 : 1))

                Image(systemName: "checkmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AstryxColor.accent)
                    .opacity(didCopy ? 1 : 0)
                    .scaleEffect(reduceMotion ? 1 : (didCopy ? 1 : 0.88))
            }
            .animation(reduceMotion ? AstryxMotion.quick : AstryxMotion.icon, value: didCopy)
        }
    }

    private func pinButton(pinned: Bool, reduceMotion: Bool) -> some View {
        TitlebarIconButton(
            tooltip: pinned ? L10n.t("取消固定：点击窗口外会关闭") : L10n.t("固定：点击窗口外不关闭"),
            accessibilityLabel: pinned ? L10n.t("取消固定窗口") : L10n.t("固定窗口"),
            action: { appModel.togglePanelPinned() }
        ) { isHovered in
            ZStack {
                Image(systemName: "pin")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isHovered ? AstryxColor.textPrimary : AstryxColor.textSecondary)
                    .opacity(pinned ? 0 : 1)

                Image(systemName: "pin.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AstryxColor.accent)
                    .opacity(pinned ? 1 : 0)
            }
            .rotationEffect(.degrees(pinned ? 0 : 45))
            .animation(reduceMotion ? AstryxMotion.quick : AstryxMotion.icon, value: pinned)
        }
    }

    private func copyResult() {
        guard appModel.panelState.canCopyResult else { return }
        appModel.copyResultRichTextToPasteboard()
        if case .copied(let existing) = copyFeedback {
            existing.cancel()
        }
        let resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else { return }
            copyFeedback = .idle
        }
        copyFeedback = .copied(resetTask: resetTask)
    }

    private func resetCopyFeedback() {
        if case .copied(let existing) = copyFeedback {
            existing.cancel()
        }
        copyFeedback = .idle
    }
}

/// Titlebar icon button with active-always hover plate, glyph highlight, press feedback,
/// and a floating tooltip that works even while WhyText stays inactive in the background.
private struct TitlebarIconButton<Icon: View>: View {
    var tooltip: String
    var accessibilityLabel: String
    var isEnabled: Bool = true
    var action: () -> Void
    @ViewBuilder var icon: (_ isHovered: Bool) -> Icon

    @State private var isHovered = false
    @State private var tooltipToken = UUID()
    @State private var anchorScreenRect: NSRect = .zero
    @State private var windowAppearance: NSAppearance?

    var body: some View {
        let showsHoverChrome = isHovered && isEnabled

        Button(action: action) {
            icon(showsHoverChrome)
                .frame(width: 26, height: 24)
        }
        .buttonStyle(TitlebarIconButtonStyle(isHovered: showsHoverChrome, isEnabled: isEnabled))
        .disabled(!isEnabled)
        .background(
            ActiveAlwaysHoverTracker { hovering, screenRect, appearance in
                isHovered = hovering
                if let screenRect {
                    anchorScreenRect = screenRect
                }
                windowAppearance = appearance
                if hovering, let screenRect {
                    PanelTooltipController.shared.hoverEntered(
                        token: tooltipToken,
                        text: tooltip,
                        anchorRect: screenRect,
                        appearance: appearance
                    )
                } else {
                    PanelTooltipController.shared.hoverExited(token: tooltipToken)
                }
            }
        )
        .onChange(of: tooltip) { newTooltip in
            guard isHovered, anchorScreenRect != .zero else { return }
            PanelTooltipController.shared.update(
                token: tooltipToken,
                text: newTooltip,
                anchorRect: anchorScreenRect,
                appearance: windowAppearance
            )
        }
        .onDisappear {
            isHovered = false
            PanelTooltipController.shared.hoverExited(token: tooltipToken)
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(tooltip == accessibilityLabel ? "" : tooltip)
    }
}

private struct TitlebarIconButtonStyle: ButtonStyle {
    var isHovered: Bool
    var isEnabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed && isEnabled
        let shouldScale = !MotionPreference.reduceMotion && isPressed
        let fill: Color = isPressed
            ? AstryxColor.overlayPressed
            : (isHovered ? AstryxColor.titlebarHover : .clear)
        let ring: Color = (isHovered || isPressed) ? AstryxColor.outlineRingHover : .clear

        configuration.label
            .background(
                RoundedRectangle(cornerRadius: Radius.element, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.element, style: .continuous)
                    .strokeBorder(ring, lineWidth: 0.5)
            )
            .scaleEffect(shouldScale ? 0.96 : 1)
            .animation(AstryxMotion.quick, value: isHovered)
            .animation(AstryxMotion.press, value: isPressed)
            .contentShape(RoundedRectangle(cornerRadius: Radius.element, style: .continuous))
    }
}

/// Minimal two-sheet copy icon: a portrait rounded rectangle in front of an open
/// bottom-left L-stroke, matching medium SF Symbol optical weight.
private struct CopyGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let radius = min(w, h) * 0.14

        // Front rounded rectangle (top-right).
        let front = CGRect(
            x: rect.minX + w * 0.30,
            y: rect.minY + h * 0.05,
            width: w * 0.65,
            height: h * 0.70
        )
        var path = Path(roundedRect: front, cornerRadius: radius, style: .continuous)

        // Back open L-stroke (bottom-left).
        let leftX = rect.minX + w * 0.05
        let topY = rect.minY + h * 0.25
        let bottomY = rect.minY + h * 0.95
        let rightX = rect.minX + w * 0.68

        path.move(to: CGPoint(x: leftX, y: topY))
        path.addLine(to: CGPoint(x: leftX, y: bottomY - radius))
        path.addQuadCurve(
            to: CGPoint(x: leftX + radius, y: bottomY),
            control: CGPoint(x: leftX, y: bottomY)
        )
        path.addLine(to: CGPoint(x: rightX, y: bottomY))
        return path
    }
}

/// Reasoning glyph for the panel titlebar: outline lightbulb at rest, filled accent
/// lightbulb when reasoning was used, and gently pulsing while a reasoning run is in flight.
private struct ReasoningTitlebarIcon: View {
    var usedReasoning: Bool
    var isThinking: Bool
    var isEnabled: Bool
    var isHovered: Bool
    var reduceMotion: Bool

    @State private var pulseDimmed = false

    var body: some View {
        ZStack {
            Image(systemName: "lightbulb")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(
                    isEnabled
                        ? (isHovered ? AstryxColor.textPrimary : AstryxColor.textSecondary)
                        : AstryxColor.textDisabled
                )
                .opacity(usedReasoning ? 0 : 1)
                .scaleEffect(reduceMotion ? 1 : (usedReasoning ? 0.90 : 1))

            Image(systemName: "lightbulb.fill")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(AstryxColor.accent)
                .opacity(usedReasoning ? activeOpacity : 0)
                .scaleEffect(reduceMotion ? 1 : (usedReasoning ? 1 : 0.90))
        }
        .animation(reduceMotion ? AstryxMotion.quick : AstryxMotion.icon, value: usedReasoning)
        .animation(AstryxMotion.quick, value: isEnabled)
        .onAppear { updatePulse() }
        .onChange(of: isThinking) { _ in updatePulse() }
    }

    private var activeOpacity: Double {
        guard isThinking else { return 1 }
        return reduceMotion ? 0.85 : (pulseDimmed ? 0.45 : 1.0)
    }

    private func updatePulse() {
        guard isThinking, !reduceMotion else {
            withAnimation(AstryxMotion.quick) { pulseDimmed = false }
            return
        }
        pulseDimmed = false
        withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
            pulseDimmed = true
        }
    }
}

private extension View {
    /// Shared frame and hover chrome for the panel's icon buttons.
    func panelIconButton() -> some View {
        frame(width: 28, height: 28)
            .quietButtonHover()
            .contentShape(Rectangle())
    }
}

/// Icon-only panel action, styled like the titlebar's pin and copy buttons.
private struct PanelIconButton: View {
    var systemName: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: PanelTokens.iconSize, weight: .medium))
                .foregroundStyle(AstryxColor.textSecondary)
                .panelIconButton()
        }
        .buttonStyle(.quietIcon)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Loading & streaming feedback

/// Progressive stage text before the first token arrives, so waiting feels active
/// rather than stalled.
private struct LoadingStageLabel: View {
    var activity: LLMActivity?
    var targetLanguage: TranslationLanguage?
    var providerName: String?
    var chunkProgress: ChunkProgressSnapshot?
    var startedAt: Date?

    var body: some View {
        if let startedAt {
            TimelineView(.periodic(from: startedAt, by: 0.5)) { context in
                stageText(elapsed: context.date.timeIntervalSince(startedAt))
            }
        } else {
            stageText(elapsed: 0)
        }
    }

    private func stageText(elapsed: TimeInterval) -> some View {
        HStack(spacing: Spacing.x1_5) {
            StreamingPulseDot()
            Text(message(elapsed: elapsed))
                .font(AstryxFont.captionMedium)
                .foregroundStyle(AstryxColor.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func message(elapsed: TimeInterval) -> String {
        if let activity {
            switch activity {
            case .searching:
                return L10n.t("正在联网搜索相关背景…")
            case .thinking:
                return L10n.t("模型正在思考…")
            }
        }
        if let progress = chunkProgress, progress.total > 1 {
            return L10n.f(
                "已分 %1$@ 段并行处理，已完成 %2$@ / %3$@ 段",
                progress.total.formatted(),
                progress.completed.formatted(),
                progress.total.formatted()
            )
        }
        if elapsed >= 2.5 {
            return L10n.t("模型响应较慢，仍在等待首字…")
        }
        if let target = targetLanguage?.displayName {
            if let providerName, !providerName.isEmpty {
                return L10n.f("正在用 %1$@ 译为「%2$@」…", providerName, target)
            }
            return L10n.f("正在译为「%@」…", target)
        }
        return L10n.t("正在翻译…")
    }
}

/// Shown below streamed text while the answer is still arriving.
private struct StreamingIndicatorRow: View {
    var chunkProgress: ChunkProgressSnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x1_5) {
            if let progress = chunkProgress, progress.total > 1 {
                ChunkProgressBar(completed: progress.completed, total: progress.total)
            }
            HStack(spacing: Spacing.x1_5) {
                StreamingPulseDot()
                Text(label)
                    .font(AstryxFont.caption)
                    .foregroundStyle(AstryxColor.textSecondary)
                    .monospacedDigit()
            }
        }
        .padding(.top, Spacing.x1)
    }

    private var label: String {
        if let progress = chunkProgress, progress.total > 1 {
            return L10n.f(
                "正在生成，已完成 %1$@ / %2$@ 段",
                progress.completed.formatted(),
                progress.total.formatted()
            )
        }
        return L10n.t("正在生成…")
    }
}

private struct ChunkProgressBar: View {
    var completed: Int
    var total: Int

    private var fraction: CGFloat {
        guard total > 0 else { return 0 }
        // Show a tiny leading sliver at 0 completed so the bar reads as active immediately.
        let raw = CGFloat(completed) / CGFloat(total)
        return min(max(raw, 0.08), 1.0)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(AstryxColor.overlayHover)
                Capsule(style: .continuous)
                    .fill(AstryxColor.accent)
                    .frame(width: geo.size.width * fraction)
                    .animation(AstryxMotion.quick, value: completed)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// Subtle accent pulse indicating an active stream; stays static under Reduce Motion.
private struct StreamingPulseDot: View {
    @State private var dimmed = false

    var body: some View {
        Circle()
            .fill(AstryxColor.accent)
            .frame(width: 6, height: 6)
            .opacity(MotionPreference.reduceMotion ? 0.85 : (dimmed ? 0.3 : 1.0))
            .onAppear {
                guard !MotionPreference.reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                    dimmed = true
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Skeleton shimmer

/// Sweeps a faint highlight across a skeleton bar to suggest in-progress content.
/// Skipped when Reduce Motion is on — looping oscillation near ~1Hz is vestibular noise.
private struct SkeletonShimmerModifier: ViewModifier, Animatable {
    let width: CGFloat
    @State private var offset: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .offset(x: MotionPreference.reduceMotion ? 0 : offset * width)
            .onAppear {
                guard !MotionPreference.reduceMotion else { return }
                withAnimation(
                    .easeInOut(duration: 1.1)
                    .repeatForever(autoreverses: false)
                ) {
                    offset = 1.6
                }
            }
    }
}

// MARK: - Source text

/// Collapsed: a one-line preview of the selection. Expanded: the full text, selectable.
private struct SourceTextDisclosure: View {
    @EnvironmentObject private var appModel: AppModel
    var text: String
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: Spacing.x1_5) {
                    Text(L10n.t("原文"))
                        .font(AstryxFont.captionMedium)
                        .foregroundStyle(AstryxColor.textPrimary)
                    if !isExpanded {
                        Text(preview)
                            .font(AstryxFont.caption)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                    if text.count >= 80 {
                        Text(L10n.f("%@ 字", text.count.formatted()))
                            .font(AstryxFont.micro)
                            .monospacedDigit()
                            .foregroundStyle(AstryxColor.textSecondary)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .foregroundStyle(AstryxColor.textSecondary)
                .padding(.horizontal, PanelTokens.readingHorizontalPadding)
                .padding(.vertical, Spacing.x2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.quietIcon(isStatic: true))
            .accessibilityLabel(isExpanded ? L10n.t("收起原文") : L10n.t("展开原文"))

            if isExpanded {
                Rectangle()
                    .fill(AstryxColor.border)
                    .frame(height: 0.5)
                    .padding(.horizontal, PanelTokens.readingHorizontalPadding)
                ScrollView {
                    Text(text)
                        .font(AstryxFont.body)
                        .lineSpacing(4)
                        .foregroundStyle(AstryxColor.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, PanelTokens.readingHorizontalPadding)
                        .padding(.vertical, Spacing.x3)
                        .thinScroller()
                }
                .frame(maxHeight: PanelTokens.sourceMaxHeight)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .panelCard(padding: 0)
    }

    private var preview: String {
        MarkdownLinkUtils.stripMarkdownLinks(in: text)
            .split(whereSeparator: \.isNewline)
            .joined(separator: " ")
    }

    private func toggle() {
        isExpanded.toggle()
        // Let SwiftUI lay out the new size before the window measures it.
        DispatchQueue.main.async { appModel.refitPanel() }
    }
}

// MARK: - Manual input

/// Shown when nothing was selected: type or paste, then translate.
/// ⌘↩ translates, Esc closes; plain Return inserts a newline.
private struct ManualInputView: View {
    @EnvironmentObject private var appModel: AppModel
    var hint: String?
    var needsAccessibility: Bool
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x2) {
            if let hint {
                HStack(spacing: Spacing.x2) {
                    Text(hint)
                        .font(AstryxFont.caption)
                        .lineSpacing(2)
                        .foregroundStyle(AstryxColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if needsAccessibility {
                        Button(L10n.t("打开系统设置")) {
                            appModel.requestAccessibilityPermissionPrompt()
                            appModel.openAccessibilitySettings()
                        }
                            .controlSize(.small)
                    }
                }
            }

            ManualInputTextView(
                text: $text,
                placeholder: L10n.t("输入或粘贴要翻译的文字…"),
                fontSize: CGFloat(appModel.settingsStore.translationFontSize),
                onSubmit: submit,
                onEscape: { appModel.closePanel() }
            )
            .frame(
                minWidth: PanelTokens.minWidth,
                idealWidth: PanelTokens.idealWidth(for: CGFloat(appModel.settingsStore.translationFontSize)),
                minHeight: 96,
                maxHeight: 160
            )
            .panelCard(padding: PanelTokens.readingHorizontalPadding)

            HStack(spacing: Spacing.half) {
                PanelIconButton(systemName: "text.viewfinder", label: L10n.t("截图翻译")) {
                    appModel.startScreenTextCapture()
                }

                Spacer(minLength: 0)

                QuietLabelButton(title: L10n.t("翻译"), systemName: "character.bubble", shortcut: "⌘↩") {
                    submit()
                }
                .disabled(isEmpty)
            }
        }
        // The panel was sized for empty content; grow it once the box is in the tree.
        .onAppear {
            DispatchQueue.main.async { appModel.refitPanel() }
        }
    }

    private var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submit() {
        guard !isEmpty else { return }
        appModel.submitManualInput(text)
    }
}

/// Multi-line AppKit text view: SwiftUI's TextEditor has no placeholder, no
/// ⌘↩ hook, and lets Esc fall into the text system.
private struct ManualInputTextView: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var fontSize: CGFloat
    var onSubmit: () -> Void
    var onEscape: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = InputTextView()
        textView.coordinator = context.coordinator
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.font = .systemFont(ofSize: fontSize)
        textView.textColor = AstryxColor.textPrimaryNSColor
        textView.defaultParagraphStyle = MarkdownRenderer.inputParagraphStyle(fontSize: fontSize)
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.placeholder = placeholder

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        scrollView.useThinScroller()

        // Typing should work as soon as the panel appears.
        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? InputTextView else { return }
        if textView.string != text {
            textView.string = text
        }
        textView.font = .systemFont(ofSize: fontSize)
        textView.defaultParagraphStyle = MarkdownRenderer.inputParagraphStyle(fontSize: fontSize)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ManualInputTextView

        init(_ parent: ManualInputTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            textView.needsDisplay = true // placeholder visibility
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)), !textView.hasMarkedText() else {
                return false
            }
            parent.onEscape()
            return true
        }
    }

    final class InputTextView: NSTextView {
        weak var coordinator: Coordinator?
        var placeholder = ""

        override func paste(_ sender: Any?) {
            if let rich = ClipboardSelectionFallbackService.readRichMarkdown(from: .general),
               !rich.isEmpty {
                insertText(rich, replacementRange: selectedRange())
                return
            }
            super.paste(sender)
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let isReturn = event.keyCode == 36 || event.keyCode == 76
            if isReturn, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, !hasMarkedText() {
                coordinator?.parent.text = string
                coordinator?.parent.onSubmit()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard string.isEmpty, !placeholder.isEmpty else { return }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font ?? .systemFont(ofSize: NSFont.systemFontSize),
                .foregroundColor: NSColor.placeholderTextColor,
            ]
            (placeholder as NSString).draw(at: NSPoint(x: textContainerInset.width, y: textContainerInset.height), withAttributes: attributes)
        }
    }
}

// MARK: - History note

/// Marks a result reused from history, with a way to ask the provider again.
private struct HistoryNoteRow: View {
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        HStack(spacing: Spacing.x1_5) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 10))
            Text(L10n.t("来自最近记录，未重新请求"))
                .font(AstryxFont.caption)
            Spacer(minLength: 0)
            PanelIconButton(systemName: "arrow.clockwise", label: L10n.t("重新生成")) {
                appModel.regenerate()
            }
        }
        .foregroundStyle(AstryxColor.textSecondary)
        .padding(.horizontal, Spacing.x1)
    }
}

// MARK: - Follow-ups

private struct FollowUpTurnView: View {
    @EnvironmentObject private var appModel: AppModel
    var turn: FollowUpTurn
    var fontSize: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x2) {
            Rectangle()
                .fill(AstryxColor.border)
                .frame(height: 0.5)
                .padding(.top, Spacing.x1)
                .padding(.bottom, Spacing.half)

            Label {
                Text(turn.question)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "arrow.turn.down.right")
                    .foregroundStyle(AstryxColor.accent)
            }
            .font(AstryxFont.bodyMedium)
            .foregroundStyle(AstryxColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)

            switch turn.status {
            case .failed(let error):
                HStack(alignment: .top, spacing: Spacing.x2) {
                    StatusDot(tone: .danger)
                        .padding(.top, 5)
                        .accessibilityHidden(true)
                    Text(error)
                        .font(AstryxFont.body)
                        .lineSpacing(3)
                        .foregroundStyle(AstryxColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    PanelIconButton(systemName: "arrow.clockwise", label: L10n.t("重试")) {
                        appModel.retryFollowUp(id: turn.id)
                    }
                    .disabled(appModel.panelState.isLoading)
                    // Center the 28pt button on the first line, level with the dot.
                    .alignmentGuide(.top) { $0[VerticalAlignment.center] - 8.5 }
                }
            case .waiting(let activity):
                let statusText = Self.waitingText(for: activity)
                HStack(spacing: Spacing.x1_5) {
                    StreamingPulseDot()
                    Text(statusText)
                        .font(AstryxFont.caption)
                        .foregroundStyle(AstryxColor.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(statusText)
            case .streaming(let answer), .completed(let answer):
                MarkdownTextView(markdown: answer, fontSize: fontSize)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private static func waitingText(for activity: LLMActivity?) -> String {
        switch activity {
        case .thinking:
            L10n.t("模型正在思考…")
        case .searching:
            L10n.t("正在联网搜索相关背景…")
        case nil:
            L10n.t("正在回答…")
        }
    }
}

/// Single-line question field. Return sends, Esc closes the panel; while a request
/// runs, the trailing button stops it.
private struct FollowUpInputBar: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var question = ""
    @State private var isFocused = false

    var body: some View {
        HStack(spacing: Spacing.x1_5) {
            FollowUpTextField(
                text: $question,
                placeholder: L10n.t("继续追问…"),
                onFocusChange: { isFocused = $0 },
                onSubmit: submit,
                onEscape: { appModel.closePanel() }
            )
            .frame(maxWidth: .infinity)

            if appModel.panelState.isLoading {
                PanelIconButton(systemName: "stop.circle", label: L10n.t("停止")) {
                    appModel.cancelCurrentRequest()
                }
            } else {
                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: PanelTokens.iconSize, weight: .semibold))
                        .foregroundStyle(canSend ? AstryxColor.accent : AstryxColor.textDisabled)
                        .panelIconButton()
                }
                .buttonStyle(.quietIcon)
                .disabled(!canSend)
                .help(L10n.t("发送"))
                .accessibilityLabel(L10n.t("发送追问"))
            }
        }
        .padding(.leading, Spacing.x3)
        .padding(.trailing, Spacing.x1)
        .padding(.vertical, Spacing.x1)
        .background(
            RoundedRectangle(cornerRadius: PanelTokens.cardRadius, style: .continuous)
                .fill(PanelTokens.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: PanelTokens.cardRadius, style: .continuous)
                .strokeBorder(isFocused ? AstryxColor.accent : AstryxColor.border, lineWidth: isFocused ? 1.5 : 0.5)
        )
        .animation(AstryxMotion.quick, value: isFocused)
    }

    private var canSend: Bool {
        appModel.panelState.canAskFollowUp
            && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submit() {
        guard canSend else { return }
        if appModel.askFollowUp(question) {
            question = ""
        }
    }
}

/// AppKit field so Return/Esc are handled explicitly: SwiftUI's TextField would let
/// Esc fall into the text system, and Return must not fire mid-IME composition.
private struct FollowUpTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onFocusChange: (Bool) -> Void
    var onSubmit: () -> Void
    var onEscape: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> FocusAwareTextField {
        let field = FocusAwareTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = AstryxColor.textPrimaryNSColor
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingHead
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.onFocusChange = { focused in
            DispatchQueue.main.async {
                context.coordinator.parent.onFocusChange(focused)
            }
        }
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: FocusAwareTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    final class FocusAwareTextField: NSTextField {
        var onFocusChange: ((Bool) -> Void)?

        override func becomeFirstResponder() -> Bool {
            let result = super.becomeFirstResponder()
            if result {
                onFocusChange?(true)
            }
            return result
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FollowUpTextField

        init(_ parent: FollowUpTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.onFocusChange(false)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if textView.hasMarkedText() {
                return false
            }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.text = textView.string
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true
            default:
                return false
            }
        }
    }
}
