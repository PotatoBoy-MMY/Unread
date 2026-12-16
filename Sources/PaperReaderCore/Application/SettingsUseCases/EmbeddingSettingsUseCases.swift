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

    public func execute() async throws -> (settings: EmbeddingSettings, hasSavedAPIKey: Bool) {
        let settings = try await repository.load()
        let resolvedRef = resolvedAPIKeyRef(
            for: settings.providerKind,
            fallbackRef: settings.apiKeyRef,
            storedProviderKind: settings.providerKind
        )
        var effectiveSettings = settings
        effectiveSettings.apiKeyRef = resolvedRef
        return (effectiveSettings, resolvedRef != nil)
    }

    public func apiKeyExists(
        for providerKind: EmbeddingProviderKind,
        fallbackRef: String?,
        storedProviderKind: EmbeddingProviderKind
    ) -> Bool {
        resolvedAPIKeyRef(
            for: providerKind,
            fallbackRef: fallbackRef,
            storedProviderKind: storedProviderKind
        ) != nil
    }

    public func resolvedAPIKeyRef(
        for providerKind: EmbeddingProviderKind,
        fallbackRef: String?,
        storedProviderKind: EmbeddingProviderKind
    ) -> String? {
        guard providerKind != .localHashing else {
            return nil
        }
        let slot = Self.accountSlot(for: providerKind)
        if (try? keychainService.secretExists(service: KeychainConstants.embeddingService, account: slot)) == true {
            return slot
        }
        if providerKind == storedProviderKind,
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

        let slot = LoadEmbeddingSettingsUseCase.accountSlot(for: updated.providerKind)
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if updated.providerKind == .localHashing {
            if clearAPIKey, let existingRef = existing.apiKeyRef {
                try? keychainService.deleteSecret(service: KeychainConstants.embeddingService, account: existingRef)
            }
            updated.apiKeyRef = nil
        } else if clearAPIKey {
            try? keychainService.deleteSecret(service: KeychainConstants.embeddingService, account: slot)
            if updated.providerKind == existing.providerKind, let existingRef = existing.apiKeyRef {
                try? keychainService.deleteSecret(service: KeychainConstants.embeddingService, account: existingRef)
            }
            updated.apiKeyRef = nil
        } else if !trimmedKey.isEmpty {
            try keychainService.saveSecret(trimmedKey, service: KeychainConstants.embeddingService, account: slot)
            updated.apiKeyRef = slot
        } else if (try? keychainService.secretExists(service: KeychainConstants.embeddingService, account: slot)) == true {
            updated.apiKeyRef = slot
        } else if updated.providerKind == existing.providerKind,
                  let existingRef = existing.apiKeyRef,
                  (try? keychainService.secretExists(service: KeychainConstants.embeddingService, account: existingRef)) == true {
            updated.apiKeyRef = existingRef
        } else {
            updated.apiKeyRef = nil
        }

        try await repository.save(updated)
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
