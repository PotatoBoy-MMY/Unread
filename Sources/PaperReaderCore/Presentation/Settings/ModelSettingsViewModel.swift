//
//  ModelSettingsViewModel.swift
//  PaperReaderCore
//
//  作用：管理「本地 API 与模型」设置界面的列表状态、弹窗表单编辑、校验、连通性测试与远端模型自动拉取。
//  运行：由 ModelSettingsView 持有并绑定用户交互。
//  输入：用户在设置弹窗中填写的 Provider、协议、地址、模型名、上下文上限、视觉开关与 API 密钥。
//  输出：可观察状态（档案列表、弹窗显隐、连接测试反馈、远端可选模型列表、错误提示）。
//  注意事项：保存后清空明文 API 密钥输入框并立即通知对话面板刷新模型列表；本地/无鉴权端点允许空密钥；固定温度 0.2、输出无限且默认开启思考。
//

import Foundation

@MainActor
public final class ModelSettingsViewModel: ObservableObject {
    @Published public private(set) var profiles: [ModelProfile] = []
    @Published public var isEditorPresented = false
    @Published public var selectedProfileID: String?
    @Published public var providerKind: LLMProviderKind = .openAI {
        didSet {
            guard !isApplyingProfileToForm else {
                return
            }
            baseURL = providerKind.defaultBaseURL
            if !providerKind.supportsCustomAPIProtocol {
                apiProtocol = .providerDefault
            } else if providerKind == .localOpenAI && apiProtocol == .providerDefault {
                apiProtocol = .openAIChatCompletions
            }
            fetchedModels = []
            connectionTestMessage = nil
        }
    }
    @Published public var apiProtocol: LLMAPIProtocol = .providerDefault
    @Published public var baseURL = LLMProviderKind.openAI.defaultBaseURL
    @Published public var modelName = ""
    @Published public var apiKey = ""
    @Published public var contextWindowTokensText = ""
    @Published public var supportsVision = false
    @Published public private(set) var isLoading = false
    @Published public private(set) var isSaving = false
    @Published public private(set) var isDeleting = false
    @Published public private(set) var isTestingConnection = false
    @Published public private(set) var isFetchingModels = false
    @Published public private(set) var fetchedModels: [String] = []
    @Published public private(set) var connectionTestMessage: String?
    @Published public private(set) var statusMessage: String?
    @Published public var errorMessage: String?

    private let loadModelProfilesUseCase: LoadModelProfilesUseCase
    private let saveModelProfileUseCase: SaveModelProfileUseCase
    private let deleteModelProfileUseCase: DeleteModelProfileUseCase
    private let testModelConnectionUseCase: TestModelConnectionUseCase?
    private let listRemoteModelsUseCase: ListRemoteModelsUseCase?
    private var isApplyingProfileToForm = false

    public init(
        loadModelProfilesUseCase: LoadModelProfilesUseCase,
        saveModelProfileUseCase: SaveModelProfileUseCase,
        deleteModelProfileUseCase: DeleteModelProfileUseCase,
        testModelConnectionUseCase: TestModelConnectionUseCase? = nil,
        listRemoteModelsUseCase: ListRemoteModelsUseCase? = nil
    ) {
        self.loadModelProfilesUseCase = loadModelProfilesUseCase
        self.saveModelProfileUseCase = saveModelProfileUseCase
        self.deleteModelProfileUseCase = deleteModelProfileUseCase
        self.testModelConnectionUseCase = testModelConnectionUseCase
        self.listRemoteModelsUseCase = listRemoteModelsUseCase
    }

    public var configuredProfileCountText: String {
        "已配置 \(profiles.count) 个本地模型"
    }

    public var selectedProfile: ModelProfile? {
        guard let selectedProfileID else {
            return nil
        }
        return profiles.first { $0.id == selectedProfileID }
    }

    public var isEditingExistingProfile: Bool {
        selectedProfile != nil
    }

    public var requiresAPIKeyForCurrentForm: Bool {
        if providerKind == .localOpenAI {
            return false
        }
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveURL = trimmedURL.isEmpty ? providerKind.defaultBaseURL : trimmedURL
        return !LLMProviderKind.isLocalHostURL(effectiveURL)
    }

    public var apiKeyPlaceholder: String {
        if !requiresAPIKeyForCurrentForm {
            return "本地可留空"
        }
        return isEditingExistingProfile ? "留空沿用已有密钥" : "输入 API 密钥"
    }

    public var contextWindowHelpText: String {
        let minimum = ModelProfile.minimumContextWindowTokens / 1_000
        let maximum = providerKind.maximumContextWindowTokens(modelName: modelName) / 1_000
        return "范围 \(minimum)k-\(maximum)k tokens"
    }

