//
//  OpenAICompatibleLLMProvider.swift
//  PaperReaderCore
//
//  作用：实现 OpenAI Responses API 推理客户端（支持文本、多模态图片输入、工具调用与思考摘要流式输出）。
//  运行：由 LLMProviderFactory 在服务商为 .openAI 且采用 Responses 协议时实例化。
//  输入：LLMRequest（消息、图片附件、思考模式、工具定义）。
//  输出：LLMResponse 或包含 .reasoningDelta / .textDelta / .completed 的 LLMStream。
//  注意事项：当 apiKey 为空（如本地无鉴权代理）时省略 Authorization 请求头；保留 reasoning input_items 用于工具续轮。
//

import Foundation

public final class OpenAILLMProvider: LLMProvider, @unchecked Sendable {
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

        let reasoning = OpenAIReasoning(
            thinkingMode: request.thinkingMode,
            thinkingEffort: request.thinkingEffort,
            model: model
        )
        var urlRequest = URLRequest(url: responsesURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300 // LLM 请求超时 5 分钟
        applyAuthHeader(to: &urlRequest)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(OpenAIResponsesRequest(
            model: model,
            input: OpenAIResponseInputItem.inputItems(from: request.messages),
            temperature: reasoning == nil ? temperature : nil,
            maxOutputTokens: maxTokens,
            text: request.responseFormat.map { OpenAIResponseText(format: OpenAIResponseFormat(responseFormat: $0)) },
            reasoning: reasoning,
            tools: request.tools.map(OpenAIResponseTool.init(tool:)).emptyAsNil,
            stream: nil
        ))

        let (data, urlResponse) = try await urlSession.data(for: urlRequest)
        guard let httpResponse = urlResponse as? HTTPURLResponse else {
            throw AppError.llm("Invalid model provider response.")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                try? JSONDecoder().decode(OpenAIErrorResponse.self, from: data).error.message
            }
        }

