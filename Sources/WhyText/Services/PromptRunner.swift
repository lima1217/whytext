import Foundation
import WhyTextCore

struct ChunkProgressSnapshot: Equatable, Sendable {
    var completed: Int
    var total: Int
}

final class PromptRunner: Sendable {
    private let llmClient: LLMClient

    init(llmClient: LLMClient) {
        self.llmClient = llmClient
    }

    func run(
        template: String,
        chunks: [String],
        provider: LLMProvider,
        apiKey: String,
        enableStreaming: Bool,
        enableReasoning: Bool = false,
        mode: TranslationMode = .translate,
        targetLanguage: String = "auto",
        history: [ConversationMessage] = [],
        /// One per chunk; nil (or missing) where a chunk uses no glossary term.
        glossaryHints: [String?] = [],
        contextHint: String? = nil,
        onActivity: @escaping @Sendable (LLMActivity) async -> Void = { _ in },
        onProgress: @escaping @Sendable (ChunkProgressSnapshot) async -> Void = { _ in },
        onUpdate: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let progress = ChunkProgress(
            count: chunks.count,
            onActivity: onActivity,
            onProgress: onProgress,
            onUpdate: onUpdate
        )
        await progress.start()

        // Chunks run concurrently (bounded, to stay clear of rate limits) and are shown
        // in order. A failed chunk cancels the rest: a translation with a hole is worse
        // than a retry.
        try await withThrowingTaskGroup(of: Void.self) { group in
            var nextIndex = 0

            func startNext() {
                guard nextIndex < chunks.count else { return }
                let index = nextIndex
                let request = buildRequest(
                    template: template,
                    text: chunks[index],
                    model: provider.model,
                    stream: enableStreaming,
                    enableReasoning: enableReasoning,
                    mode: mode,
                    targetLanguage: targetLanguage,
                    history: history,
                    glossaryHint: index < glossaryHints.count ? glossaryHints[index] : nil,
                    contextHint: contextHint
                )
                nextIndex += 1
                group.addTask {
                    let text = try await self.runChunk(
                        request: request,
                        provider: provider,
                        apiKey: apiKey,
                        onActivity: { activity in await progress.activity(activity) },
                        onPartial: { partial in await progress.partial(partial, at: index) }
                    )
                    await progress.finish(text, at: index)
                }
            }

            for _ in 0..<min(Self.maxConcurrentChunks, chunks.count) {
                startNext()
            }
            while try await group.next() != nil {
                startNext()
            }
        }

        let output = await progress.flush()

        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            throw LLMError.emptyOutput
        }
        return trimmed
    }

    private static let maxConcurrentChunks = 3

    /// One request, streamed when enabled, with a single non-streaming fallback for
    /// providers whose streaming endpoint misbehaves. Returns the chunk's full text.
    private func runChunk(
        request: UnifiedTranslationRequest,
        provider: LLMProvider,
        apiKey: String,
        onActivity: @escaping (LLMActivity) async -> Void,
        onPartial: @escaping (String) async -> Void
    ) async throws -> String {
        try Task.checkCancellation()

        guard request.stream else {
            let response = try await llmClient.complete(request: request, provider: provider, apiKey: apiKey)
            return response.translatedText
        }

        var current = ""
        do {
            for try await event in llmClient.stream(request: request, provider: provider, apiKey: apiKey) {
                try Task.checkCancellation()
                switch event {
                case .text(let delta):
                    current.append(delta)
                    await onPartial(current)
                case .activity(let activity):
                    await onActivity(activity)
                }
            }
            // A cancelled consumer ends the stream early instead of throwing.
            try Task.checkCancellation()
            return current
        } catch let error as LLMError where error.shouldAttemptNonStreamingFallback {
            var fallbackRequest = request
            fallbackRequest.stream = false
            let response = try await llmClient.complete(request: fallbackRequest, provider: provider, apiKey: apiKey)
            return response.translatedText
        }
    }

    /// The user turn a follow-up conversation replays: the whole input with a brief
    /// task recap (without rigid system rules like "output translation only" that
    /// would interfere with answering follow-up questions).
    func transcriptPrompt(
        template: String,
        text: String,
        mode: TranslationMode,
        targetLanguage: String,
        glossaryHint: String?,
        contextHint: String? = nil
    ) -> String {
        let rendered = buildRequest(
            template: template,
            text: text,
            model: "",
            stream: false,
            mode: mode,
            targetLanguage: targetLanguage,
            history: [],
            glossaryHint: glossaryHint,
            contextHint: contextHint
        )
        .renderedMessages(supportsWebSearch: false)

        let header: String
        switch mode {
        case .translate:
            header = "将以下原文译为\(targetLanguage)："
        case .explain:
            header = "用\(targetLanguage)对以下文本作语境释义："
        }

        let parts = [header, glossaryHint, rendered.userContent].compactMap { $0 }
        return parts.joined(separator: "\n\n")
    }

    private func buildRequest(
        template: String,
        text: String,
        model: String,
        stream: Bool,
        enableReasoning: Bool = false,
        mode: TranslationMode,
        targetLanguage: String,
        history: [ConversationMessage],
        glossaryHint: String? = nil,
        contextHint: String? = nil
    ) -> UnifiedTranslationRequest {
        UnifiedTranslationRequest(
            model: model,
            sourceText: text,
            sourceLanguage: "auto",
            targetLanguage: targetLanguage,
            mode: mode,
            promptTemplate: template,
            stream: stream,
            // The paragraph hint is for translating source text, not answering questions.
            includeStructureHint: mode == .translate && history.isEmpty,
            enableWebSearch: mode == .explain,
            enableReasoning: enableReasoning,
            history: history,
            glossaryHint: glossaryHint,
            contextHint: contextHint
        )
    }
}

