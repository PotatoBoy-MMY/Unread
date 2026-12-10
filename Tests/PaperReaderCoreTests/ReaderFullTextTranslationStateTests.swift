//
//  ReaderFullTextTranslationStateTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 ReaderViewModel 在全文翻译完成、取消与失败场景下的 fullTextTranslationState 状态流转与自动消失逻辑。
//  运行：在安装完整 Xcode 后通过 `swift test --filter ReaderFullTextTranslationStateTests` 运行。
//  输入：临时目录 SQLite 仓库、Stub 文档翻译引擎与配置了短自动消失时长的 ReaderViewModel。
//  输出：验证翻译完成后自动进入 .completed 并刷新附件列表、随后自动回落至 .idle，取消可立即清空状态，失败态不自动消失且需手动确认清除。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过，相同核心路径亦由 PaperReaderSmokeTests 定向覆盖。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

@MainActor
final class ReaderFullTextTranslationStateTests: XCTestCase {
    func testFullTextTranslationCompletionAutoDismissesAndCancelClearsImmediately() async throws {
        let fixture = try await makeFixture(completionDisplayNanoseconds: 120_000_000)
        defer { try? FileManager.default.removeItem(at: fixture.baseURL) }

        await fixture.viewModel.load()
        XCTAssertEqual(fixture.viewModel.allAttachments.count, 1)

        fixture.viewModel.startFullTextTranslation()
        let outcome = try await waitForCompletion(in: fixture.viewModel)
        XCTAssertEqual(outcome.attachment.paperID, fixture.paperID)
        XCTAssertTrue(fixture.viewModel.allAttachments.contains { $0.id == outcome.attachment.id })

        let becameIdle = await waitUntilIdle(in: fixture.viewModel, maxChecks: 80)
        XCTAssertTrue(becameIdle)

        fixture.viewModel.startFullTextTranslation()
        _ = try await waitForCompletion(in: fixture.viewModel)
        fixture.viewModel.cancelFullTextTranslation()
        XCTAssertEqual(fixture.viewModel.fullTextTranslationState, .idle)
    }

