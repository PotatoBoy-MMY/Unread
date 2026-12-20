//
//  SQLiteAttachmentRepository.swift
//  PaperReaderCore
//
//  作用：实现 AttachmentRepository，管理附件元数据及 SHA-256 校验和查重。
//  运行：由 AppContainer 注入，服务论文导入、去重检查、全文翻译产物挂载及附件浏览。
//  输入：Attachment 实体、paperID、checksum。
//  输出：Attachment 记录或空值。
//  注意事项：主文件与附属文件通过 role 字段区分；checksum 用于跨路径识别相同 PDF 文件。
//

import Foundation

public final class SQLiteAttachmentRepository: AttachmentRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func insert(_ attachment: Attachment) async throws {
        try database.execute(
            """
            INSERT INTO attachments (
                id, paper_id, file_name, file_type, role, relative_path, file_size, checksum, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: attachment.bindings
        )
    }

    public func find(id: String, paperID: String) async throws -> Attachment? {
        let rows = try database.query(
            "SELECT * FROM attachments WHERE id = ? AND paper_id = ? LIMIT 1;",
            bindings: [.text(id), .text(paperID)]
        )
        return try rows.first.map(Attachment.fromRow)
    }

    public func findPrimaryAttachment(checksum: String) async throws -> Attachment? {
        let trimmed = checksum.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        let rows = try database.query(
            "SELECT * FROM attachments WHERE checksum = ? AND role = ? LIMIT 1;",
            bindings: [.text(trimmed), .text(AttachmentRole.paper.rawValue)]
        )
        return try rows.first.map(Attachment.fromRow)
    }

    public func delete(id: String, paperID: String) async throws {
        try database.executeTransaction { transaction in
            let changes = try transaction.executeReturningChanges(
                "DELETE FROM attachments WHERE id = ? AND paper_id = ?;",
                bindings: [.text(id), .text(paperID)]
            )
            guard changes > 0 else { return }
            for row in try transaction.query(
                "SELECT project_id FROM project_papers WHERE paper_id = ?;", bindings: [.text(paperID)]
            ) {
                try transaction.invalidateProjectSummaries(row.requiredText("project_id"))
            }
        }
    }

    public func attachments(for paperID: String) async throws -> [Attachment] {
        let rows = try database.query(
            "SELECT * FROM attachments WHERE paper_id = ? ORDER BY created_at ASC;",
            bindings: [.text(paperID)]
        )
        return try rows.map(Attachment.fromRow)
    }

    public func mainAttachment(for paper: Paper) async throws -> Attachment? {
        if let mainAttachmentID = paper.mainAttachmentID {
            let rows = try database.query(
                "SELECT * FROM attachments WHERE id = ? AND paper_id = ? AND role = ? LIMIT 1;",
                bindings: [.text(mainAttachmentID), .text(paper.id), .text(AttachmentRole.paper.rawValue)]
            )
            if let attachment = try rows.first.map(Attachment.fromRow) {
                return attachment
            }
        }

        let rows = try database.query(
            "SELECT * FROM attachments WHERE paper_id = ? AND role = ? ORDER BY created_at ASC LIMIT 1;",
            bindings: [.text(paper.id), .text(AttachmentRole.paper.rawValue)]
        )
        return try rows.first.map(Attachment.fromRow)
    }

    public func supplementaryAttachments(for paperID: String) async throws -> [Attachment] {
        let rows = try database.query(
            "SELECT * FROM attachments WHERE paper_id = ? AND role = ? ORDER BY created_at ASC;",
            bindings: [.text(paperID), .text(AttachmentRole.supplementary.rawValue)]
        )
        return try rows.map(Attachment.fromRow)
    }

    public func attachments(for paperID: String, role: AttachmentRole) async throws -> [Attachment] {
        let rows = try database.query(
            "SELECT * FROM attachments WHERE paper_id = ? AND role = ? ORDER BY created_at ASC;",
            bindings: [.text(paperID), .text(role.rawValue)]
        )
        return try rows.map(Attachment.fromRow)
    }
}

private extension Attachment {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(paperID),
            .text(fileName),
            .text(fileType.rawValue),
            .text(role.rawValue),
            .text(relativePath),
            .int(fileSize),
            checksum.map { .text($0) } ?? .null,
            .text(DateCoding.encode(createdAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> Attachment {
        Attachment(
            id: try row.requiredText("id"),
            paperID: try row.requiredText("paper_id"),
            fileName: try row.requiredText("file_name"),
            fileType: AttachmentType(rawValue: try row.requiredText("file_type")) ?? .other,
            role: AttachmentRole(rawValue: row.optionalText("role") ?? "") ?? .supplementary,
            relativePath: try row.requiredText("relative_path"),
            fileSize: try row.requiredInt64("file_size"),
            checksum: row.optionalText("checksum"),
            createdAt: DateCoding.decode(try row.requiredText("created_at"))
        )
    }
}
