//
//  OpenAICompatibleLLMProviderTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 OpenAI Responses API 与 OpenAI 兼容服务商的请求编码、推理强度映射、温度固定与工具参数处理。
//  运行：安装完整 Xcode 后通过 `swift test --filter OpenAICompatibleLLMProviderTests` 运行。
//  输入：由 StubURLProtocol 拦截并返回的模拟 HTTP / SSE 响应。
//  输出：断言推理强度字段、非推理模型温度保留、输出限制与流式事件解析正确。
//  注意事项：无完整 Xcode 的命令行环境下由 PaperReaderSmokeTests 补充端到端验证。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class OpenAICompatibleLLMProviderTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    func testOpenAIProviderBuildsResponsesRequestAndParsesUsage() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        StubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/v1/responses")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
            let body = try openAIRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "test-model")
            XCTAssertEqual(json["max_output_tokens"] as? Int, 777)
            XCTAssertNil(json["temperature"])
            XCTAssertEqual((json["text"] as? [String: Any]).flatMap { ($0["format"] as? [String: Any])?["type"] as? String }, "json_object")
            XCTAssertEqual((json["reasoning"] as? [String: Any])?["effort"] as? String, "medium")
            XCTAssertEqual((json["input"] as? [[String: Any]])?.last?["content"] as? String, "Hello")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "resp-1",
              "status": "completed",
              "model": "test-model",
              "output": [
                {
                  "type": "message",
                  "role": "assistant",
                  "content": [{ "type": "output_text", "text": "Hi" }]
                }
              ],
              "usage": { "input_tokens": 10, "output_tokens": 3 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = OpenAILLMProvider(
            baseURL: URL(string: "https://example.test/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "test-model",
            messages: [LLMMessage(role: .user, content: "Hello")],
            maxTokens: 777,
            responseFormat: .jsonObject,
            thinkingMode: .enabled
        ))

        XCTAssertEqual(response.content, "Hi")
        XCTAssertEqual(response.finishReason, "completed")
        XCTAssertEqual(response.usage, TokenUsage(inputTokens: 10, outputTokens: 3))
    }

    func testOpenAIProviderEncodesResponsesToolLoopAndParsesFunctionCall() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let toolCall = LLMToolCall(id: "call-1", name: "search_paper_text", arguments: ["query": .string("intro")])

        StubURLProtocol.handler = { request in
            let body = try openAIRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let tools = try XCTUnwrap(json["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.first?["type"] as? String, "function")
            XCTAssertEqual(tools.first?["name"] as? String, "search_paper_text")
            let parameters = try XCTUnwrap(tools.first?["parameters"] as? [String: Any])
            XCTAssertEqual(parameters["type"] as? String, "object")
            XCTAssertEqual(parameters["required"] as? [String], ["query", "scope", "limit"])

            let input = try XCTUnwrap(json["input"] as? [[String: Any]])
            XCTAssertEqual(input[0]["role"] as? String, "user")
            XCTAssertEqual(input[1]["type"] as? String, "reasoning")
            XCTAssertEqual(input[1]["id"] as? String, "rs_1")
            XCTAssertEqual(input[2]["type"] as? String, "function_call")
            XCTAssertEqual(input[2]["call_id"] as? String, "call-1")
            XCTAssertEqual(input[2]["name"] as? String, "search_paper_text")
            XCTAssertEqual(input[2]["arguments"] as? String, #"{"query":"intro"}"#)
            XCTAssertEqual(input[3]["type"] as? String, "function_call_output")
            XCTAssertEqual(input[3]["call_id"] as? String, "call-1")
            XCTAssertEqual(input[3]["output"] as? String, #"{"results":[]}"#)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "resp-tool",
              "status": "requires_action",
              "model": "test-model",
              "output": [
                {
                  "type": "reasoning",
                  "id": "rs_2",
                  "summary": []
                },
                {
                  "type": "function_call",
                  "call_id": "call-2",
                  "name": "get_project_outline",
                  "arguments": "{\\"query\\":\\"paper\\"}"
                }
              ],
              "usage": { "input_tokens": 11, "output_tokens": 1 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = OpenAILLMProvider(
            baseURL: URL(string: "https://example.test/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "test-model",
            messages: [
                LLMMessage(role: .user, content: "Use tools"),
                LLMMessage(
                    role: .assistant,
                    content: "",
                    toolCalls: [toolCall],
                    providerPayloads: [
                        "openai.responses.input_items": [
                            .object([
                                "type": .string("reasoning"),
                                "id": .string("rs_1"),
                                "summary": .array([])
                            ])
                        ]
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
                    parameters: openAISearchToolParameters()
                )
            ]
        ))

        XCTAssertEqual(response.content, "")
        XCTAssertEqual(response.toolCalls, [
            LLMToolCall(id: "call-2", name: "get_project_outline", arguments: ["query": .string("paper")])
        ])
        XCTAssertEqual(response.providerPayloads["openai.responses.input_items"], [
            .object([
                "type": .string("reasoning"),
                "id": .string("rs_2"),
                "summary": .array([])
            ])
        ])
    }

    func testOpenAIDisabledThinkingDoesNotSendUnsupportedNoneForOlderModels() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        StubURLProtocol.handler = { request in
            let body = try openAIRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertNil(json["reasoning"])

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "resp-disabled",
              "status": "completed",
              "model": "gpt-5",
              "output": [
                {
                  "type": "message",
                  "role": "assistant",
                  "content": [{ "type": "output_text", "text": "Hi" }]
                }
              ]
            }
            """.utf8)
            return (response, data)
        }

        let provider = OpenAILLMProvider(
            baseURL: URL(string: "https://example.test/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "gpt-5",
            messages: [LLMMessage(role: .user, content: "Hello")],
            thinkingMode: .disabled
        ))

        XCTAssertEqual(response.content, "Hi")
    }

    func testOpenAIProviderStreamsResponsesDeltasAndCompletion() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        StubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/v1/responses")
            let body = try openAIRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["stream"] as? Bool, true)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let data = Data("""
            event: response.output_text.delta
            data: {"type":"response.output_text.delta","delta":"Hel"}

            event: response.output_text.delta
            data: {"type":"response.output_text.delta","delta":"lo"}

            event: response.completed
            data: {"type":"response.completed","response":{"id":"resp-stream","status":"completed","model":"test-model","output":[{"type":"message","content":[{"type":"output_text","text":"Hello"}]}],"usage":{"input_tokens":5,"output_tokens":2}}}

            """.utf8)
            return (response, data)
        }

        let provider = OpenAILLMProvider(
            baseURL: URL(string: "https://example.test/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "test-model",
            messages: [LLMMessage(role: .user, content: "Hello")]
        ))
        let events = try await collect(stream)

        XCTAssertEqual(events, [
            .textDelta("Hel"),
            .textDelta("lo"),
            .completed(LLMResponse(
                content: "Hello",
                finishReason: "completed",
                usage: TokenUsage(inputTokens: 5, outputTokens: 2),
                providerMessageID: "resp-stream",
                rawModel: "test-model"
            ))
        ])
    }

    func testOpenAIProviderRejectsOversizedStreamingAssistantOutput() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let delta = String(repeating: "x", count: 50_001)
            let data = Data((0..<4).map { _ in
                """
                event: response.output_text.delta
                data: {"type":"response.output_text.delta","delta":"\(delta)"}

                """
            }.joined().utf8)
            return (response, data)
        }

        let provider = OpenAILLMProvider(
            baseURL: URL(string: "https://example.test/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "test-model",
            messages: [LLMMessage(role: .user, content: "Hello")]
        ))

        do {
            _ = try await collect(stream)
            XCTFail("Expected oversized assistant output error.")
        } catch AppError.llm(let message) {
            XCTAssertEqual(message, "Provider response exceeded the assistant output safety limit.")
        }
    }

    func testOpenAIResponsesMapsThinkingEffortAndPreservesTemperatureForNonReasoningModels() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        StubURLProtocol.handler = { request in
            let body = try openAIRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let model = json["model"] as? String
            if model == "gpt-5.4" {
                let reasoning = try XCTUnwrap(json["reasoning"] as? [String: Any])
                XCTAssertEqual(reasoning["effort"] as? String, "xhigh")
                XCTAssertNil(json["temperature"])
            } else {
                XCTAssertEqual(model, "gpt-4.1-mini")
                XCTAssertNil(json["reasoning"])
                XCTAssertEqual(json["temperature"] as? Double, 0.2)
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let payload = Data("""
            {"id":"resp-effort","model":"\(model ?? "")","status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"ok"}]}]}
            """.utf8)
            return (response, payload)
        }

        let provider = OpenAILLMProvider(
            baseURL: URL(string: "https://example.test/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        _ = try await provider.complete(request: LLMRequest(
            model: "gpt-5.4",
            messages: [LLMMessage(role: .user, content: "Reason")],
            temperature: 0.2,
            thinkingMode: .enabled,
            thinkingEffort: .xhigh
        ))
        _ = try await provider.complete(request: LLMRequest(
            model: "gpt-4.1-mini",
            messages: [LLMMessage(role: .user, content: "Chat")],
            temperature: 0.2,
            thinkingMode: .enabled,
            thinkingEffort: .high
        ))
    }
}

private func openAISearchToolParameters() -> LLMJSONValue {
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

private func collect(_ stream: LLMStream) async throws -> [LLMStreamEvent] {
    var events: [LLMStreamEvent] = []
    for try await event in stream {
        events.append(event)
    }
    return events
}

private final class StubURLProtocol: URLProtocol {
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

private func openAIRequestBodyData(from request: URLRequest) throws -> Data {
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
