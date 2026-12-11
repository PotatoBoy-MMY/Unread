//
//  DeepSeekLLMProviderTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 DeepSeekLLMProvider 的推理思考流（reasoning_content）、工具调用及常规补全响应解析。
//  运行：安装完整 Xcode 后通过 `swift test --filter DeepSeekLLMProviderTests` 运行。
//  输入：DeepSeekStubURLProtocol 模拟的 SSE 块与 JSON 数据。
//  输出：验证 reasoning 与正文消息完整组装。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class DeepSeekLLMProviderTests: XCTestCase {
    override func tearDown() {
        DeepSeekStubURLProtocol.handler = nil
        super.tearDown()
    }

    func testDeepSeekProviderBuildsThinkingRequestAndIgnoresReasoningContent() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeepSeekStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        DeepSeekStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
            let body = try deepSeekRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "deepseek-chat")
            XCTAssertNil(json["temperature"])
            XCTAssertEqual(json["reasoning_effort"] as? String, "high")
            XCTAssertEqual((json["thinking"] as? [String: Any])?["type"] as? String, "enabled")
            XCTAssertEqual((json["response_format"] as? [String: Any])?["type"] as? String, "json_object")
            XCTAssertEqual((json["messages"] as? [[String: Any]])?.first?["content"] as? String, "Hello")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "deepseek-1",
              "model": "deepseek-chat",
              "choices": [
                {
                  "message": {
                    "role": "assistant",
                    "reasoning_content": "hidden reasoning",
                    "content": "Final answer"
                  },
                  "finish_reason": "stop"
                }
              ],
              "usage": { "prompt_tokens": 8, "completion_tokens": 4 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = DeepSeekLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "deepseek-chat",
            messages: [LLMMessage(role: .user, content: "Hello")],
            temperature: 0.4,
            responseFormat: .jsonObject,
            thinkingMode: .enabled
        ))

        XCTAssertEqual(response.content, "Final answer")
        XCTAssertEqual(response.finishReason, "stop")
        XCTAssertEqual(response.usage, TokenUsage(inputTokens: 8, outputTokens: 4))
    }

    func testDeepSeekProviderPreservesMultiRoundMessageOrder() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeepSeekStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        DeepSeekStubURLProtocol.handler = { request in
            let body = try deepSeekRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.compactMap { $0["role"] as? String }, ["system", "user", "assistant", "user"])
            XCTAssertEqual(messages.compactMap { $0["content"] as? String }, [
                "Use the paper context.",
                "What is the algorithm?",
                "The algorithm is CMP-based.",
                "Explain chapter 4."
            ])
            XCTAssertTrue(messages.allSatisfy { $0["reasoning_content"] == nil })

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "deepseek-ordered",
              "model": "deepseek-chat",
              "choices": [
                {
                  "message": {
                    "role": "assistant",
                    "content": "Chapter 4 answer"
                  },
                  "finish_reason": "stop"
                }
              ]
            }
            """.utf8)
            return (response, data)
        }

        let provider = DeepSeekLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "deepseek-chat",
            messages: [
                LLMMessage(role: .system, content: "Use the paper context."),
                LLMMessage(role: .user, content: "What is the algorithm?"),
                LLMMessage(role: .assistant, content: "The algorithm is CMP-based."),
                LLMMessage(role: .user, content: "Explain chapter 4.")
            ]
        ))

        XCTAssertEqual(response.content, "Chapter 4 answer")
    }

    func testDeepSeekProviderEncodesToolsAndParsesToolCalls() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeepSeekStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        DeepSeekStubURLProtocol.handler = { request in
            let body = try deepSeekRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["tool_choice"] as? String, "auto")
            let tools = try XCTUnwrap(json["tools"] as? [[String: Any]])
            XCTAssertEqual((tools.first?["function"] as? [String: Any])?["name"] as? String, "search_paper_text")
            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.last?["reasoning_content"] as? String, "hidden reasoning")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "deepseek-tool",
              "model": "deepseek-chat",
              "choices": [
                {
                  "message": {
                    "role": "assistant",
                    "reasoning_content": "new hidden reasoning",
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

        let provider = DeepSeekLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "deepseek-chat",
            messages: [
                LLMMessage(role: .user, content: "Use tools"),
                LLMMessage(role: .assistant, content: "", reasoningContent: "hidden reasoning")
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
        XCTAssertEqual(response.reasoningContent, "new hidden reasoning")
        XCTAssertEqual(response.toolCalls, [
            LLMToolCall(id: "call-2", name: "get_project_outline", arguments: [:])
        ])
    }

    func testDeepSeekProviderStreamsChatCompletionDeltasAndUsage() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeepSeekStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        DeepSeekStubURLProtocol.handler = { request in
            let body = try deepSeekRequestBodyData(from: request)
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
            data: {"id":"deepseek-stream","model":"deepseek-chat","choices":[{"delta":{"content":"Hi "},"finish_reason":null}]}

            data: {"id":"deepseek-stream","model":"deepseek-chat","choices":[{"delta":{"reasoning_content":"hidden"},"finish_reason":null}]}

            data: {"id":"deepseek-stream","model":"deepseek-chat","choices":[{"delta":{"content":"there"},"finish_reason":null}]}

            data: {"id":"deepseek-stream","model":"deepseek-chat","choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":7,"completion_tokens":2}}

            data: [DONE]

            """.utf8)
            return (response, data)
        }

        let provider = DeepSeekLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "deepseek-chat",
            messages: [LLMMessage(role: .user, content: "Hello")]
        ))
        let events = try await collectDeepSeek(stream)

        XCTAssertEqual(events, [
            .textDelta("Hi "),
            .reasoningDelta("hidden"),
            .textDelta("there"),
            .completed(LLMResponse(
                content: "Hi there",
                finishReason: "stop",
                usage: TokenUsage(inputTokens: 7, outputTokens: 2),
                providerMessageID: "deepseek-stream",
                rawModel: "deepseek-chat",
                reasoningContent: "hidden"
            ))
        ])
    }

    func testDeepSeekProviderStreamsCarriageReturnJoinedChunksAndCacheUsage() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeepSeekStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        DeepSeekStubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let chunks = [
                #"{"id":"deepseek-stream","model":"deepseek-chat","choices":[{"delta":{"role":"assistant","content":null,"reasoning_content":""},"finish_reason":null}],"usage":null}"#,
                #"{"id":"deepseek-stream","model":"deepseek-chat","choices":[{"delta":{"content":null,"reasoning_content":"hidden"},"finish_reason":null}],"usage":null}"#,
                #"{"id":"deepseek-stream","model":"deepseek-chat","choices":[{"delta":{"content":"你好","reasoning_content":null},"finish_reason":null}],"usage":null}"#,
                #"{"id":"deepseek-stream","model":"deepseek-chat","choices":[{"delta":{"content":"！","reasoning_content":null},"finish_reason":"stop"}],"usage":{"prompt_tokens":12,"completion_tokens":2,"prompt_cache_hit_tokens":8,"prompt_cache_miss_tokens":4}}"#,
                "[DONE]"
            ]
            let data = Data(("data: " + chunks.joined(separator: "\r") + "\n\n").utf8)
            return (response, data)
        }

        let provider = DeepSeekLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "deepseek-chat",
            messages: [LLMMessage(role: .user, content: "Hello")]
        ))
        let events = try await collectDeepSeek(stream)

        XCTAssertEqual(events, [
            .reasoningDelta("hidden"),
            .textDelta("你好"),
            .textDelta("！"),
            .completed(LLMResponse(
                content: "你好！",
                finishReason: "stop",
                usage: TokenUsage(
                    inputTokens: 12,
                    outputTokens: 2,
                    cacheHitTokens: 8,
                    cacheMissTokens: 4
                ),
                providerMessageID: "deepseek-stream",
                rawModel: "deepseek-chat",
                reasoningContent: "hidden"
            ))
        ])
    }

    func testDeepSeekProviderSurfacesStreamingErrorEvent() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeepSeekStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        DeepSeekStubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let data = Data("""
            data: {"error":{"message":"bad stream"}}

            """.utf8)
            return (response, data)
        }

        let provider = DeepSeekLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "deepseek-chat",
            messages: [LLMMessage(role: .user, content: "Hello")]
        ))

        do {
            _ = try await collectDeepSeek(stream)
            XCTFail("Expected provider stream error.")
        } catch AppError.llm(let message) {
            XCTAssertEqual(message, "bad stream")
        }
    }

    func testDeepSeekProviderSanitizesUnsupportedStreamingEvent() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeepSeekStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        DeepSeekStubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let data = Data(("data: not-json-" + String(repeating: "x", count: 1_000) + "\u{0000}\n\n").utf8)
            return (response, data)
        }

        let provider = DeepSeekLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "deepseek-chat",
            messages: [LLMMessage(role: .user, content: "Hello")]
        ))

        do {
            _ = try await collectDeepSeek(stream)
            XCTFail("Expected unsupported stream event error.")
        } catch AppError.llm(let message) {
            XCTAssertEqual(message, "DeepSeek stream returned an unsupported event format.")
            XCTAssertFalse(message.contains("unexpected"))
            XCTAssertFalse(message.contains(String(repeating: "x", count: 32)))
        }
    }

    func testDeepSeekProviderSanitizesNonStreamingHTTPErrorBody() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeepSeekStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        DeepSeekStubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 400,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {"error":{"message":"bad\\u0000 \(String(repeating: "x", count: 1_000))"}}
            """.utf8)
            return (response, data)
        }

        let provider = DeepSeekLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )

        do {
            _ = try await provider.complete(request: LLMRequest(
                model: "deepseek-chat",
                messages: [LLMMessage(role: .user, content: "Hello")]
            ))
            XCTFail("Expected HTTP error.")
        } catch AppError.llm(let message) {
            XCTAssertTrue(message.hasPrefix("Provider request failed with HTTP 400: bad"))
            XCTAssertLessThanOrEqual(message.count, 300)
            XCTAssertFalse(message.contains("\u{0000}"))
            XCTAssertFalse(message.contains(String(repeating: "x", count: 512)))
        }
    }

    func testDeepSeekReasonerMapsAllFourThinkingEfforts() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeepSeekStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        nonisolated(unsafe) var capturedEfforts: [String] = []
        DeepSeekStubURLProtocol.handler = { request in
            let body = try deepSeekRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            capturedEfforts.append(json["reasoning_effort"] as? String ?? "<nil>")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let payload = Data("""
            {"id":"ds-effort","model":"deepseek-reasoner","choices":[{"message":{"role":"assistant","content":"ok"},"finish_reason":"stop"}]}
            """.utf8)
            return (response, payload)
        }

        let provider = DeepSeekLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        for effort in LLMThinkingEffort.allCases {
            _ = try await provider.complete(request: LLMRequest(
                model: "deepseek-reasoner",
                messages: [LLMMessage(role: .user, content: "Reason")],
                thinkingMode: .enabled,
                thinkingEffort: effort
            ))
        }
        XCTAssertEqual(capturedEfforts, ["low", "medium", "high", "high"])
    }
}

private func collectDeepSeek(_ stream: LLMStream) async throws -> [LLMStreamEvent] {
    var events: [LLMStreamEvent] = []
    for try await event in stream {
        events.append(event)
    }
    return events
}

private final class DeepSeekStubURLProtocol: URLProtocol {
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

private func deepSeekRequestBodyData(from request: URLRequest) throws -> Data {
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
