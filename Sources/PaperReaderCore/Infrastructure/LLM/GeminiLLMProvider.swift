//
//  GeminiLLMProvider.swift
//  PaperReaderCore
//
//  作用：实现 Google Gemini generateContent / SSE 流式推理客户端（支持思考分离、工具调用与多模态图片 inlineData 输入）。
//  运行：由 LLMProviderFactory 在服务商为 .gemini 时实例化。
//  输入：LLMRequest（消息、图片附件、思考模式、工具声明）。
//  输出：LLMResponse 或包含 .reasoningDelta / .textDelta / .completed 的 LLMStream。
//  注意事项：将 thought=true 的 part 分流至 reasoningContent / .reasoningDelta，避免思考内容混入正文答案；空 apiKey 时省略 x-goog-api-key 头。
//

import Foundation

public final class GeminiLLMProvider: LLMProvider, @unchecked Sendable {
    private let baseURL: URL
    private let apiKey: String
    private let urlSession: URLSession

    public init(baseURL: URL, apiKey: String, urlSession: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.urlSession = urlSession
    }

    public func complete(request: LLMRequest) async throws -> LLMResponse {
        let model = try normalizedModel(from: request)
        var urlRequest = URLRequest(url: generateContentURL(model: model, streaming: false))
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300 // LLM 请求超时 5 分钟
        applyAuthHeader(to: &urlRequest)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(GeminiGenerateContentRequest(request: request, model: model))

        let (data, response) = try await urlSession.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.llm("无效的模型提供商响应。")
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw LLMProviderSafety.providerHTTPError(statusCode: httpResponse.statusCode, data: data) { data in
                try? JSONDecoder().decode(GeminiErrorResponse.self, from: data).error.message
            }
        }

        let decoded = try JSONDecoder().decode(GeminiGenerateContentResponse.self, from: data)
        let llmResponse = decoded.llmResponse
        guard !llmResponse.content.isEmpty || !llmResponse.toolCalls.isEmpty else {
            throw AppError.llm("Gemini 返回了空内容。")
        }
        return llmResponse
    }

    public func stream(request: LLMRequest) async throws -> LLMStream {
        let model = try normalizedModel(from: request)
        var urlRequest = URLRequest(url: generateContentURL(model: model, streaming: true))
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300 // LLM 请求超时 5 分钟
        applyAuthHeader(to: &urlRequest)
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONEncoder().encode(GeminiGenerateContentRequest(request: request, model: model))

        let streamRequest = urlRequest
        let urlSession = self.urlSession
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
                            try? JSONDecoder().decode(GeminiErrorResponse.self, from: data).error.message
                        }
                    }

                    var state = GeminiStreamState()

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
        request.setValue(trimmed, forHTTPHeaderField: "x-goog-api-key")
    }

    private func normalizedModel(from request: LLMRequest) throws -> String {
        guard let rawModel = request.model?.trimmingCharacters(in: .whitespacesAndNewlines), !rawModel.isEmpty else {
            throw AppError.llm("模型名称不能为空。")
        }
        if rawModel.hasPrefix("models/") {
            return String(rawModel.dropFirst("models/".count))
        }
        return rawModel
    }

    private func generateContentURL(model: String, streaming: Bool) -> URL {
        let method = streaming ? "streamGenerateContent" : "generateContent"
        let modelMethod = "\(model):\(method)"
        let normalizedPath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let root: URL
        if normalizedPath.hasSuffix("models") {
            root = baseURL
        } else {
            root = baseURL.appendingPathComponent("models")
        }
        let url = root.appendingPathComponent(modelMethod)
        guard streaming, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        components.queryItems = [URLQueryItem(name: "alt", value: "sse")]
        return components.url ?? url
    }

    private static func handleStreamEvent(
        _ event: ServerSentEvent,
        state: inout GeminiStreamState,
        continuation: LLMStream.Continuation
    ) throws {
        guard event.data != "[DONE]", let data = event.data.data(using: .utf8) else {
            return
        }

        if let error = try? JSONDecoder().decode(GeminiErrorResponse.self, from: data) {
            throw AppError.llm(LLMProviderSafety.sanitizedProviderMessage(error.error.message))
        }

        let decoded = try JSONDecoder().decode(GeminiGenerateContentResponse.self, from: data)
        state.providerMessageID = decoded.responseId ?? state.providerMessageID
        state.rawModel = decoded.modelVersion ?? state.rawModel
        state.finishReason = decoded.candidates?.first?.finishReason ?? state.finishReason
        if let usage = decoded.usageMetadata?.tokenUsage {
            state.usage = usage
        }
        state.appendRawFunctionCalls(decoded.rawFunctionCalls)

        let reasoning = decoded.rawReasoningContent
        if !reasoning.isEmpty {
            state.reasoningContent += reasoning
            continuation.yield(.reasoningDelta(reasoning))
        }

        let text = decoded.rawTextContent
        if !text.isEmpty {
            try LLMProviderSafety.appendAssistantOutput(text, to: &state.content)
            continuation.yield(.textDelta(text))
        }
    }
}

