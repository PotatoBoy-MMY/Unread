import Foundation

/// 论文笔记存储协议 — 管理笔记文件的读写（通过 relativePath）
public protocol PaperNoteStorage: Sendable {
    /// 生成笔记文件的默认相对路径
    func defaultRelativePath(paperID: String, noteID: String) -> String
    /// 读取笔记文件内容
    func read(relativePath: String) throws -> String
    /// 保存笔记文件内容
    func save(content: String, relativePath: String) throws
    /// 删除笔记文件
    func delete(relativePath: String) throws
}
