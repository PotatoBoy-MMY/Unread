//
//  LocalHashingTextEmbeddingProvider.swift
//  PaperReaderCore
//
//  作用：提供离线 FNV-1a 哈希特征文本向量实现与带容量上限的内存嵌入缓存。
//  运行：由 ConfigurableTextEmbeddingProvider 作为本地离线/回退嵌入引擎调用。
//  输入：待编码文本数组或缓存键与向量。
//  输出：L2 归一化后的 TextEmbedding 向量。
//  注意事项：内存缓存超过上限（512 条）时淘汰最旧条目，避免长时间运行导致内存持续增长。
//

import Foundation

public struct LocalHashingTextEmbeddingProvider: TextEmbeddingProvider {
    public let providerID: String
    public let modelID: String
    public let version: String
    private let dimensions: Int

    public init(
        providerID: String = "local-hashing",
        modelID: String = "hashing-v1",
        version: String = "local-hashing-text-embedding.v1",
        dimensions: Int = 96
    ) {
        self.providerID = providerID
        self.modelID = modelID
        self.version = version
        self.dimensions = max(16, dimensions)
    }

    public func embeddings(for texts: [String]) async throws -> [TextEmbedding] {
        texts.map { text in
            var values = Array(repeating: 0.0, count: dimensions)
            for token in tokens(from: text) {
                let index = stableHash(token) % dimensions
                let sign = stableHash("sign:\(token)").isMultiple(of: 2) ? 1.0 : -1.0
                values[index] += sign
            }
            return TextEmbedding(values: values).normalized
        }
    }

    private func tokens(from text: String) -> [String] {
        let normalized = PaperTextChunker.searchableText(text)
        let rawTokens = normalized.split { character in
            character.isWhitespace || character.isPunctuation || character.isSymbol
        }
        .map(String.init)
        .filter { $0.count >= 2 }

        var tokens = rawTokens
        for token in rawTokens where containsCJK(token) {
            let characters = Array(token)
            for width in 2...min(4, characters.count) {
                guard characters.count >= width else {
                    continue
                }
                for offset in 0...(characters.count - width) {
                    tokens.append(String(characters[offset..<(offset + width)]))
                }
            }
        }
        return tokens
    }

    private func stableHash(_ text: String) -> Int {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return Int(hash % UInt64(Int.max))
    }

    private func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
                return true
            default:
                return false
            }
        }
    }
}

public actor InMemoryTextEmbeddingCache: TextEmbeddingCache {
    private static let maxEntries = 512
    private var storage: [TextEmbeddingCacheKey: TextEmbedding] = [:]
    private var insertionOrder: [TextEmbeddingCacheKey] = []

    public init() {}

    public func embedding(for key: TextEmbeddingCacheKey) async -> TextEmbedding? {
        storage[key]
    }

    public func store(_ embedding: TextEmbedding, for key: TextEmbeddingCacheKey) async {
        if storage[key] == nil {
            if insertionOrder.count >= Self.maxEntries, let oldest = insertionOrder.first {
                insertionOrder.removeFirst()
                storage.removeValue(forKey: oldest)
            }
            insertionOrder.append(key)
        }
        storage[key] = embedding
    }
}
