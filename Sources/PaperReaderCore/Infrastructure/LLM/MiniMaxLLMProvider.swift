//
//  MiniMaxLLMProvider.swift
//  PaperReaderCore
//
//  作用：实现 MiniMax Chat Completions 推理客户端（含 reasoning_split 思考解析、流式增量与工具调用）。
//  运行：由 LLMProviderFactory 在服务商为 .miniMax 时实例化。
//  输入：LLMRequest（消息、图片附件、思考模式、工具定义）。
//  输出：LLMResponse 或包含 .reasoningDelta / .textDelta / .completed 的 LLMStream。
//  注意事项：从 reasoning_details 提取可读思考文本发出 .reasoningDelta，保留原始 providerPayloads；空 apiKey 时省略 Authorization 头。
//

import Foundation

public final class MiniMaxLLMProvider: LLMProvider, @unchecked Sendable {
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
        urlRequest.httpBody = try JSONEncoder().encode(MiniMaxChatCompletionRequest(
            model: model,
            messages: request.messages.map(MiniMaxRequestMessage.init(message:)),
            stream: false,
            maxCompletionTokens: maxTokens,
            temperature: temperature,
            reasoningSplit: true,
            tools: request.tools.map(MiniMaxTool.init(tool:)).emptyAsNil,
            toolChoice: request.tools.isEmpty ? nil : "auto"
        ))

        let (data, response) = try await urlSession.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.llm("Invalid model provider response.")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                try? JSONDecoder().decode(MiniMaxErrorResponse.self, from: data).error.message
            }
        }

        let decoded = try JSONDecoder().decode(MiniMaxChatCompletionResponse.self, from: data)
        guard let choice = decoded.choices.first else {
            throw AppError.llm("MiniMax returned no choices.")
        }
        let content = choice.message?.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let toolCalls = choice.message?.toolCalls?.map(\.llmToolCall) ?? []
        guard !content.isEmpty || !toolCalls.isEmpty else {
            throw AppError.llm("MiniMax returned no choices.")
        }

        return LLMResponse(
            content: content,
            finishReason: choice.finishReason,
            usage: decoded.usage?.tokenUsage,
            providerMessageID: decoded.id,
            rawModel: decoded.model,
            toolCalls: toolCalls,
            reasoningContent: choice.message?.reasoningDetails?.reasoningText,
            providerPayloads: choice.message?.reasoningDetails?.providerPayloads ?? [:]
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
        urlRequest.httpBody = try JSONEncoder().encode(MiniMaxChatCompletionRequest(
            model: model,
            messages: request.messages.map(MiniMaxRequestMessage.init(message:)),
            stream: true,
            maxCompletionTokens: maxTokens,
            temperature: temperature,
            reasoningSplit: true,
            tools: request.tools.map(MiniMaxTool.init(tool:)).emptyAsNil,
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
                            try? JSONDecoder().decode(MiniMaxErrorResponse.self, from: data).error.message
                        }
                    }

                    var state = MiniMaxStreamState()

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
        return baseURL.appendingPathComponent("v1").appendingPathComponent("chat").appendingPathComponent("completions")
    }

    private static func handleStreamEvent(
        _ event: ServerSentEvent,
        state: inout MiniMaxStreamState,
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
        state: inout MiniMaxStreamState,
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

        if let error = try? JSONDecoder().decode(MiniMaxErrorResponse.self, from: data) {
            throw AppError.llm(LLMProviderSafety.sanitizedProviderMessage(error.error.message))
        }

        let decoded: MiniMaxStreamChunk
        do {
            decoded = try JSONDecoder().decode(MiniMaxStreamChunk.self, from: data)
        } catch {
            if LLMProviderSafety.isBenignStreamMetadataObject(data) {
                return
            }
            throw LLMProviderSafety.unsupportedStreamEvent(providerName: "MiniMax")
        }

        state.providerMessageID = decoded.id ?? state.providerMessageID
        state.rawModel = decoded.model ?? state.rawModel
        if let usage = decoded.usage?.tokenUsage {
            state.usage = usage
        }

        for choice in decoded.choices ?? [] {
            if let reasoningDetails = choice.delta?.reasoningDetails,
               let reasoningDelta = state.appendReasoningDetails(reasoningDetails),
               !reasoningDelta.isEmpty {
                continuation.yield(.reasoningDelta(reasoningDelta))
            }
            if let delta = choice.delta?.content, !delta.isEmpty {
                let newText = try state.appendProviderContent(delta, isTerminalChunk: choice.finishReason != nil)
                if !newText.isEmpty {
                    continuation.yield(.textDelta(newText))
                }
            }
            state.appendToolCallDeltas(choice.delta?.toolCalls ?? [])
            state.finishReason = choice.finishReason ?? state.finishReason
        }
    }
}