    public func load() async {
        isLoading = true
        defer { isLoading = false }

        do {
            profiles = try await loadModelProfilesUseCase.execute()
            if isEditorPresented,
               let selectedProfileID,
               let selected = profiles.first(where: { $0.id == selectedProfileID }) {
                applyToForm(profile: selected)
            } else {
                applyToForm(profile: nil)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func startNewProfile() {
        errorMessage = nil
        applyToForm(profile: nil)
        isEditorPresented = true
    }

    public func edit(profileID: String) {
        guard let profile = profiles.first(where: { $0.id == profileID }) else {
            return
        }
        errorMessage = nil
        applyToForm(profile: profile)
        isEditorPresented = true
    }

    public func dismissEditor() {
        isEditorPresented = false
        errorMessage = nil
        connectionTestMessage = nil
        applyToForm(profile: nil)
    }

    public func handleEditorDismissed() {
        guard !isEditorPresented else {
            return
        }
        errorMessage = nil
        connectionTestMessage = nil
        applyToForm(profile: nil)
    }

    public func keyStatusText(for profile: ModelProfile) -> String {
        if loadModelProfilesUseCase.apiKeyExists(for: profile) {
            return "API 密钥已保存"
        }
        return profile.requiresAPIKey ? "缺少 API 密钥" : "无需密钥（本地）"
    }

    @discardableResult
    public func applyPastedAPIKey(_ raw: String) -> Bool {
        guard let sanitized = APIKeyPasteSanitizer.sanitizePastedText(raw) else {
            return false
        }
        apiKey = sanitized
        errorMessage = nil
        return true
    }

    public func save() async {
        guard !isSaving else {
            return
        }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        do {
            _ = try await saveModelProfileUseCase.execute(
                existingID: selectedProfile?.id,
                providerKind: providerKind,
                baseURL: baseURL,
                modelName: modelName,
                apiKey: apiKey,
                contextWindowTokens: try normalizedContextWindowTokens(),
                allowsThinking: true,
                isEnabledInChat: true,
                apiProtocol: providerKind.supportsCustomAPIProtocol ? apiProtocol : .providerDefault,
                temperature: ModelProfile.defaultTemperature,
                maxTokens: nil,
                isDefault: nil,
                supportsVision: supportsVision,
                overrideSamplingParameters: true
            )
            profiles = try await loadModelProfilesUseCase.execute()
            applyToForm(profile: nil)
            isEditorPresented = false
            statusMessage = "本地模型配置已保存。"
            NotificationCenter.default.post(name: .paperReaderModelProfilesDidChange, object: nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func testConnection() async {
        guard let testModelConnectionUseCase else {
            return
        }
        isTestingConnection = true
        errorMessage = nil
        connectionTestMessage = nil
        defer { isTestingConnection = false }

        do {
            let resolvedKey = resolveFormOrStoredAPIKey()
            let result = try await testModelConnectionUseCase.execute(
                providerKind: providerKind,
                apiProtocol: providerKind.supportsCustomAPIProtocol ? apiProtocol : .providerDefault,
                baseURL: baseURL,
                modelName: modelName,
                apiKey: resolvedKey
            )
            connectionTestMessage = "连接成功 · \(result.modelName) · \(result.latencyMilliseconds) ms"
            statusMessage = connectionTestMessage
        } catch {
            connectionTestMessage = "连接失败：\(error.localizedDescription)"
        }
    }

    public func fetchRemoteModels() async {
        guard let listRemoteModelsUseCase else {
            return
        }
        isFetchingModels = true
        errorMessage = nil
        defer { isFetchingModels = false }

        do {
            let resolvedKey = resolveFormOrStoredAPIKey()
            let models = try await listRemoteModelsUseCase.execute(
                providerKind: providerKind,
                baseURL: baseURL,
                apiKey: resolvedKey
            )
            fetchedModels = models
            if models.isEmpty {
                statusMessage = "远端未返回可选模型，请手动输入模型名。"
            } else {
                if modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    modelName = models[0]
                }
                statusMessage = "已拉取 \(models.count) 个可用模型。"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteProfile(id: String) async {
        isDeleting = true
        errorMessage = nil
        defer { isDeleting = false }

        do {
            try await deleteModelProfileUseCase.execute(id: id)
            profiles = try await loadModelProfilesUseCase.execute()
            if selectedProfileID == id {
                applyToForm(profile: nil)
                isEditorPresented = false
            }
            statusMessage = "本地模型配置已删除。"
            NotificationCenter.default.post(name: .paperReaderModelProfilesDidChange, object: nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteSelectedProfile() async {
        guard let selectedProfileID else {
            return
        }
        await deleteProfile(id: selectedProfileID)
    }

    private func resolveFormOrStoredAPIKey() -> String {
        let typed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty {
            return typed
        }
        if let selectedProfile,
           let stored = loadModelProfilesUseCase.readAPIKey(for: selectedProfile) {
            return stored.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private func normalizedContextWindowTokens() throws -> Int? {
        let trimmed = contextWindowTokensText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        guard let value = Int(trimmed), value > 0 else {
            throw AppError.validation("上下文窗口必须是正整数。")
        }
        return value
    }

    private func applyToForm(profile: ModelProfile?) {
        isApplyingProfileToForm = true
        defer { isApplyingProfileToForm = false }

        selectedProfileID = profile?.id
        providerKind = profile?.providerKind ?? .openAI
        apiProtocol = profile?.apiProtocol ?? (providerKind == .localOpenAI ? .openAIChatCompletions : .providerDefault)
        baseURL = profile?.baseURL ?? providerKind.defaultBaseURL
        modelName = profile?.modelName ?? ""
        apiKey = ""
        contextWindowTokensText = profile?.contextWindowTokens.map(String.init) ?? ""
        supportsVision = profile?.supportsVision ?? false
        fetchedModels = []
        connectionTestMessage = nil
    }
}
