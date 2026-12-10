//
//  LLMProvider.swift
//  PaperReaderCore
//
//  作用：定义客户端直连各家大模型 Provider 的统一请求、消息（含图像附件）、流式事件与响应协议。
//  运行：由 DefaultLLMGateway 及各具体 LLMProvider 实现调用。
//  输入：LLMRequest（模型名、消息列表、温度、输出上限、思考模式、工具定义）。
//  输出：同步 LLMResponse 或异步流式 LLMStream（textDelta / reasoningDelta / completed）。
//  注意事项：新增流式事件或消息字段时需提供默认值并确保所有 Provider 正确透传。
//

import Foundation

public struct LLMImageAttachment: Equatable, Codable, Sendable {
    public let mimeType: String
    public let base64Data: String
    public let sourceLabel: String?

    public init(mimeType: String, base64Data: String, sourceLabel: String? = nil) {
        self.mimeType = mimeType
        self.base64Data = base64Data
        self.sourceLabel = sourceLabel
    }

    public var dataURI: String {
        "data:\(mimeType);base64,\(base64Data)"
    }
}

public struct LLMRequest: Equatable, Sendable {
    public let model: String?
    public let messages: [LLMMessage]
    public let temperature: Double?
    public let maxTokens: Int?
    public let stream: Bool
    public let responseFormat: LLMResponseFormat?
    public let contextRefs: [ContextReference]
    public let thinkingMode: LLMThinkingMode?
    public let thinkingEffort: LLMThinkingEffort?
    public let tools: [LLMTool]

    public init(
        model: String? = nil,
        messages: [LLMMessage],
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        stream: Bool = false,
        responseFormat: LLMResponseFormat? = nil,
        contextRefs: [ContextReference] = [],
        thinkingMode: LLMThinkingMode? = nil,
        thinkingEffort: LLMThinkingEffort? = nil,
        tools: [LLMTool] = []
    ) {
        self.model = model
        self.messages = messages
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.stream = stream
        self.responseFormat = responseFormat
        self.contextRefs = contextRefs
        self.thinkingMode = thinkingMode
        self.thinkingEffort = thinkingEffort
        self.tools = tools
    }
}

public enum LLMResponseFormat: String, Equatable, Sendable {
    case jsonObject
}

public enum LLMThinkingMode: Equatable, Sendable {
    case enabled
    case disabled
}

public enum LLMThinkingEffort: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case low
    case medium
    case high
    case xhigh

    public static let defaultEffort: LLMThinkingEffort = .medium

    public var displayName: String {
        switch self {
        case .low:
            return "低"
        case .medium:
            return "中"
        case .high:
            return "高"
        case .xhigh:
            return "极高"
        }
    }

    public var sliderIndex: Int {
        switch self {
        case .low:
            return 0
        case .medium:
            return 1
        case .high:
            return 2
        case .xhigh:
            return 3
        }
    }

    public static func from(sliderIndex: Int) -> LLMThinkingEffort {
        switch sliderIndex {
        case ..<1:
            return .low
        case 1:
            return .medium
        case 2:
            return .high
        default:
            return .xhigh
        }
    }
}

public enum LLMRole: String, Codable, Sendable {
    case system
    case developer
    case user
    case assistant
    case tool
}

public struct LLMMessage: Equatable, Codable, Sendable {
    public let role: LLMRole
    public let content: String
    public let images: [LLMImageAttachment]
    public let toolCalls: [LLMToolCall]
    public let toolCallID: String?
    public let toolName: String?
    public let toolResultIsError: Bool
    public let reasoningContent: String?
    public let providerPayloads: [String: [LLMJSONValue]]

    public init(
        role: LLMRole,
        content: String,
        images: [LLMImageAttachment] = [],
        toolCalls: [LLMToolCall] = [],
        toolCallID: String? = nil,
        toolName: String? = nil,
        toolResultIsError: Bool = false,
        reasoningContent: String? = nil,
        providerPayloads: [String: [LLMJSONValue]] = [:]
    ) {
        self.role = role
        self.content = content
        self.images = images
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.toolResultIsError = toolResultIsError
        self.reasoningContent = reasoningContent
        self.providerPayloads = providerPayloads
    }
}

public struct TokenUsage: Codable, Equatable, Sendable {
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheHitTokens: Int?
    public let cacheMissTokens: Int?

    public init(
        inputTokens: Int,
        outputTokens: Int,
        cacheHitTokens: Int? = nil,
        cacheMissTokens: Int? = nil
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheHitTokens = cacheHitTokens
        self.cacheMissTokens = cacheMissTokens
    }
}

public struct LLMResponse: Equatable, Sendable {
    public let content: String
    public let finishReason: String?
    public let usage: TokenUsage?
    public let providerMessageID: String?
    public let rawModel: String?
    public let toolCalls: [LLMToolCall]
    public let reasoningContent: String?
    public let providerPayloads: [String: [LLMJSONValue]]

    public init(
        content: String,
        finishReason: String? = nil,
        usage: TokenUsage? = nil,
        providerMessageID: String? = nil,
        rawModel: String? = nil,
        toolCalls: [LLMToolCall] = [],
        reasoningContent: String? = nil,
        providerPayloads: [String: [LLMJSONValue]] = [:]
    ) {
        self.content = content
        self.finishReason = finishReason
        self.usage = usage
        self.providerMessageID = providerMessageID
        self.rawModel = rawModel
        self.toolCalls = toolCalls
        self.reasoningContent = reasoningContent
        self.providerPayloads = providerPayloads
    }
}

public enum LLMStreamEvent: Equatable, Sendable {
    case textDelta(String)
    case reasoningDelta(String)
    case completed(LLMResponse)
}

public typealias LLMStream = AsyncThrowingStream<LLMStreamEvent, Error>

public protocol LLMProvider: Sendable {
    func complete(request: LLMRequest) async throws -> LLMResponse
    func stream(request: LLMRequest) async throws -> LLMStream
}
