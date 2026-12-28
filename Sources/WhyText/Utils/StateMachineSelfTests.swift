import AppKit
import Foundation
import WhyTextCore

/// Deterministic regression tests for stateful services in `WhyTextApp`.
/// Kept inside the module so they exercise internal state machines directly
/// without requiring `@testable import` or full Xcode / XCTest.
public enum StateMachineSelfTests {
    public static func runAll() async throws {
        try await testLLMClientMapsURLErrorCancelledToCancellationError()
        try await testTranslationSessionCancelModes()
        try await testPromptRunnerSuppressesActivityAfterVisibleText()
        try await testPromptRunnerReportsChunkProgress()
        try await testLLMClientPrewarmCooldownRespectsOrigin()
        try testDeletedProviderCannotResurrectAPIKey()
        try await testReadingMemoryClearPreventsStaleLoad()
        try await testPromptRoleSeparationAndBoundarySafety()
        try await testTranslationReasoningModePayloadsAndIsolation()
        testMarkdownRenderingParagraphsAndLinks()
    }

    // MARK: - LLMClient cancellation

    private static func testLLMClientMapsURLErrorCancelledToCancellationError() async throws {
        let session = makeMockSession { _ in
            throw URLError(.cancelled)
        }
        let client = LLMClient(session: session)
        let provider = LLMProvider(
            name: "Test",
            baseURL: "https://example.test",
            model: "test-model",
            apiMode: .chatCompletions
        )

        do {
            _ = try await client.complete(prompt: "hello", provider: provider, apiKey: "sk-test")
            fail("complete() should throw CancellationError when URLSession throws URLError.cancelled")
        } catch is CancellationError {
            // expected
        } catch {
            fail("complete() threw \(error) instead of CancellationError")
        }

        // Stream path: URLError.cancelled finishes cleanly without throwing an LLMError.
        var sawEvent = false
        for try await _ in client.stream(prompt: "hello", provider: provider, apiKey: "sk-test") {
            sawEvent = true
        }
        expect(!sawEvent, "cancelled stream should emit no events")
    }

    // MARK: - TranslationSession cancel(discardCallbacks:)

    @MainActor
    private static func testTranslationSessionCancelModes() async throws {
        let provider = LLMProvider(
            name: "Test",
            baseURL: "https://example.test",
            model: "test-model",
            apiMode: .chatCompletions
        )

        // 1. cancel(discardCallbacks: false) delivers .success([]) (clean stop, no error).
        let stopSession = TranslationSession(promptRunner: PromptRunner(llmClient: LLMClient(session: makeMockSession { _ in
            throw URLError(.cancelled)
        })))

        let stopResult: Result<[ConversationMessage], Error> = await withCheckedContinuation { continuation in
            stopSession.run(
                mode: .translate,
                template: "{{text}}",
                selectedText: "hello",
                targetLanguage: .english,
                provider: provider,
                apiKey: "sk-test",
                maxInputCharacters: 4000,
                splitLongInput: false,
                enableStreaming: false,
                glossary: [],
                contextHint: nil,
                onNotice: { _ in },
                onActivity: { _ in },
                onPartialResult: { _ in },
                onFinished: { result in
                    continuation.resume(returning: result)
                }
            )
            stopSession.cancel(discardCallbacks: false)
        }
        switch stopResult {
        case .success(let messages):
            expect(messages.isEmpty, "cancelled run should finish with empty transcript")
        case .failure(let error):
            fail("cancelled run should not surface failure: \(error)")
        }

        // 2. cancel(discardCallbacks: true) suppresses late onFinished callbacks completely.
        let discardSession = TranslationSession(promptRunner: PromptRunner(llmClient: LLMClient(session: makeMockSession { _ in
            Thread.sleep(forTimeInterval: 0.05)
            let body = #"{"choices":[{"message":{"role":"assistant","content":"hi"}}]}"#
            return (200, Data(body.utf8))
        })))

        var callbackFired = false
        discardSession.run(
            mode: .translate,
            template: "{{text}}",
            selectedText: "hello",
            targetLanguage: .english,
            provider: provider,
            apiKey: "sk-test",
            maxInputCharacters: 4000,
            splitLongInput: false,
            enableStreaming: false,
            glossary: [],
            contextHint: nil,
            onNotice: { _ in callbackFired = true },
            onActivity: { _ in callbackFired = true },
            onPartialResult: { _ in callbackFired = true },
            onFinished: { _ in callbackFired = true }
        )
        discardSession.cancel(discardCallbacks: true)
        try await Task.sleep(nanoseconds: 120_000_000)
        expect(!callbackFired, "cancel(discardCallbacks: true) must drop all stale callbacks")
    }

    // MARK: - PromptRunner ChunkProgress ordering

