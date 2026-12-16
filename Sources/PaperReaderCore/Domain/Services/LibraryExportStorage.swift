import Foundation

/// 单文件由保存面板确认目标，目录导出则在全部笔记读取成功后才写入最终文件名。
public protocol LibraryExportStorage: Sendable {
    func writeBibliography(_ text: String, to url: URL) throws
    func beginMarkdownExport(in directory: URL) throws -> any MarkdownExportBatch
}

public protocol MarkdownExportBatch {
    func stage(_ text: String, name: String) throws
    func publish() throws
}
