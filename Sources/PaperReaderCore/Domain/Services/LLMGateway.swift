//
//  LLMGateway.swift
//  PaperReaderCore
//
//  作用：定义本地 LLM 网关请求结构与统一推理分发协议（支持思考模式、推理强度及工具调用）。
//  运行：由 DefaultLLMGateway 实现，被对话、记忆摘要与 Skill 笔记生成用例调用。
//  输入：模型档案 ID、思考开关、推理强度、组装后的上下文、响应格式与工具列表。
//  输出：单次 LLMResponse 或流式 LLMStream。
//  注意事项：新增参数需提供默认值，确保既有调用方与测试保持兼容。
//

import Foundation

public struct LLMGatewayRequest: Sendable {
    public let modelProfileID: String?
    public let thinkingEnabled: Bool
    public let thinkingEffort: LLMThinkingEffort?
    public let context: LLMContext
    public let responseFormat: LLMResponseFormat?
    public let tools: [LLMTool]
    public let clientRequestID: String?

    public init(
        modelProfileID: String?,
        thinkingEnabled: Bool = false,
        thinkingEffort: LLMThinkingEffort? = nil,
        context: LLMContext,
        responseFormat: LLMResponseFormat? = nil,
        tools: [LLMTool] = [],
        clientRequestID: String? = nil
    ) {
        self.modelProfileID = modelProfileID
        self.thinkingEnabled = thinkingEnabled
        self.thinkingEffort = thinkingEffort
        self.context = context
        self.responseFormat = responseFormat
        self.tools = tools
        self.clientRequestID = clientRequestID
    }
}

public protocol LLMGateway: Sendable {
    func complete(request: LLMGatewayRequest) async throws -> LLMResponse
    func stream(request: LLMGatewayRequest) async throws -> LLMStream
}