    func testFullTextTranslationFailureDoesNotAutoDismissUntilAcknowledged() async throws {
        let fixture = try await makeFixture(completionDisplayNanoseconds: 80_000_000)
        defer { try? FileManager.default.removeItem(at: fixture.baseURL) }

        await fixture.viewModel.load()
        fixture.translationEngine.shouldFail = true
        fixture.viewModel.startFullTextTranslation()

        var failedMessage: String?
        for _ in 0..<150 {
            if case .failed(let message) = fixture.viewModel.fullTextTranslationState {
                failedMessage = message
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNotNil(failedMessage)

        try await Task.sleep(nanoseconds: 160_000_000)
        if case .failed = fixture.viewModel.fullTextTranslationState {
            // Expected: failure state remains visible for alert acknowledgement.
        } else {
            XCTFail("Expected failed state to stay until acknowledged, got \(fixture.viewModel.fullTextTranslationState)")
        }

        fixture.viewModel.acknowledgeFullTextTranslationResult()
        XCTAssertEqual(fixture.viewModel.fullTextTranslationState, .idle)
    }

    private func waitForCompletion(in viewModel: ReaderViewModel) async throws -> PDFTranslationOutcome {
        for _ in 0..<200 {
            if case .completed(let outcome) = viewModel.fullTextTranslationState {
                return outcome
            }
            if case .failed(let message) = viewModel.fullTextTranslationState {
                XCTFail("Unexpected translation failure: \(message)")
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw NSError(domain: "ReaderFullTextTranslationStateTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for completion"])
    }

    private func waitUntilIdle(in viewModel: ReaderViewModel, maxChecks: Int) async -> Bool {
        for _ in 0..<maxChecks {
            if viewModel.fullTextTranslationState == .idle {
                return true
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return false
    }

    private struct Fixture {
        let baseURL: URL
        let paperID: String
        let translationEngine: StubFullTextTranslationEngine
        let viewModel: ReaderViewModel
    }

    private func makeFixture(completionDisplayNanoseconds: UInt64) async throws -> Fixture {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReaderFullTextStateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)

        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let storage = LocalFileStorageService(baseURL: baseURL)
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let readerStateRepo = SQLiteReaderStateRepository(database: database)
        let chatRepo = SQLiteChatRepository(database: database)
        let projectRepo = SQLiteProjectRepository(database: database)
        let profileRepo = SQLiteModelProfileRepository(database: database)
        let settingsRepo = SQLiteTranslationSettingsRepository(database: database)
        let textIndexRepo = SQLitePaperTextIndexRepository(database: database)
        let noteRepo = SQLitePaperNoteRepository(database: database)
        let noteStorage = LocalPaperNoteStorage(fileStorageService: storage)
        let skillRepo = SQLiteSkillRepository(database: database)
        let keychain = StubKeychainService()

        let paperID = "paper-\(UUID().uuidString)"
        let attachmentID = "att-\(UUID().uuidString)"
        let sourcePDF = baseURL.appendingPathComponent("source.pdf")
        try Data("%PDF-1.7\n".utf8).write(to: sourcePDF)
        let stored = try storage.importAttachment(
            sourceURL: sourcePDF,
            paperID: paperID,
            attachmentID: attachmentID,
            role: .paper
        )
        let now = Date()
        try await paperRepo.insert(Paper(
            id: paperID,
            title: "Completion State Test Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: attachmentID,
            createdAt: now,
            updatedAt: now
        ))
        try await attachmentRepo.insert(Attachment(
            id: attachmentID,
            paperID: paperID,
            fileName: "source.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: stored.relativePath,
            fileSize: stored.fileSize,
            checksum: nil,
            createdAt: now
        ))
        try await settingsRepo.save(TranslationSettings(
            serviceKind: .google,
            targetLanguage: "zh-Hans",
            llmProviderKind: .openAI,
            llmBaseURL: nil,
            llmModelName: "",
            llmAPIKeyRef: nil
        ))

        let ensureIndex = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: PDFKitTextExtractionService(),
            indexRepository: textIndexRepo
        )
        let warmPaper = WarmPaperTextIndexUseCase(
            paperRepository: paperRepo,
            ensureIndexUseCase: ensureIndex
        )
        let listProjectIndexStatus = ListProjectSourceIndexStatusUseCase(
            projectRepository: projectRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            indexRepository: textIndexRepo
        )
        let warmProject = WarmProjectTextIndexesUseCase(
            projectRepository: projectRepo,
            listStatusUseCase: listProjectIndexStatus,
            warmIndexUseCase: warmPaper
        )
        let contextBuilder = StubContextBuilder()
        let llmGateway = StubLLMGateway()
        let importSupplementary = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            warmIndexUseCase: warmPaper
        )
        let translationEngine = StubFullTextTranslationEngine()
        let translateFullText = TranslatePaperFullTextUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            layoutExtractionService: StubLayoutExtractionService(),
            translationEngine: translationEngine,
            composer: StubTranslatedPDFComposer(),
            importSupplementaryAttachmentUseCase: importSupplementary,
            workspace: SystemTranslationWorkspace(),
            translationSettingsRepository: settingsRepo
        )

        let viewModel = ReaderViewModel(
            paperID: paperID,
            attachmentID: attachmentID,
            projectID: nil,
            loadPaperForReadingUseCase: LoadPaperForReadingUseCase(
                paperRepository: paperRepo,
                attachmentRepository: attachmentRepo,
                readerStateRepository: readerStateRepo,
                fileStorageService: storage
            ),
            saveReaderStateUseCase: SaveReaderStateUseCase(readerStateRepository: readerStateRepo),
            loadChatUseCase: LoadChatUseCase(chatRepository: chatRepo),
            createChatSessionUseCase: CreateChatSessionUseCase(chatRepository: chatRepo),
            saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase(chatRepository: chatRepo),
            sendChatMessageUseCase: SendChatMessageUseCase(
                chatRepository: chatRepo,
                contextBuilder: contextBuilder,
                llmGateway: llmGateway
            ),
            listChatSessionsUseCase: ListChatSessionsUseCase(chatRepository: chatRepo),
            switchChatSessionUseCase: SwitchChatSessionUseCase(chatRepository: chatRepo),
            loadModelProfilesUseCase: LoadModelProfilesUseCase(
                repository: profileRepo,
                keychainService: keychain
            ),
            resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase(projectRepository: projectRepo),
            translateSelectionUseCase: TranslateSelectionUseCase(translationProvider: StubTranslationProvider()),
            translatePaperFullTextUseCase: translateFullText,
            loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase(
                repository: settingsRepo,
                keychainService: keychain
            ),
            warmPaperTextIndexUseCase: warmPaper,
            warmProjectTextIndexesUseCase: warmProject,
            listPaperNotesUseCase: ListPaperNotesUseCase(paperNoteRepository: noteRepo),
            createPaperNoteUseCase: CreatePaperNoteUseCase(
                paperNoteRepository: noteRepo,
                paperNoteStorage: noteStorage,
                paperRepository: paperRepo
            ),
            updatePaperNoteUseCase: UpdatePaperNoteUseCase(
                paperNoteRepository: noteRepo,
                paperNoteStorage: noteStorage
            ),
            deletePaperNoteUseCase: DeletePaperNoteUseCase(
                paperNoteRepository: noteRepo,
                paperNoteStorage: noteStorage
            ),
            loadPaperNoteContentUseCase: LoadPaperNoteContentUseCase(
                paperNoteRepository: noteRepo,
                paperNoteStorage: noteStorage
            ),
            generatePaperNoteWithSkillUseCase: GeneratePaperNoteWithSkillUseCase(
                paperRepository: paperRepo,
                paperNoteRepository: noteRepo,
                paperNoteStorage: noteStorage,
                skillRepository: skillRepo,
                contextBuilder: contextBuilder,
                llmGateway: llmGateway
            ),
            listSkillsUseCase: ListSkillsUseCase(repository: skillRepo),
            fullTextTranslationCompletionDisplayNanoseconds: completionDisplayNanoseconds
        )

        return Fixture(
            baseURL: baseURL,
            paperID: paperID,
            translationEngine: translationEngine,
            viewModel: viewModel
        )
    }
}

private final class StubKeychainService: KeychainService, @unchecked Sendable {
    func saveSecret(_ secret: String, service: String, account: String) throws {}
    func readSecret(service: String, account: String) throws -> String? { nil }
    func deleteSecret(service: String, account: String) throws {}
}

private struct StubContextBuilder: ContextBuilder {
    func buildContext(request: ContextBuildRequest) async throws -> LLMContext {
        LLMContext(messages: [], contextRefs: [])
    }
}

private struct StubLLMGateway: LLMGateway {
    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        LLMResponse(content: "")
    }

    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }
}

