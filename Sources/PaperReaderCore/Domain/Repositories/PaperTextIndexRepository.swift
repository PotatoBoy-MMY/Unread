import Foundation

public protocol PaperTextIndexRepository: Sendable {
    func index(paperID: String, attachmentID: String) async throws -> PaperTextIndex?
    func chunks(paperID: String, attachmentID: String) async throws -> [PaperTextChunk]
    func sections(paperID: String, attachmentID: String) async throws -> [PaperTextSection]
    func searchChunks(scopes: [PaperTextSearchScope], query: String, terms: [String], limit: Int) async throws -> [PaperTextChunkSearchHit]
    /// 仅返回含所有检索词的首个分块，按附件顺序返回。与对话检索的相关性回退相互独立。
    func libraryMatches(scopes: [PaperTextSearchScope], terms: [String]) async throws -> [PaperTextChunk]
    func replaceIndex(_ index: PaperTextIndex, chunks: [PaperTextChunk]) async throws
    func replaceIndex(_ index: PaperTextIndex, chunks: [PaperTextChunk], sections: [PaperTextSection]) async throws
    func markIndexFailed(_ failure: PaperTextIndexFailure) async throws
    func embeddingIndex(
        paperID: String,
        attachmentID: String,
        providerID: String,
        modelID: String,
        modelVersion: String
    ) async throws -> PaperTextEmbeddingIndex?
    func embeddings(
        scopes: [PaperTextSearchScope],
        providerID: String,
        modelID: String,
        modelVersion: String
    ) async throws -> [(chunk: PaperTextChunk, record: PaperTextEmbeddingRecord)]
    func replaceEmbeddingIndex(_ index: PaperTextEmbeddingIndex, records: [PaperTextEmbeddingRecord]) async throws
    func markEmbeddingIndexFailed(_ index: PaperTextEmbeddingIndex) async throws
}

public extension PaperTextIndexRepository {
    func libraryMatches(scopes: [PaperTextSearchScope], terms: [String]) async throws -> [PaperTextChunk] {
        guard !terms.isEmpty else { return [] }
        var matches: [PaperTextChunk] = []
        for scope in scopes {
            try Task.checkCancellation()
            let candidates = try await chunks(paperID: scope.paperID, attachmentID: scope.attachmentID)
            if let first = candidates.first(where: { chunk in terms.allSatisfy { chunk.searchableText.contains($0) } }) {
                matches.append(first)
            }
        }
        return matches
    }

    func replaceIndex(_ index: PaperTextIndex, chunks: [PaperTextChunk]) async throws {
        try await replaceIndex(index, chunks: chunks, sections: [])
    }
}