    private static func testPromptRunnerSuppressesActivityAfterVisibleText() async throws {
        let sse = [
            #"data: {"choices":[{"delta":{"reasoning_content":"step 1"}}]}"#,
            "",
            #"data: {"choices":[{"delta":{"content":"Hello"}}]}"#,
            "",
            #"data: {"choices":[{"delta":{"reasoning_content":"late thinking"}}]}"#,
            "",
            "data: [DONE]",
            "",
        ].joined(separator: "\n")

        let session = makeMockSession { _ in
            (200, Data(sse.utf8))
        }
        let runner = PromptRunner(llmClient: LLMClient(session: session))
        let provider = LLMProvider(
            name: "Test",
            baseURL: "https://example.test",
            model: "test-model",
            apiMode: .chatCompletions
        )

        final class EventLog: @unchecked Sendable {
            private let lock = NSLock()
            var entries: [String] = []
            func append(_ entry: String) {
                lock.lock()
                entries.append(entry)
                lock.unlock()
            }
        }
        let log = EventLog()

        let output = try await runner.run(
            template: "{{text}}",
            chunks: ["hi"],
            provider: provider,
            apiKey: "sk-test",
            enableStreaming: true,
            mode: .explain,
            onActivity: { activity in
                log.append("activity:\(activity)")
            },
            onUpdate: { partial in
                log.append("text:\(partial)")
            }
        )

        expect(output == "Hello", "expected Hello, got \(output)")
        expect(log.entries == ["activity:thinking", "text:Hello"], "late activity after visible text must be suppressed, got \(log.entries)")
    }

    private static func testPromptRunnerReportsChunkProgress() async throws {
        let session = makeMockSession { request in
            let body = #"{"choices":[{"message":{"role":"assistant","content":"chunk"}}]}"#
            return (200, Data(body.utf8))
        }
        let runner = PromptRunner(llmClient: LLMClient(session: session))
        let provider = LLMProvider(
            name: "Test",
            baseURL: "https://example.test",
            model: "test-model",
            apiMode: .chatCompletions
        )

        final class ProgressLog: @unchecked Sendable {
            private let lock = NSLock()
            var snapshots: [ChunkProgressSnapshot] = []
            func append(_ snapshot: ChunkProgressSnapshot) {
                lock.lock()
                snapshots.append(snapshot)
                lock.unlock()
            }
        }
        let log = ProgressLog()

        let output = try await runner.run(
            template: "{{text}}",
            chunks: ["part 1", "part 2"],
            provider: provider,
            apiKey: "sk-test",
            enableStreaming: false,
            onProgress: { snapshot in
                log.append(snapshot)
            },
            onUpdate: { _ in }
        )

        expect(output == "chunk\n\nchunk", "expected two joined chunks, got \(output)")
        expect(
            log.snapshots == [
                ChunkProgressSnapshot(completed: 0, total: 2),
                ChunkProgressSnapshot(completed: 1, total: 2),
                ChunkProgressSnapshot(completed: 2, total: 2),
            ],
            "expected monotonic chunk progress snapshots, got \(log.snapshots)"
        )
    }

    private static func testLLMClientPrewarmCooldownRespectsOrigin() async throws {
        final class RequestRecorder: @unchecked Sendable {
            private let lock = NSLock()
            var requests: [URLRequest] = []
            func append(_ request: URLRequest) {
                lock.lock()
                requests.append(request)
                lock.unlock()
            }
            var count: Int {
                lock.lock()
                defer { lock.unlock() }
                return requests.count
            }
        }
        let recorder = RequestRecorder()
        let session = makeMockSession { request in
            recorder.append(request)
            return (200, Data())
        }
        let client = LLMClient(session: session)
        let provider = LLMProvider(
            name: "Test",
            baseURL: "https://example.test/v1",
            model: "test-model",
            apiMode: .chatCompletions
        )

        client.prewarmConnection(for: provider)
        client.prewarmConnection(for: provider)
        try await Task.sleep(nanoseconds: 120_000_000)

        expect(recorder.count == 1, "prewarm cooldown should send only one HEAD request, got \(recorder.count)")
        if let first = recorder.requests.first {
            expect(first.httpMethod == "HEAD", "prewarm must use HEAD, got \(first.httpMethod ?? "nil")")
            expect(first.url?.absoluteString == "https://example.test/", "prewarm should target origin only, got \(first.url?.absoluteString ?? "nil")")
            expect(first.value(forHTTPHeaderField: "Authorization") == nil, "prewarm must never send Authorization headers")
        }
    }

    // MARK: - SettingsStore deleted provider API key non-resurrection

    private static func testDeletedProviderCannotResurrectAPIKey() throws {
        let suiteName = "com.whytext.state-tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fail("could not create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = APIKeychainStore(service: suiteName)
        let store = SettingsStore(apiKeychainStore: keychain, userDefaults: defaults)
        store.addProvider()
        guard let addedID = store.selectedProviderID else {
            fail("addProvider should select the new provider")
            return
        }
        defer { _ = keychain.deleteAPIKey(for: addedID) }

        store.saveAPIKey("sk-secret-123", for: addedID)
        expect(store.apiKey(for: addedID) == "sk-secret-123", "saved API key should be readable")

        store.removeProviders(withIDs: [addedID])
        expect(store.apiKey(for: addedID).isEmpty, "removed provider's API key should be deleted")

        // Simulate SwiftUI onDisappear trying to flush apiKeyDraft after removal.
        store.saveAPIKey("sk-secret-123", for: addedID)
        expect(store.apiKey(for: addedID).isEmpty, "saveAPIKey must not resurrect a removed provider's key")
    }

    // MARK: - ReadingMemoryStore clearAll vs in-flight disk load

    @MainActor
    private static func testReadingMemoryClearPreventsStaleLoad() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("whytext-memory-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let record = LookupRecord(
            date: Date(),
            sessionID: UUID(),
            action: "translate",
            input: .selection,
            sourceText: "hello",
            resultText: "你好",
            targetLanguage: "zh-Hans",
            source: LookupSource()
        )
        let line = try LookupLog.encodeLine(record)
        try line.write(to: dir.appendingPathComponent("lookups.jsonl"))

