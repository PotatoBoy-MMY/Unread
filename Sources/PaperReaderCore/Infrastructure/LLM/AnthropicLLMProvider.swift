//
//  AnthropicLLMProvider.swift
//  PaperReaderCore
//
//  作用：实现 Anthropic Messages API 推理客户端（支持扩展思考、流式 thinking_delta、工具调用与多模态图片输入）。
//  运行：由 LLMProviderFactory 在服务商为 .anthropic 时实例化。
//  输入：LLMRequest（消息、图片附件、思考模式、工具定义）。
//  输出：LLMResponse 或包含 .reasoningDelta / .textDelta / .completed 的 LLMStream。
//  注意事项：启用 thinking 时按 Anthropic 规则保留原样 content_blocks 签名用于工具调用续轮；空 apiKey（本地代理）时省略 x-api-key 头。
//

import Foundation

public final class AnthropicLLMProvider: LLMProvider, @unchecked Sendable {
    private let baseURL: URL
    private let apiKey: String
    private let urlSession: URLSession

    public init(baseURL: URL, apiKey: String, urlSession: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.urlSession = urlSession
    }

    public func complete(request: LLMRequest) async throws -> LLMResponse {
        guard let model = request.model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty else {
            throw AppError.llm("Model name is required.")
        }
        let temperature = try LLMProviderSafety.normalizedTemperature(request.temperature)
        let maxTokens = try LLMProviderSafety.normalizedMaxTokens(request.maxTokens)

        let payload = try AnthropicMessagesRequest(
            model: model,
            messages: request.messages,
            temperature: temperature,
            maxTokens: maxTokens,
            thinkingMode: request.thinkingMode,
            thinkingEffort: request.thinkingEffort,
            tools: request.tools,
            stream: nil
        )

        var urlRequest = URLRequest(url: messagesURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300 // LLM 请求超时 5 分钟
        applyAuthHeader(to: &urlRequest)
        urlRequest.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await urlSession.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.llm("Invalid model provider response.")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                try? JSONDecoder().decode(AnthropicErrorResponse.self, from: data).error.message
            }
        }

        let decoded = try JSONDecoder().decode(AnthropicMessagesResponse.self, from: data)
        let content = decoded.content
            .compactMap { block in
                block.type == "text" ? block.text : nil
            }
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let reasoningContent = decoded.content
            .compactMap { block in
                block.type == "thinking" ? block.thinking : nil
            }
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .emptyAsNil
        let toolCalls = decoded.content.compactMap(\.llmToolCall)
        let thinkingBlocks = decoded.content.compactMap(\.thinkingProviderPayload)
        let providerPayloads: [String: [LLMJSONValue]]
        if thinkingBlocks.isEmpty {
            providerPayloads = [:]
        } else {
            providerPayloads = [AnthropicProviderPayload.contentBlocks: thinkingBlocks]
        }

        guard !content.isEmpty || !toolCalls.isEmpty else {
            throw AppError.llm("Model provider returned empty content.")
        }

