//
//  Chat.swift
//  PaperReaderCore
//
//  作用：定义对话会话（单篇论文或项目级）及对话消息领域实体（含思考过程、引用与图片附件）。
//  运行：由 ChatRepository 持久化，并在对话用例和 ChatPanelView 中展示。
//  输入：由数据库行或用户交互事件构造。
//  输出：值类型实体模型。
//  注意事项：新增字段均提供默认值，兼容既有用例与历史数据反序列化。
//

import Foundation

public enum ChatRole: String, Codable, Sendable {
    case user
    case assistant
    case system
    case developer
}

public enum ChatSessionScope: String, Codable, Sendable {
    case paper
    case project
}

public struct ChatMessageAttachment: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case image
    }

    public let id: String
    public let kind: Kind
    public let relativePath: String
    public let mimeType: String
    public let sourceLabel: String?
    public let sourceLocation: ProjectReadingLocation?

    public init(
        id: String = UUID().uuidString,
        kind: Kind = .image,
        relativePath: String,
        mimeType: String,
        sourceLabel: String? = nil,
        sourceLocation: ProjectReadingLocation? = nil
    ) {
        self.id = id
        self.kind = kind
        self.relativePath = relativePath
        self.mimeType = mimeType
        self.sourceLabel = sourceLabel
        self.sourceLocation = sourceLocation
    }
}

public struct ChatSession: Identifiable, Equatable, Sendable {
    public let id: String
    public let paperID: String
    public var projectID: String?
    public var sessionScope: ChatSessionScope
    public var title: String
    public var selectedSkillID: String?
    public var modelProfileID: String?
    public var thinkingEnabled: Bool
    public var thinkingEffort: LLMThinkingEffort
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        paperID: String,
        projectID: String? = nil,
        sessionScope: ChatSessionScope = .paper,
        title: String,
        selectedSkillID: String? = nil,
        modelProfileID: String? = nil,
        thinkingEnabled: Bool = true,
        thinkingEffort: LLMThinkingEffort = .defaultEffort,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.paperID = paperID
        self.projectID = projectID
        self.sessionScope = sessionScope
        self.title = title
        self.selectedSkillID = selectedSkillID
        self.modelProfileID = modelProfileID
        self.thinkingEnabled = thinkingEnabled
        self.thinkingEffort = thinkingEffort
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ChatMessage: Identifiable, Equatable, Sendable {
    public let id: String
    public let sessionID: String
    public let role: ChatRole
    public var content: String
    public var reasoningContent: String?
    public var contextRefs: [ContextReference]
    public var attachments: [ChatMessageAttachment]
    public var tokenUsage: TokenUsage?
    public var contextTrace: ChatContextTrace?
    public var projectTurn: ProjectTurnContext?
    public var createdAt: Date

    public init(
        id: String,
        sessionID: String,
        role: ChatRole,
        content: String,
        reasoningContent: String? = nil,
        contextRefs: [ContextReference] = [],
        attachments: [ChatMessageAttachment] = [],
        tokenUsage: TokenUsage? = nil,
        contextTrace: ChatContextTrace? = nil,
        projectTurn: ProjectTurnContext? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.sessionID = sessionID
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.contextRefs = contextRefs
        self.attachments = attachments
        self.tokenUsage = tokenUsage
        self.contextTrace = contextTrace
        self.projectTurn = projectTurn
        self.createdAt = createdAt
    }
}
