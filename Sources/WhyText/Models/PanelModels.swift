import Foundation
import WhyTextCore

struct PanelState: Equatable {
    var selectedText: String = ""
    var lastInputText: String?
    /// Language the current translation targets.
    var targetLanguage: TranslationLanguage?
    var noticeMessage: String?
    /// Number of glossary entries applied to this translation.
    var appliedGlossaryCount: Int = 0
    /// Provider and model used for the current request (shown as subtle scent).
    var activeProviderName: String?
    var activeModelName: String?
    /// Whether the current panel translation used reasoning/thinking mode.
    var usedReasoning: Bool = false
    /// One panel opening; reading memory counts repeat lookups per session.
    var lookupSessionID = UUID()
    var lookupInput: LookupInput = .selection
    /// Where the text was read, captured when the panel opened.
    var lookupSource: LookupSource?
    /// Explicit content mode; impossible combinations (loading + error, history + loading) are unrepresentable.
    var content: PanelContent = .input(hint: nil, needsAccessibility: false)

    // MARK: - Derived state

    var isLoading: Bool {
        switch content {
        case .loading:
            true
        case .result(let result):
            result.isBusy
        case .input, .error:
            false
        }
    }

    var isResultPhase: Bool {
        switch content {
        case .loading, .result:
            true
        case .input, .error:
            false
        }
    }

    var isFromHistory: Bool {
        if case .result(let result) = content {
            return result.origin == .history
        }
        return false
    }

    var resultText: String {
        if case .result(let result) = content {
            return result.text
        }
        return ""
    }

    var hasVisibleResult: Bool {
        !resultText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var error: PanelError? {
        if case .error(let error) = content {
            return error
        }
        return nil
    }

    var errorMessage: String? {
        error?.message
    }

    var errorNeedsSettings: Bool {
        if case .openSettings = error?.action {
            return true
        }
        return false
    }

    var errorSystemSettingsURL: URL? {
        if case .openSystemSettings(let url) = error?.action {
            return url
        }
        return nil
    }

    var activity: LLMActivity? {
        switch content {
        case .loading(let loading):
            return loading.activity
        case .result(let result):
            if case .answeringFollowUp(_, _, let activity) = result.streaming {
                return activity
            }
            return nil
        case .input, .error:
            return nil
        }
    }

    var requestStartedAt: Date? {
        switch content {
        case .loading(let loading):
            return loading.startedAt
        case .result(let result):
            if case .answeringFollowUp(_, let startedAt, _) = result.streaming {
                return startedAt
            }
            return nil
        case .input, .error:
            return nil
        }
    }

    var chunkProgress: ChunkProgressSnapshot? {
        switch content {
        case .loading(let loading):
            return loading.chunkProgress
        case .result(let result):
            if case .translating(let progress) = result.streaming {
                return progress
            }
            return nil
        case .input, .error:
            return nil
        }
    }

    var conversation: [ConversationMessage] {
        if case .result(let result) = content {
            return result.conversation
        }
        return []
    }

    var followUps: [FollowUpTurn] {
        if case .result(let result) = content {
            return result.followUps
        }
        return []
    }

    var canAskFollowUp: Bool {
        guard case .result(let result) = content else { return false }
        return !result.isBusy && !result.conversation.isEmpty
    }

    /// Whether result-level titlebar actions (thinking re-translate, copy) should appear.
    var showsResultTitlebarActions: Bool {
        isResultPhase && lastInputText != nil
    }

    var canCopyResult: Bool {
        guard case .result(let result) = content else { return false }
        return !result.isBusy && !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var canRetranslateWithReasoning: Bool {
        lastInputText != nil && isResultPhase && !isLoading
    }

    // MARK: - Mutating helpers

    mutating func updateResult(_ body: (inout PanelResultState) -> Void) {
        guard case .result(var result) = content else { return }
        body(&result)
        content = .result(result)
    }

    mutating func updateLoading(_ body: (inout PanelLoadingState) -> Void) {
        guard case .loading(var loading) = content else { return }
        body(&loading)
        content = .loading(loading)
    }
}

enum PanelContent: Equatable {
    /// Nothing was selected: the user types or pastes text instead.
    case input(hint: String?, needsAccessibility: Bool)
    /// Waiting for the first visible token of a translation.
    case loading(PanelLoadingState)
    /// Translation text is visible (either streaming, answering a follow-up, or settled).
    case result(PanelResultState)
    /// Terminal error card with its explicit recovery action.
    case error(PanelError)
}

struct PanelLoadingState: Equatable {
    var startedAt: Date?
    var activity: LLMActivity?
    var chunkProgress: ChunkProgressSnapshot?
}

enum PanelResultOrigin: Equatable {
    case live
    case history
}

enum PanelStreamingState: Equatable {
    case idle
    case translating(chunkProgress: ChunkProgressSnapshot?)
    case answeringFollowUp(turnID: FollowUpTurn.ID, startedAt: Date, activity: LLMActivity?)
}

struct PanelResultState: Equatable {
    var text: String
    var origin: PanelResultOrigin = .live
    var streaming: PanelStreamingState = .idle
    /// Prompt and answers replayed as context for the next follow-up question.
    /// Empty until the first answer completes.
    var conversation: [ConversationMessage] = []
    var followUps: [FollowUpTurn] = []

    var isBusy: Bool {
        switch streaming {
        case .idle:
            false
        case .translating, .answeringFollowUp:
            true
        }
    }
}

enum PanelErrorAction: Equatable {
    case none
    /// Fixed in WhyText's Settings window (provider, API key, base URL, permissions).
    case openSettings
    /// Fixed in a System Settings pane (e.g. Screen Recording).
    case openSystemSettings(URL)
}

struct PanelError: Equatable {
    var message: String
    var action: PanelErrorAction = .none
}

struct FollowUpTurn: Equatable, Identifiable {
    enum Status: Equatable {
        case waiting(activity: LLMActivity?)
        case streaming(answer: String)
        case completed(answer: String)
        case failed(message: String)
    }

    let id = UUID()
    var question: String
    var status: Status

    var answer: String {
        switch status {
        case .streaming(let answer), .completed(let answer):
            answer
        case .waiting, .failed:
            ""
        }
    }

    var errorMessage: String? {
        if case .failed(let message) = status {
            return message
        }
        return nil
    }
}