        let decoded = try JSONDecoder().decode(OpenAIResponsesResponse.self, from: data)
        let llmResponse = try Self.response(from: decoded)
        guard !llmResponse.content.isEmpty || !llmResponse.toolCalls.isEmpty else {
            throw AppError.llm("Model provider returned empty content.")
        }
        return llmResponse
    }

    public func stream(request: LLMRequest) async throws -> LLMStream {
        guard let model = request.model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty else {
            throw AppError.llm("Model name is required.")
        }
        let temperature = try LLMProviderSafety.normalizedTemperature(request.temperature)
        let maxTokens = try LLMProviderSafety.normalizedMaxTokens(request.maxTokens)

        let reasoning = OpenAIReasoning(
            thinkingMode: request.thinkingMode,
            thinkingEffort: request.thinkingEffort,
            model: model
        )
        var urlRequest = URLRequest(url: responsesURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300 // LLM 请求超时 5 分钟
        applyAuthHeader(to: &urlRequest)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(OpenAIResponsesRequest(
            model: model,
            input: OpenAIResponseInputItem.inputItems(from: request.messages),
            temperature: reasoning == nil ? temperature : nil,
            maxOutputTokens: maxTokens,
            text: request.responseFormat.map { OpenAIResponseText(format: OpenAIResponseFormat(responseFormat: $0)) },
            reasoning: reasoning,
            tools: request.tools.map(OpenAIResponseTool.init(tool:)).emptyAsNil,
            stream: true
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
                            try? JSONDecoder().decode(OpenAIErrorResponse.self, from: data).error.message
                        }
                    }

                    var accumulatedContent = ""
                    var accumulatedReasoning = ""
                    var completedResponse: LLMResponse?
                    var streamToolAccumulator = OpenAIResponsesStreamToolAccumulator()

                    try await ServerSentEventParser.forEachEvent(in: bytes) { event in
                        try Self.handleStreamEvent(
                            event,
                            accumulatedContent: &accumulatedContent,
                            accumulatedReasoning: &accumulatedReasoning,
                            streamToolAccumulator: &streamToolAccumulator,
                            completedResponse: &completedResponse,
                            continuation: continuation
                        )
                    }

                    if completedResponse == nil, (!accumulatedContent.isEmpty || !streamToolAccumulator.toolCalls.isEmpty) {
                        continuation.yield(.completed(LLMResponse(
                            content: accumulatedContent,
                            finishReason: streamToolAccumulator.toolCalls.isEmpty ? "stream_finished" : "requires_action",
                            toolCalls: streamToolAccumulator.toolCalls,
                            reasoningContent: accumulatedReasoning.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil,
                            providerPayloads: streamToolAccumulator.providerPayloads
                        )))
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

    private var responsesURL: URL {
        let normalizedPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalizedPath.hasSuffix("responses") {
            return baseURL
        }
        if normalizedPath.hasSuffix("v1") {
            return baseURL.appendingPathComponent("responses")
        }
        return baseURL.appendingPathComponent("v1").appendingPathComponent("responses")
    }

    private static func handleStreamEvent(
        _ event: ServerSentEvent,
        accumulatedContent: inout String,
        accumulatedReasoning: inout String,
        streamToolAccumulator: inout OpenAIResponsesStreamToolAccumulator,
        completedResponse: inout LLMResponse?,
        continuation: LLMStream.Continuation
    ) throws {
        guard event.data != "[DONE]" else {
            return
        }
        guard let data = event.data.data(using: .utf8) else {
            return
        }

        let decoded = try JSONDecoder().decode(OpenAIStreamEvent.self, from: data)
        if let error = decoded.error {
            throw AppError.llm(LLMProviderSafety.sanitizedProviderMessage(error.message))
        }

        let type = decoded.type ?? event.event
        switch type {
        case "response.reasoning_summary_text.delta", "response.reasoning_text.delta":
            if let delta = decoded.delta, !delta.isEmpty {
                accumulatedReasoning += delta
                continuation.yield(.reasoningDelta(delta))
            }
        case "response.output_text.delta", "response.refusal.delta":
            if let delta = decoded.delta, !delta.isEmpty {
                try LLMProviderSafety.appendAssistantOutput(delta, to: &accumulatedContent)
                continuation.yield(.textDelta(delta))
            }
        case "response.output_item.added":
            if let item = decoded.item {
                streamToolAccumulator.handleOutputItemAdded(item, outputIndex: decoded.outputIndex)
            }
        case "response.function_call_arguments.delta":
            if let delta = decoded.delta {
                streamToolAccumulator.appendArgumentsDelta(
                    delta,
                    itemID: decoded.itemID,
                    outputIndex: decoded.outputIndex
                )
            }
        case "response.function_call_arguments.done":
            if let arguments = decoded.arguments {
                streamToolAccumulator.setFinalArguments(
                    arguments,
                    itemID: decoded.itemID,
                    outputIndex: decoded.outputIndex
                )
            }
        case "response.output_item.done":
            if let item = decoded.item {
                streamToolAccumulator.handleOutputItemDone(item, outputIndex: decoded.outputIndex)
            }
        case "response.completed":
            if let responsePayload = decoded.response {
                var response = try response(from: responsePayload)
                let fallbackContent = response.content.isEmpty ? accumulatedContent : response.content
                let fallbackReasoning = response.reasoningContent ?? accumulatedReasoning.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil
                let fallbackToolCalls = response.toolCalls.isEmpty ? streamToolAccumulator.toolCalls : response.toolCalls
                let fallbackPayloads = response.providerPayloads.isEmpty ? streamToolAccumulator.providerPayloads : response.providerPayloads
                if fallbackContent != response.content
                    || fallbackReasoning != response.reasoningContent
                    || fallbackToolCalls != response.toolCalls
                    || fallbackPayloads != response.providerPayloads {
                    response = LLMResponse(
                        content: fallbackContent,
                        finishReason: response.finishReason,
                        usage: response.usage,
                        providerMessageID: response.providerMessageID,
                        rawModel: response.rawModel,
                        toolCalls: fallbackToolCalls,
                        reasoningContent: fallbackReasoning,
                        providerPayloads: fallbackPayloads
                    )
                }
                completedResponse = response
                continuation.yield(.completed(response))
            } else if !accumulatedContent.isEmpty || !streamToolAccumulator.toolCalls.isEmpty {
                let response = LLMResponse(
                    content: accumulatedContent,
                    finishReason: streamToolAccumulator.toolCalls.isEmpty ? "completed" : "requires_action",
                    toolCalls: streamToolAccumulator.toolCalls,
                    reasoningContent: accumulatedReasoning.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil,
                    providerPayloads: streamToolAccumulator.providerPayloads
                )
                completedResponse = response
                continuation.yield(.completed(response))
            }
        case "response.failed", "response.incomplete":
            if let responsePayload = decoded.response {
                let response = try response(from: responsePayload)
                if !response.content.isEmpty || !response.toolCalls.isEmpty {
                    completedResponse = response
                    continuation.yield(.completed(response))
                } else {
                    throw AppError.llm(response.finishReason ?? "Model provider stream failed.")
                }
            } else {
                throw AppError.llm("Model provider stream failed (\(type ?? "unknown")).")
            }
        default:
            break
        }
    }

    private static func response(from decoded: OpenAIResponsesResponse) throws -> LLMResponse {
        let outputText = decoded.outputText?.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil
        var textBlocks: [String] = []
        var reasoningBlocks: [String] = []
        var toolCalls: [LLMToolCall] = []
        var reasoningItems: [LLMJSONValue] = []
        for outputItem in decoded.output ?? [] {
            if outputItem.type == "reasoning" {
                reasoningItems.append(outputItem.rawValue)
                for summaryBlock in outputItem.summary ?? [] {
                    if let text = summaryBlock.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                        reasoningBlocks.append(text)
                    }
                }
            }
            if outputItem.type == "function_call", let name = outputItem.name {
                toolCalls.append(LLMToolCall(
                    id: outputItem.callID ?? outputItem.id ?? UUID().uuidString,
                    name: name,
                    arguments: LLMToolCall.decodeArguments(outputItem.arguments)
                ))
            }
            for block in outputItem.content ?? [] {
                if block.type == "output_text" || block.type == "text" {
                    if let text = block.text {
                        textBlocks.append(text)
                    }
                } else if block.type == "reasoning_text" || block.type == "summary_text" {
                    if let text = block.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                        reasoningBlocks.append(text)
                    }
                }
            }
        }
        let blockText = textBlocks
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let content = outputText ?? blockText
        let reasoningText = reasoningBlocks
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .emptyAsNil
        let providerPayloads: [String: [LLMJSONValue]]
        if reasoningItems.isEmpty {
            providerPayloads = [:]
        } else {
            providerPayloads = [OpenAIProviderPayload.responsesInputItems: reasoningItems]
        }

        return LLMResponse(
            content: content,
            finishReason: decoded.status,
            usage: decoded.usage.map { TokenUsage(inputTokens: $0.inputTokens, outputTokens: $0.outputTokens) },
            providerMessageID: decoded.id,
            rawModel: decoded.model,
            toolCalls: toolCalls,
            reasoningContent: reasoningText,
            providerPayloads: providerPayloads
        )
    }
}

