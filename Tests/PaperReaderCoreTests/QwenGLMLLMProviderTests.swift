//
//  QwenGLMLLMProviderTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 Qwen 与 GLM 系列模型的思考开关、thinking_budget 分档及无限输出请求体编码与流式解析。
//  运行：安装完整 Xcode 后通过 `swift test --filter QwenGLMLLMProviderTests` 运行。
//  输入：QwenGLMStubURLProtocol 拦截返回的模拟 HTTP / SSE 数据。
//  输出：断言 enable_thinking、thinking_budget、max_tokens 省略及流式事件解析正确。
//  注意事项：无完整 Xcode 的命令行环境下由 PaperReaderSmokeTests 补充端到端验证。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class QwenGLMLLMProviderTests: XCTestCase {
    override func tearDown() {
        QwenGLMStubURLProtocol.handler = nil
        super.tearDown()
    }

    func testQwenProviderBuildsOpenAICompatibleThinkingRequest() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QwenGLMStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        QwenGLMStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/compatible-mode/v1/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
            let body = try qwenGLMRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "qwen-plus")
            XCTAssertEqual(json["max_tokens"] as? Int, 777)
            XCTAssertEqual(json["enable_thinking"] as? Bool, true)
            XCTAssertNil(json["temperature"])
            XCTAssertEqual((json["response_format"] as? [String: Any])?["type"] as? String, "json_object")
            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.compactMap { $0["role"] as? String }, ["system", "user"])
            XCTAssertTrue(messages.allSatisfy { $0["reasoning_content"] == nil })

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "qwen-1",
              "model": "qwen-plus",
              "choices": [
                {
                  "message": {
                    "role": "assistant",
                    "reasoning_content": "hidden",
                    "content": "Final answer"
                  },
                  "finish_reason": "stop"
                }
              ],
              "usage": {
                "prompt_tokens": 8,
                "completion_tokens": 4,
                "prompt_tokens_details": { "cached_tokens": 3 }
              }
            }
            """.utf8)
            return (response, data)
        }

        let provider = QwenLLMProvider(
            baseURL: URL(string: "https://example.test/compatible-mode/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "qwen-plus",
            messages: [
                LLMMessage(role: .system, content: "System prompt"),
                LLMMessage(role: .user, content: "Hello")
            ],
            maxTokens: 777,
            responseFormat: .jsonObject,
            thinkingMode: .enabled
        ))

        XCTAssertEqual(response.content, "Final answer")
        XCTAssertEqual(response.finishReason, "stop")
        XCTAssertEqual(response.usage, TokenUsage(inputTokens: 8, outputTokens: 4, cacheHitTokens: 3))
    }

    func testGLMProviderBuildsThinkingRequestAndConvertsDeveloperRole() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QwenGLMStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        QwenGLMStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/api/paas/v4/chat/completions")
            let body = try qwenGLMRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "glm-5.1")
            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.compactMap { $0["role"] as? String }, ["system", "user"])
            XCTAssertEqual(messages.first?["content"] as? String, "Developer instruction")
            let thinking = try XCTUnwrap(json["thinking"] as? [String: Any])
            XCTAssertEqual(thinking["type"] as? String, "disabled")
            XCTAssertEqual(thinking["clear_thinking"] as? Bool, true)
            XCTAssertEqual((json["response_format"] as? [String: Any])?["type"] as? String, "json_object")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "glm-1",
              "model": "glm-5.1",
              "choices": [
                {
                  "message": { "role": "assistant", "content": "{\\"ok\\":true}" },
                  "finish_reason": "stop"
                }
              ],
              "usage": { "prompt_tokens": 6, "completion_tokens": 3 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = GLMLLMProvider(
            baseURL: URL(string: "https://example.test/api/paas/v4")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "glm-5.1",
            messages: [
                LLMMessage(role: .developer, content: "Developer instruction"),
                LLMMessage(role: .user, content: "Return JSON")
            ],
            responseFormat: .jsonObject,
            thinkingMode: .disabled
        ))

        XCTAssertEqual(response.content, #"{"ok":true}"#)
        XCTAssertEqual(response.usage, TokenUsage(inputTokens: 6, outputTokens: 3))
    }

    func testOpenAICompatibleProviderEncodesToolsAndParsesToolCalls() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QwenGLMStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let toolCall = LLMToolCall(id: "call-1", name: "search_paper_text", arguments: ["query": .string("intro")])

        QwenGLMStubURLProtocol.handler = { request in
            let body = try qwenGLMRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["tool_choice"] as? String, "auto")
            let tools = try XCTUnwrap(json["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.first?["type"] as? String, "function")
            let function = try XCTUnwrap(tools.first?["function"] as? [String: Any])
            XCTAssertEqual(function["name"] as? String, "search_paper_text")
            XCTAssertEqual((function["parameters"] as? [String: Any])?["type"] as? String, "object")

            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.compactMap { $0["role"] as? String }, ["user", "assistant", "tool"])
            let assistantCalls = try XCTUnwrap(messages[1]["tool_calls"] as? [[String: Any]])
            XCTAssertEqual(assistantCalls.first?["id"] as? String, "call-1")
            XCTAssertEqual((assistantCalls.first?["function"] as? [String: Any])?["arguments"] as? String, #"{"query":"intro"}"#)
            XCTAssertEqual(messages[2]["tool_call_id"] as? String, "call-1")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "qwen-tool",
              "model": "qwen-plus",
              "choices": [
                {
                  "message": {
                    "role": "assistant",
                    "content": null,
                    "tool_calls": [
                      {
                        "id": "call-2",
                        "type": "function",
                        "function": {
                          "name": "get_project_outline",
                          "arguments": "{}"
                        }
                      }
                    ]
                  },
                  "finish_reason": "tool_calls"
                }
              ],
              "usage": { "prompt_tokens": 8, "completion_tokens": 1 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = QwenLLMProvider(
            baseURL: URL(string: "https://example.test/compatible-mode/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "qwen-plus",
            messages: [
                LLMMessage(role: .user, content: "Use tools"),
                LLMMessage(role: .assistant, content: "", toolCalls: [toolCall]),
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
                    parameters: .object(["type": .string("object")])
                )
            ]
        ))

        XCTAssertEqual(response.content, "")
        XCTAssertEqual(response.finishReason, "tool_calls")
        XCTAssertEqual(response.toolCalls, [
            LLMToolCall(id: "call-2", name: "get_project_outline", arguments: [:])
        ])
    }

    func testGLMProviderStreamsToolsWithToolStreamFlag() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QwenGLMStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        QwenGLMStubURLProtocol.handler = { request in
            let body = try qwenGLMRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["stream"] as? Bool, true)
            XCTAssertEqual(json["tool_stream"] as? Bool, true)
            XCTAssertEqual(json["tool_choice"] as? String, "auto")
            XCTAssertNotNil(json["tools"])

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let data = Data("""
            data: {"id":"glm-stream","model":"glm-5.1","choices":[{"delta":{"tool_calls":[{"index":0,"id":"call-1","function":{"name":"search_paper_text","arguments":"{\\"query\\":\\"intro\\"}"}}]},"finish_reason":"tool_calls"}]}

            data: [DONE]

            """.utf8)
            return (response, data)
        }

        let provider = GLMLLMProvider(
            baseURL: URL(string: "https://example.test/api/paas/v4")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "glm-5.1",
            messages: [LLMMessage(role: .user, content: "Use tools")],
            tools: [
                LLMTool(
                    name: "search_paper_text",
                    description: "Search.",
                    parameters: .object(["type": .string("object")])
                )
            ]
        ))
        let events = try await collectQwenGLM(stream)

        XCTAssertEqual(events, [
            .completed(LLMResponse(
                content: "",
                finishReason: "tool_calls",
                providerMessageID: "glm-stream",
                rawModel: "glm-5.1",
                toolCalls: [LLMToolCall(id: "call-1", name: "search_paper_text", arguments: ["query": .string("intro")])]
            ))
        ])
    }

    func testQwenProviderStreamsDeltasAndUsage() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QwenGLMStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        QwenGLMStubURLProtocol.handler = { request in
            let body = try qwenGLMRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["stream"] as? Bool, true)
            XCTAssertEqual((json["stream_options"] as? [String: Any])?["include_usage"] as? Bool, true)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let data = Data("""
            data: {"id":"qwen-stream","model":"qwen-plus","choices":[{"delta":{"content":"你"},"finish_reason":null}]}

            data: {"id":"qwen-stream","model":"qwen-plus","choices":[{"delta":{"reasoning_content":"hidden"},"finish_reason":null}]}

            data: {"id":"qwen-stream","model":"qwen-plus","choices":[{"delta":{"content":"好"},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":2}}

            data: [DONE]

            """.utf8)
            return (response, data)
        }

        let provider = QwenLLMProvider(
            baseURL: URL(string: "https://example.test/compatible-mode/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "qwen-plus",
            messages: [LLMMessage(role: .user, content: "Hello")]
        ))
        let events = try await collectQwenGLM(stream)

        XCTAssertEqual(events, [
            .textDelta("你"),
            .reasoningDelta("hidden"),
            .textDelta("好"),
            .completed(LLMResponse(
                content: "你好",
                finishReason: "stop",
                usage: TokenUsage(inputTokens: 5, outputTokens: 2),
                providerMessageID: "qwen-stream",
                rawModel: "qwen-plus",
                reasoningContent: "hidden"
            ))
        ])
    }

    func testQwenMapsThinkingBudgetAndOmitsMaxTokensWhenUnlimited() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QwenGLMStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        QwenGLMStubURLProtocol.handler = { request in
            let body = try qwenGLMRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["enable_thinking"] as? Bool, true)
            XCTAssertEqual(json["thinking_budget"] as? Int, 2048)
            XCTAssertNil(json["max_tokens"])

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let payload = Data("""
            {"id":"qwen-effort","model":"qwen-plus","choices":[{"message":{"role":"assistant","content":"ok"},"finish_reason":"stop"}]}
            """.utf8)
            return (response, payload)
        }

        let provider = QwenLLMProvider(
            baseURL: URL(string: "https://example.test/compatible-mode/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "qwen-plus",
            messages: [LLMMessage(role: .user, content: "Think")],
            temperature: 0.2,
            maxTokens: nil,
            thinkingMode: .enabled,
            thinkingEffort: .low
        ))
        XCTAssertEqual(response.content, "ok")
    }
}

private func collectQwenGLM(_ stream: LLMStream) async throws -> [LLMStreamEvent] {
    var events: [LLMStreamEvent] = []
    for try await event in stream {
        events.append(event)
    }
    return events
}

private final class QwenGLMStubURLProtocol: URLProtocol {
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

private func qwenGLMRequestBodyData(from request: URLRequest) throws -> Data {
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