        return LLMResponse(
            content: content,
            finishReason: decoded.stopReason,
            usage: decoded.usage.map { TokenUsage(inputTokens: $0.inputTokens, outputTokens: $0.outputTokens) },
            providerMessageID: decoded.id,
            rawModel: decoded.model,
            toolCalls: toolCalls,
            reasoningContent: reasoningContent,
            providerPayloads: providerPayloads
        )
    }

    public func stream(request: LLMRequest) async throws -> LLMStream {
        guard let model = request.model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty else {
            throw AppError.llm("Model name is required.")
        }
        let temperature = try LLMProviderSafety.normalizedTemperature(request.temperature)
        let maxTokens = try LLMProviderSafety.normalizedMaxTokens(request.maxTokens)

        let payload = try AnthropicMessagesRequest(
            model: model,
            messages: request.messages,
            temperature: temperature,
            maxTokens: maxTokens,
            thinkingMode: request.thinkingMode,
            thinkingEffort: request.thinkingEffort,
            tools: request.tools,
            stream: true
        )

        var urlRequest = URLRequest(url: messagesURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300 // LLM 请求超时 5 分钟
        applyAuthHeader(to: &urlRequest)
        urlRequest.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(payload)

        let streamRequest = urlRequest
        let urlSession = self.urlSession
        return LLMStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await urlSession.bytes(for: streamRequest)
                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw AppError.llm("Invalid model provider response.")
                    }

                    guard (200..<300).contains(httpResponse.statusCode) else {
                        let data = try await LLMProviderSafety.collectErrorData(from: bytes, statusCode: httpResponse.statusCode)
                        throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                            try? JSONDecoder().decode(AnthropicErrorResponse.self, from: data).error.message
                        }
                    }

                    var state = AnthropicStreamState()

                    try await ServerSentEventParser.forEachEvent(in: bytes) { event in
                        try Self.handleStreamEvent(event, state: &state, continuation: continuation)
                    }

                    if !state.didComplete, (!state.content.isEmpty || !state.toolCalls.isEmpty) {
                        continuation.yield(.completed(state.response(finishReason: state.stopReason ?? "stream_finished")))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func applyAuthHeader(to request: inout URLRequest) {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }
        request.setValue(trimmed, forHTTPHeaderField: "x-api-key")
    }

    private var messagesURL: URL {
        let normalizedPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalizedPath.hasSuffix("messages") {
            return baseURL
        }
        if normalizedPath.hasSuffix("v1") {
            return baseURL.appendingPathComponent("messages")
        }
        return baseURL.appendingPathComponent("v1").appendingPathComponent("messages")
    }

    private static func handleStreamEvent(
        _ event: ServerSentEvent,
        state: inout AnthropicStreamState,
        continuation: LLMStream.Continuation
    ) throws {
        guard event.data != "[DONE]" else {
            return
        }
        guard let data = event.data.data(using: .utf8) else {
            return
        }

        let decoded = try JSONDecoder().decode(AnthropicStreamEvent.self, from: data)
        if let error = decoded.error {
            throw AppError.llm(LLMProviderSafety.sanitizedProviderMessage(error.message))
        }

        let type = decoded.type ?? event.event
        switch type {
        case "message_start":
            state.providerMessageID = decoded.message?.id
            state.rawModel = decoded.message?.model
            state.inputTokens = decoded.message?.usage?.inputTokens
            state.outputTokens = decoded.message?.usage?.outputTokens
        case "content_block_start":
            if let index = decoded.index, let contentBlock = decoded.contentBlock {
                switch contentBlock.type {
                case "tool_use":
                    state.startToolUse(index: index, id: contentBlock.id, name: contentBlock.name, input: contentBlock.input)
                case "thinking", "redacted_thinking":
                    state.startThinkingBlock(index: index, block: contentBlock.rawValue)
                default:
                    break
                }
            }
        case "content_block_delta":
            if decoded.delta?.type == "text_delta", let text = decoded.delta?.text, !text.isEmpty {
                try LLMProviderSafety.appendAssistantOutput(text, to: &state.content)
                continuation.yield(.textDelta(text))
            } else if decoded.delta?.type == "input_json_delta",
                      let index = decoded.index,
                      let partialJSON = decoded.delta?.partialJSON {
                state.appendToolUseInput(index: index, partialJSON: partialJSON)
            } else if decoded.delta?.type == "thinking_delta",
                      let index = decoded.index,
                      let thinking = decoded.delta?.thinking {
                state.appendThinking(index: index, thinking: thinking)
                if !thinking.isEmpty {
                    continuation.yield(.reasoningDelta(thinking))
                }
            } else if decoded.delta?.type == "signature_delta",
                      let index = decoded.index,
                      let signature = decoded.delta?.signature {
                state.setThinkingSignature(index: index, signature: signature)
            }
        case "message_delta":
            state.stopReason = decoded.delta?.stopReason ?? state.stopReason
            state.outputTokens = decoded.usage?.outputTokens ?? state.outputTokens
        case "message_stop":
            let response = state.response(finishReason: state.stopReason)
            state.didComplete = true
            continuation.yield(.completed(response))
        default:
            break
        }
    }
}

