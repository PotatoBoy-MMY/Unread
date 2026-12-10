//
//  SQLitePaperAnnotationRepository.swift
//  PaperReaderCore
//
//  作用：基于 SQLiteDatabase 的 PaperAnnotationRepository 持久化实现，管理高亮、批注与书签表。
//  运行：由 AppContainer 装配并注入标注 UseCase 与上下文构建器。
//  输入：PaperAnnotation 领域实体或查询条件。
//  输出：读写 V23 迁移创建的数据表 paper_annotations。
//  注意事项：rects 字段以 JSON 数组存储于 rects_json；查询固定按 page_index 升序与 created_at 升序返回。
//

import Foundation

public struct SQLitePaperAnnotationRepository: PaperAnnotationRepository {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func list(paperID: String, attachmentID: String? = nil) async throws -> [PaperAnnotation] {
        let rows: [[String: SQLiteValue]]
        if let attachmentID {
            rows = try database.query(
                """
                SELECT id, paper_id, attachment_id, kind, color, page_index, rects_json, quote, comment, created_at, updated_at
                FROM paper_annotations
                WHERE paper_id = ? AND attachment_id = ?
                ORDER BY page_index ASC, created_at ASC;
                """,
                bindings: [.text(paperID), .text(attachmentID)]
            )
        } else {
            rows = try database.query(
                """
                SELECT id, paper_id, attachment_id, kind, color, page_index, rects_json, quote, comment, created_at, updated_at
                FROM paper_annotations
                WHERE paper_id = ?
                ORDER BY page_index ASC, created_at ASC;
                """,
                bindings: [.text(paperID)]
            )
        }
        return try rows.map(mapRow)
    }

    public func find(id: String) async throws -> PaperAnnotation? {
        let rows = try database.query(
            """
            SELECT id, paper_id, attachment_id, kind, color, page_index, rects_json, quote, comment, created_at, updated_at
            FROM paper_annotations
            WHERE id = ?
            LIMIT 1;
            """,
            bindings: [.text(id)]
        )
        return try rows.first.map(mapRow)
    }

    public func insert(_ annotation: PaperAnnotation) async throws {
        let rectsJSON = JSONCoding.encode(annotation.rects, fallback: "[]")
        try database.execute(
            """
            INSERT INTO paper_annotations (
                id, paper_id, attachment_id, kind, color, page_index, rects_json, quote, comment, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(annotation.id),
                .text(annotation.paperID),
                .text(annotation.attachmentID),
                .text(annotation.kind.rawValue),
                .text(annotation.color.rawValue),
                .int(Int64(annotation.pageIndex)),
                .text(rectsJSON),
                .text(annotation.quote),
                .text(annotation.comment),
                .text(DateCoding.encode(annotation.createdAt)),
                .text(DateCoding.encode(annotation.updatedAt))
            ]
        )
    }

    public func update(_ annotation: PaperAnnotation) async throws {
        let rectsJSON = JSONCoding.encode(annotation.rects, fallback: "[]")
        try database.execute(
            """
            UPDATE paper_annotations
            SET kind = ?, color = ?, page_index = ?, rects_json = ?, quote = ?, comment = ?, updated_at = ?
            WHERE id = ?;
            """,
            bindings: [
                .text(annotation.kind.rawValue),
                .text(annotation.color.rawValue),
                .int(Int64(annotation.pageIndex)),
                .text(rectsJSON),
                .text(annotation.quote),
                .text(annotation.comment),
                .text(DateCoding.encode(annotation.updatedAt)),
                .text(annotation.id)
            ]
        )
    }

    public func delete(id: String) async throws {
        try database.execute(
            "DELETE FROM paper_annotations WHERE id = ?;",
            bindings: [.text(id)]
        )
    }

    private func mapRow(_ row: [String: SQLiteValue]) throws -> PaperAnnotation {
        let rectsJSON = try row.requiredText("rects_json")
        let rects = JSONCoding.decode([NormalizedPDFRect].self, from: rectsJSON) ?? []
        let kind = PaperAnnotationKind(rawValue: try row.requiredText("kind")) ?? .highlight
        let color = PaperHighlightColor(rawValue: try row.requiredText("color")) ?? .yellow
        let pageIndex = Int(try row.requiredInt64("page_index"))
        return PaperAnnotation(
            id: try row.requiredText("id"),
            paperID: try row.requiredText("paper_id"),
            attachmentID: try row.requiredText("attachment_id"),
            kind: kind,
            color: color,
            pageIndex: pageIndex,
            rects: rects,
            quote: row.optionalText("quote") ?? "",
            comment: row.optionalText("comment") ?? "",
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
