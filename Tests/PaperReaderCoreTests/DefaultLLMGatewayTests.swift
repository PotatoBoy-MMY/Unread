//
//  DefaultLLMGatewayTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 DefaultLLMGateway 按 ModelProfile 路由至不同本地直连 Provider 及凭据读取的行为。
//  运行：安装完整 Xcode 后通过 `swift test --filter DefaultLLMGatewayTests` 运行。
//  输入：内存档案与 GatewayStubURLProtocol 拦截的网络请求。
//  输出：断言端点地址、协议切换与响应转发无误。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class DefaultLLMGatewayTests: XCTestCase {
    override func tearDown() {
        GatewayStubURLProtocol.handler = nil
        super.tearDown()
    }

    func testGatewayReturnsSettingsPromptWhenNoAPIIsConfigured() async throws {
        let repository = InMemoryModelProfileRepository(profiles: [])
        let gateway = DefaultLLMGateway(
            modelProfileRepository: repository,
            keychainService: InMemoryModelKeychainService()
        )

        let response = try await gateway.complete(request: LLMGatewayRequest(
            modelProfileID: nil,
            context: LLMContext(messages: [LLMMessage(role: .user, content: "Hello")], contextRefs: [])
        ))

        XCTAssertEqual(response.content, DefaultLLMGateway.missingAPIConfigurationMessage)
        XCTAssertEqual(response.finishReason, "missing_api_configuration")
    }

    func testGatewayReturnsSettingsPromptWhenAPIKeyIsMissing() async throws {
        let now = Date()
        let profile = ModelProfile(
            id: "profile-1",
            displayName: "Claude",
            providerKind: .anthropic,
            baseURL: "https://example.test",
            modelName: "claude-test",
            apiKeyRef: "missing-key",
            temperature: 0.2,
            maxTokens: nil,
            isDefault: true,
            createdAt: now,
            updatedAt: now
        )
        let repository = InMemoryModelProfileRepository(profiles: [profile])
        let gateway = DefaultLLMGateway(
            modelProfileRepository: repository,
            keychainService: InMemoryModelKeychainService()
        )

        let response = try await gateway.complete(request: LLMGatewayRequest(
            modelProfileID: nil,
            context: LLMContext(messages: [LLMMessage(role: .user, content: "Hello")], contextRefs: [])
        ))

        XCTAssertEqual(response.content, DefaultLLMGateway.missingAPIConfigurationMessage)
        XCTAssertEqual(response.finishReason, "missing_api_configuration")
    }

    func testGatewayStreamsSettingsPromptWhenNoAPIIsConfigured() async throws {
        let repository = InMemoryModelProfileRepository(profiles: [])
        let gateway = DefaultLLMGateway(
            modelProfileRepository: repository,
            keychainService: InMemoryModelKeychainService()
        )

        let stream = try await gateway.stream(request: LLMGatewayRequest(
            modelProfileID: nil,
            context: LLMContext(messages: [LLMMessage(role: .user, content: "Hello")], contextRefs: [])
        ))
        var events: [LLMStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        XCTAssertEqual(events, [
            .textDelta(DefaultLLMGateway.missingAPIConfigurationMessage),
            .completed(LLMResponse(
                content: DefaultLLMGateway.missingAPIConfigurationMessage,
                finishReason: "missing_api_configuration"
            ))
        ])
    }

    func testGatewayRoutesStreamingRequestToConfiguredProvider() async throws {
        let now = Date()
        let profile = ModelProfile(
            id: "profile-openai",
            displayName: "OpenAI",
            providerKind: .openAI,
            baseURL: "https://example.test/v1",
            modelName: "test-model",
            apiKeyRef: "stored-key",
            temperature: 0.2,
            maxTokens: nil,
            isDefault: true,
            allowsThinking: true,
            createdAt: now,
            updatedAt: now
        )
        let repository = InMemoryModelProfileRepository(profiles: [profile])
        let keychain = InMemoryModelKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.service, account: "stored-key")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatewayStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        GatewayStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/v1/responses")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
            let body = try gatewayRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "test-model")
            XCTAssertEqual(json["stream"] as? Bool, true)
            XCTAssertNil(json["max_output_tokens"])
            XCTAssertEqual((json["reasoning"] as? [String: Any])?["effort"] as? String, "medium")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let data = Data("""
            event: response.output_text.delta
            data: {"type":"response.output_text.delta","delta":"Hi"}

            event: response.completed
            data: {"type":"response.completed","response":{"id":"resp-gateway","status":"completed","model":"test-model","output":[{"type":"message","content":[{"type":"output_text","text":"Hi"}]}],"usage":{"input_tokens":3,"output_tokens":1}}}

            """.utf8)
            return (response, data)
        }

        let gateway = DefaultLLMGateway(
            modelProfileRepository: repository,
            keychainService: keychain,
            urlSession: session
        )

        let stream = try await gateway.stream(request: LLMGatewayRequest(
            modelProfileID: nil,
            thinkingEnabled: true,
            context: LLMContext(messages: [LLMMessage(role: .user, content: "Hello")], contextRefs: [])
        ))
        var events: [LLMStreamEvent] = []
        for try await event in stream {
            events.append(event)
        }

        XCTAssertEqual(events, [
            .textDelta("Hi"),
            .completed(LLMResponse(
                content: "Hi",
                finishReason: "completed",
                usage: TokenUsage(inputTokens: 3, outputTokens: 1),
                providerMessageID: "resp-gateway",
                rawModel: "test-model"
            ))
        ])
    }

    func testGatewayRejectsPublicHTTPBaseURLBeforeSendingRequest() async throws {
        let now = Date()
        let profile = ModelProfile(
            id: "profile-openai",
            displayName: "OpenAI",
            providerKind: .openAI,
            baseURL: "http://example.test/v1",
            modelName: "test-model",
            apiKeyRef: "stored-key",
            temperature: 0.2,
            maxTokens: nil,
            isDefault: true,
            createdAt: now,
            updatedAt: now
        )
        let repository = InMemoryModelProfileRepository(profiles: [profile])
        let keychain = InMemoryModelKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.service, account: "stored-key")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatewayStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        var didReceiveRequest = false
        GatewayStubURLProtocol.handler = { request in
            didReceiveRequest = true
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data())
        }

        let gateway = DefaultLLMGateway(
            modelProfileRepository: repository,
            keychainService: keychain,
            urlSession: session
        )

        do {
            _ = try await gateway.complete(request: LLMGatewayRequest(
                modelProfileID: nil,
                context: LLMContext(messages: [LLMMessage(role: .user, content: "Hello")], contextRefs: [])
            ))
            XCTFail("Expected public HTTP base URL to be rejected.")
        } catch {
            XCTAssertFalse(didReceiveRequest)
            XCTAssertTrue(error.localizedDescription.contains("HTTPS"))
        }
    }

    func testGatewayAllowsLocalhostHTTPBaseURL() async throws {
        let now = Date()
        let profile = ModelProfile(
            id: "profile-openai",
            displayName: "OpenAI",
            providerKind: .openAI,
            baseURL: "http://localhost:11434/v1",
            modelName: "test-model",
            apiKeyRef: "stored-key",
            temperature: 0.2,
            maxTokens: nil,
            isDefault: true,
            createdAt: now,
            updatedAt: now
        )
        let repository = InMemoryModelProfileRepository(profiles: [profile])
        let keychain = InMemoryModelKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.service, account: "stored-key")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatewayStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        GatewayStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "http://localhost:11434/v1/responses")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "resp-local",
              "status": "completed",
              "model": "test-model",
              "output": [
                {
                  "type": "message",
                  "role": "assistant",
                  "content": [{ "type": "output_text", "text": "local ok" }]
                }
              ]
            }
            """.utf8)
            return (response, data)
        }

        let gateway = DefaultLLMGateway(
            modelProfileRepository: repository,
            keychainService: keychain,
            urlSession: session
        )

        let response = try await gateway.complete(request: LLMGatewayRequest(
            modelProfileID: nil,
            context: LLMContext(messages: [LLMMessage(role: .user, content: "Hello")], contextRefs: [])
        ))

        XCTAssertEqual(response.content, "local ok")
    }

    func testGatewayEnforcesDefaultTemperatureUnlimitedTokensAndSupportsKeylessLocalOpenAI() async throws {
        let now = Date()
        let profile = ModelProfile(
            id: "profile-ollama",
            displayName: "本地 / OpenAI 兼容 · qwen2.5",
            providerKind: .localOpenAI,
            baseURL: "http://127.0.0.1:11434/v1",
            modelName: "qwen2.5",
            apiKeyRef: nil,
            temperature: 0.4,
            maxTokens: 2048,
            isDefault: true,
            allowsThinking: true,
            apiProtocol: .openAIChatCompletions,
            createdAt: now,
            updatedAt: now
        )
        let repository = InMemoryModelProfileRepository(profiles: [profile])
        let keychain = InMemoryModelKeychainService()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatewayStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        GatewayStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:11434/v1/chat/completions")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            let body = try gatewayRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "qwen2.5")
            XCTAssertEqual(json["temperature"] as? Double, 0.2)
            XCTAssertNil(json["max_tokens"])

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "chatcmpl-local",
              "model": "qwen2.5",
              "choices": [
                {
                  "message": {
                    "role": "assistant",
                    "content": "ollama ok",
                    "reasoning": "step 1"
                  },
                  "finish_reason": "stop"
                }
              ]
            }
            """.utf8)
            return (response, data)
        }

        let gateway = DefaultLLMGateway(
            modelProfileRepository: repository,
            keychainService: keychain,
            urlSession: session
        )

        let response = try await gateway.complete(request: LLMGatewayRequest(
            modelProfileID: nil,
            thinkingEnabled: false,
            context: LLMContext(messages: [LLMMessage(role: .user, content: "Hello")], contextRefs: [])
        ))

        XCTAssertEqual(response.content, "ollama ok")
        XCTAssertEqual(response.reasoningContent, "step 1")
    }

    func testGatewayIgnoresLegacyAllowsThinkingFalseAndUsesChatPreferencesFallback() async throws {
        let now = Date()
        let firstProfile = ModelProfile(
            id: "profile-first",
            displayName: "OpenAI · first",
            providerKind: .openAI,
            baseURL: "https://example.test/v1",
            modelName: "gpt-5.4",
            apiKeyRef: "k1",
            temperature: 0.9,
            maxTokens: 1024,
            isDefault: true,
            allowsThinking: false,
            isEnabledInChat: false,
            createdAt: now,
            updatedAt: now
        )
        let secondProfile = ModelProfile(
            id: "profile-second",
            displayName: "OpenAI · second",
            providerKind: .openAI,
            baseURL: "https://example.test/v1",
            modelName: "gpt-5.4-mini",
            apiKeyRef: "k2",
            temperature: 0.7,
            maxTokens: 512,
            isDefault: false,
            allowsThinking: false,
            isEnabledInChat: true,
            createdAt: now,
            updatedAt: now
        )
        let repository = InMemoryModelProfileRepository(profiles: [firstProfile, secondProfile])
        let preferencesRepo = InMemoryChatPreferencesRepository(
            preferences: ChatPreferences(lastModelProfileID: "profile-second", lastThinkingEffort: .high)
        )
        let keychain = InMemoryModelKeychainService()
        try keychain.saveSecret("secret-2", service: KeychainConstants.service, account: "k2")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatewayStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        GatewayStubURLProtocol.handler = { request in
            let body = try gatewayRequestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "gpt-5.4-mini")
            XCTAssertEqual((json["reasoning"] as? [String: Any])?["effort"] as? String, "high")
            XCTAssertNil(json["max_output_tokens"])
            XCTAssertNil(json["temperature"])

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let payload = Data("""
            {"id":"resp-pref","model":"gpt-5.4-mini","status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"ok"}]}]}
            """.utf8)
            return (response, payload)
        }

        let gateway = DefaultLLMGateway(
            modelProfileRepository: repository,
            keychainService: keychain,
            chatPreferencesRepository: preferencesRepo,
            urlSession: session
        )
        let response = try await gateway.complete(request: LLMGatewayRequest(
            modelProfileID: nil,
            thinkingEnabled: true,
            thinkingEffort: .high,
            context: LLMContext(messages: [LLMMessage(role: .user, content: "Hello")], contextRefs: [])
        ))
        XCTAssertEqual(response.content, "ok")
    }
}