private struct GeminiGenerateContentRequest: Encodable {
    let systemInstruction: GeminiContent?
    let contents: [GeminiContent]
    let tools: [GeminiTool]?
    let generationConfig: GeminiGenerationConfig?

    init(request: LLMRequest, model: String) throws {
        let systemText = request.messages
            .filter { $0.role == .system || $0.role == .developer }
            .map(\.content)
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        systemInstruction = systemText.isEmpty ? nil : GeminiContent(role: nil, text: systemText)
        contents = Self.mergeContents(request.messages.compactMap(GeminiContent.init(message:)))
        tools = request.tools.isEmpty ? nil : [GeminiTool(tools: request.tools)]
        generationConfig = try GeminiGenerationConfig(request: request, model: model)

        guard !contents.isEmpty else {
            throw AppError.llm("至少需要一条用户或助手消息。")
        }
    }

    private static func mergeContents(_ contents: [GeminiContent]) -> [GeminiContent] {
        let userAnchoredContents = Array(contents.drop(while: { $0.role == "model" }))
        return userAnchoredContents.reduce(into: []) { result, content in
            guard var last = result.popLast() else {
                result.append(content)
                return
            }
            if last.role == content.role {
                last.parts.append(contentsOf: content.parts)
                result.append(last)
            } else {
                result.append(last)
                result.append(content)
            }
        }
    }
}

private struct GeminiContent: Codable {
    let role: String?
    var parts: [GeminiPart]

    init(role: String?, text: String) {
        self.role = role
        parts = [GeminiPart(text: text)]
    }

    init?(message: LLMMessage) {
        switch message.role {
        case .user:
            role = "user"
            if message.images.isEmpty {
                parts = [GeminiPart(text: message.content)]
            } else {
                var builtParts: [GeminiPart] = []
                if !message.content.isEmpty {
                    builtParts.append(GeminiPart(text: message.content))
                }
                for image in message.images {
                    builtParts.append(.inlineData(mimeType: image.mimeType, data: image.base64Data))
                }
                parts = builtParts
            }
        case .assistant:
            role = "model"
            if message.toolCalls.isEmpty {
                parts = [GeminiPart(text: message.content)]
            } else {
                parts = []
                if !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    parts.append(GeminiPart(text: message.content))
                }
                parts.append(contentsOf: message.toolCalls.map(GeminiPart.functionCall))
            }
        case .tool:
            role = "user"
            guard let toolCallID = message.toolCallID else {
                return nil
            }
            parts = [
                .functionResponse(
                    id: toolCallID,
                    name: message.toolName ?? "tool_result",
                    content: message.content
                )
            ]
        case .system, .developer:
            return nil
        }
    }
}

private struct GeminiInlineData: Codable {
    let mimeType: String
    let data: String
}

private struct GeminiPart: Codable {
    let text: String?
    let thought: Bool?
    let inlineData: GeminiInlineData?
    let functionCall: GeminiFunctionCall?
    let functionResponse: GeminiFunctionResponse?
    let thoughtSignature: String?

    init(text: String) {
        self.text = text
        self.thought = nil
        self.inlineData = nil
        self.functionCall = nil
        self.functionResponse = nil
        self.thoughtSignature = nil
    }

    static func inlineData(mimeType: String, data: String) -> GeminiPart {
        GeminiPart(
            text: nil,
            thought: nil,
            inlineData: GeminiInlineData(mimeType: mimeType, data: data),
            functionCall: nil,
            functionResponse: nil,
            thoughtSignature: nil
        )
    }

    static func functionCall(_ toolCall: LLMToolCall) -> GeminiPart {
        GeminiPart(
            text: nil,
            thought: nil,
            inlineData: nil,
            functionCall: GeminiFunctionCall(id: toolCall.id, name: toolCall.name, args: toolCall.arguments),
            functionResponse: nil,
            thoughtSignature: toolCall.metadata[GeminiProviderMetadata.thoughtSignature]?.stringValue
        )
    }

    static func functionResponse(id: String, name: String, content: String) -> GeminiPart {
        GeminiPart(
            text: nil,
            thought: nil,
            inlineData: nil,
            functionCall: nil,
            functionResponse: GeminiFunctionResponse(
                id: id,
                name: name,
                response: .object(["content": .string(content)])
            ),
            thoughtSignature: nil
        )
    }

