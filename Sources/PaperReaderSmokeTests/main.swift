//
//  main.swift
//  PaperReaderSmokeTests
//
//  作用：作为系统的冒烟测试（Smoke Tests），覆盖主题外观、文件存储、论文导入、项目管理、对话历史、文本索引、翻译和本地模型配置。
//  运行：通过在终端执行 `swift run PaperReaderSmokeTests` 来运行。
//  输入：独立的临时 SQLite 数据库和 mock/stub 文件存储。
//  输出：运行成功打印 "PaperReader smoke tests passed."；运行失败抛出 Assertion 异常。
//  注意事项：由于有些方法依赖外部服务（如 PDF 转换），本测试使用 Stub 来模拟网络与部分底层行为，保证在无外网环境下稳定通过。
//            第一个用例会调用 AppContainer.makeLive()，因此需要写入 Application Support；在受限沙箱中运行会报 SQLite disk I/O error。
//

import AppKit
import CryptoKit
import Foundation
import CoreGraphics
import CoreText
import PDFKit
import PaperReaderCore
import SwiftUI
import WebKit

@main
struct PaperReaderSmokeTests {
    static func main() async throws {
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "highlight" {
            try await testHighlightRectSanitizationAndToggleRemoval()
            print("PaperReader highlight smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "dark-pdf" {
            try testDarkPDFColorMappingResourcesAndContrastContract()
            print("PaperReader dark-pdf smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "model_config" {
            try await testModelConfigMultiModelChatPreferencesAndThinkingEffort()
            print("PaperReader model_config smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "reader-appearance" {
            try await testReaderAppearancePresetsAndDynamicColorMapper()
            print("PaperReader reader-appearance smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "local-secrets" {
            try testLocalFileKeychainServicePersistenceAndPermissions()
            print("PaperReader local-secrets smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "fulltext-completion" {
            try await testReaderFullTextTranslationCompletionAutoDismiss()
            print("PaperReader fulltext-completion smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "translation-fixes" {
            try await testTranslationLayoutAndAuditFixes()
            print("PaperReader translation-fixes smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "app-update" {
            try await testAppUpdateFeedVersionComparisonAssetSelectionAndViewModel()
            print("PaperReader app-update smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "immersive-menu" {
            try testReaderImmersiveContextMenu()
            print("PaperReader immersive-menu smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "project-fixes" {
            try await testProjectBugFixesAndLifecycleRegressions()
            print("PaperReader project-fixes smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "engine-autoinstall" {
            try await testUVBootstrapAndEngineAutoInstallManager()
            print("PaperReader engine-autoinstall smoke test passed.")
            return
        }
        try await testAppContainerDefaultsToLocalOpenSourceRuntime()
        try testMonochromeThemeTokens()
        try testAppAppearanceModePersistence()
        try testPaperScrollThumbGeometry()
        try testReaderImmersiveModePolicyAndMenuGating()
        try testReaderImmersiveContextMenu()
        try testImmersivePDFScrollbarGeometryAndDirectionalActivation()
        try testFileStorage()
        try await testImportPaperPersistsPaperAndAttachment()
        try await testRenamePaperUpdatesItemTitle()
        try await testPDFMetadataExtractionInfersTitleFromFirstPage()
        try await testPDFMetadataExtractionPrefersLargestFontBlock()
        try await testPaperRecognitionFromXMPAndBrowser()
        try await testScholarlyTitleSearchRejectsUnrelatedResults()
        try await testSupplementaryAttachmentsStayOutOfPaperZone()
        try await testChatRepositoryPersistsSessionAndMessages()
        try await testChatHistoryFollowsPaperAcrossFolderMoveAndDelete()
        try await testChatMemorySummarizesSessionAndProject()
        try await testCreateChatSessionUseCaseCreatesFreshSession()
        try await testLLMToolLoopExecutesBeforeFinalAssistant()
        try testContextComposerRecordsBudgetTrace()
        try testSecurityHardeningSmoke()
        try await testChatRepositoryLatestSessionTieBreaker()
        try await testProjectUseCasesReferenceExistingPaper()
        try await testProjectNoteAndDeleteProject()
        try await testPaperTextIndexRetrievesCachedChunks()
        try await testContextEvaluationGoldenQuestionSmoke()
        try await testHybridRetrievalEmbeddingFallbackAndNeighborExpansion()
        try await testAnthropicLLMProviderParsesResponse()
        try await testDefaultLLMGatewayRoutesMiMoThroughLocalConfiguration()
        try await testLLMTranslationProviderParsesStructuredJSON()
        try await testModelProfileTranslationProviderUsesLocalModelConfiguration()
        try await testGoogleTranslationProviderNormalizesReturnedLineBreaks()
        try await testMicrosoftTranslationProviderSessionChunkingAndRetry()
        try await testMicrosoftTranslationProviderLiveIfEnabled()
        try await testTranslationSettingsAndProviderRouting()
        try await testLocalSkillsAndSettingsViewModel()
        try await testFolderDragAndDropMoveAndRemove()
        try await testPDFFullTextTranslationPipeline()
        try await testImportTranslationLLMConfigFromModelProfile()
        try await testPDFTranslationEngineProtocol()
        try await testPDFTranslationEngineEndToEnd()
        try await testSSEByteStreamPreservesEmptyLinesForGeminiAndOpenAICompatible()
        try await testDefaultLLMToolExecutorPreservesToolCallIDForGenericMCP()
        try await testTranslatePaperFullTextUsesSettingsTargetLanguageAndRejectsUnsupportedProviders()
        try await testGooglePerBlockTranslationPropagatesCancellation()
        try testBrowserConnectorHTTPRequestRejectsNegativeAndOverflowContentLength()
        try testPDFMetadataBaselineFragmentMergeSortsByMinX()
        try testNoteImageDataURIEncoderProducesValidDataURI()
        try await testWave1SchemaKeylessLocalAndSessionManagement()
        try await testWave3DeduplicationCitationsSearchAndExport()
        try await testWave4AnnotationsContextAndReferencePreview()
        try await testHighlightRectSanitizationAndToggleRemoval()
        try await testWave5MultimodalEmbeddingRRFAndStreamingSkillNote()
        try await testWave6ProjectChatTranslationMCPAndConnector()
        try await testFullAuditBugFixRegressions()
        try await testModelSettingsModalAndDirectDeletion()
        try await testSelectionCommitGateDefersTranslationUntilPointerRelease()
        try await testPaper2AgentPrefixLayoutAndScholarlyTitlePreservation()
        try await testFolderImportSingleFileDeduplicationAndHierarchyVisibility()
        try testDarkPDFColorMappingResourcesAndContrastContract()
        try await testReaderAppearancePresetsAndDynamicColorMapper()
        try await testModelConfigMultiModelChatPreferencesAndThinkingEffort()
        try testLocalFileKeychainServicePersistenceAndPermissions()
        try await testReaderFullTextTranslationCompletionAutoDismiss()
        try await testTranslationLayoutAndAuditFixes()
        try await testAppUpdateFeedVersionComparisonAssetSelectionAndViewModel()
        try testAppBrandIconResourceLoading()
        try await testProjectBugFixesAndLifecycleRegressions()
        try await testUVBootstrapAndEngineAutoInstallManager()
        print("PaperReader smoke tests passed.")
    }

    @MainActor
    private static func testAppContainerDefaultsToLocalOpenSourceRuntime() async throws {
        let container = try AppContainer.makeLive()
        let runtime = container.runtimeConfiguration

        try expect(runtime.mode == .localOpenSource, "AppContainer should default to local open-source runtime")
        try expect(runtime.modelProfiles == .localSQLite, "Model profiles should load from local SQLite")
        try expect(runtime.llmGateway == .localDirectProvider, "Chat should call locally configured providers directly")
        try expect(runtime.llmTranslation == .localDirectProvider, "LLM translation should use local API configuration")
        try expect(runtime.textEmbedding == .localHashing, "RAG embedding should have a local default")
        try expect(runtime.skillCatalog == .localOnly, "Skill catalog should be local-only by default")
    }

    private static func testMonochromeThemeTokens() throws {
        let light = ThemeTokens.forColorScheme(.light)
        let dark = ThemeTokens.forColorScheme(.dark)

        try expect(light.backgroundPrimary == .white, "Light canvas should be white")
        try expect(dark.backgroundPrimary == Color(red: 0.067, green: 0.067, blue: 0.075), "Dark canvas should be charcoal")
        try expect(light.textPrimary == dark.backgroundPrimary, "Light text color should match the dark canvas")
        try expect(dark.textPrimary == light.backgroundSecondary, "Dark text color should match the light secondary canvas")
        try expect(light.accent == Color(red: 0.078, green: 0.078, blue: 0.086), "Light accent should be near-black")
        try expect(light.accentForeground == .white, "Light accent should use white foreground")
        try expect(dark.accent == Color(red: 0.980, green: 0.980, blue: 0.980), "Dark accent should be near-white")
        try expect(dark.accentForeground == Color(red: 0.059, green: 0.059, blue: 0.067), "Dark accent should use near-black foreground")
        try expect(light.accentSoft == Color(red: 0.851, green: 0.859, blue: 0.878), "Light soft accent should be opaque silver-gray")
        try expect(dark.accentSoft == Color(red: 0.278, green: 0.278, blue: 0.302), "Dark soft accent should be opaque charcoal")
    }

    @MainActor
    private static func testAppAppearanceModePersistence() throws {
        let suiteName = "PaperReaderAppearanceSmoke-\(UUID().uuidString)"
        let defaults = try expectUnwrapped(UserDefaults(suiteName: suiteName), "Should create isolated appearance defaults")
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let key = "PaperReader.appearanceMode"
        let manager = ThemeManager(userDefaults: defaults)

        try expect(manager.appearanceMode == .system, "Appearance should follow the system by default")
        try expect(manager.preferredColorScheme == nil, "System appearance should have no color scheme override")

        for mode in [AppAppearanceMode.light, .dark, .system] {
            manager.appearanceMode = mode
            try expect(defaults.string(forKey: key) == mode.rawValue, "Appearance should persist \(mode.rawValue)")
            try expect(manager.preferredColorScheme == mode.colorScheme, "Setting the mode should update the preferred scheme")
            let reloaded = ThemeManager(userDefaults: defaults)
            try expect(reloaded.appearanceMode == mode, "A new manager should restore \(mode.rawValue)")
            try expect(reloaded.preferredColorScheme == mode.colorScheme, "Restored mode should set the preferred scheme")
        }

        let explicit = ThemeManager(preferredColorScheme: .light, userDefaults: defaults)
        try expect(explicit.appearanceMode == .light, "An explicit scheme should override the saved mode")
        explicit.preferredColorScheme = .dark
        try expect(explicit.appearanceMode == .dark, "Writing the preferred scheme directly should update the mode")
        try expect(defaults.string(forKey: key) == "dark", "Writing the preferred scheme directly should persist the mode")

        defaults.set("unknown", forKey: key)
        try expect(ThemeManager(userDefaults: defaults).appearanceMode == .system, "An unrecognized value should follow the system")
    }

    private static func testFileStorage() throws {
        let baseURL = temporaryDirectory()
        let sourceURL = baseURL.appendingPathComponent("source.pdf")
        try Data("pdf-data".utf8).write(to: sourceURL)

        let service = LocalFileStorageService(baseURL: baseURL)
        let stored = try service.importAttachment(
            sourceURL: sourceURL,
            paperID: "paper-1",
            attachmentID: "attachment-1",
            role: .paper
        )

        try expect(!stored.relativePath.hasPrefix("/"), "relative path should not be absolute")
        try expect(stored.relativePath == "Library/papers/paper-1/paper/attachment-1_source.pdf", "unexpected stored path")
        try expect(stored.fileSize == 8, "unexpected file size")

        let resolvedURL = try service.resolve(relativePath: stored.relativePath)
        try expect(FileManager.default.fileExists(atPath: resolvedURL.path), "stored file missing")

        try service.delete(relativePath: stored.relativePath)
        try expect(!FileManager.default.fileExists(atPath: resolvedURL.path), "stored file should be deleted")
    }

    private static func testImportPaperPersistsPaperAndAttachment() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let useCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )

        let sourceURL = baseURL.appendingPathComponent("Interesting Paper.pdf")
        try Data("pdf".utf8).write(to: sourceURL)

        let paper = try await useCase.execute(sourceURL: sourceURL)
        let papers = try await paperRepository.list()
        let attachments = try await attachmentRepository.attachments(for: paper.id)

        try expect(papers.count == 1, "expected one paper")
        try expect(papers.first?.title == "Interesting Paper", "paper title should be file stem")
        try expect(attachments.count == 1, "expected one attachment")
        try expect(attachments.first?.paperID == paper.id, "attachment should point at paper")
        try expect(attachments.first?.role == .paper, "imported PDF should be in paper zone")
        try expect(attachments.first?.relativePath.contains("/paper/") == true, "paper file should use paper zone path")
        try expect(!(attachments.first?.relativePath.hasPrefix("/") ?? true), "attachment path should be relative")
        let attachmentURL = try storage.resolve(relativePath: attachments[0].relativePath)
        try expect(FileManager.default.fileExists(atPath: attachmentURL.path), "attachment file missing")
    }

    private static func testRenamePaperUpdatesItemTitle() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "paper-rename-smoke",
            title: "Original Smoke Title",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepository.insert(paper)

        let renamed = try await RenamePaperUseCase(paperRepository: paperRepository).execute(
            paperID: paper.id,
            newTitle: "  Renamed Smoke Title  "
        )
        let stored = try await paperRepository.find(id: paper.id)

        try expect(renamed.title == "Renamed Smoke Title", "rename use case should trim and return the new title")
        try expect(stored?.title == "Renamed Smoke Title", "renamed paper title should persist")

        do {
            _ = try await RenamePaperUseCase(paperRepository: paperRepository).execute(
                paperID: paper.id,
                newTitle: "   "
            )
            throw SmokeTestFailure("blank item title should be rejected")
        } catch AppError.validation(let message) {
            try expect(message == "条目名不能为空。", "blank item title should show validation error")
        }
    }

    private static func testPDFMetadataExtractionInfersTitleFromFirstPage() async throws {
        let baseURL = temporaryDirectory()
        let pdfURL = baseURL.appendingPathComponent("noisy-metadata.pdf")
        try writeTextPDF(
            to: pdfURL,
            lines: [
                "arXiv:2401.01234v2 [cs.CL] 12 Jan 2024",
                "Published as a conference paper at ICLR 2026",
                "Learning to Read Papers",
                "with Local Agents",
                "Alice Wang, Bob Li",
                "University of Example",
                "Abstract",
                "We study local paper reading workflows."
            ],
            metadataTitle: "Microsoft Word - draft.docx"
        )

        let metadata = try await PDFKitPaperMetadataExtractionService().metadata(from: pdfURL)

        try expect(metadata.title == "Learning to Read Papers with Local Agents", "metadata extraction should infer first-page title when PDF metadata is noisy")
        try? FileManager.default.removeItem(at: baseURL)
    }

    /// 版面信号优先：标题字号显著大于正文时，必须按字号选，而不是按文本长度选。
    private static func testPDFMetadataExtractionPrefersLargestFontBlock() async throws {
        let baseURL = temporaryDirectory()
        let pdfURL = baseURL.appendingPathComponent("font-sized-title.pdf")
        try writeTextPDF(
            to: pdfURL,
            lines: [
                "arXiv:2401.01234v2 [cs.CL] 12 Jan 2024",
                "Learning to Read Papers",
                "with Local Agents",
                "Alice Wang, Bob Li",
                "University of Example",
                "Abstract",
                "We study local paper reading workflows and show that a much longer abstract sentence always beats a short title when text length is used as the ranking signal."
            ],
            fontSizes: [20, 18, 18, 10, 10, 10, 10],
            metadataTitle: "Microsoft Word - draft.docx"
        )

        let metadata = try await PDFKitPaperMetadataExtractionService().metadata(from: pdfURL)

        try expect(
            metadata.title == "Learning to Read Papers with Local Agents",
            "layout extraction should pick the largest-font block and ignore the arXiv stamp"
        )
        try? FileManager.default.removeItem(at: baseURL)
    }

    private static func testSupplementaryAttachmentsStayOutOfPaperZone() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let importPaper = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let importSupplementary = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )

        let paperURL = baseURL.appendingPathComponent("Paper.pdf")
        let notesURL = baseURL.appendingPathComponent("notes.md")
        try Data("pdf".utf8).write(to: paperURL)
        try Data("notes".utf8).write(to: notesURL)

        let paper = try await importPaper.execute(sourceURL: paperURL)
        let supplementary = try await importSupplementary.execute(paperID: paper.id, sourceURL: notesURL)
        let paperAttachments = try await attachmentRepository.attachments(for: paper.id, role: .paper)
        let supplementaryAttachments = try await attachmentRepository.supplementaryAttachments(for: paper.id)
        let item = try await ListPaperItemsUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository
        ).execute().first

        try expect(paperAttachments.map(\.id) == [paper.mainAttachmentID ?? ""], "paper zone should contain only the imported article")
        try expect(supplementaryAttachments.map(\.id) == [supplementary.id], "supplementary file should stay in attachment zone")
        try expect(item?.paperAttachment?.id == paper.mainAttachmentID, "library item should expose paper zone file")
        try expect(item?.supplementaryAttachments.map(\.id) == [supplementary.id], "library item should expose supplementary files")
    }

    private static func testChatRepositoryPersistsSessionAndMessages() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let now = Date()
        try await paperRepository.insert(Paper(
            id: "paper-1",
            title: "Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        ))
        let session = ChatSession(id: "session-1", paperID: "paper-1", title: "Chat", createdAt: now, updatedAt: now)

        try await chatRepository.createSession(session)
        try await chatRepository.appendMessage(ChatMessage(
            id: "message-1",
            sessionID: session.id,
            role: .user,
            content: "Hello",
            contextRefs: [
                ContextReference(
                    paperID: "paper-1",
                    attachmentID: nil,
                    pageStart: 0,
                    pageEnd: 0,
                    quote: "Quoted text"
                )
            ],
            createdAt: now
        ))
        try await chatRepository.appendMessage(ChatMessage(
            id: "message-2",
            sessionID: session.id,
            role: .assistant,
            content: "World",
            tokenUsage: TokenUsage(inputTokens: 12, outputTokens: 4),
            contextTrace: ChatContextTrace(
                contextWindowTokens: 4_096,
                inputTokenBudget: 3_000,
                reservedResponseTokens: 512,
                totalInputTokens: 64,
                entries: [
                    ChatContextTraceEntry(
                        id: "source-1",
                        sourceType: .retrievedPaperChunk,
                        title: "来源 1",
                        paperID: "paper-1",
                        attachmentID: "attachment-1",
                        paperTitle: "Paper",
                        pageStart: 0,
                        pageEnd: 0,
                        score: 0.9,
                        decision: .included,
                        reason: "within budget",
                        originalTokens: 18,
                        usedTokens: 18
                    )
                ]
            ),
            createdAt: now.addingTimeInterval(1)
        ))

        let latest = try await chatRepository.latestSession(for: "paper-1")
        let messages = try await chatRepository.messages(for: session.id)

        try expect(latest?.id == session.id, "latest session should match")
        try expect(messages.map(\.content) == ["Hello", "World"], "messages should persist in order")
        try expect(messages.first?.contextRefs.first?.quote == "Quoted text", "context refs should persist")
        try expect(messages.last?.tokenUsage == TokenUsage(inputTokens: 12, outputTokens: 4), "token usage should persist")
        try expect(messages.last?.contextTrace?.citationEntries.first?.pageStart == 0, "context trace citations should persist")
    }

    private static func testChatHistoryFollowsPaperAcrossFolderMoveAndDelete() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let folderRepository = SQLiteFolderRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let now = Date()
        let paper = Paper(
            id: "paper-history-smoke",
            title: "History Smoke Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepository.insert(paper)
        let folderA = try await CreateFolderUseCase(folderRepository: folderRepository).execute(name: "Folder A", parentFolderID: nil)
        let folderB = try await CreateFolderUseCase(folderRepository: folderRepository).execute(name: "Folder B", parentFolderID: nil)
        let session = ChatSession(
            id: "session-history-smoke",
            paperID: paper.id,
            title: "History Chat",
            createdAt: now,
            updatedAt: now
        )
        try await chatRepository.createSession(session)
        try await chatRepository.appendMessage(ChatMessage(
            id: "message-history-smoke",
            sessionID: session.id,
            role: .assistant,
            content: "Stored answer",
            createdAt: now
        ))

        try await MovePaperToFolderUseCase(folderRepository: folderRepository).execute(paperID: paper.id, folderID: folderA.id)
        try await RemovePaperFromFolderUseCase(folderRepository: folderRepository).execute(paperID: paper.id, folderID: folderA.id)
        try await MovePaperToFolderUseCase(folderRepository: folderRepository).execute(paperID: paper.id, folderID: folderB.id)

        let sessionsAfterMove = try await ListChatSessionsUseCase(chatRepository: chatRepository).execute(
            paperID: paper.id,
            projectID: nil
        )
        let loadedChat = try await SwitchChatSessionUseCase(chatRepository: chatRepository).execute(sessionID: session.id)
        try expect(sessionsAfterMove.map(\.id) == [session.id], "chat history should stay bound to the paper after folder move")
        try expect(loadedChat.messages.map(\.content) == ["Stored answer"], "moved paper should still load its chat messages")

        try await DeletePaperUseCase(
            paperRepository: paperRepository,
            projectRepository: projectRepository,
            fileStorageService: storage
        ).execute(paperID: paper.id)

        let sessionsAfterDelete = try await chatRepository.listSessions(for: paper.id, projectID: nil)
        let messagesAfterDelete = try await chatRepository.messages(for: session.id)
        try expect(sessionsAfterDelete.isEmpty, "deleting paper should delete chat sessions")
        try expect(messagesAfterDelete.isEmpty, "deleting paper should delete chat messages")
        try? FileManager.default.removeItem(at: baseURL)
    }

    private static func testChatMemorySummarizesSessionAndProject() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let memoryRepository = SQLiteChatMemoryRepository(database: database)
        let now = Date()
        try await paperRepository.insert(Paper(
            id: "paper-memory",
            title: "Memory Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        ))
        try await projectRepository.insert(ResearchProject(
            id: "project-memory",
            name: "Memory Project",
            description: nil,
            mainPaperID: "paper-memory",
            createdAt: now,
            updatedAt: now
        ))
        let session = ChatSession(
            id: "session-memory",
            paperID: "paper-memory",
            projectID: "project-memory",
            title: "Memory Chat",
            createdAt: now,
            updatedAt: now
        )
        try await chatRepository.createSession(session)
        let messages = (0..<6).flatMap { turn in
            [
                ChatMessage(
                    id: "memory-user-\(turn)",
                    sessionID: session.id,
                    role: .user,
                    content: turn == 0 ? "Early task objective should survive compression." : "Follow-up \(turn)",
                    createdAt: now
                ),
                ChatMessage(
                    id: "memory-assistant-\(turn)",
                    sessionID: session.id,
                    role: .assistant,
                    content: "Answer \(turn)",
                    createdAt: now
                )
            ]
        }
        try await UpdateChatMemoryUseCase(
            memoryRepository: memoryRepository,
            minimumMessagesBeforeSummary: 4,
            recentRawMessagesToKeep: 2,
            summaryRefreshStride: 1
        ).execute(session: session, messages: messages)

        let sessionSummary = try await memoryRepository.sessionSummary(sessionID: session.id)
        let projectSummary = try await memoryRepository.projectSummary(projectID: "project-memory")
        try expect(sessionSummary?.summary.contains("Early task objective") == true, "session memory should keep early objective")
        try expect(projectSummary?.summary.contains("Early task objective") == true, "project memory should keep session objective")
        try expect(projectSummary?.sourceSessionIDs == [session.id], "project memory should track source session")
    }

    private static func testCreateChatSessionUseCaseCreatesFreshSession() async throws {
        let repository = SmokeChatRepository()
        let useCase = CreateChatSessionUseCase(chatRepository: repository)

        let loadedChat = try await useCase.execute(
            paperID: "paper-1",
            paperTitle: "Paper",
            projectID: "project-1",
            modelProfileID: "model-1",
            thinkingEnabled: true
        )

        try expect(repository.createdSessions.count == 1, "new chat use case should create one session")
        try expect(loadedChat.messages.isEmpty, "new chat should start with no messages")
        try expect(loadedChat.session.paperID == "paper-1", "new chat should keep paper id")
        try expect(loadedChat.session.projectID == "project-1", "new chat should keep project id")
        try expect(loadedChat.session.modelProfileID == "model-1", "new chat should keep selected model")
        try expect(loadedChat.session.thinkingEnabled, "new chat should keep thinking setting")
    }

    private static func testLLMToolLoopExecutesBeforeFinalAssistant() async throws {
        let now = Date()
        let session = ChatSession(
            id: "session-tool-loop",
            paperID: "paper-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "message-tool-loop-user",
            sessionID: session.id,
            role: .user,
            content: "Use tool context.",
            createdAt: now
        )
        let toolCall = LLMToolCall(id: "call-1", name: "smoke_tool", arguments: ["query": .string("paper")])
        let chatRepository = SmokeToolLoopChatRepository(session: session)
        let gateway = SmokeToolLoopGateway(responses: [
            LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [toolCall]),
            LLMResponse(content: "Final answer", finishReason: "stop")
        ])
        let toolExecutor = SmokeToolLoopExecutor()
        let useCase = SendChatMessageUseCase(
            chatRepository: chatRepository,
            contextBuilder: SmokeToolLoopContextBuilder(),
            llmGateway: gateway,
            toolExecutor: toolExecutor
        )

        let assistant = try await useCase.execute(
            session: session,
            currentMessages: [],
            userMessage: userMessage,
            currentPage: 1,
            projectID: nil
        )

        try expect(assistant.content == "Final answer", "tool loop should return final assistant content")
        try expect(toolExecutor.calls == [toolCall], "tool loop should execute returned tool call")
        try expect(gateway.requests.count == 2, "tool loop should call the gateway twice")
        try expect(gateway.requests[0].tools.map(\.name) == ["smoke_tool"], "default send should expose tool schemas")
        try expect(gateway.requests[1].context.messages.map(\.role) == [.user, .assistant, .tool], "second provider request should include assistant tool call and tool result")
        try expect(chatRepository.appendedMessages.map(\.role) == [.user, .assistant], "chat should persist user and final assistant only")
    }

    private static func testContextComposerRecordsBudgetTrace() throws {
        let composer = ContextComposer(minimumTruncatedTokens: 16)
        let budget = ContextBudget(
            contextWindowTokens: 768,
            reservedResponseTokens: 128,
            inputTokenBudget: 120,
            allocations: [
                .systemInstruction: 24,
                .currentSelection: 32,
                .retrievedPaperChunk: 32,
                .conversationHistory: 16
            ]
        )
        let userMessage = ChatMessage(
            id: "smoke-current-user",
            sessionID: "smoke-session",
            role: .user,
            content: "解释这段选区和相关来源。",
            createdAt: Date()
        )
        let composed = composer.compose(
            sources: [
                ContextSource(type: .systemInstruction, title: "规则", content: "请依据上下文回答。"),
                ContextSource(type: .currentSelection, title: "当前选区", content: "关键选区文本"),
                ContextSource(
                    type: .retrievedPaperChunk,
                    title: "来源 1",
                    content: Array(repeating: "retrieved evidence", count: 80).joined(separator: " "),
                    paperTitle: "Smoke Paper",
                    pageStart: 1,
                    pageEnd: 1,
                    score: 0.9
                )
            ],
            recentMessages: [],
            userMessage: userMessage,
            contextRefs: [],
            modelProfile: nil,
            budget: budget
        )

        try expect(composed.messages.first?.content.contains("[上下文组成]") == true, "context composition trace should be visible")
        try expect(composed.messages.last?.content.contains("关键选区文本") == true, "selection context should be anchored in current user message")
        try expect(composed.entries.contains { $0.sourceType == .currentSelection && $0.decision == .included }, "selection should fit budget")
        try expect(composed.entries.contains { $0.sourceType == .retrievedPaperChunk && $0.decision == .truncated }, "large retrieved chunk should be truncated")
    }

    private static func testSecurityHardeningSmoke() throws {
        let unknownProviderData = Data("\"unexpected-provider\"".utf8)
        do {
            _ = try JSONDecoder().decode(LLMProviderKind.self, from: unknownProviderData)
            throw SmokeTestFailure("unknown provider kind should be rejected")
        } catch is DecodingError {
            // expected
        }

        let disabledMCP = MCPServer(
            id: "mcp-disabled",
            name: "Disabled",
            transportType: .stdio,
            command: "npx",
            arguments: "-y @modelcontextprotocol/server-memory",
            isEnabled: false,
            createdAt: Date(),
            updatedAt: Date()
        )
        try MCPServerSecurityPolicy.validateForSave(disabledMCP)

        let visionMCPMissingTool = MCPServer(
            id: "mcp-vision-missing-tool",
            name: "Vision Missing Tool",
            transportType: .stdio,
            capability: .vision,
            command: "npx",
            arguments: "-y vision-mcp",
            preferredToolName: nil,
            isEnabled: false,
            createdAt: Date(),
            updatedAt: Date()
        )
        do {
            try MCPServerSecurityPolicy.validateForSave(visionMCPMissingTool)
            throw SmokeTestFailure("vision MCP without preferred tool should be rejected")
        } catch let error as AppError {
            try expect(error.localizedDescription.contains("视觉 MCP") || error.localizedDescription.contains("工具名"), "unexpected vision MCP tool validation error")
        }

        let visionMCP = MCPServer(
            id: "mcp-vision",
            name: "Vision",
            transportType: .stdio,
            capability: .vision,
            command: "npx",
            arguments: "-y vision-mcp",
            preferredToolName: "analyze_image",
            environmentSecretRefs: ["VISION_API_KEY": "mcp.mcp-vision.env.VISION_API_KEY"],
            isEnabled: true,
            createdAt: Date(),
            updatedAt: Date()
        )
        try MCPServerSecurityPolicy.validateForEnable(visionMCP)
        let launch = try MCPServerSecurityPolicy.launchConfiguration(for: visionMCP, environment: ["VISION_API_KEY": "secret"])
        try expect(launch.environment["VISION_API_KEY"] == "secret", "vision MCP environment secret should be merged into launch environment")

        let dangerousMCP = MCPServer(
            id: "mcp-dangerous",
            name: "Dangerous",
            transportType: .stdio,
            command: "/bin/bash",
            arguments: "-lc echo unsafe",
            isEnabled: true,
            createdAt: Date(),
            updatedAt: Date()
        )
        do {
            try MCPServerSecurityPolicy.validateForSave(dangerousMCP)
            throw SmokeTestFailure("dangerous MCP command should be rejected")
        } catch let error as AppError {
            try expect(error.localizedDescription.contains("允许列表") || error.localizedDescription.contains("不安全"), "unexpected MCP rejection error")
        }

        let cjkTokens = ContextBudget.estimatedTokens(for: "第四章")
        try expect(cjkTokens >= 3, "CJK token estimate should be conservative")
        let truncated = ContextBudget.truncatedText(
            "第四章讲上下文构建评测体系",
            tokenLimit: 4,
            suffix: "\n...[截断]"
        )
        try expect(truncated.contains("截断"), "CJK truncation should add suffix")
    }

    private static func testChatRepositoryLatestSessionTieBreaker() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let now = Date()
        try await paperRepository.insert(Paper(
            id: "paper-1",
            title: "Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        ))

        try await chatRepository.createSession(ChatSession(
            id: "session-1",
            paperID: "paper-1",
            title: "First",
            createdAt: now,
            updatedAt: now
        ))
        try await chatRepository.createSession(ChatSession(
            id: "session-2",
            paperID: "paper-1",
            title: "Second",
            createdAt: now,
            updatedAt: now
        ))

        let latest = try await chatRepository.latestSession(for: "paper-1")
        try expect(latest?.id == "session-2", "latest chat should use insertion tie-breaker")
    }

    private static func testProjectUseCasesReferenceExistingPaper() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let importUseCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let createProject = CreateProjectUseCase(projectRepository: projectRepository)
        let addPaper = AddPapersToProjectUseCase(projectRepository: projectRepository)
        let setMain = SetProjectMainPaperUseCase(projectRepository: projectRepository)
        let reorder = ReorderProjectPapersUseCase(projectRepository: projectRepository)

        let sourceURL = baseURL.appendingPathComponent("Project Paper.pdf")
        try Data("pdf".utf8).write(to: sourceURL)
        let paper = try await importUseCase.execute(sourceURL: sourceURL)
        let importedAttachments = try await attachmentRepository.attachments(for: paper.id)
        let attachment = importedAttachments[0]
        let project = try await createProject.execute(name: "Project", description: nil, mainPaperID: paper.id)

        try await addPaper.execute(projectID: project.id, paperIDs: [paper.id])
        try await setMain.execute(projectID: project.id, paperID: paper.id)
        try await reorder.execute(projectID: project.id, orderedPaperIDs: [paper.id])

        let updatedProject = try await projectRepository.find(id: project.id)
        let projectPapers = try await projectRepository.papers(projectID: project.id)
        let attachments = try await attachmentRepository.attachments(for: paper.id)
        let refs = try await projectRepository.paperRefs(projectID: project.id)

        try expect(updatedProject?.mainPaperID == paper.id, "main paper should be set")
        try expect(projectPapers.map(\.id) == [paper.id], "project should reference existing paper")
        try expect(refs.map(\.role) == [.main], "project should have one main paper ref")
        try expect(attachments.map(\.relativePath) == [attachment.relativePath], "project should not copy attachments")
        let unsavedNote = try await projectNoteRepository.find(projectID: project.id)
        try expect(unsavedNote == nil, "project note should not exist until saved")
        try expect(!noteStorage.defaultRelativePath(projectID: project.id).hasPrefix("/"), "project note path should be relative")
    }

    private static func testProjectNoteAndDeleteProject() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let importUseCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )

        let sourceURL = baseURL.appendingPathComponent("Delete Project Paper.pdf")
        try Data("pdf".utf8).write(to: sourceURL)
        let paper = try await importUseCase.execute(sourceURL: sourceURL)
        let attachments = try await attachmentRepository.attachments(for: paper.id)
        let attachment = attachments[0]

        let project = try await CreateProjectUseCase(projectRepository: projectRepository).execute(name: "Notes", description: "Context notes", mainPaperID: paper.id)
        try await AddPaperToProjectUseCase(projectRepository: projectRepository).execute(projectID: project.id, paperID: paper.id)

        let note = try await SaveProjectNoteUseCase(
            projectRepository: projectRepository,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        ).execute(projectID: project.id, content: "# Notes")
        let loaded = try await LoadProjectNoteUseCase(
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        ).execute(projectID: project.id)
        let noteURL = baseURL.appendingPathComponent(note.relativePath, isDirectory: false)
        let attachmentURL = try storage.resolve(relativePath: attachment.relativePath)

        try expect(loaded.content == "# Notes", "project note content should round-trip")
        try expect(FileManager.default.fileExists(atPath: noteURL.path), "project note file should exist")

        try await DeleteProjectUseCase(
            projectRepository: projectRepository,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        ).execute(projectID: project.id)

        let deletedProject = try await projectRepository.find(id: project.id)
        try expect(deletedProject == nil, "project should be deleted")
        try expect(FileManager.default.fileExists(atPath: attachmentURL.path), "deleting project should not delete paper PDF")
        try expect(!FileManager.default.fileExists(atPath: noteURL.path), "deleting project should delete project note file")
    }

    private static func testPaperTextIndexRetrievesCachedChunks() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "paper-index-smoke",
            title: "Indexed Smoke Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "attachment-index-smoke",
            createdAt: now,
            updatedAt: now
        )
        let attachment = Attachment(
            id: "attachment-index-smoke",
            paperID: paper.id,
            fileName: "indexed.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-index-smoke/paper/indexed.pdf",
            fileSize: 42,
            checksum: nil,
            createdAt: now
        )
        let noteAttachment = Attachment(
            id: "attachment-notes-smoke",
            paperID: paper.id,
            fileName: "notes.md",
            fileType: .other,
            role: .supplementary,
            relativePath: "Library/papers/paper-index-smoke/attachments/notes.md",
            fileSize: 24,
            checksum: nil,
            createdAt: now.addingTimeInterval(1)
        )
        try await paperRepository.insert(paper)
        try await attachmentRepository.insert(attachment)
        try await attachmentRepository.insert(noteAttachment)
        for source in [attachment, noteAttachment] {
            let fileURL = try storage.resolve(relativePath: source.relativePath)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("stored \(source.id)".utf8).write(to: fileURL)
        }
        try await projectRepository.insert(ResearchProject(
            id: "project-index-smoke",
            name: "Smoke Index Project",
            description: nil,
            mainPaperID: paper.id,
            createdAt: now,
            updatedAt: now
        ))
        try await projectRepository.addPaper(projectID: "project-index-smoke", paperID: paper.id, role: .main, orderIndex: 0)

        let textExtraction = SmokePDFTextExtractionService(text: "unused full document text")
        let pageTextExtraction = SmokePDFPageTextExtractionService(pages: [
            PaperTextPage(pageIndex: 0, text: "Chapter four covers project-level retrieval and cached context.")
        ])
        let sourceTextExtraction = SmokeTextExtractionService(pagesByAttachmentID: [
            attachment.id: [PaperTextPage(pageIndex: 0, text: "Chapter four covers project-level retrieval and cached context.")],
            noteAttachment.id: [PaperTextPage(pageIndex: 0, text: "Markdown smoke note covers attachment source retrieval.")]
        ])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            pageTextExtractionService: pageTextExtraction,
            sourceTextExtractionService: sourceTextExtraction,
            indexRepository: indexRepository
        )
        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensure
        )
        _ = try await ensure.executeAllIndexableAttachments(paper: paper)
        let results = try await retrieve.execute(paperIDs: [paper.id], query: "chapter four project-level retrieval", limit: 2)
        let noteResults = try await retrieve.execute(paperIDs: [paper.id], query: "markdown smoke note", limit: 1)
        let fallbackResults = try await retrieve.execute(paperIDs: [paper.id], query: "unmatched source phrase", limit: 1)
        let statuses = try await ListProjectSourceIndexStatusUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            indexRepository: indexRepository,
            pageTextExtractionService: pageTextExtraction,
            sourceTextExtractionService: sourceTextExtraction
        ).execute(projectID: "project-index-smoke")

        let targetResult = results.first { $0.chunk.text.contains("project-level retrieval") }
        try expect(targetResult != nil, "retrieved chunks should contain indexed source text")
        try expect(targetResult?.paper.id == paper.id, "retrieved chunk should keep paper id")
        try expect(targetResult?.chunk.pageStart == 0, "retrieved chunk should keep page start")
        try expect(targetResult?.chunk.pageEnd == 0, "retrieved chunk should keep page end")
        try expect(targetResult?.chunk.tokenEstimate ?? 0 > 0, "retrieved chunk should keep token estimate")
        try expect(noteResults.first?.sourceKind == .markdown, "retrieved note chunk should expose markdown source kind")
        try expect(noteResults.first?.sourceFileName == "notes.md", "retrieved note chunk should keep source file name")
        try expect(fallbackResults.first?.chunk.chunkIndex == 0, "paper text search should fall back to the leading chunk when no term matches")
        try expect(statuses.map(\.sourceKind) == [.paperPDF, .markdown], "project source status should include paper and markdown sources")
        try expect(statuses.allSatisfy { $0.state == .ready }, "project source status should report ready indexed sources")
        try expect(statuses.allSatisfy { $0.chunkCount == 1 }, "project source status should keep indexed chunk counts")
        let ftsRows = try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'paper_text_chunks_fts';")
        if !ftsRows.isEmpty {
            let matchedRows = try database.query("SELECT rowid FROM paper_text_chunks_fts WHERE paper_text_chunks_fts MATCH 'project*';")
            try expect(!matchedRows.isEmpty, "paper text FTS index should contain inserted chunks")
        }
    }

    private static func testContextEvaluationGoldenQuestionSmoke() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let paper = Paper(
            id: "paper-context-eval-smoke",
            title: "Context Evaluation Smoke Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: "A deterministic paper for context evaluation.",
            tags: [],
            mainAttachmentID: "attachment-context-eval-smoke",
            createdAt: now,
            updatedAt: now
        )
        let attachment = Attachment(
            id: "attachment-context-eval-smoke",
            paperID: paper.id,
            fileName: "context-eval.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-context-eval-smoke/paper/context-eval.pdf",
            fileSize: 24,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(paper)
        try await attachmentRepository.insert(attachment)
        let fileURL = try storage.resolve(relativePath: attachment.relativePath)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("context evaluation smoke".utf8).write(to: fileURL)
        try await projectRepository.insert(ResearchProject(
            id: "project-context-eval-smoke",
            name: "Context Evaluation Smoke",
            description: "Smoke project for golden questions.",
            mainPaperID: paper.id,
            createdAt: now,
            updatedAt: now
        ))
        try await projectRepository.addPaper(projectID: "project-context-eval-smoke", paperID: paper.id, role: .main, orderIndex: 0)

        let textExtraction = SmokePDFTextExtractionService(text: "当前页附近：第四章固定回归。")
        let sourceTextExtraction = SmokeTextExtractionService(pagesByAttachmentID: [
            attachment.id: [
                PaperTextPage(pageIndex: 0, text: Array(repeating: "第一章介绍背景和无关设置", count: 12).joined(separator: "。")),
                PaperTextPage(pageIndex: 3, text: "第四章讲上下文构建评测体系，包含 golden questions、检索命中率和 prompt snapshot。")
            ]
        ])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            sourceTextExtractionService: sourceTextExtraction,
            indexRepository: indexRepository,
            chunker: PaperTextChunker(maxCharacters: 200, overlapCharacters: 0)
        )
        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensure
        )
        _ = try await ensure.executeAllIndexableAttachments(paper: paper)

        let goldenHits = try await retrieve.execute(paperIDs: [paper.id], query: "第四章讲了什么？", limit: 2)
        try expect(goldenHits.first?.chunk.pageStart == 3, "golden question should hit chapter-four page")
        try expect(goldenHits.first?.chunk.text.contains("上下文构建评测体系") == true, "golden question should retrieve expected evidence")

        let projectContext = BuildProjectContextUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        )
        let builder = DefaultContextBuilder(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            buildProjectContextUseCase: projectContext,
            retrievePaperTextChunksUseCase: retrieve
        )
        let session = ChatSession(
            id: "session-context-eval-smoke",
            paperID: paper.id,
            projectID: "project-context-eval-smoke",
            title: "Context Evaluation",
            createdAt: now,
            updatedAt: now
        )
        let profile = ModelProfile(
            id: "model-context-eval-smoke",
            displayName: "Context Eval Smoke Model",
            providerKind: .openAI,
            baseURL: nil,
            modelName: "gpt-smoke",
            apiKeyRef: nil,
            temperature: nil,
            maxTokens: 512,
            contextWindowTokens: 4_096,
            isDefault: true,
            createdAt: now,
            updatedAt: now
        )
        let context = try await builder.buildContext(request: ContextBuildRequest(
            session: session,
            userMessage: ChatMessage(id: "message-context-eval-smoke", sessionID: session.id, role: .user, content: "第四章讲了什么？", createdAt: now),
            recentMessages: [],
            contextRefs: [],
            currentPage: 3,
            projectID: "project-context-eval-smoke",
            modelProfile: profile,
            automaticContextEnabled: true
        ))
        let systemPrompt = context.messages.first?.content ?? ""
        let composition = try expectUnwrapped(context.composition, "context builder should include composition trace")
        let inputCeiling = composition.budget.contextWindowTokens - composition.budget.reservedResponseTokens

        try expect(composition.totalInputTokens <= inputCeiling, "context evaluation should stay within input budget")
        try expect(systemPrompt.contains("第四章讲上下文构建评测体系"), "prompt snapshot should contain chapter-four evidence")
        try expect(promptHeadingSnapshot(from: systemPrompt).contains("[上下文组成]"), "prompt snapshot should expose composition heading")
        try expect(composition.entries.contains {
            $0.sourceType == .retrievedPaperChunk && $0.pageStart == 3 && $0.decision == .included
        }, "composition trace should include the expected retrieved source")
    }

    private static func testHybridRetrievalEmbeddingFallbackAndNeighborExpansion() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let paper = Paper(
            id: "paper-hybrid-smoke",
            title: "Hybrid Smoke Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "attachment-hybrid-smoke",
            createdAt: now,
            updatedAt: now
        )
        let attachment = Attachment(
            id: "attachment-hybrid-smoke",
            paperID: paper.id,
            fileName: "hybrid-smoke.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-hybrid-smoke/paper/hybrid-smoke.pdf",
            fileSize: 24,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(paper)
        try await attachmentRepository.insert(attachment)
        let fileURL = try storage.resolve(relativePath: attachment.relativePath)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("hybrid smoke".utf8).write(to: fileURL)

        let textExtraction = SmokePDFTextExtractionService(text: "unused")
        let sourceTextExtraction = SmokeTextExtractionService(pagesByAttachmentID: [
            attachment.id: [
                PaperTextPage(pageIndex: 0, text: Array(repeating: "irrelevant preface with no semantic target", count: 4).joined(separator: " ") + "."),
                PaperTextPage(pageIndex: 1, text: Array(repeating: "latent alignment evidence explains semantic retrieval", count: 3).joined(separator: " ") + "."),
                PaperTextPage(pageIndex: 2, text: Array(repeating: "anchor-first-only starts the local section", count: 4).joined(separator: " ") + "."),
                PaperTextPage(pageIndex: 3, text: Array(repeating: "neighbor continuation adds supporting detail and lexical anchor", count: 3).joined(separator: " ") + ".")
            ]
        ])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            sourceTextExtractionService: sourceTextExtraction,
            indexRepository: indexRepository,
            chunker: PaperTextChunker(maxCharacters: 200, overlapCharacters: 0)
        )
        let embeddingProvider = SmokeEmbeddingProvider()
        let rag = EnsurePaperRAGIndexUseCase(
            ensureTextIndexUseCase: ensure,
            indexRepository: indexRepository,
            embeddingProvider: embeddingProvider
        )
        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensure,
            ragIndexUseCase: rag,
            embeddingProvider: embeddingProvider,
            embeddingCache: InMemoryTextEmbeddingCache()
        )
        _ = try await rag.execute(paper: paper)

        let semanticHits = try await retrieve.execute(
            paperIDs: [paper.id],
            query: "semantic bridge",
            limit: 1
        )
        try expect(semanticHits.first?.chunk.pageStart == 1, "embedding retrieval should find semantic candidate without lexical overlap")

        let neighborHits = try await retrieve.execute(
            paperIDs: [paper.id],
            query: "anchor-first-only",
            limit: 2
        )
        let neighborSummary = neighborHits.map {
            "p\($0.chunk.pageStart)-\($0.chunk.pageEnd)#\($0.chunk.chunkIndex):\($0.chunk.text.prefix(48)) score=\($0.score)"
        }.joined(separator: " | ")
        try expect(neighborHits.contains {
            $0.chunk.pageStart == 3 && $0.chunk.text.contains("neighbor continuation")
        }, "neighbor expansion should include adjacent supporting chunk; hits: \(neighborSummary)")

        let failingRetrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensure,
            embeddingProvider: SmokeFailingEmbeddingProvider(),
            embeddingCache: InMemoryTextEmbeddingCache()
        )
        let fallbackHits = try await failingRetrieve.execute(
            paperIDs: [paper.id],
            query: "lexical anchor",
            limit: 1
        )
        try expect(fallbackHits.first?.chunk.pageStart == 3, "embedding failure should fall back to local keyword retrieval")
    }

    private static func testAnthropicLLMProviderParsesResponse() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: configuration)
        SmokeTranslationURLProtocol.handler = { request in
            try expect(request.url?.absoluteString == "https://example.test/v1/messages", "Anthropic provider should use messages endpoint")
            try expect(request.value(forHTTPHeaderField: "x-api-key") == "secret", "Anthropic provider should use x-api-key header")
            let body = try requestBodyData(from: request)
            guard let json = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let messages = json["messages"] as? [[String: Any]] else {
                throw SmokeTestFailure("Anthropic request body should be JSON")
            }
            try expect(json["model"] as? String == "claude-smoke", "Anthropic provider should use configured model")
            try expect(json["system"] as? String == "System", "Anthropic provider should place system prompt at top level")
            try expect(messages.first?["role"] as? String == "user", "Anthropic provider should keep user messages")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "msg-smoke",
              "model": "claude-smoke",
              "content": [{ "type": "text", "text": "Anthropic response" }],
              "stop_reason": "end_turn",
              "usage": { "input_tokens": 7, "output_tokens": 3 }
            }
            """.utf8)
            return (response, data)
        }
        defer {
            SmokeTranslationURLProtocol.handler = nil
        }

        let provider = AnthropicLLMProvider(
            baseURL: URL(string: "https://example.test")!,
            apiKey: "secret",
            urlSession: session
        )
        let response = try await provider.complete(request: LLMRequest(
            model: "claude-smoke",
            messages: [
                LLMMessage(role: .system, content: "System"),
                LLMMessage(role: .user, content: "Question")
            ],
            maxTokens: 1200
        ))

        try expect(response.content == "Anthropic response", "Anthropic provider should parse text content")
        try expect(response.usage == TokenUsage(inputTokens: 7, outputTokens: 3), "Anthropic provider should parse usage")
    }

    private static func testDefaultLLMGatewayRoutesMiMoThroughLocalConfiguration() async throws {
        let now = Date()
        let repository = SmokeModelProfileRepository(profiles: [
            ModelProfile(
                id: "mimo-local-profile",
                displayName: "MiMo · mimo-v2.5",
                providerKind: .mimo,
                baseURL: "https://example.test/v1",
                modelName: "mimo-v2.5",
                apiKeyRef: "model-profile-mimo-local-profile",
                temperature: 0.2,
                maxTokens: 1200,
                contextWindowTokens: 32_000,
                isDefault: true,
                createdAt: now,
                updatedAt: now
            )
        ])
        let keychain = SmokeKeychainService()
        try keychain.saveSecret("mimo-secret", service: KeychainConstants.service, account: "model-profile-mimo-local-profile")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: configuration)

        SmokeTranslationURLProtocol.handler = { request in
            try expect(request.url?.absoluteString == "https://example.test/v1/chat/completions", "MiMo should use local chat completions endpoint")
            try expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer mimo-secret", "MiMo should use local API key")
            let body = try requestBodyData(from: request)
            guard let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                throw SmokeTestFailure("MiMo request body should be JSON")
            }
            try expect(json["model"] as? String == "mimo-v2.5", "MiMo should use local model name")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "chatcmpl-mimo-smoke",
              "model": "mimo-v2.5",
              "choices": [
                {
                  "index": 0,
                  "message": { "role": "assistant", "content": "MiMo local response" },
                  "finish_reason": "stop"
                }
              ],
              "usage": { "prompt_tokens": 5, "completion_tokens": 3 }
            }
            """.utf8)
            return (response, data)
        }
        defer {
            SmokeTranslationURLProtocol.handler = nil
        }

        let gateway = DefaultLLMGateway(
            modelProfileRepository: repository,
            keychainService: keychain,
            urlSession: session
        )
        let response = try await gateway.complete(request: LLMGatewayRequest(
            modelProfileID: nil,
            context: LLMContext(messages: [LLMMessage(role: .user, content: "Hello MiMo")], contextRefs: [])
        ))

        try expect(response.content == "MiMo local response", "MiMo should return local provider response")
    }

    private static func testLLMTranslationProviderParsesStructuredJSON() async throws {
        let settingsRepository = SmokeTranslationSettingsRepository(settings: TranslationSettings(
            serviceKind: .llm,
            targetLanguage: "zh-Hans",
            llmBaseURL: "https://example.test/v1",
            llmModelName: "translation-model",
            llmAPIKeyRef: "translation-key",
            llmTemperature: 0.2,
            llmMaxTokens: 1200
        ))
        let keychain = SmokeKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.translationService, account: "translation-key")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: configuration)
        SmokeTranslationURLProtocol.handler = { request in
            try expect(request.url?.absoluteString == "https://example.test/v1/responses", "translation should use configured base URL")
            try expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret", "translation should use configured API key")
            let body = try requestBodyData(from: request)
            guard let json = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let input = json["input"] as? [[String: Any]] else {
                throw SmokeTestFailure("translation request body should be JSON")
            }
            try expect(json["model"] as? String == "translation-model", "translation should use configured model")
            let textConfig = json["text"] as? [String: Any]
            let format = textConfig?["format"] as? [String: Any]
            try expect(format?["type"] as? String == "json_object", "translation should request JSON object responses")
            let prompt = input.last?["content"] as? String
            try expect(prompt?.contains("用户待翻译文本边界") == true, "translation prompt should include source text boundary")
            try expect(prompt?.contains("Validate the structured translation contract.") == true, "translation prompt should include source text block")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "resp-smoke",
              "status": "completed",
              "model": "translation-model",
              "output": [
                {
                  "type": "message",
                  "role": "assistant",
                  "content": [
                    {
                      "type": "output_text",
                      "text": "{\\"schemaVersion\\":\\"paper-reader.translation.v1\\",\\"task\\":\\"translate_selection\\",\\"sourceLanguage\\":\\"en\\",\\"targetLanguage\\":\\"zh-Hans\\",\\"translation\\":\\"为了验证结构化翻译合约。\\",\\"glossary\\":[]}"
                    }
                  ]
                }
              ]
            }
            """.utf8)
            return (response, data)
        }
        defer {
            SmokeTranslationURLProtocol.handler = nil
        }

        let provider = LLMTranslationProvider(
            settingsRepository: settingsRepository,
            keychainService: keychain,
            urlSession: session
        )
        let result = try await provider.translate(request: TranslationRequest(
            text: "Validate the structured translation contract.",
            targetLanguage: "zh-Hans",
            paperID: "paper-1",
            pageRange: 0...0
        ))

        try expect(result.translatedText == "为了验证结构化翻译合约。", "translation should parse structured JSON")
        try expect(result.pageRange == 0...0, "translation should keep page range")
    }

    private static func testModelProfileTranslationProviderUsesLocalModelConfiguration() async throws {
        let now = Date()
        let repository = SmokeModelProfileRepository(profiles: [
            ModelProfile(
                id: "local-translation-profile",
                displayName: "OpenAI · translation-model",
                providerKind: .openAI,
                baseURL: "https://example.test/v1",
                modelName: "translation-model",
                apiKeyRef: "model-profile-local-translation-profile",
                temperature: 0.2,
                maxTokens: 1200,
                contextWindowTokens: 32_000,
                isDefault: true,
                allowsThinking: false,
                isEnabledInChat: true,
                createdAt: now,
                updatedAt: now
            )
        ])
        let keychain = SmokeKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.service, account: "model-profile-local-translation-profile")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: configuration)

        SmokeTranslationURLProtocol.handler = { request in
            try expect(request.url?.absoluteString == "https://example.test/v1/responses", "profile translation should use local model base URL")
            try expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret", "profile translation should use local model API key")
            let body = try requestBodyData(from: request)
            guard let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                throw SmokeTestFailure("profile translation request body should be JSON")
            }
            try expect(json["model"] as? String == "translation-model", "profile translation should use local model name")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {
              "id": "resp-profile-translation-smoke",
              "status": "completed",
              "model": "translation-model",
              "output": [
                {
                  "type": "message",
                  "role": "assistant",
                  "content": [
                    {
                      "type": "output_text",
                      "text": "{\\"schemaVersion\\":\\"paper-reader.translation.v1\\",\\"task\\":\\"translate_selection\\",\\"sourceLanguage\\":\\"en\\",\\"targetLanguage\\":\\"zh-Hans\\",\\"translation\\":\\"本地模型译文。\\",\\"glossary\\":[]}"
                    }
                  ]
                }
              ]
            }
            """.utf8)
            return (response, data)
        }
        defer {
            SmokeTranslationURLProtocol.handler = nil
        }

        let provider = ModelProfileTranslationProvider(
            modelProfileRepository: repository,
            keychainService: keychain,
            urlSession: session
        )
        let result = try await provider.translate(request: TranslationRequest(
            text: "Translate with local model profile.",
            targetLanguage: "zh-Hans"
        ))

        try expect(result.translatedText == "本地模型译文。", "profile translation should parse structured JSON")
    }

    private static func testGoogleTranslationProviderNormalizesReturnedLineBreaks() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: configuration)

        SmokeTranslationURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data(#"[[["这是\n一个","This is",null,null,1],[" Transformer\r\n模型"," a Transformer model",null,null,1],["。\n下一句","Next sentence",null,null,1]],null,"en"]"#.utf8)
            return (response, data)
        }
        defer {
            SmokeTranslationURLProtocol.handler = nil
        }

        let provider = GoogleTranslationProvider(urlSession: session)
        let result = try await provider.translate(request: TranslationRequest(
            text: "This is a Transformer model. Next sentence.",
            targetLanguage: "zh-Hans"
        ))

        try expect(result.translatedText == "这是一个 Transformer 模型。下一句", "Google translation should normalize line breaks into one paragraph")
    }

    private static func testMicrosoftTranslationProviderSessionChunkingAndRetry() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: configuration)

        var getCount = 0
        var postCount = 0
        SmokeTranslationURLProtocol.handler = { request in
            let url = try expectUnwrapped(request.url, "Microsoft request URL must exist")
            if request.httpMethod == "GET" {
                getCount += 1
                try expect(url.absoluteString == "https://cn.bing.com/translator", "Microsoft provider should target cn.bing.com without VPN")
                let token = getCount == 1 ? "tok-first" : "tok-refreshed"
                let html = #"<html><div data-iid="translator.5023"></div><script>IG:"IGSMOKE";var params_AbusePreventionHelper = [12345,"\#(token)",3600000];</script></html>"#
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, Data(html.utf8))
            }

            postCount += 1
            let body = String(data: try requestBodyData(from: request), encoding: .utf8) ?? ""
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if postCount == 1 {
                try expect(body.contains("A%20%2B%20B%20%3D%20C"), "Microsoft POST body should safely encode + and =")
                try expect(body.contains("token=tok-first"), "First POST should use initial cached token")
                return (response, Data(#"[{"translations":[{"text":"A + B = C 译文","to":"zh-Hans"}],"detectedLanguage":{"language":"en"}}]"#.utf8))
            }
            if postCount == 2 {
                try expect(body.contains("token=tok-first"), "Second POST should reuse cached token before expiration")
                return (response, Data(#"{"statusCode":400,"errorMessage":"expired"}"#.utf8))
            }
            try expect(body.contains("token=tok-refreshed"), "Retry POST should use refreshed token")
            return (response, Data(#"[{"translations":[{"text":"分段译文","to":"zh-Hans"}],"detectedLanguage":{"language":"en"}}]"#.utf8))
        }
        defer { SmokeTranslationURLProtocol.handler = nil }

        let provider = MicrosoftTranslationProvider(urlSession: session)
        let first = try await provider.translate(request: TranslationRequest(
            text: "A + B = C",
            targetLanguage: "zh-Hans"
        ))
        try expect(first.translatedText == "A + B = C 译文", "Microsoft translation should decode Bing JSON payload")
        try expect(first.rawModel == "microsoft-translate", "Microsoft translation should tag rawModel")

        let second = try await provider.translate(request: TranslationRequest(
            text: "Second phrase",
            targetLanguage: "zh-Hans"
        ))
        try expect(second.translatedText == "分段译文", "Microsoft translation should auto-refresh expired token and retry")
        try expect(getCount == 2 && postCount == 3, "Session cache should reuse token then refresh once on expiration")

        let longText = Array(repeating: "Attention mechanisms map queries and keys.", count: 35).joined(separator: " ")
        let chunks = MicrosoftTranslationProvider.splitTextChunks(longText, maxCharacters: 900)
        try expect(chunks.count > 1 && chunks.allSatisfy { $0.count <= 900 }, "Microsoft chunking should keep every piece <= 900 characters")

        // 验证配置了 Azure 密钥时走官方 v3 接口，且清除密钥后回退免密钥模式
        let databaseURL = temporaryDirectory().appendingPathComponent("ms-azure.sqlite")
        let database = try SQLiteDatabase(url: databaseURL)
        let repo = SQLiteTranslationSettingsRepository(database: database)
        let keychain = SmokeKeychainService()
        let savedAzure = try await SaveTranslationSettingsUseCase(repository: repo, keychainService: keychain).execute(
            serviceKind: .microsoft,
            targetLanguage: "zh-Hans",
            microsoftEndpointURL: "https://api.cognitive.microsofttranslator.com/",
            microsoftRegion: "eastus",
            microsoftAPIKey: "az-smoke-secret"
        )
        try expect(savedAzure.microsoftAPIKeyRef == "translation-microsoft-api-key", "Azure key ref should persist")
        try expect(savedAzure.microsoftRegion == "eastus", "Azure region should persist")

        SmokeTranslationURLProtocol.handler = { request in
            let url = try expectUnwrapped(request.url, "Azure request URL must exist")
            try expect(url.absoluteString == "https://api.cognitive.microsofttranslator.com/translate?api-version=3.0&to=zh-Hans", "Azure request URL should match v3 spec, got \(url.absoluteString)")
            try expect(request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Key") == "az-smoke-secret", "Azure subscription key header should match")
            try expect(request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Region") == "eastus", "Azure region header should match")
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (response, Data(#"[{"detectedLanguage":{"language":"en"},"translations":[{"text":"Azure 译文","to":"zh-Hans"}]}]"#.utf8))
        }
        let azureProvider = MicrosoftTranslationProvider(
            settingsRepository: repo,
            keychainService: keychain,
            urlSession: session
        )
        let azureResult = try await azureProvider.translate(request: TranslationRequest(text: "Hello", targetLanguage: "zh-Hans"))
        try expect(azureResult.translatedText == "Azure 译文" && azureResult.rawModel == "microsoft-azure-translator", "Azure path should translate via official v3 endpoint")

        let clearedAzure = try await SaveTranslationSettingsUseCase(repository: repo, keychainService: keychain).execute(
            serviceKind: .microsoft,
            targetLanguage: "zh-Hans",
            clearMicrosoftAPIKey: true
        )
        try expect(clearedAzure.microsoftAPIKeyRef == nil, "Clearing Azure key should clear microsoftAPIKeyRef")
        try expect((try? keychain.readSecret(service: KeychainConstants.translationService, account: "translation-microsoft-api-key")) == nil, "Clearing Azure key should delete secret from keychain")
    }

    /// 真实微软翻译（cn.bing.com）免 VPN 连通性验证：需显式设置 PAPERREADER_MICROSOFT_LIVE=1。
    private static func testMicrosoftTranslationProviderLiveIfEnabled() async throws {
        guard ProcessInfo.processInfo.environment["PAPERREADER_MICROSOFT_LIVE"] == "1" else {
            print("· 跳过真实微软翻译连通性测试（未设置 PAPERREADER_MICROSOFT_LIVE=1）")
            return
        }

        let provider = MicrosoftTranslationProvider()
        let simple = try await provider.translate(request: TranslationRequest(
            text: "Attention is all you need. A + B = C & D.",
            targetLanguage: "zh-Hans"
        ))
        try expect(!simple.translatedText.isEmpty, "Live Microsoft translation should return non-empty text")
        try expect(simple.rawModel == "microsoft-translate", "Live Microsoft translation should tag rawModel")

        let longText = Array(
            repeating: "Large language models exhibit emergent capabilities when scaled across compute and data.",
            count: 20
        ).joined(separator: " ")
        let chunked = try await provider.translate(request: TranslationRequest(
            text: longText,
            targetLanguage: "zh-Hans"
        ))
        try expect(!chunked.translatedText.isEmpty, "Live Microsoft chunked translation should succeed")
        print("· 真实微软翻译验证通过：\(simple.translatedText)")
    }

    private static func testTranslationSettingsAndProviderRouting() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let settingsRepository = SQLiteTranslationSettingsRepository(database: database)
        let defaultSettings = try await settingsRepository.load()
        try expect(defaultSettings.serviceKind == .google, "translation should default to Google")

        _ = try await SaveTranslationSettingsUseCase(repository: settingsRepository).execute(
            serviceKind: .llm,
            targetLanguage: "en",
            llmProviderKind: .anthropic
        )
        let savedSettings = try await LoadTranslationSettingsUseCase(repository: settingsRepository).execute()
        try expect(savedSettings.serviceKind == .llm, "translation service should persist")
        try expect(savedSettings.targetLanguage == "en", "target language should persist")
        try expect(savedSettings.llmProviderKind == .anthropic, "translation LLM provider kind should persist")

        let google = SmokeStaticTranslationProvider(label: "google")
        let microsoft = SmokeStaticTranslationProvider(label: "microsoft")
        let llm = SmokeStaticTranslationProvider(label: "llm")
        let provider = DefaultTranslationProvider(
            settingsRepository: settingsRepository,
            googleProvider: google,
            microsoftProvider: microsoft,
            llmProvider: llm
        )
        let result = try await provider.translate(request: TranslationRequest(text: "hello", targetLanguage: "zh-Hans"))
        try expect(result.translatedText == "llm", "provider should route through saved service kind")
        try expect(llm.receivedTargetLanguage == "en", "provider should apply saved target language")

        let overrideResult = try await provider.translate(request: TranslationRequest(
            text: "hello",
            targetLanguage: "zh-Hans",
            serviceKindOverride: .google
        ))
        try expect(overrideResult.translatedText == "google", "provider should honor one-shot service override")

        let microsoftOverrideResult = try await provider.translate(request: TranslationRequest(
            text: "hello",
            targetLanguage: "zh-Hans",
            serviceKindOverride: .microsoft
        ))
        try expect(microsoftOverrideResult.translatedText == "microsoft", "provider should honor one-shot Microsoft override")

        _ = try await SaveTranslationSettingsUseCase(repository: settingsRepository).execute(
            serviceKind: .microsoft,
            targetLanguage: "zh-Hans"
        )
        let microsoftSavedResult = try await provider.translate(request: TranslationRequest(text: "hello", targetLanguage: "en"))
        try expect(microsoftSavedResult.translatedText == "microsoft", "provider should route through saved Microsoft service kind")

        let microsoftDocEngine = DefaultDocumentTranslationEngine(
            settingsRepository: settingsRepository,
            googleEngine: StubDocumentTranslationEngine(),
            microsoftEngine: SmokeStaticDocumentTranslationEngine(prefix: "[MS]"),
            llmEngine: StubDocumentTranslationEngine()
        )
        let docTranslations = try await microsoftDocEngine.translate(texts: ["One"], targetLanguage: "zh-Hans")
        try expect(docTranslations == ["[MS]One"], "DefaultDocumentTranslationEngine should route .microsoft to microsoftEngine")
    }

    private struct SmokeStaticDocumentTranslationEngine: DocumentTranslationEngine {
        let prefix: String
        func translate(texts: [String], targetLanguage: String) async throws -> [String?] {
            texts.map { "\(prefix)\($0)" }
        }
    }

    // MARK: - PDF 全文翻译管线

    private struct StubDocumentTranslationEngine: DocumentTranslationEngine {
        func translate(texts: [String], targetLanguage: String) async throws -> [String?] {
            texts.map { "【译文】(\(targetLanguage)) \($0)" }
        }
    }

    /// 跨并发闭包收集进度报告的线程安全容器
    private final class ProgressReportBox: @unchecked Sendable {
        private let lock = NSLock()
        private var reports: [PDFTranslationProgress] = []

        func append(_ report: PDFTranslationProgress) {
            lock.lock()
            reports.append(report)
            lock.unlock()
        }

        func snapshot() -> [PDFTranslationProgress] {
            lock.lock()
            defer { lock.unlock() }
            return reports
        }
    }

    private static func writeSamplePaperPDF(to url: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil as CFDictionary?) else {
            throw SmokeTestFailure("无法创建样例 PDF 上下文")
        }
        context.beginPDFPage(nil)
        context.saveGState()
        // 翻转到左上角原点坐标系后绘制文本（与译文合成器相同的方向）
        context.translateBy(x: 0, y: mediaBox.height)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = CGAffineTransform.identity

        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let paragraphs: [(String, CGRect)] = [
            (
                "Attention Is All You Need proposes the transformer architecture for sequence modeling.",
                CGRect(x: 72, y: 32, width: 420, height: 60)
            ),
            (
                "We evaluate the model on machine translation benchmarks and report substantial gains.",
                CGRect(x: 72, y: 112, width: 420, height: 60)
            )
        ]
        for (text, rect) in paragraphs {
            let attributed = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
            ])
            let framesetter = CTFramesetterCreateWithAttributedString(attributed)
            let path = CGPath(rect: rect, transform: nil)
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: 0, length: (text as NSString).length),
                path,
                nil
            )
            CTFrameDraw(frame, context)
        }
        context.restoreGState()
        context.endPDFPage()
        context.closePDF()
    }

    private static func testPDFFullTextTranslationPipeline() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)

        let paperID = "pdf-translation-paper"
        let attachmentID = "pdf-translation-attachment"
        let sourceURL = baseURL.appendingPathComponent("Sample Paper.pdf")
        try writeSamplePaperPDF(to: sourceURL)
        let stored = try storage.importAttachment(
            sourceURL: sourceURL,
            paperID: paperID,
            attachmentID: attachmentID,
            role: .paper
        )
        let now = Date()
        try await paperRepository.insert(Paper(
            id: paperID,
            title: "Sample Paper",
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
        try await attachmentRepository.insert(Attachment(
            id: attachmentID,
            paperID: paperID,
            fileName: "Sample Paper.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: stored.relativePath,
            fileSize: stored.fileSize,
            checksum: nil,
            createdAt: now
        ))

        let useCase = TranslatePaperFullTextUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            layoutExtractionService: PDFKitLayoutExtractionService(),
            translationEngine: StubDocumentTranslationEngine(),
            composer: DefaultTranslatedPDFComposer(),
            importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase(
                paperRepository: paperRepository,
                attachmentRepository: attachmentRepository,
                fileStorageService: storage
            ),
            workspace: SystemTranslationWorkspace()
        )

        let progressBox = ProgressReportBox()
        let outcome = try await useCase.execute(
            paperID: paperID,
            attachmentID: attachmentID,
            targetLanguage: "zh-Hans"
        ) { progress in
            progressBox.append(progress)
        }
        let progressReports = progressBox.snapshot()

        try expect(outcome.pageCount == 1, "expected the translated outcome to cover 1 page")
        try expect(outcome.translatedBlockCount > 0, "expected at least one translated block")
        try expect(outcome.failedBlockCount == 0, "stub engine should not produce failures")
        try expect(progressReports.contains { $0.phase == .extracting }, "expected extracting progress")
        try expect(progressReports.contains { $0.phase == .translating }, "expected translating progress")
        try expect(progressReports.contains { $0.phase == .composing }, "expected composing progress")
        try expect(progressReports.contains { $0.phase == .saving }, "expected saving progress")
        try expect(outcome.attachment.role == .supplementary, "translated pdf should be a supplementary attachment")
        try expect(outcome.attachment.fileName.hasSuffix("中文翻译.pdf"), "unexpected translated file name: \(outcome.attachment.fileName)")

        let resolvedURL = try storage.resolve(relativePath: outcome.attachment.relativePath)
        try expect(FileManager.default.fileExists(atPath: resolvedURL.path), "translated pdf file missing")
        guard let document = PDFDocument(url: resolvedURL) else {
            throw SmokeTestFailure("translated pdf cannot be opened")
        }
        try expect(document.pageCount == 1, "translated pdf should keep the original page count")
        let outputPageBounds = document.page(at: 0)?.bounds(for: .mediaBox) ?? .zero
        try expect(outputPageBounds.width > 612 * 1.8, "translated pdf should be a side-by-side spread, got width \(outputPageBounds.width)")
        let pageText = document.page(at: 0)?.string ?? ""
        try expect(pageText.contains("【译文】"), "translated text should be drawn into the output pdf, got: \(pageText.prefix(200))")
        // 说明：原英文文本仍保留在内容流中（视觉上被白底覆盖），因此这里不校验原文消失

        try? FileManager.default.removeItem(at: baseURL)
    }

    /// 从模型档案导入翻译配置：Base URL / 模型名来自档案，密钥复制到翻译专用账号。
    private static func testImportTranslationLLMConfigFromModelProfile() async throws {
        let keychain = SmokeKeychainService()
        try keychain.saveSecret("sk-profile-key", service: KeychainConstants.service, account: "profile-account")

        let now = Date()
        let profile = ModelProfile(
            id: "profile-1",
            displayName: "DeepSeek 主力",
            providerKind: .deepSeek,
            baseURL: "https://api.deepseek.com",
            modelName: "deepseek-chat",
            apiKeyRef: "profile-account",
            temperature: 0.3,
            maxTokens: 4096,
            isDefault: true,
            createdAt: now,
            updatedAt: now
        )

        let settingsRepository = SmokeTranslationSettingsRepository(settings: .default)
        let saveUseCase = SaveTranslationSettingsUseCase(
            repository: settingsRepository,
            keychainService: keychain
        )
        let importUseCase = ImportTranslationLLMConfigUseCase(
            modelProfileRepository: SmokeModelProfileRepository(profiles: [profile]),
            keychainService: keychain,
            saveTranslationSettingsUseCase: saveUseCase
        )

        let candidates = try await importUseCase.candidates()
        try expect(candidates.count == 1, "expected one translation candidate profile")

        let settings = try await importUseCase.execute(
            profileID: profile.id,
            serviceKind: .llm,
            targetLanguage: "zh-Hans"
        )

        try expect(settings.serviceKind == .llm, "import should switch translation to LLM")
        try expect(settings.llmProviderKind == .deepSeek, "provider kind should follow the profile")
        try expect(settings.llmBaseURL == "https://api.deepseek.com", "base url should follow the profile")
        try expect(settings.llmModelName == "deepseek-chat", "model name should follow the profile")
        try expect(settings.llmTemperature == 0.3, "temperature should follow the profile")

        let copiedKey = try keychain.readSecret(
            service: KeychainConstants.translationService,
            account: settings.llmAPIKeyRef ?? ""
        )
        try expect(copiedKey == "sk-profile-key", "API key should be copied into the translation account")

        let loadUseCase = LoadTranslationSettingsUseCase(repository: settingsRepository, keychainService: keychain)
        try expect(loadUseCase.llmAPIKeyExists(for: settings), "translation keychain entry should exist")
    }

    // MARK: - 高质量排版引擎（BabelDOC / PDFMathTranslate-next）
    /// 协议解析、产物命名与进度展示。这些断言不依赖 Python 运行时，始终执行。
    private static func testPDFTranslationEngineProtocol() async throws {
        let progressJSON = #"{"v":1,"event":"progress","stage":"Translate Paragraphs","label":"翻译正文","progress":42.5,"detail":"12/30"}"#
        let progressEvent = try JSONDecoder().decode(SidecarEvent.self, from: Data(progressJSON.utf8))
        try expect(progressEvent.event == "progress", "expected progress event")
        try expect(progressEvent.label == "翻译正文", "expected localized stage label")
        try expect(abs((progressEvent.progress ?? 0) - 42.5) < 0.001, "expected progress value")

        let resultJSON = #"{"v":1,"event":"result","dual_pdf":"/tmp/a.dual.pdf","mono_pdf":"/tmp/a.mono.pdf","seconds":12.5}"#
        let resultEvent = try JSONDecoder().decode(SidecarEvent.self, from: Data(resultJSON.utf8))
        try expect(resultEvent.dual_pdf == "/tmp/a.dual.pdf", "expected dual pdf path")
        try expect(resultEvent.mono_pdf == "/tmp/a.mono.pdf", "expected mono pdf path")

        let failedJSON = #"{"v":1,"event":"failed","kind":"HTTPError","message":"429 Too Many Requests"}"#
        let failedEvent = try JSONDecoder().decode(SidecarEvent.self, from: Data(failedJSON.utf8))
        try expect(failedEvent.message == "429 Too Many Requests", "expected failure message")

        try expect(
            BabelDOCPDFTranslationEngine.originalTitle(from: "Attention Is All You Need.no_watermark.zh-CN.dual")
                == "Attention Is All You Need",
            "expected engine suffixes to be stripped"
        )
        try expect(
            BabelDOCPDFTranslationEngine.originalTitle(from: "Paper.debug.no_watermark.zh-CN.mono") == "Paper",
            "expected debug marker to be stripped"
        )

        let labeled = PDFTranslationProgress(phase: .translating, stageLabel: "重排译文", fraction: 0.734)
        try expect(labeled.displayText == "重排译文 73%", "unexpected progress text: \(labeled.displayText)")
        let legacy = PDFTranslationProgress(phase: .translating, blocksDone: 12, totalBlocks: 40)
        try expect(legacy.displayText == "翻译中 12/40 段", "unexpected legacy progress text")

        let attachment = Attachment(
            id: "a1",
            paperID: "p1",
            fileName: "论文（双语对照）.pdf",
            fileType: .pdf,
            role: .supplementary,
            relativePath: "attachments/a1.pdf",
            fileSize: 1,
            checksum: nil,
            createdAt: Date()
        )
        let outcome = PDFTranslationOutcome(
            attachment: attachment,
            extraAttachments: [],
            pageCount: 9,
            translatedBlockCount: 0,
            failedBlockCount: 0,
            skippedBlockCount: 0,
            engine: .babeldoc
        )
        try expect(outcome.summaryText.contains("共 9 页"), "unexpected summary: \(outcome.summaryText)")
        try expect(outcome.summaryText.contains("双语对照"), "summary should list artifact names")
    }

    /// 真实引擎端到端：需要本机已安装引擎，并显式设置 PAPERREADER_ENGINE_E2E=1。
    /// 测试会在本机拉起一个临时的 OpenAI 兼容端点，避免依赖外部模型服务。
    private static func testPDFTranslationEngineEndToEnd() async throws {
        guard ProcessInfo.processInfo.environment["PAPERREADER_ENGINE_E2E"] == "1" else {
            print("· 跳过真实引擎端到端测试（未设置 PAPERREADER_ENGINE_E2E=1）")
            return
        }

        let engineRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/PaperReader/Engines")
        let keychain = SmokeKeychainService()
        try keychain.saveSecret("mock-key", service: KeychainConstants.translationService, account: "e2e")
        let settingsRepository = SmokeTranslationSettingsRepository(settings: TranslationSettings(
            serviceKind: .llm,
            targetLanguage: "zh-Hans",
            llmProviderKind: .openAI,
            llmBaseURL: "http://127.0.0.1:8799/v1",
            llmModelName: "mock-model",
            llmAPIKeyRef: "e2e",
            llmTemperature: 0.2,
            llmMaxTokens: 1200
        ))
        let engine = BabelDOCPDFTranslationEngine(
            settingsRepository: settingsRepository,
            keychainService: keychain,
            rootDirectory: engineRoot
        )

        var status = await engine.status()
        if !status.isReady {
            print("· 引擎未就绪（\(status.detail)），执行一次安装流程…")
            try await engine.prepare { fraction, message in
                print("  [\(Int(fraction * 100))%] \(message)")
            }
            status = await engine.status()
        }
        try expect(status.isReady, "引擎未就绪：\(status.detail)")

        let mock = try MockOpenAIEndpoint.start()
        defer { mock.stop() }

        let source = temporaryDirectory().appendingPathComponent("sample.pdf")
        try writeTextPDF(to: source, lines: ["Attention is all you need.", "We propose a new architecture."], metadataTitle: "Sample")

        let outputDirectory = temporaryDirectory()
        let artifacts = try await engine.translate(
            PDFFullTextTranslationRequest(
                sourceURL: source,
                outputDirectory: outputDirectory,
                targetLanguage: "zh-Hans",
                pages: "1"
            )
        ) { _ in }

        try expect(artifacts.dualPDFURL != nil, "expected a dual-language pdf")
        try expect(artifacts.monoPDFURL != nil, "expected a mono pdf")
        try expect(artifacts.pageCount == 1, "expected 1 page, got \(artifacts.pageCount)")
        try expect(
            artifacts.dualPDFURL?.lastPathComponent.contains("双语对照") == true,
            "unexpected dual file name: \(artifacts.dualPDFURL?.lastPathComponent ?? "nil")"
        )
        guard let dualURL = artifacts.dualPDFURL else {
            throw SmokeTestFailure("missing dual pdf")
        }
        try expect(FileManager.default.fileExists(atPath: dualURL.path), "dual pdf missing on disk")
    }

    private static func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func writeTextPDF(
        to url: URL,
        lines: [String],
        fontSizes: [CGFloat]? = nil,
        metadataTitle: String?,
        xmp: String? = nil
    ) throws {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else {
            throw SmokeTestFailure("unable to create PDF data consumer")
        }
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw SmokeTestFailure("unable to create PDF context")
        }
        if let xmp { context.addDocumentMetadata(Data(xmp.utf8) as CFData) }

        context.beginPDFPage(nil)
        context.saveGState()
        context.translateBy(x: 0, y: mediaBox.height)
        context.scaleBy(x: 1, y: -1)

        var y: CGFloat = 72
        for (index, line) in lines.enumerated() {
            let fontSize: CGFloat = fontSizes.map { $0.indices.contains(index) ? $0[index] : 12 }
                ?? (index == 0 ? 20 : 12)
            let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
            let attributed = NSAttributedString(
                string: line,
                attributes: [kCTFontAttributeName as NSAttributedString.Key: font]
            )
            let textLine = CTLineCreateWithAttributedString(attributed)
            context.textPosition = CGPoint(x: 72, y: y)
            CTLineDraw(textLine, context)
            if fontSizes != nil {
                y += fontSize + 8
            } else {
                y += index == 0 ? 30 : 20
            }
        }

        context.restoreGState()
        context.endPDFPage()
        context.closePDF()

        guard data.write(to: url, atomically: true) else {
            throw SmokeTestFailure("unable to write generated PDF")
        }

        if let metadataTitle,
           let document = PDFDocument(url: url) {
            var attributes = document.documentAttributes ?? [:]
            attributes[PDFDocumentAttribute.titleAttribute] = metadataTitle
            document.documentAttributes = attributes
            guard document.write(to: url) else {
                throw SmokeTestFailure("unable to write generated PDF metadata")
            }
        }
    }

    private static func testPaperRecognitionFromXMPAndBrowser() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pdfURL = directory.appendingPathComponent("Generic_Download.pdf")
        let xmp = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/"
             xmlns:prism="http://prismstandard.org/namespaces/basic/2.0/" prism:doi="10.1234/xmp">
           <dc:title><rdf:Alt><rdf:li xml:lang="x-default">图神经网</rdf:li></rdf:Alt></dc:title>
           <dc:creator><rdf:Seq><rdf:li>Alice Wang</rdf:li></rdf:Seq></dc:creator>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
        try writeTextPDF(to: pdfURL, lines: ["Measured values 1998.12345 and 2405.00999",
                                            "a r X i v : 2 4 0 5 . 0 0 6 2 2 v 1"],
                         metadataTitle: nil, xmp: xmp)
        let extraction = PDFKitPaperMetadataExtractionService()
        let metadata = try await extraction.metadata(from: pdfURL)
        try expect(metadata.title == "图神经网" && metadata.authors == ["Alice Wang"], "XMP should preserve a short CJK title and creator")
        try expect(metadata.doi == "10.1234/xmp" && metadata.tags == ["arXiv:2405.00622v1"], "PDF recognition should read PRISM DOI and spaced arXiv stamp")
        try expect(PaperTitleResolver.preferredTitle(extractedTitle: "Models", overrideTitle: "Graph", fileStem: nil) == "Graph", "trusted override should beat the PDF heuristic")
        try expect(PaperTitleResolver.preferredTitle(extractedTitle: "Graph", overrideTitle: "未命名论文", fileStem: nil) == "Graph", "placeholder should fall through to the PDF title")

        let database = try SQLiteDatabase(url: directory.appendingPathComponent("library.sqlite"))
        let papers = SQLitePaperRepository(database: database)
        let attachments = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: directory)
        let match = ScholarlyMetadataMatch(metadata: PaperMetadata(title: "Published Graph Learning"), sourceName: "arXiv")
        let online = SmokeRecognitionLookup(query: "arXiv:2405.00622v1", match: match)
        let importer = ImportPaperUseCase(paperRepository: papers, attachmentRepository: attachments,
                                          fileStorageService: storage, scholarlyMetadataLookupService: online)
        guard let browserURL = URL(string: "https://arxiv.org/pdf/2405.00622v1") else {
            throw SmokeTestFailure("invalid arXiv fixture URL")
        }
        let connector = ImportPaperFromBrowserConnectorUseCase(
            downloadService: SmokeRecognitionDownload(url: pdfURL),
            importPaperUseCase: importer
        )
        let imported = try await connector.execute(capture: BrowserConnectorCapture(
            pageURL: nil, pdfURL: browserURL, metadata: PaperMetadata(title: browserURL.absoluteString)
        ))
        try expect(imported.title == "Published Graph Learning" && imported.tags == ["arXiv:2405.00622v1"],
                   "browser PDF URL should trigger identifier lookup even without a title")

        let legacy = try await importer.execute(sourceURL: pdfURL, allowDuplicate: true, skipOnlineLookup: true)
        try expect(legacy.title == "Generic Download", "filename should provide a cleaned fallback")
        let offline = EnrichPaperMetadataUseCase(
            paperRepository: papers, lookupService: SmokeRecognitionLookup(), attachmentRepository: attachments,
            fileStorageService: storage, metadataExtractionService: extraction
        )
        let result = try await offline.execute(paperID: legacy.id)
        try expect(result.sourceName == "本地 PDF 解析" && result.paper.title == "图神经网" && result.paper.doi == "10.1234/xmp",
                   "enrichment should still repair the stored filename title and DOI when offline")
    }

    private static func testScholarlyTitleSearchRejectsUnrelatedResults() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer {
            SmokeTranslationURLProtocol.handler = nil
            session.invalidateAndCancel()
        }
        let title = "Graph Learning from Scientific Texts"
        SmokeTranslationURLProtocol.handler = { request in
            guard let url = request.url,
                  let parameters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
                throw SmokeTestFailure("invalid scholarly title search request")
            }
            if url.host == "api.openalex.org" {
                try expect(parameters.contains(URLQueryItem(name: "per_page", value: "5")), "OpenAlex should request five results")
                let exactQuery = parameters.contains(URLQueryItem(name: "filter", value: "title.search:\(title)"))
                let json = exactQuery
                    ? #"{"results":[{"title":"Molecular Biology"},{"title":"Graph learning from scientific texts."}]}"#
                    : #"{"results":[{"title":"Molecular Biology"}]}"#
                return (response, Data(json.utf8))
            }
            try expect(parameters.contains(URLQueryItem(name: "rows", value: "5")), "CrossRef should request five results")
            return (response, Data(#"{"message":{"items":[{"title":["Comparative Botany"]}]}}"#.utf8))
        }
        let service = DefaultScholarlyMetadataLookupService(urlSession: session)
        let accepted = try await service.lookup(identifierOrTitle: title)
        let rejected = try await service.lookup(identifierOrTitle: "Astronomical Image Segmentation")
        try expect(accepted?.metadata.title == "Graph learning from scientific texts.", "lookup should rerank title search results")
        try expect(rejected == nil, "unrelated results from both title endpoints should be rejected")
    }

    private static func testPaperScrollThumbGeometry() throws {
        let nonOverflow = PaperScrollThumbGeometry.compute(
            contentHeight: 200,
            viewportHeight: 200,
            originY: 0,
            isFlipped: true
        )
        try expect(!nonOverflow.isScrollable, "non-overflow scroll content should hide overlay thumb")

        let top = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 0,
            isFlipped: true
        )
        let middle = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 400,
            isFlipped: true
        )
        let bottom = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 800,
            isFlipped: true
        )
        try expect(top.isScrollable, "overflow scroll content should produce thumb metrics")
        try expect(abs(top.thumbY - 4) < 0.01, "top thumb should honor vertical inset")
        try expect(abs(top.thumbHeight - 38.4) < 0.01, "thumb height should scale with viewport ratio")
        try expect(abs(middle.thumbY - 80.8) < 0.01, "middle thumb should center inside track")
        try expect(abs(bottom.thumbY + bottom.thumbHeight - 196) < 0.01, "bottom thumb should stop at bottom inset")

        let unflippedTop = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 800,
            isFlipped: false
        )
        try expect(abs(unflippedTop.thumbY - 4) < 0.01, "unflipped scroll view top should map to top inset")

        let overscroll = PaperScrollThumbGeometry.compute(
            contentHeight: 1000,
            viewportHeight: 200,
            originY: 820,
            isFlipped: true
        )
        try expect(overscroll.thumbHeight < top.thumbHeight, "overscroll should compress thumb height")
        try expect(abs(overscroll.thumbY + overscroll.thumbHeight - 196) < 0.01, "overscroll should stay clamped inside track")

        let draggedOrigin = PaperScrollThumbGeometry.targetOriginY(
            forThumbTop: middle.thumbY,
            thumbHeight: middle.thumbHeight,
            contentHeight: 1000,
            viewportHeight: 200,
            isFlipped: true
        )
        try expect(abs(draggedOrigin - 400) < 0.01, "drag thumb mapping should round-trip originY")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() {
            throw SmokeTestFailure(message)
        }
    }

    private static func requestBodyData(from request: URLRequest) throws -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            throw SmokeTestFailure("request should include HTTP body")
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
                throw stream.streamError ?? SmokeTestFailure("unable to read request body stream")
            }
        }
        return data
    }

    private static func promptHeadingSnapshot(from systemPrompt: String) -> [String] {
        systemPrompt
            .split(separator: "\n")
            .map(String.init)
            .filter { $0.hasPrefix("[") }
            .map { line in
                line.replacingOccurrences(
                    of: #"相关度 \d+\.\d+"#,
                    with: "相关度 <score>",
                    options: .regularExpression
                )
            }
    }

    private static func expectUnwrapped<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else {
            throw SmokeTestFailure(message)
        }
        return value
    }
}

