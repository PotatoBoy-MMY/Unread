//
//  TranslationSettingsUseCases.swift
//  PaperReaderCore
//
//  作用：读写用户的翻译配置档案及对应的 Keychain API 密钥。
//  运行：由翻译设置页与翻译执行服务调用。
//  输入：翻译服务类型、目标语言、微软 Azure 可选参数及 LLM 配置字段。
//  输出：TranslationSettings 领域配置实体及密钥状态/读取结果。
//  注意事项：API 密钥存储在翻译专属 Keychain 服务命名空间内，不落库；支持清除微软 Azure 密钥以回退免密钥模式。
//

import Foundation

public struct LoadTranslationSettingsUseCase: Sendable {
    private let repository: TranslationSettingsRepository
    private let keychainService: KeychainService?

    public init(repository: TranslationSettingsRepository, keychainService: KeychainService? = nil) {
        self.repository = repository
        self.keychainService = keychainService
    }

    public func execute() async throws -> TranslationSettings {
        try await repository.load()
    }

    public func llmAPIKeyExists(for settings: TranslationSettings) -> Bool {
        guard let keychainService,
              let apiKeyRef = settings.llmAPIKeyRef else {
            return false
        }
        return (try? keychainService.secretExists(service: KeychainConstants.translationService, account: apiKeyRef)) == true
    }

    public func readLLMAPIKey(for settings: TranslationSettings) -> String? {
        guard let keychainService,
              let apiKeyRef = settings.llmAPIKeyRef else {
            return nil
        }
        return try? keychainService.readSecret(service: KeychainConstants.translationService, account: apiKeyRef)
    }

    public func microsoftAPIKeyExists(for settings: TranslationSettings) -> Bool {
        guard let keychainService,
              let apiKeyRef = settings.microsoftAPIKeyRef else {
            return false
        }
        return (try? keychainService.secretExists(service: KeychainConstants.translationService, account: apiKeyRef)) == true
    }

    public func readMicrosoftAPIKey(for settings: TranslationSettings) -> String? {
        guard let keychainService,
              let apiKeyRef = settings.microsoftAPIKeyRef else {
            return nil
        }
        return try? keychainService.readSecret(service: KeychainConstants.translationService, account: apiKeyRef)
    }
}

public struct TestMicrosoftTranslationUseCase: Sendable {
    private let service: MicrosoftTranslationTestingService

    public init(service: MicrosoftTranslationTestingService) {
        self.service = service
    }

    public func execute(
        text: String,
        targetLanguage: String,
        endpointURL: String?,
        region: String?,
        apiKey: String?
    ) async throws -> TranslationResult {
        try await service.testTranslation(
            text: text,
            targetLanguage: targetLanguage,
            endpointURL: endpointURL,
            region: region,
            apiKey: apiKey
        )
    }
}

public struct TestGoogleTranslationUseCase: Sendable {
    private let provider: TranslationProvider

    public init(provider: TranslationProvider) {
        self.provider = provider
    }

    public func execute(text: String, targetLanguage: String) async throws -> TranslationResult {
        try await provider.translate(request: TranslationRequest(
            text: text,
            targetLanguage: targetLanguage
        ))
    }
}

public struct SaveTranslationSettingsUseCase: Sendable {
    private let repository: TranslationSettingsRepository
    private let keychainService: KeychainService?

    public init(repository: TranslationSettingsRepository, keychainService: KeychainService? = nil) {
        self.repository = repository
        self.keychainService = keychainService
    }

