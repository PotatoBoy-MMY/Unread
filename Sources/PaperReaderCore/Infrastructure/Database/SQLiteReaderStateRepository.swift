//
//  SQLiteReaderStateRepository.swift
//  PaperReaderCore
//
//  作用：实现 ReaderStateRepository，持久化每份 PDF 的当前页码、缩放比例与总页数。
//  运行：由 AppContainer 注入，在打开论文与翻页防抖保存时调用。
//  输入：ReaderState 值对象或 (paperID, attachmentID)。
//  输出：持久化的 ReaderState。
//  注意事项：reader_states 主键为 (paper_id, attachment_id)，通过 ON CONFLICT 增量更新。
//

import Foundation

public final class SQLiteReaderStateRepository: ReaderStateRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func state(paperID: String, attachmentID: String) async throws -> ReaderState? {
        let rows = try database.query(
            """
            SELECT * FROM reader_states
            WHERE paper_id = ? AND attachment_id = ?
            LIMIT 1;
            """,
            bindings: [.text(paperID), .text(attachmentID)]
        )
        return try rows.first.map(ReaderState.fromRow)
    }

    public func save(_ state: ReaderState) async throws {
        try database.execute(
            """
            INSERT INTO reader_states (paper_id, attachment_id, current_page, zoom_scale, total_pages, updated_at)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(paper_id, attachment_id)
            DO UPDATE SET current_page = excluded.current_page,
                          zoom_scale = excluded.zoom_scale,
                          total_pages = CASE WHEN excluded.total_pages > 0 THEN excluded.total_pages ELSE reader_states.total_pages END,
                          updated_at = excluded.updated_at;
            """,
            bindings: state.bindings
        )
    }
}

private extension ReaderState {
    var bindings: [SQLiteBinding] {
        [
            .text(paperID),
            .text(attachmentID),
            .int(Int64(currentPage)),
            .double(zoomScale),
            .int(Int64(totalPages)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> ReaderState {
        ReaderState(
            paperID: try row.requiredText("paper_id"),
            attachmentID: try row.requiredText("attachment_id"),
            currentPage: Int(try row.requiredInt64("current_page")),
            zoomScale: try row.requiredDouble("zoom_scale"),
            totalPages: row.optionalInt("total_pages") ?? 0,
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
