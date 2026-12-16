//
//  SQLitePaperTextIndexRepository.swift
//  PaperReaderCore
//
//  作用：实现 PaperTextIndexRepository，负责论文分块文本、章节结构、FTS5 全文检索与本地 Float32 向量索引的持久化读写。
//  运行：由 AppContainer 注入，供论文正文索引构建、RAG 混合检索与库级全文检索调用。
//  输入：paperID、attachmentID、PaperTextIndex、PaperTextChunk 及检索关键词。
//  输出：索引状态、文本分块列表、向量二进制解码结果与匹配上下文。
//  注意事项：向量以小端 Float32 连续字节序存储于 BLOB 字段；解码时校验字节数与维度一致性。
//

import Foundation

public final class SQLitePaperTextIndexRepository: PaperTextIndexRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func index(paperID: String, attachmentID: String) async throws -> PaperTextIndex? {
        let rows = try database.query(
            """
            SELECT *
            FROM paper_text_indexes
            WHERE paper_id = ? AND attachment_id = ?
            LIMIT 1;
            """,
            bindings: [.text(paperID), .text(attachmentID)]
        )
        return try rows.first.map(PaperTextIndex.fromRow)
    }

    public func chunks(paperID: String, attachmentID: String) async throws -> [PaperTextChunk] {
        let rows = try database.query(
            """
            SELECT *
            FROM paper_text_chunks
            WHERE paper_id = ? AND attachment_id = ?
            ORDER BY chunk_index ASC;
            """,
            bindings: [.text(paperID), .text(attachmentID)]
        )
        return try rows.map(PaperTextChunk.fromRow)
    }

    public func sections(paperID: String, attachmentID: String) async throws -> [PaperTextSection] {
        let rows = try database.query(
            """
            SELECT *
            FROM paper_text_sections
            WHERE paper_id = ? AND attachment_id = ?
            ORDER BY chunk_start_index ASC, level ASC;
            """,
            bindings: [.text(paperID), .text(attachmentID)]
        )
        return try rows.map(PaperTextSection.fromRow)
    }

    public func libraryMatches(scopes: [PaperTextSearchScope], terms: [String]) async throws -> [PaperTextChunk] {
        guard !terms.isEmpty else { return [] }
        // 使用附件顺序索引逐个定位，避免一篇长文耗尽全库名额。instr 也能处理中文子串和标点。
        let batchSize = 64
        var matches: [PaperTextChunk] = []
        for offset in stride(from: 0, to: scopes.count, by: batchSize) {
            try Task.checkCancellation()
            let batch = scopes[offset..<min(offset + batchSize, scopes.count)]
            let values = batch.indices.map { "(\($0), ?, ?)" }.joined(separator: ",")
            let predicate = terms.map { _ in "instr(c.searchable_text, ?) > 0" }.joined(separator: " AND ")
            let sql = """
            WITH scope(position, paper, attachment) AS (VALUES \(values))
            SELECT hit.* FROM scope
            JOIN paper_text_chunks hit ON hit.rowid = (
                SELECT c.rowid FROM paper_text_chunks c
                WHERE c.attachment_id = scope.attachment AND c.paper_id = scope.paper AND \(predicate)
                ORDER BY c.chunk_index LIMIT 1
            )
            ORDER BY scope.position;
            """
            var bindings: [SQLiteBinding] = batch.flatMap { [.text($0.paperID), .text($0.attachmentID)] }
            bindings.append(contentsOf: terms.map(SQLiteBinding.text))
            matches += try database.query(sql, bindings: bindings).map(PaperTextChunk.fromRow)
        }
        return matches
    }

    public func searchChunks(scopes: [PaperTextSearchScope], query: String, terms: [String], limit: Int) async throws -> [PaperTextChunkSearchHit] {
        let uniqueScopes = uniqueSearchScopes(scopes)
        guard !uniqueScopes.isEmpty, limit > 0 else {
            return []
        }

        if terms.contains(where: containsCJK) {
            let inMemoryHits = try searchWithInMemoryScore(scopes: uniqueScopes, terms: terms, limit: limit)
            if !inMemoryHits.isEmpty {
                return inMemoryHits
            }
            if ftsTableExists(), let ftsQuery = ftsQuery(from: terms) {
                do {
                    let ftsHits = try searchWithFTS(scopes: uniqueScopes, ftsQuery: ftsQuery, limit: limit)
                    if !ftsHits.isEmpty {
                        return ftsHits
                    }
                } catch {
                    // Malformed tokenizer output or optional FTS state should not block chat retrieval.
                }
            }
            return try leadingChunkFallback(scopes: uniqueScopes, limit: limit)
        }

        if ftsTableExists(), let ftsQuery = ftsQuery(from: terms) {
            do {
                let ftsHits = try searchWithFTS(scopes: uniqueScopes, ftsQuery: ftsQuery, limit: limit)
                if !ftsHits.isEmpty {
                    return ftsHits
                }
            } catch {
                // Malformed tokenizer output or optional FTS state should not block chat retrieval.
            }
        }

        let fallbackHits = try searchWithInMemoryScore(scopes: uniqueScopes, terms: terms, limit: limit)
        if !fallbackHits.isEmpty {
            return fallbackHits
        }

        return try leadingChunkFallback(scopes: uniqueScopes, limit: limit)
    }

    public func replaceIndex(_ index: PaperTextIndex, chunks: [PaperTextChunk]) async throws {
        try await replaceIndex(index, chunks: chunks, sections: [])
    }

    public func replaceIndex(_ index: PaperTextIndex, chunks: [PaperTextChunk], sections: [PaperTextSection]) async throws {
        try database.ensurePaperTextFTSObjects()
        var operations: [(sql: String, bindings: [SQLiteBinding])] = [
            (
                """
                DELETE FROM paper_text_embedding_indexes
                WHERE paper_id = ? AND attachment_id = ?;
                """,
                [.text(index.paperID), .text(index.attachmentID)]
            ),
            (
                """
                DELETE FROM paper_text_chunks
                WHERE paper_id = ? AND attachment_id = ?;
                """,
                [.text(index.paperID), .text(index.attachmentID)]
            ),
            (
                """
                DELETE FROM paper_text_sections
                WHERE paper_id = ? AND attachment_id = ?;
                """,
                [.text(index.paperID), .text(index.attachmentID)]
            ),
            (
                """
                INSERT INTO paper_text_indexes (
                    paper_id, attachment_id, source_kind, source_file_size, source_signature, extractor_version, chunker_version,
                    chunk_count, index_status, error_message, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(paper_id, attachment_id) DO UPDATE SET
                    source_kind = excluded.source_kind,
                    source_file_size = excluded.source_file_size,
                    source_signature = excluded.source_signature,
                    extractor_version = excluded.extractor_version,
                    chunker_version = excluded.chunker_version,
                    chunk_count = excluded.chunk_count,
                    index_status = excluded.index_status,
                    error_message = excluded.error_message,
                    updated_at = excluded.updated_at;
                """,
                index.bindings
            )
        ]

        for section in sections {
            operations.append((
                """
                INSERT INTO paper_text_sections (
                    id, paper_id, attachment_id, source_kind, section_key, title, level,
                    page_start, page_end, document_char_start, document_char_end,
                    chunk_start_index, chunk_end_index, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                section.bindings
            ))
        }

        for chunk in chunks {
            operations.append((
                """
                INSERT INTO paper_text_chunks (
                    id, paper_id, attachment_id, source_kind, chunk_index, text, searchable_text,
                    page_start, page_end, document_char_start, document_char_end, token_estimate,
                    section_id, section_key, section_title, heading_path_json, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                chunk.bindings
            ))
        }

        try database.executeTransaction(operations)
    }

    public func embeddingIndex(
        paperID: String,
        attachmentID: String,
        providerID: String,
        modelID: String,
        modelVersion: String
    ) async throws -> PaperTextEmbeddingIndex? {
        let rows = try database.query(
            """
            SELECT *
            FROM paper_text_embedding_indexes
            WHERE paper_id = ? AND attachment_id = ?
              AND provider_id = ? AND model_id = ? AND model_version = ?
            LIMIT 1;
            """,
            bindings: [.text(paperID), .text(attachmentID), .text(providerID), .text(modelID), .text(modelVersion)]
        )
        return try rows.first.map(PaperTextEmbeddingIndex.fromRow)
    }

    public func embeddings(
        scopes: [PaperTextSearchScope],
        providerID: String,
        modelID: String,
        modelVersion: String
    ) async throws -> [(chunk: PaperTextChunk, record: PaperTextEmbeddingRecord)] {
        let uniqueScopes = uniqueSearchScopes(scopes)
        guard !uniqueScopes.isEmpty else {
            return []
        }
        let scopeClause = uniqueScopes
            .map { _ in "(e.paper_id = ? AND e.attachment_id = ?)" }
            .joined(separator: " OR ")
        let sql = """
        SELECT c.*,
               e.id AS embedding_id,
               e.chunk_id AS embedding_chunk_id,
               e.provider_id AS embedding_provider_id,
               e.model_id AS embedding_model_id,
               e.model_version AS embedding_model_version,
               e.dimensions AS embedding_dimensions,
               e.vector AS embedding_vector,
               e.created_at AS embedding_created_at,
               e.updated_at AS embedding_updated_at
        FROM paper_text_embeddings e
        JOIN paper_text_chunks c ON c.id = e.chunk_id
        WHERE e.provider_id = ? AND e.model_id = ? AND e.model_version = ?
          AND (\(scopeClause))
        ORDER BY e.paper_id ASC, e.attachment_id ASC, c.chunk_index ASC;
        """
        var bindings: [SQLiteBinding] = [.text(providerID), .text(modelID), .text(modelVersion)]
        bindings.append(contentsOf: uniqueScopes.flatMap { [.text($0.paperID), .text($0.attachmentID)] })
        let rows = try database.query(sql, bindings: bindings)
        return try rows.map { row in
            (try PaperTextChunk.fromRow(row), try PaperTextEmbeddingRecord.fromJoinedRow(row))
        }
    }

    public func replaceEmbeddingIndex(_ index: PaperTextEmbeddingIndex, records: [PaperTextEmbeddingRecord]) async throws {
        var operations: [(sql: String, bindings: [SQLiteBinding])] = [
            (
                """
                DELETE FROM paper_text_embedding_indexes
                WHERE paper_id = ? AND attachment_id = ?
                  AND provider_id = ? AND model_id = ? AND model_version = ?;
                """,
                [
                    .text(index.paperID),
                    .text(index.attachmentID),
                    .text(index.providerID),
                    .text(index.modelID),
                    .text(index.modelVersion)
                ]
            ),
            (
                """
                INSERT INTO paper_text_embedding_indexes (
                    paper_id, attachment_id, provider_id, model_id, model_version,
                    dimensions, chunk_count, index_status, error_message, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                index.bindings
            )
        ]

        for record in records {
            operations.append((
                """
                INSERT INTO paper_text_embeddings (
                    id, chunk_id, paper_id, attachment_id, provider_id, model_id, model_version,
                    dimensions, vector, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                record.bindings
            ))
        }
        try database.executeTransaction(operations)
    }

    public func markEmbeddingIndexFailed(_ index: PaperTextEmbeddingIndex) async throws {
        try database.execute(
            """
            INSERT INTO paper_text_embedding_indexes (
                paper_id, attachment_id, provider_id, model_id, model_version,
                dimensions, chunk_count, index_status, error_message, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(paper_id, attachment_id, provider_id, model_id, model_version) DO UPDATE SET
                dimensions = excluded.dimensions,
                chunk_count = excluded.chunk_count,
                index_status = excluded.index_status,
                error_message = excluded.error_message,
                updated_at = excluded.updated_at;
            """,
            bindings: index.bindings
        )
    }

    public func markIndexFailed(_ failure: PaperTextIndexFailure) async throws {
        try database.execute(
            """
            INSERT INTO paper_text_indexes (
                paper_id, attachment_id, source_kind, source_file_size, source_signature, extractor_version, chunker_version,
                chunk_count, index_status, error_message, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, 0, 'failed', ?, ?, ?)
            ON CONFLICT(paper_id, attachment_id) DO UPDATE SET
                source_kind = excluded.source_kind,
                source_file_size = excluded.source_file_size,
                source_signature = excluded.source_signature,
                extractor_version = excluded.extractor_version,
                chunker_version = excluded.chunker_version,
                chunk_count = paper_text_indexes.chunk_count,
                index_status = 'failed',
                error_message = excluded.error_message,
                updated_at = excluded.updated_at;
            """,
            bindings: failure.bindings
        )
    }

    private func searchWithFTS(scopes: [PaperTextSearchScope], ftsQuery: String, limit: Int) throws -> [PaperTextChunkSearchHit] {
        let scopeClause = scopes
            .map { _ in "(c.paper_id = ? AND c.attachment_id = ?)" }
            .joined(separator: " OR ")
        let scopeOrderCases = scopes
            .enumerated()
            .map { offset, _ in "WHEN c.paper_id = ? AND c.attachment_id = ? THEN \(offset)" }
            .joined(separator: " ")
        let sql = """
        SELECT c.*, bm25(paper_text_chunks_fts) AS bm25_score,
               CASE \(scopeOrderCases) ELSE 999 END AS scope_order
        FROM paper_text_chunks_fts
        JOIN paper_text_chunks c ON c.rowid = paper_text_chunks_fts.rowid
        WHERE paper_text_chunks_fts MATCH ?
          AND (\(scopeClause))
        ORDER BY bm25_score ASC, scope_order ASC, c.chunk_index ASC
        LIMIT ?;
        """
        var bindings: [SQLiteBinding] = scopes.flatMap { scope in
            [.text(scope.paperID), .text(scope.attachmentID)]
        }
        bindings.append(.text(ftsQuery))
        for scope in scopes {
            bindings.append(.text(scope.paperID))
            bindings.append(.text(scope.attachmentID))
        }
        bindings.append(.int(Int64(limit)))

        let rows = try database.query(sql, bindings: bindings)
        return try rows.map { row in
            PaperTextChunkSearchHit(
                chunk: try PaperTextChunk.fromRow(row),
                score: ftsScore(from: (try? row.requiredDouble("bm25_score")) ?? 0)
            )
        }
    }

    private func searchWithInMemoryScore(scopes: [PaperTextSearchScope], terms: [String], limit: Int) throws -> [PaperTextChunkSearchHit] {
        let orderByScope = Dictionary(uniqueKeysWithValues: scopes.enumerated().map { ($0.element, $0.offset) })
        var scored: [PaperTextChunkSearchHit] = []

        for scope in scopes {
            let rows = try database.query(
                """
                SELECT *
                FROM paper_text_chunks
                WHERE paper_id = ? AND attachment_id = ?
                ORDER BY chunk_index ASC;
                """,
                bindings: [.text(scope.paperID), .text(scope.attachmentID)]
            )
            for row in rows {
                let chunk = try PaperTextChunk.fromRow(row)
                let score = score(chunk: chunk, terms: terms)
                guard score > 0 else {
                    continue
                }
                scored.append(PaperTextChunkSearchHit(chunk: chunk, score: score))
            }
        }

        return Array(scored
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    let lhsScope = PaperTextSearchScope(paperID: lhs.chunk.paperID, attachmentID: lhs.chunk.attachmentID)
                    let rhsScope = PaperTextSearchScope(paperID: rhs.chunk.paperID, attachmentID: rhs.chunk.attachmentID)
                    let lhsOrder = orderByScope[lhsScope] ?? 999
                    let rhsOrder = orderByScope[rhsScope] ?? 999
                    if lhsOrder == rhsOrder {
                        if lhs.chunk.paperID != rhs.chunk.paperID {
                            return lhs.chunk.paperID < rhs.chunk.paperID
                        }
                        if lhs.chunk.attachmentID != rhs.chunk.attachmentID {
                            return lhs.chunk.attachmentID < rhs.chunk.attachmentID
                        }
                        return lhs.chunk.chunkIndex < rhs.chunk.chunkIndex
                    }
                    return lhsOrder < rhsOrder
                }
                return lhs.score > rhs.score
            }
            .prefix(limit))
    }

    private func leadingChunkFallback(scopes: [PaperTextSearchScope], limit: Int) throws -> [PaperTextChunkSearchHit] {
        var hits: [PaperTextChunkSearchHit] = []
        for scope in scopes {
            guard hits.count < limit else {
                break
            }
            let rows = try database.query(
                """
                SELECT *
                FROM paper_text_chunks
                WHERE paper_id = ? AND attachment_id = ?
                ORDER BY chunk_index ASC
                LIMIT 1;
                """,
                bindings: [.text(scope.paperID), .text(scope.attachmentID)]
            )
            if let row = rows.first {
                hits.append(PaperTextChunkSearchHit(chunk: try PaperTextChunk.fromRow(row), score: 0.01))
            }
        }
        return hits
    }

    private func ftsTableExists() -> Bool {
        do {
            let rows = try database.query(
                """
                SELECT name
                FROM sqlite_master
                WHERE type = 'table' AND name = 'paper_text_chunks_fts'
                LIMIT 1;
                """
            )
            return !rows.isEmpty
        } catch {
            return false
        }
    }

    private func ftsQuery(from terms: [String]) -> String? {
        let tokens = terms.compactMap { ftsToken(from: $0) }.prefix(16)
        guard !tokens.isEmpty else {
            return nil
        }
        return tokens.map { "\($0)*" }.joined(separator: " OR ")
    }

    private func ftsToken(from term: String) -> String? {
        let filteredScalars = term.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar.value == 0x5F
        }
        let token = String(String.UnicodeScalarView(filteredScalars))
        return token.isEmpty ? nil : token
    }

    private func ftsScore(from bm25Score: Double) -> Double {
        if bm25Score < 0 {
            return max(0.02, -bm25Score * 1_000)
        }
        return max(0.02, 1.0 / (1.0 + bm25Score))
    }

    private func score(chunk: PaperTextChunk, terms: [String]) -> Double {
        var score = 0.0
        for term in terms {
            let occurrences = chunk.searchableText.components(separatedBy: term).count - 1
            if occurrences > 0 {
                score += 1.0 + Double(min(occurrences - 1, 4)) * 0.25
            }
        }
        return score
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

    private func uniqueSearchScopes(_ scopes: [PaperTextSearchScope]) -> [PaperTextSearchScope] {
        var seen = Set<PaperTextSearchScope>()
        var uniqueScopes: [PaperTextSearchScope] = []
        for scope in scopes {
            guard seen.insert(scope).inserted else {
                continue
            }
            uniqueScopes.append(scope)
        }
        return uniqueScopes
    }
}