private struct StubTranslationProvider: TranslationProvider {
    func translate(request: TranslationRequest) async throws -> TranslationResult {
        TranslationResult(
            sourceText: request.text,
            sourceLanguage: "en",
            targetLanguage: request.targetLanguage,
            translatedText: "翻译结果"
        )
    }
}

private struct StubLayoutExtractionService: PDFLayoutExtractionService {
    func extractPageLayouts(from url: URL) async throws -> [PDFTranslationPageLayout] {
        [
            PDFTranslationPageLayout(
                pageIndex: 0,
                mediaBox: CGRect(x: 0, y: 0, width: 612, height: 792),
                blocks: [
                    PDFTranslationBlock(
                        id: "b1",
                        pageIndex: 0,
                        bounds: CGRect(x: 72, y: 700, width: 400, height: 20),
                        sourceText: "Hello",
                        fontSize: 12,
                        alignment: .left
                    )
                ]
            )
        ]
    }
}

private final class StubFullTextTranslationEngine: DocumentTranslationEngine, @unchecked Sendable {
    var shouldFail = false

    func translate(texts: [String], targetLanguage: String) async throws -> [String?] {
        if shouldFail {
            throw NSError(domain: "ReaderFullTextTranslationStateTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "Simulated translation error"])
        }
        return texts.map { "[\(targetLanguage)] \($0)" }
    }
}

private struct StubTranslatedPDFComposer: TranslatedPDFComposer {
    func compose(sourceURL: URL, pages: [PDFTranslationPageLayout]) async throws -> URL {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("stub-translated-\(UUID().uuidString).pdf")
        try Data("%PDF-1.7\n".utf8).write(to: outputURL)
        return outputURL
    }

    func removeComposedDocument(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
#endif