private struct AnthropicMessagesRequest: Encodable {
    let model: String
    let system: String?
    let messages: [AnthropicMessage]
    let temperature: Double?
    let maxTokens: Int
    let thinking: AnthropicThinking?
    let outputConfig: AnthropicOutputConfig?
    let tools: [AnthropicTool]?
    let stream: Bool?

    init(
        model: String,
        messages: [LLMMessage],
        temperature: Double?,
        maxTokens: Int?,
        thinkingMode: LLMThinkingMode?,
        thinkingEffort: LLMThinkingEffort? = nil,
        tools: [LLMTool],
        stream: Bool?
    ) throws {
        self.model = model
        self.system = messages
            .filter { $0.role == .system || $0.role == .developer }
            .map(\.content)
            .joined(separator: "\n\n")
            .emptyAsNil
        self.messages = Self.mergeMessages(messages.compactMap(AnthropicMessage.init(message:)))
        self.tools = tools.map(AnthropicTool.init(tool:)).emptyAsNil
        let resolvedMaxTokens = maxTokens ?? Self.providerRequiredMaxTokens(for: model)
        if thinkingMode == .enabled && Self.supportsThinking(model: model) {
            self.temperature = nil
            if Self.prefersAdaptiveThinking(model: model) {
                self.maxTokens = max(resolvedMaxTokens, 2048)
                self.thinking = AnthropicThinking(type: "adaptive", budgetTokens: nil)
                let effort: String
                switch thinkingEffort ?? .medium {
                case .low:
                    effort = "low"
                case .medium:
                    effort = "medium"
                case .high:
                    effort = "high"
                case .xhigh:
                    effort = Self.supportsMaxEffort(model: model) ? "max" : "high"
                }
                self.outputConfig = AnthropicOutputConfig(effort: effort)
            } else {
                let budgetTokens: Int
                switch thinkingEffort {
                case nil:
                    budgetTokens = 1024
                case .low:
                    budgetTokens = 1024
                case .medium:
                    budgetTokens = 4096
                case .high:
                    budgetTokens = 16_384
                case .xhigh:
                    budgetTokens = 32_768
                }
                self.maxTokens = max(resolvedMaxTokens, budgetTokens + 1024)
                self.thinking = AnthropicThinking(type: "enabled", budgetTokens: budgetTokens)
                self.outputConfig = nil
            }
        } else {
            self.temperature = temperature
            self.maxTokens = resolvedMaxTokens
            self.thinking = nil
            self.outputConfig = nil
        }
        self.stream = stream

        guard !self.messages.isEmpty else {
            throw AppError.llm("At least one user or assistant message is required.")
        }
    }

    enum CodingKeys: String, CodingKey {
        case model
        case system
        case messages
        case temperature
        case maxTokens = "max_tokens"
        case thinking
        case outputConfig = "output_config"
        case tools
        case stream
    }

    private static func mergeMessages(_ messages: [AnthropicMessage]) -> [AnthropicMessage] {
        let userAnchoredMessages = Array(messages.drop(while: { $0.role == "assistant" }))
        return userAnchoredMessages.reduce(into: []) { result, message in
            guard var last = result.popLast() else {
                result.append(message)
                return
            }
            if last.role == message.role {
                last.content = last.content.merging(message.content)
                result.append(last)
            } else {
                result.append(last)
                result.append(message)
            }
        }
    }

