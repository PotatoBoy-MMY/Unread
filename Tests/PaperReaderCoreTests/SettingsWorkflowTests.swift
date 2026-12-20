import Foundation
@testable import PaperReaderCore

/// 不依赖 XCTest 的工作流检查，所有模型请求都在内存里完成。
@MainActor
enum SettingsWorkflowChecks {
    struct Failure: Error { let reason: String }

    private static func check(_ condition: Bool, _ reason: String) throws {
        if !condition { throw Failure(reason: reason) }
    }

    private actor Discovery: LLMModelDiscoveryService {
        struct Probe: Sendable {
            let model: String
            let address: String
            let apiProtocol: LLMAPIProtocol
            let key: String
        }

        private(set) var probe: Probe?
        private(set) var listKey: String?
        private(set) var pending: CheckedContinuation<[String], Never>?

        func testConnection(
            providerKind: LLMProviderKind, apiProtocol: LLMAPIProtocol, baseURL: String, modelName: String, apiKey: String
        ) async throws -> LLMConnectionTestResult {
            probe = Probe(model: modelName, address: baseURL, apiProtocol: apiProtocol, key: apiKey)
            if modelName == "unavailable" { throw AppError.validation("模型不可用") }
            return LLMConnectionTestResult(modelName: modelName, latencyMilliseconds: 42, previewText: "")
        }

        func listModels(providerKind: LLMProviderKind, baseURL: String, apiKey: String) async throws -> [String] {
            listKey = apiKey
            if baseURL.contains("slow.invalid") {
                return await withCheckedContinuation { pending = $0 }
            }
            if baseURL.contains("empty.invalid") { return [] }
            if baseURL.contains("error.invalid") { throw AppError.validation("列表不可用") }
            return ["alpha", "Beta-2", "beta-3"]
        }

        func finish() {
            pending?.resume(returning: ["stale"])
            pending = nil
        }
    }

    static func verify() async throws {
        let scratch = LocalFileStorageService(baseURL: FileManager.default.temporaryDirectory)
        let folder = UUID().uuidString
        defer { try? scratch.removeDirectory(relativePath: folder) }
        let storage = LocalFileStorageService(baseURL: try scratch.resolve(relativePath: folder))
        let app = try AppContainer.makeLive(storage: storage)
        defer { app.shutdown() }
        let discovery = Discovery()
        try await modelEditor(app, discovery)
        try await translation(app, discovery)
        try await embedding(app)
    }

