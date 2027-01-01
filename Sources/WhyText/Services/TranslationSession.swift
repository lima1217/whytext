import Foundation
import WhyTextCore

/// Distinguishes a completed request (even with empty output) from an explicit cancellation.
enum TranslationOutcome<Value: Sendable>: Sendable {
    case completed(Value)
    case cancelled
}

@MainActor
final class TranslationSession {
    private enum State {
        case idle
        case running(generation: Int, task: Task<Void, Never>)
        case cancelling(generation: Int, task: Task<Void, Never>)

        var activeTask: Task<Void, Never>? {
            switch self {
            case .idle:
                nil
            case .running(_, let task), .cancelling(_, let task):
                task
            }
        }

        var activeGeneration: Int? {
            switch self {
            case .idle:
                nil
            case .running(let generation, _), .cancelling(let generation, _):
                generation
            }
        }
    }

    private let promptRunner: PromptRunner
    private var state: State = .idle
    private var latestGeneration = 0

    init(promptRunner: PromptRunner) {
        self.promptRunner = promptRunner
    }

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    func cancel(discardCallbacks: Bool = false) {
        if discardCallbacks {
            latestGeneration += 1
            let task = state.activeTask
            state = .idle
            task?.cancel()
            return
        }
        // Keep the current generation so the cancelled task can still deliver
        // .completed(.cancelled) and clear UI loading state. A newer run() or
        // cancel(discardCallbacks: true) bumps generation and ignores that stale completion.
        guard case .running(let generation, let task) = state else { return }
        state = .cancelling(generation: generation, task: task)
        task.cancel()
    }

    /// Runs a translation prompt over the selection. On success, `onFinished`
    /// receives `.completed(transcript)` that follow-up questions replay, or
    /// `.cancelled` when stopped.
    func run(
        template: String,
        selectedText: String,
        targetLanguage: TranslationLanguage,
        provider: LLMProvider,
        apiKey: String,
        maxInputCharacters: Int,
        splitLongInput: Bool,
        enableStreaming: Bool,
        enableReasoning: Bool = false,
        glossary: [GlossaryEntry],
        onNotice: @escaping @MainActor @Sendable (String?) -> Void,
        onActivity: @escaping @MainActor @Sendable (LLMActivity) -> Void,
        onProgress: @escaping @MainActor @Sendable (ChunkProgressSnapshot) -> Void = { _ in },
        onPartialResult: @escaping @MainActor @Sendable (String) -> Void,
        onFinished: @escaping @MainActor @Sendable (Result<TranslationOutcome<[ConversationMessage]>, Error>) -> Void
    ) {
        launch(onFinished: onFinished) { [promptRunner] deliver in
            let chunking = TextChunker.chunk(
                text: selectedText,
                maxCharacters: maxInputCharacters,
                splitLongInput: splitLongInput
            )

            if chunking.wasTruncated {
                await deliver { onNotice(L10n.f("输入过长，已截断到 %@ 字符", maxInputCharacters.formatted())) }
            } else if selectedText.count > maxInputCharacters && chunking.chunks.count > 1 {
                await deliver { onNotice(L10n.f("输入过长，已分 %@ 段处理", chunking.chunks.count.formatted())) }
            }

            // Matched per chunk, so a long text doesn't send every term with every chunk.
            func glossaryHint(for text: String) -> String? {
                GlossaryMatcher.hint(for: GlossaryMatcher.matches(
                    in: text,
                    entries: glossary,
                    targetLanguage: targetLanguage.rawValue
                ))
            }

            let output = try await promptRunner.run(
                template: template,
                chunks: chunking.chunks,
                provider: provider,
                apiKey: apiKey,
                enableStreaming: enableStreaming,
                enableReasoning: enableReasoning,
                targetLanguage: targetLanguage.promptName,
                glossaryHints: chunking.chunks.map(glossaryHint),
                onActivity: { activity in await deliver { onActivity(activity) } },
                onProgress: { snapshot in await deliver { onProgress(snapshot) } },
                onUpdate: { partial in await deliver { onPartialResult(partial) } }
            )

            let wholeText = chunking.chunks.joined(separator: "\n\n")
            let prompt = promptRunner.transcriptPrompt(
                template: template,
                text: wholeText,
                targetLanguage: targetLanguage.promptName,
                glossaryHint: glossaryHint(for: wholeText)
            )
            return [
                ConversationMessage(role: .user, content: prompt),
                ConversationMessage(role: .assistant, content: output),
            ]
        }
    }

    /// Asks `question` on top of `history`. On success, `onFinished` receives
    /// `.completed(answer)` or `.cancelled`.
    func runFollowUp(
        question: String,
        history: [ConversationMessage],
        provider: LLMProvider,
        apiKey: String,
        enableStreaming: Bool,
        enableReasoning: Bool = false,
        onActivity: @escaping @MainActor @Sendable (LLMActivity) -> Void,
        onPartialResult: @escaping @MainActor @Sendable (String) -> Void,
        onFinished: @escaping @MainActor @Sendable (Result<TranslationOutcome<String>, Error>) -> Void
    ) {
        launch(onFinished: onFinished) { [promptRunner] deliver in
            try await promptRunner.run(
                template: "{{text}}",
                chunks: [question],
                provider: provider,
                apiKey: apiKey,
                enableStreaming: enableStreaming,
                enableReasoning: enableReasoning,
                history: history,
                onActivity: { activity in await deliver { onActivity(activity) } },
                onUpdate: { partial in await deliver { onPartialResult(partial) } }
            )
        }
    }

    typealias Deliver = @Sendable (@MainActor @Sendable () -> Void) async -> Void

    /// Starts `body` as the only running request. Callbacks from a superseded
    /// request are dropped, so a stale stream never writes into the new run's UI.
    private func launch<Value: Sendable>(
        onFinished: @escaping @MainActor @Sendable (Result<TranslationOutcome<Value>, Error>) -> Void,
        _ body: @escaping @Sendable (_ deliver: @escaping Deliver) async throws -> Value
    ) {
        latestGeneration += 1
        let generation = latestGeneration
        let previousTask = state.activeTask
        previousTask?.cancel()

        let task = Task {
            defer {
                Task { @MainActor in
                    if self.state.activeGeneration == generation {
                        self.state = .idle
                    }
                }
            }

            let deliver: Deliver = { [weak self] update in
                await self?.deliver(generation: generation, update)
            }

            do {
                let value = try await body(deliver)
                await deliver { onFinished(.success(.completed(value))) }
            } catch is CancellationError {
                await deliver { onFinished(.success(.cancelled)) }
            } catch {
                await deliver { onFinished(.failure(error)) }
            }
        }
        state = .running(generation: generation, task: task)
    }

    private func deliver(generation: Int, _ body: @MainActor @Sendable () -> Void) async {
        guard latestGeneration == generation else { return }
        body()
    }
}