    private static func providerRequiredMaxTokens(for model: String) -> Int {
        let normalized = model.lowercased()
        if normalized.contains("sonnet-4") || normalized.contains("4-sonnet") ||
            normalized.contains("sonnet-3-7") || normalized.contains("3-7-sonnet") {
            return 64_000
        }
        if normalized.contains("opus-4") || normalized.contains("4-opus") {
            return 32_000
        }
        if normalized.contains("sonnet-3-5") || normalized.contains("3-5-sonnet") ||
            normalized.contains("haiku-3-5") || normalized.contains("3-5-haiku") {
            return 8_192
        }
        if normalized.contains("opus-3") || normalized.contains("3-opus") ||
            normalized.contains("haiku-3") || normalized.contains("3-haiku") {
            return 4_096
        }
        return LLMProviderSafety.maxOutputTokens
    }

    private static func supportsThinking(model: String) -> Bool {
        let normalized = model.lowercased()
        if normalized.contains("claude-3-5") || normalized.contains("claude-3.5") ||
            normalized.contains("claude-3-opus") || normalized.contains("claude-3-sonnet") ||
            normalized.contains("claude-3-haiku") {
            return false
        }
        return true
    }

    private static func prefersAdaptiveThinking(model: String) -> Bool {
        let normalized = model.lowercased()
        return normalized.contains("claude-4") ||
            normalized.contains("opus-4") ||
            normalized.contains("sonnet-4") ||
            normalized.contains("haiku-4") ||
            normalized.contains("claude-5")
    }

    private static func supportsMaxEffort(model: String) -> Bool {
        let normalized = model.lowercased()
        return normalized.contains("4-6") ||
            normalized.contains("4.6") ||
            normalized.contains("claude-5")
    }
}

private struct AnthropicThinking: Encodable {
    let type: String
    let budgetTokens: Int?

    enum CodingKeys: String, CodingKey {
        case type
        case budgetTokens = "budget_tokens"
    }
}

private struct AnthropicOutputConfig: Encodable {
    let effort: String
}

private enum AnthropicProviderPayload {
    static let contentBlocks = "anthropic.content_blocks"
}

private struct AnthropicTool: Encodable {
    let name: String
    let description: String
    let inputSchema: LLMJSONValue

    init(tool: LLMTool) {
        name = tool.name
        description = tool.description
        inputSchema = LLMToolSchemaNormalizer.normalizedObjectSchema(tool.parameters)
    }

    enum CodingKeys: String, CodingKey {
        case name
        case description
        case inputSchema = "input_schema"
    }
}

private struct AnthropicMessage: Encodable {
    let role: String
    var content: AnthropicMessageContent

    init?(message: LLMMessage) {
        switch message.role {
        case .user:
            role = "user"
            if message.images.isEmpty {
                content = .text(message.content)
            } else {
                var blocks: [AnthropicRequestContentBlock] = []
                if !message.content.isEmpty {
                    blocks.append(.text(message.content))
                }
                for image in message.images {
                    blocks.append(.image(mediaType: image.mimeType, data: image.base64Data))
                }
                content = .blocks(blocks)
            }
        case .assistant:
            role = "assistant"
            if message.toolCalls.isEmpty {
                content = .text(message.content)
            } else {
                var blocks: [AnthropicRequestContentBlock] = []
                blocks += message.providerPayloads[AnthropicProviderPayload.contentBlocks, default: []]
                    .map(AnthropicRequestContentBlock.raw)
                if !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    blocks.append(.text(message.content))
                }
                blocks.append(contentsOf: message.toolCalls.map(AnthropicRequestContentBlock.toolUse))
                content = .blocks(blocks)
            }
        case .tool:
            role = "user"
            guard let toolCallID = message.toolCallID else {
                return nil
            }
            content = .blocks([
                .toolResult(
                    toolUseID: toolCallID,
                    content: message.content,
                    isError: message.toolResultIsError
                )
            ])
        case .system, .developer:
            return nil
        }
    }
}

