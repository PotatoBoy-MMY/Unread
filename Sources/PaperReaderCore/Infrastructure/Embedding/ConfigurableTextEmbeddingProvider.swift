//
//  ConfigurableTextEmbeddingProvider.swift
//  PaperReaderCore
//
//  作用：提供可切换的文本向量嵌入实现，支持本地离线哈希、OpenAI 兼容 /embeddings 接口及 Google Gemini embedContent 接口。
//  运行：根据 EmbeddingSettingsRepository 当前配置自动路由向量请求，远程失败或缺少密钥时安全回退至离线哈希向量并如实上报实际模型身份。
//  输入：待向量化的文本数组。
//  输出：与输入等长且已归一化的 TextEmbedding 数组，以及对应的 TextEmbeddingIdentity。
//  注意事项：远程嵌入向量需配合 KeychainConstants.embeddingService 密钥；回退行为返回 localFallback 身份以防止混用不同维度索引。
//

import Foundation

public struct ConfigurableTextEmbeddingProvider: TextEmbeddingProvider {
    private let settingsRepository: EmbeddingSettingsRepository
    private let keychainService: KeychainService
    private let localFallback: LocalHashingTextEmbeddingProvider
    private let urlSession: URLSession

    public init(
        settingsRepository: EmbeddingSettingsRepository,
        keychainService: KeychainService,
        localFallback: LocalHashingTextEmbeddingProvider = LocalHashingTextEmbeddingProvider(),
        urlSession: URLSession = .shared
    ) {
        self.settingsRepository = settingsRepository
        self.keychainService = keychainService
        self.localFallback = localFallback
        self.urlSession = urlSession
    }

    public var providerID: String { "configurable-embedding" }
    public var modelID: String { "active-embedding" }
    public var version: String { "v1" }

    public func activeIdentity() async -> TextEmbeddingIdentity {
        let settings = (try? await settingsRepository.load()) ?? .default
        return identity(for: settings)
    }

    public func embeddings(for texts: [String]) async throws -> [TextEmbedding] {
        try await embeddingsWithIdentity(for: texts).embeddings
    }

    public func embeddingsWithIdentity(for texts: [String]) async throws -> (identity: TextEmbeddingIdentity, embeddings: [TextEmbedding]) {
        guard !texts.isEmpty else {
            return (await activeIdentity(), [])
        }
        let settings = (try? await settingsRepository.load()) ?? .default
        switch settings.providerKind {
        case .localHashing:
            return (localIdentity, try await localFallback.embeddings(for: texts))

        case .openAICompatible:
            do {
                let vectors = try await fetchOpenAIEmbeddings(texts: texts, settings: settings)
                try Task.checkCancellation()
                return (identity(for: settings), vectors)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                return (localIdentity, try await localFallback.embeddings(for: texts))
            }

        case .gemini:
            do {
                let vectors = try await fetchGeminiEmbeddings(texts: texts, settings: settings)
                try Task.checkCancellation()
                return (identity(for: settings), vectors)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                return (localIdentity, try await localFallback.embeddings(for: texts))
            }
        }
    }

    private var localIdentity: TextEmbeddingIdentity {
        TextEmbeddingIdentity(
            providerID: localFallback.providerID,
            modelID: localFallback.modelID,
            version: localFallback.version
        )
    }

    private func identity(for settings: EmbeddingSettings) -> TextEmbeddingIdentity {
        switch settings.providerKind {
        case .localHashing:
            return localIdentity
        case .openAICompatible, .gemini:
            let trimmedModel = settings.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveModel = trimmedModel.isEmpty ? settings.providerKind.defaultModelName : trimmedModel
            let dimSuffix = settings.dimensions.map { "-d\($0)" } ?? ""
            let origin = ServiceEndpoint.identifier(settings.baseURL, fallback: settings.providerKind.defaultBaseURL)
            let serverSuffix = ServiceEndpoint.matches(settings.baseURL, nil, fallback: settings.providerKind.defaultBaseURL)
                ? "" : origin.map { "-\($0)" } ?? ""
            return TextEmbeddingIdentity(
                providerID: settings.providerKind.rawValue,
                modelID: effectiveModel,
                version: "v1\(dimSuffix)\(serverSuffix)"
            )
        }
    }

    public func testConnection(settings: EmbeddingSettings, apiKeyOverride: String?) async throws -> Int {
        var settings = settings
        if let ref = settings.apiKeyRef, ref != LoadEmbeddingSettingsUseCase.accountSlot(for: settings.providerKind, baseURL: settings.baseURL) {
            let stored = try await settingsRepository.load()
            if stored.apiKeyRef != ref || stored.providerKind != settings.providerKind ||
                !ServiceEndpoint.matches(stored.baseURL, settings.baseURL, fallback: settings.providerKind.defaultBaseURL) {
                settings.apiKeyRef = nil
            }
        }
        let testTexts = ["PaperReader embedding connectivity probe."]
        let result: [TextEmbedding]
        switch settings.providerKind {
        case .localHashing:
            result = try await localFallback.embeddings(for: testTexts)
        case .openAICompatible:
            result = try await fetchOpenAIEmbeddings(texts: testTexts, settings: settings, apiKeyOverride: apiKeyOverride)
        case .gemini:
            result = try await fetchGeminiEmbeddings(texts: testTexts, settings: settings, apiKeyOverride: apiKeyOverride)
        }
        guard let first = result.first, !first.values.isEmpty else {
            throw AppError.validation("嵌入服务未返回有效向量。")
        }
        return first.values.count
    }

