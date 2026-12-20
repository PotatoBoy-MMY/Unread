import Foundation

/// 在用户按下发送时固定文件与位置，页码与阅读器一致，从 0 开始。
public struct ProjectReadingLocation: Codable, Equatable, Sendable, Hashable {
    public let paperID: String
    public let attachmentID: String?
    public let pageIndex: Int?

    public init(paperID: String, attachmentID: String?, pageIndex: Int? = nil) {
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.pageIndex = pageIndex.map { max(0, $0) }
    }

    public func matchesFile(_ other: Self) -> Bool {
        paperID == other.paperID && attachmentID == other.attachmentID
    }
}

public enum ProjectQuestionScope: String, Codable, Sendable, CaseIterable {
    case project
    case selectionsOnly
}

/// 会话始终归属项目。阅读焦点是单轮快照，也用于编辑、重新生成和回跳。
public struct ProjectTurnContext: Codable, Equatable, Sendable {
    public let scope: ProjectQuestionScope
    public let current: ProjectReadingLocation?
    public let comparison: ProjectReadingLocation?
    public let previous: ProjectReadingLocation?

    public init(
        scope: ProjectQuestionScope = .project,
        current: ProjectReadingLocation? = nil,
        comparison: ProjectReadingLocation? = nil,
        previous: ProjectReadingLocation? = nil
    ) {
        self.scope = scope
        self.current = scope == .project ? current : nil
        self.comparison = scope == .project ? comparison : nil
        self.previous = scope == .project ? previous : nil
    }
}
