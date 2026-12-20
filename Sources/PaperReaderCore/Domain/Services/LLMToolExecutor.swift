//
//  LLMToolExecutor.swift
//  PaperReaderCore
//
//  作用：定义大语言模型工具执行器协议，规范工具列表的读取与工具调用执行。
//  运行：由 Application/ChatUseCases 依赖，配合 SendChatMessageUseCase 完成多轮对话工具循环。
//  输入：方法参数接收 LLMToolCall 及其上下文。
//  输出：异步返回支持的工具列表或工具执行的 LLMToolResult 结果。
//  注意事项：由于接入了动态 MCP 工具，工具列表的获取变更为异步的 getTools() 方法。
//

import Foundation

public struct LLMToolExecutionContext: Sendable {
    public let session: ChatSession
    public let currentPage: Int
    public let currentAttachmentID: String?
    public let projectID: String?
    public let contextRefs: [ContextReference]
    public let userAttachments: [ChatMessageAttachment]
    public let projectFocus: ProjectReadingLocation?

    public var currentPaperID: String {
        session.sessionScope == .project ? projectFocus?.paperID ?? "" : session.paperID
    }

    public init(
        session: ChatSession,
        currentPage: Int,
        currentAttachmentID: String? = nil,
        projectID: String?,
        contextRefs: [ContextReference],
        userAttachments: [ChatMessageAttachment] = [],
        projectFocus: ProjectReadingLocation? = nil
    ) {
        self.session = session
        self.projectFocus = session.sessionScope == .project ? projectFocus : nil
        self.currentPage = self.projectFocus?.pageIndex ?? currentPage
        self.currentAttachmentID = self.projectFocus?.attachmentID ?? currentAttachmentID
        self.projectID = projectID
        self.contextRefs = contextRefs
        self.userAttachments = userAttachments
    }
}

public protocol LLMToolExecutor: Sendable {
    func getTools() async -> [LLMTool]

    func getTools(for context: LLMToolExecutionContext) async -> [LLMTool]

    func execute(call: LLMToolCall, context: LLMToolExecutionContext) async throws -> LLMToolResult
}

public extension LLMToolExecutor {
    func getTools(for context: LLMToolExecutionContext) async -> [LLMTool] {
        await getTools()
    }
}