private struct SmokeTestFailure: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}

private final class SmokeTranslationSettingsRepository: TranslationSettingsRepository, @unchecked Sendable {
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

private final class SmokeKeychainService: KeychainService, @unchecked Sendable {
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

private final class SmokeModelProfileRepository: ModelProfileRepository, @unchecked Sendable {
    var profiles: [ModelProfile]

    init(profiles: [ModelProfile] = []) {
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

private final class SmokeChatRepository: ChatRepository, @unchecked Sendable {
    private(set) var createdSessions: [ChatSession] = []

    func latestSession(for paperID: String) async throws -> ChatSession? {
        createdSessions.last { $0.paperID == paperID && $0.projectID == nil }
    }

    func latestSession(for paperID: String, projectID: String?) async throws -> ChatSession? {
        createdSessions.last { $0.paperID == paperID && $0.projectID == projectID }
    }

    func listSessions(for paperID: String, projectID: String?) async throws -> [ChatSession] {
        createdSessions.filter { $0.paperID == paperID && $0.projectID == projectID }
    }

    func findSession(id: String) async throws -> ChatSession? {
        createdSessions.first { $0.id == id }
    }

    func createSession(_ session: ChatSession) async throws {
        createdSessions.append(session)
    }

    func updateSessionConfiguration(sessionID: String, modelProfileID: String?, thinkingEnabled: Bool, selectedSkillID: String?) async throws {}

    func messages(for sessionID: String) async throws -> [ChatMessage] {
        []
    }

    func appendMessage(_ message: ChatMessage) async throws {}
}

private final class SmokeToolLoopChatRepository: ChatRepository, @unchecked Sendable {
    var session: ChatSession
    private(set) var appendedMessages: [ChatMessage] = []

    init(session: ChatSession) {
        self.session = session
    }

    func latestSession(for paperID: String) async throws -> ChatSession? {
        session
    }

    func latestSession(for paperID: String, projectID: String?) async throws -> ChatSession? {
        session
    }

    func listSessions(for paperID: String, projectID: String?) async throws -> [ChatSession] {
        [session]
    }

    func findSession(id: String) async throws -> ChatSession? {
        session.id == id ? session : nil
    }

    func createSession(_ session: ChatSession) async throws {
        self.session = session
    }

    func updateSessionConfiguration(sessionID: String, modelProfileID: String?, thinkingEnabled: Bool, selectedSkillID: String?) async throws {
        session.modelProfileID = modelProfileID
        session.thinkingEnabled = thinkingEnabled
        session.selectedSkillID = selectedSkillID
    }

    func messages(for sessionID: String) async throws -> [ChatMessage] {
        appendedMessages
    }

    func appendMessage(_ message: ChatMessage) async throws {
        appendedMessages.append(message)
    }
}

private struct SmokeToolLoopContextBuilder: ContextBuilder {
    func buildContext(request: ContextBuildRequest) async throws -> LLMContext {
        LLMContext(messages: [LLMMessage(role: .user, content: request.userMessage.content)], contextRefs: [])
    }
}

private final class SmokeToolLoopGateway: LLMGateway, @unchecked Sendable {
    private var responses: [LLMResponse]
    private(set) var requests: [LLMGatewayRequest] = []

    init(responses: [LLMResponse]) {
        self.responses = responses
    }

    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        requests.append(request)
        guard !responses.isEmpty else {
            throw SmokeTestFailure("missing smoke tool-loop gateway response")
        }
        return responses.removeFirst()
    }

    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        throw SmokeTestFailure("smoke tool-loop test should not use streaming")
    }
}

private final class SmokeToolLoopExecutor: LLMToolExecutor, @unchecked Sendable {
    private(set) var calls: [LLMToolCall] = []

