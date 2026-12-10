//
//  ModelProfileTranslationProvider.swift
//  PaperReaderCore
//
//  作用：使用默认对话模型配置执行文本划词翻译（兼容需密钥或无密钥本地大模型端点，并支持注入专业术语表）。
//  运行：当翻译配置未单独指定翻译 LLM 模型时，由 PreferredLLMTranslationProvider 回退调用。
//  输入：TranslationRequest 与可选 TranslationSettingsRepository（读取术语表）。
//  输出：TranslationResult。
//  注意事项：本地 OpenAI 兼容端点且处于本机回环地址时允许空 API Key；会自动注入已保存的术语表约束。
//

import Foundation

public struct ModelProfileTranslationProvider: TranslationProvider {
    private let modelProfileRepository: ModelProfileRepository
    private let keychainService: KeychainService
    private let translationSettingsRepository: TranslationSettingsRepository?
    private let chatPreferencesRepository: ChatPreferencesRepository?
    private let urlSession: URLSession

    public init(
        modelProfileRepository: ModelProfileRepository,
        keychainService: KeychainService,
        translationSettingsRepository: TranslationSettingsRepository? = nil,
        chatPreferencesRepository: ChatPreferencesRepository? = nil,
        urlSession: URLSession = .shared
    ) {
        self.modelProfileRepository = modelProfileRepository
        self.keychainService = keychainService
        self.translationSettingsRepository = translationSettingsRepository
        self.chatPreferencesRepository = chatPreferencesRepository
        self.urlSession = urlSession
    }

    public func translate(request: TranslationRequest) async throws -> TranslationResult {
        let sourceText = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty else {
            throw AppError.validation("选中文本为空。")
        }

        guard let profile = try await resolvedTranslationProfile(),
              !profile.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError.validation("请先在本地 API 与模型设置中配置可用模型。")
        }
        let storedKey: String
        if let apiKeyRef = profile.apiKeyRef,
           let secret = try keychainService.readSecret(service: KeychainConstants.service, account: apiKeyRef) {
            storedKey = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            storedKey = ""
        }
        if profile.requiresAPIKey && storedKey.isEmpty {
            throw AppError.validation("请先在本地 API 与模型设置中配置可用模型。")
        }

        let glossary = (try? await translationSettingsRepository?.load().glossary) ?? []
        let baseURL = try LLMProviderSafety.validatedBaseURL(from: profile.effectiveBaseURL)
        let provider = LLMProviderFactory.makeProvider(
            kind: profile.providerKind,
            apiProtocol: profile.effectiveAPIProtocol,
            baseURL: baseURL,
            apiKey: storedKey,
            urlSession: urlSession
        )
        let response = try await provider.complete(request: LLMRequest(
            model: profile.modelName,
            messages: LLMTranslationProvider.messages(for: request, sourceText: sourceText, glossary: glossary),
            temperature: LLMTranslationProvider.recommendedTemperature(profile.temperature),
            maxTokens: LLMTranslationProvider.recommendedMaxTokens(for: sourceText, configuredMaxTokens: profile.maxTokens),
            stream: false,
            responseFormat: .jsonObject
        ))
        let payload = try TranslationPayloadDecoder.decode(
            content: response.content,
            fallbackTargetLanguage: request.targetLanguage
        )

        return TranslationResult(
            sourceText: sourceText,
            sourceLanguage: payload.sourceLanguage,
            targetLanguage: payload.targetLanguage,
            translatedText: payload.translatedText,
            glossary: payload.glossary,
            pageRange: request.pageRange,
            rawModel: response.rawModel
        )
    }

    private func resolvedTranslationProfile() async throws -> ModelProfile? {
        if let lastID = try? await chatPreferencesRepository?.load().lastModelProfileID,
           let preferred = try await modelProfileRepository.find(id: lastID) {
            return preferred
        }
        return try await modelProfileRepository.defaultProfile()
    }
}
