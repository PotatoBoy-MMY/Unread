//
//  SQLitePaperRepository.swift
//  PaperReaderCore
//
//  作用：实现 PaperRepository，负责论文元数据、阅读状态（未读/阅读中/已读）与最近阅读时间的 SQLite 持久化。
//  运行：由 AppContainer 注入并在论文库、项目及阅读器加载流程调用。
//  输入：Paper 领域实体或 ID。
//  输出：Paper 列表或单条记录。
//  注意事项：通过 deleteIfUnreferenced 保护被项目引用的论文不被误删。
//

import Foundation

public final class SQLitePaperRepository: PaperRepository, PaperReadingTimeRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func insert(_ paper: Paper) async throws {
        try database.execute(
            """
            INSERT INTO papers (
                id, title, authors_json, year, venue, doi, abstract, tags_json, main_attachment_id,
                reading_status, last_opened_at, reading_seconds, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: paper.bindings
        )
    }

    public func update(_ paper: Paper) async throws {
        try database.execute(
            """
            UPDATE papers
            SET title = ?, authors_json = ?, year = ?, venue = ?, doi = ?, abstract = ?,
                tags_json = ?, main_attachment_id = ?, reading_status = ?, last_opened_at = ?, updated_at = ?
            WHERE id = ?;
            """,
            bindings: [
                .text(paper.title),
                .text(JSONCoding.encodeStrings(paper.authors)),
                paper.year.map { .int(Int64($0)) } ?? .null,
                paper.venue.map { .text($0) } ?? .null,
                paper.doi.map { .text($0) } ?? .null,
                paper.abstract.map { .text($0) } ?? .null,
                .text(JSONCoding.encodeStrings(paper.tags)),
                paper.mainAttachmentID.map { .text($0) } ?? .null,
                .text(paper.readingStatus.rawValue),
                paper.lastOpenedAt.map { .text(DateCoding.encode($0)) } ?? .null,
                .text(DateCoding.encode(Date())),
                .text(paper.id)
            ]
        )
    }

    public func recordOpen(paper: Paper, at date: Date) async throws -> Paper {
        // 打开阅读器只更新阅读记录，防止旧快照覆盖刚编辑的题录或已读状态。
        try database.execute(
            """
            UPDATE papers SET last_opened_at = ?,
                reading_status = CASE WHEN reading_status = ? THEN ? ELSE reading_status END
            WHERE id = ?;
            """,
            bindings: [.text(DateCoding.encode(date)), .text(PaperReadingStatus.unread.rawValue),
                       .text(PaperReadingStatus.reading.rawValue), .text(paper.id)]
        )
        guard let updated = try await find(id: paper.id) else { throw AppError.notFound("未找到指定论文。") }
        return updated
    }

    // 独立累加，不改变题录排序，也不允许题录更新覆盖已累计时长。
    public func addReadingTime(paperID: String, seconds: TimeInterval) async throws -> TimeInterval? {
        let rows = try database.query(
            "UPDATE papers SET reading_seconds = reading_seconds + ? WHERE id = ? RETURNING reading_seconds;",
            bindings: [.double(seconds), .text(paperID)]
        )
        return try rows.first?.requiredDouble("reading_seconds")
    }

    public func list() async throws -> [Paper] {
        let rows = try database.query("SELECT * FROM papers ORDER BY updated_at DESC;")
        return try rows.map(Paper.fromRow)
    }

    public func find(id: String) async throws -> Paper? {
        let rows = try database.query("SELECT * FROM papers WHERE id = ? LIMIT 1;", bindings: [.text(id)])
        return try rows.first.map(Paper.fromRow)
    }

    /// 删除论文，SQLite ON DELETE CASCADE 自动清理关联记录
    public func delete(id: String) async throws {
        try database.execute("DELETE FROM papers WHERE id = ?;", bindings: [.text(id)])
    }

    public func deleteIfUnreferenced(id: String) async throws -> Bool {
        let changes = try database.executeReturningChanges(
            """
            DELETE FROM papers
            WHERE id = ?
              AND NOT EXISTS (
                  SELECT 1 FROM project_papers WHERE paper_id = ?
              );
            """,
            bindings: [.text(id), .text(id)]
        )
        return changes > 0
    }
}

extension Paper {
    fileprivate var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(title),
            .text(JSONCoding.encodeStrings(authors)),
            year.map { .int(Int64($0)) } ?? .null,
            venue.map { .text($0) } ?? .null,
            doi.map { .text($0) } ?? .null,
            abstract.map { .text($0) } ?? .null,
            .text(JSONCoding.encodeStrings(tags)),
            mainAttachmentID.map { .text($0) } ?? .null,
            .text(readingStatus.rawValue),
            lastOpenedAt.map { .text(DateCoding.encode($0)) } ?? .null,
            .double(readingTime),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> Paper {
        let statusRaw = row.optionalText("reading_status") ?? PaperReadingStatus.unread.rawValue
        return Paper(
            id: try row.requiredText("id"),
            title: try row.requiredText("title"),
            authors: JSONCoding.decodeStrings(try row.requiredText("authors_json")),
            year: row.optionalInt("year"),
            venue: row.optionalText("venue"),
            doi: row.optionalText("doi"),
            abstract: row.optionalText("abstract"),
            tags: JSONCoding.decodeStrings(try row.requiredText("tags_json")),
            mainAttachmentID: row.optionalText("main_attachment_id"),
            readingStatus: PaperReadingStatus(rawValue: statusRaw) ?? .unread,
            lastOpenedAt: row.optionalText("last_opened_at").map(DateCoding.decode),
            readingTime: try row.requiredDouble("reading_seconds"),
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
