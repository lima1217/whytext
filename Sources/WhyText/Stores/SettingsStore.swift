import Combine
import Foundation
import WhyTextCore

final class SettingsStore: ObservableObject {
    @Published var providers: [LLMProvider]
    @Published var selectedProviderID: UUID?
    @Published var translatePromptTemplate: String
    @Published var hotKeyShortcut: KeyboardShortcut?
    /// Optional second shortcut that starts a screenshot-and-translate.
    @Published var ocrHotKeyShortcut: KeyboardShortcut?
    @Published var enableStreaming: Bool
    @Published var maxInputCharacters: Int
    @Published var splitLongInput: Bool
    @Published var autoPopupOnSelection: Bool
    @Published var enableTranslationReasoning: Bool
    @Published var translationFontSize: Double
    /// Translation target for text in any other language.
    @Published var primaryLanguage: TranslationLanguage
    /// Translation target for text already in the primary language.
    @Published var secondaryLanguage: TranslationLanguage
    /// Keep recent results on disk and reuse them for identical requests.
    @Published var saveHistory: Bool
    /// Keep every finished lookup in reading memory (separate from the history cache).
    @Published var saveReadingMemory: Bool
    /// Look for a newer GitHub release once a day.
    @Published var autoCheckForUpdates: Bool
    @Published var interfaceLanguage: InterfaceLanguage

    private enum PersistState {
        case idle
        case scheduled(DispatchWorkItem)
    }

    private var cancellables = Set<AnyCancellable>()
    private var persistState: PersistState = .idle
    private let userDefaultsKey = "WhyText.Settings.v1"
    private let userDefaults: UserDefaults
    private let apiKeychainStore: APIKeychainStore

    private static let persistDebounceInterval: TimeInterval = 0.35

    private static func defaultDeepSeekProvider() -> LLMProvider {
        LLMProvider(
            name: "DeepSeek",
            baseURL: "https://api.deepseek.com",
            model: "deepseek-chat",
            apiMode: .chatCompletions
        )
    }

    var selectedProvider: LLMProvider? {
        guard let selectedProviderID else { return nil }
        return providers.first(where: { $0.id == selectedProviderID })
    }

    init(
        apiKeychainStore: APIKeychainStore = APIKeychainStore(),
        userDefaults: UserDefaults = .standard
    ) {
        self.apiKeychainStore = apiKeychainStore
        self.userDefaults = userDefaults

        var didMigratePlaintextAPIKey = false

        if let data = userDefaults.data(forKey: userDefaultsKey),
           let decoded = try? JSONDecoder().decode(PersistedSettings.self, from: data) {
            self.providers = decoded.providers
            self.selectedProviderID = decoded.selectedProviderID
            self.translatePromptTemplate = decoded.translatePromptTemplate
            self.hotKeyShortcut = decoded.hotKeyShortcut
            self.ocrHotKeyShortcut = decoded.ocrHotKeyShortcut
            self.enableStreaming = decoded.enableStreaming
            self.maxInputCharacters = decoded.maxInputCharacters
            self.splitLongInput = decoded.splitLongInput
            self.autoPopupOnSelection = decoded.autoPopupOnSelection
            self.enableTranslationReasoning = decoded.enableTranslationReasoning
            self.translationFontSize = decoded.translationFontSize
            self.primaryLanguage = decoded.primaryLanguage
            self.secondaryLanguage = decoded.secondaryLanguage
            self.saveHistory = decoded.saveHistory
            self.saveReadingMemory = decoded.saveReadingMemory
            self.autoCheckForUpdates = decoded.autoCheckForUpdates
            self.interfaceLanguage = decoded.interfaceLanguage

            if self.translatePromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.translatePromptTemplate = Self.defaultTranslatePromptTemplate
            }

            let translate = self.translatePromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            if Self.legacyTranslatePromptTemplates.contains(where: {
                $0.trimmingCharacters(in: .whitespacesAndNewlines) == translate
            }) {
                self.translatePromptTemplate = Self.defaultTranslatePromptTemplate
                schedulePersist()
            }

            if self.providers.isEmpty {
                let provider = Self.defaultDeepSeekProvider()
                self.providers = [provider]
                self.selectedProviderID = provider.id
            }

            if let selectedProviderID,
               !self.providers.contains(where: { $0.id == selectedProviderID }) {
                self.selectedProviderID = self.providers.first?.id
            }

            if self.providers.count == 1 {
                var provider = self.providers[0]
                let isLegacyDefault = provider.name == "OpenAI"
                    && provider.baseURL == "https://api.openai.com"
                    && provider.model == "gpt-4o-mini"
                    && provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if isLegacyDefault {
                    let replacement = Self.defaultDeepSeekProvider()
                    provider.name = replacement.name
                    provider.baseURL = replacement.baseURL
                    provider.model = replacement.model
                    provider.apiMode = replacement.apiMode
                    self.providers[0] = provider
                    self.selectedProviderID = provider.id
                }
            }

            didMigratePlaintextAPIKey = migratePlaintextAPIKeysIfNeeded()
        } else {
            let defaultProvider = Self.defaultDeepSeekProvider()
            self.providers = [defaultProvider]
            self.selectedProviderID = defaultProvider.id
            self.translatePromptTemplate = Self.defaultTranslatePromptTemplate
            self.hotKeyShortcut = KeyboardShortcut.defaultShortcut
            self.ocrHotKeyShortcut = nil
            self.enableStreaming = true
            self.maxInputCharacters = 4000
            self.splitLongInput = true
            self.autoPopupOnSelection = true
            self.enableTranslationReasoning = false
            self.translationFontSize = 15
            let languages = TranslationLanguage.defaultPair(preferredLanguages: Locale.preferredLanguages)
            self.primaryLanguage = languages.primary
            self.secondaryLanguage = languages.secondary
            self.saveHistory = true
            self.saveReadingMemory = true
            self.autoCheckForUpdates = true
            self.interfaceLanguage = .system
        }

