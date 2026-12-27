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
    static let maxHeight: CGFloat = 440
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

struct FloatingPanelView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var shakeOffset: CGFloat = 0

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
                .padding(.top, Spacing.x3)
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
        .onExitCommand { appModel.closePanel() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if let error = appModel.panelState.errorMessage, !error.isEmpty {
            errorView(error)
                .transition(panelContentTransition)
        } else if appModel.panelState.phase == .input {
            ManualInputView()
                .transition(panelContentTransition)
        } else if appModel.panelState.isLoading && !hasResult {
            loadingView
                .transition(panelContentTransition)
        } else {
            resultView
                .transition(panelContentTransition)
        }
    }

    private var panelContentTransition: AnyTransition {
        // Pure opacity swap avoids vertical jump when first streamed tokens arrive.
        .opacity
    }

    private var resultView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: Spacing.x3) {
                        MarkdownTextView(markdown: displayText, fontSize: fontSize)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if appModel.panelState.isLoading && appModel.panelState.followUps.isEmpty {
                            StreamingIndicatorRow(chunkProgress: appModel.panelState.chunkProgress)
                                .transition(.opacity)
                        }

                        ForEach(appModel.panelState.followUps) { turn in
                            FollowUpTurnView(turn: turn, fontSize: fontSize)
                        }
                    }

                    Color.clear
                        .frame(height: 0)
                        .id(Self.scrollBottomID)
                }
                .padding(.horizontal, PanelTokens.readingHorizontalPadding)
                .padding(.vertical, PanelTokens.readingVerticalPadding)
                .thinScroller()
            }
            .background(
                RoundedRectangle(cornerRadius: PanelTokens.cardRadius, style: .continuous)
                    .fill(PanelTokens.cardFill)
            )
            .clipShape(RoundedRectangle(cornerRadius: PanelTokens.cardRadius, style: .continuous))
            .hairlineBorder(cornerRadius: PanelTokens.cardRadius)
            .onChange(of: appModel.panelState.followUps) { _ in
                proxy.scrollTo(Self.scrollBottomID, anchor: .bottom)
            }
        }
        .frame(
            minWidth: PanelTokens.minWidth,
            idealWidth: PanelTokens.idealWidth(for: fontSize),
            maxHeight: PanelTokens.maxHeight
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
        hasResult
            && appModel.panelState.lastAction != nil
            && (appModel.panelState.errorMessage?.isEmpty ?? true)
    }

    private var loadingView: some View {
        VStack(alignment: .leading, spacing: Spacing.x2_5) {
            HStack(spacing: Spacing.x2) {
                LoadingStageLabel(
                    action: appModel.panelState.lastAction ?? .translate,
                    activity: appModel.panelState.activity,
                    targetLanguage: appModel.panelState.targetLanguage,
                    providerName: appModel.panelState.activeProviderName,
                    chunkProgress: appModel.panelState.chunkProgress,
                    startedAt: appModel.panelState.requestStartedAt
                )
                Spacer(minLength: 0)
                PanelIconButton(systemName: "stop.circle", label: L10n.t("停止")) {
                    appModel.cancelCurrentRequest()
                }
            }

            if let progress = appModel.panelState.chunkProgress, progress.total > 1 {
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
    private func errorView(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.x2) {
                Image(systemName: Tone.danger.icon)
                    .foregroundStyle(Color(nsColor: .systemRed))
                    .accessibilityHidden(true)
                Text(message)
                    .foregroundStyle(AstryxColor.textPrimary)
                    .font(AstryxFont.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Spacing.x2) {
                Spacer(minLength: 0)

                if appModel.panelState.errorSystemSettingsURL != nil {
                    Button(L10n.t("打开系统设置")) { appModel.openErrorSystemSettings() }
                }

                if appModel.panelState.errorNeedsSettings {
                    Button(L10n.t("打开设置")) { appModel.openSettingsWindow() }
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
        .accessibilityLabel(L10n.t("出错了"))
        .accessibilityValue(message)
        .onAppear {
            guard !MotionPreference.reduceMotion else { return }
            triggerShake()
        }
    }

    // MARK: - Shake Animation

    private func triggerShake() {
        withAnimation(AstryxMotion.quick) { shakeOffset = 6 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            withAnimation(AstryxMotion.quick) { shakeOffset = -5 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            withAnimation(AstryxMotion.quick) { shakeOffset = 3 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
            withAnimation(AstryxMotion.quick) { shakeOffset = -2 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
            // Momentum settle — underdamped only because the shake carried velocity.
            withAnimation(.astryxSpring(response: 0.18, damping: 0.82)) { shakeOffset = 0 }
        }
    }

    // MARK: - Helpers

    private var contentStateKey: String {
        if let error = appModel.panelState.errorMessage, !error.isEmpty {
            return "error"
        }
        if appModel.panelState.phase == .input {
            return "input"
        }
        if appModel.panelState.isLoading && !hasResult {
            return "loading"
        }
        return "result:\(hasResult)"
    }

    private var hasResult: Bool {
        !appModel.panelState.resultText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

        if appModel.panelState.lastAction == .translate,
           appModel.panelState.appliedGlossaryCount > 0 {
            return FooterMeta(
                icon: "star.fill",
                text: L10n.f("已套用 %@ 条术语", appModel.panelState.appliedGlossaryCount.formatted())
            )
        }

        if appModel.panelState.lastAction == .explain,
           let source = appModel.panelState.lookupSource {
            let hasSentence = !(source.sentence?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let appName = source.appName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if hasSentence && !appName.isEmpty {
                return FooterMeta(icon: "text.quote", text: L10n.f("已结合「%@」的所在句子上下文", appName))
            } else if hasSentence {
                return FooterMeta(icon: "text.quote", text: L10n.t("已结合所在句子上下文"))
            } else if !appName.isEmpty {
                return FooterMeta(icon: "app", text: L10n.f("来源应用：%@", appName))
            }
        }

        return nil
    }

    private var noticeText: String? {
        footerMetaRow?.text
    }

    private var displayText: String {
        let trimmed = appModel.panelState.resultText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? " " : trimmed
    }

    private var accessibilityLabel: String {
        let action = appModel.panelState.lastAction ?? .translate
        if appModel.panelState.isLoading {
            return action.inProgressAccessibilityLabel
        }
        if let error = appModel.panelState.errorMessage, !error.isEmpty {
            return action.failedTitle
        }
        if hasResult {
            return action.resultTitle
        }
        return action.windowTitle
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
        appModel.panelState.lastAction != nil && appModel.panelState.lastInputText != nil
    }
}

struct FloatingPanelTitlebarView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var didCopy = false
    @State private var copyResetTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: Spacing.x2) {
            if appModel.panelState.lastAction != nil {
                PanelModeSwitch()
            }

            if let target = appModel.panelState.targetLanguage, appModel.panelState.lastAction == .translate {
                TargetLanguageMenu(current: target)
            }

            if shouldShowStatus {
                HStack(spacing: Spacing.x1) {
                    statusIcon

                    if let activityTitle {
                        Text(activityTitle)
                            .font(AstryxFont.microMedium)
                            .tracking(TypeRhythm.microTracking)
                            .foregroundStyle(statusTone.color)
                            .lineLimit(1)
                    }
                }
                .padding(.leading, Spacing.x1_5)
                .padding(.trailing, activityTitle == nil ? Spacing.x1_5 : Spacing.x2)
                .padding(.vertical, 3)
                .background(Capsule(style: .continuous).fill(statusTone.mutedFill))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(headerTitle)
                .transition(.opacity.combined(with: .offset(y: 4)))
            }

            Spacer(minLength: Spacing.x2)

            if appModel.canStarResult {
                let starred = appModel.isResultStarred
                Button(action: { appModel.toggleResultStarred() }) {
                    Image(systemName: starred ? "star.fill" : "star")
                        .font(.system(size: PanelTokens.iconSize, weight: .medium))
                        .foregroundStyle(starred ? AstryxColor.accent : AstryxColor.textSecondary)
                        .panelIconButton()
                }
                .buttonStyle(.quietIcon)
                .help(starred ? L10n.t("不再记住这个译法") : L10n.t("记住这个译法，以后翻译照用"))
                .accessibilityLabel(starred ? L10n.t("从术语表移除") : L10n.t("加入术语表"))
                .transition(.opacity)
            }

            Button(action: { appModel.togglePanelPinned() }) {
                Image(systemName: appModel.isPanelPinned ? "pin.fill" : "pin")
                    .font(.system(size: PanelTokens.iconSize, weight: .medium))
                    .rotationEffect(.degrees(45))
                    .foregroundStyle(appModel.isPanelPinned ? AstryxColor.accent : AstryxColor.textSecondary)
                    .panelIconButton()
            }
            .buttonStyle(.quietIcon)
            .help(appModel.isPanelPinned ? L10n.t("取消固定：点击窗口外会关闭") : L10n.t("固定：点击窗口外不关闭"))
            .accessibilityLabel(appModel.isPanelPinned ? L10n.t("取消固定窗口") : L10n.t("固定窗口"))

            Button(action: copyResultIfPossible) {
                ContextualIconSwap(
                    isActive: didCopy,
                    activeSystemName: "checkmark",
                    inactiveSystemName: "doc.on.doc",
                    // doc.on.doc draws taller than pin at the same point size.
                    size: PanelTokens.iconSize - 1
                )
                .foregroundStyle(copyGlyphColor)
                .panelIconButton()
            }
            .buttonStyle(.quietIcon)
            .accessibilityLabel(didCopy ? L10n.t("已复制") : L10n.t("复制结果"))
            .disabled(!canCopy)
            .help(didCopy ? L10n.t("已复制") : L10n.t("复制"))
        }
        .frame(height: 32)
        .padding(.trailing, PanelTokens.horizontalPadding)
        .tint(AstryxColor.accent)
        .animation(AstryxMotion.smooth, value: shouldShowStatus)
        .accessibilityElement(children: .contain)
        .onDisappear { copyResetTask?.cancel() }
    }

    @ViewBuilder
    private var statusIcon: some View {
        ZStack {
            if let error = appModel.panelState.errorMessage, !error.isEmpty {
                Image(systemName: Tone.danger.icon)
                    .foregroundStyle(Tone.danger.color)
                    .font(.system(size: 12))
                    .transition(statusIconTransition)
            } else if appModel.panelState.isLoading {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 12, height: 12)
                    .transition(statusIconTransition)
            } else if hasResult {
                Image(systemName: Tone.success.icon)
                    .foregroundStyle(Tone.success.color)
                    .font(.system(size: 12))
                    .transition(statusIconTransition)
            }
        }
        .frame(width: 12, height: 12)
        .animation(AstryxMotion.icon, value: contentStatusKey)
        .accessibilityHidden(true)
    }

    private var statusIconTransition: AnyTransition {
        .opacity
            .combined(with: .scale(scale: 0.25))
    }

    private var contentStatusKey: String {
        if let error = appModel.panelState.errorMessage, !error.isEmpty { return "error" }
        if appModel.panelState.isLoading { return "loading" }
        if hasResult { return "result" }
        return "idle"
    }

    /// Always shown, like pin; dimmed until there is a finished result to copy.
    private var canCopy: Bool {
        !appModel.panelState.isLoading && hasResult
    }

    private var copyGlyphColor: Color {
        if didCopy { return Tone.success.color }
        return canCopy ? AstryxColor.textSecondary : AstryxColor.textDisabled
    }

    private func copyResultIfPossible() {
        guard canCopy else { return }
        appModel.copyResultRichTextToPasteboard()
        didCopy = true
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            didCopy = false
        }
    }

    private var hasResult: Bool {
        !appModel.panelState.resultText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var shouldShowStatus: Bool {
        appModel.panelState.isLoading || (appModel.panelState.errorMessage?.isEmpty == false)
    }

    private var statusTone: Tone {
        (appModel.panelState.errorMessage?.isEmpty == false) ? .danger : .neutral
    }

    /// The mode switch already names the action, so the badge only spells out
    /// thinking/searching and failures.
    private var activityTitle: String? {
        if let error = appModel.panelState.errorMessage, !error.isEmpty {
            return (appModel.panelState.lastAction ?? .translate).failedTitle
        }
        guard appModel.panelState.isLoading else { return nil }
        switch appModel.panelState.activity {
        case .thinking: return L10n.t("思考中")
        case .searching: return L10n.t("搜索中")
        case nil:
            if let progress = appModel.panelState.chunkProgress, progress.total > 1 {
                return L10n.f("%@ / %@", progress.completed.formatted(), progress.total.formatted())
            }
            return nil
        }
    }

    private var headerTitle: String {
        let action = appModel.panelState.lastAction ?? .translate
        if let error = appModel.panelState.errorMessage, !error.isEmpty {
            return action.failedTitle
        }
        if appModel.panelState.isLoading {
            switch appModel.panelState.activity {
            case .thinking: return L10n.t("思考中")
            case .searching: return L10n.t("搜索中")
            case nil: return action.inProgressTitle
            }
        }
        return action.displayName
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
    var action: PanelAction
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
        switch action {
        case .translate:
            if let target = targetLanguage?.displayName {
                if let providerName, !providerName.isEmpty {
                    return L10n.f("正在用 %1$@ 译为「%2$@」…", providerName, target)
                }
                return L10n.f("正在译为「%@」…", target)
            }
            return L10n.t("正在翻译…")
        case .explain:
            if let providerName, !providerName.isEmpty {
                return L10n.f("正在用 %@ 解释…", providerName)
            }
            return L10n.t("正在解释…")
        }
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

// MARK: - Mode switch

/// Translate / explain toggle; switching reruns the same selection.
private struct PanelModeSwitch: View {
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        Picker(L10n.t("模式"), selection: selection) {
            ForEach(PanelAction.allCases, id: \.self) { action in
                Text(action.displayName).tag(action)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
    }

    private var selection: Binding<PanelAction> {
        Binding(
            get: { appModel.panelState.lastAction ?? .translate },
            set: { action in
                guard action != appModel.panelState.lastAction else { return }
                appModel.switchAction(to: action)
            }
        )
    }
}

// MARK: - Target language

/// Shows where the translation is going; picking another language retranslates.
private struct TargetLanguageMenu: View {
    @EnvironmentObject private var appModel: AppModel
    var current: TranslationLanguage

    var body: some View {
        Menu {
            ForEach(TranslationLanguage.allCases) { language in
                Button {
                    appModel.retranslate(to: language)
                } label: {
                    if language == current {
                        Label(language.displayName, systemImage: "checkmark")
                    } else {
                        Text(language.displayName)
                    }
                }
            }
        } label: {
            Label(current.displayName, systemImage: "arrow.right")
                .font(AstryxFont.microMedium)
                .tracking(TypeRhythm.microTracking)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .tint(AstryxColor.textSecondary)
        .controlSize(.small)
        .foregroundStyle(AstryxColor.textSecondary)
        .padding(.horizontal, Spacing.x2)
        .padding(.vertical, 2)
        .background(Capsule(style: .continuous).fill(AstryxColor.overlayHover))
        .fixedSize()
        .help(L10n.t("译文语言"))
        .accessibilityLabel(L10n.f("译文语言：%@", current.displayName))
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

/// Shown when nothing was selected: type or paste, then translate or explain.
/// ⌘↩ translates, Esc closes; plain Return inserts a newline.
private struct ManualInputView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x2) {
            if let hint = appModel.panelState.inputHint {
                HStack(spacing: Spacing.x2) {
                    Text(hint)
                        .font(AstryxFont.caption)
                        .lineSpacing(2)
                        .foregroundStyle(AstryxColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if appModel.panelState.inputNeedsAccessibility {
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
                onSubmit: { submit(.translate) },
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
                PanelIconButton(systemName: "text.viewfinder", label: L10n.t("截图识别")) {
                    appModel.startScreenTextCapture()
                }

                Spacer(minLength: 0)

                QuietLabelButton(title: L10n.t("解释"), systemName: "questionmark.circle") {
                    submit(.explain)
                }
                .disabled(isEmpty)

                QuietLabelButton(title: L10n.t("翻译"), systemName: "character.bubble", shortcut: "⌘↩") {
                    submit(.translate)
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

    private func submit(_ action: PanelAction) {
        guard !isEmpty else { return }
        appModel.submitManualInput(text, action: action)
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

            if let error = turn.errorMessage {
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
            } else if turn.answer.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(L10n.t("正在回答"))
            } else {
                MarkdownTextView(markdown: turn.answer, fontSize: fontSize)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Single-line question field. Return sends, Esc closes the panel; while a request
/// runs, the trailing button stops it.
private struct FollowUpInputBar: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var question = ""

    var body: some View {
        HStack(spacing: Spacing.x1_5) {
            FollowUpTextField(
                text: $question,
                placeholder: L10n.t("继续追问…"),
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
        .hairlineBorder(cornerRadius: PanelTokens.cardRadius)
    }

    private var canSend: Bool {
        appModel.panelState.canAskFollowUp
            && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submit() {
        guard canSend else { return }
        appModel.askFollowUp(question)
        question = ""
    }
}

/// AppKit field so Return/Esc are handled explicitly: SwiftUI's TextField would let
/// Esc fall into the text system, and Return must not fire mid-IME composition.
private struct FollowUpTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onSubmit: () -> Void
    var onEscape: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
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
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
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