    private init(
        text: String?,
        thought: Bool?,
        inlineData: GeminiInlineData?,
        functionCall: GeminiFunctionCall?,
        functionResponse: GeminiFunctionResponse?,
        thoughtSignature: String?
    ) {
        self.text = text
        self.thought = thought
        self.inlineData = inlineData
        self.functionCall = functionCall
        self.functionResponse = functionResponse
        self.thoughtSignature = thoughtSignature
    }
}

private enum GeminiProviderMetadata {
    static let thoughtSignature = "gemini.thought_signature"
}

private struct GeminiFunctionCall: Codable {
    let id: String?
    let name: String
    let args: [String: LLMJSONValue]?
}

private struct GeminiFunctionResponse: Codable {
    let id: String?
    let name: String
    let response: LLMJSONValue
}

private struct GeminiTool: Encodable {
    let functionDeclarations: [GeminiFunctionDeclaration]

    init(tools: [LLMTool]) {
        functionDeclarations = tools.map(GeminiFunctionDeclaration.init(tool:))
    }
}

private struct GeminiFunctionDeclaration: Encodable {
    let name: String
    let description: String
    let parameters: LLMJSONValue

    init(tool: LLMTool) {
        name = tool.name
        description = tool.description
        parameters = GeminiSchemaNormalizer.normalize(tool.parameters)
    }
}

private enum GeminiSchemaNormalizer {
    static func normalize(_ schema: LLMJSONValue) -> LLMJSONValue {
        guard let object = schema.objectValue else {
            return schema
        }

        var normalized = object
        normalized.removeValue(forKey: "additionalProperties")

        if let type = normalized["type"] {
            normalized["type"] = normalizeType(type)
        }

        if case .array(let enumValues)? = normalized["enum"] {
            let values = enumValues.filter { $0 != .null }
            if values.isEmpty {
                normalized.removeValue(forKey: "enum")
            } else {
                normalized["enum"] = .array(values)
            }
        }

        if let properties = normalized["properties"]?.objectValue {
            let normalizedProperties = properties.mapValues(normalize)
            normalized["properties"] = .object(normalizedProperties)
            if case .array(let requiredValues)? = normalized["required"] {
                let required = requiredValues.compactMap(\.stringValue).filter { key in
                    !isNullable(properties[key])
                }
                normalized["required"] = .array(required.map(LLMJSONValue.string))
            }
        }

        if let items = normalized["items"] {
            normalized["items"] = normalize(items)
        }

        return .object(normalized)
    }

    private static func normalizeType(_ value: LLMJSONValue) -> LLMJSONValue {
        guard case .array(let values) = value else {
            return value
        }
        return values.first { $0.stringValue != "null" } ?? .string("string")
    }

    private static func isNullable(_ value: LLMJSONValue?) -> Bool {
        guard case .object(let object)? = value,
              case .array(let types)? = object["type"] else {
            return false
        }
        return types.contains(.string("null"))
    }
}

private struct GeminiGenerationConfig: Encodable {
    let temperature: Double?
    let maxOutputTokens: Int?
    let responseMimeType: String?
    let thinkingConfig: GeminiThinkingConfig?

    init?(request: LLMRequest, model: String) throws {
        let requestTemperature = try LLMProviderSafety.normalizedTemperature(request.temperature)
        let resolvedThinkingConfig = GeminiThinkingConfig(
            thinkingMode: request.thinkingMode,
            thinkingEffort: request.thinkingEffort,
            model: model
        )
        temperature = (request.thinkingMode == .enabled && resolvedThinkingConfig != nil) ? nil : requestTemperature
        maxOutputTokens = try LLMProviderSafety.normalizedMaxTokens(request.maxTokens)
        responseMimeType = request.responseFormat == .jsonObject ? "application/json" : nil
        thinkingConfig = resolvedThinkingConfig

        if temperature == nil, maxOutputTokens == nil, responseMimeType == nil, thinkingConfig == nil {
            return nil
        }
    }
}

private struct GeminiThinkingConfig: Encodable {
    let thinkingBudget: Int?
    let thinkingLevel: String?
    let includeThoughts: Bool?