        bindAutoSave()

        if didMigratePlaintextAPIKey {
            persist()
        }
    }

    func addProvider() {
        let provider = Self.defaultDeepSeekProvider()
        providers.append(provider)
        selectedProviderID = provider.id
    }

    func removeProviders(withIDs ids: Set<UUID>) {
        for id in ids {
            _ = apiKeychainStore.deleteAPIKey(for: id)
        }

        providers.removeAll { ids.contains($0.id) }
        if let selectedProviderID, !providers.contains(where: { $0.id == selectedProviderID }) {
            self.selectedProviderID = providers.first?.id
        }
    }

    func apiKey(for providerID: UUID) -> String {
        apiKeychainStore.apiKey(for: providerID)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func saveAPIKey(_ value: String, for providerID: UUID) {
        // Never resurrect a key into Keychain after the provider was removed
        // (e.g. from a debounced save or a SwiftUI `onDisappear` callback).
        guard providers.contains(where: { $0.id == providerID }) else { return }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            clearAPIKey(for: providerID)
            return
        }

        _ = apiKeychainStore.saveAPIKey(trimmed, for: providerID)
    }

    func clearAPIKey(for providerID: UUID) {
        _ = apiKeychainStore.deleteAPIKey(for: providerID)
    }

    func resetTranslatePromptTemplateToDefault() {
        translatePromptTemplate = Self.defaultTranslatePromptTemplate
    }

    private func bindAutoSave() {
        $providers
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $selectedProviderID
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $translatePromptTemplate
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $hotKeyShortcut
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $ocrHotKeyShortcut
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $enableStreaming
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $maxInputCharacters
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $splitLongInput
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $autoPopupOnSelection
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $enableTranslationReasoning
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $translationFontSize
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $primaryLanguage
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $secondaryLanguage
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $saveHistory
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $saveReadingMemory
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $autoCheckForUpdates
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $interfaceLanguage
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)
    }

    private func schedulePersist() {
        if case .scheduled(let existing) = persistState {
            existing.cancel()
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.persistState = .idle
            self?.persist()
        }

        persistState = .scheduled(workItem)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.persistDebounceInterval, execute: workItem)
    }

    private func persist() {
        let settings = PersistedSettings(
            providers: providers,
            selectedProviderID: selectedProviderID,
            translatePromptTemplate: translatePromptTemplate,
            hotKeyShortcut: hotKeyShortcut,
            ocrHotKeyShortcut: ocrHotKeyShortcut,
            enableStreaming: enableStreaming,
            maxInputCharacters: maxInputCharacters,
            splitLongInput: splitLongInput,
            autoPopupOnSelection: autoPopupOnSelection,
            enableTranslationReasoning: enableTranslationReasoning,
            translationFontSize: translationFontSize,
            primaryLanguage: primaryLanguage,
            secondaryLanguage: secondaryLanguage,
            saveHistory: saveHistory,
            saveReadingMemory: saveReadingMemory,
            autoCheckForUpdates: autoCheckForUpdates,
            interfaceLanguage: interfaceLanguage
        )
        guard let data = try? JSONEncoder().encode(settings) else { return }
        userDefaults.set(data, forKey: userDefaultsKey)
    }

    private func migratePlaintextAPIKeysIfNeeded() -> Bool {
        var migrated = false

        for idx in providers.indices {
            let key = providers[idx].apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }

            _ = apiKeychainStore.saveAPIKey(key, for: providers[idx].id)
            providers[idx].apiKey = ""
            migrated = true
        }

        return migrated
    }

    deinit {
        if case .scheduled(let workItem) = persistState {
            workItem.cancel()
        }
        persist()
    }
}

