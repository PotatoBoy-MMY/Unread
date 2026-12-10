//
//  AttachmentRepository.swift
//  PaperReaderCore
//
//  作用：定义论文主文件及附属文件记录的持久化仓储协议（含基于 SHA-256 校验和的重复导入检索）。
//  运行：由 SQLiteAttachmentRepository 实现，供导入、去重与阅读器调用。
//  输入：Attachment 实体、论文 ID 或 SHA-256 校验和。
//  输出：Attachment 记录列表或单条记录。
//  注意事项：通过协议扩展为外部 Mock 提供默认 findPrimaryAttachment(checksum:) 返回 nil 的向后兼容。
//

import Foundation

public protocol AttachmentRepository: Sendable {
    func insert(_ attachment: Attachment) async throws
    func find(id: String, paperID: String) async throws -> Attachment?
    func findPrimaryAttachment(checksum: String) async throws -> Attachment?
    func delete(id: String, paperID: String) async throws
    func attachments(for paperID: String) async throws -> [Attachment]
    func attachments(for paperID: String, role: AttachmentRole) async throws -> [Attachment]
    func mainAttachment(for paper: Paper) async throws -> Attachment?
    func supplementaryAttachments(for paperID: String) async throws -> [Attachment]
}

public extension AttachmentRepository {
    func findPrimaryAttachment(checksum: String) async throws -> Attachment? {
        nil
    }
}