    init?(
        thinkingMode: LLMThinkingMode?,
        thinkingEffort: LLMThinkingEffort? = nil,
        model: String
    ) {
        guard let thinkingMode else {
            return nil
        }

        let normalizedModel = model.lowercased()
        includeThoughts = thinkingMode == .enabled ? true : nil
        if normalizedModel.contains("gemini-3") || normalizedModel.contains("gemini-4") {
            thinkingBudget = nil
            if thinkingMode == .enabled {
                switch thinkingEffort ?? .medium {
                case .low:
                    thinkingLevel = "low"
                case .medium:
                    thinkingLevel = "medium"
                case .high, .xhigh:
                    thinkingLevel = "high"
                }
            } else {
                thinkingLevel = "minimal"
            }
        } else if normalizedModel.contains("gemini-2.5") {
            thinkingLevel = nil
            if thinkingMode == .enabled {
                switch thinkingEffort {
                case nil:
                    thinkingBudget = -1
                case .low:
                    thinkingBudget = 1_024
                case .medium:
                    thinkingBudget = 8_192
                case .high:
                    thinkingBudget = 16_384
                case .xhigh:
                    thinkingBudget = 24_576
                }
            } else {
                thinkingBudget = 0
            }
        } else {
            return nil
        }
    }
}

private struct GeminiGenerateContentResponse: Decodable {
    let candidates: [GeminiCandidate]?
    let usageMetadata: GeminiUsageMetadata?
    let modelVersion: String?
    let responseId: String?

    var rawTextContent: String {
        candidates?
            .flatMap { candidate in
                candidate.content?.parts.compactMap { part in
                    part.thought == true ? nil : part.text
                } ?? []
            }
            .joined() ?? ""
    }

    var rawReasoningContent: String {
        candidates?
            .flatMap { candidate in
                candidate.content?.parts.compactMap { part in
                    part.thought == true ? part.text : nil
                } ?? []
            }
            .joined() ?? ""
    }

    var rawFunctionCalls: [(id: String?, name: String, arguments: [String: LLMJSONValue], metadata: [String: LLMJSONValue])] {
        candidates?
            .flatMap { candidate in
                candidate.content?.parts.compactMap { part in
                    guard let functionCall = part.functionCall else {
                        return nil
                    }
                    return (
                        id: functionCall.id,
                        name: functionCall.name,
                        arguments: functionCall.args ?? [:],
                        metadata: part.thoughtSignature.map { [GeminiProviderMetadata.thoughtSignature: .string($0)] } ?? [:]
                    )
                } ?? []
            } ?? []
    }

    var toolCalls: [LLMToolCall] {
        rawFunctionCalls.enumerated().map { index, call in
            LLMToolCall(
                id: call.id ?? "gemini-\(call.name)-\(index)",
                name: call.name,
                arguments: call.arguments,
                metadata: call.metadata
            )
        }
    }

    var textContent: String {
        rawTextContent.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var reasoningText: String? {
        rawReasoningContent.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil
    }

    var llmResponse: LLMResponse {
        LLMResponse(
            content: textContent,
            finishReason: candidates?.first?.finishReason,
            usage: usageMetadata?.tokenUsage,
            providerMessageID: responseId,
            rawModel: modelVersion,
            toolCalls: toolCalls,
            reasoningContent: reasoningText
        )
    }
}

private struct GeminiCandidate: Decodable {
    let content: GeminiContent?
    let finishReason: String?
}

private struct GeminiUsageMetadata: Decodable {
    let promptTokenCount: Int?
    let candidatesTokenCount: Int?
    let cachedContentTokenCount: Int?

    var tokenUsage: TokenUsage? {
        guard let promptTokenCount, let candidatesTokenCount else {
            return nil
        }
        return TokenUsage(
            inputTokens: promptTokenCount,
            outputTokens: candidatesTokenCount,
            cacheHitTokens: cachedContentTokenCount
        )
    }
}

private struct GeminiStreamState {
    var providerMessageID: String?
    var rawModel: String?
    var finishReason: String?
    var usage: TokenUsage?
    var toolCalls: [LLMToolCall] = []
    var nextToolCallSequence = 0
    var reasoningContent = ""
    var content = ""
    var didComplete = false

    mutating func appendRawFunctionCalls(
        _ calls: [(id: String?, name: String, arguments: [String: LLMJSONValue], metadata: [String: LLMJSONValue])]
    ) {
        for call in calls {
            let resolvedID: String
            if let explicitID = call.id, !explicitID.isEmpty {
                resolvedID = explicitID
                if toolCalls.contains(where: { $0.id == resolvedID }) {
                    continue
                }
            } else {
                resolvedID = "gemini-\(call.name)-\(nextToolCallSequence)"
                nextToolCallSequence += 1
            }
            toolCalls.append(LLMToolCall(
                id: resolvedID,
                name: call.name,
                arguments: call.arguments,
                metadata: call.metadata
            ))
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
            reasoningContent: reasoningContent.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil
        )
    }
}

private struct GeminiErrorResponse: Decodable {
    let error: GeminiErrorBody
}

private struct GeminiErrorBody: Decodable {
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

private extension String {
    var emptyAsNil: String? {
        isEmpty ? nil : self
    }
}
