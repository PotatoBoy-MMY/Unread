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

    public func execute() async throws -> (settings: EmbeddingSettings, hasSavedAPIKey: Bool) {
        let settings = try await repository.load()
        let hasKey: Bool
        if let ref = settings.apiKeyRef {
            hasKey = (try? keychainService.secretExists(service: KeychainConstants.embeddingService, account: ref)) ?? false
        } else {
            hasKey = false
        }
        return (settings, hasKey)
    }
}

public struct SaveEmbeddingSettingsUseCase: Sendable {
    private let repository: EmbeddingSettingsRepository
    private let keychainService: KeychainService

    public init(repository: EmbeddingSettingsRepository, keychainService: KeychainService) {
        self.repository = repository
        self.keychainService = keychainService
    }

    public func execute(settings: EmbeddingSettings, apiKey: String?) async throws -> EmbeddingSettings {
        var updated = settings
        updated.updatedAt = Date()

        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if updated.providerKind == .localHashing {
            if let existingRef = updated.apiKeyRef {
                try? keychainService.deleteSecret(service: KeychainConstants.embeddingService, account: existingRef)
            }
            updated.apiKeyRef = nil
        } else if !trimmedKey.isEmpty {
            let ref = updated.apiKeyRef ?? "embedding-\(UUID().uuidString)"
            try keychainService.saveSecret(trimmedKey, service: KeychainConstants.embeddingService, account: ref)
            updated.apiKeyRef = ref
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
