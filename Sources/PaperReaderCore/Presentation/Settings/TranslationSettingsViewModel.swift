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
    @Published var serviceKind: TranslationServiceKind = .google
    @Published var targetLanguage = "zh-Hans"

    // MARK: 微软翻译可选 Azure 配置
    @Published var microsoftEndpointURL = ""
    @Published var microsoftRegion = ""
    @Published var microsoftAPIKey = ""
    @Published private(set) var hasStoredMicrosoftAPIKey = false
    @Published private(set) var pendingClearMicrosoftAPIKey = false

    // MARK: LLM 翻译配置（全文翻译与划词翻译共用）
    @Published var llmProviderKind: LLMProviderKind = .openAI
    @Published var llmAPIProtocol: LLMAPIProtocol = .providerDefault
    @Published var llmBaseURL = ""
    @Published var llmModelName = ""
    @Published var llmAPIKey = ""
    @Published var llmTemperature: Double = 0.2
    @Published var glossary: [TranslationGlossaryEntry] = []
    @Published var enableOCRFallback = true
    @Published var newGlossarySource = ""
    @Published var newGlossaryTarget = ""
    @Published private(set) var hasStoredAPIKey = false
    @Published private(set) var modelProfileCandidates: [ModelProfile] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isTestingConnection = false
    @Published private(set) var connectionTestMessage: String?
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
        engineManager: PDFTranslationEngineManager? = nil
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
            .sink { [weak self] message in
                guard let self else { return }
                self.engineLastErrorMessage = message
                if let message, !manager.isAutomaticPreparation {
                    self.errorMessage = message
                }
            }
            .store(in: &cancellables)
    }

    deinit {
        prepareTask?.cancel()
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let settings = try await loadTranslationSettingsUseCase.execute()
            serviceKind = settings.serviceKind
            targetLanguage = settings.targetLanguage
            microsoftEndpointURL = settings.microsoftEndpointURL ?? ""
            microsoftRegion = settings.microsoftRegion ?? ""
            microsoftAPIKey = ""
            hasStoredMicrosoftAPIKey = loadTranslationSettingsUseCase.microsoftAPIKeyExists(for: settings)
            pendingClearMicrosoftAPIKey = false
            llmProviderKind = settings.llmProviderKind
            llmAPIProtocol = settings.llmAPIProtocol
            llmBaseURL = settings.llmBaseURL ?? ""
            llmModelName = settings.llmModelName
            llmTemperature = settings.llmTemperature ?? 0.2
            glossary = settings.glossary
            enableOCRFallback = settings.enableOCRFallback
            hasStoredAPIKey = loadTranslationSettingsUseCase.llmAPIKeyExists(for: settings)
        } catch {
            errorMessage = error.localizedDescription
        }

        if let engineManager {
            await engineManager.refreshStatus()
            engineStatus = engineManager.status
        } else {
            engineStatus = await loadEngineStatusUseCase.execute()
        }
        await loadModelProfileCandidates()
    }

    private func loadModelProfileCandidates() async {
        do {
            modelProfileCandidates = try await importLLMConfigUseCase.candidates()
        } catch {
            modelProfileCandidates = []
        }
    }

    /// 用「本地 API 与模型」里已配置的档案填充翻译配置，并把密钥复制到翻译账号。
    func applyModelProfile(_ profile: ModelProfile) async {
        do {
            let settings = try await importLLMConfigUseCase.execute(
                profileID: profile.id,
                serviceKind: .llm,
                targetLanguage: targetLanguage
            )
            serviceKind = settings.serviceKind
            llmProviderKind = settings.llmProviderKind
            llmAPIProtocol = settings.llmAPIProtocol
            llmBaseURL = settings.llmBaseURL ?? ""
            llmModelName = settings.llmModelName
            llmTemperature = settings.llmTemperature ?? 0.2
            llmAPIKey = ""
            hasStoredAPIKey = loadTranslationSettingsUseCase.llmAPIKeyExists(for: settings)
            statusMessage = "已从「\(profile.effectiveDisplayName)」导入翻译配置。"
        } catch {
            errorMessage = error.localizedDescription
        }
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
                    self.errorMessage = error.localizedDescription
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
            errorMessage = "请同时填写原文术语与对应译文。"
            return
        }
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
        connectionTestMessage = nil
    }

    func updateLLMProviderKind(_ kind: LLMProviderKind) {
        let trimmedBaseURL = llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldResetBaseURL = trimmedBaseURL.isEmpty
            || LLMProviderKind.allCases.contains { $0.defaultBaseURL == trimmedBaseURL }
        llmProviderKind = kind
        if !kind.supportsCustomAPIProtocol {
            llmAPIProtocol = .providerDefault
        } else if kind == .localOpenAI && llmAPIProtocol == .providerDefault {
            llmAPIProtocol = .openAIChatCompletions
        }
        connectionTestMessage = nil
        if shouldResetBaseURL {
            llmBaseURL = kind.defaultBaseURL
        }
    }

    func clearMicrosoftAPIKey() {
        microsoftAPIKey = ""
        hasStoredMicrosoftAPIKey = false
        pendingClearMicrosoftAPIKey = true
        connectionTestMessage = nil
        statusMessage = "已标记清除 Azure 密钥（点击「保存翻译设置」后生效，将切回免密钥模式）。"
    }

    func save() async {
        errorMessage = nil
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
            serviceKind = settings.serviceKind
            targetLanguage = settings.targetLanguage
            microsoftEndpointURL = settings.microsoftEndpointURL ?? ""
            microsoftRegion = settings.microsoftRegion ?? ""
            microsoftAPIKey = ""
            hasStoredMicrosoftAPIKey = loadTranslationSettingsUseCase.microsoftAPIKeyExists(for: settings)
            pendingClearMicrosoftAPIKey = false
            llmProviderKind = settings.llmProviderKind
            llmAPIProtocol = settings.llmAPIProtocol
            llmBaseURL = settings.llmBaseURL ?? ""
            llmModelName = settings.llmModelName
            llmTemperature = settings.llmTemperature ?? 0.2
            llmAPIKey = ""
            glossary = settings.glossary
            enableOCRFallback = settings.enableOCRFallback
            hasStoredAPIKey = loadTranslationSettingsUseCase.llmAPIKeyExists(for: settings)
            statusMessage = "翻译设置已保存。"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func testBuiltInServiceConnection() async {
        guard serviceKind != .llm else {
            return
        }
        isTestingConnection = true
        connectionTestMessage = nil
        defer { isTestingConnection = false }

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
                    resolvedKey = loadTranslationSettingsUseCase.readMicrosoftAPIKey(for: storedSettings)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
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
            let elapsed = startedAt.duration(to: .now)
            let latencyMs = max(
                1,
                Int(elapsed.components.seconds) * 1_000 + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
            )
            connectionTestMessage = "连接成功 · \(result.translatedText) · \(latencyMs) ms"
            statusMessage = connectionTestMessage
        } catch {
            connectionTestMessage = "连接失败：\(error.localizedDescription)"
            errorMessage = error.localizedDescription
        }
    }

    func testConnection() async {
        guard let testModelConnectionUseCase else {
            return
        }
        isTestingConnection = true
        connectionTestMessage = nil
        defer { isTestingConnection = false }

        do {
            let typedKey = llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedKey: String
            if !typedKey.isEmpty {
                resolvedKey = typedKey
            } else {
                let storedSettings = try await loadTranslationSettingsUseCase.execute()
                resolvedKey = loadTranslationSettingsUseCase.readLLMAPIKey(for: storedSettings)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            let resolvedProtocol = (llmAPIProtocol == .providerDefault && llmProviderKind == .localOpenAI)
                ? .openAIChatCompletions
                : llmAPIProtocol
            let result = try await testModelConnectionUseCase.execute(
                providerKind: llmProviderKind,
                apiProtocol: resolvedProtocol,
                baseURL: llmBaseURL,
                modelName: llmModelName,
                apiKey: resolvedKey
            )
            connectionTestMessage = "连接成功 · \(result.modelName) · \(result.latencyMilliseconds) ms"
            statusMessage = connectionTestMessage
        } catch {
            connectionTestMessage = "连接失败：\(error.localizedDescription)"
            errorMessage = error.localizedDescription
        }
    }
}
