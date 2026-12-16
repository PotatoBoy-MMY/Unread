//
//  ChatCompletionsLLMProvider.swift
//  PaperReaderCore
//
//  作用：实现 OpenAI Chat Completions 兼容协议的通用推理客户端（覆盖 Qwen、GLM、Kimi、MiMo 及本地 / OpenAI 兼容端点）。
//  运行：由 LLMProviderFactory 按服务商或协议配置创建。
//  输入：LLMRequest（消息、图片附件、思考模式、工具定义、采样参数）。
//  输出：LLMResponse 或包含 .reasoningDelta / .textDelta / .completed 的 LLMStream。
//  注意事项：apiKey 为空时不附加 Authorization 头以兼容无鉴权本地服务（Ollama/LM Studio/vLLM）；兼容 reasoning_content 与 reasoning 字段。
//

import Foundation

public final class QwenLLMProvider: LLMProvider, @unchecked Sendable {
    private let client: ChatCompletionsLLMProvider

    public init(baseURL: URL, apiKey: String, urlSession: URLSession = .shared) {
        client = ChatCompletionsLLMProvider(
            baseURL: baseURL,
            apiKey: apiKey,
            providerName: "Qwen",
            dialect: .qwen,
            urlSession: urlSession
        )
    }

    public func complete(request: LLMRequest) async throws -> LLMResponse {
        try await client.complete(request: request)
    }

    public func stream(request: LLMRequest) async throws -> LLMStream {
        try await client.stream(request: request)
    }
}

public final class GLMLLMProvider: LLMProvider, @unchecked Sendable {
    private let client: ChatCompletionsLLMProvider

    public init(baseURL: URL, apiKey: String, urlSession: URLSession = .shared) {
        client = ChatCompletionsLLMProvider(
            baseURL: baseURL,
            apiKey: apiKey,
            providerName: "GLM",
            dialect: .glm,
            urlSession: urlSession
        )
    }

    public func complete(request: LLMRequest) async throws -> LLMResponse {
        try await client.complete(request: request)
    }

    public func stream(request: LLMRequest) async throws -> LLMStream {
        try await client.stream(request: request)
    }
}

public final class KimiLLMProvider: LLMProvider, @unchecked Sendable {
    private let client: ChatCompletionsLLMProvider

    public init(baseURL: URL, apiKey: String, urlSession: URLSession = .shared) {
        client = ChatCompletionsLLMProvider(
            baseURL: baseURL,
            apiKey: apiKey,
            providerName: "Kimi",
            dialect: .standard,
            urlSession: urlSession
        )
    }

    public func complete(request: LLMRequest) async throws -> LLMResponse {
        try await client.complete(request: request)
    }

    public func stream(request: LLMRequest) async throws -> LLMStream {
        try await client.stream(request: request)
    }
}

public final class MiMoLLMProvider: LLMProvider, @unchecked Sendable {
    private let client: ChatCompletionsLLMProvider

    public init(baseURL: URL, apiKey: String, urlSession: URLSession = .shared) {
        client = ChatCompletionsLLMProvider(
            baseURL: baseURL,
            apiKey: apiKey,
            providerName: "MiMo",
            dialect: .standard,
            urlSession: urlSession
        )
    }

    public func complete(request: LLMRequest) async throws -> LLMResponse {
        try await client.complete(request: request)
    }

    public func stream(request: LLMRequest) async throws -> LLMStream {
        try await client.stream(request: request)
    }
}

public final class ChatCompletionsLLMProvider: LLMProvider, @unchecked Sendable {
    public enum Dialect {
        case standard
        case qwen
        case glm
    }

    private let baseURL: URL
    private let apiKey: String
    private let providerName: String
    private let dialect: Dialect
    private let urlSession: URLSession

    public init(baseURL: URL, apiKey: String, providerName: String = "OpenAI 兼容", dialect: Dialect = .standard, urlSession: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.providerName = providerName
        self.dialect = dialect
        self.urlSession = urlSession
    }

