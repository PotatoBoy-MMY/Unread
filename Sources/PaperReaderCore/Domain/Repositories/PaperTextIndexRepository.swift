import Foundation

public protocol PaperTextIndexRepository: Sendable {
    func index(paperID: String, attachmentID: String) async throws -> PaperTextIndex?
    func chunks(paperID: String, attachmentID: String) async throws -> [PaperTextChunk]
    func sections(paperID: String, attachmentID: String) async throws -> [PaperTextSection]
    func searchChunks(scopes: [PaperTextSearchScope], query: String, terms: [String], limit: Int) async throws -> [PaperTextChunkSearchHit]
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
    func replaceIndex(_ index: PaperTextIndex, chunks: [PaperTextChunk]) async throws {
        try await replaceIndex(index, chunks: chunks, sections: [])
    }
}
