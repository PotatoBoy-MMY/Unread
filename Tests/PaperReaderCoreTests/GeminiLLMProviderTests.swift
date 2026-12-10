//
//  GeminiLLMProviderTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 Gemini 系列模型的 thinkingBudget / thinkingLevel 四档推理强度映射与流式 SSE 解析。
//  运行：安装完整 Xcode 后通过 `swift test --filter GeminiLLMProviderTests` 运行。
//  输入：GeminiStubURLProtocol 拦截并返回的模拟 HTTP / SSE 响应。
//  输出：断言 Gemini 2.5 与 Gemini 3 的思考配置参数、温度省略及事件输出正确。
//  注意事项：无完整 Xcode 的命令行环境下由 PaperReaderSmokeTests 补充端到端验证。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class GeminiLLMProviderTests: XCTestCase {
    override func tearDown() {
        GeminiStubURLProtocol.handler = nil
        super.tearDown()
    }

    func testGeminiProviderBuildsGenerateContentRequestAndParsesUsage() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GeminiStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        GeminiStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/v1beta/models/gemini-2.5-flash:generateContent")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "secret")
            let body = try geminiRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual((json["systemInstruction"] as? [String: Any]).flatMap { ($0["parts"] as? [[String: Any]])?.first?["text"] as? String }, "System prompt")
            let contents = try XCTUnwrap(json["contents"] as? [[String: Any]])
            XCTAssertEqual(contents.compactMap { $0["role"] as? String }, ["user", "model", "user"])
            XCTAssertEqual((contents.first?["parts"] as? [[String: Any]])?.first?["text"] as? String, "Hello")
            let generationConfig = try XCTUnwrap(json["generationConfig"] as? [String: Any])
            XCTAssertEqual(generationConfig["maxOutputTokens"] as? Int, 777)
            XCTAssertEqual(generationConfig["responseMimeType"] as? String, "application/json")
            XCTAssertEqual((generationConfig["thinkingConfig"] as? [String: Any])?["thinkingBudget"] as? Int, 0)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "responseId": "gemini-1",
              "modelVersion": "gemini-2.5-flash",
              "candidates": [
                {
                  "content": { "role": "model", "parts": [{ "text": "Hi" }] },
                  "finishReason": "STOP"
                }
              ],
              "usageMetadata": {
                "promptTokenCount": 9,
                "candidatesTokenCount": 2,
                "cachedContentTokenCount": 3
              }
            }
            """.utf8)
            return (response, data)
        }

        let provider = GeminiLLMProvider(
            baseURL: URL(string: "https://example.test/v1beta")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "gemini-2.5-flash",
            messages: [
                LLMMessage(role: .system, content: "System prompt"),
                LLMMessage(role: .user, content: "Hello"),
                LLMMessage(role: .assistant, content: "Hi. How can I help?"),
                LLMMessage(role: .user, content: "Continue")
            ],
            maxTokens: 777,
            responseFormat: .jsonObject,
            thinkingMode: .disabled
        ))

        XCTAssertEqual(response.content, "Hi")
        XCTAssertEqual(response.finishReason, "STOP")
        XCTAssertEqual(response.usage, TokenUsage(inputTokens: 9, outputTokens: 2, cacheHitTokens: 3))
        XCTAssertEqual(response.providerMessageID, "gemini-1")
        XCTAssertEqual(response.rawModel, "gemini-2.5-flash")
    }

    func testGeminiProviderEncodesFunctionDeclarationsAndParsesFunctionCall() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GeminiStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let toolCall = LLMToolCall(id: "call-1", name: "search_paper_text", arguments: ["query": .string("intro")])

        GeminiStubURLProtocol.handler = { request in
            let body = try geminiRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let tools = try XCTUnwrap(json["tools"] as? [[String: Any]])
            let declarations = try XCTUnwrap(tools.first?["functionDeclarations"] as? [[String: Any]])
            XCTAssertEqual(declarations.first?["name"] as? String, "search_paper_text")
            let parameters = try XCTUnwrap(declarations.first?["parameters"] as? [String: Any])
            XCTAssertEqual(parameters["type"] as? String, "object")
            XCTAssertNil(parameters["additionalProperties"])
            XCTAssertEqual(parameters["required"] as? [String], ["query"])
            let properties = try XCTUnwrap(parameters["properties"] as? [String: Any])
            XCTAssertEqual((properties["scope"] as? [String: Any])?["type"] as? String, "string")
            XCTAssertEqual((properties["scope"] as? [String: Any])?["enum"] as? [String], ["current", "project"])
            XCTAssertEqual((properties["limit"] as? [String: Any])?["type"] as? String, "integer")

            let contents = try XCTUnwrap(json["contents"] as? [[String: Any]])
            XCTAssertEqual(contents.compactMap { $0["role"] as? String }, ["user", "model", "user"])
            let functionCall = try XCTUnwrap((contents[1]["parts"] as? [[String: Any]])?.first?["functionCall"] as? [String: Any])
            XCTAssertEqual(functionCall["name"] as? String, "search_paper_text")
            XCTAssertEqual((functionCall["args"] as? [String: Any])?["query"] as? String, "intro")
            XCTAssertEqual((contents[1]["parts"] as? [[String: Any]])?.first?["thoughtSignature"] as? String, "thought-1")
            let functionResponse = try XCTUnwrap((contents[2]["parts"] as? [[String: Any]])?.first?["functionResponse"] as? [String: Any])
            XCTAssertEqual(functionResponse["name"] as? String, "search_paper_text")
            XCTAssertEqual((functionResponse["response"] as? [String: Any])?["content"] as? String, #"{"results":[]}"#)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "responseId": "gemini-tool",
              "modelVersion": "gemini-2.5-flash",
              "candidates": [
                {
                  "content": {
                    "role": "model",
                    "parts": [
                      {
                        "functionCall": { "id": "call-2", "name": "get_project_outline", "args": {} },
                        "thoughtSignature": "thought-2"
                      }
                    ]
                  },
                  "finishReason": "STOP"
                }
              ],
              "usageMetadata": { "promptTokenCount": 9, "candidatesTokenCount": 2 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = GeminiLLMProvider(
            baseURL: URL(string: "https://example.test/v1beta")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "gemini-2.5-flash",
            messages: [
                LLMMessage(role: .user, content: "Use tools"),
                LLMMessage(
                    role: .assistant,
                    content: "",
                    toolCalls: [
                        LLMToolCall(
                            id: toolCall.id,
                            name: toolCall.name,
                            arguments: toolCall.arguments,
                            metadata: ["gemini.thought_signature": .string("thought-1")]
                        )
                    ]
                ),
                LLMMessage(
                    role: .tool,
                    content: #"{"results":[]}"#,
                    toolCallID: "call-1",
                    toolName: "search_paper_text"
                )
            ],
            tools: [
                LLMTool(
                    name: "search_paper_text",
                    description: "Search.",
                    parameters: geminiSearchToolParameters()
                )
            ]
        ))

        XCTAssertEqual(response.content, "")
        XCTAssertEqual(response.toolCalls, [
            LLMToolCall(
                id: "call-2",
                name: "get_project_outline",
                arguments: [:],
                metadata: ["gemini.thought_signature": .string("thought-2")]
            )
        ])
    }

    func testGeminiProviderStreamsGenerateContentDeltas() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GeminiStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        GeminiStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/v1beta/models/gemini-3-flash-preview:streamGenerateContent?alt=sse")
            let body = try geminiRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(((json["generationConfig"] as? [String: Any])?["thinkingConfig"] as? [String: Any])?["thinkingLevel"] as? String, "medium")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let data = Data("""
            data: {"responseId":"gemini-stream","modelVersion":"gemini-3-flash-preview","candidates":[{"content":{"parts":[{"text":"Hel"}]}}]}

            data: {"responseId":"gemini-stream","modelVersion":"gemini-3-flash-preview","candidates":[{"content":{"parts":[{"text":"lo"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":5,"candidatesTokenCount":2}}

            """.utf8)
            return (response, data)
        }

        let provider = GeminiLLMProvider(
            baseURL: URL(string: "https://example.test/v1beta")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "gemini-3-flash-preview",
            messages: [LLMMessage(role: .user, content: "Hello")],
            thinkingMode: .enabled
        ))
        let events = try await collectGemini(stream)

        XCTAssertEqual(events, [
            .textDelta("Hel"),
            .textDelta("lo"),
            .completed(LLMResponse(
                content: "Hello",
                finishReason: "STOP",
                usage: TokenUsage(inputTokens: 5, outputTokens: 2),
                providerMessageID: "gemini-stream",
                rawModel: "gemini-3-flash-preview"
            ))
        ])
    }

    func testGeminiMapsFourThinkingEffortsAndOmitsTemperature() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GeminiStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        nonisolated(unsafe) var captured25Budgets: [Int] = []
        nonisolated(unsafe) var captured3Levels: [String] = []
        GeminiStubURLProtocol.handler = { request in
            let body = try geminiRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let generationConfig = try XCTUnwrap(json["generationConfig"] as? [String: Any])
            let thinkingConfig = try XCTUnwrap(generationConfig["thinkingConfig"] as? [String: Any])
            XCTAssertNil(generationConfig["temperature"])

            let path = request.url?.path ?? ""
            if path.contains("gemini-2.5") {
                captured25Budgets.append(thinkingConfig["thinkingBudget"] as? Int ?? -999)
            } else {
                captured3Levels.append(thinkingConfig["thinkingLevel"] as? String ?? "")
            }

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let payload = Data("""
            {"responseId":"gem-effort","candidates":[{"content":{"parts":[{"text":"ok"}]},"finishReason":"STOP"}]}
            """.utf8)
            return (response, payload)
        }

        let provider = GeminiLLMProvider(
            baseURL: URL(string: "https://example.test/v1beta")!,
            apiKey: "secret",
            urlSession: session
        )
        for effort in LLMThinkingEffort.allCases {
            _ = try await provider.complete(request: LLMRequest(
                model: "gemini-2.5-pro",
                messages: [LLMMessage(role: .user, content: "Reason")],
                temperature: 0.2,
                thinkingMode: .enabled,
                thinkingEffort: effort
            ))
            _ = try await provider.complete(request: LLMRequest(
                model: "gemini-3-flash-preview",
                messages: [LLMMessage(role: .user, content: "Reason")],
                temperature: 0.2,
                thinkingMode: .enabled,
                thinkingEffort: effort
            ))
        }
        XCTAssertEqual(captured25Budgets, [1024, 8192, 16_384, 24_576])
        XCTAssertEqual(captured3Levels, ["low", "medium", "high", "high"])
    }
}

private func geminiSearchToolParameters() -> LLMJSONValue {
    .object([
        "type": .string("object"),
        "additionalProperties": .bool(false),
        "properties": .object([
            "query": .object(["type": .string("string")]),
            "scope": .object([
                "type": .array([.string("string"), .string("null")]),
                "enum": .array([.string("current"), .string("project"), .null])
            ]),
            "limit": .object([
                "type": .array([.string("integer"), .string("null")]),
                "minimum": .number(1),
                "maximum": .number(8)
            ])
        ]),
        "required": .array([.string("query"), .string("scope"), .string("limit")])
    ])
}

private func collectGemini(_ stream: LLMStream) async throws -> [LLMStreamEvent] {
    var events: [LLMStreamEvent] = []
    for try await event in stream {
        events.append(event)
    }
    return events
}

private final class GeminiStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: AppError.llm("Missing URLProtocol handler."))
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func geminiRequestBodyData(from request: URLRequest) throws -> Data {
    if let body = request.httpBody {
        return body
    }
    guard let stream = request.httpBodyStream else {
        throw AppError.llm("Missing request body.")
    }

    stream.open()
    defer {
        stream.close()
    }

    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count > 0 {
            data.append(buffer, count: count)
        } else if count == 0 {
            break
        } else {
            throw stream.streamError ?? AppError.llm("Unable to read request body stream.")
        }
    }
    return data
}
#endif
