import Foundation

public protocol PaperReadingTimeRepository: Sendable {
    /// 原子累加并返回最新总时长。论文已被删除时返回 nil。
    func addReadingTime(paperID: String, seconds: TimeInterval) async throws -> TimeInterval?
}

public protocol PaperRepository: Sendable {
    func insert(_ paper: Paper) async throws
    func update(_ paper: Paper) async throws
    func recordOpen(paper: Paper, at date: Date) async throws -> Paper
    func list() async throws -> [Paper]
    func find(id: String) async throws -> Paper?
    /// 删除指定 ID 的论文
    func delete(id: String) async throws
    /// 仅在论文未被任何项目引用时删除，返回是否实际删除。
    func deleteIfUnreferenced(id: String) async throws -> Bool
}

public extension PaperRepository {
    func recordOpen(paper: Paper, at date: Date) async throws -> Paper {
        var updated = paper
        updated.lastOpenedAt = date
        if updated.readingStatus == .unread { updated.readingStatus = .reading }
        try await update(updated)
        return updated
    }
}