private enum AnthropicMessageContent: Encodable {
    case text(String)
    case blocks([AnthropicRequestContentBlock])

    func encode(to encoder: Encoder) throws {
        switch self {
        case .text(let text):
            var container = encoder.singleValueContainer()
            try container.encode(text)
        case .blocks(let blocks):
            var container = encoder.singleValueContainer()
            try container.encode(blocks)
        }
    }

    func merging(_ other: AnthropicMessageContent) -> AnthropicMessageContent {
        switch (self, other) {
        case (.text(let left), .text(let right)):
            return .text([left, right].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        case (.blocks(let left), .blocks(let right)):
            return .blocks(left + right)
        case (.text(let left), .blocks(let right)):
            return .blocks(([left].filter { !$0.isEmpty }.map(AnthropicRequestContentBlock.text)) + right)
        case (.blocks(let left), .text(let right)):
            return .blocks(left + [right].filter { !$0.isEmpty }.map(AnthropicRequestContentBlock.text))
        }
    }
}

private struct AnthropicImageSource: Encodable {
    let type = "base64"
    let mediaType: String
    let data: String

    enum CodingKeys: String, CodingKey {
        case type
        case mediaType = "media_type"
        case data
    }
}

private struct AnthropicRequestContentBlock: Encodable {
    let rawValue: LLMJSONValue?
    let type: String
    let text: String?
    let source: AnthropicImageSource?
    let id: String?
    let name: String?
    let input: LLMJSONValue?
    let toolUseID: String?
    let content: String?
    let isError: Bool?

    static func text(_ value: String) -> AnthropicRequestContentBlock {
        AnthropicRequestContentBlock(
            rawValue: nil,
            type: "text",
            text: value,
            source: nil,
            id: nil,
            name: nil,
            input: nil,
            toolUseID: nil,
            content: nil,
            isError: nil
        )
    }

    static func image(mediaType: String, data: String) -> AnthropicRequestContentBlock {
        AnthropicRequestContentBlock(
            rawValue: nil,
            type: "image",
            text: nil,
            source: AnthropicImageSource(mediaType: mediaType, data: data),
            id: nil,
            name: nil,
            input: nil,
            toolUseID: nil,
            content: nil,
            isError: nil
        )
    }

    static func toolUse(_ toolCall: LLMToolCall) -> AnthropicRequestContentBlock {
        AnthropicRequestContentBlock(
            rawValue: nil,
            type: "tool_use",
            text: nil,
            source: nil,
            id: toolCall.id,
            name: toolCall.name,
            input: .object(toolCall.arguments),
            toolUseID: nil,
            content: nil,
            isError: nil
        )
    }

    static func toolResult(toolUseID: String, content: String, isError: Bool) -> AnthropicRequestContentBlock {
        AnthropicRequestContentBlock(
            rawValue: nil,
            type: "tool_result",
            text: nil,
            source: nil,
            id: nil,
            name: nil,
            input: nil,
            toolUseID: toolUseID,
            content: content,
            isError: isError ? true : nil
        )
    }

    static func raw(_ value: LLMJSONValue) -> AnthropicRequestContentBlock {
        AnthropicRequestContentBlock(
            rawValue: value,
            type: "",
            text: nil,
            source: nil,
            id: nil,
            name: nil,
            input: nil,
            toolUseID: nil,
            content: nil,
            isError: nil
        )
    }

    enum CodingKeys: String, CodingKey {
        case type
        case text
        case source
        case id
        case name
        case input
        case toolUseID = "tool_use_id"
        case content
        case isError = "is_error"
    }

    func encode(to encoder: Encoder) throws {
        if let rawValue {
            try rawValue.encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encodeIfPresent(text, forKey: .text)
        try container.encodeIfPresent(source, forKey: .source)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(input, forKey: .input)
        try container.encodeIfPresent(toolUseID, forKey: .toolUseID)
        try container.encodeIfPresent(content, forKey: .content)
        try container.encodeIfPresent(isError, forKey: .isError)
    }
}

private struct AnthropicMessagesResponse: Decodable {
    let id: String?
    let model: String?
    let content: [AnthropicContentBlock]
    let stopReason: String?
    let usage: AnthropicUsage?