public typealias OpenAICompatibleLLMProvider = OpenAILLMProvider

private enum OpenAIProviderPayload {
    static let responsesInputItems = "openai.responses.input_items"
}

private struct OpenAIResponsesRequest: Encodable {
    let model: String
    let input: [OpenAIResponseInputItem]
    let temperature: Double?
    let maxOutputTokens: Int?
    let text: OpenAIResponseText?
    let reasoning: OpenAIReasoning?
    let tools: [OpenAIResponseTool]?
    let stream: Bool?

    enum CodingKeys: String, CodingKey {
        case model
        case input
        case temperature
        case maxOutputTokens = "max_output_tokens"
        case text
        case reasoning
        case tools
        case stream
    }
}

private struct OpenAIResponseText: Encodable {
    let format: OpenAIResponseFormat
}

private struct OpenAIReasoning: Encodable {
    let effort: String
    let summary: String?

    init?(
        thinkingMode: LLMThinkingMode?,
        thinkingEffort: LLMThinkingEffort? = nil,
        model: String? = nil
    ) {
        guard let thinkingMode else {
            return nil
        }
        switch thinkingMode {
        case .enabled:
            if let model, Self.isNonReasoningModel(model: model) {
                return nil
            }
            summary = "auto"
            switch thinkingEffort ?? .medium {
            case .low:
                effort = "low"
            case .medium:
                effort = "medium"
            case .high:
                effort = "high"
            case .xhigh:
                if let model, Self.supportsXHighEffort(model: model) {
                    effort = "xhigh"
                } else {
                    effort = "high"
                }
            }
        case .disabled:
            guard let model, Self.supportsNoneEffort(model: model) else {
                return nil
            }
            summary = nil
            effort = "none"
        }
    }

