//
//  AnthropicLLMProviderTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 AnthropicLLMProvider 的消息编码、SSE 流式响应解析及工具调用参数处理逻辑。
//  运行：安装完整 Xcode 后通过 `swift test --filter AnthropicLLMProviderTests` 运行。
//  输入：由 AnthropicStubURLProtocol 注入的模拟 HTTP 与 SSE 响应流。
//  输出：断言流式事件及最终 LLMResponse 内容正确。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class AnthropicLLMProviderTests: XCTestCase {
    override func tearDown() {
        AnthropicStubURLProtocol.handler = nil
        super.tearDown()
    }

    func testAnthropicProviderBuildsMessagesRequestAndParsesUsage() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnthropicStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        AnthropicStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/v1/messages")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "secret")
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
            let body = try requestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "claude-test")
            XCTAssertEqual(json["temperature"] as? Double, 0.1)
            XCTAssertEqual(json["max_tokens"] as? Int, 777)
            XCTAssertEqual(json["system"] as? String, "System prompt")
            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.first?["role"] as? String, "user")
            XCTAssertEqual(messages.first?["content"] as? String, "Hello")
            XCTAssertNil(json["response_format"])

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "msg_1",
              "type": "message",
              "role": "assistant",
              "model": "claude-test",
              "content": [{ "type": "text", "text": "Hi" }],
              "stop_reason": "end_turn",
              "usage": { "input_tokens": 9, "output_tokens": 2 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = AnthropicLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "claude-test",
            messages: [
                LLMMessage(role: .system, content: "System prompt"),
                LLMMessage(role: .user, content: "Hello")
            ],
            temperature: 0.1,
            maxTokens: 777,
            responseFormat: .jsonObject
        ))

        XCTAssertEqual(response.content, "Hi")
        XCTAssertEqual(response.finishReason, "end_turn")
        XCTAssertEqual(response.usage, TokenUsage(inputTokens: 9, outputTokens: 2))
    }

    func testAnthropicProviderAddsAdaptiveThinkingForClaudeFourModels() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnthropicStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        AnthropicStubURLProtocol.handler = { request in
            let body = try requestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "claude-sonnet-4-5")
            XCTAssertNil(json["temperature"])
            XCTAssertEqual(json["max_tokens"] as? Int, 2048)
            XCTAssertEqual((json["thinking"] as? [String: Any])?["type"] as? String, "adaptive")
            XCTAssertEqual((json["output_config"] as? [String: Any])?["effort"] as? String, "medium")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "msg-thinking",
              "type": "message",
              "role": "assistant",
              "model": "claude-sonnet-4-5",
              "content": [
                { "type": "thinking", "thinking": "hidden" },
                { "type": "text", "text": "Final answer" }
              ],
              "stop_reason": "end_turn",
              "usage": { "input_tokens": 12, "output_tokens": 5 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = AnthropicLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "claude-sonnet-4-5",
            messages: [LLMMessage(role: .user, content: "Hello")],
            maxTokens: 1200,
            thinkingMode: .enabled
        ))

        XCTAssertEqual(response.content, "Final answer")
    }

    func testAnthropicProviderUsesProviderMaximumWhenRequestHasNoLocalMaxTokens() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnthropicStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        AnthropicStubURLProtocol.handler = { request in
            let body = try requestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "claude-sonnet-4-5")
            XCTAssertEqual(json["max_tokens"] as? Int, 64_000)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "msg-provider-max",
              "type": "message",
              "role": "assistant",
              "model": "claude-sonnet-4-5",
              "content": [{ "type": "text", "text": "Provider max" }],
              "stop_reason": "end_turn",
              "usage": { "input_tokens": 9, "output_tokens": 2 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = AnthropicLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "claude-sonnet-4-5",
            messages: [LLMMessage(role: .user, content: "Hello")]
        ))

        XCTAssertEqual(response.content, "Provider max")
    }

    func testAnthropicProviderEncodesToolBlocksAndParsesToolUse() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnthropicStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let toolCall = LLMToolCall(id: "toolu_1", name: "search_paper_text", arguments: ["query": .string("intro")])

        AnthropicStubURLProtocol.handler = { request in
            let body = try requestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let tools = try XCTUnwrap(json["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.first?["name"] as? String, "search_paper_text")
            XCTAssertEqual((tools.first?["input_schema"] as? [String: Any])?["type"] as? String, "object")

            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.compactMap { $0["role"] as? String }, ["user", "assistant", "user"])
            let toolUseBlocks = try XCTUnwrap(messages[1]["content"] as? [[String: Any]])
            XCTAssertEqual(toolUseBlocks[0]["type"] as? String, "thinking")
            XCTAssertEqual(toolUseBlocks[0]["signature"] as? String, "sig-1")
            XCTAssertEqual(toolUseBlocks[1]["type"] as? String, "tool_use")
            XCTAssertEqual(toolUseBlocks[1]["id"] as? String, "toolu_1")
            XCTAssertEqual(toolUseBlocks[1]["name"] as? String, "search_paper_text")
            XCTAssertEqual((toolUseBlocks[1]["input"] as? [String: Any])?["query"] as? String, "intro")
            let toolResultBlocks = try XCTUnwrap(messages[2]["content"] as? [[String: Any]])
            XCTAssertEqual(toolResultBlocks.first?["type"] as? String, "tool_result")
            XCTAssertEqual(toolResultBlocks.first?["tool_use_id"] as? String, "toolu_1")
            XCTAssertEqual(toolResultBlocks.first?["content"] as? String, #"{"results":[]}"#)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "msg-tool",
              "type": "message",
              "role": "assistant",
              "model": "claude-test",
              "content": [
                {
                  "type": "thinking",
                  "thinking": "hidden",
                  "signature": "sig-2"
                },
                {
                  "type": "tool_use",
                  "id": "toolu_2",
                  "name": "get_project_outline",
                  "input": {}
                }
              ],
              "stop_reason": "tool_use",
              "usage": { "input_tokens": 9, "output_tokens": 2 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = AnthropicLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "claude-test",
            messages: [
                LLMMessage(role: .user, content: "Use tools"),
                LLMMessage(
                    role: .assistant,
                    content: "",
                    toolCalls: [toolCall],
                    providerPayloads: [
                        "anthropic.content_blocks": [
                            .object([
                                "type": .string("thinking"),
                                "thinking": .string("hidden"),
                                "signature": .string("sig-1")
                            ])
                        ]
                    ]
                ),
                LLMMessage(
                    role: .tool,
                    content: #"{"results":[]}"#,
                    toolCallID: "toolu_1",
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
        XCTAssertEqual(response.finishReason, "tool_use")
        XCTAssertEqual(response.toolCalls, [
            LLMToolCall(id: "toolu_2", name: "get_project_outline", arguments: [:])
        ])
        XCTAssertEqual(response.providerPayloads["anthropic.content_blocks"], [
            .object([
                "type": .string("thinking"),
                "thinking": .string("hidden"),
                "signature": .string("sig-2")
            ])
        ])
    }

    func testAnthropicProviderStreamsMessagesDeltasAndCompletion() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnthropicStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        AnthropicStubURLProtocol.handler = { request in
            let body = try requestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["stream"] as? Bool, true)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let data = Data("""
            event: message_start
            data: {"type":"message_start","message":{"id":"msg-stream","model":"claude-test","usage":{"input_tokens":9,"output_tokens":0}}}

            event: content_block_delta
            data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi "}}

            event: content_block_delta
            data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hidden"}}

            event: content_block_delta
            data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"there"}}

            event: message_delta
            data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":3}}

            event: message_stop
            data: {"type":"message_stop"}

            """.utf8)
            return (response, data)
        }

        let provider = AnthropicLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "claude-test",
            messages: [LLMMessage(role: .user, content: "Hello")]
        ))
        let events = try await collectAnthropic(stream)

        XCTAssertEqual(events, [
            .textDelta("Hi "),
            .textDelta("there"),
            .completed(LLMResponse(
                content: "Hi there",
                finishReason: "end_turn",
                usage: TokenUsage(inputTokens: 9, outputTokens: 3),
                providerMessageID: "msg-stream",
                rawModel: "claude-test"
            ))
        ])
    }

    func testAnthropicProviderStreamsToolUseWithThinkingPayload() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnthropicStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        AnthropicStubURLProtocol.handler = { request in
            let body = try requestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["stream"] as? Bool, true)
            XCTAssertNotNil(json["tools"])

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let data = Data("""
            event: message_start
            data: {"type":"message_start","message":{"id":"msg-stream-tool","model":"claude-test","usage":{"input_tokens":9,"output_tokens":0}}}

            event: content_block_start
            data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hidden"}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig-stream"}}

            event: content_block_start
            data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_stream","name":"search_paper_text","input":{}}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"query\\":\\"paper\\"}"}}

            event: message_delta
            data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":3}}

            event: message_stop
            data: {"type":"message_stop"}

            """.utf8)
            return (response, data)
        }

        let provider = AnthropicLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "claude-test",
            messages: [LLMMessage(role: .user, content: "Use tools")],
            tools: [
                LLMTool(
                    name: "search_paper_text",
                    description: "Search.",
                    parameters: .object(["type": .string("object")])
                )
            ]
        ))
        let events = try await collectAnthropic(stream)

        XCTAssertEqual(events, [
            .reasoningDelta("hidden"),
            .completed(LLMResponse(
                content: "",
                finishReason: "tool_use",
                usage: TokenUsage(inputTokens: 9, outputTokens: 3),
                providerMessageID: "msg-stream-tool",
                rawModel: "claude-test",
                toolCalls: [
                    LLMToolCall(id: "toolu_stream", name: "search_paper_text", arguments: ["query": .string("paper")])
                ],
                reasoningContent: "hidden",
                providerPayloads: [
                    "anthropic.content_blocks": [
                        .object([
                            "type": .string("thinking"),
                            "thinking": .string("hidden"),
                            "signature": .string("sig-stream")
                        ])
                    ]
                ]
            ))
        ])
    }

    func testAnthropicMapsThinkingEffortAndPreservesTemperatureForLegacyClaude() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnthropicStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        AnthropicStubURLProtocol.handler = { request in
            let body = try requestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let model = json["model"] as? String
            if model == "claude-sonnet-4-6" {
                let thinking = try XCTUnwrap(json["thinking"] as? [String: Any])
                XCTAssertEqual(thinking["type"] as? String, "adaptive")
                let outputConfig = try XCTUnwrap(json["output_config"] as? [String: Any])
                XCTAssertEqual(outputConfig["effort"] as? String, "max")
                XCTAssertNil(json["temperature"])
            } else {
                XCTAssertEqual(model, "claude-3-5-sonnet-20241022")
                XCTAssertNil(json["thinking"])
                XCTAssertEqual(json["temperature"] as? Double, 0.2)
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let payload = Data("""
            {"id":"msg-effort","type":"message","role":"assistant","model":"\(model ?? "")","content":[{"type":"text","text":"ok"}],"stop_reason":"end_turn"}
            """.utf8)
            return (response, payload)
        }

        let provider = AnthropicLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        _ = try await provider.complete(request: LLMRequest(
            model: "claude-sonnet-4-6",
            messages: [LLMMessage(role: .user, content: "Reason")],
            temperature: 0.2,
            maxTokens: nil,
            thinkingMode: .enabled,
            thinkingEffort: .xhigh
        ))
        _ = try await provider.complete(request: LLMRequest(
            model: "claude-3-5-sonnet-20241022",
            messages: [LLMMessage(role: .user, content: "Chat")],
            temperature: 0.2,
            maxTokens: nil,
            thinkingMode: .enabled,
            thinkingEffort: .high
        ))
    }
}

private func collectAnthropic(_ stream: LLMStream) async throws -> [LLMStreamEvent] {
    var events: [LLMStreamEvent] = []
    for try await event in stream {
        events.append(event)
    }
    return events
}

private final class AnthropicStubURLProtocol: URLProtocol {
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

private func requestBodyData(from request: URLRequest) throws -> Data {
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
