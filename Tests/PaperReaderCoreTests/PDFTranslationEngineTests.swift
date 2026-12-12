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

import CryptoKit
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

    // MARK: - uv 自动引导与首次启动后台静默安装

    func testUVBootstrapParsesSHA256AndSimpleIndexWheels() throws {
        let validHex = String(repeating: "a1b2c3d4", count: 8)
        let manifest = "\(validHex.uppercased())  uv-aarch64-apple-darwin.tar.gz\n"
        XCTAssertEqual(UVBootstrapSupport.parseSHA256Text(manifest), validHex)
        XCTAssertEqual(UVBootstrapSupport.parseSHA256Text("  \(validHex)  "), validHex)
        XCTAssertNil(UVBootstrapSupport.parseSHA256Text("not-a-hash uv.tar.gz"))

        let arm64OldSHA = String(repeating: "1", count: 64)
        let arm64NewSHA = String(repeating: "2", count: 64)
        let universalSHA = String(repeating: "3", count: 64)
        let preReleaseSHA = String(repeating: "4", count: 64)
        let linuxSHA = String(repeating: "5", count: 64)
        let html = """
        <!DOCTYPE html><html><body>
          <a href="../../packages/uv-0.5.31-py3-none-macosx_11_0_arm64.whl#sha256=\(arm64OldSHA)">uv-0.5.31</a>
          <a href="../../packages/uv-0.6.14-py3-none-macosx_11_0_universal2.whl#sha256=\(universalSHA)">uv-0.6.14-univ</a>
          <a href="../../packages/uv-0.6.14-py3-none-macosx_11_0_arm64.whl#sha256=\(arm64NewSHA)">uv-0.6.14-arm64</a>
          <a href="../../packages/uv-0.7.0a1-py3-none-macosx_11_0_arm64.whl#sha256=\(preReleaseSHA)">uv-0.7.0a1</a>
          <a href="../../packages/uv-0.8.0-py3-none-manylinux_2_17_aarch64.whl#sha256=\(linuxSHA)">uv-0.8.0-linux</a>
        </body></html>
        """
        let baseURL = URL(string: "https://pypi.tuna.tsinghua.edu.cn/simple/uv/")!
        let picked = UVBootstrapSupport.parseLatestUVWheelFromSimpleIndex(html: html, baseURL: baseURL, arch: "arm64")
        XCTAssertEqual(
            picked?.url.absoluteString,
            "https://pypi.tuna.tsinghua.edu.cn/packages/uv-0.6.14-py3-none-macosx_11_0_arm64.whl"
        )
        XCTAssertEqual(picked?.sha256, arm64NewSHA)

        let payload = Data("paperreader-uv-bootstrap-payload".utf8)
        let expectedHash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("uv-sha-test-\(UUID().uuidString).bin")
        try payload.write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        XCTAssertTrue(try UVBootstrapSupport.verifySHA256(fileURL: tempFile, expectedHex: expectedHash.uppercased()))
        XCTAssertFalse(try UVBootstrapSupport.verifySHA256(fileURL: tempFile, expectedHex: String(repeating: "0", count: 64)))
    }

    @MainActor
    func testEngineManagerAutoInstallsOnceAndDeduplicatesConcurrentCalls() async throws {
        // 1. 首次启动未安装 -> 自动静默安装一次并就绪，再次检查不重复触发
        let engine1 = StubAutoInstallPDFTranslationEngine(
            initialStatus: PDFTranslationEngineStatus(state: .notInstalled, detail: "未安装")
        )
        let manager1 = PDFTranslationEngineManager(
            loadStatusUseCase: LoadPDFTranslationEngineStatusUseCase(engine: engine1),
            prepareUseCase: PreparePDFTranslationEngineUseCase(engine: engine1),
            autoInstallEnabled: true
        )
        await manager1.ensureInstalledOnLaunchIfNeeded()
        await manager1.waitForCurrentPreparation()
        XCTAssertEqual(engine1.prepareCallCount, 1)
        XCTAssertEqual(manager1.status?.state, .ready)
        XCTAssertFalse(manager1.isPreparing)
        XCTAssertNil(manager1.lastErrorMessage)

        await manager1.ensureInstalledOnLaunchIfNeeded()
        XCTAssertEqual(engine1.prepareCallCount, 1)

        // 2. 进行中再次手动触发 -> 复用同一单飞任务且切换为非静默模式
        let engine2 = StubAutoInstallPDFTranslationEngine(
            initialStatus: PDFTranslationEngineStatus(state: .notInstalled, detail: "未安装"),
            blockUntilResumed: true
        )
        let manager2 = PDFTranslationEngineManager(
            loadStatusUseCase: LoadPDFTranslationEngineStatusUseCase(engine: engine2),
            prepareUseCase: PreparePDFTranslationEngineUseCase(engine: engine2),
            autoInstallEnabled: true
        )
        await manager2.ensureInstalledOnLaunchIfNeeded()
        for _ in 0..<100 where !engine2.hasWaiter {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(manager2.isPreparing)
        XCTAssertTrue(manager2.isAutomaticPreparation)
        manager2.startPreparation(userInitiated: true)
        XCTAssertFalse(manager2.isAutomaticPreparation)
        XCTAssertEqual(engine2.prepareCallCount, 1)
        engine2.resumeWaiter()
        await manager2.waitForCurrentPreparation()
        XCTAssertEqual(engine2.prepareCallCount, 1)
        XCTAssertEqual(manager2.status?.state, .ready)

        // 3. 自动安装失败 -> 静默记录错误且不阻塞崩溃
        let engine3 = StubAutoInstallPDFTranslationEngine(
            initialStatus: PDFTranslationEngineStatus(state: .notInstalled, detail: "未安装"),
            failMessage: "网络不可达"
        )
        let manager3 = PDFTranslationEngineManager(
            loadStatusUseCase: LoadPDFTranslationEngineStatusUseCase(engine: engine3),
            prepareUseCase: PreparePDFTranslationEngineUseCase(engine: engine3),
            autoInstallEnabled: true
        )
        await manager3.ensureInstalledOnLaunchIfNeeded()
        await manager3.waitForCurrentPreparation()
        XCTAssertFalse(manager3.isPreparing)
        XCTAssertEqual(manager3.lastErrorMessage, "网络不可达")

        // 4. 取消进行中的安装任务
        let engine4 = StubAutoInstallPDFTranslationEngine(
            initialStatus: PDFTranslationEngineStatus(state: .notInstalled, detail: "未安装"),
            blockUntilResumed: true
        )
        let manager4 = PDFTranslationEngineManager(
            loadStatusUseCase: LoadPDFTranslationEngineStatusUseCase(engine: engine4),
            prepareUseCase: PreparePDFTranslationEngineUseCase(engine: engine4),
            autoInstallEnabled: true
        )
        manager4.startPreparation(userInitiated: true)
        for _ in 0..<100 where !engine4.hasWaiter {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        manager4.cancelPreparation()
        await manager4.waitForCurrentPreparation()
        XCTAssertFalse(manager4.isPreparing)
        XCTAssertEqual(manager4.status?.state, .notInstalled)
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

private final class StubAutoInstallPDFTranslationEngine: PDFFullTextTranslationEngineProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var currentStatus: PDFTranslationEngineStatus
    private let blockUntilResumed: Bool
    private let failMessage: String?
    private var waitContinuation: CheckedContinuation<Void, Error>?
    private var calls = 0

    init(
        initialStatus: PDFTranslationEngineStatus,
        blockUntilResumed: Bool = false,
        failMessage: String? = nil
    ) {
        self.currentStatus = initialStatus
        self.blockUntilResumed = blockUntilResumed
        self.failMessage = failMessage
    }

    var prepareCallCount: Int {
        lock.withLock { calls }
    }

    var hasWaiter: Bool {
        lock.withLock { waitContinuation != nil }
    }

    func status() async -> PDFTranslationEngineStatus {
        lock.withLock { currentStatus }
    }

    func prepare(progress: @escaping @Sendable (Double, String) async -> Void) async throws {
        lock.withLock { calls += 1 }
        await progress(0.25, "准备运行时…")
        if blockUntilResumed {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let shouldCancelImmediately = lock.withLock { () -> Bool in
                        if Task.isCancelled {
                            return true
                        }
                        waitContinuation = continuation
                        return false
                    }
                    if shouldCancelImmediately {
                        continuation.resume(throwing: CancellationError())
                    }
                }
            } onCancel: {
                let continuation = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                    let pending = waitContinuation
                    waitContinuation = nil
                    return pending
                }
                continuation?.resume(throwing: CancellationError())
            }
        }
        if let failMessage {
            throw AppError.validation(failMessage)
        }
        lock.withLock {
            currentStatus = PDFTranslationEngineStatus(state: .ready, version: "2.8.2", detail: "已就绪")
        }
        await progress(1.0, "高质量排版引擎已就绪。")
    }

    func resumeWaiter() {
        let continuation = lock.withLock { () -> CheckedContinuation<Void, Error>? in
            let pending = waitContinuation
            waitContinuation = nil
            return pending
        }
        continuation?.resume()
    }

    func translate(
        _ request: PDFFullTextTranslationRequest,
        progress: @escaping @Sendable (PDFTranslationProgress) async -> Void
    ) async throws -> PDFFullTextTranslationArtifacts {
        throw AppError.validation("not used")
    }
}

#endif
