//
//  TranslationSettingsViewModel.swift
//  PaperReaderCore
//
//  作用：管理翻译设置页状态，包括翻译服务选择、LLM 翻译端点测试、从模型档案导入与排版引擎准备。
//  运行：由 TranslationSettingsView 持有并在界面出现时加载配置。
//  输入：用户修改的翻译服务类型、目标语言与 LLM 配置。
//  输出：持久化的 TranslationSettings 及连接测试/引擎安装进度反馈。
//  注意事项：翻译 API 密钥与聊天模型密钥分槽存储，测试连接优先读取当前未保存输入。
//

import Combine
import Foundation

@MainActor
final class TranslationSettingsViewModel: ObservableObject {
    @Published var serviceKind: TranslationServiceKind = .google {
        didSet { if oldValue != serviceKind { invalidateModelSource() } }
    }
    @Published var targetLanguage = "zh-Hans" {
        didSet { if oldValue != targetLanguage { clearConnectionTestMessage() } }
    }

    // MARK: 微软翻译可选 Azure 配置
    @Published var microsoftEndpointURL = "" {
        didSet {
            guard !ServiceEndpoint.matches(oldValue, microsoftEndpointURL, fallback: TranslationSettings.defaultMicrosoftEndpointURL) else { return }
            microsoftAPIKey = ""
            pendingClearMicrosoftAPIKey = false
            clearConnectionTestMessage()
        }
    }
    @Published var microsoftRegion = "" {
        didSet { if oldValue != microsoftRegion { clearConnectionTestMessage() } }
    }
    @Published var microsoftAPIKey = "" {
        didSet {
            if !microsoftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pendingClearMicrosoftAPIKey = false }
            if oldValue != microsoftAPIKey { clearConnectionTestMessage() }
        }
    }
    @Published private var microsoftKeyExists = false
    var hasStoredMicrosoftAPIKey: Bool {
        microsoftKeyExists && !pendingClearMicrosoftAPIKey && ServiceEndpoint.matches(
            microsoftEndpointURL, savedSettings?.microsoftEndpointURL, fallback: TranslationSettings.defaultMicrosoftEndpointURL
        )
    }
    @Published private(set) var pendingClearMicrosoftAPIKey = false

    // MARK: LLM 翻译配置（全文翻译与划词翻译共用）
    @Published var llmProviderKind: LLMProviderKind = .openAI {
        didSet {
            guard llmProviderKind != oldValue else { return }
            llmAPIKey = ""
            invalidateModelSource()
        }
    }
    @Published var llmAPIProtocol: LLMAPIProtocol = .providerDefault {
        didSet {
            guard oldValue != llmAPIProtocol else { return }
            importFeedback = nil
            clearConnectionTestMessage()
        }
    }
    @Published var llmBaseURL = "" {
        didSet {
            guard !ServiceEndpoint.matches(oldValue, llmBaseURL, fallback: llmProviderKind.defaultBaseURL) else { return }
            llmAPIKey = ""
            invalidateModelSource()
        }
    }
    @Published var llmModelName = "" {
        didSet {
            guard oldValue != llmModelName else { return }
            importFeedback = nil
            catalog.clearFeedback()
            clearConnectionTestMessage()
        }
    }
    @Published var llmAPIKey = "" {
        didSet { if oldValue != llmAPIKey { invalidateModelSource() } }
    }
    @Published var llmTemperature: Double = 0.2
    @Published var glossary: [TranslationGlossaryEntry] = []
    @Published var enableOCRFallback = true
    @Published var newGlossarySource = "" {
        didSet { if glossaryError != nil { glossaryError = nil } }
    }
    @Published var newGlossaryTarget = "" {
        didSet { if glossaryError != nil { glossaryError = nil } }
    }
    @Published private(set) var savedSettings: TranslationSettings?
    @Published private(set) var fallbackProfile: ModelProfile?
    @Published private(set) var importFeedback: SettingsFeedback?
    @Published private(set) var loadError: String?
    @Published private(set) var glossaryError: String?
    let catalog = SettingsModelCatalog()

    var usesChatModel: Bool {
        llmModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var apiKeyPlaceholder: String {
        if hasStoredAPIKey { return "留空沿用已有密钥" }
        let base = llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if llmProviderKind == .localOpenAI || LLMProviderKind.isLocalHostURL(base) { return "本地可留空" }
        return usesChatModel && fallbackProfile != nil ? "专用翻译模型密钥" : "请输入 API 密钥"
    }

    var azureSummary: String {
        if pendingClearMicrosoftAPIKey { return "保存后清除密钥" }
        if !microsoftAPIKey.isEmpty { return "已填写密钥" }
        return hasStoredMicrosoftAPIKey ? "密钥已保存" : "免密钥"
    }

    var isUpdatingGlossary: Bool {
        let source = newGlossarySource.trimmingCharacters(in: .whitespacesAndNewlines)
        return !source.isEmpty && glossary.contains { $0.sourceTerm.caseInsensitiveCompare(source) == .orderedSame }
    }

    var hasPendingGlossaryEntry: Bool {
        !newGlossarySource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !newGlossaryTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasUnsavedChanges: Bool {
        guard let saved = savedSettings else { return false }
        return serviceKind != saved.serviceKind || targetLanguage != saved.targetLanguage
            || microsoftEndpointURL != (saved.microsoftEndpointURL ?? "") || microsoftRegion != (saved.microsoftRegion ?? "")
            || !microsoftAPIKey.isEmpty || pendingClearMicrosoftAPIKey
            || llmProviderKind != saved.llmProviderKind || llmAPIProtocol != saved.llmAPIProtocol
            || llmBaseURL != (saved.llmBaseURL ?? "") || llmModelName != saved.llmModelName
            || !llmAPIKey.isEmpty || llmTemperature != (saved.llmTemperature ?? 0.2)
            || glossary != saved.glossary || enableOCRFallback != saved.enableOCRFallback
    }

    @Published private var llmKeyExists = false
    var hasStoredAPIKey: Bool {
        llmKeyExists && savedSettings?.matchesLLMEndpoint(provider: llmProviderKind, address: llmBaseURL) == true
    }
    private var testToken = UUID()
    @Published private(set) var isSaving = false
    @Published private(set) var modelProfileCandidates: [ModelProfile] = []
    @Published private(set) var isLoading = false
    @Published private(set) var profilesError: String?
    @Published private(set) var isTestingConnection = false
    @Published private(set) var connectionFeedback: SettingsFeedback?
    var connectionTestMessage: String? { connectionFeedback?.text }
    @Published private(set) var statusMessage: String?
    @Published var errorMessage: String?

    // MARK: 高质量排版引擎

    @Published private(set) var engineStatus: PDFTranslationEngineStatus?
    @Published private(set) var isPreparingEngine = false
    @Published private(set) var enginePreparationProgress: Double = 0
    @Published private(set) var enginePreparationMessage: String?
    @Published private(set) var engineLastErrorMessage: String?

    private let loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase
    private let saveTranslationSettingsUseCase: SaveTranslationSettingsUseCase
    private let loadEngineStatusUseCase: LoadPDFTranslationEngineStatusUseCase
    private let prepareEngineUseCase: PreparePDFTranslationEngineUseCase
    private let importLLMConfigUseCase: ImportTranslationLLMConfigUseCase
    private let testModelConnectionUseCase: TestModelConnectionUseCase?
    private let listRemoteModelsUseCase: ListRemoteModelsUseCase?
    private let loadModelProfilesUseCase: LoadModelProfilesUseCase?
    private let loadChatPreferencesUseCase: LoadChatPreferencesUseCase?
    private let testMicrosoftTranslationUseCase: TestMicrosoftTranslationUseCase?
    private let testGoogleTranslationUseCase: TestGoogleTranslationUseCase?
    private let translateSelectionUseCase: TranslateSelectionUseCase?
    private let engineManager: PDFTranslationEngineManager?
    private var cancellables: Set<AnyCancellable> = []
    private var prepareTask: Task<Void, Never>?
    private var activePrepareToken: UUID?

    init(
        loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase,
        saveTranslationSettingsUseCase: SaveTranslationSettingsUseCase,
        loadEngineStatusUseCase: LoadPDFTranslationEngineStatusUseCase,
        prepareEngineUseCase: PreparePDFTranslationEngineUseCase,
        importLLMConfigUseCase: ImportTranslationLLMConfigUseCase,
        testModelConnectionUseCase: TestModelConnectionUseCase? = nil,
        testMicrosoftTranslationUseCase: TestMicrosoftTranslationUseCase? = nil,
        translateSelectionUseCase: TranslateSelectionUseCase? = nil,
        testGoogleTranslationUseCase: TestGoogleTranslationUseCase? = nil,
        engineManager: PDFTranslationEngineManager? = nil,
        listRemoteModelsUseCase: ListRemoteModelsUseCase? = nil,
        loadModelProfilesUseCase: LoadModelProfilesUseCase? = nil,
        loadChatPreferencesUseCase: LoadChatPreferencesUseCase? = nil
    ) {
        self.loadTranslationSettingsUseCase = loadTranslationSettingsUseCase
        self.saveTranslationSettingsUseCase = saveTranslationSettingsUseCase
        self.loadEngineStatusUseCase = loadEngineStatusUseCase
        self.prepareEngineUseCase = prepareEngineUseCase
        self.importLLMConfigUseCase = importLLMConfigUseCase
        self.testModelConnectionUseCase = testModelConnectionUseCase
        self.testMicrosoftTranslationUseCase = testMicrosoftTranslationUseCase
        self.translateSelectionUseCase = translateSelectionUseCase
        self.testGoogleTranslationUseCase = testGoogleTranslationUseCase
        self.engineManager = engineManager
        self.listRemoteModelsUseCase = listRemoteModelsUseCase
        self.loadModelProfilesUseCase = loadModelProfilesUseCase
        self.loadChatPreferencesUseCase = loadChatPreferencesUseCase

        if let engineManager {
            self.engineStatus = engineManager.status
            self.isPreparingEngine = engineManager.isPreparing
            self.enginePreparationProgress = engineManager.preparationProgress
            self.enginePreparationMessage = engineManager.preparationMessage
            self.engineLastErrorMessage = engineManager.lastErrorMessage
            bindEngineManager(engineManager)
        }
    }

    private func bindEngineManager(_ manager: PDFTranslationEngineManager) {
        manager.$status
            .dropFirst()
            .sink { [weak self] in self?.engineStatus = $0 }
            .store(in: &cancellables)
        manager.$isPreparing
            .dropFirst()
            .sink { [weak self] in self?.isPreparingEngine = $0 }
            .store(in: &cancellables)
        manager.$preparationProgress
            .dropFirst()
            .sink { [weak self] in self?.enginePreparationProgress = $0 }
            .store(in: &cancellables)
        manager.$preparationMessage
            .dropFirst()
            .sink { [weak self] in self?.enginePreparationMessage = $0 }
            .store(in: &cancellables)
        manager.$lastErrorMessage
            .dropFirst()
            .sink { [weak self] in self?.engineLastErrorMessage = $0 }
            .store(in: &cancellables)
    }

    deinit {
        prepareTask?.cancel()
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let settings = try await loadTranslationSettingsUseCase.execute()
            try Task.checkCancellation()
            apply(settings)
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
            return
        }

        await loadModelProfileCandidates()
        guard !Task.isCancelled else { return }
        isLoading = false
        if let engineManager {
            await engineManager.refreshStatus()
            engineStatus = engineManager.status
        } else {
            engineStatus = await loadEngineStatusUseCase.execute()
        }
    }

    func loadModelProfileCandidates() async {
        do {
            let candidates = try await importLLMConfigUseCase.candidates()
            let fallback = try await loadModelProfilesUseCase?.translationFallback(preferences: loadChatPreferencesUseCase)
            try Task.checkCancellation()
            profilesError = nil
            modelProfileCandidates = candidates
            if usesChatModel, fallbackProfile != fallback { clearConnectionTestMessage() }
            fallbackProfile = fallback
        } catch {
            guard !Task.isCancelled else { return }
            modelProfileCandidates = []
            fallbackProfile = nil
            profilesError = error.localizedDescription
        }
    }

    /// 导入会立即写入服务、目标语言和模型，其余本地编辑必须继续保留并显示为未保存。
    func applyModelProfile(_ profile: ModelProfile) async {
        guard !isSaving, !isLoading else { return }
        isSaving = true
        defer { isSaving = false }
        invalidateModelSource()
        errorMessage = nil
        do {
            let settings = try await importLLMConfigUseCase.execute(
                profileID: profile.id,
                serviceKind: .llm,
                targetLanguage: targetLanguage
            )
            apply(settings, modelOnly: true)
            importFeedback = .success("已应用 \(settings.llmModelName)")
            statusMessage = "已应用翻译模型"
        } catch {
            importFeedback = .failure(error.localizedDescription)
        }
    }

    private func apply(_ settings: TranslationSettings, modelOnly: Bool = false) {
        serviceKind = settings.serviceKind
        targetLanguage = settings.targetLanguage
        if !modelOnly {
            microsoftEndpointURL = settings.microsoftEndpointURL ?? ""
            microsoftRegion = settings.microsoftRegion ?? ""
            microsoftAPIKey = ""
            microsoftKeyExists = loadTranslationSettingsUseCase.microsoftAPIKeyExists(for: settings)
            pendingClearMicrosoftAPIKey = false
            glossary = settings.glossary
            enableOCRFallback = settings.enableOCRFallback
        }
        llmProviderKind = settings.llmProviderKind
        llmAPIProtocol = settings.llmAPIProtocol
        llmBaseURL = settings.llmBaseURL ?? ""
        llmModelName = settings.llmModelName
        llmTemperature = settings.llmTemperature ?? 0.2
        llmAPIKey = ""
        savedSettings = settings
        llmKeyExists = loadTranslationSettingsUseCase.llmAPIKeyExists(for: settings)
    }

    func prepareEngine() {
        if let engineManager {
            engineManager.startPreparation(userInitiated: true)
            return
        }
        guard !isPreparingEngine else { return }
        let token = UUID()
        activePrepareToken = token
        isPreparingEngine = true
        engineLastErrorMessage = nil
        enginePreparationProgress = 0
        enginePreparationMessage = "准备中…"
        prepareTask = Task { [weak self, prepareEngineUseCase, loadEngineStatusUseCase] in
            do {
                try await prepareEngineUseCase.execute { [weak self] fraction, message in
                    await MainActor.run {
                        guard self?.activePrepareToken == token else { return }
                        self?.enginePreparationProgress = fraction
                        self?.enginePreparationMessage = message
                    }
                }
                try Task.checkCancellation()
                let updatedStatus = await loadEngineStatusUseCase.execute()
                await MainActor.run {
                    guard let self, self.activePrepareToken == token else { return }
                    self.activePrepareToken = nil
                    self.prepareTask = nil
                    self.isPreparingEngine = false
                    self.enginePreparationMessage = nil
                    self.engineStatus = updatedStatus
                }
            } catch is CancellationError {
                let updatedStatus = await loadEngineStatusUseCase.execute()
                await MainActor.run {
                    guard let self, self.activePrepareToken == token else { return }
                    self.activePrepareToken = nil
                    self.prepareTask = nil
                    self.isPreparingEngine = false
                    self.enginePreparationMessage = nil
                    self.engineStatus = updatedStatus
                }
            } catch {
                let updatedStatus = await loadEngineStatusUseCase.execute()
                await MainActor.run {
                    guard let self, self.activePrepareToken == token else { return }
                    self.activePrepareToken = nil
                    self.prepareTask = nil
                    self.isPreparingEngine = false
                    self.enginePreparationMessage = nil
                    self.engineLastErrorMessage = error.localizedDescription
                    self.engineStatus = updatedStatus
                }
            }
        }
    }

    func cancelEnginePreparation() {
        if let engineManager {
            engineManager.cancelPreparation()
            return
        }
        activePrepareToken = nil
        prepareTask?.cancel()
        prepareTask = nil
        isPreparingEngine = false
        enginePreparationMessage = nil
    }

    func addGlossaryEntry() {
        let source = newGlossarySource.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = newGlossaryTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !target.isEmpty else {
            glossaryError = "请同时填写原文术语与对应译文。"
            return
        }
        glossaryError = nil
        if let existingIndex = glossary.firstIndex(where: { $0.sourceTerm.caseInsensitiveCompare(source) == .orderedSame }) {
            glossary[existingIndex].targetTerm = target
        } else {
            glossary.append(TranslationGlossaryEntry(sourceTerm: source, targetTerm: target))
        }
        newGlossarySource = ""
        newGlossaryTarget = ""
    }

    func removeGlossaryEntry(id: String) {
        glossary.removeAll { $0.id == id }
    }

    func clearConnectionTestMessage() {
        testToken = UUID()
        isTestingConnection = false
        connectionFeedback = nil
    }

    func invalidateModelSource() {
        clearConnectionTestMessage()
        catalog.reset()
        importFeedback = nil
    }

    func updateLLMProviderKind(_ kind: LLMProviderKind) {
        guard kind != llmProviderKind else { return }
        let trimmedBaseURL = llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldResetBaseURL = trimmedBaseURL.isEmpty
            || LLMProviderKind.allCases.contains { $0.defaultBaseURL == trimmedBaseURL }
        llmProviderKind = kind
        if !kind.supportsCustomAPIProtocol {
            llmAPIProtocol = .providerDefault
        } else if kind == .localOpenAI && llmAPIProtocol == .providerDefault {
            llmAPIProtocol = .openAIChatCompletions
        }
        if shouldResetBaseURL {
            llmBaseURL = kind.defaultBaseURL
        }
    }

    func clearMicrosoftAPIKey() {
        clearConnectionTestMessage()
        microsoftAPIKey = ""
        pendingClearMicrosoftAPIKey = true
    }

    func undoClearMicrosoftAPIKey() {
        clearConnectionTestMessage()
        pendingClearMicrosoftAPIKey = false
    }

    func save() async {
        guard !isSaving, !isLoading, loadError == nil else { return }
        isSaving = true
        defer { isSaving = false }
        invalidateModelSource()
        errorMessage = nil
        statusMessage = nil
        do {
            let settings = try await saveTranslationSettingsUseCase.execute(
                serviceKind: serviceKind,
                targetLanguage: targetLanguage,
                microsoftEndpointURL: microsoftEndpointURL,
                microsoftRegion: microsoftRegion,
                microsoftAPIKey: microsoftAPIKey,
                clearMicrosoftAPIKey: pendingClearMicrosoftAPIKey,
                llmProviderKind: llmProviderKind,
                llmBaseURL: llmBaseURL,
                llmModelName: llmModelName,
                llmAPIKey: llmAPIKey,
                llmTemperature: llmTemperature,
                glossary: glossary,
                enableOCRFallback: enableOCRFallback,
                llmAPIProtocol: llmAPIProtocol
            )
            apply(settings)
            statusMessage = "翻译设置已保存。"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func testBuiltInServiceConnection() async {
        guard !Task.isCancelled, serviceKind != .llm, !isTestingConnection, !isSaving else {
            return
        }
        let token = UUID()
        testToken = token
        isTestingConnection = true
        connectionFeedback = nil
        defer { if token == testToken { isTestingConnection = false } }

        do {
            let startedAt = ContinuousClock.now
            let result: TranslationResult
            if serviceKind == .microsoft, let testMicrosoftTranslationUseCase {
                let sampleText = targetLanguage.lowercased().hasPrefix("en")
                    ? "你好，世界。"
                    : "Attention is all you need."
                let typedKey = microsoftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedKey: String?
                if !typedKey.isEmpty {
                    resolvedKey = typedKey
                } else if pendingClearMicrosoftAPIKey {
                    resolvedKey = nil
                } else {
                    let storedSettings = try await loadTranslationSettingsUseCase.execute()
                    guard !Task.isCancelled, token == testToken else { return }
                    resolvedKey = ServiceEndpoint.matches(storedSettings.microsoftEndpointURL, microsoftEndpointURL,
                                                         fallback: TranslationSettings.defaultMicrosoftEndpointURL)
                        ? loadTranslationSettingsUseCase.readMicrosoftAPIKey(for: storedSettings)?.trimmingCharacters(in: .whitespacesAndNewlines)
                        : nil
                }
                result = try await testMicrosoftTranslationUseCase.execute(
                    text: sampleText,
                    targetLanguage: targetLanguage,
                    endpointURL: microsoftEndpointURL,
                    region: microsoftRegion,
                    apiKey: resolvedKey
                )
            } else if serviceKind == .google, let testGoogleTranslationUseCase {
                let sampleText = targetLanguage.lowercased().hasPrefix("en")
                    ? "你好，世界。"
                    : "Attention is all you need."
                result = try await testGoogleTranslationUseCase.execute(
                    text: sampleText,
                    targetLanguage: targetLanguage
                )
            } else if let translateSelectionUseCase {
                let sampleText = targetLanguage.lowercased().hasPrefix("en")
                    ? "你好，世界。"
                    : "Attention is all you need."
                result = try await translateSelectionUseCase.execute(
                    selection: PDFSelectionContext(
                        paperID: "",
                        attachmentID: nil,
                        selectedText: sampleText,
                        pageRange: 0...0,
                        rendererKind: .pdfKit
                    ),
                    targetLanguage: targetLanguage,
                    serviceKindOverride: serviceKind
                )
            } else {
                return
            }
            guard !Task.isCancelled, token == testToken else { return }
            let elapsed = startedAt.duration(to: .now)
            let latencyMs = max(
                1,
                Int(elapsed.components.seconds) * 1_000 + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
            )
            connectionFeedback = .success("连接成功 · \(result.translatedText) · \(latencyMs) ms")
        } catch {
            guard !Task.isCancelled, token == testToken else { return }
            connectionFeedback = .failure("连接失败，\(error.localizedDescription)")
        }
    }

    /// 专用端点只允许使用该端点的翻译密钥。拉取列表时不能借用对话模型的凭据。
    private func dedicatedAPIKey() -> String {
        let typed = llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        guard hasStoredAPIKey, let savedSettings else { return "" }
        return loadTranslationSettingsUseCase.readLLMAPIKey(for: savedSettings) ?? ""
    }

    func fetchRemoteModels() async {
        guard !isSaving, !isLoading, let listRemoteModelsUseCase else { return }
        await catalog.load(
            using: listRemoteModelsUseCase, provider: llmProviderKind,
            baseURL: llmBaseURL, apiKey: dedicatedAPIKey()
        )
    }

    func testConnection() async {
        guard !Task.isCancelled, let testModelConnectionUseCase, !isTestingConnection, !isSaving else { return }
        catalog.clearFeedback()
        let token = UUID()
        testToken = token
        isTestingConnection = true
        connectionFeedback = nil
        defer { if token == testToken { isTestingConnection = false } }

        do {
            let result: LLMConnectionTestResult
            if usesChatModel {
                let profile = try await loadModelProfilesUseCase?.translationFallback(preferences: loadChatPreferencesUseCase)
                guard !Task.isCancelled, token == testToken else { return }
                fallbackProfile = profile
                guard let profile, let loadModelProfilesUseCase else {
                    throw AppError.validation("请先配置对话模型，或填写翻译模型名称。")
                }
                result = try await testModelConnectionUseCase.execute(
                    providerKind: profile.providerKind, apiProtocol: profile.effectiveAPIProtocol,
                    baseURL: profile.effectiveBaseURL, modelName: profile.modelName,
                    apiKey: loadModelProfilesUseCase.readAPIKey(for: profile) ?? ""
                )
            } else {
                let resolvedProtocol = (llmAPIProtocol == .providerDefault && llmProviderKind == .localOpenAI)
                    ? .openAIChatCompletions : llmAPIProtocol
                result = try await testModelConnectionUseCase.execute(
                    providerKind: llmProviderKind, apiProtocol: resolvedProtocol,
                    baseURL: llmBaseURL, modelName: llmModelName, apiKey: dedicatedAPIKey()
                )
            }
            guard !Task.isCancelled, token == testToken else { return }
            connectionFeedback = .success("连接成功 · \(result.modelName) · \(result.latencyMilliseconds) ms")
        } catch {
            guard !Task.isCancelled, token == testToken else { return }
            connectionFeedback = .failure("连接失败，\(error.localizedDescription)")
        }
    }
}