    private static func isNonReasoningModel(model: String) -> Bool {
        let normalized = model.lowercased()
        return normalized.hasPrefix("gpt-4") ||
            normalized.contains("/gpt-4") ||
            normalized.hasPrefix("gpt-3.5") ||
            normalized.contains("chatgpt-4o")
    }

    private static func supportsXHighEffort(model: String) -> Bool {
        let normalized = model.lowercased()
        return normalized.contains("gpt-5.2") ||
            normalized.contains("gpt-5.3") ||
            normalized.contains("gpt-5.4") ||
            normalized.contains("gpt-5.5") ||
            normalized.contains("gpt-6") ||
            normalized.contains("codex")
    }

    private static func supportsNoneEffort(model: String) -> Bool {
        let normalized = model.lowercased()
        return normalized.contains("gpt-5.1") ||
            normalized.contains("gpt-5.2") ||
            normalized.contains("gpt-5.3") ||
            normalized.contains("gpt-5.4") ||
            normalized.contains("gpt-5.5") ||
            normalized.contains("gpt-6")
    }
}

private struct OpenAIResponseFormat: Encodable {
    let type: String

    init(responseFormat: LLMResponseFormat) {
        switch responseFormat {
        case .jsonObject:
            type = "json_object"
        }
    }
}

private struct OpenAIResponseTool: Encodable {
    let type = "function"
    let name: String
    let description: String
    let parameters: LLMJSONValue
    let strict: Bool

    init(tool: LLMTool) {
        let normalizedParams = LLMToolSchemaNormalizer.normalizedObjectSchema(tool.parameters)
        name = tool.name
        description = tool.description
        parameters = normalizedParams
        strict = tool.strict && LLMToolSchemaNormalizer.isOpenAIStrictCompatible(normalizedParams)
    }
}

private struct OpenAIResponseInputItem: Encodable {
    let rawValue: LLMJSONValue?
    let type: String?
    let role: String?
    let content: LLMJSONValue?
    let callID: String?
    let name: String?
    let arguments: String?
    let output: String?

    enum CodingKeys: String, CodingKey {
        case type
        case role
        case content
        case callID = "call_id"
        case name
        case arguments
        case output
    }

    static func raw(_ value: LLMJSONValue) -> OpenAIResponseInputItem {
        OpenAIResponseInputItem(
            rawValue: value,
            type: nil,
            role: nil,
            content: nil,
            callID: nil,
            name: nil,
            arguments: nil,
            output: nil
        )
    }

