import Foundation

/// 论文笔记仓储协议 — 管理论文笔记的持久化
public protocol PaperNoteRepository: Sendable {
    /// 列出指定论文下的所有笔记
    func list(paperID: String) async throws -> [PaperNote]
    /// 按 ID 查找单条笔记
    func find(id: String) async throws -> PaperNote?
    /// 插入新笔记
    func insert(_ note: PaperNote) async throws
    /// 更新已有笔记
    func update(_ note: PaperNote) async throws
    /// 删除指定 ID 的笔记
    func delete(id: String) async throws
}