    public func complete(request: LLMRequest) async throws -> LLMResponse {
        guard let model = request.model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty else {
            throw AppError.llm("模型名称不能为空。")
        }
        let temperature = try LLMProviderSafety.normalizedTemperature(request.temperature)
        let maxTokens = try LLMProviderSafety.normalizedMaxTokens(request.maxTokens)

        let reasoningEffort = standardReasoningEffort(from: request.thinkingMode, thinkingEffort: request.thinkingEffort, model: model)
        let resolvedTemperature = effectiveTemperature(temperature, thinkingMode: request.thinkingMode, reasoningEffort: reasoningEffort, model: model)
        var urlRequest = URLRequest(url: completionURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300 // LLM 请求超时 5 分钟
        applyAuthHeader(to: &urlRequest)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(ChatCompletionsRequest(
            model: model,
            messages: request.messages.map(ChatCompletionRequestMessage.init(message:)),
            temperature: resolvedTemperature,
            maxTokens: maxTokens,
            stream: false,
            streamOptions: nil,
            responseFormat: request.responseFormat.map(ChatCompletionResponseFormat.init(responseFormat:)),
            enableThinking: qwenEnableThinking(from: request.thinkingMode),
            thinkingBudget: qwenThinkingBudget(from: request.thinkingMode, thinkingEffort: request.thinkingEffort),
            thinking: glmThinking(from: request.thinkingMode),
            reasoningEffort: reasoningEffort,
            tools: request.tools.map(ChatCompletionTool.init(tool:)).emptyAsNil,
            toolChoice: request.tools.isEmpty ? nil : "auto",
            toolStream: nil
        ))

        let (data, response) = try await urlSession.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.llm("无效的模型提供商响应。")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                try? JSONDecoder().decode(ChatCompletionErrorResponse.self, from: data).error.message
            }
        }

        let decoded = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        guard let choice = decoded.choices.first else {
            throw AppError.llm("\(providerName) 未返回任何选择项。")
        }
        let content = choice.message?.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let toolCalls = choice.message?.toolCalls?.map(\.llmToolCall) ?? []
        guard !content.isEmpty || !toolCalls.isEmpty else {
            throw AppError.llm("\(providerName) returned empty content.")
        }

