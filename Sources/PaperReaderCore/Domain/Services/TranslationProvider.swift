//
//  TranslationProvider.swift
//  PaperReaderCore
//
//  作用：定义划词/文本翻译服务协议及微软翻译配置连通性测试协议。
//  运行：由 Infrastructure 层的 Google/Microsoft/LLM 翻译提供者实现，并由 Application 层用例调度。
//  输入：TranslationRequest 或微软可选 Azure 端点/区域/密钥测试参数。
//  输出：TranslationResult。
//  注意事项：保持 Domain 层纯粹性，不依赖 URLSession 或 Keychain 具体实现。
//

import Foundation

public protocol TranslationProvider: Sendable {
    func translate(request: TranslationRequest) async throws -> TranslationResult
}

public protocol MicrosoftTranslationTestingService: Sendable {
    func testTranslation(
        text: String,
        targetLanguage: String,
        endpointURL: String?,
        region: String?,
        apiKey: String?
    ) async throws -> TranslationResult
}