private final class InMemoryChatPreferencesRepository: ChatPreferencesRepository, @unchecked Sendable {
    var preferences: ChatPreferences

    init(preferences: ChatPreferences) {
        self.preferences = preferences
    }

    func load() async throws -> ChatPreferences {
        preferences
    }

    func save(_ preferences: ChatPreferences) async throws {
        self.preferences = preferences
    }
}

private final class InMemoryModelProfileRepository: ModelProfileRepository, @unchecked Sendable {
    var profiles: [ModelProfile]

    init(profiles: [ModelProfile]) {
        self.profiles = profiles
    }

    func list() async throws -> [ModelProfile] {
        profiles
    }

    func find(id: String) async throws -> ModelProfile? {
        profiles.first { $0.id == id }
    }

    func defaultProfile() async throws -> ModelProfile? {
        profiles.first(where: \.isDefault) ?? profiles.first
    }

    func chatEnabledProfiles() async throws -> [ModelProfile] {
        profiles
    }

    func upsert(_ profile: ModelProfile) async throws {
        profiles.removeAll { $0.id == profile.id }
        profiles.append(profile)
    }

    func delete(id: String) async throws {
        profiles.removeAll { $0.id == id }
    }
}

private final class InMemoryModelKeychainService: KeychainService, @unchecked Sendable {
    private var secrets: [String: String] = [:]

    func saveSecret(_ secret: String, service: String, account: String) throws {
        secrets["\(service):\(account)"] = secret
    }

    func readSecret(service: String, account: String) throws -> String? {
        secrets["\(service):\(account)"]
    }

    func deleteSecret(service: String, account: String) throws {
        secrets.removeValue(forKey: "\(service):\(account)")
    }
}

private final class GatewayStubURLProtocol: URLProtocol {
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

private func gatewayRequestBodyData(from request: URLRequest) throws -> Data {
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