        return LLMResponse(
            content: content,
            finishReason: choice.finishReason,
            usage: decoded.usage?.tokenUsage,
            providerMessageID: decoded.id,
            rawModel: decoded.model,
            toolCalls: toolCalls,
            reasoningContent: choice.message?.effectiveReasoning
        )
    }

    public func stream(request: LLMRequest) async throws -> LLMStream {
        guard let model = request.model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty else {
            throw AppError.llm("模型名称不能为空。")
        }
        let temperature = try LLMProviderSafety.normalizedTemperature(request.temperature)
        let maxTokens = try LLMProviderSafety.normalizedMaxTokens(request.maxTokens)

        let reasoningEffort = standardReasoningEffort(from: request.thinkingMode, thinkingEffort: request.thinkingEffort, model: model)
        let resolvedTemperature = effectiveTemperature(temperature, thinkingMode: request.thinkingMode, reasoningEffort: reasoningEffort, model: model)
        var urlRequest = URLRequest(url: completionURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300 // LLM 请求超时 5 分钟
        applyAuthHeader(to: &urlRequest)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(ChatCompletionsRequest(
            model: model,
            messages: request.messages.map(ChatCompletionRequestMessage.init(message:)),
            temperature: resolvedTemperature,
            maxTokens: maxTokens,
            stream: true,
            streamOptions: ChatCompletionStreamOptions(includeUsage: true),
            responseFormat: request.responseFormat.map(ChatCompletionResponseFormat.init(responseFormat:)),
            enableThinking: qwenEnableThinking(from: request.thinkingMode),
            thinkingBudget: qwenThinkingBudget(from: request.thinkingMode, thinkingEffort: request.thinkingEffort),
            thinking: glmThinking(from: request.thinkingMode),
            reasoningEffort: reasoningEffort,
            tools: request.tools.map(ChatCompletionTool.init(tool:)).emptyAsNil,
            toolChoice: request.tools.isEmpty ? nil : "auto",
            toolStream: glmToolStreamEnabled(tools: request.tools)
        ))

        let streamRequest = urlRequest
        let urlSession = self.urlSession
        let providerName = self.providerName
        return LLMStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await urlSession.bytes(for: streamRequest)
                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw AppError.llm("无效的模型提供商响应。")
                    }

                    guard (200..<300).contains(httpResponse.statusCode) else {
                        let data = try await LLMProviderSafety.collectErrorData(from: bytes, statusCode: httpResponse.statusCode)
                        throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                            try? JSONDecoder().decode(ChatCompletionErrorResponse.self, from: data).error.message
                        }
                    }

                    var state = ChatCompletionStreamState()

                    try await ServerSentEventParser.forEachEvent(in: bytes) { event in
                        try Self.handleStreamEvent(event, state: &state, continuation: continuation, providerName: providerName)
                    }

                    if !state.didComplete, (!state.content.isEmpty || !state.toolCalls.isEmpty) {
                        continuation.yield(.completed(state.response(finishReason: state.finishReason ?? "stream_finished")))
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

    private var completionURL: URL {
        let normalizedPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalizedPath.hasSuffix("chat/completions") {
            return baseURL
        }
        return baseURL.appendingPathComponent("chat").appendingPathComponent("completions")
    }

    private func applyAuthHeader(to request: inout URLRequest) {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }
        request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
    }

    private func qwenEnableThinking(from thinkingMode: LLMThinkingMode?) -> Bool? {
        guard dialect == .qwen, let thinkingMode else {
            return nil
        }
        return thinkingMode == .enabled
    }

    private func qwenThinkingBudget(from thinkingMode: LLMThinkingMode?, thinkingEffort: LLMThinkingEffort?) -> Int? {
        guard dialect == .qwen, thinkingMode == .enabled, let thinkingEffort else {
            return nil
        }
        switch thinkingEffort {
        case .low:
            return 2_048
        case .medium:
            return 8_192
        case .high:
            return 16_384
        case .xhigh:
            return nil
        }
    }

    private func standardReasoningEffort(
        from thinkingMode: LLMThinkingMode?,
        thinkingEffort: LLMThinkingEffort?,
        model: String
    ) -> String? {
        guard dialect == .standard, providerName == "OpenAI", let thinkingMode else {
            return nil
        }
        let normalized = model.lowercased()
        let isOpenAIReasoningModel = normalized.hasPrefix("o1") ||
            normalized.hasPrefix("o3") ||
            normalized.hasPrefix("o4") ||
            normalized.contains("gpt-5") ||
            normalized.contains("gpt-6") ||
            normalized.contains("codex")
        guard isOpenAIReasoningModel else {
            return nil
        }
        switch thinkingMode {
        case .enabled:
            switch thinkingEffort ?? .medium {
            case .low:
                return "low"
            case .medium:
                return "medium"
            case .high:
                return "high"
            case .xhigh:
                let supportsXHigh = normalized.contains("gpt-5.2") ||
                    normalized.contains("gpt-5.3") ||
                    normalized.contains("gpt-5.4") ||
                    normalized.contains("gpt-5.5") ||
                    normalized.contains("gpt-6") ||
                    normalized.contains("codex")
                return supportsXHigh ? "xhigh" : "high"
            }
        case .disabled:
            let supportsNone = normalized.contains("gpt-5.1") ||
                normalized.contains("gpt-5.2") ||
                normalized.contains("gpt-5.3") ||
                normalized.contains("gpt-5.4") ||
                normalized.contains("gpt-5.5") ||
                normalized.contains("gpt-6")
            return supportsNone ? "none" : nil
        }
    }

    private func effectiveTemperature(
        _ temperature: Double?,
        thinkingMode: LLMThinkingMode?,
        reasoningEffort: String?,
        model: String
    ) -> Double? {
        switch dialect {
        case .qwen, .glm:
            return thinkingMode == .enabled ? nil : temperature
        case .standard:
            if reasoningEffort != nil {
                return nil
            }
            if providerName == "Kimi" {
                let normalized = model.lowercased()
                if normalized.contains("k2.5") || normalized.contains("thinking") {
                    return nil
                }
            }
            return temperature
        }
    }

    private func glmThinking(from thinkingMode: LLMThinkingMode?) -> ChatCompletionThinking? {
        guard dialect == .glm, let thinkingMode else {
            return nil
        }
        return ChatCompletionThinking(
            type: thinkingMode == .enabled ? "enabled" : "disabled",
            clearThinking: thinkingMode == .disabled ? true : nil
        )
    }

    private func glmToolStreamEnabled(tools: [LLMTool]) -> Bool? {
        guard dialect == .glm, !tools.isEmpty else {
            return nil
        }
        return true
    }

    private static func handleStreamEvent(
        _ event: ServerSentEvent,
        state: inout ChatCompletionStreamState,
        continuation: LLMStream.Continuation,
        providerName: String
    ) throws {
        let payloads = streamPayloads(from: event.data)
        for payload in payloads {
            try handleStreamPayload(payload, state: &state, continuation: continuation, providerName: providerName)
        }
    }

    private static func streamPayloads(from data: String) -> [String] {
        data.split(omittingEmptySubsequences: false) { character in
            character == "\r" || character == "\n"
        }
        .compactMap { segment in
            let trimmed = String(segment).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return nil
            }
            if trimmed.hasPrefix("data:") {
                let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
                return payload.isEmpty ? nil : payload
            }
            return trimmed
        }
    }

    private static func handleStreamPayload(
        _ payload: String,
        state: inout ChatCompletionStreamState,
        continuation: LLMStream.Continuation,
        providerName: String
    ) throws {
        if payload == "[DONE]" {
            guard !state.didComplete else {
                return
            }
            state.didComplete = true
            continuation.yield(.completed(state.response(finishReason: state.finishReason)))
            return
        }

        guard let data = payload.data(using: .utf8) else {
            return
        }

        if let error = try? JSONDecoder().decode(ChatCompletionErrorResponse.self, from: data) {
            throw AppError.llm(LLMProviderSafety.sanitizedProviderMessage(error.error.message))
        }

        let decoded: ChatCompletionStreamChunk
        do {
            decoded = try JSONDecoder().decode(ChatCompletionStreamChunk.self, from: data)
        } catch {
            if LLMProviderSafety.isBenignStreamMetadataObject(data) {
                return
            }
            throw LLMProviderSafety.unsupportedStreamEvent(providerName: providerName)
        }

        state.providerMessageID = decoded.id ?? state.providerMessageID
        state.rawModel = decoded.model ?? state.rawModel
        if let usage = decoded.usage?.tokenUsage {
            state.usage = usage
        }

        for choice in decoded.choices ?? [] {
            if let reasoning = choice.delta?.effectiveReasoning, !reasoning.isEmpty {
                state.reasoningContent += reasoning
                continuation.yield(.reasoningDelta(reasoning))
            }
            if let delta = choice.delta?.content, !delta.isEmpty {
                try LLMProviderSafety.appendAssistantOutput(delta, to: &state.content)
                continuation.yield(.textDelta(delta))
            }
            state.appendToolCallDeltas(choice.delta?.toolCalls ?? [])
            state.finishReason = choice.finishReason ?? state.finishReason
        }
    }
}