/// Collects chunk output from concurrent tasks and forwards throttled, in-order
/// updates to the UI.
private actor ChunkProgress {
    private var assembly: ChunkAssembly
    private var lastActivity: LLMActivity?
    private var lastUpdate = Date.distantPast
    private var lastSent: String?
    private var hasVisibleText = false
    /// Serializes async UI deliveries so actor reentrancy never reorders callbacks.
    private var deliveryTask: Task<Void, Never>?
    private let onActivity: @Sendable (LLMActivity) async -> Void
    private let onProgress: @Sendable (ChunkProgressSnapshot) async -> Void
    private let onUpdate: @Sendable (String) async -> Void

    init(
        count: Int,
        onActivity: @escaping @Sendable (LLMActivity) async -> Void,
        onProgress: @escaping @Sendable (ChunkProgressSnapshot) async -> Void,
        onUpdate: @escaping @Sendable (String) async -> Void
    ) {
        self.assembly = ChunkAssembly(count: count)
        self.onActivity = onActivity
        self.onProgress = onProgress
        self.onUpdate = onUpdate
    }

    func start() {
        guard assembly.totalCount > 1 else { return }
        let snapshot = ChunkProgressSnapshot(completed: 0, total: assembly.totalCount)
        enqueue { [onProgress] in await onProgress(snapshot) }
    }

    func activity(_ activity: LLMActivity) {
        guard !hasVisibleText, activity != lastActivity else { return }
        lastActivity = activity
        enqueue { [onActivity] in await onActivity(activity) }
    }

    func partial(_ text: String, at index: Int) {
        lastActivity = nil
        assembly.setPartial(text, at: index)
        enqueueSend(force: false)
    }

    func finish(_ text: String, at index: Int) {
        assembly.finish(text, at: index)
        if assembly.totalCount > 1 {
            let snapshot = ChunkProgressSnapshot(
                completed: assembly.completedCount,
                total: assembly.totalCount
            )
            enqueue { [onProgress] in await onProgress(snapshot) }
        }
        enqueueSend(force: true)
    }

    /// Sends the final text if throttling held it back; waits for all queued
    /// deliveries to finish and returns the full output.
    func flush() async -> String {
        enqueueSend(force: true)
        await deliveryTask?.value
        return assembly.fullText
    }

    private func enqueueSend(force: Bool) {
        let text = assembly.visibleText
        guard text != lastSent else { return }
        let now = Date()
        // First visible characters land immediately (0ms) for lowest perceived TTFT.
        // Afterwards adapt cadence to text length: snappy ~20fps early on, easing off
        // for very long Markdown outputs so full re-layout stays smooth.
        let isFirstVisible = !hasVisibleText && !text.isEmpty
        let throttleInterval: TimeInterval
        if text.count < 800 {
            throttleInterval = 0.05
        } else if text.count < 2000 {
            throttleInterval = 0.08
        } else {
            throttleInterval = 0.12
        }
        guard force || isFirstVisible || now.timeIntervalSince(lastUpdate) >= throttleInterval else { return }
        lastUpdate = now
        lastSent = text
        if !text.isEmpty {
            hasVisibleText = true
        }
        enqueue { [onUpdate] in await onUpdate(text) }
    }

    private func enqueue(_ work: @escaping @Sendable () async -> Void) {
        let previous = deliveryTask
        deliveryTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await work()
        }
    }
}
