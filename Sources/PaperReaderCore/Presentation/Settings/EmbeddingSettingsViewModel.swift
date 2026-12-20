import Foundation

@MainActor
final class EmbeddingSettingsViewModel: ObservableObject {
    private let loadUseCase: LoadEmbeddingSettingsUseCase
    private let saveUseCase: SaveEmbeddingSettingsUseCase
    private let testUseCase: TestEmbeddingConnectionUseCase

    /// 切换服务商时保留本页填写的非敏感字段，密钥只能通过当前服务商和地址重新解析。
    private struct Fields: Equatable {
        var address: String
        var model: String
        var dimensions: String

        init(_ settings: EmbeddingSettings) {
            address = settings.baseURL ?? settings.providerKind.defaultBaseURL ?? ""
            model = settings.modelName
            dimensions = settings.dimensions.map(String.init) ?? ""
        }
    }

    @Published private(set) var providerKind: EmbeddingProviderKind = .localHashing
    @Published private var fields = Fields(.default)
    @Published private(set) var savedSettings: EmbeddingSettings?
    @Published private var apiKeyRef: String?
    @Published private(set) var pendingClearAPIKey = false
    @Published var apiKey = "" {
        didSet {
            if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pendingClearAPIKey = false }
            if oldValue != apiKey { invalidateTest() }
        }
    }
    @Published private(set) var isLoading = false
    @Published private(set) var isTesting = false
    @Published private(set) var isSaving = false
    @Published private(set) var loadError: String?
    @Published private(set) var saveError: String?
    @Published private(set) var didSave = false
    @Published private(set) var feedback: SettingsFeedback?
    private var drafts: [EmbeddingProviderKind: Fields] = [:]
    private var testToken = UUID()

    init(
        load: LoadEmbeddingSettingsUseCase,
        save: SaveEmbeddingSettingsUseCase,
        test: TestEmbeddingConnectionUseCase
    ) {
        loadUseCase = load
        saveUseCase = save
        testUseCase = test
    }

    var baseURL: String {
        get { fields.address }
        set {
            let matches = ServiceEndpoint.matches(fields.address, newValue, fallback: providerKind.defaultBaseURL)
            fields.address = newValue
            if !matches { refreshCredential() }
        }
    }

    var modelName: String {
        get { fields.model }
        set {
            guard newValue != fields.model else { return }
            fields.model = newValue
            invalidateTest()
        }
    }

    var dimensionsText: String {
        get { fields.dimensions }
        set {
            guard newValue != fields.dimensions else { return }
            fields.dimensions = newValue
            invalidateTest()
        }
    }

    var hasSavedAPIKey: Bool { apiKeyRef != nil && !pendingClearAPIKey }
    var usesLocalEndpoint: Bool { LLMProviderKind.isLocalHostURL(baseURL) }
    var hasUnsavedChanges: Bool {
        guard let savedSettings else { return false }
        return providerKind != savedSettings.providerKind || fields != Fields(savedSettings)
            || pendingClearAPIKey || !apiKey.isEmpty
    }

    func selectProvider(_ next: EmbeddingProviderKind) {
        guard next != providerKind else { return }
        drafts[providerKind] = fields
        providerKind = next
        fields = drafts[next] ?? Fields(EmbeddingSettings(providerKind: next, modelName: next.defaultModelName))
        refreshCredential()
    }

    func clearAPIKey() {
        invalidateTest()
        apiKey = ""
        pendingClearAPIKey = true
    }

    func undoClearAPIKey() {
        invalidateTest()
        pendingClearAPIKey = false
    }

    func invalidateTest() {
        testToken = UUID()
        isTesting = false
        feedback = nil
        saveError = nil
    }

    private func refreshCredential() {
        invalidateTest()
        apiKey = ""
        pendingClearAPIKey = false
        apiKeyRef = loadUseCase.resolvedAPIKeyRef(
            for: providerKind, fallbackRef: savedSettings?.apiKeyRef,
            storedProviderKind: savedSettings?.providerKind ?? .localHashing,
            baseURL: baseURL, storedBaseURL: savedSettings?.baseURL
        )
    }

    private func currentSettings() throws -> EmbeddingSettings {
        guard providerKind != .localHashing else { return .default }
        let rawDimensions = dimensionsText.trimmingCharacters(in: .whitespacesAndNewlines)
        let dimensions = Int(rawDimensions)
        if !rawDimensions.isEmpty && (dimensions ?? 0) <= 0 {
            throw AppError.validation("向量维度必须是正整数。")
        }
        let address = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        return EmbeddingSettings(
            providerKind: providerKind,
            baseURL: address.isEmpty ? nil : address,
            modelName: model.isEmpty ? providerKind.defaultModelName : model,
            apiKeyRef: pendingClearAPIKey ? nil : apiKeyRef,
            dimensions: dimensions
        )
    }

    private func apply(_ settings: EmbeddingSettings) {
        providerKind = settings.providerKind
        fields = Fields(settings)
        apiKeyRef = settings.apiKeyRef
        apiKey = ""
        pendingClearAPIKey = false
        savedSettings = settings
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let loaded = try await loadUseCase.execute()
            try Task.checkCancellation()
            drafts = [:]
            didSave = false
            apply(loaded.settings)
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
        }
    }

    func save() async {
        guard !isSaving, !isLoading, savedSettings != nil else { return }
        invalidateTest()
        isSaving = true
        didSave = false
        defer { isSaving = false }
        do {
            let saved = try await saveUseCase.execute(
                settings: currentSettings(), apiKey: apiKey, clearAPIKey: pendingClearAPIKey
            )
            apply(saved)
            didSave = true
        } catch {
            saveError = error.localizedDescription
        }
    }

    func testConnection() async {
        guard !Task.isCancelled, !isTesting, !isSaving, !isLoading else { return }
        invalidateTest()
        let request = testToken
        isTesting = true
        defer { if testToken == request { isTesting = false } }
        do {
            let settings = try currentSettings()
            let dimension = try await testUseCase.execute(settings: settings, apiKey: apiKey)
            guard !Task.isCancelled, testToken == request else { return }
            let result = providerKind == .localHashing ? "本地计算成功" : "连接成功"
            feedback = .success("\(result) · \(dimension) 维")
        } catch {
            guard !Task.isCancelled, testToken == request else { return }
            feedback = .failure(error.localizedDescription)
        }
    }
}