private struct ChatCompletionsRequest: Encodable {
    let model: String
    let messages: [ChatCompletionRequestMessage]
    let temperature: Double?
    let maxTokens: Int?
    let stream: Bool
    let streamOptions: ChatCompletionStreamOptions?
    let responseFormat: ChatCompletionResponseFormat?
    let enableThinking: Bool?
    let thinkingBudget: Int?
    let thinking: ChatCompletionThinking?
    let reasoningEffort: String?
    let tools: [ChatCompletionTool]?
    let toolChoice: String?
    let toolStream: Bool?

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case maxTokens = "max_tokens"
        case stream
        case streamOptions = "stream_options"
        case responseFormat = "response_format"
        case enableThinking = "enable_thinking"
        case thinkingBudget = "thinking_budget"
        case thinking
        case reasoningEffort = "reasoning_effort"
        case tools
        case toolChoice = "tool_choice"
        case toolStream = "tool_stream"
    }
}

private struct ChatCompletionRequestMessage: Encodable {
    let role: String
    let content: LLMJSONValue?
    let reasoningContent: String?
    let toolCalls: [ChatCompletionToolCall]?
    let toolCallID: String?

    init(message: LLMMessage) {
        switch message.role {
        case .developer:
            role = "system"
        case .tool:
            role = "tool"
        default:
            role = message.role.rawValue
        }

        if message.role == .user && !message.images.isEmpty {
            var parts: [LLMJSONValue] = []
            if !message.content.isEmpty {
                parts.append(.object([
                    "type": .string("text"),
                    "text": .string(message.content)
                ]))
            }
            for image in message.images {
                parts.append(.object([
                    "type": .string("image_url"),
                    "image_url": .object([
                        "url": .string("data:\(image.mimeType);base64,\(image.base64Data)")
                    ])
                ]))
            }
            content = .array(parts)
        } else if message.role == .tool {
            content = .string(message.content.isEmpty ? "(empty)" : message.content)
        } else {
            content = message.content.emptyAsNil.map(LLMJSONValue.string)
        }

        reasoningContent = message.reasoningContent
        toolCalls = message.toolCalls.map(ChatCompletionToolCall.init(toolCall:)).emptyAsNil
        toolCallID = message.toolCallID
    }

