import AppKit
import Combine
import Foundation
import WhyTextCore

@MainActor
final class AppModel: ObservableObject {
    enum SelectionDiagnosticsState: Equatable {
        case idle
        case pending(message: String, task: Task<Void, Never>)
        case completed(report: String, textPreview: String, updatedAt: Date)

        static func == (lhs: SelectionDiagnosticsState, rhs: SelectionDiagnosticsState) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle):
                true
            case (.pending(let lm, _), .pending(let rm, _)):
                lm == rm
            case (.completed(let lr, let lp, let ld), .completed(let rr, let rp, let rd)):
                lr == rr && lp == rp && ld == rd
            default:
                false
            }
        }
    }

    private enum ScreenCaptureState {
        case idle
        case capturing
    }

    @Published var panelState = PanelState()
    @Published private(set) var selectionDiagnostics: SelectionDiagnosticsState = .idle
    /// Pinned panels ignore clicks outside them; persists across panel openings.
    @Published var isPanelPinned: Bool = false
    /// The page the settings window shows; set before opening it to land on a page.
    @Published var settingsPane: SettingsPane = .general
    /// Why a shortcut isn't active, if it isn't. Kept as state, not text, so the
    /// message follows the interface language.
    @Published private(set) var hotKeyIssue: HotKeyIssue?
    @Published private(set) var ocrHotKeyIssue: HotKeyIssue?

    var settingsStore: SettingsStore
    let historyStore: HistoryStore
    let readingMemory: ReadingMemoryStore
    let updateChecker = UpdateChecker()

    private let selectionService: AccessibilitySelectionService
    private let selectionReader: SelectionReader
    private let panelController: FloatingPanelController
    private let selectionBubbleController: SelectionBubbleController
    private let hotKeyManager: HotKeyManager
    private let ocrHotKeyManager = HotKeyManager(id: 2)
    private let screenTextRecognizer = ScreenTextRecognizer()
    private var screenCaptureState: ScreenCaptureState = .idle
    private var openPanelTask: Task<Void, Never>?
    private let settingsWindowController: SettingsWindowController
    private let llmClient: LLMClient
    private let connectivityProbe: ProviderConnectivityProbe
    private let translationSession: TranslationSession
    private let selectionAutoPopup: SelectionAutoPopupCoordinator

    private var cancellables = Set<AnyCancellable>()

    init(
        settingsStore: SettingsStore = SettingsStore(),
        historyStore: HistoryStore = HistoryStore(),
        readingMemory: ReadingMemoryStore = ReadingMemoryStore(),
        selectionService: AccessibilitySelectionService = AccessibilitySelectionService(),
        selectionReader: SelectionReader? = nil,
        llmClient: LLMClient = LLMClient(),
        panelController: FloatingPanelController = FloatingPanelController(),
        selectionBubbleController: SelectionBubbleController = SelectionBubbleController()
    ) {
        let resolvedSelectionReader = selectionReader ?? SelectionReader(accessibility: selectionService)
        self.settingsStore = settingsStore
        self.historyStore = historyStore
        self.readingMemory = readingMemory
        self.selectionService = selectionService
        self.selectionReader = resolvedSelectionReader
        self.panelController = panelController
        self.selectionBubbleController = selectionBubbleController
        self.settingsWindowController = SettingsWindowController()
        self.llmClient = llmClient
        self.connectivityProbe = ProviderConnectivityProbe(llmClient: llmClient)
        self.translationSession = TranslationSession(promptRunner: PromptRunner(llmClient: llmClient))
        self.selectionAutoPopup = SelectionAutoPopupCoordinator(
            selectionReader: resolvedSelectionReader,
            selectionBubbleController: selectionBubbleController
        )
        self.hotKeyManager = HotKeyManager()

        selectionAutoPopup.isPanelVisible = { [weak panelController] in
            panelController?.isVisible ?? false
        }
        selectionAutoPopup.onBubbleShown = { [weak self] in
            self?.prewarmActiveProviderConnection()
        }

        BubbleDebugLog.log(
            "startup axTrusted=\(selectionService.status() == .trusted) autoPopupSetting=\(settingsStore.autoPopupOnSelection) version=\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?") path=\(Bundle.main.bundlePath)"
        )

        settingsStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        historyStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        readingMemory.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        updateChecker.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        settingsStore.$autoCheckForUpdates
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.updateChecker.setAutomaticChecks(enabled: enabled)
            }
            .store(in: &cancellables)

        // `@Published` sinks emit the current value on subscribe — that installs monitors once.
        settingsStore.$autoPopupOnSelection
            .sink { [weak self] enabled in
                self?.selectionAutoPopup.setEnabled(enabled)
            }
            .store(in: &cancellables)

        settingsStore.$interfaceLanguage
            .sink { [weak self] language in
                L10n.language = language
                self?.settingsWindowController.refreshTitle()
            }
            .store(in: &cancellables)

        // Both at once: the screenshot shortcut must not reuse the main one.
        settingsStore.$hotKeyShortcut
            .combineLatest(settingsStore.$ocrHotKeyShortcut)
            .sink { [weak self] main, ocr in
                self?.registerHotKeys(main: main, ocr: ocr)
            }
            .store(in: &cancellables)
        hotKeyManager.onPressed = { [weak self] in
            Task { @MainActor in
                self?.openPanelFromHotKey()
            }
        }

        ocrHotKeyManager.onPressed = { [weak self] in
            Task { @MainActor in
                self?.startScreenTextCapture()
            }
        }

        selectionBubbleController.onTranslate = { [weak self] bubbleFrame in
            Task { @MainActor in
                self?.openPanelFromSelectionBubble(bubbleFrame: bubbleFrame)
            }
        }

        panelController.shouldCloseOnOutsideClick = { [weak self] in
            self?.isPanelPinned == false
        }

        panelController.onOutsideClick = { [weak self] in
            Task { @MainActor in
                self?.closePanel()
            }
        }

        panelController.onDidClose = { [weak self] in
            Task { @MainActor in
                self?.openPanelTask?.cancel()
                self?.openPanelTask = nil
                self?.translationSession.cancel(discardCallbacks: true)
                self?.selectionAutoPopup.handlePanelDidClose()
            }
        }

        // A menu bar app shows nothing when opened. Until setup is done, open
        // Settings on launch so a first-time user sees what to do next.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isSetupComplete, !UISnapshotHarness.isActive else { return }
            self.openSettingsWindow(pane: .general)
        }
    }

    /// The current provider exists and has an API key — the one step a lookup can't succeed without.
    var hasUsableProvider: Bool {
        guard let provider = settingsStore.selectedProvider else { return false }
        return !settingsStore.apiKey(for: provider.id).isEmpty
    }

    var isSetupComplete: Bool {
        hasUsableProvider && accessibilityStatus() == .trusted
    }

    func prewarmActiveProviderConnection() {
        guard hasUsableProvider, let provider = settingsStore.selectedProvider else { return }
        llmClient.prewarmConnection(for: provider)
    }

    func selectProvider(id: UUID) {
        guard settingsStore.providers.contains(where: { $0.id == id }) else { return }
        settingsStore.selectedProviderID = id
        prewarmActiveProviderConnection()
    }

    func openPanelFromMenu() {
        openPanelFromHotKey()
    }

    func openSettingsWindow(pane: SettingsPane? = nil) {
        if let pane { settingsPane = pane }
        // System shortcuts may have changed since launch.
        registerHotKeys(main: settingsStore.hotKeyShortcut, ocr: settingsStore.ocrHotKeyShortcut)
        settingsWindowController.show {
            SettingsView()
                .environmentObject(self)
        }
    }

    func requestAccessibilityPermissionPrompt() {
        selectionService.requestPermissionPrompt()
    }

    func relaunchApp() {
        let appURL = Bundle.main.bundleURL

        let task = Process()
        task.launchPath = "/usr/bin/open"
        task.arguments = [appURL.path]
        try? task.run()

        NSApp.terminate(nil)
    }

    func openPanelFromHotKey() {
        openPanelTask?.cancel()
        openPanelTask = Task { @MainActor [weak self] in
            await self?.openPanelFlow()
        }
    }

    private func openPanelFromSelectionBubble(bubbleFrame: NSRect?) {
        let pending = selectionAutoPopup.pendingResult
        let fallbackText = AccessibilitySelectionHelpers.sanitizeSelectedText(pending.text)
        guard !fallbackText.isEmpty else { return }

        openPanelTask?.cancel()
        openPanelTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let enriched = await self.selectionReader.enrichSelectionIfNeeded(pending)
            guard !Task.isCancelled else { return }
            let selectedText = AccessibilitySelectionHelpers.sanitizeSelectedText(enriched.text)
            guard !selectedText.isEmpty else { return }

            self.presentPanel(
                selectedText: selectedText,
                selectionRect: enriched.anchorRect,
                emergingFrom: bubbleFrame
            )
            self.panelState.lookupInput = .bubble
            self.panelState.lookupSource = enriched.source
            self.run()
        }
    }

    private func openPanelFlow() async {
        let selectedText: String
        var source: LookupSource?
        var selectionRect: CGRect?
        do {
            let selection = try await selectionReader.readSelectedText(
                allowClipboardFallback: true,
                preferRichFormatting: true
            )
            guard !Task.isCancelled else { return }
            selectedText = AccessibilitySelectionHelpers.sanitizeSelectedText(selection.text)
            source = selection.source
            selectionRect = selection.anchorRect
        } catch SelectionError.notTrusted {
            guard !Task.isCancelled else { return }
            openManualInput(
                hint: L10n.t("未授权辅助功能，读不到选中文本。可以直接输入或粘贴："),
                needsAccessibility: true
            )
            return
        } catch {
            guard !Task.isCancelled else { return }
            selectedText = ""
        }

        guard !Task.isCancelled else { return }
        guard !selectedText.isEmpty else {
            openManualInput()
            return
        }

        presentPanel(selectedText: selectedText, selectionRect: selectionRect)
        panelState.lookupInput = .selection
        panelState.lookupSource = source
        run()
    }

    /// Opens the panel with a text box; used when nothing is selected.
    func openManualInput(hint: String? = nil, needsAccessibility: Bool = false) {
        let source = Self.frontmostAppSource()
        presentPanel()
        panelState.lookupInput = .manual
        panelState.lookupSource = source
        panelState.content = .input(hint: hint, needsAccessibility: needsAccessibility)
        prewarmActiveProviderConnection()
    }

    func submitManualInput(_ text: String) {
        let input = AccessibilitySelectionHelpers.sanitizeSelectedText(text)
        guard !input.isEmpty else { return }
        panelState.selectedText = input
        run()
        DispatchQueue.main.async { [weak self] in self?.refitPanel() }
    }

    /// Drag out a screen region, read its text on-device, and translate it.
    func startScreenTextCapture() {
        guard case .idle = screenCaptureState else { return }
        screenCaptureState = .capturing

        // Keep our own windows out of the shot.
        openPanelTask?.cancel()
        openPanelTask = nil
        closePanel()
        selectionAutoPopup.hideBubble()

        let source = Self.frontmostAppSource()
        Task { @MainActor in
            defer { screenCaptureState = .idle }
            do {
                let preferred = [settingsStore.primaryLanguage, settingsStore.secondaryLanguage]
                guard let text = try await screenTextRecognizer.captureAndRecognize(preferred: preferred) else {
                    return // cancelled
                }
                presentPanel(selectedText: text)
                panelState.lookupInput = .screenshot
                panelState.lookupSource = source
                run()
            } catch {
                let action: PanelErrorAction
                if case ScreenTextRecognizer.RecognitionError.permissionDenied = error {
                    action = .openSystemSettings(ScreenTextRecognizer.screenRecordingSettingsURL)
                } else {
                    action = .none
                }
                presentPanel(errorMessage: error.localizedDescription, errorAction: action)
            }
        }
    }

    func openErrorSystemSettings() {
        guard let url = panelState.errorSystemSettingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    /// `selectionRect` (Accessibility coordinates) places the panel beside the text;
    /// `emergingFrom` is the bubble's frame when the panel grows out of it.
    private func presentPanel(
        selectedText: String = "",
        errorMessage: String? = nil,
        errorAction: PanelErrorAction = .none,
        selectionRect: CGRect? = nil,
        emergingFrom bubbleFrame: NSRect? = nil
    ) {
        openPanelTask?.cancel()
        openPanelTask = nil
        selectionAutoPopup.hideBubble()
        translationSession.cancel(discardCallbacks: true)

        panelState = PanelState()
        panelState.selectedText = selectedText
        if let errorMessage {
            panelState.content = .error(PanelError(message: errorMessage, action: errorAction))
        } else {
            panelState.content = .loading(PanelLoadingState())
        }

        let point = NSEvent.mouseLocation
        panelController.show(at: point, selectionRect: selectionRect, emergingFrom: bubbleFrame) {
            FloatingPanelTitlebarView()
                .environmentObject(self)
        } content: {
            FloatingPanelView()
                .environmentObject(self)
        }
    }

    func closePanel() {
        openPanelTask?.cancel()
        openPanelTask = nil
        translationSession.cancel(discardCallbacks: true)
        panelController.close()
    }

    func togglePanelPinned() {
        isPanelPinned.toggle()
    }

    /// Re-measure the panel after content changes size outside of streaming.
    func refitPanel() {
        panelController.refit(force: true)
    }

    func schedulePanelRefit(force: Bool = false) {
        panelController.scheduleRefit(force: force)
    }

    /// The result plus any follow-up exchanges, as Markdown.
    private var transcriptMarkdown: String {
        var parts = [panelState.resultText.trimmingCharacters(in: .whitespacesAndNewlines)]
        for turn in panelState.followUps where !turn.answer.isEmpty {
            parts.append("**" + L10n.f("问：%@", turn.question) + "**")
            parts.append(turn.answer.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return parts.joined(separator: "\n\n")
    }

    func copyResultRichTextToPasteboard() {
        guard !panelState.resultText.isEmpty else { return }

        let fontSize = CGFloat(settingsStore.translationFontSize)
        MarkdownRenderer.writeToPasteboard(transcriptMarkdown, fontSize: fontSize)
    }

    /// `target` overrides the automatic direction for translations. Identical earlier
    /// requests are served from history unless `bypassHistory` is set.
    /// `enableReasoning` overrides the global `enableTranslationReasoning` preference for this run.
    func run(target: TranslationLanguage? = nil, bypassHistory: Bool = false, enableReasoning: Bool? = nil) {
        guard let preflight = preflightForTranslation() else {
            translationSession.cancel(discardCallbacks: true)
            return
        }

        let targetLanguage = target ?? TranslationDirection.target(
            for: preflight.selectedText,
            primary: settingsStore.primaryLanguage,
            secondary: settingsStore.secondaryLanguage
        )

        let matchedGlossary = GlossaryMatcher.matches(
            in: preflight.selectedText,
            entries: readingMemory.glossary,
            targetLanguage: targetLanguage.rawValue
        )
        let glossaryHint = GlossaryMatcher.hint(for: matchedGlossary)

        let template = settingsStore.translatePromptTemplate
        let translateReasoning = enableReasoning ?? settingsStore.enableTranslationReasoning

        panelState.targetLanguage = targetLanguage
        panelState.usedReasoning = translateReasoning
        panelState.lastInputText = preflight.selectedText
        panelState.noticeMessage = nil
        panelState.appliedGlossaryCount = matchedGlossary.count
        panelState.activeProviderName = preflight.provider.name.isEmpty ? nil : preflight.provider.name
        panelState.activeModelName = preflight.provider.model.isEmpty ? nil : preflight.provider.model
        panelState.content = .loading(PanelLoadingState(startedAt: Date()))

        let historyKey = HistoryCacheKey(
            targetLanguage: targetLanguage,
            providerID: preflight.provider.id,
            baseURL: preflight.provider.baseURL,
            model: preflight.provider.model,
            apiMode: preflight.provider.apiMode,
            template: template,
            maxInputCharacters: settingsStore.maxInputCharacters,
            splitLongInput: settingsStore.splitLongInput,
            glossaryHint: glossaryHint,
            temperature: translateReasoning ? nil : preflight.provider.effectiveTranslationTemperature,
            reasoningEnabled: translateReasoning ? true : nil
        )

        let lookup = PendingLookup(
            sessionID: panelState.lookupSessionID,
            input: panelState.lookupInput,
            source: panelState.lookupSource ?? LookupSource(),
            targetLanguage: targetLanguage,
            sourceText: preflight.selectedText
        )

        if settingsStore.saveHistory, !bypassHistory,
           let entry = historyStore.lookup(key: historyKey, sourceText: preflight.selectedText) {
            translationSession.cancel(discardCallbacks: true)
            apply(entry)
            var refreshed = entry
            refreshed.date = Date()
            historyStore.record(refreshed)
            remember(lookup, resultText: entry.resultText)
            return
        }

        // The first partial of a run may need to shrink a panel left tall by the
        // previous result; after that, growth-only refits are enough.
        var didRefitThisRun = false

        translationSession.run(
            template: template,
            selectedText: preflight.selectedText,
            targetLanguage: targetLanguage,
            provider: preflight.provider,
            apiKey: preflight.apiKey,
            maxInputCharacters: settingsStore.maxInputCharacters,
            splitLongInput: settingsStore.splitLongInput,
            enableStreaming: settingsStore.enableStreaming,
            enableReasoning: translateReasoning,
            glossary: readingMemory.glossary,
            onNotice: { [weak self] notice in
                self?.panelState.noticeMessage = notice
            },
            onActivity: { [weak self] activity in
                self?.panelState.updateLoading { $0.activity = activity }
            },
            onProgress: { [weak self] progress in
                guard let self else { return }
                switch self.panelState.content {
                case .loading(var loading):
                    loading.chunkProgress = progress
                    self.panelState.content = .loading(loading)
                case .result(var result):
                    if case .translating = result.streaming {
                        result.streaming = .translating(chunkProgress: progress)
                        self.panelState.content = .result(result)
                    }
                case .input, .error:
                    break
                }
            },
            onPartialResult: { [weak self] partial in
                guard let self else { return }
                switch self.panelState.content {
                case .loading(let loading):
                    self.panelState.content = .result(PanelResultState(
                        text: partial,
                        origin: .live,
                        streaming: .translating(chunkProgress: loading.chunkProgress)
                    ))
                case .result(var result):
                    result.text = partial
                    if case .translating(let progress) = result.streaming {
                        result.streaming = .translating(chunkProgress: progress)
                    } else {
                        result.streaming = .translating(chunkProgress: nil)
                    }
                    self.panelState.content = .result(result)
                case .input, .error:
                    break
                }
                self.panelController.scheduleRefit(force: !didRefitThisRun)
                didRefitThisRun = true
            },
            onFinished: { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(.completed(let conversation)):
                    let settledText = self.panelState.resultText
                    self.panelState.content = .result(PanelResultState(
                        text: settledText,
                        origin: .live,
                        streaming: .idle,
                        conversation: conversation,
                        followUps: []
                    ))
                    self.remember(lookup, resultText: settledText)
                    if self.settingsStore.saveHistory {
                        self.historyStore.record(HistoryEntry(
                            date: Date(),
                            key: historyKey,
                            sourceText: preflight.selectedText,
                            resultText: settledText,
                            conversation: conversation
                        ))
                    }
                case .success(.cancelled):
                    // Keep any already-streamed partial text visible, without caching it.
                    let partialText = self.panelState.resultText
                    self.panelState.content = .result(PanelResultState(
                        text: partialText,
                        origin: .live,
                        streaming: .idle,
                        conversation: [],
                        followUps: []
                    ))
                case .failure(let error):
                    let needsSettings = TranslationErrorPresenter.needsSettings(for: error)
                    self.panelState.content = .error(PanelError(
                        message: TranslationErrorPresenter.userFacingMessage(for: error),
                        action: needsSettings ? .openSettings : .none
                    ))
                    if needsSettings {
                        if case SelectionError.notTrusted = error {
                            self.settingsPane = .permissions
                        } else {
                            self.settingsPane = .providers
                        }
                    }
                }
                self.panelController.scheduleRefit(force: true)
            }
        )
    }

    private struct PendingLookup {
        var sessionID: UUID
        var input: LookupInput
        var source: LookupSource
        var targetLanguage: TranslationLanguage
        var sourceText: String
    }

    /// Adds a finished lookup to reading memory and points out repeat lookups.
    private func remember(_ lookup: PendingLookup, resultText: String) {
        guard settingsStore.saveReadingMemory else { return }
        let record = LookupRecord(
            date: Date(),
            sessionID: lookup.sessionID,
            action: "translate",
            input: lookup.input,
            sourceText: lookup.sourceText,
            resultText: resultText,
            targetLanguage: lookup.targetLanguage.rawValue,
            source: lookup.source
        )
        readingMemory.append(record)

        guard let termKey = record.termKey,
              panelState.lookupSessionID == lookup.sessionID,
              panelState.noticeMessage == nil else { return }
        let count = readingMemory.count(for: termKey)
        if count >= 2 {
            panelState.noticeMessage = L10n.f("第 %@ 次查这个词", count.formatted())
        }
    }

    /// Only the app, for input that wasn't read from a selection. Skips WhyText itself,
    /// which is frontmost when the menu bar item opened the panel.
    private static func frontmostAppSource() -> LookupSource {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return LookupSource() }
        return LookupSource(appName: app.localizedName, bundleID: app.bundleIdentifier)
    }

    // MARK: - Glossary

    /// A finished translation of a short term can be starred into the glossary.
    var canStarResult: Bool {
        guard panelState.targetLanguage != nil,
              !panelState.isLoading,
              panelState.errorMessage?.isEmpty ?? true,
              !panelState.resultText.isEmpty,
              let input = panelState.lastInputText else { return false }
        return TermKey.make(input) != nil
    }

    var isResultStarred: Bool {
        guard let input = panelState.lastInputText, let target = panelState.targetLanguage else { return false }
        return readingMemory.glossaryEntry(forTerm: input, targetLanguage: target.rawValue) != nil
    }

    /// Stars the current term with the result's first line as its rendering, or unstars it.
    func toggleResultStarred() {
        guard canStarResult, let input = panelState.lastInputText, let target = panelState.targetLanguage else { return }
        if let entry = readingMemory.glossaryEntry(forTerm: input, targetLanguage: target.rawValue) {
            readingMemory.removeGlossary(id: entry.id)
            return
        }
        let term = input
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        readingMemory.upsertGlossary(GlossaryEntry(
            term: term,
            rendering: GlossaryEntry.suggestedRendering(from: panelState.resultText),
            targetLanguage: target.rawValue,
            createdAt: Date()
        ))
    }

    func clearReadingMemory() {
        readingMemory.clearAll()
    }

    /// Asks for a folder, writes the Markdown export there, and shows it in Finder.
    func exportReadingMemory(completion: @escaping (String?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("导出到这里")
        panel.message = L10n.f("将在所选位置创建「%@」文件夹", MemoryMarkdownExporter.folderName)
        guard panel.runModal() == .OK, let parent = panel.url else { return }

        readingMemory.export(into: parent) { result in
            switch result {
            case .success(let folder):
                NSWorkspace.shared.activateFileViewerSelecting([folder])
                completion(nil)
            case .failure(let error):
                completion(L10n.f("导出失败：%@", error.localizedDescription))
            }
        }
    }

    func retryLastAction() {
        guard let input = panelState.lastInputText else { return }
        panelState.selectedText = input
        run(target: panelState.targetLanguage, enableReasoning: panelState.usedReasoning)
    }

    /// Request a fresh answer for a result restored from history.
    func regenerate() {
        guard panelState.lastInputText != nil else { return }
        run(target: panelState.targetLanguage, bypassHistory: true, enableReasoning: panelState.usedReasoning)
    }

    /// Re-translates the current source text with reasoning/thinking enabled for this run,
    /// leaving the global `enableTranslationReasoning` preference untouched.
    func retranslateWithReasoning() {
        guard panelState.canRetranslateWithReasoning, let input = panelState.lastInputText else { return }
        panelState.selectedText = input
        run(target: panelState.targetLanguage, bypassHistory: true, enableReasoning: true)
    }

    func showHistoryEntry(_ entry: HistoryEntry) {
        presentPanel(selectedText: entry.sourceText)
        apply(entry)
    }

    func clearHistory() {
        historyStore.clear()
    }

    private func apply(_ entry: HistoryEntry) {
        panelState.lastInputText = entry.sourceText
        panelState.targetLanguage = entry.key.targetLanguage
        panelState.noticeMessage = nil
        panelState.usedReasoning = entry.key.reasoningEnabled == true
        panelState.content = .result(PanelResultState(
            text: entry.resultText,
            origin: .history,
            streaming: .idle,
            conversation: entry.conversation,
            followUps: []
        ))
        // Measure after SwiftUI renders the result; measuring now sees the empty
        // layout and leaves the panel too short to show it.
        DispatchQueue.main.async { [weak self] in self?.refitPanel() }
    }

    @discardableResult
    func askFollowUp(_ rawQuestion: String) -> Bool {
        askFollowUp(rawQuestion, replacingFailedTurnID: nil)
    }

    @discardableResult
    private func askFollowUp(_ rawQuestion: String, replacingFailedTurnID: FollowUpTurn.ID?) -> Bool {
        let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, panelState.canAskFollowUp else { return false }

        guard let provider = settingsStore.selectedProvider else { return false }
        let apiKey = settingsStore.apiKey(for: provider.id).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { return false }

        let history = panelState.conversation
        let turn = FollowUpTurn(question: question, status: .waiting(activity: nil))
        let turnID = turn.id
        let startedAt = Date()
        panelState.updateResult { result in
            if let replacingFailedTurnID {
                result.followUps.removeAll { $0.id == replacingFailedTurnID }
            }
            result.followUps.append(turn)
            result.streaming = .answeringFollowUp(turnID: turnID, startedAt: startedAt, activity: nil)
        }
        refitPanel()

        translationSession.runFollowUp(
            question: question,
            history: history,
            provider: provider,
            apiKey: apiKey,
            enableStreaming: settingsStore.enableStreaming,
            enableReasoning: panelState.usedReasoning || settingsStore.enableTranslationReasoning,
            onActivity: { [weak self] activity in
                self?.panelState.updateResult { result in
                    if case .answeringFollowUp(let activeID, let activeStartedAt, _) = result.streaming,
                       activeID == turnID {
                        result.streaming = .answeringFollowUp(turnID: activeID, startedAt: activeStartedAt, activity: activity)
                    }
                    if let index = result.followUps.firstIndex(where: { $0.id == turnID }),
                       case .waiting = result.followUps[index].status {
                        result.followUps[index].status = .waiting(activity: activity)
                    }
                }
            },
            onPartialResult: { [weak self] partial in
                guard let self else { return }
                self.panelState.updateResult { result in
                    if case .answeringFollowUp(let activeID, let activeStartedAt, _) = result.streaming,
                       activeID == turnID {
                        result.streaming = .answeringFollowUp(turnID: activeID, startedAt: activeStartedAt, activity: nil)
                    }
                    if let index = result.followUps.firstIndex(where: { $0.id == turnID }) {
                        result.followUps[index].status = .streaming(answer: partial)
                    }
                }
                self.panelController.scheduleRefit()
            },
            onFinished: { [weak self] outcome in
                guard let self else { return }
                self.panelState.updateResult { result in
                    result.streaming = .idle
                    switch outcome {
                    case .success(.completed(let answer)):
                        guard let index = result.followUps.firstIndex(where: { $0.id == turnID }) else { return }
                        result.followUps[index].status = .completed(answer: answer)
                        result.conversation = history + [
                            ConversationMessage(role: .user, content: question),
                            ConversationMessage(role: .assistant, content: answer),
                        ]
                    case .success(.cancelled):
                        // A cancelled question stays out of the context; drop it cleanly.
                        result.followUps.removeAll { $0.id == turnID }
                    case .failure(let error):
                        guard let index = result.followUps.firstIndex(where: { $0.id == turnID }) else { return }
                        result.followUps[index].status = .failed(
                            message: TranslationErrorPresenter.userFacingMessage(for: error)
                        )
                    }
                }
                self.panelController.scheduleRefit(force: true)
            }
        )
        return true
    }

    func retryFollowUp(id: FollowUpTurn.ID) {
        guard let turn = panelState.followUps.first(where: { $0.id == id }),
              case .failed = turn.status else { return }
        askFollowUp(turn.question, replacingFailedTurnID: id)
    }

    func cancelCurrentRequest() {
        translationSession.cancel()
    }

    func testProviderConnectivity(provider: LLMProvider, apiKey: String) async -> ProviderConnectivityReport {
        await connectivityProbe.test(provider: provider, apiKey: apiKey)
    }

    private func preflightForTranslation() -> TranslationPreflight? {
        guard let provider = settingsStore.selectedProvider else {
            panelState.content = .error(PanelError(
                message: L10n.t("请先在设置中添加服务商。"),
                action: .openSettings
            ))
            settingsPane = .providers
            return nil
        }

        let apiKey = settingsStore.apiKey(for: provider.id).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            panelState.content = .error(PanelError(
                message: L10n.t("请先在设置中填写 API Key。"),
                action: .openSettings
            ))
            settingsPane = .providers
            return nil
        }

        let selectedText = AccessibilitySelectionHelpers.sanitizeSelectedText(panelState.selectedText)
        guard !selectedText.isEmpty else {
            panelState.content = .error(PanelError(
                message: L10n.t("未读取到选中文本。请先选中一段文字，并确认已授权辅助功能。")
            ))
            return nil
        }

        return TranslationPreflight(provider: provider, apiKey: apiKey, selectedText: selectedText)
    }

    func accessibilityStatus() -> AccessibilitySelectionService.Status {
        selectionService.status()
    }

    func runSelectionDiagnostics() {
        if case .pending(_, let task) = selectionDiagnostics {
            task.cancel()
        }
        let diagnostics = selectionService.collectDiagnostics()
        selectionDiagnostics = .completed(
            report: diagnostics.report,
            textPreview: diagnostics.selectedText ?? "",
            updatedAt: Date()
        )
    }

    func runSelectionDiagnosticsWithDelay(seconds: Double = 2.0) {
        if case .pending(_, let task) = selectionDiagnostics {
            task.cancel()
        }
        let message = L10n.f("%@ 秒后读取。请切回那个应用，选中文字…", seconds.formatted(.number.precision(.fractionLength(0...1))))
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.runSelectionDiagnostics()
        }
        selectionDiagnostics = .pending(message: message, task: task)
    }

    func openAccessibilitySettings() {
        selectionService.openAccessibilitySettings()
    }

    func screenRecordingAuthorized() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    func openScreenRecordingSettings() {
        NSWorkspace.shared.open(ScreenTextRecognizer.screenRecordingSettingsURL)
    }

    private func registerHotKeys(main: KeyboardShortcut?, ocr: KeyboardShortcut?) {
        hotKeyIssue = Self.register(main, with: hotKeyManager)

        if let ocr, ocr == main {
            ocrHotKeyManager.unregister()
            ocrHotKeyIssue = .sameAsTranslateShortcut
        } else {
            ocrHotKeyIssue = Self.register(ocr, with: ocrHotKeyManager)
        }
    }

    /// Registration itself rarely fails; the useful check is against enabled macOS
    /// shortcuts. Other apps' shortcuts can't be detected, so Settings mentions it.
    private static func register(_ shortcut: KeyboardShortcut?, with manager: HotKeyManager) -> HotKeyIssue? {
        guard let shortcut else {
            manager.unregister()
            return nil
        }
        do {
            try manager.register(shortcut: shortcut)
        } catch {
            manager.unregister()
            return .registrationFailed(shortcut)
        }
        return HotKeyManager.conflictsWithSystemShortcut(shortcut) ? .conflictsWithSystemShortcut(shortcut) : nil
    }
}
