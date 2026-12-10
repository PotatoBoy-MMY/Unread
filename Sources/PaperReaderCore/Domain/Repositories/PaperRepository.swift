import Foundation

public protocol PaperRepository: Sendable {
    func insert(_ paper: Paper) async throws
    func update(_ paper: Paper) async throws
    func list() async throws -> [Paper]
    func find(id: String) async throws -> Paper?
    /// 删除指定 ID 的论文
    func delete(id: String) async throws
    /// 仅在论文未被任何项目引用时删除，返回是否实际删除。
    func deleteIfUnreferenced(id: String) async throws -> Bool
}
