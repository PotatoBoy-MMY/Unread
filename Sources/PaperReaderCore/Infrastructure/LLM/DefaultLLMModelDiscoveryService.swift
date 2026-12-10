//
//  DefaultLLMModelDiscoveryService.swift
//  PaperReaderCore
//
//  作用：实现 LLMModelDiscoveryService，对用户配置的本地/远程模型端点执行连通性测试与远端模型列表拉取。
//  运行：由 TestModelConnectionUseCase 与 ListRemoteModelsUseCase 调用。
//  输入：服务商类型、接口协议、Base URL、模型名及可选 API Key。
//  输出：LLMConnectionTestResult（耗时、响应预览）或排序去重后的可用模型名称数组。
//  注意事项：仅请求用户配置的端点地址；本地/localOpenAI 服务允许空密钥并兼容 Ollama /api/tags 与 OpenAI /models。
//

import Foundation

public struct DefaultLLMModelDiscoveryService: LLMModelDiscoveryService {
    private let urlSession: URLSession

    public init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
    }

    public func testConnection(
        providerKind: LLMProviderKind,
        apiProtocol: LLMAPIProtocol,
        baseURL: String,
        modelName: String,
        apiKey: String
    ) async throws -> LLMConnectionTestResult {
        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBaseURL = trimmedBaseURL.isEmpty ? providerKind.defaultBaseURL : trimmedBaseURL
        let validatedURL = try LLMProviderSafety.validatedBaseURL(from: effectiveBaseURL)

        let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            throw AppError.validation("请先填写模型名称后再测试连接。")
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let requiresKey = providerKind != .localOpenAI && !LLMProviderKind.isLocalHostURL(effectiveBaseURL)
        if requiresKey && trimmedKey.isEmpty {
            throw AppError.validation("该服务商需要填写 API 密钥后才能测试连接。")
        }

        let effectiveProtocol: LLMAPIProtocol
        if apiProtocol == .providerDefault {
            effectiveProtocol = providerKind == .localOpenAI ? .openAIChatCompletions : .providerDefault
        } else {
            effectiveProtocol = apiProtocol
        }

        let provider = LLMProviderFactory.makeProvider(
            kind: providerKind,
            apiProtocol: effectiveProtocol,
            baseURL: validatedURL,
            apiKey: trimmedKey,
            urlSession: urlSession
        )

        let startedAt = Date()
        let response = try await provider.complete(request: LLMRequest(
            model: trimmedModel,
            messages: [LLMMessage(role: .user, content: "Reply with OK.")],
            temperature: nil,
            maxTokens: 32,
            stream: false
        ))
        let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
        let preview = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
        return LLMConnectionTestResult(
            modelName: response.rawModel ?? trimmedModel,
            latencyMilliseconds: elapsedMs,
            previewText: String(preview.prefix(120))
        )
    }

    public func listModels(
        providerKind: LLMProviderKind,
        baseURL: String,
        apiKey: String
    ) async throws -> [String] {
        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBaseURL = trimmedBaseURL.isEmpty ? providerKind.defaultBaseURL : trimmedBaseURL
        let validatedURL = try LLMProviderSafety.validatedBaseURL(from: effectiveBaseURL)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let requiresKey = providerKind != .localOpenAI && !LLMProviderKind.isLocalHostURL(effectiveBaseURL)
        if requiresKey && trimmedKey.isEmpty {
            throw AppError.validation("请先填写 API 密钥后再拉取模型列表。")
        }

        switch providerKind {
        case .gemini:
            return try await fetchGeminiModels(baseURL: validatedURL, apiKey: trimmedKey)
        case .anthropic:
            return try await fetchAnthropicModels(baseURL: validatedURL, apiKey: trimmedKey)
        case .localOpenAI:
            if let openAIModels = try? await fetchOpenAICompatibleModels(baseURL: validatedURL, apiKey: trimmedKey),
               !openAIModels.isEmpty {
                return openAIModels
            }
            if let ollamaModels = try? await fetchOllamaModels(baseURL: validatedURL),
               !ollamaModels.isEmpty {
                return ollamaModels
            }
            return try await fetchOpenAICompatibleModels(baseURL: validatedURL, apiKey: trimmedKey)
        case .openAI, .deepSeek, .qwen, .glm, .kimi, .mimo, .miniMax:
            return try await fetchOpenAICompatibleModels(baseURL: validatedURL, apiKey: trimmedKey)
        }
    }

    private func fetchOpenAICompatibleModels(baseURL: URL, apiKey: String) async throws -> [String] {
        let endpoint = openAIModelsURL(from: baseURL)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await urlSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.llm("拉取模型列表失败：无效的网络响应。")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                try? JSONDecoder().decode(DiscoveryErrorWrapper.self, from: data).error.message
            }
        }
        let decoded = try JSONDecoder().decode(OpenAIModelListResponse.self, from: data)
        return normalizedUnique(decoded.data.map(\.id))
    }

    private func fetchOllamaModels(baseURL: URL) async throws -> [String] {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return []
        }
        let cleanedPath = components.path.replacingOccurrences(of: "/v1", with: "")
        components.path = (cleanedPath.hasSuffix("/") ? String(cleanedPath.dropLast()) : cleanedPath) + "/api/tags"
        guard let endpoint = components.url else {
            return []
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 15

        let (data, response) = try await urlSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            return []
        }
        let decoded = try JSONDecoder().decode(OllamaTagsResponse.self, from: data)
        return normalizedUnique(decoded.models.map(\.name))
    }

    private func fetchAnthropicModels(baseURL: URL, apiKey: String) async throws -> [String] {
        let normalizedPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpoint: URL
        if normalizedPath.hasSuffix("models") {
            endpoint = baseURL
        } else if normalizedPath.hasSuffix("v1") {
            endpoint = baseURL.appendingPathComponent("models")
        } else {
            endpoint = baseURL.appendingPathComponent("v1").appendingPathComponent("models")
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        }
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let (data, response) = try await urlSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.llm("拉取 Anthropic 模型列表失败：无效响应。")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                try? JSONDecoder().decode(DiscoveryErrorWrapper.self, from: data).error.message
            }
        }
        let decoded = try JSONDecoder().decode(OpenAIModelListResponse.self, from: data)
        return normalizedUnique(decoded.data.map(\.id))
    }

    private func fetchGeminiModels(baseURL: URL, apiKey: String) async throws -> [String] {
        let normalizedPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpoint: URL
        if normalizedPath.hasSuffix("models") {
            endpoint = baseURL
        } else {
            endpoint = baseURL.appendingPathComponent("models")
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        }

        let (data, response) = try await urlSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.llm("拉取 Gemini 模型列表失败：无效响应。")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                try? JSONDecoder().decode(DiscoveryErrorWrapper.self, from: data).error.message
            }
        }
        let decoded = try JSONDecoder().decode(GeminiModelListResponse.self, from: data)
        let stripped = decoded.models.map { item in
            item.name.hasPrefix("models/") ? String(item.name.dropFirst("models/".count)) : item.name
        }
        return normalizedUnique(stripped)
    }

    private func openAIModelsURL(from baseURL: URL) -> URL {
        let normalizedPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalizedPath.hasSuffix("models") {
            return baseURL
        }
        if normalizedPath.isEmpty {
            return baseURL.appendingPathComponent("v1").appendingPathComponent("models")
        }
        return baseURL.appendingPathComponent("models")
    }

    private func normalizedUnique(_ items: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for raw in items {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else {
                continue
            }
            result.append(trimmed)
        }
        return result.sorted()
    }
}

private struct OpenAIModelListResponse: Decodable {
    let data: [OpenAIModelItem]
}

private struct OpenAIModelItem: Decodable {
    let id: String
}

private struct OllamaTagsResponse: Decodable {
    let models: [OllamaModelItem]
}

private struct OllamaModelItem: Decodable {
    let name: String
}

private struct GeminiModelListResponse: Decodable {
    let models: [GeminiModelItem]
}

private struct GeminiModelItem: Decodable {
    let name: String
}

private struct DiscoveryErrorWrapper: Decodable {
    let error: DiscoveryErrorBody
}

private struct DiscoveryErrorBody: Decodable {
    let message: String
}
