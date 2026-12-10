import Foundation

/// 论文笔记实体 — 每篇论文可创建多条独立笔记
public struct PaperNote: Identifiable, Equatable, Sendable {
    public let id: String
    public let paperID: String
    public var title: String
    public var relativePath: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        paperID: String,
        title: String,
        relativePath: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.paperID = paperID
        self.title = title
        self.relativePath = relativePath
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
