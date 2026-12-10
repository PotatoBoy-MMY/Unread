//
//  EmbeddingSettings.swift
//  PaperReaderCore
//
//  作用：定义语义向量检索（RAG Embedding）服务配置实体与提供方类型（本地哈希、OpenAI 兼容接口、Gemini 接口）。
//  运行：由 EmbeddingSettingsRepository 持久化至 SQLite embedding_settings 表，由 ConfigurableTextEmbeddingProvider 读取。
//  输入：提供方类型、Base URL、模型名、Keychain 凭据引用与可选向量维度。
//  输出：Equatable、Codable 且 Sendable 的 EmbeddingSettings 配置模型。
//  注意事项：API Key 不存数据库，只存 KeychainService（service 为 KeychainConstants.embeddingService）。
//

import Foundation

public enum EmbeddingProviderKind: String, Codable, CaseIterable, Sendable {
    case localHashing
    case openAICompatible
    case gemini

    public var displayName: String {
        switch self {
        case .localHashing:
            return "离线哈希向量（免配置）"
        case .openAICompatible:
            return "OpenAI 兼容 /embeddings"
        case .gemini:
            return "Google Gemini Embedding"
        }
    }

    public var defaultBaseURL: String? {
        switch self {
        case .localHashing:
            return nil
        case .openAICompatible:
            return "https://api.openai.com/v1"
        case .gemini:
            return "https://generativelanguage.googleapis.com/v1beta"
        }
    }

    public var defaultModelName: String {
        switch self {
        case .localHashing:
            return "hashing-v1"
        case .openAICompatible:
            return "text-embedding-3-small"
        case .gemini:
            return "text-embedding-004"
        }
    }
}

public struct EmbeddingSettings: Equatable, Codable, Sendable {
    public let id: String
    public var providerKind: EmbeddingProviderKind
    public var baseURL: String?
    public var modelName: String
    public var apiKeyRef: String?
    public var dimensions: Int?
    public var updatedAt: Date

    public init(
        id: String = "default",
        providerKind: EmbeddingProviderKind = .localHashing,
        baseURL: String? = nil,
        modelName: String = "hashing-v1",
        apiKeyRef: String? = nil,
        dimensions: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.providerKind = providerKind
        self.baseURL = baseURL
        self.modelName = modelName
        self.apiKeyRef = apiKeyRef
        self.dimensions = dimensions
        self.updatedAt = updatedAt
    }

    public static let `default` = EmbeddingSettings()
}