    func encode(to encoder: Encoder) throws {
        if let rawValue {
            try rawValue.encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(type, forKey: .type)
        try container.encodeIfPresent(role, forKey: .role)
        try container.encodeIfPresent(content, forKey: .content)
        try container.encodeIfPresent(callID, forKey: .callID)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(arguments, forKey: .arguments)
        try container.encodeIfPresent(output, forKey: .output)
    }

    static func inputItems(from messages: [LLMMessage]) -> [OpenAIResponseInputItem] {
        messages.flatMap { message -> [OpenAIResponseInputItem] in
            switch message.role {
            case .tool:
                return [
                    OpenAIResponseInputItem(
                        rawValue: nil,
                        type: "function_call_output",
                        role: nil,
                        content: nil,
                        callID: message.toolCallID,
                        name: nil,
                        arguments: nil,
                        output: message.content
                    )
                ]
            case .assistant where !message.toolCalls.isEmpty:
                var items: [OpenAIResponseInputItem] = []
                items += message.providerPayloads[OpenAIProviderPayload.responsesInputItems, default: []]
                    .map(OpenAIResponseInputItem.raw)
                if !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    items.append(OpenAIResponseInputItem(
                        rawValue: nil,
                        type: nil,
                        role: "assistant",
                        content: .string(message.content),
                        callID: nil,
                        name: nil,
                        arguments: nil,
                        output: nil
                    ))
                }
                items += message.toolCalls.map { toolCall in
                    OpenAIResponseInputItem(
                        rawValue: nil,
                        type: "function_call",
                        role: nil,
                        content: nil,
                        callID: toolCall.id,
                        name: toolCall.name,
                        arguments: toolCall.argumentsJSONString,
                        output: nil
                    )
                }
                return items
            case .developer:
                return [
                    OpenAIResponseInputItem(
                        rawValue: nil,
                        type: nil,
                        role: "developer",
                        content: .string(message.content),
                        callID: nil,
                        name: nil,
                        arguments: nil,
                        output: nil
                    )
                ]
            default:
                let encodedContent: LLMJSONValue
                if message.role == .user && !message.images.isEmpty {
                    var parts: [LLMJSONValue] = []
                    if !message.content.isEmpty {
                        parts.append(.object([
                            "type": .string("input_text"),
                            "text": .string(message.content)
                        ]))
                    }
                    for image in message.images {
                        parts.append(.object([
                            "type": .string("input_image"),
                            "image_url": .string("data:\(image.mimeType);base64,\(image.base64Data)")
                        ]))
                    }
                    encodedContent = .array(parts)
                } else {
                    encodedContent = .string(message.content)
                }
                return [
                    OpenAIResponseInputItem(
                        rawValue: nil,
                        type: nil,
                        role: message.role.rawValue,
                        content: encodedContent,
                        callID: nil,
                        name: nil,
                        arguments: nil,
                        output: nil
                    )
                ]
            }
        }
    }
}

private struct OpenAIResponsesResponse: Decodable {
    let id: String?
    let model: String?
    let status: String?
    let output: [OpenAIOutputItem]?
    let outputText: String?
    let usage: OpenAIUsage?

    enum CodingKeys: String, CodingKey {
        case id
        case model
        case status
        case output
        case outputText = "output_text"
        case usage
    }
}

private struct OpenAIStreamEvent: Decodable {
    let type: String?
    let delta: String?
    let arguments: String?
    let itemID: String?
    let outputIndex: Int?
    let item: OpenAIOutputItem?
    let response: OpenAIResponsesResponse?
    let error: OpenAIErrorBody?

    enum CodingKeys: String, CodingKey {
        case type
        case delta
        case arguments
        case itemID = "item_id"
        case outputIndex = "output_index"
        case item
        case response
        case error
    }
}

private struct OpenAIResponsesStreamToolAccumulator {
    private struct Entry {
        var id: String?
        var callID: String?
        var name: String
        var arguments: String
    }

    private var entries: [Int: Entry] = [:]
    private var idToIndex: [String: Int] = [:]
    private var reasoningItems: [LLMJSONValue] = []

    var toolCalls: [LLMToolCall] {
        entries.keys.sorted().compactMap { index in
            guard let entry = entries[index], !entry.name.isEmpty else {
                return nil
            }
            let callID = entry.callID ?? entry.id ?? "openai-call-\(index)"
            return LLMToolCall(
                id: callID,
                name: entry.name,
                arguments: LLMToolCall.decodeArguments(entry.arguments)
            )
        }
    }

