//
//  TranslationTests.swift
//  PaperReaderCoreTests
//
//  作用：针对划词翻译用例、LLM/Google/Microsoft 翻译 Provider、文本切片与默认路由的单元测试。
//  运行：在安装 Xcode 工具链后通过 `swift test --filter TranslationTests` 运行。
//  输入：Stub URLProtocol 模拟 HTTP 响应与内存翻译配置仓库。
//  输出：断言各翻译路径请求编码、会话缓存/重试、切片与响应解析符合预期。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过，等效核心用例亦在 PaperReaderSmokeTests 中执行。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class TranslationTests: XCTestCase {
    override func tearDown() {
        TranslationStubURLProtocol.handler = nil
        super.tearDown()
    }

    func testTranslateSelectionUseCaseBuildsRequestFromPDFSelection() async throws {
        let provider = CapturingTranslationProvider(result: TranslationResult(
            sourceText: "source",
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            translatedText: "译文",
            pageRange: 2...3
        ))
        let useCase = TranslateSelectionUseCase(translationProvider: provider)

        let selection = PDFSelectionContext(
            paperID: "paper-1",
            attachmentID: "attachment-1",
            selectedText: "  source  ",
            pageRange: 2...3,
            rendererKind: .pdfKit
        )
        let result = try await useCase.execute(selection: selection, serviceKindOverride: .llm)

        XCTAssertEqual(result.translatedText, "译文")
        XCTAssertEqual(provider.receivedRequests.first?.text, "source")
        XCTAssertEqual(provider.receivedRequests.first?.targetLanguage, "zh-Hans")
        XCTAssertEqual(provider.receivedRequests.first?.serviceKindOverride, .llm)
        XCTAssertEqual(provider.receivedRequests.first?.paperID, "paper-1")
        XCTAssertEqual(provider.receivedRequests.first?.attachmentID, "attachment-1")
        XCTAssertEqual(provider.receivedRequests.first?.pageRange, 2...3)
    }

    func testTranslateSelectionUseCaseRejectsOverLimitTextBeforeProvider() async throws {
        let provider = CapturingTranslationProvider(result: TranslationResult(
            sourceText: "",
            sourceLanguage: nil,
            targetLanguage: "zh-Hans",
            translatedText: ""
        ))
        let useCase = TranslateSelectionUseCase(translationProvider: provider)
        let overLimitText = Array(repeating: "word", count: TranslationTextPolicy.maxSourceWords + 1)
            .joined(separator: " ")
        let selection = PDFSelectionContext(
            paperID: "paper-1",
            attachmentID: nil,
            selectedText: overLimitText,
            pageRange: 0...0,
            rendererKind: .pdfKit
        )

        do {
            _ = try await useCase.execute(selection: selection)
            XCTFail("Expected over-limit text to throw.")
        } catch let error as AppError {
            XCTAssertEqual(error, .validation(TranslationTextPolicy.overLimitMessage))
        }
        XCTAssertTrue(provider.receivedRequests.isEmpty)
    }

    func testLLMTranslationProviderRequestsJSONObjectAndParsesContract() async throws {
        let settingsRepository = InMemoryTranslationSettingsRepository(settings: TranslationSettings(
            serviceKind: .llm,
            targetLanguage: "zh-Hans",
            llmBaseURL: "https://example.test/v1",
            llmModelName: "translation-model",
            llmAPIKeyRef: "translation-key",
            llmTemperature: 0.15,
            llmMaxTokens: 900
        ))
        let keychain = InMemoryKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.translationService, account: "translation-key")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        TranslationStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/v1/responses")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
            let body = try requestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "translation-model")
            XCTAssertEqual(json["temperature"] as? Double, 0.1)
            XCTAssertEqual(json["max_output_tokens"] as? Int, 320)
            XCTAssertEqual((json["text"] as? [String: Any]).flatMap { ($0["format"] as? [String: Any])?["type"] as? String }, "json_object")
            let input = try XCTUnwrap(json["input"] as? [[String: Any]])
            XCTAssertEqual(input.first?["role"] as? String, "system")
            XCTAssertTrue((input.first?["content"] as? String)?.contains("必须返回的 JSON 结构") == true)
            XCTAssertEqual(input.last?["role"] as? String, "user")
            let userPrompt = try XCTUnwrap(input.last?["content"] as? String)
            XCTAssertTrue(userPrompt.contains("任务：translate_selection"))
            XCTAssertTrue(userPrompt.contains("论文 ID：paper-1"))
            XCTAssertTrue(userPrompt.contains("PDF 页码范围：1-1"))
            XCTAssertTrue(userPrompt.contains("用户待翻译文本边界"))
            XCTAssertTrue(userPrompt.contains("clade-level metaproductivity"))

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "resp-translation",
              "status": "completed",
              "model": "translation-model",
              "output": [
                {
                  "type": "message",
                  "role": "assistant",
                  "content": [
                    {
                      "type": "output_text",
                      "text": "{\\"schemaVersion\\":\\"paper-reader.translation.v1\\",\\"task\\":\\"translate_selection\\",\\"sourceLanguage\\":\\"en\\",\\"targetLanguage\\":\\"zh-Hans\\",\\"translation\\":\\"为了解决这种不匹配问题，我们引入了进化枝级元生产力。\\",\\"glossary\\":[{\\"source\\":\\"clade-level metaproductivity\\",\\"target\\":\\"进化枝级元生产力\\",\\"note\\":\\"论文核心术语\\"}]}"
                    }
                  ]
                }
              ],
              "usage": { "input_tokens": 42, "output_tokens": 24 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = LLMTranslationProvider(
            settingsRepository: settingsRepository,
            keychainService: keychain,
            urlSession: session
        )

        let result = try await provider.translate(request: TranslationRequest(
            text: "To address this mismatch, we introduce clade-level metaproductivity.",
            targetLanguage: "zh-Hans",
            paperID: "paper-1",
            pageRange: 0...0
        ))

        XCTAssertEqual(result.sourceLanguage, "en")
        XCTAssertEqual(result.targetLanguage, "zh-Hans")
        XCTAssertEqual(result.rawModel, "translation-model")
        XCTAssertTrue(result.translatedText.contains("进化枝级元生产力"))
        XCTAssertEqual(result.glossary.first?.source, "clade-level metaproductivity")
        XCTAssertEqual(result.pageRange, 0...0)
    }

    func testLLMTranslationProviderUsesAnthropicSettings() async throws {
        let settingsRepository = InMemoryTranslationSettingsRepository(settings: TranslationSettings(
            serviceKind: .llm,
            targetLanguage: "zh-Hans",
            llmProviderKind: .anthropic,
            llmBaseURL: "https://example.test",
            llmModelName: "claude-translation",
            llmAPIKeyRef: "translation-key",
            llmTemperature: 0.1,
            llmMaxTokens: 800
        ))
        let keychain = InMemoryKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.translationService, account: "translation-key")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        TranslationStubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/v1/messages")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "secret")
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
            let body = try requestBodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "claude-translation")
            XCTAssertEqual(json["temperature"] as? Double, 0.1)
            XCTAssertEqual(json["max_tokens"] as? Int, 320)
            XCTAssertTrue((json["system"] as? String)?.contains("必须返回的 JSON 结构") == true)
            XCTAssertNil(json["response_format"])
            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.first?["role"] as? String, "user")
            XCTAssertTrue((messages.first?["content"] as? String)?.contains("用户待翻译文本边界") == true)

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "msg-translation",
              "model": "claude-translation",
              "content": [
                {
                  "type": "text",
                  "text": "{\\"schemaVersion\\":\\"paper-reader.translation.v1\\",\\"task\\":\\"translate_selection\\",\\"sourceLanguage\\":\\"en\\",\\"targetLanguage\\":\\"zh-Hans\\",\\"translation\\":\\"Anthropic 翻译结果。\\",\\"glossary\\":[]}"
                }
              ],
              "stop_reason": "end_turn",
              "usage": { "input_tokens": 30, "output_tokens": 10 }
            }
            """.utf8)
            return (response, data)
        }

        let provider = LLMTranslationProvider(
            settingsRepository: settingsRepository,
            keychainService: keychain,
            urlSession: session
        )

        let result = try await provider.translate(request: TranslationRequest(
            text: "Validate Anthropic translation.",
            targetLanguage: "zh-Hans"
        ))

        XCTAssertEqual(result.translatedText, "Anthropic 翻译结果。")
        XCTAssertEqual(result.rawModel, "claude-translation")
    }

    func testLLMTranslationProviderFallsBackToPlainTextResponse() async throws {
        let settingsRepository = InMemoryTranslationSettingsRepository(settings: TranslationSettings(
            serviceKind: .llm,
            targetLanguage: "zh-Hans",
            llmBaseURL: "https://example.test/v1",
            llmModelName: "translation-model",
            llmAPIKeyRef: "translation-key"
        ))
        let keychain = InMemoryKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.translationService, account: "translation-key")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        TranslationStubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "resp-invalid",
              "status": "completed",
              "model": "translation-model",
              "output": [
                {
                  "type": "message",
                  "role": "assistant",
                  "content": [
                    { "type": "output_text", "text": "译文：你好" }
                  ]
                }
              ]
            }
            """.utf8)
            return (response, data)
        }
        let provider = LLMTranslationProvider(
            settingsRepository: settingsRepository,
            keychainService: keychain,
            urlSession: session
        )

        let result = try await provider.translate(request: TranslationRequest(text: "Hello", targetLanguage: "zh-Hans"))

        XCTAssertEqual(result.translatedText, "你好")
        XCTAssertNil(result.sourceLanguage)
        XCTAssertEqual(result.targetLanguage, "zh-Hans")
    }

    func testTranslationPayloadDecoderRejectsMalformedJSONObject() throws {
        XCTAssertThrowsError(try TranslationPayloadDecoder.decode(
            content: #"{"translation": 1}"#,
            fallbackTargetLanguage: "zh-Hans"
        )) { error in
            XCTAssertEqual(
                error.localizedDescription,
                AppError.llm("Translation response did not match the required JSON contract.").localizedDescription
            )
        }
    }

    func testGoogleTranslationProviderBuildsRequestAndParsesResponse() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        TranslationStubURLProtocol.handler = { request in
            let components = try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            XCTAssertEqual(query["client"], "gtx")
            XCTAssertEqual(query["sl"], "auto")
            XCTAssertEqual(query["tl"], "zh-CN")
            XCTAssertEqual(query["dt"], "t")
            XCTAssertEqual(query["q"], "hello")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data(#"[[["你好","hello",null,null,1]],null,"en"]"#.utf8)
            return (response, data)
        }

        let provider = GoogleTranslationProvider(urlSession: session)
        let result = try await provider.translate(request: TranslationRequest(
            text: "hello",
            targetLanguage: "zh-Hans",
            pageRange: 4...4
        ))

        XCTAssertEqual(result.translatedText, "你好")
        XCTAssertEqual(result.sourceLanguage, "en")
        XCTAssertEqual(result.rawModel, "google-translate")
        XCTAssertEqual(result.pageRange, 4...4)
    }

    func testGoogleTranslationProviderNormalizesReturnedLineBreaksIntoParagraph() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        TranslationStubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data(#"[[["这是\n一个","This is",null,null,1],[" Transformer\r\n模型"," a Transformer model",null,null,1],["。\n下一句","Next sentence",null,null,1]],null,"en"]"#.utf8)
            return (response, data)
        }

        let provider = GoogleTranslationProvider(urlSession: session)
        let result = try await provider.translate(request: TranslationRequest(
            text: "This is a Transformer model. Next sentence.",
            targetLanguage: "zh-Hans"
        ))

        XCTAssertEqual(result.translatedText, "这是一个 Transformer 模型。下一句")
    }

    func testDefaultTranslationProviderUsesSavedServiceKind() async throws {
        let settingsRepository = InMemoryTranslationSettingsRepository(settings: TranslationSettings(
            serviceKind: .google,
            targetLanguage: "zh-Hans"
        ))
        let google = StaticTranslationProvider(label: "google")
        let microsoft = StaticTranslationProvider(label: "microsoft")
        let llm = StaticTranslationProvider(label: "llm")
        let provider = DefaultTranslationProvider(
            settingsRepository: settingsRepository,
            googleProvider: google,
            microsoftProvider: microsoft,
            llmProvider: llm
        )

        let googleResult = try await provider.translate(request: TranslationRequest(text: "hello", targetLanguage: "en"))
        XCTAssertEqual(googleResult.translatedText, "google")
        XCTAssertEqual(google.receivedRequests.first?.targetLanguage, "zh-Hans")
        XCTAssertTrue(microsoft.receivedRequests.isEmpty)
        XCTAssertTrue(llm.receivedRequests.isEmpty)

        settingsRepository.settings = TranslationSettings(serviceKind: .microsoft, targetLanguage: "ja")
        let microsoftResult = try await provider.translate(request: TranslationRequest(text: "hello", targetLanguage: "en"))
        XCTAssertEqual(microsoftResult.translatedText, "microsoft")
        XCTAssertEqual(microsoft.receivedRequests.first?.targetLanguage, "ja")

        settingsRepository.settings = TranslationSettings(serviceKind: .llm, targetLanguage: "en")
        let llmResult = try await provider.translate(request: TranslationRequest(text: "hello", targetLanguage: "zh-Hans"))
        XCTAssertEqual(llmResult.translatedText, "llm")
        XCTAssertEqual(llm.receivedRequests.first?.targetLanguage, "en")

        let overrideResult = try await provider.translate(request: TranslationRequest(
            text: "hello",
            targetLanguage: "zh-Hans",
            serviceKindOverride: .microsoft
        ))
        XCTAssertEqual(overrideResult.translatedText, "microsoft")
        XCTAssertEqual(microsoft.receivedRequests.last?.targetLanguage, "en")
    }

    func testMicrosoftTranslationProviderExtractsSessionAndEncodesFormBody() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        var requests: [URLRequest] = []
        TranslationStubURLProtocol.handler = { request in
            requests.append(request)
            let url = try XCTUnwrap(request.url)
            if request.httpMethod == "GET" {
                XCTAssertEqual(url.absoluteString, "https://cn.bing.com/translator")
                let html = """
                <html><div data-iid="translator.5023"></div><script>
                var params_AbusePreventionHelper = [1796559510963,"tok-abc-123",3600000];
                _G={IG:"IGHEX123456"};
                </script></html>
                """
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"])!
                return (response, Data(html.utf8))
            }

            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(url.host, "cn.bing.com")
            XCTAssertEqual(url.path, "/ttranslatev3")
            let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            XCTAssertEqual(query["IG"], "IGHEX123456")
            XCTAssertEqual(query["IID"], "translator.5023")
            XCTAssertEqual(query["SFX"], "1")
            let bodyString = String(data: try requestBodyData(from: request), encoding: .utf8) ?? ""
            XCTAssertTrue(bodyString.contains("fromLang=auto-detect"))
            XCTAssertTrue(bodyString.contains("to=zh-Hans"))
            XCTAssertTrue(bodyString.contains("token=tok-abc-123"))
            XCTAssertTrue(bodyString.contains("key=1796559510963"))
            XCTAssertTrue(bodyString.contains("A%20%2B%20B%20%3D%20C%20%26%20D"))

            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            let payload = Data(#"[{"translations":[{"text":"A + B = C & D 的译文","to":"zh-Hans"}],"detectedLanguage":{"language":"en"}}]"#.utf8)
            return (response, payload)
        }

        let provider = MicrosoftTranslationProvider(urlSession: session)
        let result = try await provider.translate(request: TranslationRequest(
            text: "A + B = C & D",
            targetLanguage: "zh-Hans",
            pageRange: 1...2
        ))

        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(result.translatedText, "A + B = C & D 的译文")
        XCTAssertEqual(result.sourceLanguage, "en")
        XCTAssertEqual(result.rawModel, "microsoft-translate")
        XCTAssertEqual(result.pageRange, 1...2)
    }

    func testMicrosoftTranslationProviderCachesSessionAndRefreshesOnExpiredToken() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        var getCount = 0
        var postCount = 0
        TranslationStubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            if request.httpMethod == "GET" {
                getCount += 1
                let token = getCount == 1 ? "token-1" : "token-2"
                let html = #"<html><div data-iid="translator.5023"></div><script>IG:"IG1";var params_AbusePreventionHelper = [1000,"\#(token)",3600000];</script></html>"#
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, Data(html.utf8))
            }

            postCount += 1
            let body = String(data: try requestBodyData(from: request), encoding: .utf8) ?? ""
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if postCount == 2 {
                XCTAssertTrue(body.contains("token=token-1"))
                return (response, Data(#"{"statusCode":400,"errorMessage":"expired"}"#.utf8))
            }
            if postCount == 3 {
                XCTAssertTrue(body.contains("token=token-2"))
            }
            return (response, Data(#"[{"translations":[{"text":"你好","to":"zh-Hans"}],"detectedLanguage":{"language":"en"}}]"#.utf8))
        }

        let provider = MicrosoftTranslationProvider(urlSession: session)
        let first = try await provider.translate(request: TranslationRequest(text: "Hello", targetLanguage: "zh-Hans"))
        let second = try await provider.translate(request: TranslationRequest(text: "World", targetLanguage: "zh-Hans"))

        XCTAssertEqual(first.translatedText, "你好")
        XCTAssertEqual(second.translatedText, "你好")
        XCTAssertEqual(getCount, 2)
        XCTAssertEqual(postCount, 3)
    }

    func testMicrosoftTranslationProviderSplitsLongTextAndDetectsCaptcha() async throws {
        let longText = Array(repeating: "Machine learning models require rigorous evaluation.", count: 30)
            .joined(separator: " ")
        let chunks = MicrosoftTranslationProvider.splitTextChunks(longText, maxCharacters: 900)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 900 })

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        TranslationStubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if request.httpMethod == "GET" {
                let html = #"<html><script>IG:"IG9";var params_AbusePreventionHelper = [1,"tok",3600000];</script></html>"#
                return (response, Data(html.utf8))
            }
            return (response, Data(#"{"ShowCaptcha":true}"#.utf8))
        }

        let provider = MicrosoftTranslationProvider(urlSession: session)
        do {
            _ = try await provider.translate(request: TranslationRequest(text: "Hello", targetLanguage: "zh-Hans"))
            XCTFail("Expected captcha error.")
        } catch let error as AppError {
            XCTAssertTrue(error.localizedDescription.contains("Captcha"))
        }
    }

    func testMicrosoftTranslationProviderUsesAzureAPIWhenKeyConfigured() async throws {
        let settingsRepository = InMemoryTranslationSettingsRepository(settings: TranslationSettings(
            serviceKind: .microsoft,
            targetLanguage: "zh-Hans",
            microsoftEndpointURL: "https://api.translator.azure.cn/",
            microsoftRegion: "chinaeast2",
            microsoftAPIKeyRef: "translation-microsoft-api-key"
        ))
        let keychain = InMemoryKeychainService()
        try keychain.saveSecret(
            "azure-secret-key",
            service: KeychainConstants.translationService,
            account: "translation-microsoft-api-key"
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationStubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        TranslationStubURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(url.host, "api.translator.azure.cn")
            XCTAssertEqual(url.path, "/translate")
            let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            XCTAssertEqual(query["api-version"], "3.0")
            XCTAssertEqual(query["to"], "zh-Hans")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Key"), "azure-secret-key")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Region"), "chinaeast2")
            let bodyJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: try requestBodyData(from: request)) as? [[String: String]])
            XCTAssertEqual(bodyJSON.first?["Text"], "Hello Azure")

            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (response, Data(#"[{"detectedLanguage":{"language":"en","score":1.0},"translations":[{"text":"你好 Azure","to":"zh-Hans"}]}]"#.utf8))
        }

        let provider = MicrosoftTranslationProvider(
            settingsRepository: settingsRepository,
            keychainService: keychain,
            urlSession: session
        )
        let result = try await provider.translate(request: TranslationRequest(
            text: "Hello Azure",
            targetLanguage: "zh-Hans"
        ))

        XCTAssertEqual(result.translatedText, "你好 Azure")
        XCTAssertEqual(result.sourceLanguage, "en")
        XCTAssertEqual(result.rawModel, "microsoft-azure-translator")
    }

    func testSaveTranslationSettingsOnlyUpdatesDefaultRouteAndLanguage() async throws {
        let originalSettings = TranslationSettings(
            serviceKind: .llm,
            targetLanguage: "zh-Hans",
            llmProviderKind: .anthropic,
            llmBaseURL: "https://translation.example.test",
            llmModelName: "legacy-translation-model",
            llmAPIKeyRef: "legacy-key",
            llmTemperature: 0.1,
            llmMaxTokens: 800
        )
        let repository = InMemoryTranslationSettingsRepository(settings: originalSettings)

        let saved = try await SaveTranslationSettingsUseCase(repository: repository).execute(
            serviceKind: .google,
            targetLanguage: "ja"
        )

        XCTAssertEqual(saved.serviceKind, .google)
        XCTAssertEqual(saved.targetLanguage, "ja")
        XCTAssertEqual(saved.llmProviderKind, originalSettings.llmProviderKind)
        XCTAssertEqual(saved.llmBaseURL, originalSettings.llmBaseURL)
        XCTAssertEqual(saved.llmModelName, originalSettings.llmModelName)
        XCTAssertEqual(saved.llmAPIKeyRef, originalSettings.llmAPIKeyRef)
        XCTAssertEqual(saved.llmTemperature, originalSettings.llmTemperature)
        XCTAssertEqual(saved.llmMaxTokens, originalSettings.llmMaxTokens)
    }

    func testTranslationTextNormalizerRemovesSpaceAfterCJKPunctuation() {
        XCTAssertEqual(
            TranslationTextNormalizer.normalize("此外，  SPD 矩阵可以定义相似性。 下一句"),
            "此外，SPD 矩阵可以定义相似性。下一句"
        )
        XCTAssertEqual(
            TranslationTextNormalizer.normalize("i) 分离性：  d_SR(G, G) = 0"),
            "i)分离性：d_SR(G, G) = 0"
        )
        XCTAssertEqual(
            TranslationTextNormalizer.normalize("这是一个 Transformer 模型。下一句"),
            "这是一个 Transformer 模型。下一句"
        )
    }
}