    func getTools() async -> [LLMTool] {
        [
            LLMTool(
                name: "smoke_tool",
                description: "Smoke tool.",
                parameters: .object(["type": .string("object")])
            )
        ]
    }

    func execute(call: LLMToolCall, context: LLMToolExecutionContext) async throws -> LLMToolResult {
        calls.append(call)
        return LLMToolResult(
            toolCallID: call.id,
            toolName: call.name,
            content: #"{"ok":true}"#
        )
    }
}

private struct SmokePDFTextExtractionService: PDFTextExtractionService {
    let text: String

    func text(from url: URL, pageRange: ClosedRange<Int>?, maxCharacters: Int) async throws -> String {
        String(text.prefix(maxCharacters))
    }
}

private struct SmokePDFPageTextExtractionService: PDFPageTextExtractionService {
    let extractorVersion = "smoke-page-extractor.v1"
    let pages: [PaperTextPage]

    func pages(from url: URL) async throws -> [PaperTextPage] {
        pages
    }
}

private struct SmokeTextExtractionService: TextExtractionService {
    let pagesByAttachmentID: [String: [PaperTextPage]]

    func descriptor(for attachment: Attachment) -> TextExtractionDescriptor {
        let sourceKind = PaperTextSourceKind.classify(attachment: attachment)
        return TextExtractionDescriptor(
            sourceKind: sourceKind,
            extractorVersion: sourceKind == .markdown ? "smoke-markdown.v1" : "smoke-source.v1",
            isIndexable: sourceKind.isIndexable,
            unsupportedReason: sourceKind.isIndexable ? nil : "当前文件类型不可索引。"
        )
    }

    func pages(from url: URL, attachment: Attachment) async throws -> [PaperTextPage] {
        pagesByAttachmentID[attachment.id] ?? []
    }
}

private struct SmokeEmbeddingProvider: TextEmbeddingProvider {
    let providerID = "smoke-embedding"
    let modelID = "fixture"
    let version = "smoke-embedding.v1"

    func embeddings(for texts: [String]) async throws -> [TextEmbedding] {
        texts.map { text in
            let normalized = text.lowercased()
            if normalized.contains("semantic bridge") || normalized.contains("latent alignment evidence") {
                return TextEmbedding(values: [1, 0, 0])
            }
            if normalized.contains("anchor-first-only") || normalized.contains("neighbor continuation") {
                return TextEmbedding(values: [0, 1, 0])
            }
            return TextEmbedding(values: [0, 0, 1])
        }
    }
}

private struct SmokeFailingEmbeddingProvider: TextEmbeddingProvider {
    let providerID = "smoke-failing-embedding"
    let modelID = "fixture"
    let version = "smoke-embedding.v1"

    func embeddings(for texts: [String]) async throws -> [TextEmbedding] {
        throw SmokeTestFailure("simulated embedding failure")
    }
}

private struct SmokeRecognitionLookup: ScholarlyMetadataLookupService {
    var query: String? = nil
    var match: ScholarlyMetadataMatch? = nil

    func lookup(identifierOrTitle: String) async throws -> ScholarlyMetadataMatch? {
        guard identifierOrTitle == query else { throw URLError(.notConnectedToInternet) }
        return match
    }
}

private struct SmokeRecognitionDownload: PaperAssetDownloadService {
    let url: URL

    func downloadPDF(from url: URL, suggestedFileName: String?) async throws -> DownloadedPaperAsset {
        DownloadedPaperAsset(localURL: self.url, originalFileName: self.url.lastPathComponent)
    }

    func removeTemporaryAsset(_ asset: DownloadedPaperAsset) {}
}

private final class SmokeTranslationURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: SmokeTestFailure("Missing URLProtocol handler."))
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: NSError(
                domain: "PaperReaderSmokeTests",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: error.localizedDescription]
            ))
        }
    }

    override func stopLoading() {}
}

private final class SmokeStaticTranslationProvider: TranslationProvider, @unchecked Sendable {
    private let label: String
    private(set) var receivedTargetLanguage: String?

    init(label: String) {
        self.label = label
    }

    func translate(request: TranslationRequest) async throws -> TranslationResult {
        receivedTargetLanguage = request.targetLanguage
        return TranslationResult(
            sourceText: request.text,
            sourceLanguage: request.sourceLanguage,
            targetLanguage: request.targetLanguage,
            translatedText: label,
            pageRange: request.pageRange
        )
    }
}

private final class SmokeCountingTranslationProvider: TranslationProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [String] = []

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return texts.count
    }

    var lastText: String? {
        lock.lock()
        defer { lock.unlock() }
        return texts.last
    }

    private func record(_ text: String) {
        lock.lock()
        texts.append(text)
        lock.unlock()
    }

    func translate(request: TranslationRequest) async throws -> TranslationResult {
        record(request.text)
        return TranslationResult(
            sourceText: request.text,
            sourceLanguage: "en",
            targetLanguage: request.targetLanguage,
            translatedText: "译文:\(request.text)",
            pageRange: request.pageRange
        )
    }
}

extension PaperReaderSmokeTests {
    @MainActor
    fileprivate static func testLocalSkillsAndSettingsViewModel() async throws {
        let tempURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: tempURL.appendingPathComponent("paperreader_test_skills.sqlite"))
        let skillRepository = SQLiteSkillRepository(database: database)

        let listSkills = ListSkillsUseCase(repository: skillRepository)
        let saveSkill = SaveSkillUseCase(repository: skillRepository)
        let deleteSkill = DeleteSkillUseCase(repository: skillRepository)
        let importSkill = ImportSkillUseCase(saveSkillUseCase: saveSkill)

        let mcpServerRepository = SQLiteMCPServerRepository(database: database)
        let keychain = SmokeKeychainService()
        let mcpService = DefaultMCPService(serverRepository: mcpServerRepository, keychainService: keychain)

        let listMCPServers = ListMCPServersUseCase(repository: mcpServerRepository)
        let saveMCPServer = SaveMCPServerUseCase(repository: mcpServerRepository, mcpService: mcpService, keychainService: keychain)
        let deleteMCPServer = DeleteMCPServerUseCase(repository: mcpServerRepository, mcpService: mcpService, keychainService: keychain)
        let toggleMCPServer = ToggleMCPServerUseCase(repository: mcpServerRepository, mcpService: mcpService)

        let viewModel = AgentSettingsViewModel(
            listSkillsUseCase: listSkills,
            saveSkillUseCase: saveSkill,
            deleteSkillUseCase: deleteSkill,
            importSkillUseCase: importSkill,
            listMCPServersUseCase: listMCPServers,
            saveMCPServerUseCase: saveMCPServer,
            deleteMCPServerUseCase: deleteMCPServer,
            toggleMCPServerUseCase: toggleMCPServer,
            mcpService: mcpService
        )

        // 1. 初始化只加载本地配置，不访问云端账户或远程预设技能。
        await viewModel.load()
        let localSkillsCountBefore = viewModel.skills.count

        // 2. 新建本地技能
        await viewModel.createSkill(
            name: "学术翻译官(Smoke)",
            description: "翻译专业英文为中文",
            systemPrompt: "你是一个翻译家"
        )

        // 3. 校验本地保存结果
        let localSkillsAfter = viewModel.skills
        try expect(localSkillsAfter.count == localSkillsCountBefore + 1, "Should have 1 more local skill after installation")
        let installedSkillID = try expectUnwrapped(localSkillsAfter.first(where: { $0.name == "学术翻译官(Smoke)" })?.id, "Local skill ID should exist")

        // 4. 卸载/删除技能
        await viewModel.deleteSkill(id: installedSkillID)
        let localSkillsAfterDelete = viewModel.skills
        try expect(localSkillsAfterDelete.count == localSkillsCountBefore, "Should match initial local skills count after deletion")
        try expect(!localSkillsAfterDelete.contains(where: { $0.id == installedSkillID }), "Should not contain installed local skill after deletion")

        _ = try await saveMCPServer.execute(
            id: "vision-mcp-smoke",
            name: "Vision MCP",
            transportType: .stdio,
            capability: .vision,
            command: "npx",
            arguments: "-y vision-mcp",
            url: nil,
            preferredToolName: "analyze_image",
            environmentSecrets: ["VISION_API_KEY": "vision-secret"],
            isEnabled: false
        )
        let visionServer = try await listMCPServers.execute().first { $0.id == "vision-mcp-smoke" }
        try expect(visionServer?.capability == .vision, "Vision MCP capability should persist")
        try expect(visionServer?.preferredToolName == "analyze_image", "Vision MCP preferred tool should persist")
        let secretAccount = try expectUnwrapped(visionServer?.environmentSecretRefs["VISION_API_KEY"], "Vision MCP secret ref should persist")
        let storedSecret = try keychain.readSecret(service: KeychainConstants.mcpEnvironmentService, account: secretAccount)
        try expect(storedSecret == "vision-secret", "Vision MCP environment secret should be saved in keychain")
        try await deleteMCPServer.execute(id: "vision-mcp-smoke")
        let deletedSecret = try keychain.readSecret(service: KeychainConstants.mcpEnvironmentService, account: secretAccount)
        try expect(deletedSecret == nil, "Vision MCP environment secret should be removed with server")

