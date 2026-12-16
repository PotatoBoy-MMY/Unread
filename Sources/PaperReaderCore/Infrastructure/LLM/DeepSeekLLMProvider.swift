//
//  DeepSeekLLMProvider.swift
//  PaperReaderCore
//
//  作用：实现 DeepSeek Chat Completions 推理客户端（含 thinking 模式、工具调用与思考流式增量）。
//  运行：由 LLMProviderFactory 在服务商为 .deepSeek 时实例化。
//  输入：LLMRequest（模型名、消息、思考模式、工具定义）。
//  输出：LLMResponse 或包含 .reasoningDelta / .textDelta / .completed 的 LLMStream。
//  注意事项：启用 thinking 时按 DeepSeek API 规则不传 temperature，流式解析需发出 .reasoningDelta；空 apiKey 时省略 Authorization 头。
//

import Foundation

public final class DeepSeekLLMProvider: LLMProvider, @unchecked Sendable {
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

        var urlRequest = URLRequest(url: completionURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300 // LLM 请求超时 5 分钟
        applyAuthHeader(to: &urlRequest)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(DeepSeekChatCompletionRequest(
            model: model,
            messages: request.messages.map(DeepSeekRequestMessage.init(message:)),
            temperature: request.thinkingMode == .enabled ? nil : temperature,
            maxTokens: maxTokens,
            stream: false,
            streamOptions: nil,
            responseFormat: request.responseFormat.map(DeepSeekResponseFormat.init(responseFormat:)),
            thinking: DeepSeekThinking(thinkingMode: request.thinkingMode),
            reasoningEffort: Self.reasoningEffort(for: request.thinkingMode, effort: request.thinkingEffort),
            tools: request.tools.map(DeepSeekTool.init(tool:)).emptyAsNil,
            toolChoice: request.tools.isEmpty ? nil : "auto"
        ))

        let (data, response) = try await urlSession.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.llm("Invalid model provider response.")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                try? JSONDecoder().decode(DeepSeekErrorResponse.self, from: data).error.message
            }
        }

        let decoded = try JSONDecoder().decode(DeepSeekChatCompletionResponse.self, from: data)
        guard let choice = decoded.choices.first else {
            throw AppError.llm("Model provider returned no choices.")
        }
        let content = choice.message.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let toolCalls = choice.message.toolCalls?.map(\.llmToolCall) ?? []
        guard !content.isEmpty || !toolCalls.isEmpty else {
            throw AppError.llm("Model provider returned no choices.")
        }

        return LLMResponse(
            content: content,
            finishReason: choice.finishReason,
            usage: decoded.usage?.tokenUsage,
            providerMessageID: decoded.id,
            rawModel: decoded.model,
            toolCalls: toolCalls,
            reasoningContent: choice.message.reasoningContent
        )
    }

    public func stream(request: LLMRequest) async throws -> LLMStream {
        guard let model = request.model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty else {
            throw AppError.llm("Model name is required.")
        }
        let temperature = try LLMProviderSafety.normalizedTemperature(request.temperature)
        let maxTokens = try LLMProviderSafety.normalizedMaxTokens(request.maxTokens)

        var urlRequest = URLRequest(url: completionURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300 // LLM 请求超时 5 分钟
        applyAuthHeader(to: &urlRequest)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(DeepSeekChatCompletionRequest(
            model: model,
            messages: request.messages.map(DeepSeekRequestMessage.init(message:)),
            temperature: request.thinkingMode == .enabled ? nil : temperature,
            maxTokens: maxTokens,
            stream: true,
            streamOptions: DeepSeekStreamOptions(includeUsage: true),
            responseFormat: request.responseFormat.map(DeepSeekResponseFormat.init(responseFormat:)),
            thinking: DeepSeekThinking(thinkingMode: request.thinkingMode),
            reasoningEffort: Self.reasoningEffort(for: request.thinkingMode, effort: request.thinkingEffort),
            tools: request.tools.map(DeepSeekTool.init(tool:)).emptyAsNil,
            toolChoice: request.tools.isEmpty ? nil : "auto"
        ))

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
                            try? JSONDecoder().decode(DeepSeekErrorResponse.self, from: data).error.message
                        }
                    }

                    var state = DeepSeekStreamState()

                    try await ServerSentEventParser.forEachEvent(in: bytes) { event in
                        try Self.handleStreamEvent(event, state: &state, continuation: continuation)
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

    private func applyAuthHeader(to request: inout URLRequest) {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }
        request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
    }

    private var completionURL: URL {
        let normalizedPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalizedPath.hasSuffix("chat/completions") {
            return baseURL
        }
        if normalizedPath.hasSuffix("v1") {
            return baseURL.appendingPathComponent("chat").appendingPathComponent("completions")
        }
        return baseURL.appendingPathComponent("chat").appendingPathComponent("completions")
    }

    private static func reasoningEffort(for thinkingMode: LLMThinkingMode?, effort: LLMThinkingEffort?) -> String? {
        guard thinkingMode == .enabled else {
            return nil
        }
        switch effort {
        case nil:
            return "high"
        case .low:
            return "low"
        case .medium:
            return "medium"
        case .high, .xhigh:
            return "high"
        }
    }

    private static func handleStreamEvent(
        _ event: ServerSentEvent,
        state: inout DeepSeekStreamState,
        continuation: LLMStream.Continuation
    ) throws {
        for payload in streamPayloads(from: event.data) {
            try handleStreamPayload(payload, state: &state, continuation: continuation)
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
        state: inout DeepSeekStreamState,
        continuation: LLMStream.Continuation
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

        if let error = try? JSONDecoder().decode(DeepSeekErrorResponse.self, from: data) {
            throw AppError.llm(LLMProviderSafety.sanitizedProviderMessage(error.error.message))
        }

        let decoded: DeepSeekStreamChunk
        do {
            decoded = try JSONDecoder().decode(DeepSeekStreamChunk.self, from: data)
        } catch {
            if LLMProviderSafety.isBenignStreamMetadataObject(data) {
                return
            }
            throw LLMProviderSafety.unsupportedStreamEvent(providerName: "DeepSeek")
        }
        state.providerMessageID = decoded.id ?? state.providerMessageID
        state.rawModel = decoded.model ?? state.rawModel
        if let usage = decoded.usage {
            state.usage = usage.tokenUsage ?? state.usage
        }

        for choice in decoded.choices ?? [] {
            if let reasoningContent = choice.delta?.reasoningContent, !reasoningContent.isEmpty {
                state.reasoningContent += reasoningContent
                continuation.yield(.reasoningDelta(reasoningContent))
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

private struct DeepSeekChatCompletionRequest: Encodable {
    let model: String
    let messages: [DeepSeekRequestMessage]
    let temperature: Double?
    let maxTokens: Int?
    let stream: Bool
    let streamOptions: DeepSeekStreamOptions?
    let responseFormat: DeepSeekResponseFormat?
    let thinking: DeepSeekThinking?
    let reasoningEffort: String?
    let tools: [DeepSeekTool]?
    let toolChoice: String?

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case maxTokens = "max_tokens"
        case stream
        case streamOptions = "stream_options"
        case responseFormat = "response_format"
        case thinking
        case reasoningEffort = "reasoning_effort"
        case tools
        case toolChoice = "tool_choice"
    }
}

private struct DeepSeekStreamOptions: Encodable {
    let includeUsage: Bool

    enum CodingKeys: String, CodingKey {
        case includeUsage = "include_usage"
    }
}

private struct DeepSeekThinking: Encodable {
    let type: String

    init?(thinkingMode: LLMThinkingMode?) {
        guard let thinkingMode else {
            return nil
        }
        switch thinkingMode {
        case .enabled:
            type = "enabled"
        case .disabled:
            type = "disabled"
        }
    }
}

private struct DeepSeekResponseFormat: Encodable {
    let type: String

    init(responseFormat: LLMResponseFormat) {
        switch responseFormat {
        case .jsonObject:
            type = "json_object"
        }
    }
}

private struct DeepSeekRequestMessage: Encodable {
    let role: String
    let content: LLMJSONValue?
    let reasoningContent: String?
    let toolCalls: [DeepSeekToolCall]?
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
        self.reasoningContent = message.reasoningContent
        toolCalls = message.toolCalls.map(DeepSeekToolCall.init(toolCall:)).emptyAsNil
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

private struct DeepSeekMessage: Codable {
    let role: String
    let content: String?
    let reasoningContent: String?
    let toolCalls: [DeepSeekToolCall]?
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
        content = message.content.emptyAsNil
        self.reasoningContent = message.reasoningContent
        toolCalls = message.toolCalls.map(DeepSeekToolCall.init(toolCall:)).emptyAsNil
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

private struct DeepSeekTool: Encodable {
    let type = "function"
    let function: DeepSeekToolFunction

    init(tool: LLMTool) {
        function = DeepSeekToolFunction(
            name: tool.name,
            description: tool.description,
            parameters: LLMToolSchemaNormalizer.normalizedObjectSchema(tool.parameters)
        )
    }
}

private struct DeepSeekToolFunction: Codable {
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

private struct DeepSeekToolCall: Codable {
    let id: String
    let type: String?
    let function: DeepSeekToolFunction

    init(toolCall: LLMToolCall) {
        id = toolCall.id
        type = "function"
        function = DeepSeekToolFunction(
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

private struct DeepSeekChatCompletionResponse: Decodable {
    let id: String?
    let model: String?
    let choices: [DeepSeekChoice]
    let usage: DeepSeekUsage?
}

private struct DeepSeekChoice: Decodable {
    let message: DeepSeekMessage
    let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case message
        case finishReason = "finish_reason"
    }
}

private struct DeepSeekUsage: Decodable {
    let promptTokens: Int?
    let completionTokens: Int?
    let promptCacheHitTokens: Int?
    let promptCacheMissTokens: Int?

    var tokenUsage: TokenUsage? {
        guard let promptTokens, let completionTokens else {
            return nil
        }
        return TokenUsage(
            inputTokens: promptTokens,
            outputTokens: completionTokens,
            cacheHitTokens: promptCacheHitTokens,
            cacheMissTokens: promptCacheMissTokens
        )
    }

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case promptCacheHitTokens = "prompt_cache_hit_tokens"
        case promptCacheMissTokens = "prompt_cache_miss_tokens"
    }
}

private struct DeepSeekStreamState {
    var providerMessageID: String?
    var rawModel: String?
    var finishReason: String?
    var usage: TokenUsage?
    var reasoningContent = ""
    var toolCallAccumulators: [Int: DeepSeekStreamToolCallAccumulator] = [:]
    var content = ""
    var didComplete = false

    var toolCalls: [LLMToolCall] {
        toolCallAccumulators.keys.sorted().compactMap { key in
            toolCallAccumulators[key]?.toolCall(slotIndex: key)
        }
    }

    mutating func appendToolCallDeltas(_ deltas: [DeepSeekStreamToolCallDelta]) {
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

            var accumulator = toolCallAccumulators[targetIndex] ?? DeepSeekStreamToolCallAccumulator()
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

private struct DeepSeekStreamToolCallAccumulator {
    var id: String?
    var name = ""
    var arguments = ""

    mutating func append(_ delta: DeepSeekStreamToolCallDelta) {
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

private struct DeepSeekStreamToolCallDelta: Decodable {
    let index: Int?
    let id: String?
    let function: DeepSeekStreamToolFunctionDelta?
}

private struct DeepSeekStreamToolFunctionDelta: Decodable {
    let name: String?
    let arguments: String?
}

private struct DeepSeekStreamChunk: Decodable {
    let id: String?
    let model: String?
    let choices: [DeepSeekStreamChoice]?
    let usage: DeepSeekUsage?
}

private struct DeepSeekStreamChoice: Decodable {
    let delta: DeepSeekStreamDelta?
    let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case delta
        case finishReason = "finish_reason"
    }
}

private struct DeepSeekStreamDelta: Decodable {
    let content: String?
    let reasoningContent: String?
    let toolCalls: [DeepSeekStreamToolCallDelta]?

    enum CodingKeys: String, CodingKey {
        case content
        case reasoningContent = "reasoning_content"
        case toolCalls = "tool_calls"
    }
}

private struct DeepSeekErrorResponse: Decodable {
    let error: DeepSeekErrorBody
}

private struct DeepSeekErrorBody: Decodable {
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