    public func execute(
        serviceKind: TranslationServiceKind,
        targetLanguage: String,
        microsoftEndpointURL: String? = nil,
        microsoftRegion: String? = nil,
        microsoftAPIKey: String? = nil,
        clearMicrosoftAPIKey: Bool = false,
        llmProviderKind: LLMProviderKind? = nil,
        llmBaseURL: String? = nil,
        llmModelName: String? = nil,
        llmAPIKey: String? = nil,
        llmTemperature: Double? = nil,
        llmMaxTokens: Int? = nil,
        glossary: [TranslationGlossaryEntry]? = nil,
        enableOCRFallback: Bool? = nil,
        llmAPIProtocol: LLMAPIProtocol? = nil,
        retainExistingLLMKey: Bool = true
    ) async throws -> TranslationSettings {
        let targetLanguage = targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetLanguage.isEmpty else {
            throw AppError.validation("目标语言不能为空。")
        }

        let existing = try await repository.load()
        let provider = llmProviderKind ?? existing.llmProviderKind
        let normalizedBase = llmBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil
        let address = llmBaseURL == nil && provider == existing.llmProviderKind ? existing.llmBaseURL : normalizedBase
        let msAddress = microsoftEndpointURL == nil ? existing.microsoftEndpointURL
            : microsoftEndpointURL?.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil
        var staged: [String] = []
        var committed = false
        defer {
            if !committed {
                for account in staged { try? keychainService?.deleteSecret(service: KeychainConstants.translationService, account: account) }
            }
        }
        let apiKeyRef: String?
        if let apiKey = llmAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty {
            guard let keychainService else {
                throw AppError.credential("Keychain 服务不可用。")
            }
            let account = existing.llmAPIKeyRef == nil ? "translation-llm-api-key" : "translation-llm-\(UUID().uuidString)"
            try keychainService.saveSecret(apiKey, service: KeychainConstants.translationService, account: account)
            staged.append(account)
            apiKeyRef = account
        } else {
            apiKeyRef = retainExistingLLMKey && existing.matchesLLMEndpoint(provider: provider, address: address)
                ? existing.llmAPIKeyRef : nil
        }

        let resolvedMicrosoftAPIKeyRef: String?
        if clearMicrosoftAPIKey {
            resolvedMicrosoftAPIKeyRef = nil
        } else if let msKey = microsoftAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines), !msKey.isEmpty {
            guard let keychainService else {
                throw AppError.credential("Keychain 服务不可用。")
            }
            let account = existing.microsoftAPIKeyRef == nil ? "translation-microsoft-api-key" : "translation-microsoft-\(UUID().uuidString)"
            try keychainService.saveSecret(msKey, service: KeychainConstants.translationService, account: account)
            staged.append(account)
            resolvedMicrosoftAPIKeyRef = account
        } else {
            resolvedMicrosoftAPIKeyRef = ServiceEndpoint.matches(
                existing.microsoftEndpointURL, msAddress, fallback: TranslationSettings.defaultMicrosoftEndpointURL
            ) ? existing.microsoftAPIKeyRef : nil
        }

        let normalizedMicrosoftRegion = microsoftRegion?.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil
        let settings = TranslationSettings(
            serviceKind: serviceKind,
            targetLanguage: targetLanguage,
            microsoftEndpointURL: msAddress,
            microsoftRegion: microsoftRegion == nil ? existing.microsoftRegion : normalizedMicrosoftRegion,
            microsoftAPIKeyRef: resolvedMicrosoftAPIKeyRef,
            llmProviderKind: provider,
            llmBaseURL: address,
            llmModelName: llmModelName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? existing.llmModelName,
            llmAPIKeyRef: apiKeyRef,
            llmTemperature: llmTemperature ?? existing.llmTemperature,
            llmMaxTokens: llmMaxTokens ?? existing.llmMaxTokens,
            glossary: glossary ?? existing.glossary,
            enableOCRFallback: enableOCRFallback ?? existing.enableOCRFallback,
            llmAPIProtocol: llmAPIProtocol ?? existing.llmAPIProtocol
        )
        try await repository.save(settings)
        committed = true
        if let old = existing.llmAPIKeyRef, old != settings.llmAPIKeyRef {
            try? keychainService?.deleteSecret(service: KeychainConstants.translationService, account: old)
        }
        if let old = existing.microsoftAPIKeyRef, old != settings.microsoftAPIKeyRef {
            try keychainService?.deleteSecret(service: KeychainConstants.translationService, account: old)
        }
        return settings
    }
}

private extension String {
    var emptyAsNil: String? {
        isEmpty ? nil : self
    }
}