    enum CodingKeys: String, CodingKey {
        case role
        case content
        case reasoningContent = "reasoning_content"
        case toolCalls = "tool_calls"
        case toolCallID = "tool_call_id"
    }
}

private struct ChatCompletionMessage: Decodable {
    let role: String?
    let content: String?
    let reasoningContent: String?
    let reasoning: String?
    let toolCalls: [ChatCompletionToolCall]?

    var effectiveReasoning: String? {
        reasoningContent?.emptyAsNil ?? reasoning?.emptyAsNil
    }

    enum CodingKeys: String, CodingKey {
        case role
        case content
        case reasoningContent = "reasoning_content"
        case reasoning
        case toolCalls = "tool_calls"
    }
}

private struct ChatCompletionTool: Encodable {
    let type = "function"
    let function: ChatCompletionToolFunction

    init(tool: LLMTool) {
        function = ChatCompletionToolFunction(
            name: tool.name,
            description: tool.description,
            parameters: LLMToolSchemaNormalizer.normalizedObjectSchema(tool.parameters)
        )
    }
}

private struct ChatCompletionToolFunction: Codable {
    let name: String
    let description: String?
    let parameters: LLMJSONValue?
    let arguments: String?

    init(name: String, description: String?, parameters: LLMJSONValue?) {
        self.name = name
        self.description = description
        self.parameters = parameters
        self.arguments = nil
    }

    init(name: String, description: String?, parameters: LLMJSONValue?, arguments: String?) {
        self.name = name
        self.description = description
        self.parameters = parameters
        self.arguments = arguments
    }
}

private struct ChatCompletionToolCall: Codable {
    let id: String
    let type: String?
    let function: ChatCompletionToolFunction

    init(toolCall: LLMToolCall) {
        id = toolCall.id
        type = "function"
        function = ChatCompletionToolFunction(
            name: toolCall.name,
            description: nil,
            parameters: nil,
            arguments: toolCall.argumentsJSONString
        )
    }

    var llmToolCall: LLMToolCall {
        LLMToolCall(
            id: id,
            name: function.name,
            arguments: LLMToolCall.decodeArguments(function.arguments)
        )
    }
}

private struct ChatCompletionStreamOptions: Encodable {
    let includeUsage: Bool

    enum CodingKeys: String, CodingKey {
        case includeUsage = "include_usage"
    }
}

private struct ChatCompletionResponseFormat: Encodable {
    let type: String

    init(responseFormat: LLMResponseFormat) {
        switch responseFormat {
        case .jsonObject:
            type = "json_object"
        }
    }
}

private struct ChatCompletionThinking: Encodable {
    let type: String
    let clearThinking: Bool?

    enum CodingKeys: String, CodingKey {
        case type
        case clearThinking = "clear_thinking"
    }
}

private struct ChatCompletionResponse: Decodable {
    let id: String?
    let model: String?
    let choices: [ChatCompletionChoice]
    let usage: ChatCompletionUsage?
}

private struct ChatCompletionChoice: Decodable {
    let message: ChatCompletionMessage?
    let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case message
        case finishReason = "finish_reason"
    }
}

private struct ChatCompletionUsage: Decodable {
    let promptTokens: Int?
    let completionTokens: Int?
    let promptTokenDetails: ChatCompletionPromptTokenDetails?

    var tokenUsage: TokenUsage? {
        guard let promptTokens, let completionTokens else {
            return nil
        }
        return TokenUsage(
            inputTokens: promptTokens,
            outputTokens: completionTokens,
            cacheHitTokens: promptTokenDetails?.cachedTokens
        )
    }

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case promptTokenDetails = "prompt_tokens_details"
    }
}

private struct ChatCompletionPromptTokenDetails: Decodable {
    let cachedTokens: Int?

    enum CodingKeys: String, CodingKey {
        case cachedTokens = "cached_tokens"
    }
}