private struct MiniMaxChatCompletionRequest: Encodable {
    let model: String
    let messages: [MiniMaxRequestMessage]
    let stream: Bool
    let maxCompletionTokens: Int?
    let temperature: Double?
    let reasoningSplit: Bool
    let tools: [MiniMaxTool]?
    let toolChoice: String?

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case stream
        case maxCompletionTokens = "max_completion_tokens"
        case temperature
        case reasoningSplit = "reasoning_split"
        case tools
        case toolChoice = "tool_choice"
    }
}

private struct MiniMaxRequestMessage: Encodable {
    let role: String
    let content: LLMJSONValue?
    let reasoningDetails: [LLMJSONValue]?
    let toolCalls: [MiniMaxToolCall]?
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
        reasoningDetails = message.providerPayloads[MiniMaxProviderPayload.reasoningDetails]?.emptyAsNil
        toolCalls = message.toolCalls.map(MiniMaxToolCall.init(toolCall:)).emptyAsNil
        toolCallID = message.toolCallID
    }

    enum CodingKeys: String, CodingKey {
        case role
        case content
        case reasoningDetails = "reasoning_details"
        case toolCalls = "tool_calls"
        case toolCallID = "tool_call_id"
    }
}

private struct MiniMaxChatMessage: Codable {
    let role: String
    let content: String?
    let reasoningDetails: [LLMJSONValue]?
    let toolCalls: [MiniMaxToolCall]?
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
        reasoningDetails = message.providerPayloads[MiniMaxProviderPayload.reasoningDetails]?.emptyAsNil
        toolCalls = message.toolCalls.map(MiniMaxToolCall.init(toolCall:)).emptyAsNil
        toolCallID = message.toolCallID
    }

    enum CodingKeys: String, CodingKey {
        case role
        case content
        case reasoningDetails = "reasoning_details"
        case toolCalls = "tool_calls"
        case toolCallID = "tool_call_id"
    }
}

private enum MiniMaxProviderPayload {
    static let reasoningDetails = "minimax.reasoning_details"
}

private struct MiniMaxTool: Encodable {
    let type = "function"
    let function: MiniMaxToolFunction

    init(tool: LLMTool) {
        function = MiniMaxToolFunction(
            name: tool.name,
            description: tool.description,
            parameters: LLMToolSchemaNormalizer.normalizedObjectSchema(tool.parameters)
        )
    }
}

private struct MiniMaxToolFunction: Codable {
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

private struct MiniMaxToolCall: Codable {
    let id: String
    let type: String?
    let function: MiniMaxToolFunction

    init(toolCall: LLMToolCall) {
        id = toolCall.id
        type = "function"
        function = MiniMaxToolFunction(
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

private struct MiniMaxChatCompletionResponse: Decodable {
    let id: String?
    let model: String?
    let choices: [MiniMaxChoice]
    let usage: MiniMaxUsage?
}

private struct MiniMaxChoice: Decodable {
    let message: MiniMaxMessage?
    let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case message
        case finishReason = "finish_reason"
    }
}

private struct MiniMaxMessage: Decodable {
    let content: String?
    let reasoningDetails: [LLMJSONValue]?
    let toolCalls: [MiniMaxToolCall]?

    enum CodingKeys: String, CodingKey {
        case content
        case reasoningDetails = "reasoning_details"
        case toolCalls = "tool_calls"
    }
}

private struct MiniMaxUsage: Decodable {
    let promptTokens: Int?
    let completionTokens: Int?

    var tokenUsage: TokenUsage? {
        guard let promptTokens, let completionTokens else {
            return nil
        }
        return TokenUsage(inputTokens: promptTokens, outputTokens: completionTokens)
    }

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
    }
}

private struct MiniMaxStreamState {
    var providerMessageID: String?
    var rawModel: String?
    var finishReason: String?
    var usage: TokenUsage?
    var toolCallAccumulators: [Int: MiniMaxStreamToolCallAccumulator] = [:]
    var reasoningDetails: [LLMJSONValue] = []
    var emittedReasoningText = ""
    var usesCumulativeReasoningSnapshots = false
    var content = ""
    var contentChunkCount = 0
    var usesCumulativeSnapshots = false
    var didComplete = false

    var toolCalls: [LLMToolCall] {
        toolCallAccumulators.keys.sorted().compactMap { key in
            toolCallAccumulators[key]?.toolCall(slotIndex: key)
        }
    }

    mutating func appendToolCallDeltas(_ deltas: [MiniMaxStreamToolCallDelta]) {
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

            var accumulator = toolCallAccumulators[targetIndex] ?? MiniMaxStreamToolCallAccumulator()
            accumulator.append(delta)
            toolCallAccumulators[targetIndex] = accumulator
        }
    }

