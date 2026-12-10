//
//  DefaultTranslationProvider.swift
//  PaperReaderCore
//
//  作用：按「设置 → 翻译」或单次覆盖参数将划词翻译请求路由到谷歌翻译、微软翻译或 LLM Provider。
//  运行：由 TranslateSelectionUseCase 调用。
//  输入：TranslationRequest 与持久化的 TranslationSettings。
//  输出：路由后的 TranslationResult。
//  注意事项：遵循已保存的目标语言设置，支持单次请求级 serviceKindOverride。
//

import Foundation

public struct DefaultTranslationProvider: TranslationProvider {
    private let settingsRepository: TranslationSettingsRepository
    private let googleProvider: TranslationProvider
    private let microsoftProvider: TranslationProvider
    private let llmProvider: TranslationProvider

    public init(
        settingsRepository: TranslationSettingsRepository,
        googleProvider: TranslationProvider,
        microsoftProvider: TranslationProvider = MicrosoftTranslationProvider(),
        llmProvider: TranslationProvider
    ) {
        self.settingsRepository = settingsRepository
        self.googleProvider = googleProvider
        self.microsoftProvider = microsoftProvider
        self.llmProvider = llmProvider
    }

    public func translate(request: TranslationRequest) async throws -> TranslationResult {
        let settings = try await settingsRepository.load()
        let effectiveRequest = TranslationRequest(
            text: request.text,
            sourceLanguage: request.sourceLanguage,
            targetLanguage: settings.targetLanguage,
            serviceKindOverride: nil,
            paperID: request.paperID,
            attachmentID: request.attachmentID,
            pageRange: request.pageRange
        )

        switch request.serviceKindOverride ?? settings.serviceKind {
        case .google:
            return try await googleProvider.translate(request: effectiveRequest)
        case .microsoft:
            return try await microsoftProvider.translate(request: effectiveRequest)
        case .llm:
            return try await llmProvider.translate(request: effectiveRequest)
        }
    }
}
