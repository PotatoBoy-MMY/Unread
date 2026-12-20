//
//  ModelProfileUseCases.swift
//  PaperReaderCore
//
//  作用：提供本地 LLM 模型档案的读取、保存、设默认、删除、连通性测试与远端可用模型拉取用例。
//  运行：由 AppContainer 装配，供设置页与聊天模型选择器调用。
//  输入：用户配置的 Provider、协议、地址、模型名、采样参数、多模态/思考开关与可选 API Key。
//  输出：ModelProfile、连接测试结果或可用模型 ID 列表。
//  注意事项：当使用 .localOpenAI 或本机回环地址时允许空 API Key；切换默认模型会自动取消旧默认标记，删除默认模型时会自动顺位指定新默认。
//

import Foundation

public struct LoadModelProfilesUseCase: Sendable {
    private let repository: ModelProfileRepository
    private let keychainService: KeychainService

    public init(repository: ModelProfileRepository, keychainService: KeychainService) {
        self.repository = repository
        self.keychainService = keychainService
    }

    public func execute() async throws -> [ModelProfile] {
        try await repository.list()
    }

    public func chatEnabledProfiles() async throws -> [ModelProfile] {
        try await repository.chatEnabledProfiles()
    }

    /// 专用翻译模型留空时，遵循阅读器的选择顺序。读取失败的偏好不应阻止使用默认档案。
    func translationFallback(preferences: LoadChatPreferencesUseCase?) async throws -> ModelProfile? {
        if let id = try? await preferences?.execute().lastModelProfileID,
           let recent = try await repository.find(id: id),
           !recent.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return recent
        }
        if let profile = try await repository.defaultProfile(),
           !profile.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return profile
        }
        return try await repository.list().first { !$0.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func apiKeyExists(for profile: ModelProfile) -> Bool {
        guard let apiKeyRef = profile.apiKeyRef else {
            return false
        }
        return (try? keychainService.secretExists(service: KeychainConstants.service, account: apiKeyRef)) == true
    }

    public func readAPIKey(for profile: ModelProfile) -> String? {
        guard let apiKeyRef = profile.apiKeyRef else {
            return nil
        }
        return try? keychainService.readSecret(service: KeychainConstants.service, account: apiKeyRef)
    }
}

public struct SaveModelProfileUseCase: Sendable {
    private let repository: ModelProfileRepository
    private let keychainService: KeychainService

    public init(repository: ModelProfileRepository, keychainService: KeychainService) {
        self.repository = repository
        self.keychainService = keychainService
    }

    public func execute(
        existingID: String?,
        providerKind: LLMProviderKind,
        baseURL: String?,
        modelName: String,
        apiKey: String?,
        contextWindowTokens: Int? = nil,
        allowsThinking: Bool = true,
        isEnabledInChat: Bool = true,
        apiProtocol: LLMAPIProtocol = .providerDefault,
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        isDefault: Bool? = nil,
        supportsVision: Bool = false,
        overrideSamplingParameters: Bool = false
    ) async throws -> ModelProfile {
        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            throw AppError.validation("模型名称不能为空。")
        }

        let id = existingID ?? UUID().uuidString
        let existing: ModelProfile?
        if let existingID {
            guard let stored = try await repository.find(id: existingID) else {
                throw AppError.notFound("该模型档案已删除，请重新选择。")
            }
            existing = stored
        } else {
            existing = nil
        }
        let profiles = try await repository.list()

        if let contextWindowTokens, contextWindowTokens < ModelProfile.minimumContextWindowTokens {
            throw AppError.validation("上下文窗口不能小于 \(ModelProfile.minimumContextWindowTokens) tokens。")
        }
        let maximumContextWindowTokens = min(
            ModelProfile.maximumContextWindowTokens,
            providerKind.maximumContextWindowTokens(modelName: trimmedModel)
        )
        if let contextWindowTokens, contextWindowTokens > maximumContextWindowTokens {
            throw AppError.validation("上下文窗口不能大于 \(maximumContextWindowTokens) tokens。")
        }
        let rawContextWindowTokens = overrideSamplingParameters
            ? contextWindowTokens
            : (contextWindowTokens ?? existing?.contextWindowTokens)
        let normalizedContextWindowTokens = rawContextWindowTokens
            .map { min($0, maximumContextWindowTokens) }

        let normalizedBaseURL = baseURL?.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil
        let effectiveBaseURL = normalizedBaseURL ?? providerKind.defaultBaseURL
        let requiresAPIKey = (providerKind != .localOpenAI) && !LLMProviderKind.isLocalHostURL(effectiveBaseURL)