private extension PaperTextIndex {
    var bindings: [SQLiteBinding] {
        [
            .text(paperID),
            .text(attachmentID),
            .text(sourceKind.rawValue),
            .int(sourceFileSize),
            .text(sourceSignature),
            .text(extractorVersion),
            .text(chunkerVersion),
            .int(Int64(chunkCount)),
            .text(PaperTextIndexState.ready.rawValue),
            .null,
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> PaperTextIndex {
        PaperTextIndex(
            paperID: try row.requiredText("paper_id"),
            attachmentID: try row.requiredText("attachment_id"),
            sourceKind: PaperTextSourceKind(rawValue: row.optionalText("source_kind") ?? "") ?? .paperPDF,
            sourceFileSize: try row.requiredInt64("source_file_size"),
            sourceSignature: row.optionalText("source_signature") ?? "",
            extractorVersion: row.optionalText("extractor_version") ?? "legacy",
            chunkerVersion: row.optionalText("chunker_version") ?? "legacy",
            chunkCount: Int(try row.requiredInt64("chunk_count")),
            state: PaperTextIndexState(rawValue: row.optionalText("index_status") ?? PaperTextIndexState.ready.rawValue) ?? .ready,
            errorMessage: row.optionalText("error_message"),
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}

private extension PaperTextIndexFailure {
    var bindings: [SQLiteBinding] {
        [
            .text(paperID),
            .text(attachmentID),
            .text(sourceKind.rawValue),
            .int(sourceFileSize),
            .text(sourceSignature),
            .text(extractorVersion),
            .text(chunkerVersion),
            .text(errorMessage),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }
}

private extension PaperTextSection {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(paperID),
            .text(attachmentID),
            .text(sourceKind.rawValue),
            .text(sectionKey),
            .text(title),
            .int(Int64(level)),
            .int(Int64(pageStart)),
            .int(Int64(pageEnd)),
            .int(Int64(documentCharStart)),
            .int(Int64(documentCharEnd)),
            .int(Int64(chunkStartIndex)),
            .int(Int64(chunkEndIndex)),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> PaperTextSection {
        PaperTextSection(
            id: try row.requiredText("id"),
            paperID: try row.requiredText("paper_id"),
            attachmentID: try row.requiredText("attachment_id"),
            sourceKind: PaperTextSourceKind(rawValue: row.optionalText("source_kind") ?? "") ?? .paperPDF,
            sectionKey: try row.requiredText("section_key"),
            title: try row.requiredText("title"),
            level: row.optionalInt("level") ?? 1,
            pageStart: row.optionalInt("page_start") ?? 0,
            pageEnd: row.optionalInt("page_end") ?? 0,
            documentCharStart: row.optionalInt("document_char_start") ?? 0,
            documentCharEnd: row.optionalInt("document_char_end") ?? 0,
            chunkStartIndex: row.optionalInt("chunk_start_index") ?? 0,
            chunkEndIndex: row.optionalInt("chunk_end_index") ?? 0,
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}

private extension PaperTextChunk {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(paperID),
            .text(attachmentID),
            .text(sourceKind.rawValue),
            .int(Int64(chunkIndex)),
            .text(text),
            .text(searchableText),
            .int(Int64(pageStart)),
            .int(Int64(pageEnd)),
            .int(Int64(documentCharStart)),
            .int(Int64(documentCharEnd)),
            .int(Int64(tokenEstimate)),
            sectionID.map { .text($0) } ?? .null,
            sectionKey.map { .text($0) } ?? .null,
            sectionTitle.map { .text($0) } ?? .null,
            .text(JSONCoding.encode(headingPath, fallback: "[]")),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> PaperTextChunk {
        PaperTextChunk(
            id: try row.requiredText("id"),
            paperID: try row.requiredText("paper_id"),
            attachmentID: try row.requiredText("attachment_id"),
            sourceKind: PaperTextSourceKind(rawValue: row.optionalText("source_kind") ?? "") ?? .paperPDF,
            chunkIndex: Int(try row.requiredInt64("chunk_index")),
            text: try row.requiredText("text"),
            searchableText: try row.requiredText("searchable_text"),
            pageStart: row.optionalInt("page_start") ?? 0,
            pageEnd: row.optionalInt("page_end") ?? 0,
            documentCharStart: row.optionalInt("document_char_start") ?? 0,
            documentCharEnd: row.optionalInt("document_char_end") ?? 0,
            tokenEstimate: row.optionalInt("token_estimate") ?? 0,
            sectionID: row.optionalText("section_id"),
            sectionKey: row.optionalText("section_key"),
            sectionTitle: row.optionalText("section_title"),
            headingPath: JSONCoding.decode([String].self, from: row.optionalText("heading_path_json")) ?? [],
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}

private extension PaperTextEmbeddingIndex {
    var bindings: [SQLiteBinding] {
        [
            .text(paperID),
            .text(attachmentID),
            .text(providerID),
            .text(modelID),
            .text(modelVersion),
            .int(Int64(dimensions)),
            .int(Int64(chunkCount)),
            .text(state.rawValue),
            errorMessage.map { .text($0) } ?? .null,
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> PaperTextEmbeddingIndex {
        PaperTextEmbeddingIndex(
            paperID: try row.requiredText("paper_id"),
            attachmentID: try row.requiredText("attachment_id"),
            providerID: try row.requiredText("provider_id"),
            modelID: try row.requiredText("model_id"),
            modelVersion: try row.requiredText("model_version"),
            dimensions: row.optionalInt("dimensions") ?? 0,
            chunkCount: row.optionalInt("chunk_count") ?? 0,
            state: PaperTextIndexState(rawValue: row.optionalText("index_status") ?? PaperTextIndexState.ready.rawValue) ?? .ready,
            errorMessage: row.optionalText("error_message"),
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}

private extension PaperTextEmbeddingRecord {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(chunkID),
            .text(paperID),
            .text(attachmentID),
            .text(providerID),
            .text(modelID),
            .text(modelVersion),
            .int(Int64(dimensions)),
            .blob(SQLiteEmbeddingCoding.encode(embedding)),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromJoinedRow(_ row: [String: SQLiteValue]) throws -> PaperTextEmbeddingRecord {
        let data = try row.requiredData("embedding_vector")
        let dimensions = row.optionalInt("embedding_dimensions") ?? 0
        return PaperTextEmbeddingRecord(
            id: try row.requiredText("embedding_id"),
            chunkID: try row.requiredText("embedding_chunk_id"),
            paperID: try row.requiredText("paper_id"),
            attachmentID: try row.requiredText("attachment_id"),
            providerID: try row.requiredText("embedding_provider_id"),
            modelID: try row.requiredText("embedding_model_id"),
            modelVersion: try row.requiredText("embedding_model_version"),
            dimensions: dimensions,
            embedding: try SQLiteEmbeddingCoding.decode(data: data, dimensions: dimensions),
            createdAt: DateCoding.decode(try row.requiredText("embedding_created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("embedding_updated_at"))
        )
    }
}

private enum SQLiteEmbeddingCoding {
    static func encode(_ embedding: TextEmbedding) -> Data {
        var data = Data(capacity: embedding.values.count * MemoryLayout<Float32>.size)
        for value in embedding.values {
            var float = Float32(value)
            withUnsafeBytes(of: &float) { buffer in
                data.append(contentsOf: buffer)
            }
        }
        return data
    }

    static func decode(data: Data, dimensions: Int) throws -> TextEmbedding {
        guard data.count % MemoryLayout<Float32>.size == 0 else {
            throw AppError.database("embedding 向量长度无效。")
        }
        let count = data.count / MemoryLayout<Float32>.size
        guard dimensions == 0 || dimensions == count else {
            throw AppError.database("embedding 向量维度不一致。")
        }
        var values: [Double] = []
        values.reserveCapacity(count)
        for offset in stride(from: 0, to: data.count, by: MemoryLayout<Float32>.size) {
            var float = Float32(0)
            _ = withUnsafeMutableBytes(of: &float) { buffer in
                data.copyBytes(to: buffer, from: offset..<(offset + MemoryLayout<Float32>.size))
            }
            values.append(Double(float))
        }
        return TextEmbedding(values: values)
    }
}