private struct PersistedSettings: Codable {
    var providers: [LLMProvider]
    var selectedProviderID: UUID?
    var translatePromptTemplate: String
    var hotKeyShortcut: KeyboardShortcut?
    var ocrHotKeyShortcut: KeyboardShortcut?
    var enableStreaming: Bool
    var maxInputCharacters: Int
    var splitLongInput: Bool
    var autoPopupOnSelection: Bool
    var enableTranslationReasoning: Bool
    var translationFontSize: Double
    var primaryLanguage: TranslationLanguage
    var secondaryLanguage: TranslationLanguage
    var saveHistory: Bool
    var saveReadingMemory: Bool
    var autoCheckForUpdates: Bool
    var interfaceLanguage: InterfaceLanguage

    init(
        providers: [LLMProvider],
        selectedProviderID: UUID?,
        translatePromptTemplate: String,
        hotKeyShortcut: KeyboardShortcut?,
        ocrHotKeyShortcut: KeyboardShortcut?,
        enableStreaming: Bool,
        maxInputCharacters: Int,
        splitLongInput: Bool,
        autoPopupOnSelection: Bool,
        enableTranslationReasoning: Bool,
        translationFontSize: Double,
        primaryLanguage: TranslationLanguage,
        secondaryLanguage: TranslationLanguage,
        saveHistory: Bool,
        saveReadingMemory: Bool,
        autoCheckForUpdates: Bool,
        interfaceLanguage: InterfaceLanguage
    ) {
        self.providers = providers
        self.selectedProviderID = selectedProviderID
        self.translatePromptTemplate = translatePromptTemplate
        self.hotKeyShortcut = hotKeyShortcut
        self.ocrHotKeyShortcut = ocrHotKeyShortcut
        self.enableStreaming = enableStreaming
        self.maxInputCharacters = maxInputCharacters
        self.splitLongInput = splitLongInput
        self.autoPopupOnSelection = autoPopupOnSelection
        self.enableTranslationReasoning = enableTranslationReasoning
        self.translationFontSize = translationFontSize
        self.primaryLanguage = primaryLanguage
        self.secondaryLanguage = secondaryLanguage
        self.saveHistory = saveHistory
        self.saveReadingMemory = saveReadingMemory
        self.autoCheckForUpdates = autoCheckForUpdates
        self.interfaceLanguage = interfaceLanguage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.providers = try container.decode([LLMProvider].self, forKey: .providers)
        self.selectedProviderID = try container.decodeIfPresent(UUID.self, forKey: .selectedProviderID)
        self.translatePromptTemplate = try container.decode(String.self, forKey: .translatePromptTemplate)
        self.hotKeyShortcut = try container.decodeIfPresent(KeyboardShortcut.self, forKey: .hotKeyShortcut)
        self.ocrHotKeyShortcut = try container.decodeIfPresent(KeyboardShortcut.self, forKey: .ocrHotKeyShortcut)
        self.enableStreaming = try container.decodeIfPresent(Bool.self, forKey: .enableStreaming) ?? true
        self.maxInputCharacters = try container.decodeIfPresent(Int.self, forKey: .maxInputCharacters) ?? 4000
        self.splitLongInput = try container.decodeIfPresent(Bool.self, forKey: .splitLongInput) ?? true
        self.autoPopupOnSelection = try container.decodeIfPresent(Bool.self, forKey: .autoPopupOnSelection) ?? true
        self.enableTranslationReasoning = try container.decodeIfPresent(Bool.self, forKey: .enableTranslationReasoning) ?? false
        self.translationFontSize = try container.decodeIfPresent(Double.self, forKey: .translationFontSize) ?? 15
        // Unknown codes (e.g. from a newer build) fall back rather than wiping all settings.
        self.primaryLanguage = (try? container.decodeIfPresent(TranslationLanguage.self, forKey: .primaryLanguage)) ?? .simplifiedChinese
        self.secondaryLanguage = (try? container.decodeIfPresent(TranslationLanguage.self, forKey: .secondaryLanguage)) ?? .english
        self.saveHistory = try container.decodeIfPresent(Bool.self, forKey: .saveHistory) ?? true
        self.saveReadingMemory = try container.decodeIfPresent(Bool.self, forKey: .saveReadingMemory) ?? true
        self.autoCheckForUpdates = try container.decodeIfPresent(Bool.self, forKey: .autoCheckForUpdates) ?? true
        self.interfaceLanguage = (try? container.decodeIfPresent(InterfaceLanguage.self, forKey: .interfaceLanguage)) ?? .system
    }
}