private final class CapturingTranslationProvider: TranslationProvider, @unchecked Sendable {
    private let result: TranslationResult
    private(set) var receivedRequests: [TranslationRequest] = []

    init(result: TranslationResult) {
        self.result = result
    }

    func translate(request: TranslationRequest) async throws -> TranslationResult {
        receivedRequests.append(request)
        return result
    }
}

private final class InMemoryTranslationSettingsRepository: TranslationSettingsRepository, @unchecked Sendable {
    var settings: TranslationSettings

    init(settings: TranslationSettings) {
        self.settings = settings
    }

    func load() async throws -> TranslationSettings {
        settings
    }

    func save(_ settings: TranslationSettings) async throws {
        self.settings = settings
    }
}

private final class InMemoryKeychainService: KeychainService, @unchecked Sendable {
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

private final class StaticTranslationProvider: TranslationProvider, @unchecked Sendable {
    private let label: String
    private(set) var receivedRequests: [TranslationRequest] = []

    init(label: String) {
        self.label = label
    }

    func translate(request: TranslationRequest) async throws -> TranslationResult {
        receivedRequests.append(request)
        return TranslationResult(
            sourceText: request.text,
            sourceLanguage: request.sourceLanguage,
            targetLanguage: request.targetLanguage,
            translatedText: label,
            pageRange: request.pageRange
        )
    }
}

private final class TranslationStubURLProtocol: URLProtocol {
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
