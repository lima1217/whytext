import Foundation
import WhyTextCore

/// Everything besides the source text that shapes a result. Two requests with the
/// same key and source would get an equivalent answer, so the stored one is reused.
struct HistoryCacheKey: Codable, Equatable {
    var targetLanguage: TranslationLanguage
    var providerID: UUID
    var baseURL: String
    var model: String
    var apiMode: LLMAPIMode
    var template: String
    var maxInputCharacters: Int
    var splitLongInput: Bool
    /// The glossary constraints sent with the request, so editing the glossary
    /// asks again. Optional: entries saved before the glossary decode as nil.
    var glossaryHint: String?
    /// Translation temperature used for the request, so adjusting temperature
    /// asks again instead of returning a cached result from an earlier setting.
    var temperature: Double?
    /// Whether translation reasoning was enabled (`nil` when off for backward compatibility).
    var reasoningEnabled: Bool?

    private enum CodingKeys: String, CodingKey {
        case targetLanguage
        case providerID
        case baseURL
        case model
        case apiMode
        case template
        case maxInputCharacters
        case splitLongInput
        case glossaryHint
        case temperature
        case reasoningEnabled
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case action
    }

    init(
        targetLanguage: TranslationLanguage,
        providerID: UUID,
        baseURL: String,
        model: String,
        apiMode: LLMAPIMode,
        template: String,
        maxInputCharacters: Int,
        splitLongInput: Bool,
        glossaryHint: String? = nil,
        temperature: Double? = nil,
        reasoningEnabled: Bool? = nil
    ) {
        self.targetLanguage = targetLanguage
        self.providerID = providerID
        self.baseURL = baseURL
        self.model = model
        self.apiMode = apiMode
        self.template = template
        self.maxInputCharacters = maxInputCharacters
        self.splitLongInput = splitLongInput
        self.glossaryHint = glossaryHint
        self.temperature = temperature
        self.reasoningEnabled = reasoningEnabled
    }

    init(from decoder: Decoder) throws {
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
        if let legacyAction = try legacy.decodeIfPresent(String.self, forKey: .action),
           legacyAction != "translate" {
            throw DecodingError.dataCorruptedError(
                forKey: .action,
                in: legacy,
                debugDescription: "Ignoring legacy non-translation cache entry: \(legacyAction)"
            )
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.targetLanguage = try container.decode(TranslationLanguage.self, forKey: .targetLanguage)
        self.providerID = try container.decode(UUID.self, forKey: .providerID)
        self.baseURL = try container.decode(String.self, forKey: .baseURL)
        self.model = try container.decode(String.self, forKey: .model)
        self.apiMode = try container.decode(LLMAPIMode.self, forKey: .apiMode)
        self.template = try container.decode(String.self, forKey: .template)
        self.maxInputCharacters = try container.decode(Int.self, forKey: .maxInputCharacters)
        self.splitLongInput = try container.decode(Bool.self, forKey: .splitLongInput)
        self.glossaryHint = try container.decodeIfPresent(String.self, forKey: .glossaryHint)
        self.temperature = try container.decodeIfPresent(Double.self, forKey: .temperature)
        self.reasoningEnabled = try container.decodeIfPresent(Bool.self, forKey: .reasoningEnabled)
    }
}

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var key: HistoryCacheKey
    var sourceText: String
    var resultText: String
    /// Replayed when the user asks a follow-up on a restored entry.
    var conversation: [ConversationMessage]
}

/// Recent results, newest first, kept in Application Support so they survive relaunch.
/// Used from the main thread only, like `SettingsStore`.
final class HistoryStore: ObservableObject {
    static let capacity = 50

    @Published private(set) var entries: [HistoryEntry] = []

    private let fileURL: URL?

    init(fileURL: URL? = HistoryStore.defaultFileURL()) {
        self.fileURL = fileURL
        entries = load()
    }

    func lookup(key: HistoryCacheKey, sourceText: String) -> HistoryEntry? {
        entries.first { $0.key == key && $0.sourceText == sourceText }
    }

    func record(_ entry: HistoryEntry) {
        var list = RecentList(items: entries, capacity: Self.capacity)
        list.insert(entry) { $0.key == entry.key && $0.sourceText == entry.sourceText }
        entries = list.items
        save()
    }

    func clear() {
        guard !entries.isEmpty else { return }
        entries = []
        save()
    }

    private func load() -> [HistoryEntry] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoded = (try? JSONDecoder().decode([FailableHistoryEntry].self, from: data)) ?? []
        return Array(decoded.compactMap(\.value).prefix(Self.capacity))
    }

    private func save() {
        guard let fileURL else { return }
        do {
            if entries.isEmpty {
                try? FileManager.default.removeItem(at: fileURL)
                return
            }
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch {
            // Best-effort: history is a convenience, not data the user asked to keep.
        }
    }

    /// `~/Library/Application Support/<bundle ID>/`, shared with `ReadingMemoryStore`.
    static func supportDirectory() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let folder = Bundle.main.bundleIdentifier ?? "WhyText"
        return base.appendingPathComponent(folder, isDirectory: true)
    }

    private static func defaultFileURL() -> URL? {
        supportDirectory()?
            // Not "history.json": a removed earlier feature used that name, in a
            // different format, and its leftover file must not be overwritten.
            .appendingPathComponent("recent-results.json")
    }
}

private struct FailableHistoryEntry: Decodable {
    let value: HistoryEntry?

    init(from decoder: Decoder) throws {
        self.value = try? HistoryEntry(from: decoder)
    }
}
