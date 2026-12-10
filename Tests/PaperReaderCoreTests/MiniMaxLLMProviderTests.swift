//
//  MiniMaxLLMProviderTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 MiniMaxLLMProvider 的流式补全、推理输出及请求参数编码逻辑。
//  运行：安装完整 Xcode 后通过 `swift test --filter MiniMaxLLMProviderTests` 运行。
//  输入：MiniMaxStubURLProtocol 提供的模拟 SSE 数据流。
//  输出：验证输出文本、Token 统计与错误提示正确。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class MiniMaxLLMProviderTests: XCTestCase {
    override func tearDown() {
        MiniMaxStubURLProtocol.handler = nil
        super.tearDown()
    }

    func testMiniMaxProviderBuildsOpenAICompatibleRequestAndIgnoresUnsupportedResponseFormat() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MiniMaxStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        MiniMaxStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/v1/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
            let body = try miniMaxRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "MiniMax-M2.7")
            XCTAssertEqual(json["max_completion_tokens"] as? Int, 777)
            XCTAssertEqual(json["temperature"] as? Double, 0.2)
            XCTAssertEqual(json["reasoning_split"] as? Bool, true)
            XCTAssertNil(json["response_format"])
            XCTAssertNil(json["thinking"])
            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.compactMap { $0["role"] as? String }, ["system", "system", "user", "assistant", "user"])

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "minimax-1",
              "model": "MiniMax-M2.7",
              "choices": [
                {
                  "message": {
                    "role": "assistant",
                    "reasoning_details": [{ "text": "hidden" }],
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

        let provider = MiniMaxLLMProvider(
            baseURL: URL(string: "https://example.test/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "MiniMax-M2.7",
            messages: [
                LLMMessage(role: .system, content: "System prompt"),
                LLMMessage(role: .developer, content: "Developer prompt"),
                LLMMessage(role: .user, content: "Hello"),
                LLMMessage(role: .assistant, content: "Hi"),
                LLMMessage(role: .user, content: "Continue")
            ],
            temperature: 0.2,
            maxTokens: 777,
            responseFormat: .jsonObject,
            thinkingMode: .enabled
        ))

        XCTAssertEqual(response.content, "Final answer")
        XCTAssertEqual(response.finishReason, "stop")
        XCTAssertEqual(response.usage, TokenUsage(inputTokens: 8, outputTokens: 4))
        XCTAssertEqual(response.providerPayloads["minimax.reasoning_details"], [
            .object(["text": .string("hidden")])
        ])
    }

    func testMiniMaxProviderEncodesToolsAndParsesToolCalls() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MiniMaxStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let previousToolCall = LLMToolCall(id: "call-1", name: "search_paper_text", arguments: ["query": .string("intro")])

        MiniMaxStubURLProtocol.handler = { request in
            let body = try miniMaxRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["tool_choice"] as? String, "auto")
            let tools = try XCTUnwrap(json["tools"] as? [[String: Any]])
            XCTAssertEqual((tools.first?["function"] as? [String: Any])?["name"] as? String, "search_paper_text")
            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.compactMap { $0["role"] as? String }, ["user", "assistant", "tool"])
            let reasoningDetails = try XCTUnwrap(messages[1]["reasoning_details"] as? [[String: Any]])
            XCTAssertEqual(reasoningDetails.first?["text"] as? String, "hidden")
            let assistantCalls = try XCTUnwrap(messages[1]["tool_calls"] as? [[String: Any]])
            XCTAssertEqual(assistantCalls.first?["id"] as? String, "call-1")
            XCTAssertEqual(messages[2]["tool_call_id"] as? String, "call-1")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "minimax-tool",
              "model": "MiniMax-M2.7",
              "choices": [
                {
                  "message": {
                    "role": "assistant",
                    "content": null,
                    "reasoning_details": [{ "text": "new hidden" }],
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

        let provider = MiniMaxLLMProvider(
            baseURL: URL(string: "https://example.test/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "MiniMax-M2.7",
            messages: [
                LLMMessage(role: .user, content: "Use tools"),
                LLMMessage(
                    role: .assistant,
                    content: "",
                    toolCalls: [previousToolCall],
                    providerPayloads: [
                        "minimax.reasoning_details": [.object(["text": .string("hidden")])]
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
                    parameters: .object(["type": .string("object")])
                )
            ]
        ))

        XCTAssertEqual(response.content, "")
        XCTAssertEqual(response.toolCalls, [
            LLMToolCall(id: "call-2", name: "get_project_outline", arguments: [:])
        ])
        XCTAssertEqual(response.providerPayloads["minimax.reasoning_details"], [
            .object(["text": .string("new hidden")])
        ])
    }

    func testMiniMaxProviderStreamsOpenAICompatibleCumulativeDeltas() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MiniMaxStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        MiniMaxStubURLProtocol.handler = { request in
            let body = try miniMaxRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["stream"] as? Bool, true)
            XCTAssertEqual(json["reasoning_split"] as? Bool, true)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let data = Data("""
            data: {"id":"minimax-stream","model":"MiniMax-M2.7","choices":[{"delta":{"content":"Hi"},"finish_reason":null}]}

            data: {"id":"minimax-stream","model":"MiniMax-M2.7","choices":[{"delta":{"content":"Hi there","reasoning_details":[{"text":"hidden"}]},"finish_reason":null}]}

            data: {"id":"minimax-stream","model":"MiniMax-M2.7","choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":9,"completion_tokens":3}}

            data: [DONE]

            """.utf8)
            return (response, data)
        }

        let provider = MiniMaxLLMProvider(
            baseURL: URL(string: "https://example.test/v1")!,
            apiKey: "secret",
            urlSession: session
        )
        let stream = try await provider.stream(request: LLMRequest(
            model: "MiniMax-M2.7",
            messages: [LLMMessage(role: .user, content: "Hello")]
        ))
        let events = try await collectMiniMax(stream)

        XCTAssertEqual(events, [
            .textDelta("Hi"),
            .reasoningDelta("hidden"),
            .textDelta(" there"),
            .completed(LLMResponse(
                content: "Hi there",
                finishReason: "stop",
                usage: TokenUsage(inputTokens: 9, outputTokens: 3),
                providerMessageID: "minimax-stream",
                rawModel: "MiniMax-M2.7",
                reasoningContent: "hidden",
                providerPayloads: [
                    "minimax.reasoning_details": [.object(["text": .string("hidden")])]
                ]
            ))
        ])
    }
}

private func collectMiniMax(_ stream: LLMStream) async throws -> [LLMStreamEvent] {
    var events: [LLMStreamEvent] = []
    for try await event in stream {
        events.append(event)
    }
    return events
}

private final class MiniMaxStubURLProtocol: URLProtocol {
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

private func miniMaxRequestBodyData(from request: URLRequest) throws -> Data {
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
