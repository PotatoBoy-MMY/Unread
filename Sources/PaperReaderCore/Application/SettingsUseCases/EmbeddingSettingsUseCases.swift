//
//  EmbeddingSettingsUseCases.swift
//  PaperReaderCore
//
//  作用：提供读取、保存与连通性测试语义向量（Embedding）配置的 Application 层用例。
//  运行：由 EmbeddingSettingsView 调用，隔离界面与 SQLite/Keychain/网络请求。
//  输入：EmbeddingSettings 配置实体及可选明文 API Key。
//  输出：当前配置、Keychain 存在状态及测试返回的向量维度。
//  注意事项：API Key 仅写入 KeychainConstants.embeddingService，不进入 SQLite。
//

import Foundation

public struct LoadEmbeddingSettingsUseCase: Sendable {
    private let repository: EmbeddingSettingsRepository
    private let keychainService: KeychainService

    public init(repository: EmbeddingSettingsRepository, keychainService: KeychainService) {
        self.repository = repository
        self.keychainService = keychainService
    }

    public static func accountSlot(for providerKind: EmbeddingProviderKind) -> String {
        "embedding-provider-\(providerKind.rawValue)"
    }

    static func accountSlot(for provider: EmbeddingProviderKind, baseURL: String?) -> String? {
        guard provider != .localHashing,
              let identity = ServiceEndpoint.identifier(baseURL, fallback: provider.defaultBaseURL) else { return nil }
        return "\(accountSlot(for: provider))-\(identity)"
    }

    public func execute() async throws -> (settings: EmbeddingSettings, hasSavedAPIKey: Bool) {
        let settings = try await repository.load()
        let resolvedRef = resolvedAPIKeyRef(
            for: settings.providerKind,
            fallbackRef: settings.apiKeyRef,
            storedProviderKind: settings.providerKind, baseURL: settings.baseURL, storedBaseURL: settings.baseURL
        )
        var effectiveSettings = settings
        effectiveSettings.apiKeyRef = resolvedRef
        return (effectiveSettings, resolvedRef != nil)
    }

    public func apiKeyExists(
        for providerKind: EmbeddingProviderKind,
        fallbackRef: String?,
        storedProviderKind: EmbeddingProviderKind,
        baseURL: String? = nil,
        storedBaseURL: String? = nil
    ) -> Bool {
        resolvedAPIKeyRef(
            for: providerKind,
            fallbackRef: fallbackRef,
            storedProviderKind: storedProviderKind, baseURL: baseURL, storedBaseURL: storedBaseURL
        ) != nil
    }

    public func resolvedAPIKeyRef(
        for providerKind: EmbeddingProviderKind,
        fallbackRef: String?,
        storedProviderKind: EmbeddingProviderKind,
        baseURL: String? = nil,
        storedBaseURL: String? = nil
    ) -> String? {
        guard let slot = Self.accountSlot(for: providerKind, baseURL: baseURL) else { return nil }
        if (try? keychainService.secretExists(service: KeychainConstants.embeddingService, account: slot)) == true {
            return slot
        }
        if providerKind == storedProviderKind,
           ServiceEndpoint.matches(baseURL, storedBaseURL, fallback: providerKind.defaultBaseURL),
           let fallbackRef,
           (try? keychainService.secretExists(service: KeychainConstants.embeddingService, account: fallbackRef)) == true {
            return fallbackRef
        }
        return nil
    }
}

public struct SaveEmbeddingSettingsUseCase: Sendable {
    private let repository: EmbeddingSettingsRepository
    private let keychainService: KeychainService

    public init(repository: EmbeddingSettingsRepository, keychainService: KeychainService) {
        self.repository = repository
        self.keychainService = keychainService
    }

    public func execute(
        settings: EmbeddingSettings,
        apiKey: String?,
        clearAPIKey: Bool = false
    ) async throws -> EmbeddingSettings {
        let existing = try await repository.load()
        var updated = settings
        updated.updatedAt = Date()

        let service = KeychainConstants.embeddingService
        var changedKey: (account: String, previous: String?, staged: String?)?
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if updated.providerKind == .localHashing {
            updated.apiKeyRef = nil
        } else if let slot = LoadEmbeddingSettingsUseCase.accountSlot(for: updated.providerKind, baseURL: updated.baseURL) {
            let loader = LoadEmbeddingSettingsUseCase(repository: repository, keychainService: keychainService)
            let saved = loader.resolvedAPIKeyRef(
                for: updated.providerKind, fallbackRef: existing.apiKeyRef,
                storedProviderKind: existing.providerKind, baseURL: updated.baseURL, storedBaseURL: existing.baseURL
            )
            if clearAPIKey {
                if let saved {
                    changedKey = (saved, try keychainService.readSecret(service: service, account: saved), nil)
                    try keychainService.deleteSecret(service: service, account: saved)
                }
                updated.apiKeyRef = nil
            } else if !trimmedKey.isEmpty {
                changedKey = (slot, try keychainService.readSecret(service: service, account: slot), trimmedKey)
                try keychainService.saveSecret(trimmedKey, service: service, account: slot)
                updated.apiKeyRef = slot
            } else {
                updated.apiKeyRef = saved
            }
        } else {
            throw AppError.validation("请输入有效的向量接口地址。")
        }

        do {
            try await repository.save(updated)
        } catch {
            if let change = changedKey,
               try keychainService.readSecret(service: service, account: change.account) == change.staged {
                if let previous = change.previous {
                    try keychainService.saveSecret(previous, service: service, account: change.account)
                } else {
                    try keychainService.deleteSecret(service: service, account: change.account)
                }
            }
            throw error
        }
        return updated
    }
}

public struct TestEmbeddingConnectionUseCase: Sendable {
    private let provider: ConfigurableTextEmbeddingProvider

    public init(provider: ConfigurableTextEmbeddingProvider) {
        self.provider = provider
    }

    public func execute(settings: EmbeddingSettings, apiKey: String?) async throws -> Int {
        try await provider.testConnection(settings: settings, apiKeyOverride: apiKey)
    }
}
