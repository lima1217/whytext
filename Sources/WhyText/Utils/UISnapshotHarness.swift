import AppKit
import SwiftUI
import WhyTextCore

/// Renders every settings page and the main panel states to PNGs, then quits.
/// Only runs when `WHYTEXT_SNAPSHOT_DIR` is set; uses throwaway stores so the
/// user's real settings, history and API keys are never read or shown.
///
///     WHYTEXT_SNAPSHOT_DIR=/tmp/shots .build/debug/WhyText
///
/// Optional: `WHYTEXT_SNAPSHOT_LANGS=zh-Hans,en`, `WHYTEXT_SNAPSHOT_SIZES=760x520,820x600`,
/// `WHYTEXT_SNAPSHOT_APPEARANCES=light,dark`, `WHYTEXT_SNAPSHOT_PSEUDO=1` (stretched English),
/// `WHYTEXT_SNAPSHOT_PANES=providers,panel,bubble` (settings pane raw values, plus `panel`
/// for the result panel states and `bubble`; unset captures everything),
/// `WHYTEXT_SNAPSHOT_READY=1` (seed a demo API key and memory records for ready-state scent),
/// `WHYTEXT_SNAPSHOT_EXPANDED=1` (expand `DisclosureGroup` sections in Settings panes),
/// `WHYTEXT_SNAPSHOT_SETTLE_MS=150` (override per-capture settle wait; default 350).
@MainActor
enum UISnapshotHarness {
    static var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["WHYTEXT_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) }
    }

    static var isActive: Bool { outputDirectory != nil }

    static var expandsDisclosures: Bool { isActive && env["WHYTEXT_SNAPSHOT_EXPANDED"] == "1" }

    private static var env: [String: String] { ProcessInfo.processInfo.environment }

    static func makeModel() -> AppModel {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("whytext-snapshot-\(UUID().uuidString)")
        let store = SettingsStore(apiKeychainStore: APIKeychainStore(service: "WhyText.UISnapshot"))
        let memory = ReadingMemoryStore(directory: tmp)
        if env["WHYTEXT_SNAPSHOT_READY"] == "1" {
            if let providerID = store.selectedProviderID {
                store.saveAPIKey("sk-snapshot-demo", for: providerID)
            }
            memory.append(LookupRecord(
                date: Date(),
                sessionID: UUID(),
                action: "translate",
                input: .selection,
                sourceText: "serendipity",
                resultText: "意外之喜",
                targetLanguage: "zh-Hans",
                source: LookupSource(appName: "Safari")
            ))
        }
        return AppModel(
            settingsStore: store,
            historyStore: HistoryStore(fileURL: nil),
            readingMemory: memory
        )
    }

    static func run(model: AppModel) {
        guard let out = outputDirectory else { return }
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let languages = (env["WHYTEXT_SNAPSHOT_LANGS"] ?? "zh-Hans,zh-Hant,en,ja,ko")
            .split(separator: ",").compactMap { InterfaceLanguage(rawValue: String($0)) }
        let sizes: [NSSize] = (env["WHYTEXT_SNAPSHOT_SIZES"] ?? "760x520,820x600")
            .split(separator: ",").compactMap { part in
                let wh = part.split(separator: "x").compactMap { Double($0) }
                return wh.count == 2 ? NSSize(width: wh[0], height: wh[1]) : nil
            }
        let appearances = (env["WHYTEXT_SNAPSHOT_APPEARANCES"] ?? "light,dark").split(separator: ",").map(String.init)
        let pseudo = env["WHYTEXT_SNAPSHOT_PSEUDO"] == "1"
        let only = Set((env["WHYTEXT_SNAPSHOT_PANES"] ?? "").split(separator: ",").map(String.init))
        func wanted(_ name: String) -> Bool { only.isEmpty || only.contains(name) }

        var runs: [(InterfaceLanguage, String)] = languages.map { ($0, $0.rawValue) }
        if pseudo { runs.append((.english, "pseudo")) }

        for (language, tag) in runs {
            model.settingsStore.interfaceLanguage = language
            L10n.language = language
            L10n.pseudoLocalize = tag == "pseudo"
            for appearance in appearances {
                let nsAppearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
                for size in sizes {
                    for pane in SettingsPane.allCases where wanted(pane.rawValue) {
                        UISnapshotHooks.select(pane, in: model)
                        let view = SettingsView().environmentObject(model)
                        capture(view, size: size, appearance: nsAppearance,
                                to: out.appendingPathComponent("settings-\(pane.rawValue)-\(tag)-\(appearance)-\(Int(size.width))x\(Int(size.height)).png"))
                    }
                }
                if wanted("bubble") {
                let bubble = SelectionBubbleBar(onTranslate: {}, onHoverChange: { _ in })
                    .padding(Spacing.x6)
                    .background(Color(nsColor: .textBackgroundColor))
                capture(bubble, size: nil, appearance: nsAppearance,
                        to: out.appendingPathComponent("bubble-\(tag)-\(appearance).png"))
                }

                for (name, state) in panelStates() where wanted("panel") {
                    model.panelState = state
                    model.isPanelPinned = (name == "result")
                    let view = VStack(spacing: 0) {
                        FloatingPanelTitlebarView()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        FloatingPanelView()
                    }
                    .background(AstryxColor.floatingBackground)
                    .frame(width: 520)
                    .fixedSize(horizontal: false, vertical: true)
                    .environmentObject(model)
                    capture(view, size: nil, appearance: nsAppearance,
                            to: out.appendingPathComponent("panel-\(name)-\(tag)-\(appearance).png"))
                }
                model.isPanelPinned = false
            }
        }
        L10n.pseudoLocalize = false
        NSApp.terminate(nil)
    }

