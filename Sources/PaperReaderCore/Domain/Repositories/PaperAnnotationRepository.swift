//
//  PaperAnnotationRepository.swift
//  PaperReaderCore
//
//  作用：定义 PDF 阅读标注（高亮、批注、书签）的仓储接口协议。
//  运行：由 SQLitePaperAnnotationRepository 实现，供 UseCase 与 DefaultContextBuilder 调用。
//  输入：paperID、可选 attachmentID 或标注实体/ID。
//  输出：按页码和创建时间排序的 PaperAnnotation 集合或单条记录。
//  注意事项：若传入 attachmentID 为 nil，则列出该论文所有附件上的全部标注。
//

import Foundation

public protocol PaperAnnotationRepository: Sendable {
    func list(paperID: String, attachmentID: String?) async throws -> [PaperAnnotation]
    func find(id: String) async throws -> PaperAnnotation?
    func insert(_ annotation: PaperAnnotation) async throws
    func update(_ annotation: PaperAnnotation) async throws
    func delete(id: String) async throws
}