        try? FileManager.default.removeItem(at: tempURL)
    }

    @MainActor
    private static func testFolderDragAndDropMoveAndRemove() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))

        let paperRepository = SQLitePaperRepository(database: database)
        let folderRepository = SQLiteFolderRepository(database: database)

        let createFolder = CreateFolderUseCase(folderRepository: folderRepository)
        let renameFolder = RenameFolderUseCase(folderRepository: folderRepository)
        let deleteFolder = DeleteFolderUseCase(folderRepository: folderRepository)
        let listFolders = ListFoldersUseCase(folderRepository: folderRepository)
        let movePaperToFolder = MovePaperToFolderUseCase(folderRepository: folderRepository)
        let removePaperFromFolder = RemovePaperFromFolderUseCase(folderRepository: folderRepository)

        // 1. 创建两个文件夹
        let folderA = try await createFolder.execute(name: "Folder A", parentFolderID: nil)
        let folderB = try await createFolder.execute(name: "Folder B", parentFolderID: nil)

        // 2. 插入一篇测试论文
        let now = Date()
        let paper = Paper(
            id: "paper-drag-test",
            title: "Drag Test Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepository.insert(paper)

        // 3. 初始化 FolderTreeViewModel
        let viewModel = FolderTreeViewModel(
            listFoldersUseCase: listFolders,
            createFolderUseCase: createFolder,
            renameFolderUseCase: renameFolder,
            deleteFolderUseCase: deleteFolder,
            movePaperToFolderUseCase: movePaperToFolder,
            removePaperFromFolderUseCase: removePaperFromFolder
        )

        // 加载文件夹
        await viewModel.load()

        var callbackCalled = false
        viewModel.onPaperMoved = {
            callbackCalled = true
        }

        // 场景 A: 从全部论文 (selectedFolderID = nil) 拖动到 Folder A
        viewModel.selectedFolderID = nil
        callbackCalled = false
        await viewModel.movePaper(paperID: paper.id, toFolderID: folderA.id)

        try expect(callbackCalled, "onPaperMoved callback should be called")
        var papersInA = try await folderRepository.paperIDs(folderID: folderA.id)
        var papersInB = try await folderRepository.paperIDs(folderID: folderB.id)
        try expect(papersInA == [paper.id], "Paper should be added to Folder A")
        try expect(papersInB.isEmpty, "Folder B should be empty")

        // 场景 B: 从 Folder A (selectedFolderID = folderA.id) 拖动到 Folder B
        viewModel.selectedFolderID = folderA.id
        callbackCalled = false
        await viewModel.movePaper(paperID: paper.id, toFolderID: folderB.id)

        try expect(callbackCalled, "onPaperMoved callback should be called")
        papersInA = try await folderRepository.paperIDs(folderID: folderA.id)
        papersInB = try await folderRepository.paperIDs(folderID: folderB.id)
        try expect(papersInA.isEmpty, "Paper should be removed from Folder A")
        try expect(papersInB == [paper.id], "Paper should be added to Folder B")

        try? FileManager.default.removeItem(at: baseURL)
    }

    private static func testSSEByteStreamPreservesEmptyLinesForGeminiAndOpenAICompatible() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: config)

        let geminiSSE = """
        data: {"candidates":[{"content":{"parts":[{"text":"Hello "}]}}],"modelVersion":"gemini-2.5-flash"}

        data: {"candidates":[{"content":{"parts":[{"text":"World"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":3,"candidatesTokenCount":2,"totalTokenCount":5}}

        """
        SmokeTranslationURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (response, Data(geminiSSE.utf8))
        }

        let gemini = GeminiLLMProvider(
            baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta")!,
            apiKey: "test-key",
            urlSession: session
        )
        let geminiStream = try await gemini.stream(request: LLMRequest(
            model: "gemini-2.5-flash",
            messages: [LLMMessage(role: .user, content: "hi")],
            stream: true
        ))
        var geminiDeltas: [String] = []
        var geminiCompleted: LLMResponse?
        for try await event in geminiStream {
            switch event {
            case .reasoningDelta:
                break
            case .textDelta(let delta):
                geminiDeltas.append(delta)
            case .completed(let response):
                geminiCompleted = response
            }
        }
        try expect(geminiDeltas == ["Hello ", "World"], "Gemini stream should yield each SSE event incrementally")
        try expect(geminiCompleted?.content == "Hello World", "Gemini completed content should match accumulated deltas")

        let deepSeekSSE = """
        data: {"id":"ds-1","model":"deepseek-chat","choices":[{"index":0,"delta":{"content":"Part 1 "},"finish_reason":null}]}

        data: {"id":"ds-1","model":"deepseek-chat","choices":[{"index":0,"delta":{"content":"Part 2"},"finish_reason":"stop"}],"usage":{"prompt_tokens":4,"completion_tokens":2,"total_tokens":6}}

        data: [DONE]

        """
        SmokeTranslationURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (response, Data(deepSeekSSE.utf8))
        }

        let deepSeek = DeepSeekLLMProvider(
            baseURL: URL(string: "https://api.deepseek.com")!,
            apiKey: "test-key",
            urlSession: session
        )
        let dsStream = try await deepSeek.stream(request: LLMRequest(
            model: "deepseek-chat",
            messages: [LLMMessage(role: .user, content: "hi")],
            stream: true
        ))
        var dsDeltas: [String] = []
        var dsCompleted: LLMResponse?
        for try await event in dsStream {
            switch event {
            case .reasoningDelta:
                break
            case .textDelta(let delta):
                dsDeltas.append(delta)
            case .completed(let response):
                dsCompleted = response
            }
        }
        try expect(dsDeltas == ["Part 1 ", "Part 2"], "DeepSeek stream should yield incremental deltas without buffering until EOF")
        try expect(dsCompleted?.content == "Part 1 Part 2", "DeepSeek completed content should match")
        SmokeTranslationURLProtocol.handler = nil
    }

    private static func testDefaultLLMToolExecutorPreservesToolCallIDForGenericMCP() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let projectRepo = SQLiteProjectRepository(database: database)
        let projectNoteRepo = SQLiteProjectNoteRepository(database: database)
        let projectNoteStorage = LocalProjectNoteStorage(fileStorageService: storage)
        let sourcePrefRepo = SQLiteProjectSourcePreferenceRepository(database: database)
        let textIndexRepo = SQLitePaperTextIndexRepository(database: database)

        let ensureIndex = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: ""),
            indexRepository: textIndexRepo
        )
        let retrieveChunks = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            indexRepository: textIndexRepo,
            ensureIndexUseCase: ensureIndex
        )
        let buildProjectContext = BuildProjectContextUseCase(
            projectRepository: projectRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: ""),
            projectNoteRepository: projectNoteRepo,
            projectNoteStorage: projectNoteStorage,
            sourcePreferenceRepository: sourcePrefRepo
        )
        let executor = DefaultLLMToolExecutor(
            retrievePaperTextChunksUseCase: retrieveChunks,
            buildProjectContextUseCase: buildProjectContext,
            mcpService: SmokeGenericMCPService()
        )
        let context = LLMToolExecutionContext(
            session: ChatSession(id: "s1", paperID: "p1", title: "Test", createdAt: Date(), updatedAt: Date()),
            currentPage: 0,
            projectID: nil,
            contextRefs: []
        )
        let result = try await executor.execute(
            call: LLMToolCall(id: "call_expected_123", name: "custom_mcp_tool", arguments: [:]),
            context: context
        )
        try expect(result.toolCallID == "call_expected_123", "Generic MCP tool result must preserve caller toolCallID")
        try expect(result.content == "mcp-ok", "Generic MCP tool content should pass through")
    }

    private static func testTranslatePaperFullTextUsesSettingsTargetLanguageAndRejectsUnsupportedProviders() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let settingsRepo = SQLiteTranslationSettingsRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)

        let sourcePDF = baseURL.appendingPathComponent("source.pdf")
        try writeTextPDF(to: sourcePDF, lines: ["A simple sentence for testing translation target language."], metadataTitle: nil)
        let importPaper = ImportPaperUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage
        )
        let paper = try await importPaper.execute(sourceURL: sourcePDF)
        let attachmentID = try expectUnwrapped(paper.mainAttachmentID, "Main attachment ID should exist")

        try await settingsRepo.save(TranslationSettings(
            serviceKind: .google,
            targetLanguage: "ja",
            llmProviderKind: .openAI,
            llmBaseURL: nil,
            llmModelName: "",
            llmAPIKeyRef: nil
        ))

        let capturingEngine = SmokeCapturingDocumentTranslationEngine()
        let importSupplementary = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage
        )
        let useCase = TranslatePaperFullTextUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            layoutExtractionService: PDFKitLayoutExtractionService(),
            translationEngine: capturingEngine,
            composer: DefaultTranslatedPDFComposer(),
            importSupplementaryAttachmentUseCase: importSupplementary,
            highFidelityEngine: nil,
            workspace: SystemTranslationWorkspace(),
            translationSettingsRepository: settingsRepo
        )
        _ = try await useCase.execute(paperID: paper.id, attachmentID: attachmentID)
        try expect(capturingEngine.lastTargetLanguage == "ja", "Full-text translation should honor saved targetLanguage")

        let keychain = SmokeKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.translationService, account: "acc-1")
        let microsoftEngineConfig = try BabelDOCPDFTranslationEngine.makeEngineConfiguration(
            settings: TranslationSettings(serviceKind: .microsoft, targetLanguage: "zh-Hans"),
            keychainService: SmokeKeychainService()
        )
        try expect(microsoftEngineConfig.kind == "microsoft" && microsoftEngineConfig.apiKey == nil, "BabelDOC configuration should support keyless Microsoft translation")

        let azureEngineConfig = try BabelDOCPDFTranslationEngine.makeEngineConfiguration(
            settings: TranslationSettings(
                serviceKind: .microsoft,
                targetLanguage: "zh-Hans",
                microsoftEndpointURL: "https://api.translator.azure.cn",
                microsoftRegion: "chinaeast2",
                microsoftAPIKeyRef: "acc-1"
            ),
            keychainService: keychain
        )
        try expect(
            azureEngineConfig.kind == "microsoft"
                && azureEngineConfig.apiKey == "secret"
                && azureEngineConfig.baseURL == "https://api.translator.azure.cn"
                && azureEngineConfig.region == "chinaeast2",
            "BabelDOC configuration should forward optional Azure endpoint/region/key"
        )

        for (providerKind, expectedKind) in [(LLMProviderKind.anthropic, "anthropic"), (LLMProviderKind.gemini, "gemini")] {
            let settings = TranslationSettings(
                serviceKind: .llm,
                targetLanguage: "zh-Hans",
                llmProviderKind: providerKind,
                llmBaseURL: providerKind.defaultBaseURL,
                llmModelName: "some-model",
                llmAPIKeyRef: "acc-1"
            )
            let config = try BabelDOCPDFTranslationEngine.makeEngineConfiguration(settings: settings, keychainService: keychain)
            try expect(config.kind == expectedKind, "BabelDOC configuration should support \(providerKind.rawValue)")
            try expect(config.model == "some-model", "BabelDOC configuration should forward model name")
        }
    }

    private static func testGooglePerBlockTranslationPropagatesCancellation() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: config)
        SmokeTranslationURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (response, Data(#"[[["你好","Hello"]]]"#.utf8))
        }
        defer { SmokeTranslationURLProtocol.handler = nil }

        let engine = GooglePerBlockDocumentTranslationEngine(provider: GoogleTranslationProvider(urlSession: session))
        let task = Task {
            try await engine.translate(texts: ["One", "Two", "Three"], targetLanguage: "zh-Hans")
        }
        task.cancel()
        var cancelled = false
        do {
            _ = try await task.value
        } catch is CancellationError {
            cancelled = true
        }
        try expect(cancelled, "GooglePerBlockDocumentTranslationEngine should propagate CancellationError")
    }

    private static func testBrowserConnectorHTTPRequestRejectsNegativeAndOverflowContentLength() throws {
        let negative = Data("POST /connector/savePaper HTTP/1.1\r\nContent-Length: -5\r\n\r\n{}".utf8)
        let overflow = Data("POST /connector/savePaper HTTP/1.1\r\nContent-Length: 99999999999999999999\r\n\r\n{}".utf8)
        let valid = Data("POST /connector/savePaper HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}".utf8)

        try expect(!LocalBrowserConnectorHTTPServer.isValidHTTPRequestData(negative), "Negative Content-Length must be rejected as invalid")
        try expect(!LocalBrowserConnectorHTTPServer.isValidHTTPRequestData(overflow), "Overflow Content-Length must be rejected as invalid")
        try expect(LocalBrowserConnectorHTTPServer.isValidHTTPRequestData(valid), "Valid HTTP request should pass validation")
    }

    private static func testPDFMetadataBaselineFragmentMergeSortsByMinX() throws {
        let fragments = [
            PDFKitPaperMetadataExtractionService.LayoutLine(text: "Agents", rect: CGRect(x: 200, y: 700, width: 60, height: 18), fontSize: 18),
            PDFKitPaperMetadataExtractionService.LayoutLine(text: "Attention", rect: CGRect(x: 40, y: 700, width: 80, height: 18), fontSize: 18),
            PDFKitPaperMetadataExtractionService.LayoutLine(text: "for", rect: CGRect(x: 130, y: 700, width: 50, height: 18), fontSize: 18)
        ]
        let merged = PDFKitPaperMetadataExtractionService.mergeBaselineFragments(fragments)
        try expect(merged.count == 1, "Same baseline fragments should merge into one row")
        try expect(merged[0].text == "Attention for Agents", "Merged baseline fragments should be ordered left-to-right")
    }

    private static func testNoteImageDataURIEncoderProducesValidDataURI() throws {
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let imageURL = dir.appendingPathComponent("sample.png")
        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7Z0eQAAAAASUVORK5CYII="
        let pngData = try expectUnwrapped(Data(base64Encoded: pngBase64), "Sample PNG data should decode")
        try pngData.write(to: imageURL)

        let uri = try NoteImageDataURIEncoder.encode(fileURL: imageURL)
        try expect(uri.hasPrefix("data:image/png;base64,"), "NoteImageDataURIEncoder should return a png data URI")
    }

    private static func testWave1SchemaKeylessLocalAndSessionManagement() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))

        let tableRows = try database.query(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('paper_annotations', 'embedding_settings');"
        )
        let tableNames: Set<String> = Set(tableRows.compactMap { row in
            if case .text(let value) = row["name"] { return value }
            return nil
        })
        try expect(tableNames.contains("paper_annotations"), "V23 schema should contain paper_annotations table")
        try expect(tableNames.contains("embedding_settings"), "V23 schema should contain embedding_settings table")

        func columnNames(table: String) throws -> Set<String> {
            let rows = try database.query("PRAGMA table_info(\(table));")
            return Set(rows.compactMap { row in
                if case .text(let value) = row["name"] { return value }
                return nil
            })
        }
        let attachmentsCols = try columnNames(table: "attachments")
        let chatMessagesCols = try columnNames(table: "chat_messages")
        let chatSessionsCols = try columnNames(table: "chat_sessions")
        let modelProfilesCols = try columnNames(table: "model_profiles")
        try expect(attachmentsCols.contains("checksum"), "attachments table should contain checksum column")
        try expect(chatMessagesCols.contains("attachments_json"), "chat_messages should contain attachments_json")
        try expect(chatSessionsCols.contains("session_scope"), "chat_sessions should contain session_scope")
        try expect(modelProfilesCols.contains("supports_vision"), "model_profiles should contain supports_vision")

        let profileRepo = SQLiteModelProfileRepository(database: database)
        let keychain = SmokeKeychainService()
        let saveProfile = SaveModelProfileUseCase(repository: profileRepo, keychainService: keychain)
        let saved = try await saveProfile.execute(
            existingID: nil,
            providerKind: .localOpenAI,
            baseURL: "http://127.0.0.1:11434/v1",
            modelName: "qwen2.5:14b",
            apiKey: nil,
            allowsThinking: false,
            isEnabledInChat: true,
            temperature: 0.3,
            maxTokens: 2048,
            supportsVision: true,
            overrideSamplingParameters: true
        )
        try expect(saved.apiKeyRef == nil, "Keyless localOpenAI profile should persist without API key")
        try expect(saved.supportsVision, "ModelProfile should persist supportsVision flag")
        let loadedProfile = try await profileRepo.find(id: saved.id)
        try expect(loadedProfile?.modelName == "qwen2.5:14b", "Saved local profile should round-trip")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: config)
        SmokeTranslationURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (response, Data(#"{"data":[{"id":"qwen2.5:14b"}]}"#.utf8))
        }
        defer { SmokeTranslationURLProtocol.handler = nil }

        let discovery = DefaultLLMModelDiscoveryService(urlSession: session)
        let discovered = try await discovery.listModels(
            providerKind: .localOpenAI,
            baseURL: "http://127.0.0.1:11434/v1",
            apiKey: ""
        )
        try expect(discovered == ["qwen2.5:14b"], "Model discovery should parse OpenAI /models response")

        let paperRepo = SQLitePaperRepository(database: database)
        let chatRepo = SQLiteChatRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "wave1-paper",
            title: "Session Action Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepo.insert(paper)
        let chatSession = ChatSession(
            id: "wave1-session",
            paperID: paper.id,
            title: "Initial Session",
            createdAt: now,
            updatedAt: now
        )
        try await chatRepo.createSession(chatSession)
        let msg1 = ChatMessage(id: "m1", sessionID: chatSession.id, role: .user, content: "First", createdAt: now)
        let msg2 = ChatMessage(id: "m2", sessionID: chatSession.id, role: .assistant, content: "Second", createdAt: now.addingTimeInterval(1))
        try await chatRepo.appendMessage(msg1)
        try await chatRepo.appendMessage(msg2)

        _ = try await RenameChatSessionUseCase(chatRepository: chatRepo).execute(sessionID: chatSession.id, title: "Renamed Session")
        let renamedSession = try await chatRepo.findSession(id: chatSession.id)
        try expect(renamedSession?.title == "Renamed Session", "Session rename should persist")

        try await TruncateChatMessagesUseCase(chatRepository: chatRepo).execute(sessionID: chatSession.id, fromMessageIDInclusive: msg2.id)
        let remainingMessages = try await chatRepo.messages(for: chatSession.id)
        try expect(remainingMessages.map(\.id) == [msg1.id], "Truncate should remove target message inclusively")

        try await DeleteChatSessionUseCase(chatRepository: chatRepo).execute(sessionID: chatSession.id)
        let deletedSession = try await chatRepo.findSession(id: chatSession.id)
        try expect(deletedSession == nil, "DeleteChatSessionUseCase should remove session")
    }

    private static func testWave3DeduplicationCitationsSearchAndExport() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let storage = LocalFileStorageService(baseURL: baseURL)
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let indexRepo = SQLitePaperTextIndexRepository(database: database)
        let noteRepo = SQLitePaperNoteRepository(database: database)
        let paperNoteStorage = LocalPaperNoteStorage(fileStorageService: storage)

        let sourcePDF = baseURL.appendingPathComponent("attention-paper.pdf")
        try writeTextPDF(to: sourcePDF, lines: ["Attention Is All You Need", "Vaswani et al."], metadataTitle: "Attention Is All You Need")

        let importUseCase = ImportPaperUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage
        )
        let imported = try await importUseCase.execute(sourceURL: sourcePDF)
        var duplicateRejected = false
        do {
            _ = try await importUseCase.execute(sourceURL: sourcePDF)
        } catch AppError.validation {
            duplicateRejected = true
        }
        try expect(duplicateRejected, "SHA-256 deduplication should reject importing identical PDF twice")
        let listedPapers = try await paperRepo.list()
        try expect(listedPapers.count == 1, "Duplicate import must not add second paper row")

        var citablePaper = imported
        citablePaper.title = "Attention Is All You Need"
        citablePaper.authors = ["Ashish Vaswani", "Noam Shazeer"]
        citablePaper.year = 2017
        citablePaper.venue = "NeurIPS"
        citablePaper.doi = "10.5555/3295222.3295349"
        citablePaper.readingStatus = .finished

        let bibtex = CitationFormatter.format(citablePaper, format: .bibtex)
        let apa = CitationFormatter.format(citablePaper, format: .apa)
        let gbt = CitationFormatter.format(citablePaper, format: .gbt7714)
        try expect(bibtex.contains("@inproceedings") && bibtex.contains("10.5555/3295222.3295349"), "BibTeX citation should format metadata")
        try expect(apa.contains("(2017)") && apa.contains("Attention Is All You Need"), "APA citation should include year and title")
        try expect(gbt.contains("[J]") && gbt.contains("2017"), "GB/T 7714 citation should include [J] marker")

        let exportUseCase = ExportLibraryUseCase(paperNoteRepository: noteRepo, paperNoteStorage: paperNoteStorage)
        let bibURL = baseURL.appendingPathComponent("library.bib")
        try exportUseCase.exportBibTeX(papers: [citablePaper], to: bibURL)
        let bibContents = try String(contentsOf: bibURL, encoding: .utf8)
        try expect(bibContents.contains("Attention Is All You Need"), "Exported .bib should contain paper title")

        let obsidianDir = baseURL.appendingPathComponent("obsidian-export", isDirectory: true)
        let exportedCount = try await exportUseCase.exportObsidianVault(papers: [citablePaper], to: obsidianDir)
        try expect(exportedCount == 1, "Obsidian vault export should export 1 paper")
        let exportedFiles = try FileManager.default.contentsOfDirectory(at: obsidianDir, includingPropertiesForKeys: nil)
        try expect(exportedFiles.contains(where: { $0.pathExtension == "md" }), "Obsidian export should produce Markdown file")

        let itemFinished = PaperLibraryItem(paper: citablePaper, paperAttachment: nil, supplementaryAttachments: [])
        let unreadPaper = Paper(
            id: "unread-paper",
            title: "Other Paper",
            authors: [],
            year: 2024,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            readingStatus: .unread,
            createdAt: Date(),
            updatedAt: Date()
        )
        let itemUnread = PaperLibraryItem(paper: unreadPaper, paperAttachment: nil, supplementaryAttachments: [])
        let searchUseCase = SearchLibraryUseCase(textIndexRepository: indexRepo)
        let filtered = try await searchUseCase.execute(
            items: [itemUnread, itemFinished],
            criteria: LibraryFilterCriteria(searchQuery: "Attention", readingStatusFilter: .finished)
        )
        let filteredIDs = filtered.items.map { $0.paper.id }
        try expect(filteredIDs == [citablePaper.id], "SearchLibraryUseCase should filter by query and reading status")
    }

    private static func testWave4AnnotationsContextAndReferencePreview() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let storage = LocalFileStorageService(baseURL: baseURL)
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let projectRepo = SQLiteProjectRepository(database: database)
        let projectNoteRepo = SQLiteProjectNoteRepository(database: database)
        let indexRepo = SQLitePaperTextIndexRepository(database: database)
        let annotationRepo = SQLitePaperAnnotationRepository(database: database)
        let projectNoteStorage = LocalProjectNoteStorage(fileStorageService: storage)

        let sourcePDF = baseURL.appendingPathComponent("annotated-paper.pdf")
        try writeTextPDF(to: sourcePDF, lines: ["Figure 1: System architecture overview.", "Body text."], metadataTitle: "Annotated Paper")
        let paper = try await ImportPaperUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage
        ).execute(sourceURL: sourcePDF)
        let attachmentID = try expectUnwrapped(paper.mainAttachmentID, "Imported paper should have main attachment")

        var annotation = PaperAnnotation(
            paperID: paper.id,
            attachmentID: attachmentID,
            kind: .highlight,
            color: .yellow,
            pageIndex: 0,
            rects: [NormalizedPDFRect(x: 0.1, y: 0.7, width: 0.4, height: 0.05)],
            quote: "System architecture overview",
            comment: "Initial comment"
        )
        try await annotationRepo.insert(annotation)
        annotation.comment = "Updated comment"
        try await annotationRepo.update(annotation)
        let secondary = PaperAnnotation(paperID: paper.id, attachmentID: attachmentID, kind: .bookmark, pageIndex: 0)
        try await annotationRepo.insert(secondary)
        try await annotationRepo.delete(id: secondary.id)

        let annotations = try await annotationRepo.list(paperID: paper.id, attachmentID: attachmentID)
        try expect(annotations.count == 1 && annotations[0].comment == "Updated comment", "Annotation CRUD should update and delete cleanly")

        let now = Date()
        let session = ChatSession(id: "anno-session", paperID: paper.id, title: "Annotations", createdAt: now, updatedAt: now)
        let userMessage = ChatMessage(id: "anno-msg", sessionID: session.id, role: .user, content: "Summarize my highlights", createdAt: now)
        let projectContext = BuildProjectContextUseCase(
            projectRepository: projectRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: "System architecture overview"),
            projectNoteRepository: projectNoteRepo,
            projectNoteStorage: projectNoteStorage
        )
        let builder = DefaultContextBuilder(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: "System architecture overview"),
            buildProjectContextUseCase: projectContext,
            paperAnnotationRepository: annotationRepo
        )
        let built = try await builder.buildContext(request: ContextBuildRequest(
            session: session,
            userMessage: userMessage,
            recentMessages: [],
            contextRefs: [],
            currentPage: 0,
            projectID: nil,
            modelProfile: nil,
            automaticContextEnabled: true
        ))
        let compositionEntries = built.composition?.entries ?? []
        let hasAnnotationSource = compositionEntries.contains { entry in
            entry.sourceType == .paperAnnotations && entry.decision == .included
        }
        try expect(hasAnnotationSource, "DefaultContextBuilder should include .paperAnnotations when annotations exist")

        let ensureIndex = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: "Figure 1: System architecture overview."),
            pageTextExtractionService: SmokePDFPageTextExtractionService(pages: [
                PaperTextPage(pageIndex: 0, text: "Figure 1: System architecture overview.")
            ]),
            indexRepository: indexRepo
        )
        _ = try await ensureIndex.execute(paper: paper)

        let previewService = DefaultPDFReferencePreviewService(textIndexRepository: indexRepo)
        let preview = await previewService.resolvePreview(for: "See Figure 1", paperID: paper.id, attachmentID: attachmentID)
        try expect(preview?.snippet.contains("System architecture overview") == true, "Reference preview should resolve Figure caption snippet")
    }

    private static func testWave5MultimodalEmbeddingRRFAndStreamingSkillNote() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let storage = LocalFileStorageService(baseURL: baseURL)
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let projectRepo = SQLiteProjectRepository(database: database)
        let projectNoteRepo = SQLiteProjectNoteRepository(database: database)
        let noteRepo = SQLitePaperNoteRepository(database: database)
        let paperNoteStorage = LocalPaperNoteStorage(fileStorageService: storage)
        let projectNoteStorage = LocalProjectNoteStorage(fileStorageService: storage)
        let skillRepo = SQLiteSkillRepository(database: database)
        let embeddingSettingsRepo = SQLiteEmbeddingSettingsRepository(database: database)
        let keychain = SmokeKeychainService()

        let pdfURL = baseURL.appendingPathComponent("visual-sample.pdf")
        try writeTextPDF(to: pdfURL, lines: ["Multimodal diagram sample text"], metadataTitle: "Visual Sample")
        let paper = try await ImportPaperUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage
        ).execute(sourceURL: pdfURL)

        let visualProvider = DefaultVisualContextProvider(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage
        )
        let asset = try await visualProvider.renderPDFRegion(
            paperID: paper.id,
            attachmentID: paper.mainAttachmentID,
            pageIndex: 0,
            normalizedRect: NormalizedPDFRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        )
        let renderedData = try Data(contentsOf: URL(fileURLWithPath: asset.filePath))
        try expect(!renderedData.isEmpty && asset.mimeType == "image/png", "Region crop should render non-empty PNG")
        await visualProvider.release(asset: asset)

        let imageAttachmentUseCase = ChatImageAttachmentUseCase(fileStorageService: storage)
        let chatImage = try imageAttachmentUseCase.saveImage(data: renderedData, paperID: paper.id, caption: "第 1 页选区")
        try expect(!chatImage.relativePath.hasPrefix("/"), "Chat image attachment path should remain relative")
        let resolvedImageURL = try expectUnwrapped(imageAttachmentUseCase.resolveURL(relativePath: chatImage.relativePath), "Saved chat image URL should resolve")
        let loadedImageData = try Data(contentsOf: resolvedImageURL)
        try expect(loadedImageData == renderedData, "Resolved image file contents should match original bytes")

        try await embeddingSettingsRepo.save(EmbeddingSettings(
            providerKind: .openAICompatible,
            baseURL: "https://api.openai.com/v1",
            modelName: "text-embedding-3-small",
            apiKeyRef: nil,
            updatedAt: Date()
        ))
        let loadedSettings = try await embeddingSettingsRepo.load()
        try expect(loadedSettings.providerKind == .openAICompatible, "EmbeddingSettings should persist providerKind")

        let embeddingProvider = ConfigurableTextEmbeddingProvider(
            settingsRepository: embeddingSettingsRepo,
            keychainService: keychain
        )
        let vectors = try await embeddingProvider.embeddings(for: ["attention mechanism"])
        try expect(vectors.count == 1 && !vectors[0].values.isEmpty, "ConfigurableTextEmbeddingProvider should fall back locally when API key is missing")

        let rrfBoth = RetrievePaperTextChunksUseCase.reciprocalRankFusion(ftsRank: 0, vectorRank: 1)
        let rrfSingle = RetrievePaperTextChunksUseCase.reciprocalRankFusion(ftsRank: nil, vectorRank: 5)
        try expect(rrfBoth > rrfSingle, "RRF score should reward chunks appearing in both FTS and vector results")
        let expandedTerms = RetrievePaperTextChunksUseCase.bilingualExpandedTerms(for: "消融实验与架构")
        try expect(expandedTerms.contains("ablation") && expandedTerms.contains("architecture"), "Bilingual query expansion should include English equivalents")

        let now = Date()
        let skill = Skill(
            id: "wave5-skill",
            name: "核心提炼",
            description: "提炼论文核心贡献",
            systemPrompt: "用结构化 Markdown 总结论文核心贡献。",
            createdAt: now,
            updatedAt: now
        )
        try await skillRepo.save(skill)
        let projectContext = BuildProjectContextUseCase(
            projectRepository: projectRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: "Multimodal diagram sample text"),
            projectNoteRepository: projectNoteRepo,
            projectNoteStorage: projectNoteStorage
        )
        let contextBuilder = DefaultContextBuilder(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: "Multimodal diagram sample text"),
            buildProjectContextUseCase: projectContext,
            skillRepository: skillRepo
        )
        let noteUseCase = GeneratePaperNoteWithSkillUseCase(
            paperRepository: paperRepo,
            paperNoteRepository: noteRepo,
            paperNoteStorage: paperNoteStorage,
            skillRepository: skillRepo,
            contextBuilder: contextBuilder,
            llmGateway: SmokeStreamingNoteGateway()
        )
        let streamCollector = SmokeChunkCollector()
        let generated = try await noteUseCase.executeStreaming(
            paperID: paper.id,
            skillID: skill.id,
            currentPage: 0,
            projectID: nil,
            modelProfileID: nil,
            thinkingEnabled: false
        ) { chunk in
            streamCollector.append(chunk)
        }
        try expect(streamCollector.count == 2 && streamCollector.last == "# 笔记\n\n核心结论", "Streaming skill note should emit accumulated snapshots")
        try expect(generated.content == "# 笔记\n\n核心结论", "Generated note content should match streamed completion")
        let persistedNotes = try await noteRepo.list(paperID: paper.id)
        try expect(persistedNotes.count == 1, "Generated note should be persisted to repository")
    }

    private static func testWave6ProjectChatTranslationMCPAndConnector() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let projectRepo = SQLiteProjectRepository(database: database)
        let chatRepo = SQLiteChatRepository(database: database)
        let now = Date()

        let paper = Paper(
            id: "wave6-main-paper",
            title: "Project Chat Main Paper",
            authors: [],
            year: 2025,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepo.insert(paper)
        let project = ResearchProject(
            id: "wave6-project",
            name: "Multi-Paper Synthesis",
            description: nil,
            mainPaperID: paper.id,
            createdAt: now,
            updatedAt: now
        )
        try await projectRepo.insert(project)

        let loadChat = LoadChatUseCase(chatRepository: chatRepo)
        let loadedProjectChat = try await loadChat.executeForProject(projectID: project.id, projectName: project.name)
        try expect(loadedProjectChat.session.sessionScope == .project, "Project chat should have .project sessionScope")
        try expect(loadedProjectChat.session.paperID.isEmpty, "Project chat should store empty paperID")
        try expect(loadedProjectChat.session.projectID == project.id, "Project chat should link projectID")

        let projectSessions = try await ListChatSessionsUseCase(chatRepository: chatRepo).executeForProject(projectID: project.id)
        try expect(projectSessions.map(\.id) == [loadedProjectChat.session.id], "ListChatSessionsUseCase should return project sessions")

        let legacyJSON = Data(#"{"serviceKind":"google","targetLanguage":"zh-Hans","llmProviderKind":"openAI","llmModelName":"gpt-4o-mini"}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(TranslationSettings.self, from: legacyJSON)
        try expect(legacyDecoded.glossary.isEmpty && legacyDecoded.enableOCRFallback, "Legacy TranslationSettings JSON should default glossary=[] and enableOCRFallback=true")

        var withGlossary = legacyDecoded
        withGlossary.glossary = [TranslationGlossaryEntry(sourceTerm: "Attention", targetTerm: "注意力机制")]
        withGlossary.enableOCRFallback = false
        let roundTrip = try JSONDecoder().decode(TranslationSettings.self, from: try JSONEncoder().encode(withGlossary))
        try expect(roundTrip.glossary.count == 1 && roundTrip.glossary[0].targetTerm == "注意力机制" && !roundTrip.enableOCRFallback, "TranslationSettings glossary and OCR flag should round-trip")

        let parsedPages = try TranslatePaperFullTextUseCase.parsePageIndices("1-3, 5")
        try expect(parsedPages == Set([0, 1, 2, 4]), "Page range parser should convert 1-based ranges into 0-based indices")
        for invalidRange in ["5-2", "abc"] {
            var didThrow = false
            do {
                _ = try TranslatePaperFullTextUseCase.parsePageIndices(invalidRange)
            } catch {
                didThrow = true
            }
            try expect(didThrow, "Invalid page range \(invalidRange) should throw validation error")
        }

        let localEngineConfig = try BabelDOCPDFTranslationEngine.makeEngineConfiguration(
            settings: TranslationSettings(
                serviceKind: .llm,
                targetLanguage: "zh-Hans",
                llmProviderKind: .localOpenAI,
                llmBaseURL: "http://127.0.0.1:11434/v1",
                llmModelName: "qwen2.5:14b",
                llmAPIKeyRef: nil
            ),
            keychainService: SmokeKeychainService()
        )
        try expect(localEngineConfig.kind == "openai" && localEngineConfig.apiKey == "local-no-key", "BabelDOC should support keyless localOpenAI")

        let validHTTPServer = MCPServer(
            id: "mcp-http-1",
            name: "Remote MCP",
            transportType: .streamableHTTP,
            url: "https://example.com/mcp",
            isEnabled: true,
            createdAt: now,
            updatedAt: now
        )
        let validatedURL = try MCPServerSecurityPolicy.validatedEndpointURL(for: validHTTPServer)
        try expect(validatedURL.absoluteString == "https://example.com/mcp", "Streamable HTTP validator should accept https URLs")

        for badURL in ["ftp://example.com/mcp", "https://example.com/mcp;rm -rf"] {
            let badServer = MCPServer(
                id: "mcp-bad",
                name: "Bad MCP",
                transportType: .streamableHTTP,
                url: badURL,
                isEnabled: true,
                createdAt: now,
                updatedAt: now
            )
            var rejected = false
            do {
                _ = try MCPServerSecurityPolicy.validatedEndpointURL(for: badServer)
            } catch {
                rejected = true
            }
            try expect(rejected, "Streamable HTTP validator should reject \(badURL)")
        }

        let jsonResult = try MCPClient.extractJSONRPCResult(
            from: Data(#"{"jsonrpc":"2.0","id":1,"result":{"ok":true}}"#.utf8),
            contentType: "application/json",
            expectedRequestID: 1
        )
        try expect(jsonResult.objectValue?["ok"]?.boolValue == true, "MCPClient should decode JSON-RPC JSON response")

        let ssePayload = "event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"tools\":[]}}\n\n"
        let sseResult = try MCPClient.extractJSONRPCResult(
            from: Data(ssePayload.utf8),
            contentType: "text/event-stream",
            expectedRequestID: 2
        )
        try expect(sseResult.objectValue?["tools"]?.arrayValue?.isEmpty == true, "MCPClient should decode JSON-RPC text/event-stream response")

        let validatedPort = try LocalBrowserConnectorHTTPServer.validatePort(23199)
        try expect(validatedPort == 23199, "Browser connector validator should accept port 23199")
        for invalidPort in [80, 70000] {
            var rejectedPort = false
            do {
                _ = try LocalBrowserConnectorHTTPServer.validatePort(invalidPort)
            } catch {
                rejectedPort = true
            }
            try expect(rejectedPort, "Browser connector validator should reject port \(invalidPort)")
        }

        let suiteName = "PaperReaderSmoke-\(UUID().uuidString)"
        let tempDefaults = try expectUnwrapped(UserDefaults(suiteName: suiteName), "Should create temporary UserDefaults suite")
        defer { tempDefaults.removePersistentDomain(forName: suiteName) }
        LocalBrowserConnectorHTTPServer.savePort(23199, userDefaults: tempDefaults)
        try expect(LocalBrowserConnectorHTTPServer.loadSavedPort(userDefaults: tempDefaults) == 23199, "Browser connector should persist and reload saved port")
    }

    private static func testFullAuditBugFixRegressions() async throws {
        // 1. Anthropic streaming tool_use (empty input + partial_json) + signature_delta, & MiniMax repeated single-char delta
        let urlConfig = URLSessionConfiguration.ephemeral
        urlConfig.protocolClasses = [SmokeTranslationURLProtocol.self]
        let urlSession = URLSession(configuration: urlConfig)
        defer { SmokeTranslationURLProtocol.handler = nil }

        let anthropicSSE = """
        event: message_start
        data: {"type":"message_start","message":{"id":"msg-reg","model":"claude-sonnet"}}

        event: content_block_start
        data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Let me check."}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig_part_1"}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"_part_2"}}

        event: content_block_stop
        data: {"type":"content_block_stop","index":0}

        event: content_block_start
        data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"call_reg_1","name":"search_paper_text","input":{}}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"query\\":\\"atten"}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"tion\\"}"}}

        event: content_block_stop
        data: {"type":"content_block_stop","index":1}

        event: message_delta
        data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":12}}

        event: message_stop
        data: {"type":"message_stop"}

        """
        SmokeTranslationURLProtocol.handler = { request in
            try expect(request.value(forHTTPHeaderField: "x-api-key") == nil, "Anthropic provider should omit blank x-api-key header")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (response, Data(anthropicSSE.utf8))
        }

        let anthropic = AnthropicLLMProvider(
            baseURL: URL(string: "https://127.0.0.1:9443")!,
            apiKey: "",
            urlSession: urlSession
        )
        let anthropicStream = try await anthropic.stream(request: LLMRequest(
            model: "claude-sonnet",
            messages: [LLMMessage(role: .user, content: "search attention")],
            stream: true
        ))
        var anthropicCompleted: LLMResponse?
        for try await event in anthropicStream {
            if case .completed(let resp) = event {
                anthropicCompleted = resp
            }
        }
        try expect(
            anthropicCompleted?.toolCalls.first?.arguments["query"]?.stringValue == "attention",
            "Anthropic streamed tool_use should decode partial_json instead of letting empty initial input mask arguments"
        )
        let anthropicBlocks = anthropicCompleted?.providerPayloads.values.flatMap { $0 } ?? []
        let anthropicPayloadJSON = try JSONEncoder().encode(anthropicBlocks)
        let anthropicPayloadText = String(data: anthropicPayloadJSON, encoding: .utf8) ?? ""
        try expect(
            anthropicPayloadText.contains("sig_part_1_part_2"),
            "Anthropic signature_delta chunks should be accumulated into thinking signature"
        )

        let minimaxSSE = """
        data: {"id":"mm-1","model":"MiniMax-M2.5","choices":[{"index":0,"delta":{"content":"*"}}]}

        data: {"id":"mm-1","model":"MiniMax-M2.5","choices":[{"index":0,"delta":{"content":"*"}}]}

        data: {"id":"mm-1","model":"MiniMax-M2.5","choices":[{"index":0,"finish_reason":"stop"}]}

        data: [DONE]

        """
        SmokeTranslationURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (response, Data(minimaxSSE.utf8))
        }
        let minimax = MiniMaxLLMProvider(
            baseURL: URL(string: "https://api.minimaxi.com/v1")!,
            apiKey: "mm-key",
            urlSession: urlSession
        )
        let mmStream = try await minimax.stream(request: LLMRequest(
            model: "MiniMax-M2.5",
            messages: [LLMMessage(role: .user, content: "hi")],
            stream: true
        ))
        var mmCompleted: LLMResponse?
        for try await event in mmStream {
            if case .completed(let resp) = event {
                mmCompleted = resp
            }
        }
        try expect(
            mmCompleted?.content == "**",
            "MiniMax should not treat repeated single-character delta '*' as snapshot prefix"
        )

        // 2. PreferredLLMTranslationProvider + ModelProfileTranslationProvider glossary forwarding
        let transSettingsRepo = SmokeTranslationSettingsRepository(
            settings: TranslationSettings(
                serviceKind: .llm,
                targetLanguage: "zh-Hans",
                llmProviderKind: .localOpenAI,
                llmBaseURL: "http://127.0.0.1:11434/v1",
                llmModelName: "",
                glossary: [TranslationGlossaryEntry(sourceTerm: "Transformer", targetTerm: "变换器")]
            )
        )
        let now = Date()
        let modelProfile = ModelProfile(
            id: "prof-trans-fallback",
            displayName: "Local OpenAI",
            providerKind: .localOpenAI,
            baseURL: "http://127.0.0.1:11434/v1",
            modelName: "qwen2.5",
            apiKeyRef: nil,
            temperature: nil,
            maxTokens: nil,
            isDefault: true,
            createdAt: now,
            updatedAt: now
        )
        let modelRepo = SmokeModelProfileRepository(profiles: [modelProfile])
        let keychain = SmokeKeychainService()
        var capturedTranslationRequest = ""
        SmokeTranslationURLProtocol.handler = { request in
            capturedTranslationRequest = String(data: try requestBodyData(from: request), encoding: .utf8) ?? ""
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            let payload = Data(#"{"choices":[{"message":{"content":"{\"detectedSourceLanguage\":\"en\",\"translatedText\":\"变换器模型\"}"}}]}"#.utf8)
            return (response, payload)
        }
        let fallbackProvider = ModelProfileTranslationProvider(
            modelProfileRepository: modelRepo,
            keychainService: keychain,
            translationSettingsRepository: transSettingsRepo,
            urlSession: urlSession
        )
        let dedicatedStub = SmokeStaticTranslationProvider(label: "dedicated-route")
        let preferredTranslator = PreferredLLMTranslationProvider(
            settingsRepository: transSettingsRepo,
            dedicatedProvider: dedicatedStub,
            fallbackProvider: fallbackProvider
        )
        let fallbackResult = try await preferredTranslator.translate(
            request: TranslationRequest(text: "Transformer architecture", targetLanguage: "zh-Hans")
        )
        try expect(fallbackResult.translatedText == "变换器模型", "Empty dedicated llmModelName should route through fallback ModelProfileTranslationProvider")
        try expect(
            capturedTranslationRequest.contains("Transformer") && capturedTranslationRequest.contains("变换器"),
            "ModelProfileTranslationProvider fallback should inject saved glossary terms"
        )
        transSettingsRepo.settings.llmModelName = "dedicated-model"
        let dedicatedResult = try await preferredTranslator.translate(
            request: TranslationRequest(text: "Transformer architecture", targetLanguage: "zh-Hans")
        )
        try expect(dedicatedResult.translatedText == "dedicated-route", "Non-empty llmModelName should route through dedicated translation provider")
        SmokeTranslationURLProtocol.handler = nil

        // 3. MicrosoftTranslationProvider Azure /translate suffix handling
        let azureURL = try MicrosoftTranslationProvider.makeAzureTranslateURL(
            baseEndpoint: "https://api.cognitive.microsofttranslator.com/translate",
            fromLanguage: "en",
            toLanguage: "zh-Hans"
        )
        try expect(azureURL.path == "/translate", "Azure endpoint ending with /translate should stay /translate instead of /translate/translate")

        // 4. TextEmbedding.cosineSimilarity dimension guard & ConfigurableTextEmbeddingProvider identity
        try expect(
            TextEmbedding(values: [1, 0]).cosineSimilarity(to: TextEmbedding(values: [1, 0, 0])) == 0,
            "Mismatched embedding dimensions must return 0 similarity"
        )
        try expect(
            TextEmbedding(values: []).cosineSimilarity(to: TextEmbedding(values: [])) == 0,
            "Empty embeddings must return 0 similarity"
        )

        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let embeddingSettingsRepo = SQLiteEmbeddingSettingsRepository(database: database)
        try await embeddingSettingsRepo.save(EmbeddingSettings(
            id: "default",
            providerKind: .openAICompatible,
            baseURL: "http://127.0.0.1:1/v1",
            modelName: "text-embedding-3-small",
            dimensions: 64,
            updatedAt: Date()
        ))
        let configurableEmbedder = ConfigurableTextEmbeddingProvider(
            settingsRepository: embeddingSettingsRepo,
            keychainService: keychain,
            urlSession: urlSession
        )
        let activeIdent = await configurableEmbedder.activeIdentity()
        try expect(
            activeIdent.modelID == "text-embedding-3-small" && activeIdent.version.contains("-d64"),
            "ConfigurableTextEmbeddingProvider.activeIdentity() should include modelName and dimensions in version"
        )
        let fallbackEmbedBatch = try await configurableEmbedder.embeddingsWithIdentity(for: ["hello world"])
        try expect(
            fallbackEmbedBatch.identity.providerID == "local-hashing",
            "Failed remote embedding fallback should report local-hashing identity instead of remote identity"
        )

        // 5 & 6 & 7 & 8. Supplementary exclusion, pre-prefix project limit, tool executor project scope, SQLite repos
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let projectRepo = SQLiteProjectRepository(database: database)
        let projectNoteRepo = SQLiteProjectNoteRepository(database: database)
        let sourcePrefRepo = SQLiteProjectSourcePreferenceRepository(database: database)
        let indexRepo = SQLitePaperTextIndexRepository(database: database)
        let chatRepo = SQLiteChatRepository(database: database)
        let chatMemoryRepo = SQLiteChatMemoryRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let projectNoteStorage = LocalProjectNoteStorage(fileStorageService: storage)

        let mainPDFURL = baseURL.appendingPathComponent("main-paper.pdf")
        let rel1PDFURL = baseURL.appendingPathComponent("rel1-paper.pdf")
        let rel2PDFURL = baseURL.appendingPathComponent("rel2-paper.pdf")
        try writeTextPDF(to: mainPDFURL, lines: ["Main paper body content about transformers."], metadataTitle: "Main Paper")
        try writeTextPDF(to: rel1PDFURL, lines: ["Related one excluded content."], metadataTitle: "Related One")
        try writeTextPDF(to: rel2PDFURL, lines: ["Related two retained content."], metadataTitle: "Related Two")

        let importPaperUseCase = ImportPaperUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage
        )
        let importSuppUseCase = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage
        )
        var mainPaper = try await importPaperUseCase.execute(sourceURL: mainPDFURL)
        mainPaper.readingStatus = .reading
        mainPaper.lastOpenedAt = Date(timeIntervalSince1970: 1_700_000_000)
        try await paperRepo.update(mainPaper)

        let rel1 = try await importPaperUseCase.execute(sourceURL: rel1PDFURL)
        let rel2 = try await importPaperUseCase.execute(sourceURL: rel2PDFURL)
        let suppURL = baseURL.appendingPathComponent("appendix.pdf")
        try writeTextPDF(to: suppURL, lines: ["Appendix supplementary text."], metadataTitle: "Appendix")
        let suppAtt = try await importSuppUseCase.execute(paperID: mainPaper.id, sourceURL: suppURL)

        let regProject = ResearchProject(
            id: "reg-proj-1",
            name: "Regression Project",
            description: nil,
            mainPaperID: mainPaper.id,
            createdAt: now,
            updatedAt: now
        )
        try await projectRepo.insert(regProject)
        try await projectRepo.addPaper(projectID: regProject.id, paperID: mainPaper.id, role: .main, orderIndex: 0)
        try await projectRepo.addPaper(projectID: regProject.id, paperID: rel1.id, role: .related, orderIndex: 1)
        try await projectRepo.addPaper(projectID: regProject.id, paperID: rel2.id, role: .related, orderIndex: 2)

        // Exclude ONLY supplementary attachment on mainPaper, and exclude rel1's main paper PDF
        try await sourcePrefRepo.setSourceExcluded(
            projectID: regProject.id,
            paperID: mainPaper.id,
            attachmentID: suppAtt.id,
            sourceKind: .supplementaryPDF,
            isExcluded: true
        )
        try await sourcePrefRepo.setSourceExcluded(
            projectID: regProject.id,
            paperID: rel1.id,
            attachmentID: rel1.mainAttachmentID ?? "rel1-att",
            sourceKind: .paperPDF,
            isExcluded: true
        )

        let buildProjectContext = BuildProjectContextUseCase(
            projectRepository: projectRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: "Project extracted paper text"),
            projectNoteRepository: projectNoteRepo,
            projectNoteStorage: projectNoteStorage,
            sourcePreferenceRepository: sourcePrefRepo
        )
        let snapshot = try await buildProjectContext.execute(
            projectID: regProject.id,
            currentPaperID: nil,
            maxRelatedPapers: 1
        )
        try expect(snapshot.mainPaper?.paper.id == mainPaper.id, "Excluding a supplementary attachment must not exclude the main paper PDF")
        let relatedIDs = snapshot.relatedPapers.map { $0.paper.id }
        try expect(
            relatedIDs == [rel2.id],
            "Related papers must be filtered by excluded .paperPDF sources BEFORE applying maxRelatedPapers prefix"
        )

        let projectSession = ChatSession(
            id: "reg-proj-chat",
            paperID: "",
            projectID: regProject.id,
            sessionScope: .project,
            title: "Project Session",
            createdAt: now,
            updatedAt: now
        )
        try await chatRepo.createSession(projectSession)

        // Ensure SQLiteProjectRepository preserves readingStatus & lastOpenedAt
        let fetchedProjPapers = try await projectRepo.papers(projectID: regProject.id)
        let fetchedMain = try expectUnwrapped(fetchedProjPapers.first(where: { $0.id == mainPaper.id }), "Project should include mainPaper")
        try expect(
            fetchedMain.readingStatus == .reading && fetchedMain.lastOpenedAt != nil,
            "SQLiteProjectRepository.papers(projectID:) must map readingStatus and lastOpenedAt"
        )

        // DefaultLLMToolExecutor project scope checks
        let ensureText = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: "Main paper body content about transformers."),
            pageTextExtractionService: SmokePDFPageTextExtractionService(pages: [
                PaperTextPage(pageIndex: 0, text: "Main paper body content about transformers.")
            ]),
            indexRepository: indexRepo
        )
        let ensureRAG = EnsurePaperRAGIndexUseCase(
            ensureTextIndexUseCase: ensureText,
            indexRepository: indexRepo,
            embeddingProvider: LocalHashingTextEmbeddingProvider()
        )
        _ = try await ensureRAG.execute(paper: mainPaper)
        let retrieveUseCase = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            indexRepository: indexRepo,
            ensureIndexUseCase: ensureText,
            embeddingProvider: LocalHashingTextEmbeddingProvider(),
            embeddingCache: InMemoryTextEmbeddingCache()
        )
        let toolExecutor = DefaultLLMToolExecutor(
            retrievePaperTextChunksUseCase: retrieveUseCase,
            buildProjectContextUseCase: buildProjectContext,
            mcpService: SmokeGenericMCPService(),
            visualContextProvider: SmokeThrowingVisualContextProvider()
        )
        let projectToolContext = LLMToolExecutionContext(
            session: projectSession,
            currentPage: 0,
            projectID: regProject.id,
            contextRefs: []
        )
        let projectSearchResult = try await toolExecutor.execute(
            call: LLMToolCall(id: "t1", name: "search_paper_text", arguments: [
                "query": .string("transformers"),
                "scope": .string("current")
            ]),
            context: projectToolContext
        )
        try expect(!projectSearchResult.isError, "search_paper_text with scope=current in project chat should map cleanly to project scope")

        let projectVisualResult = try await toolExecutor.execute(
            call: LLMToolCall(id: "t2", name: "analyze_current_visual", arguments: [
                "question": .string("What is in Figure 1?")
            ]),
            context: projectToolContext
        )
        try expect(projectVisualResult.isError, "analyze_current_visual in project chat without active paperID should return structured error instead of querying empty paperID")

        // SQLiteChatRepository.deleteMessages clears stale summary
        let msg1 = ChatMessage(id: "reg-m1", sessionID: projectSession.id, role: .user, content: "Q1", createdAt: now)
        let msg2 = ChatMessage(id: "reg-m2", sessionID: projectSession.id, role: .assistant, content: "A1", createdAt: now.addingTimeInterval(1))
        try await chatRepo.appendMessage(msg1)
        try await chatRepo.appendMessage(msg2)
        try await chatMemoryRepo.upsertSessionSummary(ChatSessionSummary(
            id: "reg-sum-1",
            sessionID: projectSession.id,
            summary: "Stale summary",
            summarizedMessageCount: 2,
            lastSummarizedMessageID: msg2.id,
            createdAt: now,
            updatedAt: now
        ))
        try await chatRepo.deleteMessages(sessionID: projectSession.id, fromMessageIDInclusive: msg2.id)
        let summaryAfterTruncate = try await chatMemoryRepo.sessionSummary(sessionID: projectSession.id)
        try expect(
            summaryAfterTruncate == nil,
            "SQLiteChatRepository.deleteMessages should delete stale chat_session_summaries"
        )

        // SQLiteProjectRepository.delete removes orphan project-scoped chat_sessions
        try await projectRepo.delete(id: regProject.id)
        let sessionAfterProjectDelete = try await chatRepo.findSession(id: projectSession.id)
        try expect(
            sessionAfterProjectDelete == nil,
            "Deleting project should also delete project-scoped chat_sessions"
        )

        // 9. SaveModelProfileUseCase clearing contextWindowTokens when overrideSamplingParameters = true
        let sqliteModelRepo = SQLiteModelProfileRepository(database: database)
        let saveModelUseCase = SaveModelProfileUseCase(repository: sqliteModelRepo, keychainService: keychain)
        let createdProfile = try await saveModelUseCase.execute(
            existingID: nil,
            providerKind: .localOpenAI,
            baseURL: "http://127.0.0.1:11434/v1",
            modelName: "qwen-test",
            apiKey: nil,
            contextWindowTokens: 32_000,
            allowsThinking: false,
            isEnabledInChat: true
        )
        try expect(createdProfile.contextWindowTokens == 32_000, "ModelProfile should save contextWindowTokens")
        let clearedProfile = try await saveModelUseCase.execute(
            existingID: createdProfile.id,
            providerKind: .localOpenAI,
            baseURL: "http://127.0.0.1:11434/v1",
            modelName: "qwen-test",
            apiKey: nil,
            contextWindowTokens: nil,
            allowsThinking: false,
            isEnabledInChat: true,
            overrideSamplingParameters: true
        )
        try expect(
            clearedProfile.contextWindowTokens == nil,
            "SaveModelProfileUseCase should clear contextWindowTokens to nil when overrideSamplingParameters == true"
        )

        // 10. SaveMCPServerUseCase validates BEFORE mutating Keychain
        let mcpRepo = SQLiteMCPServerRepository(database: database)
        let mcpKeychain = SmokeKeychainService()
        let saveMCP = SaveMCPServerUseCase(repository: mcpRepo, mcpService: SmokeGenericMCPService(), keychainService: mcpKeychain)
        let badServerID = "reg-bad-mcp"
        var mcpRejected = false
        do {
            _ = try await saveMCP.execute(
                id: badServerID,
                name: "Bad MCP",
                transportType: .streamableHTTP,
                command: nil,
                arguments: nil,
                url: "ftp://invalid.example/mcp",
                preferredToolName: nil,
                environmentSecrets: ["SECRET_TOKEN": "must-not-be-saved"],
                isEnabled: true
            )
        } catch {
            mcpRejected = true
        }
        try expect(mcpRejected, "SaveMCPServerUseCase should reject invalid URL")
        try expect(
            (try? mcpKeychain.readSecret(service: KeychainConstants.mcpEnvironmentService, account: "mcp.\(badServerID).env.SECRET_TOKEN")) == nil,
            "SaveMCPServerUseCase must not write environment secrets to Keychain when validation fails"
        )

        // 11. MathFormulaRenderer LatexInlineConverter fixes
        try expect(
            LatexInlineConverter.convertExpression(#"\dot{x}"#) == "x\u{0307}",
            "\\dot{x} should render combining dot above (\\u{0307})"
        )
        try expect(
            LatexInlineConverter.convertExpression(#"\sqrt[3]{8} + \sqrt{9}"#) == "³√(8) + √(9)",
            "\\sqrt[3]{8} + \\sqrt{9} should format n-th root and keep scanning"
        )
        try expect(
            LatexInlineConverter.convertExpression(#"\textbf{a} \text{b}"#) == "a b",
            "\\textbf and \\text should render plain wrapped content"
        )
        try expect(
            LatexInlineConverter.convertExpression(#"\textunknown{a} \text{b}"#).hasSuffix(" b"),
            "replaceSimpleCommand should continue scanning past longer command names like \\textunknown"
        )
        try expect(
            LatexInlineConverter.formatMarkdownPreservingLinksAndCode("It costs $100 and saves $50.") == "It costs $100 and saves $50.",
            "Currency values like $100 ... $50 must not be treated as inline LaTeX"
        )
        try expect(
            LatexInlineConverter.formatMarkdownPreservingLinksAndCode(#"Costs $100, and $\alpha + \beta$"#) == "Costs $100, and α + β",
            "Currency dollar followed later by real inline math should still convert real math"
        )

        // 12. CitationFormatter citeKey & formatGBT7714
        let arabicDigitPaper = Paper(
            id: "cit-1",
            title: "Paper ٣ Test",
            authors: ["Alice"],
            year: 2024,
            venue: "Nature",
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        let key = CitationFormatter.citeKey(for: arabicDigitPaper)
        try expect(!key.contains("\u{0663}"), "citeKey should exclude non-ASCII digits")

        let noYearPaper = Paper(
            id: "cit-2",
            title: "No Year Paper",
            authors: ["Alice"],
            year: nil,
            venue: "Nature",
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        let gbtWithVenueNoYear = CitationFormatter.format(noYearPaper, format: .gbt7714)
        try expect(
            !gbtWithVenueNoYear.contains(",.") && gbtWithVenueNoYear.hasSuffix("Nature."),
            "GB/T 7714 without year should end cleanly with 'Venue.' without ',.'"
        )

        let minimalPaper = Paper(
            id: "cit-3",
            title: "Minimal Paper",
            authors: ["Alice"],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        let gbtMinimal = CitationFormatter.format(minimalPaper, format: .gbt7714)
        try expect(
            !gbtMinimal.contains("..") && gbtMinimal.hasSuffix("[J]."),
            "GB/T 7714 without venue and year should end cleanly with '[J].' without '..'"
        )

        // 13. ExportLibraryUseCase.escapeYAML
        try expect(
            ExportLibraryUseCase.escapeYAML("a\\b \"q\"\r\nc") == #"a\\b \"q\" c"#,
            "ExportLibraryUseCase.escapeYAML should escape backslashes, quotes, and CRLF"
        )
    }

    @MainActor
    private static func testModelSettingsModalAndDirectDeletion() async throws {
        let now = Date()
        let repository = SmokeModelProfileRepository(profiles: [
            ModelProfile(
                id: "smoke-model-1",
                displayName: "DeepSeek · deepseek-v4-flash",
                providerKind: .deepSeek,
                baseURL: nil,
                modelName: "deepseek-v4-flash",
                apiKeyRef: "model-profile-smoke-model-1",
                temperature: 0.2,
                maxTokens: nil,
                isDefault: true,
                isEnabledInChat: true,
                createdAt: now,
                updatedAt: now
            ),
            ModelProfile(
                id: "smoke-model-2",
                displayName: "DeepSeek · deepseek-v4-pro",
                providerKind: .deepSeek,
                baseURL: nil,
                modelName: "deepseek-v4-pro",
                apiKeyRef: "model-profile-smoke-model-2",
                temperature: 0.2,
                maxTokens: nil,
                isDefault: false,
                isEnabledInChat: true,
                createdAt: now,
                updatedAt: now
            )
        ])
        let keychain = SmokeKeychainService()
        try keychain.saveSecret("secret-1", service: KeychainConstants.service, account: "model-profile-smoke-model-1")
        try keychain.saveSecret("secret-2", service: KeychainConstants.service, account: "model-profile-smoke-model-2")

        let viewModel = ModelSettingsViewModel(
            loadModelProfilesUseCase: LoadModelProfilesUseCase(repository: repository, keychainService: keychain),
            saveModelProfileUseCase: SaveModelProfileUseCase(repository: repository, keychainService: keychain),
            deleteModelProfileUseCase: DeleteModelProfileUseCase(repository: repository, keychainService: keychain)
        )

        await viewModel.load()
        try expect(viewModel.profiles.count == 2, "Should load two initial model profiles")
        try expect(!viewModel.isEditorPresented, "Model editor sheet should stay hidden on initial load")

        viewModel.startNewProfile()
        try expect(viewModel.isEditorPresented, "Clicking Add Local Model should present the editor sheet")
        try expect(!viewModel.isEditingExistingProfile, "New profile modal should not be in edit mode")

        await viewModel.save()
        try expect(viewModel.errorMessage != nil, "Saving empty model name should produce validation error")
        try expect(viewModel.isEditorPresented, "Validation error should keep editor sheet open")

        viewModel.providerKind = .localOpenAI
        viewModel.modelName = "qwen2.5:7b"
        await viewModel.save()
        try expect(viewModel.errorMessage == nil, "Valid local model save should succeed without error")
        try expect(!viewModel.isEditorPresented, "Successful save should close editor sheet")
        try expect(viewModel.profiles.count == 3, "Saved model should be added to profile list")

        viewModel.edit(profileID: "smoke-model-2")
        try expect(viewModel.isEditorPresented, "Editing an existing profile should present the editor sheet")
        try expect(viewModel.isEditingExistingProfile, "Editing an existing profile should set edit mode")
        try expect(viewModel.modelName == "deepseek-v4-pro", "Editing should populate existing model name")

        viewModel.dismissEditor()
        try expect(!viewModel.isEditorPresented, "Dismissing editor should hide the modal sheet")
        try expect(viewModel.selectedProfileID == nil, "Dismissing editor should clear selected profile")

        await viewModel.deleteProfile(id: "smoke-model-1")
        try expect(!viewModel.profiles.contains(where: { $0.id == "smoke-model-1" }), "Deleted default model should be removed")
        try expect((try? keychain.readSecret(service: KeychainConstants.service, account: "model-profile-smoke-model-1")) == nil, "Deleted model secret should be removed from Keychain")
        try expect(viewModel.profiles.contains(where: \.isDefault), "Deleting the default model should promote a remaining model to default")

        viewModel.edit(profileID: "smoke-model-2")
        try expect(viewModel.isEditorPresented, "Editing second profile should open sheet")
        await viewModel.deleteSelectedProfile()
        try expect(!viewModel.isEditorPresented, "Deleting selected profile from sheet should close sheet")
        try expect(!viewModel.profiles.contains(where: { $0.id == "smoke-model-2" }), "Second model should be removed after deleteSelectedProfile")
        try expect((try? keychain.readSecret(service: KeychainConstants.service, account: "model-profile-smoke-model-2")) == nil, "Second model secret should be removed from Keychain")

        try expect(APIKeyPasteSanitizer.sanitizePastedText("  sk-smoke\r\n123  \n") == "sk-smoke123", "APIKeyPasteSanitizer should strip line breaks and trim surrounding whitespace")
        try expect(APIKeyPasteSanitizer.sanitizePastedText(" \n\t ") == nil, "APIKeyPasteSanitizer should return nil for whitespace-only paste")
        try expect(APIKeyPasteSanitizer.sanitizeInline("sk-a\nb\rc") == "sk-abc", "APIKeyPasteSanitizer.sanitizeInline should remove line breaks")

        viewModel.startNewProfile()
        viewModel.errorMessage = "请先填写 API 密钥后再拉取模型列表。"
        try expect(viewModel.applyPastedAPIKey("  sk-valid\nkey  "), "applyPastedAPIKey should accept sanitized clipboard text")
        try expect(viewModel.apiKey == "sk-validkey", "applyPastedAPIKey should update apiKey with sanitized value")
        try expect(viewModel.errorMessage == nil, "applyPastedAPIKey should clear previous validation error")
        try expect(!viewModel.applyPastedAPIKey(" \r\n "), "applyPastedAPIKey should ignore empty/whitespace clipboard text")
        try expect(viewModel.apiKey == "sk-validkey", "Ignored empty paste should preserve existing apiKey")
    }

    @MainActor
    private static func testSelectionCommitGateDefersTranslationUntilPointerRelease() async throws {
        func snapshot(
            _ text: String,
            anchor: CGRect = CGRect(x: 12, y: 24, width: 140, height: 20),
            renderer: PDFRendererKind = .pdfKit
        ) -> PDFSelectionSnapshot {
            let context = PDFSelectionContext(
                paperID: "paper-smoke",
                attachmentID: "att-smoke",
                selectedText: text,
                pageRange: 0...0,
                selectionRects: [NormalizedPDFRect(x: 0.1, y: 0.2, width: 0.4, height: 0.05)],
                rendererKind: renderer
            )
            return PDFSelectionSnapshot(context: context, anchorRect: anchor)
        }

        // 1. 拖拽期间多次选区变化均被拦截，直到松开鼠标才一次性触发翻译，且尾随重复通知不再触发二次翻译
        var gate = PDFSelectionCommitGate()
        var published: PDFSelectionContext?
        let provider = SmokeCountingTranslationProvider()
        let translateUseCase = TranslateSelectionUseCase(translationProvider: provider)

        let (token, beginAction) = gate.beginPointerSelection(currentPublishedSelection: published)
        try expect(beginAction == .ignore, "Starting drag without published card should ignore")
        try expect(gate.isPointerSelecting, "Gate should enter pointer-selecting state on pointerdown")

        for partial in ["We", "We propose", "We propose a novel", "We propose a novel method"] {
            let dragAction = gate.handleSelectionChanged(
                snapshot(partial),
                isPrimaryMouseButtonDown: true,
                currentPublishedSelection: published
            )
            try expect(dragAction == .ignore, "Intermediate drag selection '\(partial)' must not commit while mouse is held down")
        }
        try expect(provider.callCount == 0, "Translation provider must not be called before mouse release")

        // 模拟模态追踪循环未结束时按下状态仍在：保持拦截
        let stillHeldAction = gate.finishPointerSelection(
            token: token,
            finalSnapshot: snapshot("We propose a novel method"),
            isPrimaryMouseButtonDown: true,
            currentPublishedSelection: published
        )
        try expect(stillHeldAction == .ignore, "finishPointerSelection must wait while primary mouse button is still down")
        try expect(gate.isPointerSelecting, "Gate must stay pointer-selecting when button is still down")

        // 松开鼠标：一次性提交完整文本并执行翻译
        let completeText = "We propose a novel method for document translation."
        let finalSnapshot = snapshot(completeText)
        let releaseAction = gate.finishPointerSelection(
            token: token,
            finalSnapshot: finalSnapshot,
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: published
        )
        guard case .commit(let committed) = releaseAction else {
            throw SmokeTestFailure("Expected .commit on mouse release, got \(releaseAction)")
        }
        try expect(committed.context.selectedText == completeText, "Committed text must match final complete selection")
        published = committed.context
        _ = try await translateUseCase.execute(selection: committed.context, serviceKindOverride: .llm)
        try expect(provider.callCount == 1 && provider.lastText == completeText, "Translation provider should run exactly once after release")

        // 重复释放回调幂等忽略
        let duplicateRelease = gate.finishPointerSelection(
            token: token,
            finalSnapshot: finalSnapshot,
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: published
        )
        try expect(duplicateRelease == .ignore, "Duplicate release callback must be ignored")

        // 尾随重复 selectionChanged 仅更新锚点，不触发二次翻译
        let trailingUpdate = gate.handleSelectionChanged(
            snapshot(completeText, anchor: CGRect(x: 24, y: 36, width: 160, height: 22)),
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: published
        )
        try expect(trailingUpdate == .updateAnchorOnly(CGRect(x: 24, y: 36, width: 160, height: 22)),
                   "Trailing identical selection should update anchor only without re-committing")
        try expect(provider.callCount == 1, "Trailing duplicate notification must not trigger another translation")

        // 2. 已有译文浮层时开始新拖拽：立即清空旧浮层，松手后提交新选区
        let (nextToken, nextBeginAction) = gate.beginPointerSelection(
            initialSelection: published,
            currentPublishedSelection: published
        )
        try expect(nextBeginAction == .clear, "Starting a new drag while card is open should immediately clear published selection")
        published = nil
        let rapidThirdToken = gate.beginPointerSelection(initialSelection: nil, currentPublishedSelection: published).token
        try expect(
            gate.finishPointerSelection(
                token: nextToken,
                finalSnapshot: snapshot("Stale"),
                isPrimaryMouseButtonDown: false,
                currentPublishedSelection: published
            ) == .ignore,
            "Stale release token from rapid multi-click must be ignored"
        )
        let rapidFinal = gate.finishPointerSelection(
            token: rapidThirdToken,
            finalSnapshot: snapshot("Fresh triple-click paragraph."),
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: published
        )
        guard case .commit(let rapidCommitted) = rapidFinal else {
            throw SmokeTestFailure("Expected .commit for latest gesture token")
        }
        try expect(rapidCommitted.context.selectedText == "Fresh triple-click paragraph.", "Latest token should commit final selection")

        // 3. 未改变选区的单击不能复活已关闭的旧选区；键盘非指针选区（如 Cmd+A）立即提交；取消会复位状态
        let unchangedAction = gate.beginPointerSelection(
            initialSelection: rapidCommitted.context,
            currentPublishedSelection: nil
        )
        try expect(unchangedAction.action == .ignore, "No-op click when card closed should stay ignored")
        let unchangedEnd = gate.finishPointerSelection(
            token: unchangedAction.token,
            finalSnapshot: snapshot("Fresh triple-click paragraph."),
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: nil
        )
        try expect(unchangedEnd == .ignore, "Unchanged selection on click must not resurrect dismissed card")

        let keyboardAction = gate.handleSelectionChanged(
            snapshot("Keyboard Cmd+A selection", renderer: .pdfJS),
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: nil
        )
        guard case .commit(let keyboardCommitted) = keyboardAction else {
            throw SmokeTestFailure("Non-pointer selection should commit immediately")
        }
        try expect(keyboardCommitted.context.selectedText == "Keyboard Cmd+A selection", "Keyboard selection should preserve text")

        _ = gate.beginPointerSelection(currentPublishedSelection: keyboardCommitted.context)
        let cancelled = gate.cancelPointerSelection(currentPublishedSelection: keyboardCommitted.context)
        try expect(cancelled == .clear && !gate.isPointerSelecting, "Cancelling pointer selection should reset gate and clear published card")

        // 4. 验证 Dark PDF.js viewer.js 包含指针门控桥接脚本
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let samplePDF = root.appendingPathComponent("dark-gate.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: samplePDF)
        let runtimeService = PDFJSRuntimeService(temporaryDirectory: root)
        defer { runtimeService.cleanupRuntimeFiles() }
        _ = try runtimeService.prepareViewer(documentURL: samplePDF, currentPage: 0, zoomScale: 1.0)
        let viewerScriptResponse = try runtimeService.resourceResponse(
            for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!
        )
        let viewerScript = try expectUnwrapped(
            String(data: viewerScriptResponse.data, encoding: .utf8),
            "viewer.js should decode as UTF-8"
        )
        for requiredSymbol in [
            "isPointerSelecting",
            "selectionGestureBegan",
            "selectionGestureEnded",
            "paperReaderFinishPointerSelection"
        ] {
            try expect(viewerScript.contains(requiredSymbol), "viewer.js should contain \(requiredSymbol)")
        }
        print("· 划词选区提交门控冒烟测试通过")
    }

    @MainActor
    private static func testPaper2AgentPrefixLayoutAndScholarlyTitlePreservation() async throws {
        typealias Line = PDFKitPaperMetadataExtractionService.LayoutLine
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let mixedLines = [
            Line(text: "P", rect: CGRect(x: 110, y: 698, width: 12, height: 17), fontSize: 17, isBold: true),
            Line(text: "aper2", rect: CGRect(x: 122.2, y: 698, width: 42, height: 17), fontSize: 17, isBold: true),
            Line(text: "Agent", rect: CGRect(x: 164.4, y: 698, width: 46, height: 17), fontSize: 17, isBold: true),
            Line(text: ":", rect: CGRect(x: 214, y: 695.5, width: 5, height: 18.5), fontSize: 18.5, isBold: true),
            Line(text: "Reimagining Research Papers As", rect: CGRect(x: 223, y: 695.5, width: 250, height: 18.5), fontSize: 18.5, isBold: true),
            Line(text: "Interactive and Reliable AI Agents", rect: CGRect(x: 130, y: 672, width: 320, height: 18.5), fontSize: 18.5, isBold: true),
            Line(text: "a r X i v : 2 5 0 9 . 0 6 9 1 7 v 1", rect: CGRect(x: 5, y: 295, width: 18, height: 280), fontSize: 12),
            Line(text: "Left column body sentence used as baseline reference.", rect: CGRect(x: 60, y: 300, width: 210, height: 11), fontSize: 11),
            Line(text: "Right column body sentence far away.", rect: CGRect(x: 320, y: 300, width: 220, height: 11), fontSize: 11)
        ]
        let expectedFullTitle = "Paper2Agent: Reimagining Research Papers As Interactive and Reliable AI Agents"
        let inferredTitle = PDFKitPaperMetadataExtractionService.inferTitleFromLayout(lines: mixedLines, pageBounds: bounds)
        try expect(inferredTitle == expectedFullTitle, "Mixed font & icon-offset multi-line layout should preserve full Paper2Agent title, got: \(inferredTitle ?? "nil")")

        let twoColumnMerged = PDFKitPaperMetadataExtractionService.mergeBaselineFragments([
            Line(text: "Left column text", rect: CGRect(x: 60, y: 300, width: 210, height: 11), fontSize: 11),
            Line(text: "Right column text", rect: CGRect(x: 320, y: 300, width: 220, height: 11), fontSize: 11)
        ])
        try expect(twoColumnMerged.count == 2, "Wide column gap on same baseline should stay separated into 2 lines")

        // XMP 缺失前缀时，若首页版面提取带保留前缀则优先使用版面结果
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let baseTitle = "Reimagining research papers as interactive and reliable AI agents"
        let xmpMissingPrefix = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/">
           <dc:title><rdf:Alt><rdf:li xml:lang="x-default">\(baseTitle)</rdf:li></rdf:Alt></dc:title>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
        let xmpFallbackPDF = dir.appendingPathComponent("paper2agent-xmp.pdf")
        try writeTextPDF(
            to: xmpFallbackPDF,
            lines: [
                "Paper2Agent: Reimagining Research Papers As",
                "Interactive and Reliable AI Agents",
                "Jiacheng Miao, Joe R. Davis, James Zou",
                "Static research papers serve only as passive records of scientific discovery across disciplines.",
                "Using a multi-agent system, Paper2Agent converts static papers and codebases into interactive AI agents."
            ],
            fontSizes: [18, 18, 12, 10, 10],
            metadataTitle: nil,
            xmp: xmpMissingPrefix
        )
        let extractionService = PDFKitPaperMetadataExtractionService()
        let extractedMeta = try await extractionService.metadata(from: xmpFallbackPDF)
        try expect(extractedMeta.title == expectedFullTitle, "Layout title with model prefix should override prefix-stripped XMP title, got: \(extractedMeta.title ?? "nil")")

        // 通用栏目词不应被保留为模型名前缀
        try expect(
            PaperTitleResolver.resolveTitle(
                authoritative: baseTitle,
                extractedTitle: "Article: \(baseTitle)",
                overrideTitle: nil,
                fileStem: "nature"
            ) == baseTitle,
            "Generic publisher section label 'Article:' must not be preserved as a model prefix"
        )

        // arXiv DOI 10.48550/arXiv.* 优先路由至 arXiv
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: config)
        defer {
            SmokeTranslationURLProtocol.handler = nil
            session.invalidateAndCancel()
        }
        SmokeTranslationURLProtocol.handler = { request in
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
                throw SmokeTestFailure("Invalid request")
            }
            try expect(url.host == "export.arxiv.org", "10.48550/arXiv.* DOI should route to export.arxiv.org first, got \(url.host ?? "nil")")
            let atom = """
            <?xml version="1.0" encoding="UTF-8"?>
            <feed xmlns="http://www.w3.org/2005/Atom">
              <entry>
                <title>\(expectedFullTitle)</title>
                <published>2025-09-09T00:00:00Z</published>
              </entry>
            </feed>
            """
            return (response, Data(atom.utf8))
        }
        let lookupService = DefaultScholarlyMetadataLookupService(urlSession: session)
        let arXivDOIMatch = try await lookupService.lookup(identifierOrTitle: "10.48550/arXiv.2509.06917")
        try expect(arXivDOIMatch?.sourceName == "arXiv" && arXivDOIMatch?.metadata.title == expectedFullTitle, "arXiv DOI lookup should return full arXiv title")

        // 导入与联网补全在在线题录去掉前缀时仍保留前缀
        let database = try SQLiteDatabase(url: dir.appendingPathComponent("library.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let folderRepo = SQLiteFolderRepository(database: database)
        let storage = LocalFileStorageService(baseURL: dir)
        let lookupStub = SmokeRecognitionLookup(
            query: "10.1038/s41586-026-11044-y",
            match: ScholarlyMetadataMatch(
                metadata: PaperMetadata(title: baseTitle, year: 2026, venue: "Nature", doi: "10.1038/s41586-026-11044-y"),
                sourceName: "OpenAlex"
            )
        )
        let pdfWithDOI = dir.appendingPathComponent("paper2agent-doi.pdf")
        try writeTextPDF(
            to: pdfWithDOI,
            lines: [
                "Paper2Agent: Reimagining Research Papers As",
                "Interactive and Reliable AI Agents",
                "DOI: 10.1038/s41586-026-11044-y",
                "Static research papers remain passive records in computational science.",
                "Using a multi-agent system, Paper2Agent converts static papers and codebases into interactive AI agents."
            ],
            fontSizes: [18, 18, 10, 10, 10],
            metadataTitle: nil
        )
        let importer = ImportPaperUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            metadataExtractionService: extractionService,
            scholarlyMetadataLookupService: lookupStub,
            folderRepository: folderRepo
        )
        let importedPaper = try await importer.execute(sourceURL: pdfWithDOI)
        try expect(importedPaper.title == expectedFullTitle, "ImportPaperUseCase should preserve Paper2Agent prefix when online title omits it, got: \(importedPaper.title)")

        // 修复历史已入库的残缺标题
        var stalePaper = importedPaper
        stalePaper.title = baseTitle
        try await paperRepo.update(stalePaper)
        let enricher = EnrichPaperMetadataUseCase(
            paperRepository: paperRepo,
            lookupService: lookupStub,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            metadataExtractionService: extractionService
        )
        let enriched = try await enricher.execute(paperID: importedPaper.id)
        try expect(enriched.paper.title == expectedFullTitle, "EnrichPaperMetadataUseCase should restore missing model prefix onto existing truncated title")
    }

    @MainActor
    private static func testFolderImportSingleFileDeduplicationAndHierarchyVisibility() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let folderRepo = SQLiteFolderRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)

        let sourcePDF = baseURL.appendingPathComponent("hierarchy-paper.pdf")
        try writeTextPDF(
            to: sourcePDF,
            lines: ["Hierarchy Storage Paper", "Abstract", "Content body line."],
            fontSizes: [18, 12, 10],
            metadataTitle: "Hierarchy Storage Paper"
        )

        let createFolder = CreateFolderUseCase(folderRepository: folderRepo)
        let listFolders = ListFoldersUseCase(folderRepository: folderRepo)
        let renameFolder = RenameFolderUseCase(folderRepository: folderRepo)
        let deleteFolder = DeleteFolderUseCase(folderRepository: folderRepo)
        let movePaper = MovePaperToFolderUseCase(folderRepository: folderRepo)
        let removePaper = RemovePaperFromFolderUseCase(folderRepository: folderRepo)
        let listInFolder = ListPapersInFolderUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            folderRepository: folderRepo
        )
        let importPaper = ImportPaperUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            folderRepository: folderRepo
        )

        let rootFolder = try await createFolder.execute(name: "Root", parentFolderID: nil)
        let childFolder = try await createFolder.execute(name: "Child", parentFolderID: rootFolder.id)
        let grandchildFolder = try await createFolder.execute(name: "Grandchild", parentFolderID: childFolder.id)
        let otherFolder = try await createFolder.execute(name: "Other", parentFolderID: nil)

        // 1. 在孙文件夹导入 PDF：既出现在全部论文，也出现在孙/子/根三级文件夹，磁盘仅一份文件
        let imported = try await importPaper.execute(sourceURL: sourcePDF, skipOnlineLookup: true, targetFolderID: grandchildFolder.id)
        let allAfterImport = try await listInFolder.execute(folderID: nil)
        let grandchildAfterImport = try await listInFolder.execute(folderID: grandchildFolder.id)
        let childAfterImport = try await listInFolder.execute(folderID: childFolder.id)
        let rootAfterImport = try await listInFolder.execute(folderID: rootFolder.id)
        let otherAfterImport = try await listInFolder.execute(folderID: otherFolder.id)
        try expect(allAfterImport.map(\.id) == [imported.id], "Paper should appear in All Papers")
        try expect(grandchildAfterImport.map(\.id) == [imported.id], "Paper should appear in Grandchild folder")
        try expect(childAfterImport.map(\.id) == [imported.id], "Paper in grandchild should aggregate to Child folder")
        try expect(rootAfterImport.map(\.id) == [imported.id], "Paper in grandchild should aggregate to Root folder")
        try expect(otherAfterImport.isEmpty, "Unrelated folder should stay empty")

        func storedPDFFilesCount() -> Int {
            let papersRoot = baseURL.appendingPathComponent("Library/papers", isDirectory: true)
            let files = FileManager.default.enumerator(at: papersRoot, includingPropertiesForKeys: nil)?.allObjects.compactMap { $0 as? URL } ?? []
            return files.filter { $0.pathExtension.lowercased() == "pdf" }.count
        }
        try expect(storedPDFFilesCount() == 1, "Initial import must write exactly 1 PDF file on disk")

        // 2. 相同 PDF 拖入其他文件夹：直接关联已有论文，不复制文件、不创建第二条 paper 记录
        let linked = try await importPaper.execute(sourceURL: sourcePDF, skipOnlineLookup: true, targetFolderID: otherFolder.id)
        let papersAfterReuse = try await paperRepo.list()
        let otherAfterReuse = try await listInFolder.execute(folderID: otherFolder.id)
        try expect(linked.id == imported.id, "Importing identical PDF into another folder should reuse existing paper ID")
        try expect(papersAfterReuse.count == 1, "Database must still contain only 1 paper row")
        try expect(storedPDFFilesCount() == 1, "Disk must still store only 1 physical PDF file across multiple folders")
        try expect(otherAfterReuse.map(\.id) == [imported.id], "Paper should appear in Other folder after drop")

        // 同一子树内重复导入仍应被拒绝
        var rejectedSameSubtree = false
        do {
            _ = try await importPaper.execute(sourceURL: sourcePDF, skipOnlineLookup: true, targetFolderID: rootFolder.id)
        } catch AppError.validation {
            rejectedSameSubtree = true
        }
        try expect(rejectedSameSubtree, "Re-importing same PDF into an ancestor of its existing folder should be rejected")

        // 3. 测试 FolderTreeViewModel 移动与层级可见性
        let treeVM = FolderTreeViewModel(
            listFoldersUseCase: listFolders,
            createFolderUseCase: createFolder,
            renameFolderUseCase: renameFolder,
            deleteFolderUseCase: deleteFolder,
            movePaperToFolderUseCase: movePaper,
            removePaperFromFolderUseCase: removePaper
        )
        await treeVM.load()

        // 从父目录拖入子目录：子目录及父目录均仍可见
        treeVM.selectedFolderID = rootFolder.id
        await treeVM.movePaper(paperID: imported.id, toFolderID: childFolder.id)
        let rootAfterChildMove = try await listInFolder.execute(folderID: rootFolder.id)
        let childAfterChildMove = try await listInFolder.execute(folderID: childFolder.id)
        try expect(rootAfterChildMove.map(\.id) == [imported.id], "Root folder must still show paper after moving into Child")
        try expect(childAfterChildMove.map(\.id) == [imported.id], "Child folder should show moved paper")

        // 跨分支移出：从 rootFolder 拖到 otherFolder，清理 root/child/grandchild 子树关联
        treeVM.selectedFolderID = rootFolder.id
        await treeVM.movePaper(paperID: imported.id, toFolderID: otherFolder.id)
        let rootAfterCrossMove = try await listInFolder.execute(folderID: rootFolder.id)
        let childAfterCrossMove = try await listInFolder.execute(folderID: childFolder.id)
        let grandchildAfterCrossMove = try await listInFolder.execute(folderID: grandchildFolder.id)
        let otherAfterCrossMove = try await listInFolder.execute(folderID: otherFolder.id)
        try expect(rootAfterCrossMove.isEmpty, "Root should no longer show paper after cross-branch move")
        try expect(childAfterCrossMove.isEmpty, "Child should no longer show paper after cross-branch move")
        try expect(grandchildAfterCrossMove.isEmpty, "Grandchild should no longer show paper after cross-branch move")
        try expect(otherAfterCrossMove.map(\.id) == [imported.id], "Other folder should retain paper")

        // Option 拖拽保留原目录：多目录共存但仅一份文件
        treeVM.selectedFolderID = otherFolder.id
        await treeVM.movePaper(paperID: imported.id, toFolderID: rootFolder.id, keepInSource: true)
        let otherAfterOptionDrag = try await listInFolder.execute(folderID: otherFolder.id)
        let rootAfterOptionDrag = try await listInFolder.execute(folderID: rootFolder.id)
        try expect(otherAfterOptionDrag.map(\.id) == [imported.id], "Option-drag should keep paper in source folder")
        try expect(rootAfterOptionDrag.map(\.id) == [imported.id], "Option-drag should also add paper to target folder")
        try expect(storedPDFFilesCount() == 1, "Multi-folder membership must still store only 1 physical PDF file")

        // 4. 测试 LibraryViewModel 在当前文件夹上下文导入与“从当前文件夹移除”
        let libraryVM = LibraryViewModel(
            listPapersUseCase: ListPapersUseCase(paperRepository: paperRepo),
            listPaperItemsUseCase: ListPaperItemsUseCase(paperRepository: paperRepo, attachmentRepository: attachmentRepo),
            listPapersInFolderUseCase: listInFolder,
            importPaperUseCase: importPaper,
            importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase(
                paperRepository: paperRepo,
                attachmentRepository: attachmentRepo,
                fileStorageService: storage
            ),
            renamePaperUseCase: RenamePaperUseCase(paperRepository: paperRepo),
            deletePaperUseCase: DeletePaperUseCase(
                paperRepository: paperRepo,
                projectRepository: SQLiteProjectRepository(database: database),
                fileStorageService: storage
            ),
            deleteSupplementaryAttachmentUseCase: DeleteSupplementaryAttachmentUseCase(
                attachmentRepository: attachmentRepo,
                fileStorageService: storage
            ),
            removePaperFromFolderUseCase: removePaper
        )
        let secondPDF = baseURL.appendingPathComponent("folder-native-import.pdf")
        try writeTextPDF(to: secondPDF, lines: ["Folder Native Import"], fontSizes: [18], metadataTitle: "Folder Native Import")
        await libraryVM.selectFolder(childFolder.id)
        await libraryVM.importPDFs(from: [secondPDF])
        try expect(libraryVM.errorMessage == nil, "Importing PDF inside a folder should succeed: \(libraryVM.errorMessage ?? "")")
        let secondImportedID = try expectUnwrapped(libraryVM.items.first?.id, "LibraryViewModel should show newly imported paper inside Child")
        try expect(libraryVM.items.map(\.id) == [secondImportedID], "Child folder should show only the newly imported paper")
        let childIDsAfterImport = Set((try await listInFolder.execute(folderID: childFolder.id)).map(\.id))
        let rootIDsAfterImport = Set((try await listInFolder.execute(folderID: rootFolder.id)).map(\.id))
        let allIDsAfterImport = Set((try await listInFolder.execute(folderID: nil)).map(\.id))
        try expect(childIDsAfterImport == [secondImportedID] && rootIDsAfterImport == [imported.id, secondImportedID] && allIDsAfterImport == [imported.id, secondImportedID],
                   "New PDF imported inside Child should appear in Child, Root, and All Papers")

        await libraryVM.removePaperFromCurrentFolder(secondImportedID)
        let childAfterRemove = try await listInFolder.execute(folderID: childFolder.id)
        let allAfterRemove = try await listInFolder.execute(folderID: nil)
        try expect(childAfterRemove.isEmpty, "Removing from Child folder should remove from Child")
        try expect(allAfterRemove.contains(where: { $0.id == secondImportedID }), "Removing from folder must keep paper in All Papers")
    }

    private static func testHighlightRectSanitizationAndToggleRemoval() async throws {
        // 1. 归一化矩形越界钳制与整页异常矩形识别
        let clamped = NormalizedPDFRect(x: 0.85, y: 0.90, width: 0.5, height: 0.3)
        try expect(abs(clamped.width - 0.15) < 0.0001 && abs(clamped.height - 0.10) < 0.0001,
                   "NormalizedPDFRect must clamp width and height within [0, 1]")
        let nonFinite = NormalizedPDFRect(x: .nan, y: .infinity, width: 0.2, height: 0.1)
        try expect(nonFinite.isEmpty, "Non-finite rect coordinates should sanitize cleanly")

        let fullPageBug = NormalizedPDFRect(x: 0, y: 0, width: 1, height: 1)
        let halfPageBug = NormalizedPDFRect(x: 0.05, y: 0.10, width: 0.80, height: 0.50)
        let normalLine = NormalizedPDFRect(x: 0.12, y: 0.72, width: 0.76, height: 0.022)
        let verticalMargin = NormalizedPDFRect(x: 0.03, y: 0.25, width: 0.025, height: 0.48)
        try expect(fullPageBug.isOversizedForTextHighlight && halfPageBug.isOversizedForTextHighlight,
                   "Full-page and half-page container rects must be flagged as oversized")
        try expect(!normalLine.isOversizedForTextHighlight && !verticalMargin.isOversizedForTextHighlight,
                   "Normal horizontal line and narrow vertical margin stamp must be preserved")

        // 2. 同行片段合并 + 过滤异常大矩形 + 相邻行不误重叠
        let line1A = NormalizedPDFRect(x: 0.10, y: 0.70, width: 0.20, height: 0.02)
        let line1B = NormalizedPDFRect(x: 0.305, y: 0.701, width: 0.25, height: 0.019)
        let line2 = NormalizedPDFRect(x: 0.10, y: 0.675, width: 0.45, height: 0.02)
        let sanitized = NormalizedPDFRect.sanitizedHighlightRects([line2, fullPageBug, line1B, line1A, verticalMargin])
        try expect(sanitized.count == 3, "sanitizedHighlightRects should filter oversized rect and merge same-line fragments")
        try expect(!sanitized.contains(where: { $0.isOversizedForTextHighlight }), "Sanitized output must not contain oversized rects")
        try expect(abs(sanitized[0].x - 0.10) < 0.0001 && abs(sanitized[0].width - 0.455) < 0.001,
                   "Same-line fragments should merge horizontally")

        let upperTouching = NormalizedPDFRect(x: 0.10, y: 0.70, width: 0.60, height: 0.02)
        let lowerTouching = NormalizedPDFRect(x: 0.10, y: 0.68, width: 0.60, height: 0.02)
        let sameLineOverlap = NormalizedPDFRect(x: 0.25, y: 0.702, width: 0.30, height: 0.018)
        try expect(!upperTouching.overlapsHighlight(lowerTouching), "Edge-touching adjacent lines must not falsely overlap")
        try expect(upperTouching.overlapsHighlight(sameLineOverlap), "Overlapping span on the same line must match")

        // 3. UseCase 落库清洗、改色、删除与选区重合匹配（含历史污染矩形文本兜底）
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let annotationRepo = SQLitePaperAnnotationRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "hl-paper",
            title: "Highlight Test Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepo.insert(paper)
        let att = Attachment(
            id: "hl-att",
            paperID: paper.id,
            fileName: "hl.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "papers/hl-paper/hl.pdf",
            fileSize: 128,
            checksum: nil,
            createdAt: now
        )
        try await attachmentRepo.insert(att)

        let createUseCase = CreatePaperAnnotationUseCase(repository: annotationRepo)
        let updateUseCase = UpdatePaperAnnotationUseCase(repository: annotationRepo)
        let deleteUseCase = DeletePaperAnnotationUseCase(repository: annotationRepo)
        let listUseCase = ListPaperAnnotationsUseCase(repository: annotationRepo)

        let created = try await createUseCase.execute(
            paperID: paper.id,
            attachmentID: att.id,
            kind: .highlight,
            color: .yellow,
            pageIndex: 0,
            rects: [line1A, line1B, fullPageBug],
            quote: "We introduce Paper2Agent, an automated framework."
        )
        try expect(created.rects.count == 1 && !created.rects[0].isOversizedForTextHighlight,
                   "CreatePaperAnnotationUseCase must sanitize and merge highlight rects before persisting")

        let legacyCorrupted = PaperAnnotation(
            id: "legacy-full-page",
            paperID: paper.id,
            attachmentID: att.id,
            kind: .highlight,
            color: .yellow,
            pageIndex: 0,
            rects: [fullPageBug],
            quote: "The research paper is the traditional unit of scientific communication."
        )
        try await annotationRepo.insert(legacyCorrupted)

        let allSaved = try await listUseCase.execute(paperID: paper.id, attachmentID: att.id)
        let rectSelection = PDFSelectionContext(
            paperID: paper.id,
            attachmentID: att.id,
            selectedText: "Paper2Agent",
            pageRange: 0...0,
            selectionRects: [NormalizedPDFRect(x: 0.25, y: 0.701, width: 0.12, height: 0.018)],
            rendererKind: .pdfJS
        )
        let matchedByRect = PaperAnnotation.matchingHighlights(
            for: rectSelection,
            in: allSaved,
            fallbackPageIndex: 0,
            fallbackAttachmentID: att.id
        )
        try expect(matchedByRect.map { $0.id } == [created.id], "Selection overlapping highlight rect should match created annotation")

        let legacySelection = PDFSelectionContext(
            paperID: paper.id,
            attachmentID: att.id,
            selectedText: "The research paper is   the traditional unit of scientific communication.",
            pageRange: 0...0,
            selectionRects: [NormalizedPDFRect(x: 0.15, y: 0.20, width: 0.60, height: 0.02)],
            rendererKind: .pdfJS
        )
        let matchedLegacy = PaperAnnotation.matchingHighlights(
            for: legacySelection,
            in: allSaved,
            fallbackPageIndex: 0,
            fallbackAttachmentID: att.id
        )
        try expect(matchedLegacy.map { $0.id } == [legacyCorrupted.id],
                   "Legacy corrupted annotation with only full-page rect should still match via quote fallback for cancellation")

        let recolored = try await updateUseCase.execute(id: created.id, color: .green)
        try expect(recolored.color == .green, "UpdatePaperAnnotationUseCase should update highlight color")
        try await deleteUseCase.execute(id: created.id)
        try await deleteUseCase.execute(id: legacyCorrupted.id)
        let afterDelete = try await listUseCase.execute(paperID: paper.id, attachmentID: att.id)
        try expect(afterDelete.isEmpty, "DeletePaperAnnotationUseCase should remove highlights cleanly")

        // 4. Dark PDF.js viewer.js 脚本契约检查
        let samplePDF = baseURL.appendingPathComponent("viewer-contract.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: samplePDF)
        let jsService = PDFJSRuntimeService(temporaryDirectory: baseURL)
        defer { jsService.cleanupRuntimeFiles() }
        _ = try jsService.prepareViewer(documentURL: samplePDF, currentPage: 0, zoomScale: 1)
        let jsResp = try jsService.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!)
        let jsSource = String(data: jsResp.data, encoding: .utf8) ?? ""
        try expect(jsSource.contains("NodeFilter.SHOW_TEXT"), "viewer.js must walk only text nodes for selection rects")
        try expect(jsSource.contains("isOversizedHighlightRect"), "viewer.js must guard against oversized highlight rects")
        try expect(jsSource.contains("paperReaderClearSelection"), "viewer.js must expose paperReaderClearSelection")
        try expect(jsSource.contains("annotationClicked"), "viewer.js must emit annotationClicked on highlight click")
    }

    private static func testReaderImmersiveModePolicyAndMenuGating() throws {
        // 1. Esc 键码与各种前置条件拦截
        try expect(ReaderImmersiveModePolicy.escapeKeyCode == 53, "macOS Esc virtual keyCode should be 53")
        try expect(
            ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: 53,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: false
            ),
            "Clean Esc keyDown in immersive host window should exit immersive mode"
        )
        try expect(
            !ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: false,
                keyCode: 53,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: false
            ),
            "Esc outside immersive mode must not trigger exit"
        )
        try expect(
            !ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: 36,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: false
            ),
            "Non-Esc keyDown must not exit immersive mode"
        )
        try expect(
            !ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: 53,
                hasBlockingModifiers: true,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: false
            ),
            "Modified Esc (Cmd/Ctrl/Opt+Esc) must not exit immersive mode"
        )
        try expect(
            !ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: 53,
                hasBlockingModifiers: false,
                isRepeat: true,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: false
            ),
            "Auto-repeated Esc must not exit immersive mode"
        )
        try expect(
            !ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: 53,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: false,
                hasAttachedSheet: false,
                hasMarkedText: false
            ),
            "Esc sent to a non-host window or popover must not exit immersive mode"
        )
        try expect(
            !ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: 53,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: true,
                hasMarkedText: false
            ),
            "Esc while a sheet is attached should close the sheet rather than exiting immersive mode"
        )
        try expect(
            !ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: true,
                keyCode: 53,
                hasBlockingModifiers: false,
                isRepeat: false,
                matchesHostWindow: true,
                hasAttachedSheet: false,
                hasMarkedText: true
            ),
            "Esc while IME has marked text should cancel composition rather than exiting immersive mode"
        )

        // 2. 沉浸模式下拦截所有全局菜单命令，非沉浸模式下全部放行
        let allCommands: [AppMenuCommand] = [
            .importPDF,
            .newProject,
            .showLibrary,
            .showProjects,
            .showSettings,
            .toggleChatPanel,
            .findInPDF,
            .checkForUpdates
        ]
        for command in allCommands {
            try expect(
                ReaderImmersiveModePolicy.shouldAllowMenuCommand(command, isImmersiveMode: false),
                "Menu command \(command.rawValue) should be allowed when not in immersive mode"
            )
            try expect(
                !ReaderImmersiveModePolicy.shouldAllowMenuCommand(command, isImmersiveMode: true),
                "Menu command \(command.rawValue) should be blocked in immersive mode"
            )
        }
        print("· 沉浸模式策略与菜单拦截冒烟检查通过")
    }

    @MainActor
    private static func testReaderImmersiveContextMenu() throws {
        if NSApp == nil {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
        }
        var exitCallCount = 0
        let controller = ReaderImmersiveContextMenuController(isImmersiveMode: false) {
            exitCallCount += 1
        }

        // 1. 非沉浸模式下不修改 nil 或已有菜单，且动作与校验均受阻
        try expect(
            controller.menuByApplyingExitItemIfNeeded(to: nil) == nil,
            "Non-immersive mode must not synthesize a context menu when base menu is nil"
        )
        let nonImmersiveMenu = NSMenu()
        nonImmersiveMenu.addItem(NSMenuItem(title: "拷贝", action: nil, keyEquivalent: ""))
        _ = controller.menuByApplyingExitItemIfNeeded(to: nonImmersiveMenu)
        try expect(
            nonImmersiveMenu.items.count == 1 && nonImmersiveMenu.items[0].title == "拷贝",
            "Non-immersive mode must preserve existing context menu unchanged"
        )
        let dummyExitItem = NSMenuItem(
            title: ReaderImmersiveContextMenuController.exitMenuItemTitle,
            action: #selector(ReaderImmersiveContextMenuController.handleExitImmersiveMode(_:)),
            keyEquivalent: ""
        )
        try expect(
            !controller.validateMenuItem(dummyExitItem),
            "Exit menu item validation must return false outside immersive mode"
        )
        controller.handleExitImmersiveMode(dummyExitItem)
        try expect(exitCallCount == 0, "Exit action must not fire outside immersive mode")

        // 2. 沉浸模式下：空菜单仅插入退出项，已有菜单顶部插入退出项 + 分隔线，且保持幂等
        controller.isImmersiveMode = true
        guard let soloMenu = controller.menuByApplyingExitItemIfNeeded(to: nil) else {
            throw SmokeTestFailure("Immersive mode should create menu when base menu is nil")
        }
        try expect(soloMenu.items.count == 1, "Empty base menu should only contain the exit item")
        let soloItem = soloMenu.items[0]
        try expect(
            soloItem.identifier == ReaderImmersiveContextMenuController.exitMenuItemIdentifier,
            "Solo exit menu item should carry the expected identifier"
        )
        try expect(
            soloItem.title == ReaderImmersiveContextMenuController.exitMenuItemTitle,
            "Solo exit menu item should carry the expected title"
        )
        try expect(soloItem.keyEquivalent.isEmpty, "Exit menu item must not bind Esc keyEquivalent")
        try expect(controller.validateMenuItem(soloItem), "Exit menu item must validate true in immersive mode")

        let existingMenu = NSMenu()
        existingMenu.addItem(NSMenuItem(title: "拷贝", action: nil, keyEquivalent: ""))
        controller.applyExitItemIfNeeded(to: existingMenu)
        controller.applyExitItemIfNeeded(to: existingMenu)
        try expect(existingMenu.items.count == 3, "Existing menu should prepend exit item + separator idempotently")
        try expect(
            existingMenu.items[0].identifier == ReaderImmersiveContextMenuController.exitMenuItemIdentifier,
            "Exit item should be placed at index 0"
        )
        try expect(existingMenu.items[1].isSeparatorItem, "Separator should be inserted at index 1")
        try expect(existingMenu.items[2].title == "拷贝", "Existing items should remain after separator")

        existingMenu.performActionForItem(at: 0)
        try expect(exitCallCount == 1, "Performing exit menu item should invoke onExitImmersiveMode")

        // 3. 验证 viewer.js 放行 Control+左键，不拦截系统上下文菜单弹出
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PaperReaderImmersiveMenuSmoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let pdfURL = tempRoot.appendingPathComponent("sample.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: pdfURL)
        let pdfjsService = PDFJSRuntimeService(temporaryDirectory: tempRoot)
        defer { pdfjsService.cleanupRuntimeFiles() }
        _ = try pdfjsService.prepareViewer(
            documentURL: pdfURL,
            currentPage: 0,
            zoomScale: 1,
            isImmersiveMode: true
        )
        let jsResp = try pdfjsService.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!)
        let jsText = String(data: jsResp.data, encoding: .utf8) ?? ""
        try expect(
            jsText.contains("event.button !== 0 || event.ctrlKey"),
            "viewer.js pointerdown handlers must bypass Control+left-click for macOS context menu"
        )
        print("· 沉浸模式右键菜单注入与 Control+左键放行冒烟检查通过")
    }

    @MainActor
    private static func testImmersivePDFScrollbarGeometryAndDirectionalActivation() throws {
        // 1. 纯几何计算：非溢出隐藏、正反坐标系映射、转角留白、回弹裁剪、拖拽往返与轨道点击
        let nonOverflow = ImmersivePDFScrollGeometry.compute(
            contentLength: 400,
            viewportLength: 400,
            origin: 0,
            isOriginAtStart: true
        )
        try expect(!nonOverflow.isScrollable, "non-overflow axis must hide immersive scrollbar thumb")

        let middle = ImmersivePDFScrollGeometry.compute(
            contentLength: 1000,
            viewportLength: 200,
            origin: 400,
            isOriginAtStart: true
        )
        try expect(middle.isScrollable, "overflow axis must produce immersive thumb metrics")
        try expect(abs(middle.thumbStart - 81.2) < 0.01, "middle thumb position should match expected track fraction")

        let unflippedTop = ImmersivePDFScrollGeometry.compute(
            contentLength: 1000,
            viewportLength: 200,
            origin: 800,
            isOriginAtStart: false
        )
        try expect(abs(unflippedTop.thumbStart - ImmersivePDFScrollGeometry.defaultStartInset) < 0.01, "unflipped top should map to start inset")

        let cornerBottom = ImmersivePDFScrollGeometry.compute(
            contentLength: 2000,
            viewportLength: 400,
            origin: 1600,
            isOriginAtStart: true,
            startInset: ImmersivePDFScrollGeometry.defaultStartInset,
            endInset: ImmersivePDFScrollGeometry.cornerClearanceInset
        )
        try expect(
            abs((cornerBottom.thumbStart + cornerBottom.thumbLength) - (400 - ImmersivePDFScrollGeometry.cornerClearanceInset)) < 0.01,
            "corner clearance inset should keep end margin clear when orthogonal scrollbar exists"
        )

        let roundTripOrigin = ImmersivePDFScrollGeometry.targetOrigin(
            forThumbStart: middle.thumbStart,
            thumbLength: middle.thumbLength,
            contentLength: 1000,
            viewportLength: 200,
            isOriginAtStart: true
        )
        try expect(abs(roundTripOrigin - 400) < 0.01, "targetOrigin should round-trip immersive thumb drag offset")

        let trackClickStart = ImmersivePDFScrollGeometry.thumbStartForTrackClick(
            at: 100,
            thumbLength: 40,
            viewportLength: 200
        )
        try expect(abs(trackClickStart - 80) < 0.01, "track click should center thumb around pointer position")

        // 2. 方向判定与延迟常量
        try expect(
            ImmersivePDFScrollActiveAxes.detect(
                deltaX: 1.2,
                deltaY: 14,
                canScrollVertical: true,
                canScrollHorizontal: true
            ) == ImmersivePDFScrollActiveAxes(vertical: true, horizontal: false),
            "vertical scroll with minor trackpad X drift must only activate vertical scrollbar"
        )
        try expect(
            ImmersivePDFScrollActiveAxes.detect(
                deltaX: -12,
                deltaY: 1.0,
                canScrollVertical: true,
                canScrollHorizontal: true
            ) == ImmersivePDFScrollActiveAxes(vertical: false, horizontal: true),
            "horizontal scroll with minor Y drift must only activate horizontal scrollbar"
        )
        try expect(
            ImmersivePDFScrollActiveAxes.detect(
                deltaX: 10,
                deltaY: 8,
                canScrollVertical: true,
                canScrollHorizontal: true
            ) == ImmersivePDFScrollActiveAxes(vertical: true, horizontal: true),
            "diagonal scroll must activate both scrollable axes"
        )
        try expect(
            ImmersivePDFScrollActiveAxes.detect(
                deltaX: 12,
                deltaY: 8,
                canScrollVertical: true,
                canScrollHorizontal: false
            ) == ImmersivePDFScrollActiveAxes(vertical: true, horizontal: false),
            "non-scrollable horizontal axis must remain hidden"
        )
        try expect(ImmersivePDFScrollTiming.idleHideDelay >= 1.2, "idleHideDelay should stay visible long enough for mouse capture")

        // 3. Dark PDF.js 静态资源与参数契约
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PaperReaderImmersiveScrollbarSmoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let pdfURL = tempRoot.appendingPathComponent("sample.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: pdfURL)
        let pdfjsService = PDFJSRuntimeService(temporaryDirectory: tempRoot)
        defer { pdfjsService.cleanupRuntimeFiles() }

        let viewerURL = try pdfjsService.prepareViewer(
            documentURL: pdfURL,
            currentPage: 0,
            zoomScale: 1,
            isImmersiveMode: true
        )
        try expect(viewerURL.query?.contains("immersive=1") == true, "prepareViewer should encode immersive=1 query item")

        let htmlResp = try pdfjsService.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.html")!)
        let htmlText = String(data: htmlResp.data, encoding: .utf8) ?? ""
        try expect(htmlText.contains("paperReaderImmersive"), "viewer.html should include paperReaderImmersive CSS class")
        try expect(htmlText.contains("::-webkit-scrollbar"), "viewer.html should hide native scrollbars in immersive mode")
        try expect(htmlText.contains("prScrollbarVertical"), "viewer.html should include vertical immersive scrollbar element")
        try expect(htmlText.contains("prScrollbarHorizontal"), "viewer.html should include horizontal immersive scrollbar element")

        let jsResp = try pdfjsService.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!)
        let jsText = String(data: jsResp.data, encoding: .utf8) ?? ""
        try expect(jsText.contains("paperReaderSetImmersiveMode"), "viewer.js should expose paperReaderSetImmersiveMode")
        try expect(jsText.contains("SCROLLBAR_IDLE_HIDE_DELAY_MS"), "viewer.js should define scrollbar hide delay")
        try expect(jsText.contains("detectActiveScrollbarAxes"), "viewer.js should define directional axis detection")

        // 4. AppKit NSScrollView 与真实 PDFView 接管/恢复验证
        let hostView = NSView(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
        let scrollView = NSScrollView(frame: hostView.bounds)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.scrollerStyle = .legacy
        let originalV = NSScroller()
        let originalH = NSScroller()
        scrollView.verticalScroller = originalV
        scrollView.horizontalScroller = originalH
        let docView = NSView(frame: CGRect(x: 0, y: 0, width: 1200, height: 2400))
        scrollView.documentView = docView
        hostView.addSubview(scrollView)

        let controller = ImmersivePDFScrollbarController(hostView: hostView)
        controller.setImmersiveMode(true, scrollView: scrollView)
        try expect(scrollView.scrollerStyle == .overlay, "immersive mode must lock NSScrollView to overlay scrollerStyle")
        try expect(scrollView.verticalScroller !== originalV, "immersive mode must swap out original vertical scroller")
        try expect(scrollView.horizontalScroller !== originalH, "immersive mode must swap out original horizontal scroller")
        try expect(scrollView.verticalScroller?.alphaValue == 0, "hidden replacement vertical scroller must keep zero alpha")
        try expect(scrollView.horizontalScroller?.alphaValue == 0, "hidden replacement horizontal scroller must keep zero alpha")

        controller.setImmersiveMode(false, scrollView: scrollView)
        try expect(scrollView.verticalScroller === originalV, "exiting immersive mode must restore original vertical scroller")
        try expect(scrollView.horizontalScroller === originalH, "exiting immersive mode must restore original horizontal scroller")
        controller.tearDown()

        // 验证真实 PDFView 内部 NSScrollView 接管与还原无异常
        let pdfView = PDFView(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
        let pdfScrollView = pdfView.subviews.compactMap { $0 as? NSScrollView }.first
            ?? pdfView.documentView?.enclosingScrollView
        let pdfController = ImmersivePDFScrollbarController(hostView: pdfView)
        pdfController.setImmersiveMode(true, scrollView: pdfScrollView)
        if let pdfScrollView {
            try expect(pdfScrollView.scrollerStyle == .overlay, "PDFView internal scrollView should enforce overlay scrollerStyle in immersive mode")
            try expect(pdfScrollView.verticalScroller?.alphaValue == 0, "PDFView replacement vertical scroller should have zero alpha")
            try expect(pdfScrollView.horizontalScroller?.alphaValue == 0, "PDFView replacement horizontal scroller should have zero alpha")
        }
        pdfController.setImmersiveMode(false, scrollView: pdfScrollView)
        pdfController.tearDown()

        print("· 沉浸模式定向悬浮滚动条几何、契约与 AppKit 接管冒烟检查通过")
    }

    private static func testDarkPDFColorMappingResourcesAndContrastContract() throws {
        // 1. 验证 PDFJSRuntimeService 初次与增量准备都能完整分发 dark_color_mapper.mjs 与 build/pdf.mjs
        let tempRoot = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let pdfURL = tempRoot.appendingPathComponent("dark-color-contract.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: pdfURL)

        let fixedRuntimeID = UUID(uuidString: "00000000-0000-0000-0000-000000000D4B")!
        let runtimeService = PDFJSRuntimeService(temporaryDirectory: tempRoot, runtimeID: fixedRuntimeID)
        defer { runtimeService.cleanupRuntimeFiles() }

        _ = try runtimeService.prepareViewer(documentURL: pdfURL, currentPage: 0, zoomScale: 1)
        _ = try runtimeService.prepareViewer(documentURL: pdfURL, currentPage: 0, zoomScale: 1)

        let mapperResp = try runtimeService.resourceResponse(
            for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/build/dark_color_mapper.mjs")!
        )
        try expect(mapperResp.mimeType == "application/javascript", "dark_color_mapper.mjs must have application/javascript MIME type")
        let mapperSource = String(data: mapperResp.data, encoding: .utf8) ?? ""
        for symbol in [
            "PAPER_READER_DARK_BACKGROUND",
            "PAPER_READER_DARK_FOREGROUND",
            "paperReaderMapDarkRGBTuple",
            "paperReaderMapDarkRGBColor",
            "paperReaderMapDarkCSSColor"
        ] {
            try expect(mapperSource.contains(symbol), "dark_color_mapper.mjs should define \(symbol)")
        }

        let pdfJSResp = try runtimeService.resourceResponse(
            for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/build/pdf.mjs")!
        )
        try expect(pdfJSResp.mimeType == "application/javascript", "pdf.mjs must have application/javascript MIME type")
        let pdfJSSource = String(data: pdfJSResp.data, encoding: .utf8) ?? ""
        for symbol in [
            "./dark_color_mapper.mjs",
            "PAPER_READER_DARK_FOREGROUND_HEX",
            "_paperReaderLuminositySMaskDepth",
            "paperReaderMapDarkCSSColor"
        ] {
            try expect(pdfJSSource.contains(symbol), "pdf.mjs should reference \(symbol)")
        }

        // 2. 若宿主存在 Node 运行时，直接导入运行期分发的 dark_color_mapper.mjs 验证数值与对比度契约
        let mapperFileURL = runtimeService.runtimeDirectory
            .appendingPathComponent("pdfjs", isDirectory: true)
            .appendingPathComponent("build", isDirectory: true)
            .appendingPathComponent("dark_color_mapper.mjs")

        let nodeExecutable: String? = {
            let candidates = ["/opt/homebrew/bin/node", "/usr/local/bin/node"]
            if let direct = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
                return direct
            }
            let which = Process()
            which.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            which.arguments = ["which", "node"]
            let pipe = Pipe()
            which.standardOutput = pipe
            which.standardError = Pipe()
            if (try? which.run()) != nil {
                which.waitUntilExit()
                if which.terminationStatus == 0 {
                    let path = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if let path, !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) {
                        return path
                    }
                }
            }
            return nil
        }()

        if let nodeExecutable {
            let jsVerification = """
            import assert from "node:assert/strict";
            import { pathToFileURL } from "node:url";

            const mapper = await import(pathToFileURL(process.argv[1]).href);
            const {
              PAPER_READER_DARK_BACKGROUND_HEX,
              PAPER_READER_DARK_FOREGROUND_HEX,
              paperReaderRelativeLuminance,
              paperReaderContrastRatio,
              paperReaderMapDarkRGBTuple,
              paperReaderMapDarkRGBColor,
              paperReaderMapDarkCSSColor,
            } = mapper;

            assert.equal(PAPER_READER_DARK_BACKGROUND_HEX, "#262a33");
            assert.equal(PAPER_READER_DARK_FOREGROUND_HEX, "#e0e4ec");

            const bg = paperReaderMapDarkRGBTuple(255, 255, 255, "background");
            const fg = paperReaderMapDarkRGBTuple(0, 0, 0, "fill");
            assert.equal(paperReaderMapDarkRGBColor(255, 255, 255, "background"), "#262a33");
            assert.equal(paperReaderMapDarkRGBColor(0, 0, 0, "fill"), "#e0e4ec");
            assert.ok(paperReaderContrastRatio(bg, fg) >= 9.0, "White/black contrast must be >= 9.0");

            const pastelBoxes = [
              { name: "peach", rgb: [234, 214, 200], checkHue: ([r, g, b]) => r > b },
              { name: "green", rgb: [196, 224, 190], checkHue: ([r, g, b]) => g > r && g > b },
              { name: "blue", rgb: [186, 214, 228], checkHue: ([r, g, b]) => b > r },
              { name: "pink", rgb: [247, 226, 240], checkHue: ([r, g, b]) => r > g && b > g },
              { name: "yellow", rgb: [255, 242, 204], checkHue: ([r, g, b]) => r > b && g > b },
              { name: "gray", rgb: [224, 224, 224], checkHue: () => true },
            ];

            for (const box of pastelBoxes) {
              const mapped = paperReaderMapDarkRGBTuple(...box.rgb, "fill");
              const contrast = paperReaderContrastRatio(mapped, fg);
              assert.ok(contrast >= 6.0, `${box.name} vs fg contrast ${contrast} must be >= 6.0`);
              assert.ok(box.checkHue(mapped), `${box.name} hue was not preserved: ${mapped}`);
            }

            const midGray = paperReaderMapDarkRGBTuple(138, 142, 148, "fill");
            assert.ok(paperReaderContrastRatio(midGray, fg) >= 4.0, "mid-gray vs fg contrast must be >= 4.0");

            const navyIcon = paperReaderMapDarkRGBTuple(26, 43, 76, "fill");
            assert.ok(paperReaderContrastRatio(navyIcon, bg) >= 4.5, "navy icon vs bg contrast must be >= 4.5");

            const darkBadge = paperReaderMapDarkRGBTuple(44, 62, 80, "fill");
            const invertedWhite = paperReaderMapDarkRGBTuple(255, 255, 255, "fill");
            assert.ok(paperReaderContrastRatio(darkBadge, invertedWhite) >= 4.5, "dark badge vs white text must be >= 4.5");

            const grayRamp = [0, 32, 64, 96, 128, 160, 192, 224, 255];
            const mappedLuminances = grayRamp.map(v => paperReaderRelativeLuminance(...paperReaderMapDarkRGBTuple(v, v, v, "fill")));
            for (let i = 1; i < mappedLuminances.length; i += 1) {
              assert.ok(mappedLuminances[i] < mappedLuminances[i - 1], "Gray luminance mapping must be strictly monotonically decreasing");
            }

            assert.equal(paperReaderMapDarkCSSColor("#fff", "background"), "#262a33");
            assert.equal(paperReaderMapDarkCSSColor("#000000", "fill"), "#e0e4ec");
            assert.equal(paperReaderMapDarkCSSColor("rgb(234, 214, 200)", "fill"), paperReaderMapDarkRGBColor(234, 214, 200, "fill"));
            const mappedRgba = paperReaderMapDarkCSSColor("rgba(234, 214, 200, 0.5)", "fill");
            assert.match(mappedRgba, /^rgba\\(\\d+, \\d+, \\d+, 0\\.5\\)$/);
            assert.equal(paperReaderMapDarkCSSColor("transparent", "fill"), "transparent");
            """

            let process = Process()
            process.executableURL = URL(fileURLWithPath: nodeExecutable)
            process.arguments = ["--input-type=module", "-e", jsVerification, mapperFileURL.path]
            let stderrPipe = Pipe()
            process.standardError = stderrPipe
            try process.run()
            process.waitUntilExit()
            let errText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            try expect(process.terminationStatus == 0, "Node dark color mapper verification failed: \(errText)")
        }

        print("· Dark PDF.js OKLab 配色映射资源与对比度契约冒烟检查通过")
    }

    @MainActor
    private static func testReaderAppearancePresetsAndDynamicColorMapper() async throws {
        // 1. 验证预设解析、参数区间钳制、暖色/对比度单调性与扫描滤镜生成
        let defaultSettings = ReaderAppearanceSettings.default
        let followLight = defaultSettings.resolvedPalette(forDarkAppearance: false)
        let followDark = defaultSettings.resolvedPalette(forDarkAppearance: true)
        try expect(followLight.concretePreset == .classicLight, "跟随外观浅色应解析为原色浅纸")
        try expect(!followLight.usesPDFJSThemedRenderer, "原色浅纸默认无微调应保持原生 PDFKit")
        try expect(followDark.concretePreset == .classicDark, "跟随外观深色应解析为深邃灰蓝")
        try expect(followDark.background.hexString == "#262a33", "深邃灰蓝背景应匹配 #262a33")
        try expect(followDark.foreground.hexString == "#e0e4ec", "深邃灰蓝前景应匹配 #e0e4ec")
        try expect(followDark.scannedDarkCSSFilter == nil, "经典深色默认保持原始扫描页 CSS 滤镜")

        var tunedLight = ReaderAppearanceSettings(preset: .classicLight)
        tunedLight.warmth = 0.20
        try expect(tunedLight.resolvedPalette(forDarkAppearance: false).usesPDFJSThemedRenderer, "微调原色浅纸后应切换至 PDF.js 柔和调色渲染")

        let softWarmDark = ReaderAppearanceSettings(preset: .softWarmDark).resolvedPalette(forDarkAppearance: true)
        try expect(softWarmDark.isDarkSurface, "柔光暖炭应为深色纸面")
        try expect(softWarmDark.usesPDFJSThemedRenderer, "柔光暖炭应启用 PDF.js 渲染")
        try expect((5.5...7.2).contains(softWarmDark.contrastRatio), "柔光暖炭对比度应落在柔和护眼区间 5.5~7.2，实际为 \(softWarmDark.contrastRatio)")
        try expect(softWarmDark.foreground.relativeLuminance < followDark.foreground.relativeLuminance, "柔光暖炭文字亮度应低于经典深邃灰蓝")
        try expect(softWarmDark.scannedDarkCSSFilter != nil, "柔光暖炭应生成暖色柔和扫描页滤镜")

        let warmPaper = ReaderAppearanceSettings(preset: .warmPaper).resolvedPalette(forDarkAppearance: true)
        try expect(!warmPaper.isDarkSurface, "护眼暖纸应保持正极性（浅底深字）")
        try expect(warmPaper.usesPDFJSThemedRenderer, "护眼暖纸应启用 PDF.js 渲染")
        try expect(warmPaper.background.relativeLuminance < 0.72, "护眼暖纸应为低亮度纸底")
        try expect(warmPaper.contrastRatio >= 7.0, "护眼暖纸文字对比度应清晰 (>= 7.0)")

        let lowContrast = ReaderAppearanceSettings(preset: .softWarmDark, textContrast: 0.70).resolvedPalette(forDarkAppearance: true)
        let highContrast = ReaderAppearanceSettings(preset: .softWarmDark, textContrast: 1.15).resolvedPalette(forDarkAppearance: true)
        try expect(highContrast.contrastRatio > softWarmDark.contrastRatio && softWarmDark.contrastRatio > lowContrast.contrastRatio, "文字对比度滑块应单调调节对比度")

        let sanitized = ReaderAppearanceSettings(
            preset: .warmPaper,
            textContrast: .nan,
            paperBrightness: 3.0,
            warmth: -5.0,
            focusBand: ReaderFocusBandSettings(
                isEnabled: true,
                followCursor: false,
                bandHeight: 500,
                dimOpacity: 1.5,
                edgeFeather: -10,
                fixedVerticalRatio: 1.5,
                showsGuideLine: true
            )
        ).sanitized()
        try expect(ReaderFocusBandSettings.dimOpacityRange == 0.0...1.0, "上下压暗强度范围应为 0%–100%")
        try expect(sanitized.textContrast == 1.0, "非有限对比度应回退至 1.0")
        try expect(sanitized.paperBrightness == ReaderAppearanceSettings.paperBrightnessRange.upperBound, "纸面亮度应钳制到上限")
        try expect(sanitized.warmth == ReaderAppearanceSettings.warmthRange.lowerBound, "色温应钳制到下限")
        try expect(sanitized.focusBand.bandHeight == ReaderFocusBandSettings.bandHeightRange.upperBound, "聚焦带高度应钳制")
        try expect(sanitized.focusBand.dimOpacity == 1.0, "压暗强度应钳制到 1.0")
        try expect(ReaderFocusBandSettings(dimOpacity: 0.0).sanitized().dimOpacity == 0.0, "压暗强度 0% 应保留为 0.0")
        try expect(ReaderFocusBandSettings(dimOpacity: 1.0).sanitized().dimOpacity == 1.0, "压暗强度 100% 应保留为 1.0")
        try expect(sanitized.focusBand.edgeFeather == ReaderFocusBandSettings.edgeFeatherRange.lowerBound, "羽化宽度应钳制")
        try expect(sanitized.focusBand.fixedVerticalRatio == ReaderFocusBandSettings.fixedVerticalRatioRange.upperBound, "固定垂直比例应钳制")

        // 2. 验证 ThemeManager 持久化读写隔离 UserDefaults
        let suiteName = "ReaderAppearanceSmoke-\(UUID().uuidString)"
        let defaults = try expectUnwrapped(UserDefaults(suiteName: suiteName), "应创建隔离 UserDefaults")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = ThemeManager(userDefaults: defaults)
        let persistedTarget = ReaderAppearanceSettings(
            preset: .softWarmDark,
            textContrast: 0.85,
            paperBrightness: 0.94,
            warmth: 0.20,
            focusBand: ReaderFocusBandSettings(
                isEnabled: true,
                followCursor: false,
                bandHeight: 160,
                dimOpacity: 0.28,
                edgeFeather: 44,
                fixedVerticalRatio: 0.52,
                showsGuideLine: true
            )
        )
        manager.readerAppearance = persistedTarget
        let reloaded = ThemeManager(userDefaults: defaults)
        try expect(reloaded.readerAppearance == persistedTarget, "ThemeManager 应完整持久化并恢复阅读背景与聚焦带设置")

        // 3. 验证运行期分发的 dark_color_mapper.mjs 动态主题切换与缓存清理
        let tempRoot = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let pdfURL = tempRoot.appendingPathComponent("theme-contract.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: pdfURL)

        let runtimeService = PDFJSRuntimeService(
            temporaryDirectory: tempRoot,
            runtimeID: UUID(uuidString: "00000000-0000-0000-0000-000000000E5B")!
        )
        defer { runtimeService.cleanupRuntimeFiles() }
        _ = try runtimeService.prepareViewer(documentURL: pdfURL, currentPage: 0, zoomScale: 1)

        let viewerHTMLResp = try runtimeService.resourceResponse(
            for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.html")!
        )
        let viewerHTML = String(data: viewerHTMLResp.data, encoding: .utf8) ?? ""
        try expect(viewerHTML.contains(#"data-paper-polarity="light""#), "viewer.html 应支持正极性浅底样式")
        try expect(viewerHTML.contains("paperReaderScannedLightPage"), "viewer.html 应支持浅色暖纸扫描页染色")

        let viewerJSResp = try runtimeService.resourceResponse(
            for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!
        )
        let viewerJS = String(data: viewerJSResp.data, encoding: .utf8) ?? ""
        try expect(viewerJS.contains("paperReaderApplyTheme"), "viewer.js 应暴露 paperReaderApplyTheme 动态主题入口")
        try expect(viewerJS.contains("blankSpaceClicked"), "viewer.js 应向宿主回传 blankSpaceClicked 空白点击消息")
        try expect(viewerJS.contains("viewportScrolled"), "viewer.js 应在滚动时发送 viewportScrolled 通知")

        // 2.5 验证专注框空白处快捷开关状态机
        var quickToggle = ReaderFocusBandQuickToggleState()
        quickToggle.handleBlankSpaceClick(x: 100, y: 120, modeEnabled: false, hasBlockingOverlay: false)
        try expect(!quickToggle.isQuickToggleVisible, "未开启专注框时点击空白不应弹出快捷开关")
        quickToggle.handleBlankSpaceClick(x: 100, y: 120, modeEnabled: true, hasBlockingOverlay: false)
        try expect(quickToggle.isQuickToggleVisible && quickToggle.buttonTitle == "关闭专注框", "开启专注框后首次点击空白应显示「关闭专注框」")
        quickToggle.toggleFocusBand()
        try expect(quickToggle.isTemporarilyPaused && !quickToggle.isQuickToggleVisible && !quickToggle.isOverlayVisible(modeEnabled: true, isRegionCropMode: false), "点击关闭后应暂停专注框并收起悬浮按钮")
        quickToggle.handleBlankSpaceClick(x: 140, y: 180, modeEnabled: true, hasBlockingOverlay: false)
        try expect(quickToggle.isQuickToggleVisible && quickToggle.buttonTitle == "打开专注框", "暂停状态下点击空白应显示「打开专注框」")
        quickToggle.handleBlankSpaceClick(x: 160, y: 200, modeEnabled: true, hasBlockingOverlay: false)
        try expect(!quickToggle.isQuickToggleVisible && quickToggle.isTemporarilyPaused, "再次点击空白应仅收起快捷按钮")
        quickToggle.handleBlankSpaceClick(x: 140, y: 180, modeEnabled: true, hasBlockingOverlay: false)
        quickToggle.toggleFocusBand()
        try expect(!quickToggle.isTemporarilyPaused && quickToggle.isOverlayVisible(modeEnabled: true, isRegionCropMode: false), "点击打开后应恢复专注框")
        quickToggle.syncMasterSwitch(enabled: false)
        try expect(!quickToggle.isTemporarilyPaused && !quickToggle.isQuickToggleVisible, "关闭总开关应复位快捷状态")

        let mapperFileURL = runtimeService.runtimeDirectory
            .appendingPathComponent("pdfjs", isDirectory: true)
            .appendingPathComponent("build", isDirectory: true)
            .appendingPathComponent("dark_color_mapper.mjs")

        let nodeExecutable: String? = {
            let candidates = ["/opt/homebrew/bin/node", "/usr/local/bin/node"]
            if let direct = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
                return direct
            }
            let which = Process()
            which.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            which.arguments = ["which", "node"]
            let pipe = Pipe()
            which.standardOutput = pipe
            which.standardError = Pipe()
            if (try? which.run()) != nil {
                which.waitUntilExit()
                if which.terminationStatus == 0 {
                    let path = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if let path, !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) {
                        return path
                    }
                }
            }
            return nil
        }()

        if let nodeExecutable {
            let softWarmPayload = softWarmDark.jsPayloadJSON()
            let warmPaperPayload = warmPaper.jsPayloadJSON()
            let jsScript = """
            import assert from "node:assert/strict";
            import { pathToFileURL } from "node:url";

            const mapper = await import(pathToFileURL(process.argv[1]).href);
            const {
              paperReaderSetActiveTheme,
              paperReaderGetActiveForegroundHex,
              paperReaderRelativeLuminance,
              paperReaderMapDarkRGBTuple,
              paperReaderMapDarkRGBColor,
            } = mapper;

            const softWarm = JSON.parse(process.argv[2]);
            const warmPaper = JSON.parse(process.argv[3]);

            paperReaderSetActiveTheme(softWarm);
            assert.equal(paperReaderGetActiveForegroundHex(), softWarm.foregroundHex);
            assert.equal(paperReaderMapDarkRGBColor(255, 255, 255, "background"), softWarm.backgroundHex);
            assert.equal(paperReaderMapDarkRGBColor(0, 0, 0, "fill"), softWarm.foregroundHex);
            const grayRamp = [0, 64, 128, 192, 255];
            const darkRamp = grayRamp.map(v => paperReaderRelativeLuminance(...paperReaderMapDarkRGBTuple(v, v, v, "fill")));
            for (let i = 1; i < darkRamp.length; i += 1) {
              assert.ok(darkRamp[i] < darkRamp[i - 1], "Soft warm dark gray ramp must be strictly decreasing");
            }

            paperReaderSetActiveTheme(warmPaper);
            assert.equal(paperReaderGetActiveForegroundHex(), warmPaper.foregroundHex);
            assert.equal(paperReaderMapDarkRGBColor(255, 255, 255, "background"), warmPaper.backgroundHex);
            assert.equal(paperReaderMapDarkRGBColor(0, 0, 0, "fill"), warmPaper.foregroundHex);
            const lightRamp = grayRamp.map(v => paperReaderRelativeLuminance(...paperReaderMapDarkRGBTuple(v, v, v, "fill")));
            for (let i = 1; i < lightRamp.length; i += 1) {
              assert.ok(lightRamp[i] > lightRamp[i - 1], "Warm paper gray ramp must be strictly increasing");
            }

            paperReaderSetActiveTheme(null);
            assert.equal(paperReaderGetActiveForegroundHex(), "#e0e4ec");
            assert.equal(paperReaderMapDarkRGBColor(255, 255, 255, "background"), "#262a33");
            """

            let process = Process()
            process.executableURL = URL(fileURLWithPath: nodeExecutable)
            process.arguments = ["--input-type=module", "-e", jsScript, mapperFileURL.path, softWarmPayload, warmPaperPayload]
            let stderrPipe = Pipe()
            process.standardError = stderrPipe
            try process.run()
            process.waitUntilExit()
            let errText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            try expect(process.terminationStatus == 0, "Node dynamic paper theme verification failed: \(errText)")
        }

        print("· 阅读背景预设、微调参数、聚焦带设置与 PDF.js 动态主题冒烟检查通过")
    }

    private static func testModelConfigMultiModelChatPreferencesAndThinkingEffort() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let chatSessionColumns = try database.query("PRAGMA table_info(chat_sessions);")
            .compactMap { row -> String? in
                guard case .text(let name)? = row["name"] else { return nil }
                return name
            }
        try expect(chatSessionColumns.contains("thinking_effort"), "SQLite V24 migration should add thinking_effort column to chat_sessions")

        let modelRepo = SQLiteModelProfileRepository(database: database)
        let keychain = SmokeKeychainService()
        try await runModelSettingsTwoModelSaveSmoke(modelRepo: modelRepo, keychain: keychain)

        let listedProfiles = try await modelRepo.list()
        let chatProfiles = try await modelRepo.chatEnabledProfiles()
        try expect(listedProfiles.count == 2 && chatProfiles.count == 2, "SQLite list() and chatEnabledProfiles() should both return all 2 configured models")
        for profile in chatProfiles {
            try expect(profile.temperature == 0.2, "Model temperature should be fixed at 0.2")
            try expect(profile.maxTokens == nil, "Model maxTokens should remain unlimited (nil)")
            try expect(profile.allowsThinking && profile.isEnabledInChat, "Models should always enable thinking and chat visibility")
        }

        guard let secondProfile = listedProfiles.first(where: { $0.modelName == "claude-sonnet-4-6" }) else {
            throw SmokeTestFailure("Expected second saved profile claude-sonnet-4-6")
        }

        // 2. 验证 ChatPreferences 与 ChatSession thinkingEffort 在 SQLite 中往返持久化
        let preferencesRepo = SQLiteChatPreferencesRepository(database: database)
        let savePreferencesUseCase = SaveChatPreferencesUseCase(repository: preferencesRepo)
        let loadPreferencesUseCase = LoadChatPreferencesUseCase(repository: preferencesRepo)

        try await savePreferencesUseCase.update(
            lastModelProfileID: secondProfile.id,
            updateModelProfileID: true,
            lastThinkingEffort: .xhigh
        )
        let loadedPreferences = try await loadPreferencesUseCase.execute()
        try expect(loadedPreferences.lastModelProfileID == secondProfile.id, "ChatPreferences should persist lastModelProfileID")
        try expect(loadedPreferences.lastThinkingEffort == .xhigh, "ChatPreferences should persist lastThinkingEffort")

        let paperRepo = SQLitePaperRepository(database: database)
        let chatRepo = SQLiteChatRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "smoke-model-config-paper",
            title: "Thinking Effort Persistence Paper",
            authors: [],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepo.insert(paper)

        let createSessionUseCase = CreateChatSessionUseCase(chatRepository: chatRepo)
        let createdChat = try await createSessionUseCase.execute(
            paperID: paper.id,
            paperTitle: paper.title,
            projectID: nil,
            modelProfileID: loadedPreferences.lastModelProfileID,
            thinkingEnabled: true,
            thinkingEffort: loadedPreferences.lastThinkingEffort
        )
        let persistedSession = try await chatRepo.findSession(id: createdChat.session.id)
        try expect(persistedSession?.modelProfileID == secondProfile.id, "Created session should persist selected modelProfileID")
        try expect(persistedSession?.thinkingEnabled == true, "Created session should persist thinkingEnabled=true")
        try expect(persistedSession?.thinkingEffort == .xhigh, "Created session should persist thinkingEffort=.xhigh")

        // 3. 验证 4 档推理强度滑块几何往返计算
        for effort in LLMThinkingEffort.allCases {
            let centerX = ThinkingEffortSliderGeometry.thumbCenterX(
                for: effort,
                trackWidth: 262,
                thumbDiameter: 26,
                edgeInset: 2
            )
            let resolvedEffort = ThinkingEffortSliderGeometry.effort(
                forLocationX: centerX,
                trackWidth: 262,
                thumbDiameter: 26,
                edgeInset: 2
            )
            try expect(resolvedEffort == effort, "Slider geometry should round-trip effort \(effort.rawValue)")
        }

        // 4. 验证 DefaultLLMGateway 使用最近对话偏好回退、忽略旧版 allowsThinking=false，并强制 temperature=0.2 与无限输出
        let legacyReasoningProfile = ModelProfile(
            id: "smoke-legacy-reasoning",
            displayName: "OpenAI · gpt-5.4",
            providerKind: .openAI,
            baseURL: "https://example.test/v1",
            modelName: "gpt-5.4",
            apiKeyRef: "model-profile-smoke-legacy-reasoning",
            temperature: 0.9,
            maxTokens: 1234,
            isDefault: false,
            allowsThinking: false,
            isEnabledInChat: false,
            createdAt: now,
            updatedAt: now.addingTimeInterval(1)
        )
        let nonReasoningProfile = ModelProfile(
            id: "smoke-non-reasoning",
            displayName: "OpenAI · gpt-4.1-mini",
            providerKind: .openAI,
            baseURL: "https://example.test/v1",
            modelName: "gpt-4.1-mini",
            apiKeyRef: "model-profile-smoke-non-reasoning",
            temperature: 0.9,
            maxTokens: 2048,
            isDefault: false,
            allowsThinking: false,
            isEnabledInChat: false,
            createdAt: now,
            updatedAt: now.addingTimeInterval(2)
        )
        try await modelRepo.upsert(legacyReasoningProfile)
        try await modelRepo.upsert(nonReasoningProfile)
        try keychain.saveSecret("sk-legacy-reason", service: KeychainConstants.service, account: "model-profile-smoke-legacy-reasoning")
        try keychain.saveSecret("sk-non-reason", service: KeychainConstants.service, account: "model-profile-smoke-non-reasoning")

        try await savePreferencesUseCase.update(
            lastModelProfileID: legacyReasoningProfile.id,
            updateModelProfileID: true,
            lastThinkingEffort: .xhigh
        )

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SmokeModelConfigURLProtocol.self]
        let session = URLSession(configuration: configuration)

        nonisolated(unsafe) var capturedBodies: [String: String] = [:]
        let captureLock = NSLock()
        defer { SmokeModelConfigURLProtocol.handler = nil }

        SmokeModelConfigURLProtocol.handler = { request in
            let body = try smokeRequestBodyData(from: request)
            guard let json = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let model = json["model"] as? String else {
                throw SmokeTestFailure("Invalid request JSON payload in SmokeModelConfigURLProtocol")
            }
            captureLock.lock()
            capturedBodies[model] = String(data: body, encoding: .utf8) ?? ""
            captureLock.unlock()

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let payload = Data("""
            {"id":"resp-smoke","model":"\(model)","status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"ok"}]}]}
            """.utf8)
            return (response, payload)
        }

        let gateway = DefaultLLMGateway(
            modelProfileRepository: modelRepo,
            keychainService: keychain,
            chatPreferencesRepository: preferencesRepo,
            urlSession: session
        )
        let firstReply = try await gateway.complete(request: LLMGatewayRequest(
            modelProfileID: nil,
            thinkingEnabled: true,
            thinkingEffort: .xhigh,
            context: LLMContext(messages: [LLMMessage(role: .user, content: "Analyze")], contextRefs: [])
        ))
        try expect(firstReply.content == "ok", "Gateway should complete fallback reasoning request")

        let secondReply = try await gateway.complete(request: LLMGatewayRequest(
            modelProfileID: nonReasoningProfile.id,
            thinkingEnabled: true,
            thinkingEffort: .high,
            context: LLMContext(messages: [LLMMessage(role: .user, content: "Summarize")], contextRefs: [])
        ))
        try expect(secondReply.content == "ok", "Gateway should complete non-reasoning request with fixed 0.2 temperature")

        let reasoningBody = capturedBodies["gpt-5.4"] ?? ""
        guard let reasoningJSON = try JSONSerialization.jsonObject(with: Data(reasoningBody.utf8)) as? [String: Any] else {
            throw SmokeTestFailure("Missing captured payload for gpt-5.4")
        }
        try expect((reasoningJSON["reasoning"] as? [String: Any])?["effort"] as? String == "xhigh", "gpt-5.4 should receive reasoning.effort=xhigh even when legacy allowsThinking=false, body=\(reasoningBody)")
        try expect(reasoningJSON["max_output_tokens"] == nil, "gpt-5.4 should keep unlimited output, body=\(reasoningBody)")
        try expect(reasoningJSON["temperature"] == nil, "Reasoning model gpt-5.4 should omit temperature, body=\(reasoningBody)")

        let nonReasoningBody = capturedBodies["gpt-4.1-mini"] ?? ""
        guard let nonReasoningJSON = try JSONSerialization.jsonObject(with: Data(nonReasoningBody.utf8)) as? [String: Any] else {
            throw SmokeTestFailure("Missing captured payload for gpt-4.1-mini")
        }
        let nonReasoningTemp = nonReasoningJSON["temperature"] as? Double
        try expect(nonReasoningTemp.map { abs($0 - 0.2) < 0.0001 } == true, "Non-reasoning gpt-4.1-mini should receive fixed temperature 0.2, body=\(nonReasoningBody)")
        try expect(nonReasoningJSON["reasoning"] == nil, "Non-reasoning gpt-4.1-mini should omit reasoning, body=\(nonReasoningBody)")
        try expect(nonReasoningJSON["max_output_tokens"] == nil, "gpt-4.1-mini should keep unlimited output, body=\(nonReasoningBody)")

        // 5. 验证文本框粘贴清洗工具
        try expect(
            APIKeyPasteSanitizer.sanitizePastedText("  https://api.example.com/v1\r\n ") == "https://api.example.com/v1",
            "Paste sanitizer should trim surrounding whitespace and strip line breaks"
        )

        print("· 多模型显示、全输入框粘贴清洗、推理强度滑块与对话偏好持久化冒烟检查通过")
    }

    @MainActor
    private static func runModelSettingsTwoModelSaveSmoke(
        modelRepo: SQLiteModelProfileRepository,
        keychain: SmokeKeychainService
    ) async throws {
        let settingsVM = ModelSettingsViewModel(
            loadModelProfilesUseCase: LoadModelProfilesUseCase(repository: modelRepo, keychainService: keychain),
            saveModelProfileUseCase: SaveModelProfileUseCase(repository: modelRepo, keychainService: keychain),
            deleteModelProfileUseCase: DeleteModelProfileUseCase(repository: modelRepo, keychainService: keychain)
        )
        await settingsVM.load()

        // 1. 连续保存两个模型并验证都能持久化且不被过滤或覆盖
        settingsVM.startNewProfile()
        settingsVM.providerKind = .openAI
        settingsVM.modelName = "gpt-5.4"
        settingsVM.apiKey = "sk-smoke-first"
        await settingsVM.save()

        try expect(settingsVM.errorMessage == nil, "Saving first model should succeed without error")
        try expect(settingsVM.selectedProfileID == nil, "Saving first model should immediately reset selectedProfileID")
        try expect(settingsVM.profiles.count == 1, "First model should appear in ModelSettingsViewModel.profiles")

        settingsVM.providerKind = .anthropic
        settingsVM.modelName = "claude-sonnet-4-6"
        settingsVM.apiKey = "sk-smoke-second"
        await settingsVM.save()

        try expect(settingsVM.errorMessage == nil, "Saving second model should succeed without error")
        try expect(settingsVM.profiles.count == 2, "Both added models should remain visible in settings")
    }

    private static func testLocalFileKeychainServicePersistenceAndPermissions() throws {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paperreader-local-secrets-smoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let storage = LocalFileStorageService(baseURL: baseURL)
        let expectedURL = baseURL.appendingPathComponent(LocalFileKeychainService.defaultRelativePath).standardizedFileURL
        let service = try LocalFileKeychainService(fileStorageService: storage)

        try expect(service.fileURL == expectedURL, "LocalFileKeychainService should resolve under base storage directory")
        let missingSecret = try service.readSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key")
        try expect(
            missingSecret == nil,
            "Missing secrets file should return nil without creating file"
        )
        let missingExists = try service.secretExists(service: KeychainConstants.translationService, account: "translation-llm-api-key")
        try expect(
            missingExists == false,
            "Missing secrets file should report false for secretExists"
        )
        try service.deleteSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key")
        try expect(
            !FileManager.default.fileExists(atPath: expectedURL.path),
            "Missing file read/delete should not eagerly create secrets.json"
        )

        try service.saveSecret("smoke-trans-key", service: KeychainConstants.translationService, account: "translation-llm-api-key")
        try service.saveSecret("smoke-model-key", service: KeychainConstants.service, account: "model-profile-smoke")

        let reloaded = try LocalFileKeychainService(fileStorageService: storage)
        let reloadedTransKey = try reloaded.readSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key")
        try expect(
            reloadedTransKey == "smoke-trans-key",
            "Reloaded service should read translation API key"
        )
        let reloadedModelKey = try reloaded.readSecret(service: KeychainConstants.service, account: "model-profile-smoke")
        try expect(
            reloadedModelKey == "smoke-model-key",
            "Reloaded service should read model profile API key"
        )
        let reloadedTransExists = try reloaded.secretExists(service: KeychainConstants.translationService, account: "translation-llm-api-key")
        try expect(
            reloadedTransExists,
            "Reloaded service should report secretExists == true"
        )

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: expectedURL.deletingLastPathComponent().path)
        let dirPerm = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
        try expect((dirPerm & 0o777) == 0o700, "Credentials directory should use 0700 permissions, got \(String(dirPerm, radix: 8))")

        let fileAttrs = try FileManager.default.attributesOfItem(atPath: expectedURL.path)
        let filePerm = (fileAttrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
        try expect((filePerm & 0o777) == 0o600, "Credentials file should use 0600 permissions, got \(String(filePerm, radix: 8))")

        try service.saveSecret("smoke-trans-key-v2", service: KeychainConstants.translationService, account: "translation-llm-api-key")
        let updatedTransKey = try reloaded.readSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key")
        try expect(
            updatedTransKey == "smoke-trans-key-v2",
            "Updating existing slot should overwrite previous secret"
        )

        try service.deleteSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key")
        let deletedTransKey = try reloaded.readSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key")
        try expect(
            deletedTransKey == nil,
            "Deleted translation secret should return nil"
        )
        let keptModelKey = try reloaded.readSecret(service: KeychainConstants.service, account: "model-profile-smoke")
        try expect(
            keptModelKey == "smoke-model-key",
            "Deleting one service account should keep other services intact"
        )
        try service.deleteSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key")

        let rawData = try Data(contentsOf: expectedURL)
        let json = try JSONSerialization.jsonObject(with: rawData) as? [String: Any]
        let secretsDict = json?["secrets"] as? [String: Any]
        try expect(secretsDict?[KeychainConstants.translationService] == nil, "Empty service dictionary should be pruned after deletion")

        try Data("{corrupted-json".utf8).write(to: expectedURL)
        var threwCredentialError = false
        do {
            _ = try reloaded.readSecret(service: KeychainConstants.service, account: "model-profile-smoke")
        } catch AppError.credential {
            threwCredentialError = true
        }
        try expect(threwCredentialError, "Corrupted secrets.json should throw AppError.credential")

        print("· 本机受限凭据文件读写、权限（0700/0600）、删除清理与损坏容错冒烟检查通过")
    }

    @MainActor
    private static func testReaderFullTextTranslationCompletionAutoDismiss() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }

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
        let keychain = SmokeKeychainService()

        let sourcePDF = baseURL.appendingPathComponent("fulltext-source.pdf")
        try writeTextPDF(to: sourcePDF, lines: ["Attention is all you need."], metadataTitle: "Completion Smoke Paper")
        let importPaper = ImportPaperUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage
        )
        let paper = try await importPaper.execute(sourceURL: sourcePDF)
        let mainAttachmentID = try expectUnwrapped(paper.mainAttachmentID, "Main attachment ID should exist")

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
        let contextBuilder = SmokeToolLoopContextBuilder()
        let llmGateway = SmokeStreamingNoteGateway()
        let importSupplementary = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            warmIndexUseCase: warmPaper
        )
        let translateFullText = TranslatePaperFullTextUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            layoutExtractionService: PDFKitLayoutExtractionService(),
            translationEngine: SmokeCapturingDocumentTranslationEngine(),
            composer: DefaultTranslatedPDFComposer(),
            importSupplementaryAttachmentUseCase: importSupplementary,
            highFidelityEngine: nil,
            workspace: SystemTranslationWorkspace(),
            translationSettingsRepository: settingsRepo
        )

        let viewModel = ReaderViewModel(
            paperID: paper.id,
            attachmentID: mainAttachmentID,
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
            translateSelectionUseCase: TranslateSelectionUseCase(
                translationProvider: SmokeStaticTranslationProvider(label: "翻译结果")
            ),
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
            fullTextTranslationCompletionDisplayNanoseconds: 120_000_000
        )

        await viewModel.load()
        try expect(viewModel.allAttachments.count == 1, "Initial paper should have 1 attachment before full-text translation")

        viewModel.startFullTextTranslation()

        var firstOutcome: PDFTranslationOutcome?
        for _ in 0..<250 {
            if case .completed(let outcome) = viewModel.fullTextTranslationState {
                firstOutcome = outcome
                break
            }
            if case .failed(let message) = viewModel.fullTextTranslationState {
                throw SmokeTestFailure("Full-text translation unexpectedly failed: \(message)")
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let completedOutcome = try expectUnwrapped(firstOutcome, "Full-text translation should reach .completed state")
        try expect(completedOutcome.attachment.paperID == paper.id, "Completed attachment should belong to the same paper")
        try expect(
            viewModel.allAttachments.contains(where: { $0.id == completedOutcome.attachment.id }),
            "ReaderViewModel.allAttachments should be refreshed with the translated PDF attachment"
        )

        var autoDismissedToIdle = false
        for _ in 0..<80 {
            if viewModel.fullTextTranslationState == .idle {
                autoDismissedToIdle = true
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try expect(autoDismissedToIdle, "Completed full-text translation state should auto-dismiss back to .idle")

        viewModel.startFullTextTranslation()
        var reachedSecondCompletion = false
        for _ in 0..<250 {
            if case .completed = viewModel.fullTextTranslationState {
                reachedSecondCompletion = true
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try expect(reachedSecondCompletion, "Second full-text translation should reach .completed before explicit cancel")
        viewModel.cancelFullTextTranslation()
        try expect(viewModel.fullTextTranslationState == .idle, "cancelFullTextTranslation should immediately reset .completed to .idle")

        print("· 全文翻译完成状态栏内提示自动消失与取消清理冒烟检查通过")
    }

    private static func testTranslationLayoutAndAuditFixes() async throws {
        // 1. 页码表达式规范化（中文逗号 + 连字符空格）
        try expect(
            TranslatePaperFullTextUseCase.normalizePagesExpression(" 1 - 3， 5 ") == "1-3,5",
            "normalizePagesExpression should normalize fullwidth commas and spaces"
        )
        try expect(
            TranslatePaperFullTextUseCase.normalizePagesExpression("   \n ") == nil,
            "normalizePagesExpression should treat blank string as nil"
        )
        let parsedPages = try TranslatePaperFullTextUseCase.parsePageIndices(" 1 - 2， 4 ")
        try expect(
            parsedPages == Set([0, 1, 3]),
            "parsePageIndices should support normalized Chinese commas and dash spacing"
        )

        // 2. 译入英文时的 CJK 源语言检测与去后缀标题还原
        try expect(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(
                sampleText: "本文提出一种谱比度量及其性质证明。",
                targetLanguage: "en"
            ) == "zh-CN",
            "detectSourceLanguage should detect Chinese source when target is English"
        )
        try expect(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(
                sampleText: "日本語の論文テキスト",
                targetLanguage: "en"
            ) == "ja",
            "detectSourceLanguage should detect Japanese source when target is English"
        )
        try expect(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(
                sampleText: "한국어 논문 텍스트",
                targetLanguage: "en"
            ) == "ko",
            "detectSourceLanguage should detect Korean source when target is English"
        )
        try expect(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(
                sampleText: "The spectral ratio is a bounded reparametrisation.",
                targetLanguage: "en"
            ) == "en",
            "detectSourceLanguage should keep English source for English papers"
        )
        try expect(
            BabelDOCPDFTranslationEngine.originalTitle(from: "Paper.zh-CN.dual") == "Paper",
            "originalTitle should strip .zh-CN.dual without watermark marker"
        )
        try expect(
            BabelDOCPDFTranslationEngine.originalTitle(from: "Paper.v2.mono") == "Paper.v2",
            "originalTitle should strip .mono while preserving version token"
        )

        // 3. CJK 全角标点后不保留多余空格（经 GoogleTranslationProvider 路径验证）
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: config)
        SmokeTranslationURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let payload = Data(#"[[["此外，  SPD 矩阵。\n i) 分离性：  d_SR","Furthermore, SPD matrices. i) separation: d_SR",null,null,1]],null,"en"]"#.utf8)
            return (response, payload)
        }
        defer { SmokeTranslationURLProtocol.handler = nil }

        let google = GoogleTranslationProvider(urlSession: session)
        let normalized = try await google.translate(request: TranslationRequest(
            text: "Furthermore, SPD matrices. i) separation: d_SR",
            targetLanguage: "zh-Hans"
        ))
        try expect(
            normalized.translatedText == "此外，SPD 矩阵。i)分离性：d_SR",
            "TranslationTextNormalizer should strip stray ASCII spaces after CJK punctuation, got: \(normalized.translatedText)"
        )

        // 4. 分栏块排序不受左栏首行缩进影响
        let layoutLines = [
            PDFLayoutLine(text: "Spanning Title Across Columns", rect: PDFLayoutRect(x: 50, y: 740, width: 510, height: 12)),
            PDFLayoutLine(text: "First indented left paragraph line 1.", rect: PDFLayoutRect(x: 92, y: 660, width: 198, height: 10)),
            PDFLayoutLine(text: "First indented left paragraph line 2.", rect: PDFLayoutRect(x: 92, y: 648, width: 198, height: 10)),
            PDFLayoutLine(text: "Second unindented left paragraph line 1.", rect: PDFLayoutRect(x: 72, y: 600, width: 218, height: 10)),
            PDFLayoutLine(text: "Second unindented left paragraph line 2.", rect: PDFLayoutRect(x: 72, y: 588, width: 218, height: 10)),
            PDFLayoutLine(text: "Right column line 1.", rect: PDFLayoutRect(x: 320, y: 660, width: 220, height: 10)),
            PDFLayoutLine(text: "Right column line 2.", rect: PDFLayoutRect(x: 320, y: 648, width: 220, height: 10)),
            PDFLayoutLine(text: "Right column line 3.", rect: PDFLayoutRect(x: 320, y: 636, width: 220, height: 10))
        ]
        let grouped = PDFLayoutBlockGrouper.groupLines(lines: layoutLines, pageIndex: 0)
        try expect(
            grouped.map(\.text) == [
                "Spanning Title Across Columns",
                "First indented left paragraph line 1. First indented left paragraph line 2.",
                "Second unindented left paragraph line 1. Second unindented left paragraph line 2.",
                "Right column line 1. Right column line 2. Right column line 3."
            ],
            "PDFLayoutBlockGrouper should keep vertical reading order inside columns despite indentation"
        )

        // 5. Python sidecar 语法与纯函数校验
        let sidecarURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("PaperReaderCore/Resources/pdf-translation/pdf_translate_sidecar.py")
        try expect(
            FileManager.default.fileExists(atPath: sidecarURL.path),
            "pdf_translate_sidecar.py must exist at \(sidecarURL.path)"
        )
        if let pythonPath = ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"].first(where: {
            FileManager.default.isExecutableFile(atPath: $0)
        }) {
            let pyScript = """
            import importlib.util, py_compile, sys
            path = sys.argv[1]
            py_compile.compile(path, doraise=True)
            spec = importlib.util.spec_from_file_location("pdf_translate_sidecar", path)
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)

            assert mod.strip_thinking_blocks("<think>chain\\nof thought</think>\\n译文内容") == "译文内容"
            fp = type("FP", (), {"placeholder": "{v1}", "regex_pattern": r"{\\s*v\\s*1\\s*}"})()
            rp = type("RP", (), {"id": 2, "left_placeholder": "<style id='2'>", "right_placeholder": "</style>"})()
            assert mod.normalize_placeholder_variants("详见｛V 1｝与<style id=\\"2\\">文本</style>", [fp, rp]) == "详见{v1}与<style id='2'>文本</style>"
            assert mod.normalize_cjk_spacing("此外，  由于 矩阵。 分离性：  {v1}", "zh-CN") == "此外，由于矩阵。分离性：{v1}"

            inp = type("Inp", (), {"unicode": "In appendix {v2} we prove theory.{v1}", "placeholders": [
                type("FP", (), {"placeholder": "{v1}", "regex_pattern": r"{\\s*v\\s*1\\s*}"})(),
                type("FP", (), {"placeholder": "{v2}", "regex_pattern": r"{\\s*v\\s*2\\s*}"})(),
            ]})()
            recovered = mod.recover_missing_formula_placeholders(inp, "在附录中我们证明了该理论。")
            assert "{v1}" in recovered and recovered.endswith("{v1}")
            assert "{v2}" in recovered

            chunks = mod.split_bing_chunks("Alpha " + "word " * 180 + "{v12} tail.", max_chars=900)
            assert all(("{v12}" in c) or ("{v1" not in c and "12}" not in c) for c in chunks)
            assert mod._join_translated_chunks(["这是第一段。", "这是第二段。"], "zh-CN") == "这是第一段。这是第二段。"
            assert mod._is_reasoning_only_model("o3-mini") and mod._is_reasoning_only_model("deepseek/deepseek-reasoner")
            assert not mod._is_reasoning_only_model("gpt-4o-mini")
            assert "403" in mod.friendly_error(RuntimeError("HTTP 403 Forbidden"), "openai")
            assert "额度" in mod.friendly_error(RuntimeError("insufficient_quota"), "openai")
            """
            let process = Process()
            process.executableURL = URL(fileURLWithPath: pythonPath)
            process.arguments = ["-c", pyScript, sidecarURL.path]
            let stderrPipe = Pipe()
            process.standardError = stderrPipe
            try process.run()
            process.waitUntilExit()
            let errText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            try expect(process.terminationStatus == 0, "Python sidecar verification failed: \(errText)")
        }

        print("· 全文/划词翻译排版修复与回归检查通过")
    }
}

private struct SmokeThrowingVisualContextProvider: VisualContextProvider {
    func prepareCurrentVisual(paperID: String, attachmentID: String?, currentPage: Int) async throws -> PreparedVisualContextAsset {
        throw SmokeTestFailure("Should not prepare visual for empty paperID in project chat")
    }

    func release(asset: PreparedVisualContextAsset) async {}
}

private final class SmokeChunkCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks: [String] = []

    func append(_ chunk: String) {
        lock.lock()
        chunks.append(chunk)
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return chunks.count
    }

    var last: String? {
        lock.lock()
        defer { lock.unlock() }
        return chunks.last
    }
}

