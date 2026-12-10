//
//  DefaultLLMGateway.swift
//  PaperReaderCore
//
//  作用：实现 LLMGateway，统一读取用户选定或最近对话使用的本地模型配置与 Keychain 密钥，并发起客户端直连推理。
//  运行：由 AppContainer 注入至对话、摘要、技能生成与项目问答等 UseCase。
//  输入：LLMGatewayRequest（消息上下文、工具、模型配置 ID、思考开关、推理强度）。
//  输出：LLMResponse 或 LLMStream。
//  注意事项：当模型为 .localOpenAI 或本地回环地址时允许无 API Key 调用；温度统一固定为 0.2，输出长度保持无限。
//

import Foundation

public struct DefaultLLMGateway: LLMGateway {
    public static let missingAPIConfigurationMessage = "请前往设置api后对话"

    private let modelProfileRepository: ModelProfileRepository
    private let keychainService: KeychainService
    private let chatPreferencesRepository: ChatPreferencesRepository?
    private let urlSession: URLSession

    public init(
        modelProfileRepository: ModelProfileRepository,
        keychainService: KeychainService,
        chatPreferencesRepository: ChatPreferencesRepository? = nil,
        urlSession: URLSession = .shared
    ) {
        self.modelProfileRepository = modelProfileRepository
        self.keychainService = keychainService
        self.chatPreferencesRepository = chatPreferencesRepository
        self.urlSession = urlSession
    }

    public func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        let profile = try await selectedProfile(id: request.modelProfileID)
        guard let profile,
              let resolvedAPIKey = try resolvedAPIKey(for: profile) else {
            return missingConfigurationResponse()
        }

        let baseURL = try LLMProviderSafety.validatedBaseURL(from: profile.effectiveBaseURL)
        let provider = LLMProviderFactory.makeProvider(
            kind: profile.providerKind,
            apiProtocol: profile.effectiveAPIProtocol,
            baseURL: baseURL,
            apiKey: resolvedAPIKey,
            urlSession: urlSession
        )
        return try await provider.complete(request: LLMRequest(
            model: profile.modelName,
            messages: request.context.messages,
            temperature: ModelProfile.defaultTemperature,
            maxTokens: nil,
            stream: false,
            responseFormat: request.responseFormat,
            contextRefs: request.context.contextRefs,
            thinkingMode: request.thinkingEnabled ? .enabled : .disabled,
            thinkingEffort: request.thinkingEnabled ? (request.thinkingEffort ?? .defaultEffort) : nil,
            tools: request.tools
        ))
    }

    public func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        let profile = try await selectedProfile(id: request.modelProfileID)
        guard let profile,
              let resolvedAPIKey = try resolvedAPIKey(for: profile) else {
            return missingConfigurationStream()
        }

        let baseURL = try LLMProviderSafety.validatedBaseURL(from: profile.effectiveBaseURL)
        let provider = LLMProviderFactory.makeProvider(
            kind: profile.providerKind,
            apiProtocol: profile.effectiveAPIProtocol,
            baseURL: baseURL,
            apiKey: resolvedAPIKey,
            urlSession: urlSession
        )
        return try await provider.stream(request: LLMRequest(
            model: profile.modelName,
            messages: request.context.messages,
            temperature: ModelProfile.defaultTemperature,
            maxTokens: nil,
            stream: true,
            responseFormat: request.responseFormat,
            contextRefs: request.context.contextRefs,
            thinkingMode: request.thinkingEnabled ? .enabled : .disabled,
            thinkingEffort: request.thinkingEnabled ? (request.thinkingEffort ?? .defaultEffort) : nil,
            tools: request.tools
        ))
    }

    private func resolvedAPIKey(for profile: ModelProfile) throws -> String? {
        guard !profile.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let storedKey: String
        if let apiKeyRef = profile.apiKeyRef,
           let secret = try keychainService.readSecret(service: KeychainConstants.service, account: apiKeyRef) {
            storedKey = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            storedKey = ""
        }
        if profile.requiresAPIKey && storedKey.isEmpty {
            return nil
        }
        return storedKey
    }

    private func selectedProfile(id: String?) async throws -> ModelProfile? {
        if let id, let matching = try await modelProfileRepository.find(id: id) {
            return matching
        }
        if let lastID = try? await chatPreferencesRepository?.load().lastModelProfileID,
           let preferred = try await modelProfileRepository.find(id: lastID) {
            return preferred
        }
        return try await modelProfileRepository.defaultProfile()
    }

    private func missingConfigurationResponse() -> LLMResponse {
        LLMResponse(
            content: Self.missingAPIConfigurationMessage,
            finishReason: "missing_api_configuration"
        )
    }

    private func missingConfigurationStream() -> LLMStream {
        let response = missingConfigurationResponse()
        return LLMStream { continuation in
            continuation.yield(.textDelta(response.content))
            continuation.yield(.completed(response))
            continuation.finish()
        }
    }
}