    mutating func appendProviderContent(_ providerContent: String, isTerminalChunk: Bool = false) throws -> String {
        if !content.isEmpty && providerContent.hasPrefix(content) {
            if providerContent.count > content.count {
                guard providerContent.count <= LLMProviderSafety.maxAssistantOutputCharacters else {
                    throw AppError.llm("Provider response exceeded the assistant output safety limit.")
                }
                let newText = String(providerContent.dropFirst(content.count))
                content = providerContent
                contentChunkCount += 1
                usesCumulativeSnapshots = true
                return newText
            }
            if providerContent.count == content.count && (usesCumulativeSnapshots || (isTerminalChunk && contentChunkCount > 1)) {
                return ""
            }
        }
        try LLMProviderSafety.appendAssistantOutput(providerContent, to: &content)
        contentChunkCount += 1
        return providerContent
    }

    mutating func appendReasoningDetails(_ details: [LLMJSONValue]) -> String? {
        guard !details.isEmpty else {
            return nil
        }
        guard let incomingText = details.streamReasoningFragment, !incomingText.isEmpty else {
            if usesCumulativeReasoningSnapshots {
                reasoningDetails = details
            } else {
                reasoningDetails.append(contentsOf: details)
            }
            return nil
        }

        if !emittedReasoningText.isEmpty,
           incomingText.hasPrefix(emittedReasoningText),
           (incomingText.count > emittedReasoningText.count || usesCumulativeReasoningSnapshots) {
            usesCumulativeReasoningSnapshots = true
            reasoningDetails = details
            let delta = String(incomingText.dropFirst(emittedReasoningText.count))
            emittedReasoningText = incomingText
            return delta.isEmpty ? nil : delta
        }

        reasoningDetails.append(contentsOf: details)
        emittedReasoningText += incomingText
        return incomingText
    }

    func response(finishReason: String?) -> LLMResponse {
        let trimmedStreamReasoning = emittedReasoningText.trimmingCharacters(in: .whitespacesAndNewlines)
        return LLMResponse(
            content: content,
            finishReason: finishReason,
            usage: usage,
            providerMessageID: providerMessageID,
            rawModel: rawModel,
            toolCalls: toolCalls,
            reasoningContent: trimmedStreamReasoning.emptyAsNil ?? reasoningDetails.reasoningText,
            providerPayloads: reasoningDetails.providerPayloads
        )
    }
}

private struct MiniMaxStreamToolCallAccumulator {
    var id: String?
    var name = ""
    var arguments = ""

    mutating func append(_ delta: MiniMaxStreamToolCallDelta) {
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

private struct MiniMaxStreamToolCallDelta: Decodable {
    let index: Int?
    let id: String?
    let function: MiniMaxStreamToolFunctionDelta?
}

private struct MiniMaxStreamToolFunctionDelta: Decodable {
    let name: String?
    let arguments: String?
}

private struct MiniMaxStreamChunk: Decodable {
    let id: String?
    let model: String?
    let choices: [MiniMaxStreamChoice]?
    let usage: MiniMaxUsage?
}

private struct MiniMaxStreamChoice: Decodable {
    let delta: MiniMaxStreamDelta?
    let finishReason: String?

    enum CodingKeys: String, CodingKey {
        case delta
        case finishReason = "finish_reason"
    }
}

private struct MiniMaxStreamDelta: Decodable {
    let content: String?
    let reasoningDetails: [LLMJSONValue]?
    let toolCalls: [MiniMaxStreamToolCallDelta]?

    enum CodingKeys: String, CodingKey {
        case content
        case reasoningDetails = "reasoning_details"
        case toolCalls = "tool_calls"
    }
}

private struct MiniMaxErrorResponse: Decodable {
    let error: MiniMaxErrorBody
}

private struct MiniMaxErrorBody: Decodable {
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

private extension Array where Element == LLMJSONValue {
    var streamReasoningFragment: String? {
        let fragments = compactMap { element -> String? in
            if let text = element.stringValue, !text.isEmpty {
                return text
            }
            guard let object = element.objectValue else {
                return nil
            }
            return object["text"]?.stringValue
                ?? object["content"]?.stringValue
                ?? object["thinking"]?.stringValue
        }
        guard !fragments.isEmpty else {
            return nil
        }
        return fragments.count == 1 ? fragments[0] : fragments.joined(separator: "\n")
    }

    var reasoningText: String? {
        let extracted = compactMap { element -> String? in
            if let text = element.stringValue, !text.isEmpty {
                return text
            }
            guard let object = element.objectValue else {
                return nil
            }
            return object["text"]?.stringValue
                ?? object["content"]?.stringValue
                ?? object["thinking"]?.stringValue
        }
        .joined(separator: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
        return extracted.isEmpty ? nil : extracted
    }

    var providerPayloads: [String: [LLMJSONValue]] {
        isEmpty ? [:] : [MiniMaxProviderPayload.reasoningDetails: self]
    }
}

private extension String {
    var emptyAsNil: String? {
        isEmpty ? nil : self
    }
}