private struct ChatCompletionStreamState {
    var providerMessageID: String?
    var rawModel: String?
    var finishReason: String?
    var usage: TokenUsage?
    var reasoningContent = ""
    var toolCallAccumulators: [Int: ChatCompletionStreamToolCallAccumulator] = [:]
    var content = ""
    var didComplete = false

    var toolCalls: [LLMToolCall] {
        toolCallAccumulators.keys.sorted().compactMap { key in
            toolCallAccumulators[key]?.toolCall(slotIndex: key)
        }
    }

    mutating func appendToolCallDeltas(_ deltas: [ChatCompletionStreamToolCallDelta]) {
        for (offset, delta) in deltas.enumerated() {
            let incomingID = delta.id?.trimmingCharacters(in: .whitespacesAndNewlines)
            let nonEmptyID = (incomingID?.isEmpty == false) ? incomingID : nil

            var targetIndex: Int
            if let nonEmptyID,
               let matchedIndex = toolCallAccumulators.first(where: { $0.value.id == nonEmptyID })?.key {
                targetIndex = matchedIndex
            } else {
                targetIndex = delta.index ?? offset
                if let existing = toolCallAccumulators[targetIndex], let nonEmptyID {
                    let hasDifferentID = existing.id != nil && existing.id != nonEmptyID
                    let alreadyStartedUnnamedCall = existing.id == nil && (!existing.name.isEmpty || !existing.arguments.isEmpty)
                    if hasDifferentID || alreadyStartedUnnamedCall {
                        targetIndex = (toolCallAccumulators.keys.max() ?? -1) + 1
                    }
                }
            }

            var accumulator = toolCallAccumulators[targetIndex] ?? ChatCompletionStreamToolCallAccumulator()
            accumulator.append(delta)
            toolCallAccumulators[targetIndex] = accumulator
        }
    }

    func response(finishReason: String?) -> LLMResponse {
        LLMResponse(
            content: content,
            finishReason: finishReason,
            usage: usage,
            providerMessageID: providerMessageID,
            rawModel: rawModel,
            toolCalls: toolCalls,
            reasoningContent: reasoningContent.emptyAsNil
        )
    }
}

private struct ChatCompletionStreamToolCallAccumulator {
    var id: String?
    var name = ""
    var arguments = ""

    mutating func append(_ delta: ChatCompletionStreamToolCallDelta) {
        if let incomingID = delta.id?.trimmingCharacters(in: .whitespacesAndNewlines), !incomingID.isEmpty {
            id = incomingID
        }
        name += delta.function?.name ?? ""
        arguments += delta.function?.arguments ?? ""
    }

    func toolCall(slotIndex: Int) -> LLMToolCall? {
        guard !name.isEmpty else {
            return nil
        }
        let resolvedID = (id?.isEmpty == false) ? id! : "call_\(slotIndex)"
        return LLMToolCall(id: resolvedID, name: name, arguments: LLMToolCall.decodeArguments(arguments))
    }
}

private struct ChatCompletionStreamToolCallDelta: Decodable {
    let index: Int?
    let id: String?
    let function: ChatCompletionStreamToolFunctionDelta?
}

private struct ChatCompletionStreamToolFunctionDelta: Decodable {
    let name: String?
    let arguments: String?
}

private struct ChatCompletionStreamChunk: Decodable {
    let id: String?
    let model: String?
    let choices: [ChatCompletionStreamChoice]?
    let usage: ChatCompletionUsage?
}

private struct ChatCompletionStreamChoice: Decodable {
    let delta: ChatCompletionStreamDelta?
    let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case delta
        case finishReason = "finish_reason"
    }
}

private struct ChatCompletionStreamDelta: Decodable {
    let content: String?
    let reasoningContent: String?
    let reasoning: String?
    let toolCalls: [ChatCompletionStreamToolCallDelta]?

    var effectiveReasoning: String? {
        reasoningContent?.emptyAsNil ?? reasoning?.emptyAsNil
    }

    enum CodingKeys: String, CodingKey {
        case content
        case reasoningContent = "reasoning_content"
        case reasoning
        case toolCalls = "tool_calls"
    }
}

private struct ChatCompletionErrorResponse: Decodable {
    let error: ChatCompletionErrorBody
}

private struct ChatCompletionErrorBody: Decodable {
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