private final class SmokeStreamingNoteGateway: LLMGateway, @unchecked Sendable {
    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        LLMResponse(content: "# 笔记\n\n核心结论")
    }

    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        AsyncThrowingStream { continuation in
            continuation.yield(.textDelta("# 笔记\n\n"))
            continuation.yield(.textDelta("核心结论"))
            continuation.yield(.completed(LLMResponse(content: "# 笔记\n\n核心结论")))
            continuation.finish()
        }
    }
}

private struct SmokeGenericMCPService: MCPService {
    func activeTools(capability: MCPServerCapability?) async -> [LLMTool] { [] }
    func hasActiveServer(capability: MCPServerCapability) async -> Bool { false }
    func preferredToolName(capability: MCPServerCapability) async -> String? { nil }
    func executeTool(name: String, arguments: [String: LLMJSONValue], capability: MCPServerCapability?) async throws -> LLMToolResult {
        LLMToolResult(toolCallID: UUID().uuidString, toolName: name, content: "mcp-ok", isError: false)
    }
    func reloadServers() async throws {}
    func shutdown() async {}
}

private final class SmokeCapturingDocumentTranslationEngine: DocumentTranslationEngine, @unchecked Sendable {
    private(set) var lastTargetLanguage: String?

    func translate(texts: [String], targetLanguage: String) async throws -> [String?] {
        lastTargetLanguage = targetLanguage
        return texts.map { "[\(targetLanguage)] \($0)" }
    }
}

