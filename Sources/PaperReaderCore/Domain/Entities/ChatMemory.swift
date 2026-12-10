import Foundation

public struct ChatSessionSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public let sessionID: String
    public var summary: String
    public var summarizedMessageCount: Int
    public var lastSummarizedMessageID: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        sessionID: String,
        summary: String,
        summarizedMessageCount: Int,
        lastSummarizedMessageID: String?,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.sessionID = sessionID
        self.summary = summary
        self.summarizedMessageCount = summarizedMessageCount
        self.lastSummarizedMessageID = lastSummarizedMessageID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ProjectContextSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public let projectID: String
    public var summary: String
    public var sourceSessionIDs: [String]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        projectID: String,
        summary: String,
        sourceSessionIDs: [String],
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.projectID = projectID
        self.summary = summary
        self.sourceSessionIDs = sourceSessionIDs
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