    private func resolvedAPIKey(for settings: EmbeddingSettings, override: String?) throws -> String {
        if let override = override?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return override
        }
        if let ref = settings.apiKeyRef,
           let secret = try keychainService.readSecret(service: KeychainConstants.embeddingService, account: ref),
           !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return secret
        }
        if LLMProviderKind.isLocalHostURL(settings.baseURL) {
            return ""
        }
        throw AppError.validation("未配置向量模型 API Key。")
    }

    private func fetchOpenAIEmbeddings(
        texts: [String],
        settings: EmbeddingSettings,
        apiKeyOverride: String? = nil
    ) async throws -> [TextEmbedding] {
        let baseString = (settings.baseURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? settings.baseURL!.trimmingCharacters(in: .whitespacesAndNewlines)
            : (EmbeddingProviderKind.openAICompatible.defaultBaseURL ?? "https://api.openai.com/v1")
        let normalizedBase = baseString.hasSuffix("/") ? String(baseString.dropLast()) : baseString
        let endpointString = normalizedBase.hasSuffix("/embeddings") ? normalizedBase : "\(normalizedBase)/embeddings"
        guard let url = URL(string: endpointString) else {
            throw AppError.validation("无效的 OpenAI Embedding URL。")
        }

        let apiKey = try resolvedAPIKey(for: settings, override: apiKeyOverride)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        struct OpenAIEmbeddingRequest: Encodable {
            let model: String
            let input: [String]
            let dimensions: Int?
        }
        struct OpenAIEmbeddingResponse: Decodable {
            struct Item: Decodable {
                let index: Int
                let embedding: [Double]
            }
            let data: [Item]
        }

        let modelName = settings.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = OpenAIEmbeddingRequest(
            model: modelName.isEmpty ? EmbeddingProviderKind.openAICompatible.defaultModelName : modelName,
            input: texts,
            dimensions: settings.dimensions
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AppError.llm("Embedding 请求失败：\(body.prefix(200))")
        }
        let decoded = try JSONDecoder().decode(OpenAIEmbeddingResponse.self, from: data)
        let ordered = decoded.data.sorted { $0.index < $1.index }
        guard ordered.count == texts.count else {
            throw AppError.llm("Embedding 返回数量与输入不一致。")
        }
        return ordered.map { TextEmbedding(values: $0.embedding).normalized }
    }

    private func fetchGeminiEmbeddings(
        texts: [String],
        settings: EmbeddingSettings,
        apiKeyOverride: String? = nil
    ) async throws -> [TextEmbedding] {
        let baseString = (settings.baseURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? settings.baseURL!.trimmingCharacters(in: .whitespacesAndNewlines)
            : (EmbeddingProviderKind.gemini.defaultBaseURL ?? "https://generativelanguage.googleapis.com/v1beta")
        let normalizedBase = baseString.hasSuffix("/") ? String(baseString.dropLast()) : baseString
        let rawModel = settings.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = rawModel.isEmpty ? EmbeddingProviderKind.gemini.defaultModelName : rawModel
        let modelPath = model.hasPrefix("models/") ? model : "models/\(model)"
        guard let url = URL(string: "\(normalizedBase)/\(modelPath):batchEmbedContents") else {
            throw AppError.validation("无效的 Gemini Embedding URL。")
        }

        let apiKey = try resolvedAPIKey(for: settings, override: apiKeyOverride)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        }

        struct GeminiBatchRequest: Encodable {
            struct SingleRequest: Encodable {
                struct Content: Encodable {
                    struct Part: Encodable { let text: String }
                    let parts: [Part]
                }
                let model: String
                let content: Content
                let outputDimensionality: Int?
            }
            let requests: [SingleRequest]
        }
        struct GeminiBatchResponse: Decodable {
            struct Item: Decodable { let values: [Double] }
            let embeddings: [Item]
        }

        let reqItems = texts.map {
            GeminiBatchRequest.SingleRequest(
                model: modelPath,
                content: .init(parts: [.init(text: $0)]),
                outputDimensionality: settings.dimensions
            )
        }
        request.httpBody = try JSONEncoder().encode(GeminiBatchRequest(requests: reqItems))

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AppError.llm("Gemini Embedding 请求失败：\(body.prefix(200))")
        }
        let decoded = try JSONDecoder().decode(GeminiBatchResponse.self, from: data)
        guard decoded.embeddings.count == texts.count else {
            throw AppError.llm("Gemini Embedding 返回数量与输入不一致。")
        }
        return decoded.embeddings.map { TextEmbedding(values: $0.values).normalized }
    }
}