    var providerPayloads: [String: [LLMJSONValue]] {
        reasoningItems.isEmpty ? [:] : [OpenAIProviderPayload.responsesInputItems: reasoningItems]
    }

    mutating func handleOutputItemAdded(_ item: OpenAIOutputItem, outputIndex: Int?) {
        guard item.type == "function_call" else {
            return
        }
        let slot = outputIndex ?? (entries.keys.max().map { $0 + 1 } ?? 0)
        let entry = Entry(
            id: item.id,
            callID: item.callID,
            name: item.name ?? "",
            arguments: item.arguments ?? ""
        )
        entries[slot] = entry
        if let itemID = item.id, !itemID.isEmpty {
            idToIndex[itemID] = slot
        }
    }

    mutating func appendArgumentsDelta(_ delta: String, itemID: String?, outputIndex: Int?) {
        guard let slot = resolveSlot(itemID: itemID, outputIndex: outputIndex) else {
            return
        }
        entries[slot]?.arguments += delta
    }

    mutating func setFinalArguments(_ arguments: String, itemID: String?, outputIndex: Int?) {
        guard let slot = resolveSlot(itemID: itemID, outputIndex: outputIndex) else {
            return
        }
        entries[slot]?.arguments = arguments
    }

    mutating func handleOutputItemDone(_ item: OpenAIOutputItem, outputIndex: Int?) {
        if item.type == "reasoning" {
            reasoningItems.append(item.rawValue)
            return
        }
        guard item.type == "function_call" else {
            return
        }
        let slot = resolveSlot(itemID: item.id, outputIndex: outputIndex)
            ?? outputIndex
            ?? (entries.keys.max().map { $0 + 1 } ?? 0)
        var entry = entries[slot] ?? Entry(id: item.id, callID: item.callID, name: item.name ?? "", arguments: "")
        if let id = item.id, !id.isEmpty {
            entry.id = id
            idToIndex[id] = slot
        }
        if let callID = item.callID, !callID.isEmpty {
            entry.callID = callID
        }
        if let name = item.name, !name.isEmpty {
            entry.name = name
        }
        if let arguments = item.arguments, !arguments.isEmpty {
            entry.arguments = arguments
        }
        entries[slot] = entry
    }

    private func resolveSlot(itemID: String?, outputIndex: Int?) -> Int? {
        if let itemID, let mapped = idToIndex[itemID] {
            return mapped
        }
        if let outputIndex, entries[outputIndex] != nil {
            return outputIndex
        }
        return entries.keys.sorted().last
    }
}

private struct OpenAIOutputItem: Decodable {
    let rawValue: LLMJSONValue
    let id: String?
    let type: String?
    let callID: String?
    let name: String?
    let arguments: String?
    let content: [OpenAIOutputContentBlock]?
    let summary: [OpenAIOutputContentBlock]?

    enum CodingKeys: String, CodingKey {
        case id
        case type
        case callID = "call_id"
        case name
        case arguments
        case content
        case summary
    }

    init(from decoder: Decoder) throws {
        rawValue = try LLMJSONValue(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        callID = try container.decodeIfPresent(String.self, forKey: .callID)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        arguments = try container.decodeIfPresent(String.self, forKey: .arguments)
        content = try container.decodeIfPresent([OpenAIOutputContentBlock].self, forKey: .content)
        summary = try container.decodeIfPresent([OpenAIOutputContentBlock].self, forKey: .summary)
    }
}

private struct OpenAIOutputContentBlock: Decodable {
    let type: String?
    let text: String?
}

private struct OpenAIUsage: Decodable {
    let inputTokens: Int
    let outputTokens: Int

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
    }
}

private struct OpenAIErrorResponse: Decodable {
    let error: OpenAIErrorBody
}

private struct OpenAIErrorBody: Decodable {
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