// MARK: - 高质量排版引擎测试辅助

/// 本地 OpenAI 兼容端点：只为端到端测试提供确定性译文，不参与产品逻辑。
private final class MockOpenAIEndpoint: @unchecked Sendable {
    private let process: Process

    private init(process: Process) {
        self.process = process
    }

    static func start() throws -> MockOpenAIEndpoint {
        let script = """
        import json, re
        from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self):
                length = int(self.headers.get("Content-Length", "0"))
                body = json.loads(self.rfile.read(length) or b"{}")
                messages = body.get("messages") or []
                text = messages[-1].get("content", "") if messages else ""
                cleaned = re.sub(r"\\s+", " ", text).strip()
                payload = {
                    "id": "chatcmpl-mock",
                    "object": "chat.completion",
                    "created": 0,
                    "model": body.get("model", "mock"),
                    "choices": [{"index": 0, "message": {"role": "assistant", "content": "【译文】" + cleaned[:80]}, "finish_reason": "stop"}],
                    "usage": {"prompt_tokens": 10, "completion_tokens": 10, "total_tokens": 20},
                }
                data = json.dumps(payload, ensure_ascii=False).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def log_message(self, *args):
                pass

        ThreadingHTTPServer(("127.0.0.1", 8799), Handler).serve_forever()
        """

        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paperreader-mock-openai-\(UUID().uuidString).py")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let python = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/PaperReader/Engines/pdf2zh-venv/bin/python")
        guard FileManager.default.isExecutableFile(atPath: python.path) else {
            throw SmokeTestFailure("未找到引擎虚拟环境，无法启动模拟端点。")
        }

