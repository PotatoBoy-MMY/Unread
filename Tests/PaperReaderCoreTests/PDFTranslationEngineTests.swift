//
//  PDFTranslationEngineTests.swift
//  PaperReaderCoreTests
//
//  作用：针对 BabelDOC sidecar JSON Lines 协议解码及 Anthropic/Gemini 引擎配置生成的单元测试。
//  运行：在安装 Xcode 工具链后通过 `swift test --filter PDFTranslationEngineTests` 运行（可设置 PAPERREADER_ENGINE_E2E=1 验证真实翻译）。
//  输入：模拟的 sidecar JSON Lines 事件串与各类 TranslationSettings 组合。
//  输出：断言协议事件字段与 SidecarJob.Engine 映射符合预期。
//  注意事项：当环境仅安装 Command Line Tools 缺失 XCTest 时由 `#if canImport(XCTest)` 条件跳过，等效逻辑亦在冒烟测试覆盖。
//

import Foundation
import PDFKit
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class PDFTranslationEngineTests: XCTestCase {
    // MARK: - 协议解析

    func testDecodesProgressEventFromSidecar() throws {
        let json = #"{"v":1,"event":"progress","stage":"Translate Paragraphs","label":"翻译正文","progress":42.5,"detail":"12/30"}"#
        let event = try JSONDecoder().decode(SidecarEvent.self, from: Data(json.utf8))

        XCTAssertEqual(event.event, "progress")
        XCTAssertEqual(event.label, "翻译正文")
        XCTAssertEqual(event.progress ?? 0, 42.5, accuracy: 0.001)
    }

    func testDecodesResultEventFromSidecar() throws {
        let json = #"{"v":1,"event":"result","dual_pdf":"/tmp/a.dual.pdf","mono_pdf":"/tmp/a.mono.pdf","seconds":12.5}"#
        let event = try JSONDecoder().decode(SidecarEvent.self, from: Data(json.utf8))

        XCTAssertEqual(event.event, "result")
        XCTAssertEqual(event.dual_pdf, "/tmp/a.dual.pdf")
        XCTAssertEqual(event.mono_pdf, "/tmp/a.mono.pdf")
        XCTAssertEqual(event.seconds ?? 0, 12.5, accuracy: 0.001)
    }

    func testDecodesFailureEventFromSidecar() throws {
        let json = #"{"v":1,"event":"failed","kind":"HTTPError","message":"429 Too Many Requests"}"#
        let event = try JSONDecoder().decode(SidecarEvent.self, from: Data(json.utf8))

        XCTAssertEqual(event.event, "failed")
        XCTAssertEqual(event.message, "429 Too Many Requests")
    }

    // MARK: - 产物命名

    func testOriginalTitleStripsEngineSuffixes() {
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.originalTitle(
                from: "Attention Is All You Need.no_watermark.zh-CN.dual"
            ),
            "Attention Is All You Need"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.originalTitle(from: "Paper.watermarked.en.mono"),
            "Paper"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.originalTitle(from: "Paper.debug.no_watermark.zh-CN.mono"),
            "Paper"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.originalTitle(from: "Paper.zh-CN.dual"),
            "Paper"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.originalTitle(from: "Paper.v2.mono"),
            "Paper.v2"
        )
    }

    func testDetectSourceLanguageHandlesCJKTargetsToEnglish() {
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(
                sampleText: "本文研究希尔伯特射影度量在矩阵空间中的性质。",
                targetLanguage: "en"
            ),
            "zh-CN"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(
                sampleText: "これは日本語の学術論文のテストです。",
                targetLanguage: "en-US"
            ),
            "ja"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(
                sampleText: "이것은 한국어 논문 테스트입니다.",
                targetLanguage: "en"
            ),
            "ko"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(
                sampleText: "The spectral ratio is a bounded reparametrisation.",
                targetLanguage: "en"
            ),
            "en"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(
                sampleText: "这是中文文本",
                targetLanguage: "zh-Hans"
            ),
            "en"
        )
    }

    // MARK: - 进度展示

    func testProgressPrefersEngineStageLabel() {
        let progress = PDFTranslationProgress(
            phase: .translating,
            stageLabel: "重排译文",
            fraction: 0.734
        )

        XCTAssertEqual(progress.displayText, "重排译文 73%")
    }

    func testProgressFallsBackToBlockCounts() {
        let progress = PDFTranslationProgress(
            phase: .translating,
            blocksDone: 12,
            totalBlocks: 40
        )

        XCTAssertEqual(progress.displayText, "翻译中 12/40 段")
    }

    // MARK: - 结果摘要

    func testHighFidelitySummaryListsBothArtifacts() {
        let paperID = "paper-1"
        let dual = makeAttachment(id: "a1", paperID: paperID, fileName: "论文（双语对照）.pdf")
        let mono = makeAttachment(id: "a2", paperID: paperID, fileName: "论文（纯译文）.pdf")
        let outcome = PDFTranslationOutcome(
            attachment: dual,
            extraAttachments: [mono],
            pageCount: 9,
            translatedBlockCount: 0,
            failedBlockCount: 0,
            skippedBlockCount: 0,
            engine: .babeldoc
        )

        XCTAssertEqual(outcome.allAttachments.count, 2)
        XCTAssertTrue(outcome.summaryText.contains("共 9 页"))
        XCTAssertTrue(outcome.summaryText.contains("双语对照"))
        XCTAssertTrue(outcome.summaryText.contains("纯译文"))
    }

    func testMakeEngineConfigurationSupportsMicrosoftAndGoogleWithoutAPIKey() throws {
        for (kind, expectedEngineKind) in [(TranslationServiceKind.google, "google"), (.microsoft, "microsoft")] {
            let settings = TranslationSettings(
                serviceKind: kind,
                targetLanguage: "zh-Hans"
            )
            let config = try BabelDOCPDFTranslationEngine.makeEngineConfiguration(
                settings: settings,
                keychainService: StubKeychainService(secret: "")
            )
            XCTAssertEqual(config.kind, expectedEngineKind)
            XCTAssertNil(config.baseURL)
            XCTAssertNil(config.apiKey)
            XCTAssertNil(config.model)
            XCTAssertNil(config.region)
        }

        let azureSettings = TranslationSettings(
            serviceKind: .microsoft,
            targetLanguage: "zh-Hans",
            microsoftEndpointURL: "https://api.cognitive.microsofttranslator.com",
            microsoftRegion: "eastus",
            microsoftAPIKeyRef: "ms-key"
        )
        let azureConfig = try BabelDOCPDFTranslationEngine.makeEngineConfiguration(
            settings: azureSettings,
            keychainService: StubKeychainService(secret: "az-secret")
        )
        XCTAssertEqual(azureConfig.kind, "microsoft")
        XCTAssertEqual(azureConfig.baseURL, "https://api.cognitive.microsofttranslator.com")
        XCTAssertEqual(azureConfig.apiKey, "az-secret")
        XCTAssertEqual(azureConfig.region, "eastus")
    }

    func testMakeEngineConfigurationSupportsAnthropicAndGemini() throws {
        let cases: [(LLMProviderKind, String)] = [
            (.anthropic, "anthropic"),
            (.gemini, "gemini"),
        ]
        for (kind, expectedEngineKind) in cases {
            let settings = TranslationSettings(
                serviceKind: .llm,
                targetLanguage: "zh-Hans",
                llmProviderKind: kind,
                llmBaseURL: kind.defaultBaseURL,
                llmModelName: "test-model",
                llmAPIKeyRef: "k1"
            )
            let config = try BabelDOCPDFTranslationEngine.makeEngineConfiguration(
                settings: settings,
                keychainService: StubKeychainService(secret: "secret-key")
            )
            XCTAssertEqual(config.kind, expectedEngineKind)
            XCTAssertEqual(config.model, "test-model")
            XCTAssertEqual(config.apiKey, "secret-key")
            XCTAssertEqual(config.baseURL, kind.defaultBaseURL)
        }
    }

    // MARK: - 端到端（需本机已安装引擎，默认跳过）

    /// 手动运行：
    ///   PAPERREADER_ENGINE_E2E=1 swift test --filter PDFTranslationEngineTests/testEngineTranslatesRealPDF
    func testEngineTranslatesRealPDF() async throws {
        guard ProcessInfo.processInfo.environment["PAPERREADER_ENGINE_E2E"] == "1" else {
            throw XCTSkip("未设置 PAPERREADER_ENGINE_E2E=1，跳过真实引擎端到端测试。")
        }

        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/PaperReader/Engines")
        let engine = BabelDOCPDFTranslationEngine(
            settingsRepository: StubTranslationSettingsRepository(settings: .init(
                serviceKind: .llm,
                targetLanguage: "zh-Hans",
                llmProviderKind: .openAI,
                llmBaseURL: "http://127.0.0.1:8765/v1",
                llmModelName: "mock-model",
                llmAPIKeyRef: "e2e-key",
                llmTemperature: 0.2,
                llmMaxTokens: 1200
            )),
            keychainService: StubKeychainService(secret: "mock"),
            rootDirectory: root
        )

        let status = await engine.status()
        XCTAssertTrue(status.isReady, "引擎未就绪：\(status.detail)")

        let source = try makeSamplePDF()
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("engine-e2e-\(UUID().uuidString)", isDirectory: true)

        let artifacts = try await engine.translate(
            PDFFullTextTranslationRequest(
                sourceURL: source,
                outputDirectory: output,
                targetLanguage: "zh-Hans",
                pages: "1"
            )
        ) { _ in }

        XCTAssertNotNil(artifacts.dualPDFURL)
        XCTAssertNotNil(artifacts.monoPDFURL)
        XCTAssertEqual(artifacts.pageCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifacts.dualPDFURL?.path ?? ""))
        XCTAssertTrue(artifacts.dualPDFURL?.lastPathComponent.contains("双语对照") == true)
    }

    // MARK: - 辅助

    private func makeAttachment(id: String, paperID: String, fileName: String) -> Attachment {
        Attachment(
            id: id,
            paperID: paperID,
            fileName: fileName,
            fileType: .pdf,
            role: .supplementary,
            relativePath: "attachments/\(id).pdf",
            fileSize: 1024,
            checksum: nil,
            createdAt: Date()
        )
    }

    private func makeSamplePDF() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("engine-sample-\(UUID().uuidString).pdf")
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw XCTSkip("无法创建测试用 PDF。")
        }
        context.beginPDFPage(nil)
        let text = "Attention is all you need. We propose a new simple network architecture."
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14)
        ]
        let line = NSAttributedString(string: text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(line)
        let path = CGPath(rect: CGRect(x: 60, y: 700, width: 470, height: 80), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), path, nil)
        CTFrameDraw(frame, context)
        context.endPDFPage()
        context.closePDF()
        return url
    }
}

private struct StubTranslationSettingsRepository: TranslationSettingsRepository {
    let settings: TranslationSettings

    func load() async throws -> TranslationSettings { settings }
    func save(_ settings: TranslationSettings) async throws {}
}

private struct StubKeychainService: KeychainService {
    let secret: String

    func saveSecret(_ secret: String, service: String, account: String) throws {}
    func readSecret(service: String, account: String) throws -> String? { secret }
    func deleteSecret(service: String, account: String) throws {}
}

#endif