    enum CodingKeys: String, CodingKey {
        case id
        case model
        case content
        case stopReason = "stop_reason"
        case usage
    }
}

private struct AnthropicContentBlock: Decodable {
    let rawValue: LLMJSONValue
    let type: String
    let text: String?
    let thinking: String?
    let id: String?
    let name: String?
    let input: LLMJSONValue?

    var llmToolCall: LLMToolCall? {
        guard type == "tool_use", let id, let name else {
            return nil
        }
        return LLMToolCall(id: id, name: name, arguments: input?.objectValue ?? [:])
    }

    var thinkingProviderPayload: LLMJSONValue? {
        switch type {
        case "thinking", "redacted_thinking":
            return rawValue
        default:
            return nil
        }
    }

    enum CodingKeys: String, CodingKey {
        case type
        case text
        case thinking
        case id
        case name
        case input
    }

    init(from decoder: Decoder) throws {
        rawValue = try LLMJSONValue(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        thinking = try container.decodeIfPresent(String.self, forKey: .thinking)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        input = try container.decodeIfPresent(LLMJSONValue.self, forKey: .input)
    }
}

private struct AnthropicUsage: Decodable {
    let inputTokens: Int
    let outputTokens: Int

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
    }
}

private struct AnthropicStreamState {
    var providerMessageID: String?
    var rawModel: String?
    var inputTokens: Int?
    var outputTokens: Int?
    var stopReason: String?
    var toolUseAccumulators: [Int: AnthropicStreamToolUseAccumulator] = [:]
    var thinkingAccumulators: [Int: AnthropicStreamThinkingAccumulator] = [:]
    var content = ""
    var didComplete = false

    var toolCalls: [LLMToolCall] {
        toolUseAccumulators.keys.sorted().compactMap { key in
            toolUseAccumulators[key]?.toolCall
        }
    }

    var providerPayloads: [String: [LLMJSONValue]] {
        let thinkingBlocks = thinkingAccumulators.keys.sorted().compactMap { key in
            thinkingAccumulators[key]?.payload
        }
        guard !thinkingBlocks.isEmpty else {
            return [:]
        }
        return [AnthropicProviderPayload.contentBlocks: thinkingBlocks]
    }

    mutating func startToolUse(index: Int, id: String?, name: String?, input: LLMJSONValue?) {
        var accumulator = toolUseAccumulators[index] ?? AnthropicStreamToolUseAccumulator()
        accumulator.id = id ?? accumulator.id
        accumulator.name = name ?? accumulator.name
        accumulator.input = input ?? accumulator.input
        toolUseAccumulators[index] = accumulator
    }

    mutating func appendToolUseInput(index: Int, partialJSON: String) {
        var accumulator = toolUseAccumulators[index] ?? AnthropicStreamToolUseAccumulator()
        accumulator.partialJSON += partialJSON
        toolUseAccumulators[index] = accumulator
    }

    mutating func startThinkingBlock(index: Int, block: LLMJSONValue) {
        thinkingAccumulators[index] = AnthropicStreamThinkingAccumulator(rawValue: block)
    }

    mutating func appendThinking(index: Int, thinking: String) {
        var accumulator = thinkingAccumulators[index] ?? AnthropicStreamThinkingAccumulator(rawValue: .object(["type": .string("thinking")]))
        accumulator.thinking += thinking
        thinkingAccumulators[index] = accumulator
    }

    mutating func setThinkingSignature(index: Int, signature: String) {
        var accumulator = thinkingAccumulators[index] ?? AnthropicStreamThinkingAccumulator(rawValue: .object(["type": .string("thinking")]))
        accumulator.signature = (accumulator.signature ?? "") + signature
        thinkingAccumulators[index] = accumulator
    }

