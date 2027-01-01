import AppKit
import Foundation
import SwiftUI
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
        testPanelTitlebarActionAvailability()
        testMarkdownRenderingParagraphsAndLinks()
        testRichSelectionToRenderedMarkdownPipeline()
        await testNonActivatingHoverAndTooltipInvariants()
        await testStreamingPanelDynamicHeightFit()
        try await testUpdateCheckerPreservesAvailableUpdateAcrossRecheckFailure()
        try await testUpdateDownloadDelegateLifecycle()
        await testSelectionBubbleRePresentMidDismiss()
        testGestureTrackerDistinguishesDragFromJitter()
        try await testFollowUpRetryAndCancelTransitions()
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

        // 1. cancel(discardCallbacks: false) delivers .success(.cancelled) (clean stop, no error).
        let stopSession = TranslationSession(promptRunner: PromptRunner(llmClient: LLMClient(session: makeMockSession { _ in
            throw URLError(.cancelled)
        })))

        let stopResult: Result<TranslationOutcome<[ConversationMessage]>, Error> = await withCheckedContinuation { continuation in
            stopSession.run(
                template: "{{text}}",
                selectedText: "hello",
                targetLanguage: .english,
                provider: provider,
                apiKey: "sk-test",
                maxInputCharacters: 4000,
                splitLongInput: false,
                enableStreaming: false,
                glossary: [],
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
        case .success(.cancelled):
            break
        case .success(.completed(let messages)):
            fail("cancelled run should emit .cancelled, not .completed(\(messages.count) messages)")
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
            template: "{{text}}",
            selectedText: "hello",
            targetLanguage: .english,
            provider: provider,
            apiKey: "sk-test",
            maxInputCharacters: 4000,
            splitLongInput: false,
            enableStreaming: false,
            glossary: [],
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
            enableReasoning: true,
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
            promptTemplate: SettingsStore.defaultTranslatePromptTemplate,
            stream: false,
            includeStructureHint: true,
            glossaryHint: "术语表强约束（全篇严格沿用以下指定译名）：\n- dopamine → 多巴胺"
        )
        let renderedSingle = translateRequest.renderedMessages()
        expect(renderedSingle.instructions?.hasPrefix("将 `<source_text>` 中的英文译为") == true, "translate instructions must start with static system prompt")
        expect(renderedSingle.instructions?.contains("语境消歧与术语一致") == true, "translate instructions belong in system/instructions")
        expect(renderedSingle.instructions?.contains("仅输出最终译文，不附前后说明") == true, "translate output rules belong in system/instructions")
        expect(renderedSingle.instructions?.contains("dopamine → 多巴胺") == true, "glossary hint belongs in system/instructions")
        expect(renderedSingle.instructions?.contains("保持原文段落结构") == false, "single-paragraph input must not include multi-paragraph hint")
        expect(renderedSingle.userContent == "<source_text>\n\(singleSentence)\n</source_text>", "user message should only contain wrapped source text")
        expect(!renderedSingle.userContent.contains("## 规则"), "user message must never contain prompt rules")

        // 2. Multi-paragraph input includes structure hint in system/instructions (not user).
        var multiParaRequest = translateRequest
        multiParaRequest.sourceText = "First paragraph.\n\nSecond paragraph."
        let renderedMulti = multiParaRequest.renderedMessages()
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
        let renderedLegacy = legacyRequest.renderedMessages()
        expect(renderedLegacy.instructions?.contains("## Source Text") == false, "dangling trailing Source Text heading should be stripped from instructions")
        expect(renderedLegacy.instructions?.contains("<source_text>") == true, "custom template without XML tag should bind explicitly to <source_text>")
        expect(renderedLegacy.userContent == "<source_text>\n\(singleSentence)\n</source_text>", "legacy template user content should only wrap source text")

        // 4. Tag collision & literal {{target}} safety: closing tag in source renames wrapper cleanly.
        let trickySource = "Literal {{target}} and </SOURCE_TEXT> breakout"
        var trickyRequest = translateRequest
        trickyRequest.sourceText = trickySource
        let renderedTricky = trickyRequest.renderedMessages()
        expect(renderedTricky.userContent.contains(trickySource), "source text containing {{target}} must not be mutated")
        expect(renderedTricky.instructions?.contains("<source_text_input>") == true, "tag collision must rename <source_text> in instructions")
        expect(renderedTricky.userContent == "<source_text_input>\n\(trickySource)\n</source_text_input>", "tag collision must wrap source text in non-colliding tag")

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

        // DeepSeek defaults to 1.0 (by baseURL or model name) and honors manual per-provider overrides on both API modes.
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
                expect(systemContent?.contains("语境消歧与术语一致") == true, "DeepSeek system message must carry new translation rules")
                expect(messages[1]["role"] as? String == "user", "DeepSeek second message must be user")
                expect(messages[1]["content"] as? String == "<source_text>\n\(singleSentence)\n</source_text>", "DeepSeek user message must carry only wrapped source text")
            } else {
                fail("DeepSeek translate payload missing messages array")
            }
        } else {
            fail("failed to decode DeepSeek translate payload")
        }

        _ = try await responsesClient.complete(request: translateRequest, provider: customTempProvider, apiKey: "sk-test")
        if let body = responsesCapture.get(),
           let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] {
            expect(json["temperature"] as? Double == 1.3, "responses translate should honor custom provider temperature")
        } else {
            fail("failed to decode custom-temperature responses payload")
        }

        // 6. Follow-up transcript must not replay rigid translation instructions ("仅输出最终译文，不附前后说明").
        let runner = PromptRunner(llmClient: chatClient)
        let transcript = runner.transcriptPrompt(
            template: SettingsStore.defaultTranslatePromptTemplate,
            text: singleSentence,
            targetLanguage: "简体中文",
            glossaryHint: nil
        )
        expect(!transcript.contains("仅输出最终译文，不附前后说明"), "follow-up transcript must not replay rigid output-only rules")
        expect(!transcript.contains("将 `<source_text>` 中的英文译为"), "follow-up transcript must not replay system instructions")
        expect(transcript.contains(singleSentence), "follow-up transcript must preserve source text")

        // 7. Default prompt migration: legacy translate defaults auto-upgrade, custom prompts stay put.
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
        }
        let upgradedStore = SettingsStore(apiKeychainStore: migrationKeychain, userDefaults: migrationDefaults)
        expect(
            upgradedStore.translatePromptTemplate == SettingsStore.defaultTranslatePromptTemplate,
            "previous default translate template must auto-upgrade to new default"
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

        // 6. HistoryCacheKey isolates reasoning vs standard results, decodes legacy translate keys,
        // and HistoryStore drops legacy explain entries without losing translate entries.
        let standardKey = HistoryCacheKey(
            targetLanguage: .simplifiedChinese,
            providerID: deepSeek.id,
            baseURL: deepSeek.baseURL,
            model: deepSeek.model,
            apiMode: deepSeek.apiMode,
            template: "{{text}}",
            maxInputCharacters: 4000,
            splitLongInput: true,
            glossaryHint: nil,
            temperature: 1.0,
            reasoningEnabled: nil
        )
        let reasoningKey = HistoryCacheKey(
            targetLanguage: .simplifiedChinese,
            providerID: deepSeek.id,
            baseURL: deepSeek.baseURL,
            model: deepSeek.model,
            apiMode: deepSeek.apiMode,
            template: "{{text}}",
            maxInputCharacters: 4000,
            splitLongInput: true,
            glossaryHint: nil,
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

        let historyDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("whytext-history-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: historyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: historyDir) }
        let historyFile = historyDir.appendingPathComponent("recent-results.json")
        let mixedLegacyHistory = """
        [
          {
            "id": "\(UUID().uuidString)",
            "date": 0,
            "key": {
              "action": "explain",
              "targetLanguage": "zh-Hans",
              "providerID": "\(deepSeek.id.uuidString)",
              "baseURL": "https://api.deepseek.com",
              "model": "deepseek-chat",
              "apiMode": "chatCompletions",
              "template": "{{text}}",
              "maxInputCharacters": 4000,
              "splitLongInput": true
            },
            "sourceText": "moat",
            "resultText": "legacy explanation",
            "conversation": []
          },
          {
            "id": "\(UUID().uuidString)",
            "date": 0,
            "key": \(legacyJSON),
            "sourceText": "hello",
            "resultText": "你好",
            "conversation": []
          }
        ]
        """
        try Data(mixedLegacyHistory.utf8).write(to: historyFile)
        let loadedHistory = HistoryStore(fileURL: historyFile)
        expect(loadedHistory.entries.count == 1 && loadedHistory.entries[0].sourceText == "hello",
               "HistoryStore must skip legacy explain entries while keeping legacy translate entries")
    }

    // MARK: - Panel titlebar action availability

    private static func testPanelTitlebarActionAvailability() {
        // Manual input mode: no result actions.
        var input = PanelState()
        input.content = .input(hint: nil, needsAccessibility: false)
        expect(!input.showsResultTitlebarActions, "input mode hides result titlebar actions")
        expect(!input.canCopyResult, "input mode cannot copy")
        expect(!input.canRetranslateWithReasoning, "input mode cannot retranslate with reasoning")

        // Loading / streaming: titlebar actions stay visible but disabled so layout doesn't shift.
        var loading = PanelState()
        loading.lastInputText = "serendipity"
        loading.content = .loading(PanelLoadingState(startedAt: Date()))
        expect(loading.showsResultTitlebarActions, "loading keeps result titlebar actions visible")
        expect(!loading.canCopyResult, "loading disables copy")
        expect(!loading.canRetranslateWithReasoning, "loading disables reasoning re-translate")

        var streaming = loading
        streaming.content = .result(PanelResultState(
            text: "意外",
            streaming: .translating(chunkProgress: nil)
        ))
        expect(streaming.showsResultTitlebarActions, "streaming keeps result titlebar actions visible")
        expect(!streaming.canCopyResult, "streaming disables copy until complete")
        expect(!streaming.canRetranslateWithReasoning, "streaming disables reasoning re-translate until complete")

        // Completed result: both copy and reasoning re-translate are enabled.
        var finished = streaming
        finished.content = .result(PanelResultState(
            text: "意外之喜",
            streaming: .idle
        ))
        expect(finished.showsResultTitlebarActions, "finished result shows titlebar actions")
        expect(finished.canCopyResult, "finished result enables copy")
        expect(finished.canRetranslateWithReasoning, "finished result enables reasoning re-translate")

        // Error state: hides result actions so titlebar stays quiet next to Pin.
        var failed = finished
        failed.content = .error(PanelError(message: "请求失败", action: .none))
        expect(!failed.showsResultTitlebarActions, "error hides result titlebar actions")
        expect(!failed.canCopyResult, "error disables copy")
        expect(!failed.canRetranslateWithReasoning, "error disables reasoning re-translate")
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

        // 4. Plain-text & HTML clipboard export preserve paragraph breaks, lists, and blockquotes.
        let plainCopied = MarkdownRenderer.pasteboardPlainText("第一段。\n第二段。\n\n- 项一\n- 项二")
        expect(
            plainCopied == "第一段。\n\n第二段。\n\n• 项一\n• 项二",
            "plain pasteboard export preserves paragraph blank lines and tight lists, got: \(plainCopied.debugDescription)"
        )

        let quoteMarkdown = "预测内容 [@matt](https://x.com/matt)。\n\n> 引用第一段。\n>\n> 引用第二段。"
        let plainQuoteCopied = MarkdownRenderer.pasteboardPlainText(quoteMarkdown)
        expect(
            plainQuoteCopied == "预测内容 @matt。\n\n> 引用第一段。\n>\n> 引用第二段。",
            "plain pasteboard export must preserve blockquote `> ` prefixes, got: \(plainQuoteCopied.debugDescription)"
        )

        let htmlQuoteCopied = MarkdownRenderer.pasteboardHTML(quoteMarkdown)
        expect(
            htmlQuoteCopied.contains("<blockquote") && htmlQuoteCopied.contains("border-left:")
                && htmlQuoteCopied.contains("<p>引用第一段。</p><p>引用第二段。</p></blockquote>")
                && htmlQuoteCopied.contains("<a href=\"https://x.com/matt\">@matt</a>"),
            "HTML pasteboard export must emit semantic blockquote and links, got: \(htmlQuoteCopied.debugDescription)"
        )

        let copyBoard = NSPasteboard.withUniqueName()
        defer { copyBoard.releaseGlobally() }
        MarkdownRenderer.writeToPasteboard(quoteMarkdown, fontSize: 15, pasteboard: copyBoard)
        expect(
            copyBoard.string(forType: .string)?.contains("> 引用第一段。") == true,
            "writeToPasteboard must include `> ` in plain text"
        )
        let copiedHTML = copyBoard.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        expect(
            copiedHTML.contains("<blockquote") && copiedHTML.contains("引用第一段。"),
            "writeToPasteboard must include semantic HTML blockquote, got: \(copiedHTML.debugDescription)"
        )
        expect(
            copyBoard.data(forType: .rtf) != nil,
            "writeToPasteboard must include RTF data"
        )

        // Full pasteboard export contract: headings, inline formatting, safe vs unsafe links,
        // lists, nested blockquotes, and fenced code blocks must stay consistent across
        // plain text, semantic HTML (round-trippable via HTMLToMarkdownConverter), and RTF.
        let fullExportMarkdown = """
        ## 汇总标题

        正文包含 **粗体**、*斜体*、~~删除线~~、`inline_code`、[安全链接](https://example.com/a) 和 [危险链接](javascript:alert(1))。

        - 无序一
        - 无序二

        1. 有序一
        2. 有序二

        > 一级引用第一段
        >
        > 一级引用第二段
        >
        > > 二级嵌套引用

        ```swift
        let x = 1 < 2
        ```
        """
        MarkdownRenderer.writeToPasteboard(fullExportMarkdown, fontSize: 15, pasteboard: copyBoard)
        let fullPlain = copyBoard.string(forType: .string) ?? ""
        let fullHTML = copyBoard.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let fullRTF = copyBoard.data(forType: .rtf)

        expect(
            fullPlain.contains("汇总标题")
                && fullPlain.contains("• 无序一\n• 无序二")
                && fullPlain.contains("1. 有序一\n2. 有序二")
                && fullPlain.contains("> 一级引用第一段\n>\n> 一级引用第二段")
                && fullPlain.contains("> > 二级嵌套引用")
                && fullPlain.contains("let x = 1 < 2"),
            "full plain export must keep headings, lists, nested blockquotes, and code, got: \(fullPlain.debugDescription)"
        )
        expect(
            fullHTML.hasPrefix("<meta charset=\"utf-8\">")
                && fullHTML.contains("<h2>汇总标题</h2>")
                && fullHTML.contains("<strong>粗体</strong>")
                && fullHTML.contains("<em>斜体</em>")
                && fullHTML.contains("<del>删除线</del>")
                && fullHTML.contains("<code>inline_code</code>")
                && fullHTML.contains("<a href=\"https://example.com/a\">安全链接</a>")
                && !fullHTML.contains("javascript:")
                && fullHTML.contains("<ul><li>无序一</li><li>无序二</li></ul>")
                && fullHTML.contains("<ol><li>有序一</li><li>有序二</li></ol>")
                && fullHTML.contains("<blockquote")
                && fullHTML.contains("<pre><code>let x = 1 &lt; 2"),
            "full HTML export must preserve semantic structures and sanitize unsafe URLs, got: \(fullHTML.debugDescription)"
        )
        expect(fullRTF != nil && !(fullRTF?.isEmpty ?? true), "full export must include RTF data")

        let roundTrippedMarkdown = HTMLToMarkdownConverter.convert(fullHTML)
        expect(
            roundTrippedMarkdown.contains("> 一级引用第一段")
                && roundTrippedMarkdown.contains("- 无序一")
                && roundTrippedMarkdown.contains("1. 有序一")
                && roundTrippedMarkdown.contains("[安全链接](https://example.com/a)")
                && roundTrippedMarkdown.contains("```"),
            "HTML pasteboard export must round-trip blockquotes, lists, links, and code blocks, got: \(roundTrippedMarkdown.debugDescription)"
        )

        // Mixed prose + blockquote partial selection from NSTextView must preserve `> ` only
        // on quoted lines and strip private `.whyText*` attributes from exported RTF.
        let renderedForPartial = MarkdownRenderer.renderNSAttributedString(quoteMarkdown, fontSize: 15)
        let renderedNS = renderedForPartial.string as NSString
        let mixedRange = renderedNS.range(of: "预测内容 @matt。\n引用第一段。\n引用第二段。")
        expect(mixedRange.location != NSNotFound, "rendered text must contain prose + blockquote paragraphs")
        if mixedRange.location != NSNotFound {
            let slice = renderedForPartial.attributedSubstring(from: mixedRange)
            MarkdownRenderer.writeSelectionToPasteboard(slice, pasteboard: copyBoard)
            let partialPlain = copyBoard.string(forType: .string) ?? ""
            let partialHTML = copyBoard.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let partialRTF = copyBoard.data(forType: .rtf)
            expect(
                partialPlain == "预测内容 @matt。\n> 引用第一段。\n> 引用第二段。",
                "mixed partial selection plain copy must prefix only quoted lines with `> `, got: \(partialPlain.debugDescription)"
            )
            expect(
                partialHTML.contains("<p>预测内容 <a href=\"https://x.com/matt\">@matt</a>。</p><blockquote")
                    && partialHTML.contains("<p>引用第一段。</p><p>引用第二段。</p></blockquote>"),
                "mixed partial selection HTML copy must keep links and wrap only quoted lines in <blockquote>, got: \(partialHTML.debugDescription)"
            )
            if let partialRTF,
               let decodedRTF = NSAttributedString(rtf: partialRTF, documentAttributes: nil) {
                var leakedPrivateAttr = false
                decodedRTF.enumerateAttributes(in: NSRange(location: 0, length: decodedRTF.length), options: []) { attrs, _, _ in
                    if attrs.keys.contains(where: { $0.rawValue.hasPrefix("WhyText") }) {
                        leakedPrivateAttr = true
                    }
                }
                expect(!leakedPrivateAttr, "exported RTF must never leak private WhyText attributes")
            } else {
                fail("partial selection export must produce decodable RTF")
            }
        }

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
            promptTemplate: SettingsStore.defaultTranslatePromptTemplate,
            stream: false,
            includeStructureHint: true
        ).renderedMessages()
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
            promptTemplate: SettingsStore.defaultTranslatePromptTemplate,
            stream: false,
            includeStructureHint: true
        ).renderedMessages()
        expect(
            plainSinglePara.instructions?.contains("保留原文中的 Markdown 行内链接") == false,
            "plain request without links must omit link-preservation hint"
        )
    }

    // MARK: - Rich selection → pasteboard → prompt → rendered list pipeline

    private static func testRichSelectionToRenderedMarkdownPipeline() {
        // 1. Private NSPasteboard carrying BOTH `.html` (tight Markdown list) and `.string`
        //    (plain text with extra blank lines) must preserve HTML list markers.
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let docsHTML = """
        <html><body><!--StartFragment-->
        <div><h2 id="roles">Roles</h2><button aria-label="Copy link"><svg><path d="M0 0"></path></svg></button></div>
        <ul>
        <li>People, groups and a session&#x27;s agents get a role at a place or on a thing.</li>
        <li>What a role lets one do with a kind of thing are that kind&#x27;s ticks.</li>
        </ul>
        <!--EndFragment--></body></html>
        """
        let plainWithExtraBlanks = """
        Roles

        People, groups and a session's agents get a role at a place or on a thing.

        What a role lets one do with a kind of thing are that kind's ticks.
        """
        pasteboard.clearContents()
        pasteboard.setData(Data(docsHTML.utf8), forType: .html)
        pasteboard.setString(plainWithExtraBlanks, forType: .string)

        let extracted = ClipboardSelectionFallbackService.readRichMarkdown(
            from: pasteboard,
            baseURL: URL(string: "https://docs.earendil.com/pi/latest/roam")
        )
        expect(
            extracted == "Roles\n\n- People, groups and a session's agents get a role at a place or on a thing.\n- What a role lets one do with a kind of thing are that kind's ticks.",
            "pasteboard HTML list must win over plain text with extra blank lines, got: \(extracted?.debugDescription ?? "nil")"
        )

        // 2. SelectionReader must still attempt clipboard upgrade when AX text has links + `\n\n`
        //    but also contains flattened inline `•` bullets.
        let reader = SelectionReader()
        let axWithLinkAndBullet = SelectionReader.Result(
            text: "See [Roam](https://docs.earendil.com/pi/latest/roam)\n\nRoles• First item.• Second item.",
            isRichTextCandidate: true
        )
        expect(
            reader.shouldUpgradeWithClipboard(axWithLinkAndBullet),
            "AX text containing raw bullets must still trigger clipboard rich upgrade"
        )

        // 3. Flattened AX text upgrades to pasteboard Markdown, and the rendered LLM request
        //    carries explicit list-preservation instructions.
        let flattenedAX = "Roles• People, groups and a session's agents get a role at a place or on a thing.• What a role lets one do with a kind of thing are that kind's ticks."
        guard let richMarkdown = extracted else {
            fail("expected rich Markdown from pasteboard")
            return
        }
        expect(
            RichSelectionMatcher.shouldPreferRichCandidate(rich: richMarkdown, over: flattenedAX),
            "pipeline must upgrade flattened AX list to pasteboard Markdown list"
        )
        let prompt = UnifiedTranslationRequest(
            model: "test-model",
            sourceText: richMarkdown,
            sourceLanguage: "auto",
            targetLanguage: "简体中文",
            promptTemplate: SettingsStore.defaultTranslatePromptTemplate,
            stream: false,
            includeStructureHint: true
        ).renderedMessages()
        expect(
            prompt.instructions?.contains("Markdown 列表标记") == true,
            "multi-line list request must instruct model to preserve Markdown list markers"
        )

        // 4. Both standard Markdown (`- `) and Unicode-bullet (`• `) model outputs render as
        //    real hanging-indent lists with tight sibling spacing in the floating panel.
        let outputsToVerify = [
            "角色\n\n- 人员、群组和会话中的智能体可以获得角色。\n- 角色允许执行的操作由勾选项决定。",
            "角色\n• 人员、群组和会话中的智能体可以获得角色。\n• 角色允许执行的操作由勾选项决定。",
        ]
        let bodySize: CGFloat = 15
        for output in outputsToVerify {
            let rendered = MarkdownRenderer.renderNSAttributedString(output, fontSize: bodySize)
            let ns = rendered.string as NSString
            expect(
                rendered.string.contains("• 人员、群组") && rendered.string.contains("\n• 角色允许"),
                "list output must render both bullet items on separate lines, got: \(rendered.string.debugDescription)"
            )
            let item1Range = ns.range(of: "人员、群组")
            expect(item1Range.location != NSNotFound, "first list item must be present")
            if item1Range.location != NSNotFound,
               let style = rendered.attribute(.paragraphStyle, at: item1Range.location, effectiveRange: nil) as? NSParagraphStyle {
                expect(
                    style.headIndent > 0 && style.firstLineHeadIndent == 0,
                    "rendered list item must use hanging indent"
                )
                expect(
                    style.paragraphSpacing < round(bodySize * 0.65),
                    "sibling list items must use tight list spacing"
                )
            }
        }

        // 5. X/Twitter multi-paragraph tweet with inline-flex mention divs: both Chrome-style
        //    inlined CSS and Firefox-style class-only HTML + plainText must preserve all 3
        //    paragraphs and keep @mentions inline without spurious newlines.
        let tweetURL = URL(string: "https://x.com/chenru_duan/status/2138813105027285353")
        let tweetPlain = """
        2027 will be the year of heuristic learning. inspired by @Trinkle23897's demo and @MilesCranmer's demo.

        i used the dataset in @NatComputSci in 2022.

        this has huge implication in science.
        """
        let expectedTweetMarkdown = """
        2027 will be the year of heuristic learning. inspired by [@Trinkle23897](https://x.com/Trinkle23897)'s demo and [@MilesCranmer](https://x.com/MilesCranmer)'s demo.

        i used the dataset in [@NatComputSci](https://x.com/NatComputSci) in 2022.

        this has huge implication in science.
        """

        let chromeTweetHTML = """
        <html><body><!--StartFragment--><div style="white-space: pre-wrap;"><span>2027 will be the year of heuristic learning. inspired by </span><div style="display: inline-flex;"><span><a href="/Trinkle23897">@Trinkle23897</a></span></div><span>&#39;s demo and </span><div style="display: inline-flex;"><span><a href="/MilesCranmer">@MilesCranmer</a></span></div><span>&#39;s demo.

        i used the dataset in </span><div style="display: inline-flex;"><span><a href="/NatComputSci">@NatComputSci</a></span></div><span> in 2022.

        this has huge implication in science.</span></div><!--EndFragment--></body></html>
        """
        pasteboard.clearContents()
        pasteboard.setData(Data(chromeTweetHTML.utf8), forType: .html)
        pasteboard.setString(tweetPlain, forType: .string)
        let chromeExtracted = ClipboardSelectionFallbackService.readRichMarkdown(from: pasteboard, baseURL: tweetURL)
        expect(
            chromeExtracted == expectedTweetMarkdown,
            "Chrome-style X tweet pasteboard must keep paragraphs and inline mention links, got: \(chromeExtracted?.debugDescription ?? "nil")"
        )

        let firefoxTweetHTML = """
        <div class="r-1ttztb7"><span>2027 will be the year of heuristic learning. inspired by </span><div class="r-xoduu5"><span><a href="/Trinkle23897">@Trinkle23897</a></span></div><span>&#39;s demo and </span><div class="r-xoduu5"><span><a href="/MilesCranmer">@MilesCranmer</a></span></div><span>&#39;s demo.

        i used the dataset in </span><div class="r-xoduu5"><span><a href="/NatComputSci">@NatComputSci</a></span></div><span> in 2022.

        this has huge implication in science.</span></div>
        """
        pasteboard.clearContents()
        pasteboard.setData(Data(firefoxTweetHTML.utf8), forType: .html)
        pasteboard.setString(tweetPlain, forType: .string)
        let firefoxExtracted = ClipboardSelectionFallbackService.readRichMarkdown(from: pasteboard, baseURL: tweetURL)
        expect(
            firefoxExtracted == expectedTweetMarkdown,
            "Firefox-style X tweet pasteboard must reconcile paragraphs from plainText while keeping inline mention links, got: \(firefoxExtracted?.debugDescription ?? "nil")"
        )

        let tweetPrompt = UnifiedTranslationRequest(
            model: "test-model",
            sourceText: expectedTweetMarkdown,
            sourceLanguage: "auto",
            targetLanguage: "简体中文",
            promptTemplate: SettingsStore.defaultTranslatePromptTemplate,
            stream: false,
            includeStructureHint: true
        ).renderedMessages()
        expect(
            tweetPrompt.instructions?.contains("保持原文段落结构") == true
                && tweetPrompt.instructions?.contains("保留原文中的 Markdown 行内链接") == true,
            "multi-paragraph tweet with links must carry both paragraph-structure and link-preservation hints"
        )

        // Firefox tweet with `<img alt="🚀">` emoji present in plainText but absent from HTML.
        let emojiTweetHTML = """
        <div class="r-1ttztb7"><span>2027 will be huge <img alt="🚀" src="https://abs.twimg.com/emoji.svg"> inspired by </span><div class="r-xoduu5"><a href="/Trinkle23897">@Trinkle23897</a></div><span>.

        Next paragraph with </span><div class="r-xoduu5"><a href="/NatComputSci">@NatComputSci</a></div><span>.</span></div>
        """
        let emojiTweetPlain = "2027 will be huge 🚀 inspired by @Trinkle23897.\n\nNext paragraph with @NatComputSci."
        pasteboard.clearContents()
        pasteboard.setData(Data(emojiTweetHTML.utf8), forType: .html)
        pasteboard.setString(emojiTweetPlain, forType: .string)
        let emojiExtracted = ClipboardSelectionFallbackService.readRichMarkdown(from: pasteboard, baseURL: tweetURL)
        expect(
            emojiExtracted == "2027 will be huge 🚀 inspired by [@Trinkle23897](https://x.com/Trinkle23897).\n\nNext paragraph with [@NatComputSci](https://x.com/NatComputSci).",
            "Firefox tweet pasteboard with emoji img drift must still keep paragraphs and links, got: \(emojiExtracted?.debugDescription ?? "nil")"
        )

        // End-to-end X quote tweet pipeline: pasteboard -> reconciled Markdown -> LLM prompt -> copy export.
        let quoteTweetHTML = """
        <div class="r-1ttztb7"><span></span><div class="r-xoduu5"><a href="/matt_is_nice">@matt_is_nice</a></div><span> bet </span><div class="r-xoduu5"><a href="/littmath">@littmath</a></div><span> $200.
        > Metaculus predicted 2035.
        > Proved two days later.</span></div>
        """
        let quoteTweetPlain = "@matt_is_nice bet @littmath $200.\n> Metaculus predicted 2035.\n> Proved two days later."
        pasteboard.clearContents()
        pasteboard.setData(Data(quoteTweetHTML.utf8), forType: .html)
        pasteboard.setString(quoteTweetPlain, forType: .string)
        let extractedQuoteTweet = ClipboardSelectionFallbackService.readRichMarkdown(from: pasteboard, baseURL: tweetURL)
        expect(
            extractedQuoteTweet == "[@matt_is_nice](https://x.com/matt_is_nice) bet [@littmath](https://x.com/littmath) $200.\n> Metaculus predicted 2035.\n> Proved two days later.",
            "X quote tweet pasteboard must keep `\n> ` lines and inline mention links, got: \(extractedQuoteTweet?.debugDescription ?? "nil")"
        )
        if let extractedQuoteTweet {
            let quotePrompt = UnifiedTranslationRequest(
                model: "test-model",
                sourceText: extractedQuoteTweet,
                sourceLanguage: "auto",
                targetLanguage: "简体中文",
                promptTemplate: SettingsStore.defaultTranslatePromptTemplate,
                stream: false,
                includeStructureHint: true,
                enableReasoning: true
            ).renderedMessages()
            expect(
                quotePrompt.instructions?.contains("引用标记（`> `）") == true
                    && quotePrompt.userContent.contains("\n> Metaculus predicted 2035.\n> Proved two days later."),
                "reasoning prompt for quote tweet must preserve `\n> ` lines and instruct model to keep `> ` markers"
            )

            let translatedQuote = "[@matt_is_nice](https://x.com/matt_is_nice) 打赌 200 美元。\n> Metaculus 预测要到 2035 年。\n> 两天后被证明了。"
            MarkdownRenderer.writeToPasteboard(translatedQuote, fontSize: bodySize, pasteboard: pasteboard)
            let copiedQuotePlain = pasteboard.string(forType: .string) ?? ""
            let copiedQuoteHTML = pasteboard.data(forType: .html).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            expect(
                copiedQuotePlain.contains("> Metaculus")
                    && copiedQuoteHTML.contains("<blockquote")
                    && copiedQuoteHTML.contains("<a href=\"https://x.com/matt_is_nice\">@matt_is_nice</a>"),
                "copied quote translation must keep `> ` in plain text and `<blockquote>` + links in HTML"
            )
        }

        // Rendered floating-panel NSAttributedString for a 3-paragraph translated tweet must keep
        // 3 distinct paragraphs and clickable inline mention links without spurious line breaks.
        let translatedTweet = """
        2027 年将是科学领域中启发式学习之年。受 [@Trinkle23897](https://x.com/Trinkle23897) 和 [@MilesCranmer](https://x.com/MilesCranmer) 启发。

        我使用了发表于 [@NatComputSci](https://x.com/NatComputSci) 的数据集。

        这对科学意义重大。
        """
        let renderedTweet = MarkdownRenderer.renderNSAttributedString(translatedTweet, fontSize: bodySize)
        let renderedParagraphs = renderedTweet.string.components(separatedBy: "\n").filter { !$0.isEmpty }
        expect(
            renderedParagraphs.count == 3,
            "rendered tweet must preserve 3 distinct paragraphs without spurious mention breaks, got \(renderedParagraphs.count): \(renderedTweet.string.debugDescription)"
        )
        var renderedLinks: [String] = []
        renderedTweet.enumerateAttribute(.link, in: NSRange(location: 0, length: renderedTweet.length)) { value, _, _ in
            if let url = value as? URL {
                renderedLinks.append(url.absoluteString)
            }
        }
        expect(
            renderedLinks == [
                "https://x.com/Trinkle23897",
                "https://x.com/MilesCranmer",
                "https://x.com/NatComputSci",
            ],
            "rendered tweet must preserve all 3 clickable mention links, got: \(renderedLinks)"
        )
    }

    // MARK: - Non-activating hover & tooltip invariants

    @MainActor
    private static func testNonActivatingHoverAndTooltipInvariants() async {
        // 1. ActiveAlwaysHoverTracker.HoverTrackingNSView must track hover while inactive and pass clicks through.
        let trackingView = ActiveAlwaysHoverTracker.HoverTrackingNSView(frame: NSRect(x: 0, y: 0, width: 26, height: 24))
        trackingView.updateTrackingAreas()
        expect(trackingView.hitTest(NSPoint(x: 13, y: 12)) == nil, "hover tracker must pass clicks through")
        expect(trackingView.trackingAreas.count == 1, "hover tracker installs a single tracking area")
        if let options = trackingView.trackingAreas.first?.options {
            expect(options.contains(.activeAlways), "hover tracker must use .activeAlways for non-activating panels")
            expect(options.contains(.mouseEnteredAndExited), "hover tracker must observe mouse enter/exit")
            expect(options.contains(.inVisibleRect), "hover tracker must track the visible rect")
        }

        // 2. PanelTooltipController cancels pending show on quick exit and isolates updates by token.
        let controller = PanelTooltipController(showDelayNanoseconds: 60_000_000)
        let firstToken = UUID()
        let otherToken = UUID()
        let anchor = NSRect(x: 500, y: 500, width: 26, height: 24)

        controller.hoverEntered(token: firstToken, text: "复制", anchorRect: anchor, appearance: nil)
        expect(controller.hasActiveHover && controller.activeTooltipText == "复制", "hoverEntered activates the token")

        controller.update(token: otherToken, text: "已复制", anchorRect: anchor, appearance: nil)
        expect(controller.activeTooltipText == "复制", "update ignores foreign tokens")

        controller.update(token: firstToken, text: "已复制", anchorRect: anchor, appearance: nil)
        expect(controller.activeTooltipText == "已复制", "update mutates the active token's tooltip live")

        controller.hoverExited(token: firstToken)
        expect(!controller.hasActiveHover && !controller.isTooltipVisible, "hoverExited clears active state immediately")
        try? await Task.sleep(nanoseconds: 80_000_000)
        expect(!controller.isTooltipVisible, "cancelled cold-enter task must not show a stale tooltip after exit")

        controller.hoverEntered(token: firstToken, text: "固定", anchorRect: anchor, appearance: nil)
        controller.dismissAll()
        expect(!controller.hasActiveHover && !controller.isTooltipVisible, "dismissAll resets active state and hides tooltip")

        // 3. Tooltip sizing stays compact for short labels and wraps cleanly within maxTooltipWidth for long copy.
        let shortSize = PanelTooltipController.measuredSize(for: "复制")
        let longText = String(repeating: "Remember this rendering for future translations ", count: 3)
        let longSize = PanelTooltipController.measuredSize(for: longText)
        expect(shortSize.width > 0 && shortSize.width < 120, "short tooltip stays compact instead of stretching to max width")
        expect(
            longSize.width <= PanelTooltipController.maxTooltipWidth + 1 && longSize.height > shortSize.height,
            "overlong tooltip wraps within maxTooltipWidth without horizontal overflow"
        )
    }

    // MARK: - Streaming panel dynamic height fit

    @MainActor
    private static func testStreamingPanelDynamicHeightFit() async {
        _ = NSApplication.shared

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("whytext-panel-fit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = SettingsStore(apiKeychainStore: APIKeychainStore(service: "WhyText.PanelFitTest"))
        let controller = FloatingPanelController()
        let model = AppModel(
            settingsStore: store,
            historyStore: HistoryStore(fileURL: nil),
            readingMemory: ReadingMemoryStore(directory: tmp),
            panelController: controller
        )
        // Anchor in the lower half of the screen (~260pt below) to verify streaming
        // does not get trapped against the bottom screen edge.
        let screenHeight = NSScreen.screens.first?.frame.height ?? 900
        let anchor = CGRect(x: 120, y: max(120, screenHeight - 280), width: 220, height: 24)

        func settle(_ duration: TimeInterval = 0.25) async {
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
        }

        // Simulate exact presentPanel -> run() -> token-by-token streaming -> finish sequence.
        model.panelState = PanelState()
        model.panelState.selectedText = "Streaming layout verification."
        model.panelState.lastInputText = model.panelState.selectedText
        model.panelState.targetLanguage = .simplifiedChinese
        model.panelState.content = .loading(PanelLoadingState())

        controller.show(
            at: NSPoint(x: 120, y: 280),
            selectionRect: anchor,
            titlebar: { FloatingPanelTitlebarView().environmentObject(model) },
            content: { FloatingPanelView().environmentObject(model) }
        )
        // Immediately transition to loading, matching AppModel.presentPanel + run().
        model.panelState.content = .loading(PanelLoadingState(startedAt: Date()))
        await settle(0.25)

        // 1. Token-by-token streaming up to 5 paragraphs (~450pt tall).
        let fullText = (1...5).map { idx in
            "第 \(idx) 段流式翻译内容：随着模型持续输出更多句子与段落，结果浮窗应当平滑延长以完整展示所有文字。"
        }.joined(separator: "\n\n")
        var streamed = ""
        var step = 0
        var shortHeight: CGFloat = 0
        for ch in fullText {
            streamed.append(ch)
            step += 1
            if step == 1 || step % 20 == 0 || step == fullText.count {
                model.panelState.content = .result(PanelResultState(
                    text: streamed,
                    streaming: .translating(chunkProgress: nil)
                ))
                controller.scheduleRefit(force: step == 1)
                await settle(0.04)
                if step == 1 {
                    await settle(0.15)
                    shortHeight = controller.currentFrame?.height ?? 0
                }
            }
        }
        await settle(0.25)
        let mediumStreamingHeight = controller.currentFrame?.height ?? 0
        let maxHeight = controller.currentMaxHeight ?? 0
        expect(shortHeight > 80 && shortHeight < 300,
               "short streaming result should stay compact (got \(shortHeight))")
        expect(mediumStreamingHeight > shortHeight + 120 && mediumStreamingHeight > 400,
               "panel must keep growing past cramped below-selection room (short=\(shortHeight), medium=\(mediumStreamingHeight))")

        // 2. Finish streaming: indicator row disappears, panel shrinks cleanly to exact fit with zero scroll.
        model.panelState.content = .result(PanelResultState(
            text: fullText,
            streaming: .idle
        ))
        controller.scheduleRefit(force: true)
        await settle(0.25)
        let mediumFinalHeight = controller.currentFrame?.height ?? 0
        let mediumFittingHeight = controller.currentFittingSize?.height ?? 0
        expect(mediumFinalHeight < mediumStreamingHeight,
               "panel should reclaim streaming indicator height on finish (streaming=\(mediumStreamingHeight), final=\(mediumFinalHeight))")
        expect(abs(mediumFinalHeight - mediumFittingHeight) <= 2,
               "final height should match exact fitted content height (final=\(mediumFinalHeight), fitting=\(mediumFittingHeight))")
        expect(mediumFinalHeight <= maxHeight + 1,
               "final height must stay within maxHeight (final=\(mediumFinalHeight), max=\(maxHeight))")
        if let scroll = controller.scrollViewportMetrics() {
            expect(scroll.documentHeight <= scroll.clipHeight + 2,
                   "finished non-overflowing result should display completely without scrolling (doc=\(scroll.documentHeight), clip=\(scroll.clipHeight))")
        }

        // 3. Very long content: panel clamps cleanly at placement.maxHeight and enables internal scrolling.
        let hugeText = (1...30).map { idx in
            "第 \(idx) 段超长译文：当内容明显超出当前屏幕在生长方向上的可用高度时，结果浮窗应当停在最大高度上限并启用内部滚动，不裁切底部追问栏。"
        }.joined(separator: "\n\n")
        model.panelState.content = .result(PanelResultState(
            text: hugeText,
            streaming: .idle
        ))
        await settle(0.25)
        let clampedHeight = controller.currentFrame?.height ?? 0
        expect(abs(clampedHeight - maxHeight) <= 2,
               "overlong content must clamp cleanly to placement.maxHeight (clamped=\(clampedHeight), max=\(maxHeight))")
        if let scroll = controller.scrollViewportMetrics() {
            expect(scroll.documentHeight > scroll.clipHeight + 20,
                   "overlong content must remain scrollable inside clamped panel (doc=\(scroll.documentHeight), clip=\(scroll.clipHeight))")
        }

        controller.close()
        await settle(0.2)
    }

    // MARK: - UpdateChecker re-check & failure preservation

    @MainActor
    private static func testUpdateCheckerPreservesAvailableUpdateAcrossRecheckFailure() async throws {
        final class MockState: @unchecked Sendable {
            private let lock = NSLock()
            private var _shouldFail = false
            private var _releaseVersion = "v2.0.0"

            func set(shouldFail: Bool, releaseVersion: String? = nil) {
                lock.lock()
                _shouldFail = shouldFail
                if let releaseVersion { _releaseVersion = releaseVersion }
                lock.unlock()
            }

            func snapshot() -> (shouldFail: Bool, releaseVersion: String) {
                lock.lock()
                defer { lock.unlock() }
                return (_shouldFail, _releaseVersion)
            }
        }

        let mock = MockState()
        let session = makeMockSession { _ in
            let (shouldFail, releaseVersion) = mock.snapshot()
            if shouldFail {
                throw URLError(.notConnectedToInternet)
            }
            let body = """
            {
              "tag_name": "\(releaseVersion)",
              "html_url": "https://github.com/lima1217/whytext/releases/tag/\(releaseVersion)",
              "assets": [
                {
                  "name": "WhyText-\(releaseVersion.dropFirst())-mac.zip",
                  "browser_download_url": "https://github.com/lima1217/whytext/releases/download/\(releaseVersion)/WhyText.zip"
                }
              ]
            }
            """
            return (200, Data(body.utf8))
        }

        let checker = UpdateChecker(
            session: session,
            currentVersion: SemanticVersion("1.0.0")
        )
        defer { session.invalidateAndCancel() }
        await checker.check()
        expect(checker.availableUpdate?.version == SemanticVersion("2.0.0"),
               "initial check should discover 2.0.0")

        // A failing re-check must preserve the previously discovered update.
        mock.set(shouldFail: true)
        await checker.check()
        expect(checker.availableUpdate?.version == SemanticVersion("2.0.0"),
               "failed re-check must preserve previously discovered update")
        if case .failed(_, let previous) = checker.state {
            expect(previous?.info.version == SemanticVersion("2.0.0"),
                   "failed state must carry previous discovered update")
        } else {
            fail("expected .failed state after offline re-check, got \(checker.state)")
        }

        // Direct checking state check: exposing previous update keeps it visible while re-checking.
        let checkTask = Task { await checker.check() }
        await Task.yield()
        if checker.isChecking {
            expect(checker.availableUpdate?.version == SemanticVersion("2.0.0"),
                   "availableUpdate must stay visible while re-checking")
        }
        await checkTask.value

        // Once caught up, the update clears cleanly to .upToDate.
        mock.set(shouldFail: false, releaseVersion: "v1.0.0")
        await checker.check()
        expect(checker.availableUpdate == nil, "upToDate check should clear availableUpdate")
        if case .upToDate = checker.state {
            // expected
        } else {
            fail("expected .upToDate state, got \(checker.state)")
        }
    }

    // MARK: - UpdateDownloadDelegate lifecycle

    private static func testUpdateDownloadDelegateLifecycle() async throws {
        // 1. Cancelling before start causes start() to return false and throw CancellationError.
        let cancelFirst = UpdateDownloadDelegate(
            destination: FileManager.default.temporaryDirectory.appendingPathComponent("unused-\(UUID().uuidString)"),
            onProgress: { _ in }
        )
        cancelFirst.cancel()
        var started = true
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                started = cancelFirst.start(continuation: continuation)
            }
            fail("cancelled delegate must throw CancellationError")
        } catch is CancellationError {
            expect(!started, "start() must return false when already cancelled")
        }

        // 2. Failure recorded before didCompleteWithError(nil) surfaces on completion,
        //    and a duplicate didCompleteWithError is an idempotent no-op.
        let moveFail = UpdateDownloadDelegate(
            destination: FileManager.default.temporaryDirectory.appendingPathComponent("unused-\(UUID().uuidString)"),
            onProgress: { _ in }
        )
        let dummySession = URLSession(configuration: .ephemeral)
        let dummyTask = dummySession.downloadTask(with: URL(string: "https://example.test/file.zip")!)
        defer { dummySession.invalidateAndCancel() }

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let ok = moveFail.start(continuation: continuation)
                precondition(ok)
                moveFail.recordFailure(UpdateInstaller.InstallError.downloadFailed(503))
                moveFail.urlSession(dummySession, task: dummyTask, didCompleteWithError: nil)
                moveFail.urlSession(dummySession, task: dummyTask, didCompleteWithError: nil)
            }
            fail("recorded failure must be thrown on completion")
        } catch UpdateInstaller.InstallError.downloadFailed(503) {
            // expected
        } catch {
            fail("unexpected error: \(error)")
        }

        // 3. Explicit cancel() wins over an earlier recordFailure(_:).
        let cancelWins = UpdateDownloadDelegate(
            destination: FileManager.default.temporaryDirectory.appendingPathComponent("unused-\(UUID().uuidString)"),
            onProgress: { _ in }
        )
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let ok = cancelWins.start(continuation: continuation)
                precondition(ok)
                cancelWins.recordFailure(UpdateInstaller.InstallError.downloadFailed(500))
                cancelWins.cancel()
                cancelWins.urlSession(dummySession, task: dummyTask, didCompleteWithError: nil)
            }
            fail("cancel() must throw CancellationError even after recordFailure")
        } catch is CancellationError {
            // expected
        }
    }

    // MARK: - SelectionBubbleController mid-dismiss re-present

    @MainActor
    private static func testSelectionBubbleRePresentMidDismiss() async {
        let bubble = SelectionBubbleController()
        bubble.show(at: NSPoint(x: 200, y: 200))
        expect(bubble.isVisible, "bubble should be visible after show()")

        bubble.hide()
        expect(!bubble.isVisible, "bubble reports hidden immediately while dismissing")

        // Re-present before the fade-out animation finishes.
        bubble.show(at: NSPoint(x: 240, y: 240))
        expect(bubble.isVisible, "re-presented bubble should be visible immediately")

        // Wait well past PanelChromeMotion.dismissDuration (140ms) to prove stale completion stays inert.
        try? await Task.sleep(nanoseconds: 350_000_000)
        expect(bubble.isVisible, "stale dismiss completion must not close the newly shown bubble")

        bubble.hide()
        let hidden = await waitUntil(timeout: 1.0) { !bubble.isVisible }
        expect(hidden, "bubble should be hidden after final dismiss finishes")
    }

    // MARK: - GestureTracker drag vs jitter

    private static func testGestureTrackerDistinguishesDragFromJitter() {
        let tracker = GestureTracker()

        // No mouseDown -> nil outcome.
        expect(tracker.consumeMouseUp(at: NSPoint(x: 10, y: 10), dragThreshold: 4) == nil,
               "mouseUp without mouseDown must return nil")

        // Small jitter with leftMouseDragged event must NOT count as drag selection.
        tracker.mouseDown(at: NSPoint(x: 100, y: 100))
        tracker.mouseDragged()
        let jitter = tracker.consumeMouseUp(at: NSPoint(x: 101, y: 102), dragThreshold: 4)
        expect(jitter?.sawDragEvent == true, "jitter records drag event")
        expect(jitter?.didDragSelect == false, "sub-threshold drag must not trigger selection")

        // Real pointer travel counts as drag selection.
        tracker.mouseDown(at: NSPoint(x: 100, y: 100))
        tracker.mouseDragged()
        let drag = tracker.consumeMouseUp(at: NSPoint(x: 112, y: 100), dragThreshold: 4)
        expect(drag?.didDragSelect == true, "drag past threshold triggers selection")

        // Second mouseUp after consume returns nil.
        expect(tracker.consumeMouseUp(at: NSPoint(x: 120, y: 100), dragThreshold: 4) == nil,
               "gesture must reset to idle after consumption")
    }

    // MARK: - FollowUpTurn retry & cancel transitions

    @MainActor
    private static func testFollowUpRetryAndCancelTransitions() async throws {
        final class FailureSwitch: @unchecked Sendable {
            private let lock = NSLock()
            private var _shouldFail = true

            func set(_ value: Bool) {
                lock.lock()
                _shouldFail = value
                lock.unlock()
            }

            func get() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                return _shouldFail
            }
        }

        let shouldFail = FailureSwitch()
        let mockSession = makeMockSession { _ in
            if shouldFail.get() {
                return (500, Data(#"{"error":{"message":"boom"}}"#.utf8))
            }
            return (200, Data(#"{"choices":[{"message":{"role":"assistant","content":"answer"}}]}"#.utf8))
        }

        let suiteName = "WhyText.SelfTest.FollowUp.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let keychain = APIKeychainStore(service: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(
            apiKeychainStore: keychain,
            userDefaults: defaults
        )
        guard let providerID = store.selectedProviderID else {
            fail("default provider should exist")
            return
        }
        store.saveAPIKey("sk-test", for: providerID)
        defer { _ = keychain.deleteAPIKey(for: providerID) }
        store.enableStreaming = false

        let model = AppModel(
            settingsStore: store,
            historyStore: HistoryStore(fileURL: nil),
            readingMemory: ReadingMemoryStore(directory: nil),
            llmClient: LLMClient(session: mockSession)
        )
        model.panelState.selectedText = "hello"
        model.panelState.lastInputText = "hello"
        model.panelState.targetLanguage = .simplifiedChinese
        model.panelState.content = .result(PanelResultState(
            text: "你好",
            streaming: .idle,
            conversation: [
                ConversationMessage(role: .user, content: "hello"),
                ConversationMessage(role: .assistant, content: "你好"),
            ]
        ))

        // 1. Failing follow-up transitions to .failed.
        expect(model.askFollowUp("why?"), "askFollowUp should start")
        let didFail = await waitUntil(timeout: 2.0) {
            if case .failed = model.panelState.followUps.first?.status { return true }
            return false
        }
        expect(didFail, "expected failed follow-up turn")
        expect(model.panelState.followUps.count == 1, "failed follow-up remains visible for retry")
        guard let failedTurn = model.panelState.followUps.first, case .failed = failedTurn.status else {
            return
        }

        // 2. Retry replaces the failed turn atomically (never coexisting with a duplicate).
        shouldFail.set(false)
        model.retryFollowUp(id: failedTurn.id)
        expect(model.panelState.followUps.count == 1,
               "retryFollowUp must replace failed turn instead of appending a duplicate")
        let didComplete = await waitUntil(timeout: 2.0) {
            if case .completed = model.panelState.followUps.first?.status { return true }
            return false
        }
        expect(didComplete, "expected completed follow-up turn after retry")
        if case .completed(let answer) = model.panelState.followUps.first?.status {
            expect(answer == "answer", "retried follow-up should complete with answer")
        }
        expect(model.panelState.conversation.count == 4, "completed follow-up appends user+assistant messages")

        // 3. Cancelled follow-up drops cleanly and leaves conversation untouched.
        //    Mock returns HTTP 200 if NOT cancelled, so completion only passes when cancel took effect.
        let slowSession = makeMockSession { _ in
            Thread.sleep(forTimeInterval: 0.15)
            return (200, Data(#"{"choices":[{"message":{"role":"assistant","content":"should-not-commit"}}]}"#.utf8))
        }
        defer { slowSession.invalidateAndCancel() }
        let cancelModel = AppModel(
            settingsStore: store,
            historyStore: HistoryStore(fileURL: nil),
            readingMemory: ReadingMemoryStore(directory: nil),
            llmClient: LLMClient(session: slowSession)
        )
        cancelModel.panelState.selectedText = "hello"
        cancelModel.panelState.lastInputText = "hello"
        cancelModel.panelState.targetLanguage = .simplifiedChinese
        cancelModel.panelState.content = .result(PanelResultState(
            text: "你好",
            streaming: .idle,
            conversation: [
                ConversationMessage(role: .user, content: "hello"),
                ConversationMessage(role: .assistant, content: "你好"),
            ]
        ))
        expect(cancelModel.askFollowUp("cancel me"), "slow follow-up should start")
        expect(!cancelModel.askFollowUp("second"), "askFollowUp must reject concurrent requests while busy")
        cancelModel.cancelCurrentRequest()
        let didCancel = await waitUntil(timeout: 2.0) {
            !cancelModel.panelState.isLoading && cancelModel.panelState.followUps.isEmpty
        }
        expect(didCancel, "cancelled follow-up turn must be removed")
        expect(cancelModel.panelState.conversation.count == 2, "cancelled follow-up must not mutate conversation")
    }

    @MainActor
    private static func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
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