    private static func modelEditor(_ app: AppContainer, _ discovery: Discovery) async throws {
        let vm = ModelSettingsViewModel(
            loadModelProfilesUseCase: app.loadModelProfilesUseCase,
            saveModelProfileUseCase: app.saveModelProfileUseCase,
            deleteModelProfileUseCase: app.deleteModelProfileUseCase,
            testModelConnectionUseCase: .init(discoveryService: discovery),
            listRemoteModelsUseCase: .init(discoveryService: discovery)
        )
        await vm.load()
        vm.startNewProfile()
        vm.providerKind = .localOpenAI
        await vm.fetchRemoteModels()
        try check(vm.modelName.isEmpty && vm.fetchedModels.count == 3, "拉取列表不能替用户选择模型")
        try check(SettingsModelCatalog.matches(vm.fetchedModels, search: "  bETa ") == ["Beta-2", "beta-3"], "模型搜索")
        try check(SettingsModelCatalog.matches(vm.fetchedModels, search: "  ") == vm.fetchedModels, "空搜索恢复全部")
        vm.modelName = "manual"
        await vm.fetchRemoteModels()
        try check(vm.modelName == "manual", "刷新覆盖了手填模型")
        vm.baseURL = "https://empty.invalid"
        await vm.fetchRemoteModels()
        try check(vm.fetchedModels.isEmpty && vm.catalog.feedback != nil, "空列表缺少手填反馈")
        vm.baseURL = "https://error.invalid"
        await vm.fetchRemoteModels()
        try check(vm.catalog.feedback == .failure("列表不可用") && vm.modelName == "manual", "失败后手填值丢失")
        vm.modelName = "other"
        try check(vm.catalog.feedback == nil, "手填模型后仍显示之前的列表错误")
        vm.baseURL = "https://slow.invalid"
        vm.apiKey = UUID().uuidString
        let request = Task { await vm.fetchRemoteModels() }
        for _ in 0..<100 {
            if await discovery.pending != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        try check(await discovery.pending != nil, "列表请求未开始")
        vm.dismissEditor()
        vm.startNewProfile()
        await discovery.finish()
        await request.value
        try check(vm.apiKey.isEmpty && vm.fetchedModels.isEmpty && !vm.isFetchingModels, "旧请求写入新表单")
        vm.dismissEditor()
    }

    private static func translation(_ app: AppContainer, _ discovery: Discovery) async throws {
        let chatKey = UUID().uuidString
        let translationKey = UUID().uuidString
        let first = try await app.saveModelProfileUseCase.execute(
            existingID: nil, providerKind: .localOpenAI, baseURL: nil, modelName: "first", apiKey: nil
        )
        let recent = try await app.saveModelProfileUseCase.execute(
            existingID: nil, providerKind: .openAI, baseURL: "https://chat.invalid",
            modelName: "recent", apiKey: chatKey, apiProtocol: .openAIResponses
        )
        try await app.saveChatPreferencesUseCase.execute(.init(lastModelProfileID: recent.id))
        let vm = TranslationSettingsViewModel(
            loadTranslationSettingsUseCase: app.loadTranslationSettingsUseCase,
            saveTranslationSettingsUseCase: app.saveTranslationSettingsUseCase,
            loadEngineStatusUseCase: app.loadPDFTranslationEngineStatusUseCase,
            prepareEngineUseCase: app.preparePDFTranslationEngineUseCase,
            importLLMConfigUseCase: app.importTranslationLLMConfigUseCase,
            testModelConnectionUseCase: .init(discoveryService: discovery),
            listRemoteModelsUseCase: .init(discoveryService: discovery),
            loadModelProfilesUseCase: app.loadModelProfilesUseCase,
            loadChatPreferencesUseCase: app.loadChatPreferencesUseCase
        )
        await vm.load()
        try check(!vm.hasUnsavedChanges && vm.fallbackProfile?.id == recent.id, "读取配置与最近使用的模型")
        vm.serviceKind = .llm
        vm.llmBaseURL = "https://translate.invalid"
        vm.llmAPIKey = translationKey
        await vm.testConnection()
        let fallback = await discovery.probe
        try check(fallback?.model == recent.modelName && fallback?.address == recent.effectiveBaseURL
                  && fallback?.apiProtocol == .openAIResponses && fallback?.key == chatKey, "回退测试应使用整套对话档案")
        await vm.fetchRemoteModels()
        try check(await discovery.listKey == translationKey, "翻译模型列表错误复用了对话密钥")
        try check(vm.usesChatModel && vm.catalog.models.count == 3, "获取列表意外关闭跟随对话")
        vm.llmModelName = "manual"
        try check(vm.connectionTestMessage == nil, "修改模型应立即清空旧结果")
        await vm.testConnection()
        let dedicated = await discovery.probe
        try check(dedicated?.model == "manual" && dedicated?.key == translationKey
                  && dedicated?.address == vm.llmBaseURL && vm.hasUnsavedChanges, "未保存的翻译配置没有用于测试")
        vm.microsoftAPIKey = UUID().uuidString
        await vm.save()
        try check(!vm.hasUnsavedChanges && vm.hasStoredAPIKey && vm.hasStoredMicrosoftAPIKey, "保存后仍有待提交状态")
        await vm.fetchRemoteModels()
        try check(await discovery.listKey == translationKey, "列表没有读取原翻译密钥")
        vm.llmBaseURL = "https://other.invalid"
        try check(vm.catalog.models.isEmpty && !vm.hasStoredAPIKey, "更换地址后沿用了旧列表或凭据")
        await vm.fetchRemoteModels()
        try check(await discovery.listKey == "", "更换地址后提交了旧密钥")
        vm.llmModelName = "unavailable"
        await vm.testConnection()
        try check(vm.errorMessage == nil && vm.connectionFeedback == .failure("连接失败，模型不可用"), "测试失败重复弹窗")

        vm.enableOCRFallback.toggle()
        vm.targetLanguage = "ja"
        vm.newGlossarySource = "Attention"
        vm.newGlossaryTarget = "注意力"
        vm.addGlossaryEntry()
        vm.clearMicrosoftAPIKey()
        await vm.applyModelProfile(recent)
        let saved = try await app.loadTranslationSettingsUseCase.execute()
        try check(saved.llmModelName == recent.modelName && saved.targetLanguage == "ja"
                  && saved.glossary.isEmpty && saved.enableOCRFallback != vm.enableOCRFallback, "立即应用的字段范围不正确")
        try check(vm.hasUnsavedChanges && vm.glossary.count == 1 && vm.pendingClearMicrosoftAPIKey, "导入丢失未保存修改")
        vm.undoClearMicrosoftAPIKey()
        try check(vm.hasStoredMicrosoftAPIKey, "撤销清除失败")
        await vm.save()
        try check(!vm.hasUnsavedChanges, "保存后状态未还原")
        vm.llmModelName = " "
        try await app.deleteModelProfileUseCase.execute(id: recent.id)
        await vm.testConnection()
        try check(vm.fallbackProfile?.id == first.id, "最近档案删除后应使用默认档案")
        let restored = await discovery.probe
        try check(restored?.key == "" && restored?.model == first.modelName, "本地对话模型不能借用翻译密钥")
        try await app.deleteModelProfileUseCase.execute(id: first.id)
        await vm.testConnection()
        try check(vm.connectionTestMessage?.contains("配置对话模型") == true, "没有可回退的模型时缺少反馈")
    }

    private static func embedding(_ app: AppContainer) async throws {
        let vm = EmbeddingSettingsViewModel(
            load: app.loadEmbeddingSettingsUseCase, save: app.saveEmbeddingSettingsUseCase, test: app.testEmbeddingConnectionUseCase
        )
        await vm.load()
        try check(!vm.hasUnsavedChanges, "向量初始状态应为已同步")
        vm.selectProvider(.openAICompatible)
        try check(vm.modelName == EmbeddingProviderKind.openAICompatible.defaultModelName, "向量服务商默认模型")
        vm.baseURL = "https://embedding.invalid"
        vm.apiKey = UUID().uuidString
        vm.modelName = "manual"
        vm.dimensionsText = "0"
        await vm.save()
        try check(vm.saveError != nil && vm.hasUnsavedChanges && !vm.apiKey.isEmpty, "维度无效时应保留表单")
        vm.selectProvider(.localHashing)
        await vm.testConnection()
        try check(vm.feedback?.text.contains("本地计算成功") == true, "隐藏的远程参数阻止了离线计算")
        vm.selectProvider(.gemini)
        try check(vm.feedback == nil && vm.apiKey.isEmpty && vm.modelName == EmbeddingProviderKind.gemini.defaultModelName,
                  "不同向量服务商共用了参数或测试结果")
        vm.selectProvider(.openAICompatible)
        try check(vm.baseURL == "https://embedding.invalid" && vm.modelName == "manual" && vm.apiKey.isEmpty,
                  "切回原服务商时应仅恢复非敏感字段")
        vm.dimensionsText = "768"
        vm.apiKey = UUID().uuidString
        await vm.save()
        try check(vm.didSave && !vm.hasUnsavedChanges && vm.hasSavedAPIKey && vm.apiKey.isEmpty, "向量模型保存反馈错误")
        vm.clearAPIKey()
        try check(vm.pendingClearAPIKey && !vm.hasSavedAPIKey && vm.hasUnsavedChanges, "向量密钥未标记待清除")
        let pending = try await app.loadEmbeddingSettingsUseCase.execute()
        try check(pending.hasSavedAPIKey, "点击清除时不应立即删除凭据")
        vm.undoClearAPIKey()
        try check(vm.hasSavedAPIKey && !vm.hasUnsavedChanges, "撤销后状态错误")
        vm.baseURL = "https://new.invalid"
        try check(!vm.hasSavedAPIKey, "跨服务地址复用了凭据")
        vm.baseURL = "https://embedding.invalid"
        vm.clearAPIKey()
        await vm.save()
        let cleared = try await app.loadEmbeddingSettingsUseCase.execute()
        try check(!cleared.hasSavedAPIKey && cleared.settings.dimensions == 768, "清除提交未生效或丢失维度")
    }
}

#if canImport(Testing)
import Testing

@MainActor
struct SettingsWorkflowTests {
    @Test func settingsInteractions() async throws {
        try await SettingsWorkflowChecks.verify()
    }
}
#endif