    func response(finishReason: String?) -> LLMResponse {
        let usage: TokenUsage?
        if let inputTokens, let outputTokens {
            usage = TokenUsage(inputTokens: inputTokens, outputTokens: outputTokens)
        } else {
            usage = nil
        }
        let reasoningText = thinkingAccumulators.keys.sorted()
            .compactMap { thinkingAccumulators[$0]?.thinking }
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .emptyAsNil
        return LLMResponse(
            content: content,
            finishReason: finishReason,
            usage: usage,
            providerMessageID: providerMessageID,
            rawModel: rawModel,
            toolCalls: toolCalls,
            reasoningContent: reasoningText,
            providerPayloads: providerPayloads
        )
    }
}

private struct AnthropicStreamToolUseAccumulator {
    var id: String?
    var name: String?
    var input: LLMJSONValue?
    var partialJSON = ""

    var toolCall: LLMToolCall? {
        guard let id, let name else {
            return nil
        }
        let arguments: [String: LLMJSONValue]
        if !partialJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            arguments = LLMToolCall.decodeArguments(partialJSON)
        } else {
            arguments = input?.objectValue ?? [:]
        }
        return LLMToolCall(id: id, name: name, arguments: arguments)
    }
}

private struct AnthropicStreamThinkingAccumulator {
    var rawValue: LLMJSONValue
    var thinking = ""
    var signature: String?

    var payload: LLMJSONValue {
        guard var object = rawValue.objectValue else {
            return rawValue
        }
        if !thinking.isEmpty {
            object["thinking"] = .string(thinking)
        }
        if let signature {
            object["signature"] = .string(signature)
        }
        return .object(object)
    }
}

private struct AnthropicStreamEvent: Decodable {
    let type: String?
    let index: Int?
    let contentBlock: AnthropicStreamContentBlock?
    let message: AnthropicStreamMessage?
    let delta: AnthropicStreamDelta?
    let usage: AnthropicStreamUsage?
    let error: AnthropicErrorBody?

    enum CodingKeys: String, CodingKey {
        case type
        case index
        case contentBlock = "content_block"
        case message
        case delta
        case usage
        case error
    }
}

private struct AnthropicStreamContentBlock: Decodable {
    let rawValue: LLMJSONValue
    let type: String
    let id: String?
    let name: String?
    let input: LLMJSONValue?

    enum CodingKeys: String, CodingKey {
        case type
        case id
        case name
        case input
    }

    init(from decoder: Decoder) throws {
        rawValue = try LLMJSONValue(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        input = try container.decodeIfPresent(LLMJSONValue.self, forKey: .input)
    }
}

private struct AnthropicStreamMessage: Decodable {
    let id: String?
    let model: String?
    let usage: AnthropicStreamUsage?
}

private struct AnthropicStreamDelta: Decodable {
    let type: String?
    let text: String?
    let partialJSON: String?
    let thinking: String?
    let signature: String?
    let stopReason: String?

    enum CodingKeys: String, CodingKey {
        case type
        case text
        case partialJSON = "partial_json"
        case thinking
        case signature
        case stopReason = "stop_reason"
    }
}

private struct AnthropicStreamUsage: Decodable {
    let inputTokens: Int?
    let outputTokens: Int?

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
    }
}

private struct AnthropicErrorResponse: Decodable {
    let error: AnthropicErrorBody
}

private struct AnthropicErrorBody: Decodable {
    let message: String
}

private extension Data {
    init(collecting bytes: URLSession.AsyncBytes) async throws {
        self.init()
        for try await byte in bytes {
            append(byte)
        }
    }
}

private extension Array {
    var emptyAsNil: [Element]? {
        isEmpty ? nil : self
    }
}

private extension String {
    var emptyAsNil: String? {
        isEmpty ? nil : self
    }
}