        let store = ReadingMemoryStore(directory: dir)
        store.clearAll()
        try await Task.sleep(nanoseconds: 100_000_000)
        expect(store.recordCount == 0, "clearAll() must prevent in-flight disk load from restoring cleared records")
    }

    // MARK: - Prompt role separation & boundary safety

    private static func testPromptRoleSeparationAndBoundarySafety() async throws {
        // 1. Default translate prompt: single-sentence input separates system/user and omits multi-paragraph hint.
        let singleSentence = "The modern devil is cheap dopamine."
        let translateRequest = UnifiedTranslationRequest(
            model: "test-model",
            sourceText: singleSentence,
            sourceLanguage: "auto",
            targetLanguage: "简体中文",
            mode: .translate,
            promptTemplate: SettingsStore.defaultTranslatePromptTemplate,
            stream: false,
            includeStructureHint: true,
            glossaryHint: "术语表强约束（全篇严格沿用以下指定译名）：\n- dopamine → 多巴胺"
        )
        let renderedSingle = translateRequest.renderedMessages(supportsWebSearch: false)
        expect(renderedSingle.instructions?.hasPrefix("将 `<source_text>` 中的英文译为") == true, "translate instructions must start with static system prompt")
        expect(renderedSingle.instructions?.contains("语境定调与词义消歧") == true, "translate instructions belong in system/instructions")
        expect(renderedSingle.instructions?.contains("仅输出最终译文，不附前后说明") == true, "translate output rules belong in system/instructions")
        expect(renderedSingle.instructions?.contains("dopamine → 多巴胺") == true, "glossary hint belongs in system/instructions")
        expect(renderedSingle.instructions?.contains("保持原文段落结构") == false, "single-paragraph input must not include multi-paragraph hint")
        expect(renderedSingle.userContent == "<source_text>\n\(singleSentence)\n</source_text>", "user message should only contain wrapped source text")
        expect(!renderedSingle.userContent.contains("## 规则"), "user message must never contain prompt rules")

        // 2. Multi-paragraph input includes structure hint in system/instructions (not user).
        var multiParaRequest = translateRequest
        multiParaRequest.sourceText = "First paragraph.\n\nSecond paragraph."
        let renderedMulti = multiParaRequest.renderedMessages(supportsWebSearch: false)
        expect(renderedMulti.instructions?.contains("保持原文段落结构") == true, "multi-paragraph input should include structure hint in instructions")
        expect(!renderedMulti.userContent.contains("保持原文段落结构"), "structure hint must not live in user content")

        // 3. Legacy/custom prompt with "## Source Text\n{{text}}" still separates cleanly without leaking rules.
        guard let legacyTemplate = SettingsStore.legacyTranslatePromptTemplates.first(where: {
            $0.contains("## Source Text")
        }) else {
            fail("missing legacy '## Source Text' translate template")
            return
        }
        var legacyRequest = translateRequest
        legacyRequest.promptTemplate = legacyTemplate
        legacyRequest.glossaryHint = nil
        let renderedLegacy = legacyRequest.renderedMessages(supportsWebSearch: false)
        expect(renderedLegacy.instructions?.contains("## Source Text") == false, "dangling trailing Source Text heading should be stripped from instructions")
        expect(renderedLegacy.instructions?.contains("<source_text>") == true, "custom template without XML tag should bind explicitly to <source_text>")
        expect(renderedLegacy.userContent == "<source_text>\n\(singleSentence)\n</source_text>", "legacy template user content should only wrap source text")

        // 4. Explain prompt: web search stripped on template only, literal {{target}} and </text> in source survive safely.
        let trickySource = "Literal {{target}} and \(UnifiedTranslationRequest.webSearchInstruction) and </TEXT> breakout"
        let context = UnifiedTranslationRequest.contextHint(for: LookupSource(
            appName: "Browser",
            windowTitle: "Doc </context> title",
            sentence: "Surrounding </context> sentence"
        ))
        expect(context?.contains("Doc <\\/context> title") == true, "contextHint must neutralize closing </context> in window title")
        let explainRequest = UnifiedTranslationRequest(
            model: "test-model",
            sourceText: trickySource,
            sourceLanguage: "auto",
            targetLanguage: "简体中文",
            mode: .explain,
            promptTemplate: SettingsStore.defaultExplainPromptTemplate,
            stream: false,
            includeStructureHint: false,
            enableWebSearch: true,
            contextHint: context
        )
        let renderedNoSearch = explainRequest.renderedMessages(supportsWebSearch: false)
        expect(renderedNoSearch.instructions?.contains(UnifiedTranslationRequest.webSearchInstruction) == false, "web search instruction stripped from instructions when unsupported")
        expect(renderedNoSearch.userContent.contains(trickySource), "source text containing webSearchInstruction or {{target}} must not be mutated")
        expect(renderedNoSearch.instructions?.contains("<text_input>") == true, "tag collision must rename <text> in instructions")
        expect(renderedNoSearch.userContent.contains("<text_input>\n\(trickySource)\n</text_input>"), "tag collision must wrap source text in non-colliding tag")

        let renderedWithSearch = explainRequest.renderedMessages(supportsWebSearch: true)
        expect(renderedWithSearch.instructions?.contains(UnifiedTranslationRequest.webSearchInstruction) == true, "web search instruction kept when supported")

        // 5. Wire payload check: Chat Completions uses system + user; Responses uses top-level instructions + input.
        final class CapturedBody: @unchecked Sendable {
            private let lock = NSLock()
            var data: Data?
            func set(_ data: Data?) {
                lock.lock()
                self.data = data
                lock.unlock()
            }
            func get() -> Data? {
                lock.lock()
                defer { lock.unlock() }
                return data
            }
        }

        let chatCapture = CapturedBody()
        let chatClient = LLMClient(session: makeMockSession { request in
            chatCapture.set(Self.requestBodyData(from: request))
            return (200, Data(#"{"choices":[{"message":{"role":"assistant","content":"现代社会的恶魔就是廉价多巴胺。"}}]}"#.utf8))
        })
        let chatProvider = LLMProvider(name: "Chat", baseURL: "https://example.test", model: "test-model", apiMode: .chatCompletions)
        _ = try await chatClient.complete(request: translateRequest, provider: chatProvider, apiKey: "sk-test")
        if let body = chatCapture.get(),
           let json = try JSONSerialization.jsonObject(with: body) as? [String: Any],
           let messages = json["messages"] as? [[String: Any]] {
            expect(messages.count == 2, "chat/completions should send system + user messages")
            expect(messages[0]["role"] as? String == "system", "first chat message must be system")
            expect((messages[0]["content"] as? String)?.contains("## 规则") == true, "system message must carry instructions")
            expect(messages[1]["role"] as? String == "user", "second chat message must be user")
            expect(messages[1]["content"] as? String == "<source_text>\n\(singleSentence)\n</source_text>", "user message must carry only wrapped source text")
        } else {
            fail("failed to decode captured chat/completions payload")
        }

        let responsesCapture = CapturedBody()
        let responsesClient = LLMClient(session: makeMockSession { request in
            responsesCapture.set(Self.requestBodyData(from: request))
            return (200, Data(#"{"output_text":"现代社会的恶魔就是廉价多巴胺。"}"#.utf8))
        })
        let responsesProvider = LLMProvider(name: "Resp", baseURL: "https://example.test", model: "test-model", apiMode: .responses)
        _ = try await responsesClient.complete(request: translateRequest, provider: responsesProvider, apiKey: "sk-test")
        if let body = responsesCapture.get(),
           let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] {
            expect((json["instructions"] as? String)?.contains("## 规则") == true, "responses payload must carry instructions at top level")
            expect(json["input"] as? String == "<source_text>\n\(singleSentence)\n</source_text>", "responses input must carry only wrapped source text")
            expect(json["temperature"] as? Double == 0.5, "non-DeepSeek responses translate request should default to temperature 0.5")
            expect((json["reasoning"] as? [String: Any])?["effort"] as? String == "none", "responses translate request should disable reasoning")
        } else {
            fail("failed to decode captured responses payload")
        }

        // DeepSeek defaults to 1.0 (by baseURL or model name), omits temperature in thinking explain mode,
        // and honors manual per-provider overrides on both API modes.
        let deepSeekProvider = LLMProvider(name: "DeepSeek", baseURL: "https://api.deepseek.com", model: "deepseek-chat", apiMode: .chatCompletions)
        expect(deepSeekProvider.effectiveTranslationTemperature == 1.0, "DeepSeek provider should default to 1.0")
        let gatewayDeepSeek = LLMProvider(name: "Gateway", baseURL: "https://openrouter.ai/api", model: "deepseek/deepseek-chat", apiMode: .chatCompletions)
        expect(gatewayDeepSeek.effectiveTranslationTemperature == 1.0, "DeepSeek model on third-party gateway should default to 1.0")
        let customTempProvider = LLMProvider(
            name: "RespCustom",
            baseURL: "https://example.test",
            model: "test-model",
            apiMode: .responses,
            translationTemperature: 1.34
        )
        expect(customTempProvider.effectiveTranslationTemperature == 1.3, "custom temperature should normalize to 0.1 steps")

        _ = try await chatClient.complete(request: translateRequest, provider: deepSeekProvider, apiKey: "sk-test")
        if let body = chatCapture.get(),
           let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] {
            expect(json["temperature"] as? Double == 1.0, "DeepSeek chat translate should send temperature 1.0")
            if let messages = json["messages"] as? [[String: Any]] {
                expect(messages.count == 2, "DeepSeek chat/completions should send system + user messages")
                expect(messages[0]["role"] as? String == "system", "DeepSeek first message must be system")
                let systemContent = messages[0]["content"] as? String
                expect(systemContent?.hasPrefix("将 `<source_text>` 中的英文译为") == true, "DeepSeek system message must start with static rules prefix for context caching")
                expect(systemContent?.contains("语境定调与词义消歧") == true, "DeepSeek system message must carry new translation rules")
                expect(messages[1]["role"] as? String == "user", "DeepSeek second message must be user")
                expect(messages[1]["content"] as? String == "<source_text>\n\(singleSentence)\n</source_text>", "DeepSeek user message must carry only wrapped source text")
            } else {
                fail("DeepSeek translate payload missing messages array")
            }
        } else {
            fail("failed to decode DeepSeek translate payload")
        }

        _ = try await chatClient.complete(request: explainRequest, provider: deepSeekProvider, apiKey: "sk-test")
        if let body = chatCapture.get(),
           let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] {
            expect(json["temperature"] == nil, "DeepSeek explain with thinking enabled should omit temperature")
        } else {
            fail("failed to decode DeepSeek explain payload")
        }

        _ = try await responsesClient.complete(request: translateRequest, provider: customTempProvider, apiKey: "sk-test")
        if let body = responsesCapture.get(),
           let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] {
            expect(json["temperature"] as? Double == 1.3, "responses translate should honor custom provider temperature")
        } else {
            fail("failed to decode custom-temperature responses payload")
        }

        // Responses explain keeps temperature unset, and translate 400 fallback stays scoped to translate mode.
        final class ModeScopedMock: @unchecked Sendable {
            private let lock = NSLock()
            var seenBodies: [[String: Any]] = []
            func record(_ json: [String: Any]) {
                lock.lock()
                seenBodies.append(json)
                lock.unlock()
            }
            func all() -> [[String: Any]] {
                lock.lock()
                defer { lock.unlock() }
                return seenBodies
            }
        }
        let scopedMock = ModeScopedMock()
        let scopedClient = LLMClient(session: makeMockSession { request in
            if let data = Self.requestBodyData(from: request),
               let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                scopedMock.record(json)
                if json["temperature"] != nil {
                    return (400, Data(#"{"error":{"message":"temperature not supported"}}"#.utf8))
                }
            }
            return (200, Data(#"{"output_text":"ok"}"#.utf8))
        })
        _ = try await scopedClient.complete(request: translateRequest, provider: responsesProvider, apiKey: "sk-test")
        _ = try await scopedClient.complete(request: explainRequest, provider: responsesProvider, apiKey: "sk-test")
        let recorded = scopedMock.all()
        expect(recorded.count == 3, "translate should retry once without temperature and explain should run once")
        expect(recorded[0]["temperature"] as? Double == 0.5, "first translate attempt should include default temperature 0.5")
        expect(recorded[1]["temperature"] == nil, "minimal translate fallback should drop temperature")
        expect(recorded[2]["temperature"] == nil, "responses explain must not send temperature")
        expect((recorded[2]["reasoning"] as? [String: Any])?["effort"] as? String == "high", "translate fallback must not strip explain reasoning")
        expect(recorded[2]["tools"] != nil, "translate fallback must not strip explain web_search tool")

        // 6. Follow-up transcript must not replay rigid translation instructions ("仅输出最终译文，不附前后说明").
        let runner = PromptRunner(llmClient: chatClient)
        let transcript = runner.transcriptPrompt(
            template: SettingsStore.defaultTranslatePromptTemplate,
            text: singleSentence,
            mode: .translate,
            targetLanguage: "简体中文",
            glossaryHint: nil,
            contextHint: nil
        )
        expect(!transcript.contains("仅输出最终译文，不附前后说明"), "follow-up transcript must not replay rigid output-only rules")
        expect(!transcript.contains("将 `<source_text>` 中的英文译为"), "follow-up transcript must not replay system instructions")
        expect(transcript.contains(singleSentence), "follow-up transcript must preserve source text")

        // 7. Default prompt migration: legacy translate & explain defaults auto-upgrade, custom prompts stay put.
        let suiteName = "WhyText.SelfTests.PromptMigration.\(UUID().uuidString)"
        guard let migrationDefaults = UserDefaults(suiteName: suiteName) else {
            fail("could not create isolated UserDefaults suite for prompt migration test")
            return
        }
        defer { migrationDefaults.removePersistentDomain(forName: suiteName) }
        let migrationKeychain = APIKeychainStore(service: suiteName)

        do {
            let legacyStore = SettingsStore(apiKeychainStore: migrationKeychain, userDefaults: migrationDefaults)
            legacyStore.translatePromptTemplate = SettingsStore.legacyTranslatePromptTemplates[0]
            legacyStore.explainPromptTemplate = SettingsStore.legacyExplainPromptTemplates[0]
        }
        let upgradedStore = SettingsStore(apiKeychainStore: migrationKeychain, userDefaults: migrationDefaults)
        expect(
            upgradedStore.translatePromptTemplate == SettingsStore.defaultTranslatePromptTemplate,
            "previous default translate template must auto-upgrade to new default"
        )
        expect(
            upgradedStore.explainPromptTemplate == SettingsStore.defaultExplainPromptTemplate,
            "previous default explain template must auto-upgrade to new default"
        )

        let customTemplate = "自定义翻译指令：\n\n<source_text>\n{{text}}\n</source_text>"
        do {
            let customStore = SettingsStore(apiKeychainStore: migrationKeychain, userDefaults: migrationDefaults)
            customStore.translatePromptTemplate = customTemplate
        }
        let preservedStore = SettingsStore(apiKeychainStore: migrationKeychain, userDefaults: migrationDefaults)
        expect(
            preservedStore.translatePromptTemplate == customTemplate,
            "customized translate template must be preserved across launches"
        )
    }

    // MARK: - Translation reasoning mode

    private static func testTranslationReasoningModePayloadsAndIsolation() async throws {
        final class PayloadRecorder: @unchecked Sendable {
            private let lock = NSLock()
            var bodies: [[String: Any]] = []
            func append(_ json: [String: Any]) {
                lock.lock()
                bodies.append(json)
                lock.unlock()
            }
            func all() -> [[String: Any]] {
                lock.lock()
                defer { lock.unlock() }
                return bodies
            }
        }

        let recorder = PayloadRecorder()
        let client = LLMClient(session: makeMockSession { request in
            if let data = Self.requestBodyData(from: request),
               let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                recorder.append(json)
            }
            if request.url?.path.hasSuffix("/responses") == true {
                return (200, Data(#"{"output_text":"译文"}"#.utf8))
            }
            return (200, Data(#"{"choices":[{"message":{"role":"assistant","content":"译文"}}]}"#.utf8))
        })

        let standardRequest = UnifiedTranslationRequest(
            model: "test-model",
            sourceText: "A long paragraph worth reasoning over.",
            sourceLanguage: "auto",
            targetLanguage: "简体中文",
            mode: .translate,
            promptTemplate: "{{text}}",
            stream: false,
            includeStructureHint: false,
            enableReasoning: false
        )
        var reasoningRequest = standardRequest
        reasoningRequest.enableReasoning = true

        // 1. DeepSeek Chat Completions: standard uses disabled + temp 1.0; reasoning uses enabled without temperature/reasoning_effort.
        let deepSeek = LLMProvider(name: "DeepSeek", baseURL: "https://api.deepseek.com", model: "deepseek-chat", apiMode: .chatCompletions)
        _ = try await client.complete(request: standardRequest, provider: deepSeek, apiKey: "sk-test")
        _ = try await client.complete(request: reasoningRequest, provider: deepSeek, apiKey: "sk-test")

        // 2. Non-DeepSeek Chat Completions: reasoning translate sends reasoning_effort: "high" without temperature/thinking.
        let standardChat = LLMProvider(name: "OpenAI", baseURL: "https://api.openai.com", model: "o3-mini", apiMode: .chatCompletions)
        _ = try await client.complete(request: reasoningRequest, provider: standardChat, apiKey: "sk-test")

        // 3. Responses API: reasoning translate sends reasoning.effort: "high" without temperature or web_search tools.
        let responsesProvider = LLMProvider(name: "Resp", baseURL: "https://api.openai.com", model: "gpt-5", apiMode: .responses)
        _ = try await client.complete(request: reasoningRequest, provider: responsesProvider, apiKey: "sk-test")

        let captured = recorder.all()
        expect(captured.count == 4, "expected 4 captured payloads, got \(captured.count)")

        expect((captured[0]["thinking"] as? [String: Any])?["type"] as? String == "disabled", "standard DeepSeek translate disables thinking")
        expect(captured[0]["temperature"] as? Double == 1.0, "standard DeepSeek translate keeps temperature 1.0")
        expect(captured[0]["reasoning_effort"] == nil, "standard DeepSeek translate omits reasoning_effort")

        expect((captured[1]["thinking"] as? [String: Any])?["type"] as? String == "enabled", "reasoning DeepSeek translate enables thinking")
        expect(captured[1]["temperature"] == nil, "reasoning DeepSeek translate omits temperature")
        expect(captured[1]["reasoning_effort"] == nil, "reasoning DeepSeek translate omits reasoning_effort")

        expect(captured[2]["reasoning_effort"] as? String == "high", "non-DeepSeek chat reasoning translate sends reasoning_effort=high")
        expect(captured[2]["temperature"] == nil, "non-DeepSeek chat reasoning translate omits temperature")
        expect(captured[2]["thinking"] == nil, "non-DeepSeek chat reasoning translate omits thinking")

        expect((captured[3]["reasoning"] as? [String: Any])?["effort"] as? String == "high", "responses reasoning translate sends effort=high")
        expect(captured[3]["temperature"] == nil, "responses reasoning translate omits temperature")
        expect(captured[3]["tools"] == nil, "responses reasoning translate must not enable web_search tools")

        // 4. Minimal-parameter HTTP 400 fallback stays isolated between standard and reasoning translate.
        let fallbackRecorder = PayloadRecorder()
        let fallbackClient = LLMClient(session: makeMockSession { request in
            if let data = Self.requestBodyData(from: request),
               let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                fallbackRecorder.append(json)
                if json["temperature"] != nil {
                    return (400, Data(#"{"error":{"message":"temperature not supported"}}"#.utf8))
                }
            }
            return (200, Data(#"{"output_text":"ok"}"#.utf8))
        })
        _ = try await fallbackClient.complete(request: standardRequest, provider: responsesProvider, apiKey: "sk-test")
        _ = try await fallbackClient.complete(request: reasoningRequest, provider: responsesProvider, apiKey: "sk-test")
        let fallbackBodies = fallbackRecorder.all()
        expect(fallbackBodies.count == 3, "standard translate retries minimal while reasoning translate runs once")
        expect(fallbackBodies[0]["temperature"] as? Double == 0.5, "first standard attempt sends temperature")
        expect(fallbackBodies[1]["temperature"] == nil, "standard fallback strips optional parameters")
        expect((fallbackBodies[2]["reasoning"] as? [String: Any])?["effort"] as? String == "high", "standard translate fallback must not strip reasoning translate effort")

        // 5. SettingsStore defaults enableTranslationReasoning to false and persists changes.
        let suiteName = "WhyText.SelfTests.ReasoningSetting.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fail("could not create isolated UserDefaults suite for reasoning setting test")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let keychain = APIKeychainStore(service: suiteName)

        do {
            let store = SettingsStore(apiKeychainStore: keychain, userDefaults: defaults)
            expect(store.enableTranslationReasoning == false, "enableTranslationReasoning must default to false")
            store.enableTranslationReasoning = true
        }
        let reloaded = SettingsStore(apiKeychainStore: keychain, userDefaults: defaults)
        expect(reloaded.enableTranslationReasoning == true, "enableTranslationReasoning must persist across launches")

        // 6. HistoryCacheKey isolates reasoning vs standard results and decodes legacy keys without reasoningEnabled.
        let standardKey = HistoryCacheKey(
            action: .translate,
            targetLanguage: .simplifiedChinese,
            providerID: deepSeek.id,
            baseURL: deepSeek.baseURL,
            model: deepSeek.model,
            apiMode: deepSeek.apiMode,
            template: "{{text}}",
            maxInputCharacters: 4000,
            splitLongInput: true,
            glossaryHint: nil,
            contextHint: nil,
            temperature: 1.0,
            reasoningEnabled: nil
        )
        let reasoningKey = HistoryCacheKey(
            action: .translate,
            targetLanguage: .simplifiedChinese,
            providerID: deepSeek.id,
            baseURL: deepSeek.baseURL,
            model: deepSeek.model,
            apiMode: deepSeek.apiMode,
            template: "{{text}}",
            maxInputCharacters: 4000,
            splitLongInput: true,
            glossaryHint: nil,
            contextHint: nil,
            temperature: nil,
            reasoningEnabled: true
        )
        expect(standardKey != reasoningKey, "reasoning mode must not hit standard history cache")

        let legacyJSON = """
        {
          "action": "translate",
          "targetLanguage": "zh-Hans",
          "providerID": "\(deepSeek.id.uuidString)",
          "baseURL": "https://api.deepseek.com",
          "model": "deepseek-chat",
          "apiMode": "chatCompletions",
          "template": "{{text}}",
          "maxInputCharacters": 4000,
          "splitLongInput": true
        }
        """
        let decodedLegacy = try JSONDecoder().decode(HistoryCacheKey.self, from: Data(legacyJSON.utf8))
        expect(decodedLegacy.reasoningEnabled == nil, "legacy HistoryCacheKey JSON must decode with reasoningEnabled == nil")
    }

    // MARK: - Markdown paragraph & link rendering

    private static func testMarkdownRenderingParagraphsAndLinks() {
        // 1. Single-newline multi-paragraph LLM output renders with real paragraph breaks and preserves external links.
        let singleNewlineOutput = """
        用 Rust 重写你的应用，速度并不会凭空起飞。不妨试试拿掉抽象层。
        我有个[副业项目](https://example.com/indexer)，多年来自然生长起来。
        也可以直接看 https://example.com/bench。
        """
        let rendered = MarkdownRenderer.renderNSAttributedString(singleNewlineOutput, fontSize: 16)
        expect(
            rendered.string.components(separatedBy: "\n").count == 3,
            "single-newline prose must render as 3 distinct paragraphs, got: \(rendered.string.debugDescription)"
        )

        var foundLinks: [(String, URL)] = []
        rendered.enumerateAttribute(.link, in: NSRange(location: 0, length: rendered.length)) { value, range, _ in
            if let url = value as? URL {
                let text = (rendered.string as NSString).substring(with: range)
                foundLinks.append((text, url))
            }
        }
        expect(foundLinks.count == 2, "expected 2 clickable links (Markdown + bare URL), got \(foundLinks)")
        expect(foundLinks[0].0 == "副业项目" && foundLinks[0].1.absoluteString == "https://example.com/indexer", "Markdown link preserved")
        expect(foundLinks[1].0 == "https://example.com/bench" && foundLinks[1].1.absoluteString == "https://example.com/bench", "bare URL auto-linked")

        // 2. Multi-paragraph blockquotes and list items must not smash paragraphs together or duplicate bullets.
        let nested = """
        > 引用第一段
        >
        > 引用第二段

        - 列表第一段

          列表续段
        """
        let nestedRendered = MarkdownRenderer.renderNSAttributedString(nested, fontSize: 16)
        expect(
            nestedRendered.string.contains("引用第一段\n引用第二段"),
            "blockquote sibling paragraphs must stay separated, got: \(nestedRendered.string.debugDescription)"
        )
        expect(
            nestedRendered.string.contains("• 列表第一段\n列表续段"),
            "multi-paragraph list item must separate paragraphs without duplicating bullet, got: \(nestedRendered.string.debugDescription)"
        )

        // 3. Unsafe links (javascript:) are never given clickable .link attributes.
        let unsafeRendered = MarkdownRenderer.renderNSAttributedString("点击[这里](javascript:alert(1))", fontSize: 16)
        var hasUnsafeLink = false
        unsafeRendered.enumerateAttribute(.link, in: NSRange(location: 0, length: unsafeRendered.length)) { value, _, _ in
            if value != nil { hasUnsafeLink = true }
        }
        expect(!hasUnsafeLink, "javascript: links must not be clickable")

        // 4. Plain-text clipboard export keeps blank-line paragraph breaks between prose blocks.
        let plainCopied = MarkdownRenderer.pasteboardPlainText("第一段。\n第二段。\n\n- 项一\n- 项二")
        expect(
            plainCopied == "第一段。\n\n第二段。\n\n• 项一\n• 项二",
            "plain pasteboard export preserves paragraph blank lines and tight lists, got: \(plainCopied.debugDescription)"
        )

        // 4b. Typography invariants: uniform size-adaptive line height, asymmetric heading
        // proximity (wider above than below), hanging-indent lists, blockquote indent,
        // calibrated inline code size, and zero trailing spacing on the last block.
        let bodySize: CGFloat = 15
        expect(MarkdownRenderer.bodyLineHeight(for: 15) == 24, "15pt body line height should be 24pt (1.60x)")
        expect(
            MarkdownRenderer.bodyLineHeight(for: 24) / 24 < MarkdownRenderer.bodyLineHeight(for: 13) / 13,
            "relative line height should taper slightly as font size grows"
        )

        let richMarkdown = """
        导语段落包含 `inline_code` 与英文 Typography 混排。

        ## 分节标题

        标题后的正文段落。

        - 列表项一
        - 列表项二

        > 引用内容
        """
        let rich = MarkdownRenderer.renderNSAttributedString(richMarkdown, fontSize: bodySize)
        let richNS = rich.string as NSString

        func style(of substring: String) -> NSParagraphStyle? {
            let range = richNS.range(of: substring)
            guard range.location != NSNotFound else { return nil }
            return rich.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
        }

        let introStyle = style(of: "导语段落")
        let headingStyle = style(of: "分节标题")
        let listItem1Style = style(of: "列表项一")
        let quoteStyle = style(of: "引用内容")

        expect(introStyle != nil && headingStyle != nil, "intro and heading must have paragraph styles")
        if let introStyle, let headingStyle {
            expect(
                introStyle.paragraphSpacing >= headingStyle.paragraphSpacing * 2,
                "space before heading (\(introStyle.paragraphSpacing)) must be at least 2x space after heading (\(headingStyle.paragraphSpacing))"
            )
            expect(
                introStyle.minimumLineHeight == 24 && introStyle.maximumLineHeight == 0,
                "body should use 24pt minimumLineHeight with uncapped maximumLineHeight"
            )
            expect(headingStyle.hyphenationFactor == 0, "headings must disable hyphenation")
        }
        if let listItem1Style {
            expect(
                listItem1Style.headIndent > 0 && listItem1Style.firstLineHeadIndent == 0,
                "list items must use hanging indent"
            )
            expect(
                listItem1Style.paragraphSpacing < round(bodySize * 0.65),
                "sibling list items should stay tighter than body paragraphs"
            )
        }
        if let quoteStyle {
            expect(quoteStyle.firstLineHeadIndent > 0 && quoteStyle.headIndent > 0, "blockquotes must indent")
            expect(quoteStyle.paragraphSpacing == 0, "last block must have zero trailing paragraphSpacing")
        }

        let codeRange = richNS.range(of: "inline_code")
        expect(codeRange.location != NSNotFound, "inline code span must render")
        if codeRange.location != NSNotFound,
           let codeFont = rich.attribute(.font, at: codeRange.location, effectiveRange: nil) as? NSFont {
            expect(
                codeFont.pointSize < bodySize && codeFont.pointSize >= bodySize * 0.85,
                "inline code font (\(codeFont.pointSize)) must calibrate smaller than body (\(bodySize))"
            )
        }

        // 5. Prompt injects paragraph blank-line hint and link-preservation hint only when applicable.
        let linkedMultiPara = UnifiedTranslationRequest(
            model: "test-model",
            sourceText: "First paragraph with [Rust](https://www.rust-lang.org).\n\nSecond paragraph.",
            sourceLanguage: "auto",
            targetLanguage: "简体中文",
            mode: .translate,
            promptTemplate: SettingsStore.defaultTranslatePromptTemplate,
            stream: false,
            includeStructureHint: true
        ).renderedMessages(supportsWebSearch: false)
        expect(
            linkedMultiPara.instructions?.contains("段间以空行分隔") == true,
            "multi-paragraph request must include blank-line structure hint"
        )
        expect(
            linkedMultiPara.instructions?.contains("保留原文中的 Markdown 行内链接") == true,
            "linked request must include link-preservation hint"
        )

        let plainSinglePara = UnifiedTranslationRequest(
            model: "test-model",
            sourceText: "Single plain sentence.",
            sourceLanguage: "auto",
            targetLanguage: "简体中文",
            mode: .translate,
            promptTemplate: SettingsStore.defaultTranslatePromptTemplate,
            stream: false,
            includeStructureHint: true
        ).renderedMessages(supportsWebSearch: false)
        expect(
            plainSinglePara.instructions?.contains("保留原文中的 Markdown 行内链接") == false,
            "plain request without links must omit link-preservation hint"
        )
    }

    private static func requestBodyData(from request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
            } else {
                break
            }
        }
        return data
    }

    // MARK: - Helpers

    private static func makeMockSession(
        handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)
    ) -> URLSession {
        let id = UUID().uuidString
        MockURLProtocol.register(id: id, handler: handler)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        config.httpAdditionalHeaders = ["X-WhyText-Mock-ID": id]
        return URLSession(configuration: config)
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            fail(message)
        }
    }

    private static func fail(_ message: String) {
        fputs("StateMachineSelfTests failed: \(message)\n", stderr)
        exit(1)
    }
}

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var handlers: [String: @Sendable (URLRequest) throws -> (Int, Data)] = [:]

    static func register(id: String, handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)) {
        lock.lock()
        handlers[id] = handler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let id = request.value(forHTTPHeaderField: "X-WhyText-Mock-ID") ?? ""
        Self.lock.lock()
        let handler = Self.handlers[id]
        Self.lock.unlock()

        guard let handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        do {
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