struct LLMProvider: Identifiable, Codable, Hashable {
    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case baseURL
        case model
        case apiMode
        case apiKey
        case translationTemperature
    }

    static let translationTemperatureRange: ClosedRange<Double> = 0.0...1.5
    static let defaultDeepSeekTranslationTemperature = 1.0
    static let defaultStandardTranslationTemperature = 0.5

    var id: UUID
    var name: String
    var baseURL: String
    var model: String
    var apiMode: LLMAPIMode
    var apiKey: String
    /// Optional manual override for translation temperature; nil uses `defaultTranslationTemperature`.
    var translationTemperature: Double?

    var isDeepSeek: Bool {
        baseURL.lowercased().contains("deepseek") || model.lowercased().contains("deepseek")
    }

    var defaultTranslationTemperature: Double {
        isDeepSeek ? Self.defaultDeepSeekTranslationTemperature : Self.defaultStandardTranslationTemperature
    }

    var effectiveTranslationTemperature: Double {
        Self.normalizedTemperature(translationTemperature ?? defaultTranslationTemperature)
    }

    static func normalizedTemperature(_ value: Double) -> Double {
        let clamped = min(max(value, translationTemperatureRange.lowerBound), translationTemperatureRange.upperBound)
        return (clamped * 10).rounded() / 10
    }

    init(
        id: UUID = UUID(),
        name: String,
        baseURL: String,
        model: String,
        apiMode: LLMAPIMode,
        apiKey: String = "",
        translationTemperature: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.model = model
        self.apiMode = apiMode
        self.apiKey = apiKey
        self.translationTemperature = translationTemperature.map(Self.normalizedTemperature)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.baseURL = try container.decode(String.self, forKey: .baseURL)
        self.model = try container.decode(String.self, forKey: .model)
        self.apiMode = try container.decode(LLMAPIMode.self, forKey: .apiMode)
        self.apiKey = try container.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        self.translationTemperature = try container.decodeIfPresent(Double.self, forKey: .translationTemperature)
            .map(Self.normalizedTemperature)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(baseURL, forKey: .baseURL)
        try container.encode(model, forKey: .model)
        try container.encode(apiMode, forKey: .apiMode)
        try container.encodeIfPresent(translationTemperature, forKey: .translationTemperature)
    }
}

enum LLMAPIMode: String, Codable, CaseIterable, Identifiable {
    case chatCompletions
    case responses

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .chatCompletions:
            "Chat Completions (/v1/chat/completions)"
        case .responses:
            "Responses (/v1/responses)"
        }
    }
}
