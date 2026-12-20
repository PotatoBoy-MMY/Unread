//
//  ImportTranslationLLMConfigUseCase.swift
//  PaperReaderCore
//
//  作用：将「本地 API 与模型」中的已有模型档案一键导入为划词与全文翻译配置（并同步密钥）。
//  运行：由 TranslationSettingsViewModel 在点击「从模型档案导入…」后执行。
//  输入：目标 ModelProfile 对象。
//  输出：保存后的 TranslationSettings 实体。
//  注意事项：模型端点和翻译端点 Keychain 分槽保存；本地无密钥端点会自动兼容留空。
//

import Foundation

/// 把「本地 API 与模型」里已配置的模型档案导入为翻译配置。
///
/// 动机：翻译与聊天用的是两套 Keychain 账号，用户不应该为了翻译再输一遍密钥。
/// 这里读取档案的 Base URL / 模型名，并把密钥复制到翻译专用账号下。
public struct ImportTranslationLLMConfigUseCase: Sendable {
    private let modelProfileRepository: ModelProfileRepository
    private let keychainService: KeychainService
    private let saveTranslationSettingsUseCase: SaveTranslationSettingsUseCase

    public init(
        modelProfileRepository: ModelProfileRepository,
        keychainService: KeychainService,
        saveTranslationSettingsUseCase: SaveTranslationSettingsUseCase
    ) {
        self.modelProfileRepository = modelProfileRepository
        self.keychainService = keychainService
        self.saveTranslationSettingsUseCase = saveTranslationSettingsUseCase
    }

    /// 可用于翻译的候选档案（只要求模型名非空）。
    public func candidates() async throws -> [ModelProfile] {
        try await modelProfileRepository.list()
            .filter { !$0.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func execute(
        profileID: String,
        serviceKind: TranslationServiceKind,
        targetLanguage: String
    ) async throws -> TranslationSettings {
        guard let profile = try await modelProfileRepository.find(id: profileID) else {
            throw AppError.notFound("未找到指定的模型档案。")
        }

        var apiKey: String?
        if let apiKeyRef = profile.apiKeyRef,
           let stored = try keychainService.readSecret(service: KeychainConstants.service, account: apiKeyRef),
           !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            apiKey = stored
        }

        return try await saveTranslationSettingsUseCase.execute(
            serviceKind: serviceKind,
            targetLanguage: targetLanguage,
            llmProviderKind: profile.providerKind,
            llmBaseURL: profile.baseURL ?? "",
            llmModelName: profile.modelName,
            llmAPIKey: apiKey,
            llmTemperature: profile.temperature,
            llmAPIProtocol: profile.apiProtocol,
            retainExistingLLMKey: false
        )
    }
}