        let apiKeyRef: String?
        let reuse = existing?.matchesEndpoint(provider: providerKind, address: normalizedBaseURL) == true
        if let apiKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty {
            // 保存档案成功前，正在使用的档案仍然只能读到原凭据。
            let account = "model-profile-\(existing?.apiKeyRef == nil ? id : UUID().uuidString)"
            try keychainService.saveSecret(apiKey, service: KeychainConstants.service, account: account)
            apiKeyRef = account
        } else if reuse, let stored = existing?.apiKeyRef,
                  try keychainService.secretExists(service: KeychainConstants.service, account: stored) {
            apiKeyRef = stored
        } else if !requiresAPIKey {
            apiKeyRef = nil
        } else {
            throw AppError.validation(existing != nil && !reuse ? "服务商或接口地址已变更，请填写对应的 API 密钥。" : "API key 不能为空。")
        }

        let now = Date()
        let resolvedIsDefault = isDefault ?? existing?.isDefault ?? !profiles.contains(where: \.isDefault)

        let resolvedTemperature: Double? = ModelProfile.defaultTemperature
        let resolvedMaxTokens: Int? = nil
        _ = allowsThinking
        _ = isEnabledInChat
        _ = temperature
        _ = maxTokens

        let profile = ModelProfile(
            id: id,
            displayName: "\(providerKind.displayName) · \(trimmedModel)",
            providerKind: providerKind,
            baseURL: normalizedBaseURL,
            modelName: trimmedModel,
            apiKeyRef: apiKeyRef,
            temperature: resolvedTemperature,
            maxTokens: resolvedMaxTokens,
            contextWindowTokens: normalizedContextWindowTokens,
            isDefault: resolvedIsDefault,
            allowsThinking: true,
            isEnabledInChat: true,
            supportsVision: supportsVision,
            apiProtocol: apiProtocol,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now
        )
        do {
            try await repository.upsert(profile)
        } catch {
            if let apiKeyRef, apiKeyRef != existing?.apiKeyRef {
                try? keychainService.deleteSecret(service: KeychainConstants.service, account: apiKeyRef)
            }
            throw error
        }
        if let previous = existing?.apiKeyRef, previous != apiKeyRef, previous.hasPrefix("model-profile-"),
           !profiles.contains(where: { $0.id != id && $0.apiKeyRef == previous }) {
            try? keychainService.deleteSecret(service: KeychainConstants.service, account: previous)
        }
        return profile
    }
}

public struct SetDefaultModelProfileUseCase: Sendable {
    private let repository: ModelProfileRepository

    public init(repository: ModelProfileRepository) {
        self.repository = repository
    }

    public func execute(id: String) async throws {
        guard var profile = try await repository.find(id: id) else {
            throw AppError.notFound("未找到要设为默认的模型档案。")
        }
        guard !profile.isDefault else { return }
        profile.isDefault = true
        profile.updatedAt = Date()
        try await repository.upsert(profile)
    }
}

public struct DeleteModelProfileUseCase: Sendable {
    private let repository: ModelProfileRepository
    private let keychainService: KeychainService

    public init(repository: ModelProfileRepository, keychainService: KeychainService) {
        self.repository = repository
        self.keychainService = keychainService
    }

    public func execute(id: String) async throws {
        let deletedProfile = try await repository.find(id: id)
        try await repository.delete(id: id)
        let remaining = try await repository.list()
        if let apiKeyRef = deletedProfile?.apiKeyRef, !remaining.contains(where: { $0.apiKeyRef == apiKeyRef }) {
            try? keychainService.deleteSecret(service: KeychainConstants.service, account: apiKeyRef)
        }
        if deletedProfile?.isDefault == true {
            if !remaining.contains(where: \.isDefault),
               var replacement = remaining.first(where: \.isEnabledInChat) ?? remaining.first {
                replacement.isDefault = true
                replacement.updatedAt = Date()
                try await repository.upsert(replacement)
            }
        }
    }
}

public struct TestModelConnectionUseCase: Sendable {
    private let discoveryService: LLMModelDiscoveryService

    public init(discoveryService: LLMModelDiscoveryService) {
        self.discoveryService = discoveryService
    }

    public func execute(
        providerKind: LLMProviderKind,
        apiProtocol: LLMAPIProtocol,
        baseURL: String,
        modelName: String,
        apiKey: String
    ) async throws -> LLMConnectionTestResult {
        try await discoveryService.testConnection(
            providerKind: providerKind,
            apiProtocol: apiProtocol,
            baseURL: baseURL,
            modelName: modelName,
            apiKey: apiKey
        )
    }
}

public struct ListRemoteModelsUseCase: Sendable {
    private let discoveryService: LLMModelDiscoveryService

    public init(discoveryService: LLMModelDiscoveryService) {
        self.discoveryService = discoveryService
    }

    public func execute(
        providerKind: LLMProviderKind,
        baseURL: String,
        apiKey: String
    ) async throws -> [String] {
        try await discoveryService.listModels(
            providerKind: providerKind,
            baseURL: baseURL,
            apiKey: apiKey
        )
    }
}

private extension String {
    var emptyAsNil: String? {
        isEmpty ? nil : self
    }
}
