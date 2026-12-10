//
//  LLMProviderFactory.swift
//  PaperReaderCore
//
//  作用：根据服务商类型与接口协议创建具体的 LLMProvider 实例。
//  运行：被 DefaultLLMGateway、ModelProfileTranslationProvider、LLMTranslationProvider 及模型发现服务调用。
//  输入：LLMProviderKind、LLMAPIProtocol、合法化的 Base URL、API Key 与 URLSession。
//  输出：遵守 LLMProvider 协议的具体推理客户端。
//  注意事项：.openAI 支持在 Responses API 与 Chat Completions 之间切换；.localOpenAI 默认走 Chat Completions 并允许无密钥本地端点。
//

import Foundation

enum LLMProviderFactory {
    static func makeProvider(
        kind: LLMProviderKind,
        apiProtocol: LLMAPIProtocol = .providerDefault,
        baseURL: URL,
        apiKey: String,
        urlSession: URLSession
    ) -> LLMProvider {
        switch kind {
        case .openAI:
            if apiProtocol == .openAIChatCompletions {
                return ChatCompletionsLLMProvider(
                    baseURL: baseURL,
                    apiKey: apiKey,
                    providerName: "OpenAI",
                    dialect: .standard,
                    urlSession: urlSession
                )
            }
            return OpenAILLMProvider(baseURL: baseURL, apiKey: apiKey, urlSession: urlSession)
        case .anthropic:
            return AnthropicLLMProvider(baseURL: baseURL, apiKey: apiKey, urlSession: urlSession)
        case .deepSeek:
            return DeepSeekLLMProvider(baseURL: baseURL, apiKey: apiKey, urlSession: urlSession)
        case .gemini:
            return GeminiLLMProvider(baseURL: baseURL, apiKey: apiKey, urlSession: urlSession)
        case .qwen:
            return QwenLLMProvider(baseURL: baseURL, apiKey: apiKey, urlSession: urlSession)
        case .glm:
            return GLMLLMProvider(baseURL: baseURL, apiKey: apiKey, urlSession: urlSession)
        case .kimi:
            return KimiLLMProvider(baseURL: baseURL, apiKey: apiKey, urlSession: urlSession)
        case .mimo:
            return MiMoLLMProvider(baseURL: baseURL, apiKey: apiKey, urlSession: urlSession)
        case .miniMax:
            return MiniMaxLLMProvider(baseURL: baseURL, apiKey: apiKey, urlSession: urlSession)
        case .localOpenAI:
            if apiProtocol == .openAIResponses {
                return OpenAILLMProvider(baseURL: baseURL, apiKey: apiKey, urlSession: urlSession)
            }
            return ChatCompletionsLLMProvider(
                baseURL: baseURL,
                apiKey: apiKey,
                providerName: LLMProviderKind.localOpenAI.displayName,
                dialect: .standard,
                urlSession: urlSession
            )
        }
    }
}
