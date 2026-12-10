//
//  TextEmbeddingProvider.swift
//  PaperReaderCore
//
//  作用：定义语义文本向量嵌入结果、维度安全的余弦相似度计算、活跃模型身份标识与缓存协议。
//  运行：由 ConfigurableTextEmbeddingProvider、LocalHashingTextEmbeddingProvider 及检索/索引 UseCase 共同遵守。
//  输入：文本数组、比较向量与缓存键。
//  输出：归一化向量、相似度分值与活跃文本嵌入模型身份（TextEmbeddingIdentity）。
//  注意事项：不同向量维度时余弦相似度返回 0，避免截断内积产生失真高分；索引与查询必须绑定同源模型身份。
//

import Foundation

public struct TextEmbeddingIdentity: Equatable, Hashable, Sendable {
    public let providerID: String
    public let modelID: String
    public let version: String

    public init(providerID: String, modelID: String, version: String) {
        self.providerID = providerID
        self.modelID = modelID
        self.version = version
    }
}

public struct TextEmbedding: Equatable, Sendable {
    public let values: [Double]

    public init(values: [Double]) {
        self.values = values
    }

    public var normalized: TextEmbedding {
        let magnitude = sqrt(values.reduce(0) { $0 + $1 * $1 })
        guard magnitude > 0 else {
            return self
        }
        return TextEmbedding(values: values.map { $0 / magnitude })
    }

    public func cosineSimilarity(to other: TextEmbedding) -> Double {
        let left = normalized.values
        let right = other.normalized.values
        guard left.count == right.count, !left.isEmpty else {
            return 0
        }
        var dot = 0.0
        for index in 0..<left.count {
            dot += left[index] * right[index]
        }
        return max(-1, min(1, dot))
    }
}

public protocol TextEmbeddingProvider: Sendable {
    var providerID: String { get }
    var modelID: String { get }
    var version: String { get }

    func embeddings(for texts: [String]) async throws -> [TextEmbedding]
    func activeIdentity() async -> TextEmbeddingIdentity
    func embeddingsWithIdentity(for texts: [String]) async throws -> (identity: TextEmbeddingIdentity, embeddings: [TextEmbedding])
}

public extension TextEmbeddingProvider {
    func activeIdentity() async -> TextEmbeddingIdentity {
        TextEmbeddingIdentity(providerID: providerID, modelID: modelID, version: version)
    }

    func embeddingsWithIdentity(for texts: [String]) async throws -> (identity: TextEmbeddingIdentity, embeddings: [TextEmbedding]) {
        let identity = await activeIdentity()
        let vectors = try await embeddings(for: texts)
        return (identity, vectors)
    }
}

public struct TextEmbeddingCacheKey: Hashable, Sendable {
    public let providerID: String
    public let modelID: String
    public let version: String
    public let textFingerprint: String

    public init(providerID: String, modelID: String, version: String, textFingerprint: String) {
        self.providerID = providerID
        self.modelID = modelID
        self.version = version
        self.textFingerprint = textFingerprint
    }
}

public protocol TextEmbeddingCache: Sendable {
    func embedding(for key: TextEmbeddingCacheKey) async -> TextEmbedding?
    func store(_ embedding: TextEmbedding, for key: TextEmbeddingCacheKey) async
}