    private static func panelStates() -> [(String, PanelState)] {
        var result = PanelState()
        result.selectedText = "serendipity"
        result.lastInputText = result.selectedText
        result.targetLanguage = .simplifiedChinese
        result.noticeMessage = L10n.f("第 %@ 次查这个词", 1234.formatted())
        result.content = .result(PanelResultState(
            text: "**意外之喜**：指偶然发生、结果令人愉快或有益的事情。"
        ))

        var loading = PanelState()
        loading.selectedText = result.selectedText
        loading.lastInputText = result.selectedText
        loading.targetLanguage = .simplifiedChinese
        loading.activeProviderName = "DeepSeek"
        loading.content = .loading(PanelLoadingState(startedAt: Date()))

        var streaming = PanelState()
        streaming.selectedText = result.selectedText
        streaming.lastInputText = result.selectedText
        streaming.targetLanguage = .simplifiedChinese
        streaming.activeProviderName = "DeepSeek"
        streaming.content = .result(PanelResultState(
            text: "**意外之喜**：指偶然发生、结果令人愉快",
            streaming: .translating(chunkProgress: ChunkProgressSnapshot(completed: 1, total: 3))
        ))

        var error = PanelState()
        error.selectedText = result.selectedText
        error.lastInputText = result.selectedText
        error.targetLanguage = .simplifiedChinese
        error.content = .error(PanelError(
            message: L10n.t("请先在设置中填写 API Key。"),
            action: .openSettings
        ))

        var rich = PanelState()
        rich.selectedText = "Good typography establishes hierarchy through proximity, measured line length, and optical balance rather than stacking borders."
        rich.lastInputText = rich.selectedText
        rich.targetLanguage = .simplifiedChinese
        rich.usedReasoning = true
        rich.content = .result(PanelResultState(
            text: """
            ## 排版与层级

            排版的本质是信息传递与注意力分配。正文混合 `line-height: 1.6` 与西文 Typography 时，保持统一的行高节奏比刻意放大字号更重要。

            ### 关键做法

            - 用**内紧外松**的留白区分归属：标题上方留白约 2.5–3 倍于下方，不靠生硬分隔线也能分清章节。
            - 行内等宽代码 `SF Mono` 比正文略小一档，避免在段落里显得偏重。

            > 相关的内容排得近，无关的区块隔得远。
            """,
            followUps: [
                FollowUpTurn(
                    question: "中英文混排时行高为什么容易不齐？",
                    status: .completed(answer: "英文字体与中文字体的自然行高不同，改用统一的 `minimumLineHeight` 可以让两类文字落在同一条垂直韵律上。")
                ),
            ]
        ))

        var input = PanelState()
        input.content = .input(
            hint: L10n.t("未授权辅助功能，读不到选中文本。可以直接输入或粘贴："),
            needsAccessibility: true
        )

        return [("result", result), ("rich", rich), ("loading", loading), ("streaming", streaming), ("error", error), ("input", input)]
    }

    private static func capture<V: View>(_ view: V, size: NSSize?, appearance: NSAppearance?, to url: URL) {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = appearance
        let frameSize = size ?? hosting.fittingSize
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: frameSize),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = appearance
        window.contentView = hosting
        window.setContentSize(frameSize)
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        // Let SwiftUI settle (first layout pass, async onAppear work).
        let settleMs = Double(env["WHYTEXT_SNAPSHOT_SETTLE_MS"] ?? "") ?? 350
        RunLoop.main.run(until: Date().addingTimeInterval(max(0.05, settleMs / 1000)))
        hosting.layoutSubtreeIfNeeded()

        let bounds = hosting.bounds
        if let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) {
            write(NSBitmapImageRep(cgImage: cg), to: url)
        } else if let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) {
            hosting.cacheDisplay(in: bounds, to: rep)
            write(rep, to: url)
        }
        // Detach the view so old windows stop observing the shared model.
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }

    private static func write(_ rep: NSBitmapImageRep, to url: URL) {
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
    }
}