        let process = Process()
        process.executableURL = python
        process.arguments = [scriptURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()

        // 等待端口就绪，最多 5 秒。
        for _ in 0..<50 {
            Thread.sleep(forTimeInterval: 0.1)
            if let url = URL(string: "http://127.0.0.1:8799/v1/chat/completions") {
                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = Data(#"{"model":"mock","messages":[{"role":"user","content":"ping"}]}"#.utf8)
                let semaphore = DispatchSemaphore(value: 0)
                let resultBox = StatusBox()
                URLSession.shared.dataTask(with: request) { _, response, _ in
                    resultBox.statusCode = (response as? HTTPURLResponse)?.statusCode
                    semaphore.signal()
                }.resume()
                _ = semaphore.wait(timeout: .now() + 1)
                if resultBox.statusCode == 200 {
                    return MockOpenAIEndpoint(process: process)
                }
            }
        }
        process.terminate()
        throw SmokeTestFailure("模拟端点未能在 5 秒内启动。")
    }

    func stop() {
        if process.isRunning {
            process.terminate()
        }
    }
}

private final class StatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Int?

    var statusCode: Int? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            storage = newValue
        }
    }
}

private final class SmokeModelConfigURLProtocol: URLProtocol {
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

private func smokeRequestBodyData(from request: URLRequest) throws -> Data {
    if let body = request.httpBody {
        return body
    }
    guard let stream = request.httpBodyStream else {
        throw AppError.llm("Missing request body.")
    }
    stream.open()
    defer { stream.close() }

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

private struct SmokeAppUpdateFeedStub: AppUpdateFeedService {
    let result: Result<AppReleaseInfo?, Error>

    func fetchLatestRelease() async throws -> AppReleaseInfo? {
        try result.get()
    }
}

private final class SmokeAppUpdateInstallStub: AppUpdateInstallService, @unchecked Sendable {
    var appliedPlans: [AppUpdateInstallPlan] = []
    var openedReleaseURLs: [URL] = []

    func downloadAndPrepareUpdate(
        release: AppReleaseInfo,
        architecture: AppArchitecture,
        onProgress: @escaping @Sendable (AppUpdateDownloadProgress) -> Void
    ) async throws -> AppUpdateInstallPlan {
        onProgress(AppUpdateDownloadProgress(receivedBytes: 50, totalBytes: 100))
        return .readyForSeamlessRelaunch(
            release: release,
            stagedAppURL: URL(fileURLWithPath: "/tmp/Staged/不读论文.app"),
            targetAppURL: URL(fileURLWithPath: "/Applications/不读论文.app")
        )
    }

    func applyPreparedUpdate(_ plan: AppUpdateInstallPlan) throws {
        appliedPlans.append(plan)
    }

    func openReleasePage(_ url: URL) {
        openedReleaseURLs.append(url)
    }

    func cleanupStagedFiles() {}
}

extension PaperReaderSmokeTests {
    @MainActor
    private static func testAppUpdateFeedVersionComparisonAssetSelectionAndViewModel() async throws {
        // 1. 语义版本号解析与排序
        guard let v010 = SemanticVersion(parsing: "0.1.0"),
              let v020Alpha = SemanticVersion(parsing: "v0.2.0-alpha.1"),
              let v020 = SemanticVersion(parsing: "v0.2.0"),
              let v120 = SemanticVersion(parsing: "1.2") else {
            throw SmokeTestFailure("SemanticVersion failed to parse valid version strings")
        }
        try expect(v010 < v020Alpha && v020Alpha < v020 && v020 < v120, "SemanticVersion ordering mismatch")
        try expect(SemanticVersion(parsing: "bad-ver") == nil, "Invalid version string should return nil")

        // 2. 通过 URLProtocol 桩验证 GitHubReleaseUpdateService（200 与 404 分支）
        let releaseJSON = #"""
        {
          "tag_name": "v0.2.0",
          "name": "v0.2.0",
          "body": "新增客户端无感自动更新",
          "html_url": "https://github.com/PotatoBoy-MMY/Unread/releases/tag/v0.2.0",
          "published_at": "2026-12-10T12:00:00Z",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "PaperReader-macos-0.2.0-x86_64.dmg",
              "browser_download_url": "https://github.com/PotatoBoy-MMY/Unread/releases/download/v0.2.0/PaperReader-macos-0.2.0-x86_64.dmg",
              "size": 1024
            },
            {
              "name": "PaperReader-macos-0.2.0-arm64.dmg",
              "browser_download_url": "https://github.com/PotatoBoy-MMY/Unread/releases/download/v0.2.0/PaperReader-macos-0.2.0-arm64.dmg",
              "size": 2048
            },
            {
              "name": "SHA256SUMS.txt",
              "browser_download_url": "https://github.com/PotatoBoy-MMY/Unread/releases/download/v0.2.0/SHA256SUMS.txt",
              "size": 128
            }
          ]
        }
        """#

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SmokeModelConfigURLProtocol.self]
        let stubSession = URLSession(configuration: config)
        defer { SmokeModelConfigURLProtocol.handler = nil }

        SmokeModelConfigURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(releaseJSON.utf8))
        }
        let feedService = GitHubReleaseUpdateService(session: stubSession)
        let fetchedRelease = try await feedService.fetchLatestRelease()
        try expect(fetchedRelease?.version == v020, "Fetched release version should equal v0.2.0")
        try expect(
            fetchedRelease?.preferredAsset(for: .arm64)?.name == "PaperReader-macos-0.2.0-arm64.dmg",
            "arm64 should prefer arm64 DMG asset"
        )
        try expect(
            fetchedRelease?.preferredAsset(for: .x86_64)?.name == "PaperReader-macos-0.2.0-x86_64.dmg",
            "x86_64 should prefer x86_64 DMG asset"
        )

        SmokeModelConfigURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
            return (response, Data())
        }
        let missingRelease = try await feedService.fetchLatestRelease()
        try expect(missingRelease == nil, "HTTP 404 should resolve as nil release without error")

        // 3. Bundle 校验、SHA-256 校验与开发态下载回退
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmokeAppUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let dummyApp = tempRoot.appendingPathComponent("不读论文.app", isDirectory: true)
        let dummyExecDir = dummyApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: dummyExecDir, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": AppBranding.bundleIdentifier,
            "CFBundleExecutable": AppBranding.executableName
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: dummyApp.appendingPathComponent("Contents/Info.plist"))
        let execFile = dummyExecDir.appendingPathComponent(AppBranding.executableName)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: execFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execFile.path)

        try MacOSAppUpdateInstallService.validateExtractedAppBundle(at: dummyApp)
        try expect(
            MacOSAppUpdateInstallService.resolveSeamlessTargetAppURL(bundleURL: dummyApp) == dummyApp.standardizedFileURL,
            "Writable .app bundle should be eligible for seamless replacement"
        )
        try expect(
            MacOSAppUpdateInstallService.resolveSeamlessTargetAppURL(
                bundleURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/abc/不读论文.app")
            ) == nil,
            "AppTranslocation bundle must not be replaced in-place"
        )

        let dmgBytes = Data("smoke-dmg-payload".utf8)
        let dmgSHA = SHA256.hash(data: dmgBytes).map { String(format: "%02x", $0) }.joined()
        let downloadsDir = tempRoot.appendingPathComponent("Downloads", isDirectory: true)
        let stagingDir = tempRoot.appendingPathComponent("Staging", isDirectory: true)

        let realInstallService = MacOSAppUpdateInstallService(
            currentBundleURLProvider: { URL(fileURLWithPath: "/tmp/PaperReader") },
            stagingRootURL: stagingDir,
            downloadsDirectoryProvider: { downloadsDir },
            fileDownloader: { _, dest, onProgress in
                onProgress(AppUpdateDownloadProgress(receivedBytes: Int64(dmgBytes.count), totalBytes: Int64(dmgBytes.count)))
                try dmgBytes.write(to: dest)
            },
            textDataFetcher: { _ in
                Data("\(dmgSHA)  PaperReader-macos-0.2.0-arm64.dmg\n".utf8)
            }
        )
        let plan = try await realInstallService.downloadAndPrepareUpdate(
            release: fetchedRelease!,
            architecture: .arm64,
            onProgress: { _ in }
        )
        guard case .downloadedForManualOpen(_, let downloadedDMG) = plan else {
            throw SmokeTestFailure("Non-.app dev runtime should fall back to saving DMG in Downloads")
        }
        try expect(FileManager.default.fileExists(atPath: downloadedDMG.path), "Downloaded DMG should exist in Downloads")

        // 4. AppUpdateViewModel 显隐与状态流转
        let upToDateVM = AppUpdateViewModel(
            checkUseCase: CheckForAppUpdateUseCase(
                feedService: SmokeAppUpdateFeedStub(result: .success(fetchedRelease)),
                currentVersionProvider: { "0.2.0" }
            ),
            performUseCase: PerformAppUpdateUseCase(installService: SmokeAppUpdateInstallStub())
        )
        await upToDateVM.checkForUpdates(userInitiated: false)
        try expect(!upToDateVM.shouldShowUpdateButton, "Button must stay hidden when current version is up to date")

        let installStub = SmokeAppUpdateInstallStub()
        let updateVM = AppUpdateViewModel(
            checkUseCase: CheckForAppUpdateUseCase(
                feedService: SmokeAppUpdateFeedStub(result: .success(fetchedRelease)),
                currentVersionProvider: { "0.1.0" }
            ),
            performUseCase: PerformAppUpdateUseCase(installService: installStub, architecture: .arm64)
        )
        await updateVM.checkForUpdates(userInitiated: false)
        try expect(updateVM.shouldShowUpdateButton, "Button should appear when cloud version is newer")
        try expect(updateVM.capsuleButtonTitle == "下载更新", "Initial capsule title should be 下载更新")
        updateVM.handleUpdateButtonTap()
        try await Task.sleep(nanoseconds: 120_000_000)
        try expect(updateVM.capsuleButtonTitle == "重启更新", "Prepared update should show 重启更新")
        try expect(updateVM.restartPromptRelease == fetchedRelease, "Prepared update should trigger restart prompt")
        updateVM.confirmRestartAndApply()
        try expect(installStub.appliedPlans.count == 1, "Confirming restart should invoke applyPreparedUpdate")

        print("· 自动更新检查、校验与界面状态冒烟检查通过")
    }

    @MainActor
    private static func testAppBrandIconResourceLoading() throws {
        guard let source = AppBrandIcon.loadNSImage() else {
            throw SmokeTestFailure("AppBrandIcon.loadNSImage() should load Resources/branding/AppIcon.png")
        }
        try expect(source.size.width > 0 && source.size.height > 0, "Brand icon dimensions must be positive")

        let sourceRep = (source.representations.first as? NSBitmapImageRep)
            ?? source.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }
        guard let sourceRep else {
            throw SmokeTestFailure("Brand icon must provide a readable NSBitmapImageRep")
        }
        try expect(sourceRep.pixelsWide == 1024 && sourceRep.pixelsHigh == 1024, "Brand icon bitmap dimensions should be 1024x1024")
        try expect(sourceRep.hasAlpha, "Brand icon must preserve alpha channel for transparent rounded corners")
        for (x, y) in [(0, 0), (1023, 0), (0, 1023), (1023, 1023)] {
            let cornerAlpha = sourceRep.colorAt(x: x, y: y)?.alphaComponent ?? -1
            try expect(cornerAlpha == 0, "Brand icon corner (\(x), \(y)) must be transparent")
        }
        let centerAlpha = sourceRep.colorAt(x: 512, y: 512)?.alphaComponent ?? 0
        try expect(centerAlpha > 0.99, "Brand icon center pixel must be opaque")

        guard let dock = AppBrandIcon.loadDockNSImage(pixelSize: 256) else {
            throw SmokeTestFailure("AppBrandIcon.loadDockNSImage(pixelSize: 256) should succeed")
        }
        try expect(dock.size.width == 256 && dock.size.height == 256, "Dock icon size should match requested pixelSize")
        let rep = dock.representations.first as? NSBitmapImageRep
        try expect(rep?.pixelsWide == 256 && rep?.pixelsHigh == 256, "Dock icon bitmap dimensions should be 256x256")
        print("· 品牌 Logo 资源加载与 Dock 图标生成冒烟检查通过")
    }

    private final class CountingProjectPageExtractor: PDFPageTextExtractionService, @unchecked Sendable {
        let extractorVersion = "counting-project-extractor.v1"
        private let lock = NSLock()
        private var _callCount = 0
        var callCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return _callCount
        }

        func pages(from url: URL) async throws -> [PaperTextPage] {
            lock.withLock { _callCount += 1 }
            return [PaperTextPage(pageIndex: 0, text: "Project indexing single pass verification content.")]
        }
    }

    private final class CountingProjectEmbeddingProvider: TextEmbeddingProvider, @unchecked Sendable {
        let providerID = "counting-embedding"
        let modelID = "fixture"
        let version = "counting-embedding.v1"
        private let lock = NSLock()
        private var _callCount = 0
        var callCount: Int {
            lock.withLock { _callCount }
        }

        func embeddings(for texts: [String]) async throws -> [TextEmbedding] {
            lock.withLock { _callCount += 1 }
            return texts.map { _ in TextEmbedding(values: [1, 0, 0]) }
        }
    }

    @MainActor
    private static func testProjectBugFixesAndLifecycleRegressions() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let preferenceRepository = SQLiteProjectSourcePreferenceRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let folderRepository = SQLiteFolderRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let importUseCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )

        let createProject = CreateProjectUseCase(projectRepository: projectRepository)
        let addPapers = AddPapersToProjectUseCase(projectRepository: projectRepository)
        let setMain = SetProjectMainPaperUseCase(projectRepository: projectRepository)
        let reorder = ReorderProjectPapersUseCase(projectRepository: projectRepository)
        let removePaper = RemovePaperFromProjectUseCase(projectRepository: projectRepository)
        let loadNote = LoadProjectNoteUseCase(
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        )
        let saveNote = SaveProjectNoteUseCase(
            projectRepository: projectRepository,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        )
        let deleteProject = DeleteProjectUseCase(
            projectRepository: projectRepository,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        )
        let resolveContext = ResolveReaderProjectContextUseCase(projectRepository: projectRepository)
        let buildContext = BuildProjectContextUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: "Paper excerpt text."),
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage,
            sourcePreferenceRepository: preferenceRepository
        )

        // 1. 原子创建：主论文不存在时不得残留孤儿项目
        var orphanRejected = false
        do { _ = try await createProject.execute(name: "Bad", description: nil, mainPaperID: "missing-paper") } catch {
            orphanRejected = true
        }
        try expect(orphanRejected, "Creating project with missing main paper should throw")
        let remainingAfterFailedCreate = try await projectRepository.list()
        try expect(remainingAfterFailedCreate.isEmpty, "Failed project creation must not leave orphan row")

        func makeImportedPaper(_ name: String) async throws -> (Paper, Attachment) {
            let fileURL = baseURL.appendingPathComponent("\(name).pdf")
            try Data("pdf-\(name)".utf8).write(to: fileURL)
            let paper = try await importUseCase.execute(sourceURL: fileURL)
            let att = try await attachmentRepository.attachments(for: paper.id)[0]
            return (paper, att)
        }

        let (mainPaper, mainAtt) = try await makeImportedPaper("MainPaper")
        let (relA, relAAtt) = try await makeImportedPaper("RelatedA")
        let (relB, _) = try await makeImportedPaper("RelatedB")
        let project = try await createProject.execute(name: "主项目", description: nil, mainPaperID: mainPaper.id)
        try await addPapers.execute(projectID: project.id, paperIDs: [relA.id, relB.id])

        // 2. 设为主论文拒绝空白 ID；重排禁止将主论文移出首位
        var blankMainRejected = false
        do { try await setMain.execute(projectID: project.id, paperID: "   ") } catch { blankMainRejected = true }
        try expect(blankMainRejected, "SetProjectMainPaperUseCase should reject blank paperID")

        var moveMainRejected = false
        do { try await reorder.execute(projectID: project.id, orderedPaperIDs: [relA.id, mainPaper.id, relB.id]) } catch {
            moveMainRejected = true
        }
        try expect(moveMainRejected, "ReorderProjectPapersUseCase should keep main paper at index 0")
        try await reorder.execute(projectID: project.id, orderedPaperIDs: [mainPaper.id, relB.id, relA.id])
        let reorderedIDs = try await projectRepository.paperRefs(projectID: project.id).map(\.paperID)
        try expect(reorderedIDs == [mainPaper.id, relB.id, relA.id], "Related paper reorder should persist")

        // 3. BuildProjectContextUseCase 在 maxRelatedPapers 受限时优先保留主论文
        let mainOnlySnapshot = try await buildContext.execute(projectID: project.id, currentPaperID: relA.id, maxRelatedPapers: 0)
        try expect(mainOnlySnapshot.papers.map(\.paper.id) == [mainPaper.id], "Main paper should remain pinned when maxRelatedPapers is 0")
        let snapshot = try await buildContext.execute(projectID: project.id, currentPaperID: relA.id, maxRelatedPapers: 1)
        try expect(snapshot.papers.map(\.paper.id) == [mainPaper.id, relB.id], "Main paper should come first followed by top maxRelatedPapers related papers")

        // 4. 移除论文时清理 project_source_preferences，并过滤遗留孤儿排除记录
        try await preferenceRepository.setSourceExcluded(
            projectID: project.id,
            paperID: relA.id,
            attachmentID: relAAtt.id,
            sourceKind: .paperPDF,
            isExcluded: true
        )
        try await removePaper.execute(projectID: project.id, paperID: relA.id)
        let prefsAfterRemove = try await preferenceRepository.preferences(projectID: project.id)
        try expect(prefsAfterRemove.isEmpty, "Removing paper from project should remove its source exclusion preferences")
        try await preferenceRepository.setSourceExcluded(
            projectID: project.id,
            paperID: relA.id,
            attachmentID: relAAtt.id,
            sourceKind: .paperPDF,
            isExcluded: true
        )
        let filteredLegacyPrefs = try await preferenceRepository.preferences(projectID: project.id)
        try expect(filteredLegacyPrefs.isEmpty, "Legacy exclusion rows for non-member papers should be ignored")

        // 5. ResolveReaderProjectContextUseCase 返回 requestedProject 置顶并保留其余所属项目
        let secondProject = try await createProject.execute(name: "次项目", description: nil, mainPaperID: relB.id)
        try await addPapers.execute(projectID: secondProject.id, paperIDs: [mainPaper.id])
        let resolved = try await resolveContext.execute(paperID: mainPaper.id, requestedProjectID: secondProject.id)
        try expect(resolved.map(\.id) == [secondProject.id, project.id], "Requested project should come first followed by remaining containing projects")
        var missingContextRejected = false
        do { _ = try await resolveContext.execute(paperID: mainPaper.id, requestedProjectID: "no-such-project") } catch AppError.notFound {
            missingContextRejected = true
        }
        try expect(missingContextRejected, "Unknown requestedProjectID should throw AppError.notFound")

        // 6. 重建索引只抽取 PDF 文本一次，同时重建向量嵌入
        let pageExtractor = CountingProjectPageExtractor()
        let embeddingProvider = CountingProjectEmbeddingProvider()
        let ensureText = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: "fallback"),
            pageTextExtractionService: pageExtractor,
            indexRepository: indexRepository
        )
        let ensureRAG = EnsurePaperRAGIndexUseCase(
            ensureTextIndexUseCase: ensureText,
            indexRepository: indexRepository,
            embeddingProvider: embeddingProvider
        )
        let rebuildIndex = RebuildPaperTextIndexUseCase(
            paperRepository: paperRepository,
            ensureIndexUseCase: ensureText,
            ragIndexUseCase: ensureRAG
        )
        _ = try await rebuildIndex.execute(paperID: mainPaper.id)
        try expect(pageExtractor.callCount == 1, "RebuildPaperTextIndexUseCase should extract PDF pages only once, got \(pageExtractor.callCount)")
        try expect(embeddingProvider.callCount == 1, "RebuildPaperTextIndexUseCase should rebuild embeddings once, got \(embeddingProvider.callCount)")
        _ = mainAtt

        // 7. 删除项目前校验非法路径；合法删除清理 project 会话、解除 paper 会话关联并回收空目录
        let unsafeProject = try await createProject.execute(name: "非法路径项目", description: nil, mainPaperID: mainPaper.id)
        let outsideFile = baseURL.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString).md")
        try "keep".write(to: outsideFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: outsideFile) }
        let unsafeNoteDate = Date()
        try await projectNoteRepository.upsert(ProjectNote(
            id: UUID().uuidString,
            projectID: unsafeProject.id,
            relativePath: "../\(outsideFile.lastPathComponent)",
            createdAt: unsafeNoteDate,
            updatedAt: unsafeNoteDate
        ))
        var unsafeDeleteRejected = false
        do { try await deleteProject.execute(projectID: unsafeProject.id) } catch { unsafeDeleteRejected = true }
        try expect(unsafeDeleteRejected, "DeleteProjectUseCase should reject unsafe relative note path")
        let existingUnsafeProject = try await projectRepository.find(id: unsafeProject.id)
        try expect(existingUnsafeProject != nil, "Project row must remain intact when note path is unsafe")
        try expect(FileManager.default.fileExists(atPath: outsideFile.path), "Outside file must remain intact")

        var unsafeLoadRejected = false
        do { _ = try await loadNote.execute(projectID: unsafeProject.id) } catch { unsafeLoadRejected = true }
        try expect(unsafeLoadRejected, "LoadProjectNoteUseCase should rethrow unsafe path errors")

        _ = try await saveNote.execute(projectID: project.id, content: "项目笔记内容")
        let noteDir = baseURL.appendingPathComponent("Library/projects/\(project.id)", isDirectory: true)
        let now = Date()
        let projectSession = ChatSession(id: "proj-sess-1", paperID: mainPaper.id, projectID: project.id, sessionScope: .project, title: "项目对话", createdAt: now, updatedAt: now)
        let paperSession = ChatSession(id: "paper-sess-1", paperID: mainPaper.id, projectID: project.id, sessionScope: .paper, title: "论文对话", createdAt: now, updatedAt: now)
        try await chatRepository.createSession(projectSession)
        try await chatRepository.createSession(paperSession)
        try await deleteProject.execute(projectID: project.id)
        let projectSessionRows = try database.query("SELECT id FROM chat_sessions WHERE id = ?;", bindings: [.text(projectSession.id)])
        try expect(projectSessionRows.isEmpty, "Deleting project should remove project-scoped chat sessions")
        let paperSessionRows = try database.query("SELECT project_id FROM chat_sessions WHERE id = ?;", bindings: [.text(paperSession.id)])
        try expect(paperSessionRows.count == 1, "Deleting project should keep paper-scoped chat session")
        if case .null = paperSessionRows[0]["project_id"] ?? .null {
            // expected
        } else {
            throw SmokeTestFailure("Deleting project should nullify paper-scoped session project_id")
        }
        try expect(!FileManager.default.fileExists(atPath: noteDir.path), "Empty project note directory should be pruned")

        // 8. LibraryViewModel 项目加入与重复提示
        let libraryVM = LibraryViewModel(
            listPapersUseCase: ListPapersUseCase(paperRepository: paperRepository),
            listPaperItemsUseCase: ListPaperItemsUseCase(paperRepository: paperRepository, attachmentRepository: attachmentRepository),
            listPapersInFolderUseCase: ListPapersInFolderUseCase(paperRepository: paperRepository, attachmentRepository: attachmentRepository, folderRepository: folderRepository),
            importPaperUseCase: importUseCase,
            importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase(paperRepository: paperRepository, attachmentRepository: attachmentRepository, fileStorageService: storage),
            renamePaperUseCase: RenamePaperUseCase(paperRepository: paperRepository),
            deletePaperUseCase: DeletePaperUseCase(paperRepository: paperRepository, projectRepository: projectRepository, fileStorageService: storage),
            deleteSupplementaryAttachmentUseCase: DeleteSupplementaryAttachmentUseCase(attachmentRepository: attachmentRepository, fileStorageService: storage),
            listProjectsUseCase: ListProjectsUseCase(projectRepository: projectRepository),
            addPapersToProjectUseCase: addPapers,
            resolveReaderProjectContextUseCase: resolveContext
        )
        libraryVM.selectedPaperID = relA.id
        await libraryVM.refreshProjects()
        await libraryVM.addPaper(relA.id, toProject: secondProject)
        try expect(libraryVM.selectedPaperProjects.contains(where: { $0.id == secondProject.id }), "Paper should appear in selectedPaperProjects after adding")
        try expect(libraryVM.statusNoticeMessage == "已添加到「次项目」", "Should show confirmation notice after adding paper")
        await libraryVM.addPaper(relA.id, toProject: secondProject)
        try expect(libraryVM.statusNoticeMessage == "已在「次项目」中", "Should report duplicate membership cleanly")

        print("· 项目功能数据完整性、索引重建与视图模型回归冒烟检查通过")
    }

    @MainActor
    private static func testUVBootstrapAndEngineAutoInstallManager() async throws {
        // 1. uv SHA-256 文本解析、Simple 索引解析与文件摘要校验
        let validHex = String(repeating: "a1b2c3d4", count: 8)
        try expect(
            UVBootstrapSupport.parseSHA256Text("\(validHex.uppercased())  uv-aarch64-apple-darwin.tar.gz\n") == validHex,
            "parseSHA256Text should parse sha256 manifest line"
        )
        try expect(
            UVBootstrapSupport.parseSHA256Text("invalid-hash uv.tar.gz") == nil,
            "parseSHA256Text should reject invalid hash"
        )

        let arm64OldSHA = String(repeating: "1", count: 64)
        let arm64NewSHA = String(repeating: "2", count: 64)
        let universalSHA = String(repeating: "3", count: 64)
        let preReleaseSHA = String(repeating: "4", count: 64)
        let html = """
        <!DOCTYPE html><html><body>
          <a href="../../packages/uv-0.5.31-py3-none-macosx_11_0_arm64.whl#sha256=\(arm64OldSHA)">old</a>
          <a href="../../packages/uv-0.6.14-py3-none-macosx_11_0_universal2.whl#sha256=\(universalSHA)">univ</a>
          <a href="../../packages/uv-0.6.14-py3-none-macosx_11_0_arm64.whl#sha256=\(arm64NewSHA)">new</a>
          <a href="../../packages/uv-0.7.0a1-py3-none-macosx_11_0_arm64.whl#sha256=\(preReleaseSHA)">alpha</a>
        </body></html>
        """
        let baseURL = URL(string: "https://pypi.tuna.tsinghua.edu.cn/simple/uv/")!
        let picked = UVBootstrapSupport.parseLatestUVWheelFromSimpleIndex(html: html, baseURL: baseURL, arch: "arm64")
        try expect(
            picked?.url.absoluteString == "https://pypi.tuna.tsinghua.edu.cn/packages/uv-0.6.14-py3-none-macosx_11_0_arm64.whl",
            "parseLatestUVWheelFromSimpleIndex should select highest stable arch-specific wheel"
        )
        try expect(picked?.sha256 == arm64NewSHA, "parseLatestUVWheelFromSimpleIndex should preserve sha256")

        let payload = Data("paperreader-uv-bootstrap-payload".utf8)
        let expectedHash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let tempFile = temporaryDirectory().appendingPathComponent("uv-verify-\(UUID().uuidString).bin")
        try payload.write(to: tempFile)
        let matchedDigest = try UVBootstrapSupport.verifySHA256(fileURL: tempFile, expectedHex: expectedHash.uppercased())
        try expect(
            matchedDigest,
            "verifySHA256 should accept matching digest regardless of case"
        )
        let mismatchedDigest = try UVBootstrapSupport.verifySHA256(fileURL: tempFile, expectedHex: String(repeating: "0", count: 64))
        try expect(
            !mismatchedDigest,
            "verifySHA256 should reject mismatched digest"
        )

        // 2. 启动自动安装：仅未就绪时自动触发一次、重复/并发单飞去重、失败静默记录、可取消
        let engine1 = SmokeAutoInstallPDFTranslationEngine(
            initialStatus: PDFTranslationEngineStatus(state: .notInstalled, detail: "未安装")
        )
        let manager1 = PDFTranslationEngineManager(
            loadStatusUseCase: LoadPDFTranslationEngineStatusUseCase(engine: engine1),
            prepareUseCase: PreparePDFTranslationEngineUseCase(engine: engine1),
            autoInstallEnabled: true
        )
        await manager1.ensureInstalledOnLaunchIfNeeded()
        await manager1.waitForCurrentPreparation()
        try expect(engine1.prepareCallCount == 1, "Launch should auto-install engine once")
        try expect(manager1.status?.state == .ready, "Engine status should become ready")
        await manager1.ensureInstalledOnLaunchIfNeeded()
        try expect(engine1.prepareCallCount == 1, "Subsequent launch checks must not re-install ready engine")

        let engine2 = SmokeAutoInstallPDFTranslationEngine(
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
        try expect(manager2.isPreparing && manager2.isAutomaticPreparation, "Auto-install should run in background")
        manager2.startPreparation(userInitiated: true)
        try expect(!manager2.isAutomaticPreparation && engine2.prepareCallCount == 1, "Manual trigger must join single-flight task")
        engine2.resumeWaiter()
        await manager2.waitForCurrentPreparation()
        try expect(engine2.prepareCallCount == 1 && manager2.status?.state == .ready, "Single-flight preparation should finish ready")

        let engine3 = SmokeAutoInstallPDFTranslationEngine(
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
        try expect(!manager3.isPreparing && manager3.lastErrorMessage == "网络不可达", "Background failure should record message silently")

        let engine4 = SmokeAutoInstallPDFTranslationEngine(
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
        try expect(!manager4.isPreparing && manager4.status?.state == .notInstalled, "Cancel should reset preparing state cleanly")

        print("· uv 自动引导与全文翻译引擎首次启动后台静默安装冒烟检查通过")
    }
}

private final class SmokeAutoInstallPDFTranslationEngine: PDFFullTextTranslationEngineProviding, @unchecked Sendable {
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
