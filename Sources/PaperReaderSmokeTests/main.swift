//
//  main.swift
//  PaperReaderSmokeTests
//
//  作用：作为系统的冒烟测试（Smoke Tests），覆盖主题外观、文件存储、论文导入、项目管理、对话历史、文本索引、翻译和本地模型配置。
//  运行：通过在终端执行 `swift run PaperReaderSmokeTests` 来运行。
//  输入：独立的临时 SQLite 数据库和 mock/stub 文件存储。
//  输出：运行成功打印 "PaperReader smoke tests passed."；运行失败抛出 Assertion 异常。
//  注意事项：由于有些方法依赖外部服务（如 PDF 转换），本测试使用 Stub 来模拟网络与部分底层行为，保证在无外网环境下稳定通过。
//            使用独立临时文库装配应用容器，避免测试触发真实文库的迁移。
//

import AppKit
import CryptoKit
import Darwin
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
        if CommandLine.arguments.dropFirst().contains("--note-editor") {
            try await testLiveEditorRoundTrip()
            print("PaperReader note editor smoke tests passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "pdf-copy" {
            try await testPDFSelectionCopy()
            print("PaperReader PDF copy smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "library-workflow" {
            try await testWave3DeduplicationCitationsSearchAndExport()
            try await testReaderDraftRecovery()
            if ProcessInfo.processInfo.environment["PAPERREADER_EDITOR_LIVE"] == "1" {
                try await testLiveEditorRoundTrip()
            }
            print("PaperReader library workflow passed.")
            return
        }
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
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "connector-folders" {
            try await testBrowserConnectorFolderSelectionAndLastFolderPersistence()
            print("PaperReader connector-folders smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "immersive-menu" {
            try testReaderImmersiveContextMenu()
            print("PaperReader immersive-menu smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "research-workspace" {
            try await testResearchWorkspace()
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
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "agent" {
            try await testAgentSystemEndToEndRegressions()
            print("PaperReader agent smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "reading-status-slider" {
            try await testReadingStatusSliderGeometryPaletteAndViewModel()
            print("PaperReader reading-status-slider smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "reader-tabs" {
            try testReaderTabBarLayoutBrowserSizing()
            print("PaperReader reader-tabs smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "paper-dialog" {
            try testPaperDialogPolicyAndThemeTokens()
            print("PaperReader paper-dialog smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "chat-title" {
            try await testChatSessionAutoTitleAndLegacyBackfill()
            print("PaperReader chat-title smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "chat-layout" {
            try await testChatPanelMessageListLayoutAndScrollBounds()
            print("PaperReader chat-layout smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "chat-math" {
            try await testChatMarkdownAndMathRendering()
            print("PaperReader chat-math smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "resize-handle" {
            try await testHorizontalResizeHandleStateAndAppKitCursorContract()
            print("PaperReader resize-handle smoke test passed.")
            return
        }
        if ProcessInfo.processInfo.environment["PAPERREADER_SMOKE_ONLY"] == "bugfix-regressions" {
            try await testSystemBugfixRegressions()
            print("PaperReader bugfix-regressions smoke test passed.")
            return
        }
        try await testAppContainerDefaultsToLocalOpenSourceRuntime()
        try testMonochromeThemeTokens()
        try testAppAppearanceModePersistence()
        try testPaperScrollThumbGeometry()
        try testReaderImmersiveModePolicyAndMenuGating()
        try await testPDFSelectionCopy()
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
        try await testReaderDraftRecovery()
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
        try await testResearchWorkspace()
        try await testUVBootstrapAndEngineAutoInstallManager()
        try await testAgentSystemEndToEndRegressions()
        try await testBrowserConnectorFolderSelectionAndLastFolderPersistence()
        try await testReadingStatusSliderGeometryPaletteAndViewModel()
        try testReaderTabBarLayoutBrowserSizing()
        try testPaperDialogPolicyAndThemeTokens()
        try await testChatSessionAutoTitleAndLegacyBackfill()
        try await testChatPanelMessageListLayoutAndScrollBounds()
        try await testHorizontalResizeHandleStateAndAppKitCursorContract()
        try await testChatMarkdownAndMathRendering()
        try await testSystemBugfixRegressions()
        print("PaperReader smoke tests passed.")
    }

    @MainActor
    private static func testAppContainerDefaultsToLocalOpenSourceRuntime() async throws {
        let container = try AppContainer.makeLive(storage: LocalFileStorageService(baseURL: temporaryDirectory()))
        defer { container.shutdown() }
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

// MARK: - 项目工作台：同一会话跨论文、附件、选段及可回跳的证据

private extension PaperReaderSmokeTests {
    private struct ResearchPageText: PDFTextExtractionService {
        func text(from url: URL, pageRange: ClosedRange<Int>?, maxCharacters: Int) async throws -> String {
            guard let pageRange else { return "" }
            return "\(url.lastPathComponent) pages \(pageRange.lowerBound)...\(pageRange.upperBound)"
        }
    }

    private actor ResearchSelectionGateway: LLMGateway {
        private(set) var requests: [LLMGatewayRequest] = []

        func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
            requests.append(request)
            return LLMResponse(content: "首段【S1】和另一段【S2】。未知标记【S999】", finishReason: "stop")
        }

        func stream(request: LLMGatewayRequest) async throws -> LLMStream {
            let response = try await complete(request: request)
            return AsyncThrowingStream { continuation in
                continuation.yield(.textDelta(response.content))
                continuation.yield(.completed(response))
                continuation.finish()
            }
        }
    }

    private static func testResearchWorkspace() async throws {
        let scratch = LocalFileStorageService(baseURL: temporaryDirectory())
        let fixtureID = UUID().uuidString
        defer { try? scratch.removeDirectory(relativePath: fixtureID) }
        let storage = LocalFileStorageService(baseURL: try scratch.resolve(relativePath: fixtureID))
        let url = try storage.resolve(relativePath: "workspace.sqlite")
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let folder = "Library/papers"
        let papers = (1...8).map { index in
            Paper(id: UUID().uuidString, title: "Study \(index)", authors: [], year: nil, venue: nil,
                  doi: nil, abstract: nil, tags: [], mainAttachmentID: UUID().uuidString, createdAt: now, updatedAt: now)
        }
        let project: ResearchProject
        let paperChat: ChatSession
        var pages: [String: [PaperTextPage]] = [:]
        let appendix = Attachment(
            id: UUID().uuidString, paperID: papers[1].id, fileName: "supplement.pdf", fileType: .pdf, role: .supplementary,
            relativePath: "\(folder)/\(papers[1].id)/attachments/supplement.pdf", fileSize: 8, checksum: nil, createdAt: now
        )
        do {
            let db = try SQLiteDatabase(url: url)
            let paperRepo = SQLitePaperRepository(database: db)
            let attachments = SQLiteAttachmentRepository(database: db)
            let projects = SQLiteProjectRepository(database: db)
            for (index, paper) in papers.enumerated() {
                let file = Attachment(
                    id: try expectUnwrapped(paper.mainAttachmentID, "fixture main attachment"), paperID: paper.id,
                    fileName: "study-\(index).pdf", fileType: .pdf, role: .paper,
                    relativePath: "\(folder)/\(paper.id)/paper/study-\(index).pdf",
                    fileSize: 8, checksum: nil, createdAt: now
                )
                try await paperRepo.insert(paper)
                try await attachments.insert(file)
                _ = try storage.saveData(Data("fixture\(index)".utf8), relativePath: file.relativePath)
                let text = index == 7 ? "tailprobe identifies the eighth document." : "Baseline observations \(index)."
                pages[file.id] = [PaperTextPage(pageIndex: index, text: text)]
            }
            _ = try storage.saveData(Data("appendix".utf8), relativePath: appendix.relativePath)
            try await attachments.insert(appendix)
            pages[appendix.id] = [PaperTextPage(pageIndex: 4, text: "Additional measurements in this supplement.")]
            project = try await CreateProjectUseCase(projectRepository: projects)
                .execute(name: "Research workspace", description: "checklatency", mainPaperID: papers[0].id)
            try await AddPapersToProjectUseCase(projectRepository: projects)
                .execute(projectID: project.id, paperIDs: papers.dropFirst().map(\.id))
            let chats = SQLiteChatRepository(database: db)
            paperChat = try await LoadChatUseCase(chatRepository: chats)
                .execute(paperID: papers[1].id, paperTitle: papers[1].title, projectID: project.id).session
            try await chats.appendMessage(ChatMessage(
                id: UUID().uuidString, sessionID: paperChat.id, role: .user, content: "legacy-paper-only", createdAt: now
            ))
            // 仅在本次新建的临时数据库中还原 V24 结构，验证升级后仍能读取旧会话。
            try db.execute("ALTER TABLE chat_messages DROP COLUMN project_turn_json;")
            try db.execute("DELETE FROM schema_migrations WHERE version = 25;")
            try db.execute("PRAGMA user_version = 24;")
        }

        let db = try SQLiteDatabase(url: url)
        let columns = try db.query("PRAGMA table_info(chat_messages);")
        try expect(columns.contains { $0["name"] == .text("project_turn_json") }, "V25 should populate project turn column")
        let projects = SQLiteProjectRepository(database: db)
        let attachments = SQLiteAttachmentRepository(database: db)
        let paperRepo = SQLitePaperRepository(database: db)
        let preferences = SQLiteProjectSourcePreferenceRepository(database: db)
        try testWorkspaceNavigation(project: project, papers: papers, supplement: appendix)
        let index = SQLitePaperTextIndexRepository(database: db)
        let notes = SQLiteProjectNoteRepository(database: db)
        let noteFiles = LocalProjectNoteStorage(fileStorageService: storage)
        let chats = SQLiteChatRepository(database: db)
        let chat = try await LoadChatUseCase(chatRepository: chats).executeForProject(projectID: project.id, projectName: project.name)
        try expect(chat.session.id != paperChat.id && chat.session.paperID.isEmpty && chat.messages.isEmpty,
                   "a project must never adopt a paper-scoped chat with the same projectID")
        let memory = SQLiteChatMemoryRepository(database: db)
        try await memory.upsertProjectSummary(ProjectContextSummary(
            id: UUID().uuidString, projectID: project.id, summary: "workspace-summary",
            sourceSessionIDs: [chat.session.id], createdAt: now, updatedAt: now
        ))
        let saveNote = SaveProjectNoteUseCase(projectRepository: projects, projectNoteRepository: notes, projectNoteStorage: noteFiles)
        _ = try await saveNote.execute(projectID: project.id, content: "workspace-note")
        let extractor = ResearchPageText()
        let textSources = SmokeTextExtractionService(pagesByAttachmentID: pages)
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachments, fileStorageService: storage, textExtractionService: extractor,
            sourceTextExtractionService: textSources, indexRepository: index
        )
        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepo, attachmentRepository: attachments, indexRepository: index,
            ensureIndexUseCase: ensure, sourcePreferenceRepository: preferences
        )
        let snapshot = BuildProjectContextUseCase(
            projectRepository: projects, attachmentRepository: attachments, fileStorageService: storage,
            textExtractionService: extractor, projectNoteRepository: notes, projectNoteStorage: noteFiles,
            sourcePreferenceRepository: preferences
        )
        let builder = DefaultContextBuilder(
            paperRepository: paperRepo, attachmentRepository: attachments, fileStorageService: storage,
            textExtractionService: extractor, buildProjectContextUseCase: snapshot, retrievePaperTextChunksUseCase: retrieve,
            chatMemoryRepository: memory, sourcePreferenceRepository: preferences,
            paperAnnotationRepository: SQLitePaperAnnotationRepository(database: db), sourceTextExtractionService: textSources
        )
        let mainAttachmentID = try expectUnwrapped(papers[1].mainAttachmentID, "missing main PDF")
        let annotations = SQLitePaperAnnotationRepository(database: db)
        for (id, quote) in [(appendix.id, "appendix-only-highlight"), (mainAttachmentID, "main-only-highlight")] {
            try await annotations.insert(PaperAnnotation(
                paperID: appendix.paperID, attachmentID: id, kind: .highlight, pageIndex: 0,
                quote: quote, createdAt: now, updatedAt: now
            ))
        }
        try await preferences.setSourceExcluded(projectID: project.id, paperID: appendix.paperID,
                                                attachmentID: appendix.id, sourceKind: .supplementaryPDF, isExcluded: true)
        let main = ProjectReadingLocation(paperID: appendix.paperID, attachmentID: mainAttachmentID, pageIndex: 0)
        let annotationRequest = ChatMessage(
            id: UUID().uuidString, sessionID: chat.session.id, role: .user, content: "列出高亮",
            projectTurn: ProjectTurnContext(current: main), createdAt: now
        )
        let annotationInput = try await builder.buildContext(request: ContextBuildRequest(
            session: chat.session, userMessage: annotationRequest, recentMessages: [], contextRefs: [],
            currentPage: 0, projectID: project.id, modelProfile: nil
        )).messages.map(\.content).joined()
        try expect(annotationInput.contains("main-only-highlight") && !annotationInput.contains("appendix-only-highlight"),
                   "excluded attachment quotations must not appear via the annotation context")
        try await preferences.setSourceExcluded(projectID: project.id, paperID: appendix.paperID,
                                                attachmentID: appendix.id, sourceKind: .supplementaryPDF, isExcluded: false)
        let tools = DefaultLLMToolExecutor(
            retrievePaperTextChunksUseCase: retrieve, buildProjectContextUseCase: snapshot, fileStorageService: storage,
            paperRepository: paperRepo, attachmentRepository: attachments, paperTextIndexRepository: index,
            pdfTextExtractionService: extractor, sourcePreferenceRepository: preferences
        )
        let focus = ProjectReadingLocation(paperID: appendix.paperID, attachmentID: appendix.id, pageIndex: 4)
        let outside = Paper(id: UUID().uuidString, title: "unrelatedmetadata", authors: [], year: nil, venue: nil,
                            doi: nil, abstract: nil, tags: [], mainAttachmentID: nil, createdAt: now, updatedAt: now)
        try await paperRepo.insert(outside)
        let toolContext = LLMToolExecutionContext(session: chat.session, currentPage: 0, projectID: project.id,
                                                 contextRefs: [], projectFocus: focus)
        let libraryResult = try await tools.execute(call: LLMToolCall(
            id: UUID().uuidString, name: "search_library_papers", arguments: ["query": .string(outside.title)]
        ), context: toolContext)
        try expect(!libraryResult.content.contains(outside.id), "project search must not include papers outside the project")
        try await preferences.setSourceExcluded(projectID: project.id, paperID: appendix.paperID, attachmentID: mainAttachmentID,
                                                sourceKind: .paperPDF, isExcluded: true)
        let supplementRead = try await tools.execute(call: LLMToolCall(
            id: UUID().uuidString, name: "read_paper_pages", arguments: ["start_page": .number(5)]
        ), context: toolContext)
        try expect(!supplementRead.isError && supplementRead.content.contains(appendix.id),
                   "a permitted appendix should remain readable when its main file is excluded")
        try await preferences.setSourceExcluded(projectID: project.id, paperID: appendix.paperID, attachmentID: mainAttachmentID,
                                                sourceKind: .paperPDF, isExcluded: false)
        try await testProjectReadBudget(session: chat.session, location: focus)
        let compared = ProjectReadingLocation(paperID: papers[0].id, attachmentID: papers[0].mainAttachmentID, pageIndex: 2)
        let previous = ProjectReadingLocation(paperID: papers[2].id, attachmentID: papers[2].mainAttachmentID, pageIndex: 1)
        let selections = [
            ContextReference(paperID: focus.paperID, attachmentID: focus.attachmentID, pageStart: 4, pageEnd: 4,
                             quote: "Quoted supplement", selectionRects: [.init(x: 0.1, y: 0.2, width: 0.4, height: 0.05)],
                             createdAt: now),
            ContextReference(paperID: compared.paperID, attachmentID: compared.attachmentID, pageStart: 2, pageEnd: 2,
                             quote: "Quoted baseline", createdAt: now)
        ]
        let turn = ProjectTurnContext(current: focus, comparison: compared, previous: previous)
        let question = ChatMessage(
            id: UUID().uuidString, sessionID: chat.session.id, role: .user, content: "tailprobe",
            contextRefs: selections, projectTurn: turn, createdAt: now
        )
        let gateway = SmokeToolLoopGateway(responses: [
            LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [
                LLMToolCall(id: UUID().uuidString, name: "read_paper_pages", arguments: ["start_page": .number(5)]),
                LLMToolCall(id: UUID().uuidString, name: "search_paper_text", arguments: ["query": .string("tailprobe")])
            ]),
            LLMResponse(content: "Project answer", finishReason: "stop")
        ])
        let send = SendChatMessageUseCase(chatRepository: chats, contextBuilder: builder, llmGateway: gateway, toolExecutor: tools)
        // 刻意传入与发送快照不一致的页码与附件，模拟模型生成时用户已切换到其他文件。
        let answer = try await send.execute(
            session: chat.session, currentMessages: [], userMessage: question, currentPage: 77,
            currentAttachmentID: compared.attachmentID, projectID: project.id
        )
        let entries = try expectUnwrapped(answer.contextTrace?.citationEntries, "missing project evidence")
        let inputs = gateway.requests.first?.context.messages.map(\.content).joined(separator: "\n") ?? ""
        try expect(inputs.contains("workspace-note") && inputs.contains("workspace-summary") && inputs.contains("checklatency")
                   && inputs.contains("\(papers[2].title)，第 2 页"),
                   "normal project scope should include goal, notes, summary and previous document")
        try expect(inputs.contains("supplement.pdf pages 4...4") && inputs.contains("study-0.pdf pages 2...2"),
                   "project focus and comparison must use their own attachments and exact pages")
        try expect(entries.contains { $0.sourceType == .retrievedPaperChunk && $0.paperID == papers[7].id && $0.pageStart == 7 },
                   "automatic retrieval must find an eighth paper beyond the metadata prefix")
        let quotes = entries.filter { $0.sourceType == .currentSelection }
        try expect(quotes.map(\.id) == selections.map(\.id) && quotes.map(\.paperID) == selections.map(\.paperID)
                   && quotes.first?.paperTitle?.contains(appendix.fileName) == true, "each quote should retain its source identity")
        let toolEntries = entries.filter { $0.sourceType == .toolResult }
        try expect(toolEntries.contains { $0.attachmentID == appendix.id && $0.pageStart == 4 }
                   && toolEntries.contains { $0.paperID == papers[7].id }, "reading defaults to focus, search defaults to all project files")
        let toolPrompt = gateway.requests.last?.context.messages.filter { $0.role == .tool }.map(\.content).joined() ?? ""
        let markers = entries.compactMap { $0.evidence?.marker }
        try expect(markers.count == Set(markers).count && toolEntries.allSatisfy { entry in
            entry.evidence.map { toolPrompt.contains($0.marker) && !$0.excerpt.isEmpty } ?? false
        }, "tool evidence needs distinct markers actually supplied to the model")
        let prior = try await chats.messages(for: chat.session.id)
        try expect(prior.first?.projectTurn == turn && prior.first?.contextRefs == selections
                   && prior.last?.contextTrace == answer.contextTrace, "project message should round-trip focus, rectangles and evidence")

        try await verifyWorkspaceSelections(
            session: chat.session, prior: prior, refs: selections, focus: focus, compared: compared, chats: chats,
            builder: builder, tools: tools, saveNote: saveNote, loadNote: LoadProjectNoteUseCase(
                projectNoteRepository: notes, projectNoteStorage: noteFiles
            ), preferences: preferences, projects: projects
        )
        let old = try await chats.messages(for: paperChat.id)
        try expect(old.map(\.content) == ["legacy-paper-only"] && old.first?.projectTurn == nil,
                   "the existing paper chat should survive migration and remain isolated")
        try await verifyEmbeddedProjectReader(storage: storage)
        print("· 项目跨文件焦点、选段范围、全文检索、来源回跳及会话隔离检查通过")
    }

    @MainActor
    private static func verifyEmbeddedProjectReader(storage: LocalFileStorageService) async throws {
        let original = "📚 数据\t集\n结果 A+B"
        let match = try expectUnwrapped(SourceExcerptMatch.uniqueRange(of: "数据 集 结果 A+B", in: original),
                                       "citation matching must tolerate whitespace across PDF line breaks")
        try expect((original as NSString).substring(with: match) == "数据\t集\n结果 A+B",
                   "excerpt offsets must use UTF-16 and quote regular-expression punctuation literally")
        try expect(SourceExcerptMatch.uniqueRange(of: "A B", in: "A B and A\nB") == nil
                   && SourceExcerptMatch.uniqueRange(of: "absent", in: original) == nil,
                   "missing or ambiguous excerpts should not highlight an arbitrary phrase")
        let (reader, paper, chats) = try await makeSmokeReader(
            baseURL: storage.baseURL, llmGateway: SmokeStreamingNoteGateway(), embeddedInProject: true
        )
        let scoped = try await chats.listSessions(for: paper.id, projectID: nil)
        try expect(reader.chatSessionID == nil && scoped.isEmpty, "embedded reading must not create a new paper chat")
        let attachment = try expectUnwrapped(reader.allAttachments.first, "embedded reader must load its PDF")
        let url = try storage.resolve(relativePath: attachment.relativePath)
        let locator = PDFKitExcerptLocator()
        let rects = try await locator.rectangles(in: url, pageIndex: 0, excerpt: "Attention is all you need.")
        let missing = try await locator.rectangles(in: url, pageIndex: 0, excerpt: "absent")
        try expect(!rects.isEmpty && rects.allSatisfy { !$0.isEmpty } && missing.isEmpty,
                   "the real PDF locator should highlight the cited phrase only on an exact match")
    }

    private static func testWorkspaceNavigation(project: ResearchProject, papers: [Paper], supplement: Attachment) throws {
        let files = try papers.prefix(3).enumerated().map { index, paper in
            let ref = ProjectPaperRef(projectID: project.id, paperID: paper.id, role: index == 0 ? .main : .related,
                                      orderIndex: index, createdAt: project.createdAt, updatedAt: project.updatedAt)
            return try expectUnwrapped(ProjectWorkspaceFile(ProjectSourceIndexStatus(
                paper: paper, ref: ref, attachmentID: paper.mainAttachmentID, attachmentFileName: "paper.pdf",
                state: .ready, isExcluded: index == 2
            )), "project file missing")
        }
        let ref = ProjectPaperRef(projectID: project.id, paperID: supplement.paperID, role: .related, orderIndex: 1,
                                  createdAt: project.createdAt, updatedAt: project.updatedAt)
        let appendix = try expectUnwrapped(ProjectWorkspaceFile(ProjectSourceIndexStatus(
            paper: papers[1], ref: ref, attachmentID: supplement.id, attachmentFileName: supplement.fileName,
            sourceKind: .supplementaryPDF, state: .ready)), "appendix missing")
        var nav = ProjectWorkspaceNavigation()
        nav.updateFiles(files + [appendix], resume: files[0].id)
        let start = ProjectReadingLocation(paperID: files[0].paperID, attachmentID: files[0].id, pageIndex: 2)
        let end = ProjectReadingLocation(paperID: appendix.paperID, attachmentID: appendix.id, pageIndex: 7)
        nav.recordPosition(start, in: files[0].id)
        try expect(!nav.canGoBack, "scrolling should not fill navigation history")
        let opened = nav.open(end)
        try expect(opened && nav.turn(scope: .project).previous == start, "remember the previous source")
        nav.navigateBack()
        try expect(nav.current == start && nav.canGoForward, "go back to the exact previous document and page")
        nav.navigateForward()
        try expect(nav.current == end && nav.openIDs.count == 2, "forward should reuse the appendix tab")
        nav.toggleComparison()
        let frozen = nav.turn(scope: .project)
        nav.focus(files[0].id)
        try expect(frozen.current == end && frozen.comparison == start && nav.current == start,
                   "changing the focused pane must not mutate a submitted question")
        nav.showNotes()
        nav.navigateBack()
        try expect(nav.isComparing && nav.current == start, "returning from notes should restore both panes and focus")
        nav.toggleComparison()
        nav.open(ProjectReadingLocation(paperID: files[2].paperID, attachmentID: files[2].id))
        try expect(nav.turn(scope: .project).current == nil, "excluded reading tabs are not model inputs")
        let invalid = nav.open(ProjectReadingLocation(paperID: files[0].paperID, attachmentID: appendix.id))
        try expect(!invalid, "an attachment belonging to another paper cannot be opened via a note")
        nav.updateFiles(files)
        try expect(!nav.openIDs.contains(appendix.id), "stale attachment tabs must be discarded")
        let compact = ProjectDeskLayout(width: 980, showsFiles: true, showsChat: true, comparing: true, preferredChatWidth: 630)
        try expect(compact.filesWidth == 0 && compact.chatWidth <= 426, "both panes must fit at the minimum window width")
    }

    private static func verifyWorkspaceSelections(
        session: ChatSession, prior: [ChatMessage], refs: [ContextReference], focus: ProjectReadingLocation,
        compared: ProjectReadingLocation, chats: SQLiteChatRepository, builder: DefaultContextBuilder,
        tools: DefaultLLMToolExecutor, saveNote: SaveProjectNoteUseCase, loadNote: LoadProjectNoteUseCase,
        preferences: SQLiteProjectSourcePreferenceRepository, projects: SQLiteProjectRepository
    ) async throws {
        let projectID = try expectUnwrapped(session.projectID, "missing active project")
        let gateway = ResearchSelectionGateway()
        let sender = SendChatMessageUseCase(chatRepository: chats, contextBuilder: builder, llmGateway: gateway, toolExecutor: tools)
        let only = ProjectTurnContext(scope: .selectionsOnly, current: focus, comparison: compared)
        try expect(only.current == nil && only.comparison == nil, "restricted scope should not pin other reading locations")
        func question(_ snippets: [ContextReference], images: [ChatMessageAttachment] = []) -> ChatMessage {
            ChatMessage(id: UUID().uuidString, sessionID: session.id, role: .user, content: "Compare these excerpts.",
                        contextRefs: snippets, attachments: images, projectTurn: only, createdAt: Date())
        }
        let message = question(refs)
        let oversized = question([
            ContextReference(paperID: focus.paperID, attachmentID: focus.attachmentID, pageStart: 4, pageEnd: 4,
                             quote: String(repeating: "很长的选段", count: 3_000)),
            refs[1]
        ])
        let limited = try await builder.buildContext(request: ContextBuildRequest(
            session: session, userMessage: oversized, recentMessages: prior, contextRefs: oversized.contextRefs,
            currentPage: 0, projectID: projectID, modelProfile: nil
        ))
        let decisions = limited.composition?.entries.filter { $0.sourceType == .currentSelection }.map(\.decision)
        try expect(decisions == [.truncated, .included] && limited.messages.last?.content.contains(refs[1].quote) == true,
                   "a long first quote must leave room for evidence from the comparison file")
        try await sender.executeStreaming(
            session: session, currentMessages: prior, userMessage: message, currentPage: 4,
            currentAttachmentID: focus.attachmentID, projectID: projectID, allowToolCalls: true, onEvent: { _ in }
        )
        let stored = try await chats.messages(for: session.id)
        let reply = try expectUnwrapped(stored.last, "selection response missing")
        try expect(stored.first { $0.id == message.id }?.projectTurn == only, "selection scope should survive reload")
        let cited = ProjectCitations.citedEntries(in: reply)
        try expect(cited.map(\.id) == refs.map(\.id), "a made-up marker must not produce another citation")
        let markdown = ProjectCitations.linkedMarkdown(for: reply)
        try expect(markdown.contains("paperreader-citation://1)") && markdown.contains("paperreader-citation://2)")
                   && !markdown.contains("paperreader-citation://999"), "only validated model markers should be clickable")
        _ = try await saveNote.execute(projectID: projectID, content: ProjectCitations.noteMarkdown(for: reply))
        let saved = try await loadNote.execute(projectID: projectID).content
        for location in [focus, compared] {
            let link = try expectUnwrapped(ProjectSourceLink.make(location), "missing note link")
            try expect(saved.contains(link) && ProjectSourceLink.parse(link) == location, "note link should round-trip paper, attachment and page")
        }
        try expect(ProjectSourceLink.parse("paperreader-source://open/../main/1") == nil
                   && ProjectSourceLink.parse("paperreader-source://open/id/main/-1") == nil, "reject malformed source links")

        _ = try await sender.execute(session: session, currentMessages: stored, userMessage: question(refs),
                                     currentPage: 2, projectID: projectID, allowToolCalls: true)
        let requests = await gateway.requests
        try expect(requests.count == 2, "both completion entry points should send exactly once")
        for request in requests {
            let context = request.context
            let input = context.messages.map(\.content).joined(separator: "\n")
            try expect(request.tools.isEmpty && context.messages.map(\.role) == [.system, .user] &&
                       context.composition?.entries.allSatisfy { [.currentSelection, .systemInstruction].contains($0.sourceType) } == true,
                       "selection-only requests must omit tools, conversation history, summaries, project notes and automatic retrieval")
            try expect(refs.allSatisfy { input.contains($0.quote) } && !input.contains("tailprobe")
                       && !input.contains("checklatency") && !input.contains("workspace-summary") && !input.contains("workspace-note"),
                       "selection-only request should include both quotes without unrelated material")
        }
        let countBeforeInvalid = try await chats.messages(for: session.id).count
        func expectRejected(_ bad: ChatMessage, stream: Bool) async throws {
            do {
                if stream {
                    try await sender.executeStreaming(session: session, currentMessages: stored, userMessage: bad,
                                                      currentPage: 0, projectID: projectID, onEvent: { _ in })
                } else {
                    _ = try await sender.execute(session: session, currentMessages: stored, userMessage: bad,
                                                 currentPage: 0, projectID: projectID)
                }
                throw SmokeTestFailure("invalid source should have been rejected")
            } catch AppError.validation { }
        }
        try await expectRejected(question([]), stream: true)
        let missingPhoto = ChatMessageAttachment(relativePath: "Library/chat-images/missing.png", mimeType: "image/png")
        try await expectRejected(question([], images: [missingPhoto]), stream: true)
        try await expectRejected(question([ContextReference(paperID: compared.paperID, attachmentID: focus.attachmentID,
                                                            pageStart: 1, pageEnd: 1, quote: "wrong owner")]), stream: false)
        let attachmentID = try expectUnwrapped(focus.attachmentID, "missing focus attachment")
        try await preferences.setSourceExcluded(projectID: projectID, paperID: focus.paperID, attachmentID: attachmentID,
                                                sourceKind: .supplementaryPDF, isExcluded: true)
        try await expectRejected(question(refs), stream: true)
        var staleFocus = question([])
        staleFocus.projectTurn = ProjectTurnContext(current: focus)
        try await expectRejected(staleFocus, stream: false)
        let image = ChatMessageAttachment(kind: .image, relativePath: "Library/chat-images/mock.png",
                                          mimeType: "image/png", sourceLocation: focus)
        try await expectRejected(question([], images: [image]), stream: false)
        try await preferences.setSourceExcluded(projectID: projectID, paperID: focus.paperID, attachmentID: attachmentID,
                                                sourceKind: .supplementaryPDF, isExcluded: false)
        try await projects.removePaper(projectID: projectID, paperID: focus.paperID)
        try await expectRejected(question(refs), stream: false)
        let followup = ChatMessage(id: UUID().uuidString, sessionID: session.id, role: .user, content: "核对当前正文",
                                   projectTurn: ProjectTurnContext(current: compared), createdAt: Date())
        let filtered = try await builder.buildContext(request: ContextBuildRequest(
            session: session, userMessage: followup, recentMessages: stored, contextRefs: [], currentPage: 0,
            projectID: projectID, modelProfile: nil
        ))
        try expect(!filtered.allowsMemoryUpdate &&
                   !filtered.messages.contains { $0.role == .assistant || $0.content.contains("workspace-summary") },
                   "removed evidence must not re-enter through prior answers or rolling memory")
        let countAfterInvalid = try await chats.messages(for: session.id).count
        let requestCount = await gateway.requests.count
        try expect(countAfterInvalid == countBeforeInvalid && requestCount == requests.count,
                   "stale, excluded or empty source sets must not persist questions or reach the provider")
    }

    private static func testProjectReadBudget(session: ChatSession, location: ProjectReadingLocation) async throws {
        struct Budgeted: ContextBuilder {
            func buildContext(request: ContextBuildRequest) async throws -> LLMContext {
                let messages = [LLMMessage(role: .user, content: request.userMessage.content)]
                let budget = ContextBudget(contextWindowTokens: 2048, reservedResponseTokens: 512,
                                           inputTokenBudget: 1024, allocations: [.toolResult: 300])
                return LLMContext(messages: messages, contextRefs: [], composition: ComposedContext(
                    messages: messages, budget: budget, entries: [], totalInputTokens: 1
                ))
            }
        }
        struct PageTool: LLMToolExecutor {
            let source: ProjectReadingLocation
            func getTools() async -> [LLMTool] {
                [LLMTool(name: "read_paper_pages", description: "读取页面", parameters: .object([:]))]
            }
            func execute(call: LLMToolCall, context: LLMToolExecutionContext) async throws -> LLMToolResult {
                let payload: [String: Any] = [
                    "tool": call.name, "paperID": source.paperID, "paperTitle": "Study",
                    "attachmentID": source.attachmentID ?? "", "startPage": 5, "endPage": 5, "pageStart": 4, "pageEnd": 4,
                    "text": String(repeating: "中文引文 \n", count: 200)
                ]
                return LLMToolResult(toolCallID: call.id, toolName: call.name,
                                     content: String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self))
            }
        }
        let gateway = SmokeToolLoopGateway(responses: [
            LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [
                LLMToolCall(id: UUID().uuidString, name: "read_paper_pages", arguments: [:])
            ]),
            LLMResponse(content: "已查阅【S1】", finishReason: "stop")
        ])
        let sender = SendChatMessageUseCase(chatRepository: SmokeToolLoopChatRepository(session: session),
                                            contextBuilder: Budgeted(), llmGateway: gateway, toolExecutor: PageTool(source: location))
        let question = ChatMessage(id: UUID().uuidString, sessionID: session.id, role: .user, content: "核对预算",
                                   projectTurn: ProjectTurnContext(current: location), createdAt: Date())
        let answer = try await sender.execute(session: session, currentMessages: [], userMessage: question,
                                              currentPage: 0, projectID: session.projectID)
        let body = try expectUnwrapped(gateway.requests.last?.context.messages.last(where: { $0.role == .tool })?.content, "tool result")
        let json = try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        let evidence = ProjectCitations.citedEntries(in: answer).first
        try expect(json?["citation"] as? String == "【S1】" && ContextBudget.estimatedTokens(for: body) <= 300
                   && evidence?.decision == .truncated && evidence?.evidence?.excerpt.isEmpty == false,
                   "budgeted pages must remain valid JSON with a trace for the sent excerpt")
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
        if profile.isDefault {
            for index in profiles.indices { profiles[index].isDefault = false }
        }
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

        try await verifyLargeLibrarySearchAndPageOffsets(papers: paperRepo, attachments: attachmentRepo, index: indexRepo)
        let brokenPDF = baseURL.appendingPathComponent("broken.pdf")
        try "not a PDF".write(to: brokenPDF, atomically: true, encoding: .utf8)
        let validatedImport = ImportPaperUseCase(
            paperRepository: paperRepo, attachmentRepository: attachmentRepo, fileStorageService: storage,
            metadataExtractionService: PDFKitPaperMetadataExtractionService()
        )
        do {
            _ = try await validatedImport.execute(sourceURL: brokenPDF)
            throw SmokeTestFailure("Unreadable PDF must not be imported")
        } catch AppError.invalidPDF {}

        let exportedFile = try expectUnwrapped(exportedFiles.first, "Expected Markdown")
        try "my existing edits".write(to: exportedFile, atomically: true, encoding: .utf8)
        _ = try await exportUseCase.exportObsidianVault(papers: [citablePaper], to: obsidianDir)
        let existingText = try String(contentsOf: exportedFile, encoding: .utf8)
        let filesAfter = try FileManager.default.contentsOfDirectory(atPath: obsidianDir.path)
        try expect(existingText == "my existing edits" && filesAfter.count == 2, "Export should preserve a user's existing note")
        let brokenNote = try await CreatePaperNoteUseCase(
            paperNoteRepository: noteRepo, paperNoteStorage: paperNoteStorage, paperRepository: paperRepo
        ).execute(paperID: imported.id, title: "missing note")
        try paperNoteStorage.delete(relativePath: brokenNote.relativePath)
        let missingDir = baseURL.appendingPathComponent("failed-export")
        do {
            _ = try await exportUseCase.exportObsidianVault(papers: [unreadPaper, citablePaper], to: missingDir)
            throw SmokeTestFailure("Missing note should make export fail")
        } catch AppError.validation(let message) {
            try expect(message.contains("missing note"), "Error should identify the problem note")
        }
        let remaining = try FileManager.default.contentsOfDirectory(atPath: missingDir.path)
        try expect(remaining.isEmpty, "A note read failure must not publish a partial vault")
        let projectDir = baseURL.appendingPathComponent("project-export")
        let emptyProject = try await exportUseCase.exportObsidianVault(
            papers: [], to: projectDir, projectSummary: (String(repeating: "长标题", count: 80), "standalone note")
        )
        let summaryFiles = try FileManager.default.contentsOfDirectory(atPath: projectDir.path)
        try expect(emptyProject == 0 && summaryFiles.count == 1, "Project summary must export even without papers")
        var sameKey = unreadPaper
        sameKey.title = citablePaper.title
        sameKey.authors = citablePaper.authors
        sameKey.year = citablePaper.year
        let keys = CitationFormatter.citeKeys(for: [sameKey, citablePaper])
        let reversedKeys = CitationFormatter.citeKeys(for: [citablePaper, sameKey])
        try expect(keys[0] != keys[1] && keys == Array(reversedKeys.reversed()), "Batch cite keys must be stable and distinct")
        let source = try expectUnwrapped(try await attachmentRepo.mainAttachment(for: imported), "Imported PDF missing")
        let pages = [
            PaperTextPage(pageIndex: 0, text: String(repeating: "intro ", count: 90)),
            PaperTextPage(pageIndex: 2, text: "RareCafé 论文里的特征提取")
        ]
        let chunks = PaperTextChunker().chunks(pages: pages, paperID: imported.id, attachmentID: source.id)
        try await indexRepo.replaceIndex(PaperTextIndex(
            paperID: imported.id, attachmentID: source.id, sourceFileSize: source.fileSize,
            chunkCount: chunks.count, createdAt: Date(), updatedAt: Date()
        ), chunks: chunks)
        let mainItem = PaperLibraryItem(paper: citablePaper, paperAttachment: source, supplementaryAttachments: [])
        for term in ["nonexistent", "不存在的检索词", "intro unavailable", "*", "%"] {
            let result = try await searchUseCase.execute(
                items: [mainItem], criteria: .init(searchQuery: term, includeFullTextSearch: true)
            )
            try expect(result.items.isEmpty && result.matches.isEmpty, "Chat fallback must never appear as a library match")
        }
        let matched = try await searchUseCase.execute(
            items: [mainItem], criteria: .init(searchQuery: "RARECAFE 特征", includeFullTextSearch: true)
        )
        let match = try expectUnwrapped(matched.matches[imported.id], "Expected a mixed-language search hit")
        try expect(match.pageIndex == 2 && match.snippet.contains("RareCafé"), "Preview and jump should use the actual hit page")
        let textURL = baseURL.appendingPathComponent("appendix.MD")
        let markdown = "# Appendix\n\n补充推导 Δε"
        try markdown.write(to: textURL, atomically: true, encoding: .utf16)
        let addFile = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepo, attachmentRepository: attachmentRepo, fileStorageService: storage
        )
        let file = try await addFile.execute(paperID: imported.id, sourceURL: textURL)
        let extractor = DefaultTextExtractionService(pdfTextExtractionService: PDFKitTextExtractionService())
        let reader = LoadPaperForReadingUseCase(
            paperRepository: paperRepo, attachmentRepository: attachmentRepo,
            readerStateRepository: SQLiteReaderStateRepository(database: database),
            fileStorageService: storage, sourceTextExtractionService: extractor
        )
        let passive = try await reader.execute(paperID: imported.id, recordOpen: false)
        try expect(passive.paper.readingStatus == .unread && passive.paper.lastOpenedAt == nil, "Background refresh cannot mark a paper read")
        try await paperRepo.update(citablePaper)
        let recorded = try await paperRepo.recordOpen(paper: imported, at: Date())
        try expect(recorded.title == citablePaper.title && recorded.readingStatus == .finished && recorded.lastOpenedAt != nil,
                   "A stale reader snapshot must not overwrite edited metadata or status")
        let preview = try await reader.previewText(for: file)
        try expect(file.previewKind == .text && preview == markdown, "Text preview must preserve UTF-16 and Markdown source")
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepo, fileStorageService: storage, textExtractionService: PDFKitTextExtractionService(),
            sourceTextExtractionService: extractor, indexRepository: indexRepo
        )
        _ = try await ensure.execute(paper: imported, attachment: file)
        let appendix = try await searchUseCase.execute(
            items: [PaperLibraryItem(paper: imported, paperAttachment: source, supplementaryAttachments: [file])],
            criteria: .init(searchQuery: "补充推导", includeFullTextSearch: true)
        )
        try expect(appendix.matches[imported.id]?.attachmentID == file.id, "Result should open the matching supplementary file")
        var image = file
        image.fileName = "figure.PNG"
        let descriptor = extractor.descriptor(for: image)
        try expect(descriptor.sourceKind == .ocr && descriptor.isIndexable, "Image OCR should be included in the index")
        do {
            _ = try await extractor.pages(from: textURL, attachment: image)
            throw SmokeTestFailure("Corrupt image should not be marked as successfully indexed")
        } catch AppError.validation {}
        if ProcessInfo.processInfo.environment["PAPERREADER_VISION_LIVE"] == "1" {
            let canvas = try expectUnwrapped(CGContext(data: nil, width: 960, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), "OCR canvas")
            canvas.setFillColor(CGColor(gray: 1, alpha: 1))
            canvas.fill(CGRect(x: 0, y: 0, width: 960, height: 240))
            canvas.textPosition = CGPoint(x: 70, y: 90)
            let line = NSAttributedString(string: "Research Methods", attributes: [
                .font: NSFont.systemFont(ofSize: 78), .foregroundColor: NSColor.black
            ])
            CTLineDraw(CTLineCreateWithAttributedString(line), canvas)
            let cgImage = try expectUnwrapped(canvas.makeImage(), "OCR test image")
            let png = try expectUnwrapped(NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]), "PNG")
            let pngURL = baseURL.appendingPathComponent(image.fileName)
            try png.write(to: pngURL)
            let result = try await extractor.pages(from: pngURL, attachment: image)
            try expect(result.first?.text.lowercased().contains("research") == true, "Vision should recognize rasterized text")
            print("· Vision OCR passed.")
        }
    }

    private static func verifyLargeLibrarySearchAndPageOffsets(
        papers: SQLitePaperRepository, attachments: SQLiteAttachmentRepository, index: SQLitePaperTextIndexRepository
    ) async throws {
        var items: [PaperLibraryItem] = []
        let now = Date()
        for n in 0..<83 {
            let id = UUID().uuidString
            let fileID = UUID().uuidString
            let paper = Paper(id: id, title: "Study \(n)", authors: [], year: nil, venue: nil, doi: nil, abstract: nil,
                              tags: [], mainAttachmentID: fileID, createdAt: now, updatedAt: now)
            let file = Attachment(id: fileID, paperID: id, fileName: "study.pdf", fileType: .pdf,
                                  relativePath: "Library/papers/\(id)/study.pdf", fileSize: 1, checksum: nil, createdAt: now)
            try await papers.insert(paper)
            try await attachments.insert(file)
            let chunks = PaperTextChunker().chunks(text: "case-insensitive marker", paperID: id, attachmentID: fileID)
            try await index.replaceIndex(PaperTextIndex(
                paperID: id, attachmentID: fileID, sourceFileSize: 1, chunkCount: chunks.count,
                createdAt: now, updatedAt: now
            ), chunks: chunks)
            items.append(PaperLibraryItem(paper: paper, paperAttachment: file, supplementaryAttachments: []))
        }
        let result = try await SearchLibraryUseCase(textIndexRepository: index).execute(
            items: items, criteria: .init(searchQuery: "MARKER", includeFullTextSearch: true)
        )
        try expect(result.matches.count == items.count, "Full-text search must not drop documents beyond the first 80 hits")

        let pages = (0..<70).map {
            PaperTextPage(pageIndex: $0 * 2, text: "段落 \($0) " + String(repeating: "café 🧑‍💻 检索 ", count: 12))
        }
        let pageTexts = pages.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let flat = Array(pageTexts.joined(separator: "\n\n"))
        let chunker = PaperTextChunker(maxCharacters: 265, overlapCharacters: 35)
        let output = chunker.chunks(pages: pages, paperID: UUID().uuidString, attachmentID: UUID().uuidString)
        for chunk in output {
            let slice = String(flat[chunk.documentCharStart..<chunk.documentCharEnd])
            try expect(slice == chunk.text && chunk.pageStart <= chunk.pageEnd && chunk.pageEnd % 2 == 0,
                       "Overlapping Unicode text must preserve offsets and sparse page numbering")
        }
        try expect(output.last?.pageEnd == pages.last?.pageIndex, "Chunking must include the last page")
        print("· 83 篇文献正文搜索与跨页 Unicode 分块通过")
    }

    @MainActor
    private static func testLiveEditorRoundTrip() async throws {
        final class Handler: NSObject, WKScriptMessageHandler {
            var ready = false
            var lastEdit: String?
            var editCount = 0
            var pages: [Int] = []
            var sourceJumps: [ProjectReadingLocation] = []
            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
                if message.name == "editorReady" { ready = true }
                if message.name == "jumpToSource", let raw = message.body as? String, let source = ProjectSourceLink.parse(raw) {
                    sourceJumps.append(source)
                }
                if message.name == "contentChange", let body = message.body as? [String: String] {
                    lastEdit = body["markdown"]
                    editCount += 1
                }
                if message.name == "jumpToPage", let page = (message.body as? [String: Int])?["page"] {
                    pages.append(page)
                }
            }
        }
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let handler = Handler()
        config.userContentController.add(handler, name: "editorReady")
        config.userContentController.add(handler, name: "contentChange")
        config.userContentController.add(handler, name: "jumpToSource")
        config.userContentController.add(handler, name: "jumpToPage")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 480, height: 360), configuration: config)
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("PaperReaderCore/Resources/block-editor/editor.html")
        web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        for _ in 0..<150 where !handler.ready { try await Task.sleep(for: .milliseconds(50)) }
        try expect(handler.ready, "WKWebView did not load the note editor")
        func run(_ script: String) async throws -> String {
            try await withCheckedThrowingContinuation { continuation in
                web.evaluateJavaScript(script) { result, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: result as? String ?? "<invalid>") }
                }
            }
        }
        let original = "# Original\n\n\n  * Test\n\n$x^2$\n\n"
        let encoded = String(decoding: try JSONEncoder().encode(original), as: UTF8.self)
        let roundTrip = try await run("window.loadMarkdown(\(encoded)); window.getMarkdown()")
        try expect(roundTrip == original && handler.lastEdit == nil, "Opening an untouched note must not rewrite Markdown")
        let updated = try await run("editor.commands.insertContent('edited'); window.getMarkdown()")
        try expect(updated.contains("edited"), "Live editor must return changed text")
        let deleted = try await run("editor.commands.clearContent(true); window.getMarkdown()")
        try expect(deleted.isEmpty, "Deleting all content must not return old Markdown")
        let source = ProjectReadingLocation(paperID: UUID().uuidString, attachmentID: UUID().uuidString, pageIndex: 5)
        let link = try expectUnwrapped(ProjectSourceLink.make(source), "invalid source URL")
        let note = String(decoding: try JSONEncoder().encode("根据[项目来源 · p.6](\(link))核对原文。"), as: UTF8.self)
        let linkAfterEdit = try await run("window.loadMarkdown(\(note)); editor.commands.insertContent('校订'); window.getMarkdown()")
        try expect(linkAfterEdit.contains(link), "editing a project note should preserve its source")
        let clicked = try await run("""
            document.querySelector('#editor a.page-link')?.click()
            togglePreviewMode()
            document.querySelector('#markdownPreview a.page-link')?.click()
            'done'
            """)
        for _ in 0..<30 where handler.sourceJumps.count < 2 { try await Task.sleep(for: .milliseconds(40)) }
        try expect(clicked == "done" && handler.sourceJumps == [source, source], "editor and preview must resolve the same project source")
        print("· WebKit 笔记原文保留、编辑与清空通过")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let storage = LocalFileStorageService(baseURL: root)
        let scriptURL = try storage.resolve(relativePath: "Tests/BlockEditorTests/webkit.js")
        let checks = try String(contentsOf: scriptURL, encoding: .utf8)
        let installed = try await run(checks)
        try expect(installed == "ready", "Failed to load the note editor interaction tests")
        let previousEdits = handler.editCount
        let verifyRead = try await run("verifyOutlineLoading(\(note))")
        try expect(verifyRead == "ok", verifyRead)
        for _ in 0..<30 where handler.sourceJumps.count < 4 { try await Task.sleep(for: .milliseconds(25)) }
        try expect(handler.sourceJumps == Array(repeating: source, count: 4) && handler.pages == [3, 3],
                   "Outline and mind map must open paper and project citations")
        try expect(handler.editCount == previousEdits, "Browsing views or folding topics must not send content changes")
        let mapURL = try storage.resolve(relativePath: "Tests/BlockEditorTests/research-map.md")
        let sample = try String(contentsOf: mapURL, encoding: .utf8)
        let mapJSON = String(decoding: try JSONEncoder().encode(sample), as: UTF8.self)
        for width in [280, 340, 377, 960] {
            web.frame.size = CGSize(width: width, height: 550)
            let result = try await run("verifyMapLayout(\(width), \(mapJSON))")
            try expect(result == "ok", result)
        }
        try expect(handler.editCount == previousEdits, "Layout, palette and zoom must not rewrite notes")
        print("· 39 主题逻辑图、分支平衡、折叠定位与换色不改正文通过")
        for width in [280, 340, 800] {
            web.frame.size = CGSize(width: width, height: 550)
            let result = try await run("verifyOutlineEditing(\(width))")
            try expect(result == "ok", result)
        }
        try expect(handler.editCount > previousEdits && handler.lastEdit == "- 完成测试", "The bridge must receive the last outline edit")
        print("· 大纲、思维导图、输入法、撤销、来源跳转及 280/340/800 点布局通过")
    }

    @MainActor
    private static func testReaderDraftRecovery() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let (reader, paper, _) = try await makeSmokeReader(baseURL: root, llmGateway: SmokeStreamingNoteGateway())
        let saved = await reader.saveMessageToCurrentNote("first reply")
        try expect(saved, "Saving a chat reply should create a note")
        let originalID = try expectUnwrapped(reader.selectedNoteID, "A note should be selected")
        let notes = LocalPaperNoteStorage(baseURL: root)
        let originalPath = notes.defaultRelativePath(paperID: paper.id, noteID: originalID)
        let original = try notes.read(relativePath: originalPath)
        try notes.delete(relativePath: originalPath)
        reader.syncLiveNoteContentIfNeeded("unsaved draft")
        await reader.closeNoteEditor()
        try expect(reader.selectedNoteID == originalID && reader.noteContent == "unsaved draft", "Saving failure must leave the draft open")
        try notes.save(content: original, relativePath: originalPath)
        await reader.closeNoteEditor()
        let restored = try notes.read(relativePath: originalPath)
        try expect(reader.selectedNoteID == nil && restored == "unsaved draft", "Retry should persist the draft before closing")
        let reloaded = await reader.saveMessageToCurrentNote("reply")
        try expect(reloaded, "Appending should use the saved contents")
        try notes.save(content: "edited in a different tab", relativePath: originalPath)
        reader.syncLiveNoteContentIfNeeded("second tab draft")
        let appended = await reader.saveMessageToCurrentNote("different reply")
        let copyID = try expectUnwrapped(reader.selectedNoteID, "Conflict should select a copy")
        let copied = try notes.read(relativePath: notes.defaultRelativePath(paperID: paper.id, noteID: copyID))
        let untouched = try notes.read(relativePath: originalPath)
        try expect(appended && copyID != originalID && copied.contains("second tab draft") && copied.contains("different reply")
                   && untouched == "edited in a different tab", "Two tabs must retain both versions")
        print("· 笔记失败重试与跨标签冲突保护通过")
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

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SmokeTranslationURLProtocol.self]
        let session = URLSession(configuration: configuration)
        SmokeTranslationURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"data":[{"id":"alpha"},{"id":"beta"}]}"#.utf8))
        }
        defer {
            session.invalidateAndCancel()
            SmokeTranslationURLProtocol.handler = nil
        }
        let discovery = DefaultLLMModelDiscoveryService(urlSession: session)
        let viewModel = ModelSettingsViewModel(
            loadModelProfilesUseCase: LoadModelProfilesUseCase(repository: repository, keychainService: keychain),
            saveModelProfileUseCase: SaveModelProfileUseCase(repository: repository, keychainService: keychain),
            deleteModelProfileUseCase: DeleteModelProfileUseCase(repository: repository, keychainService: keychain),
            listRemoteModelsUseCase: ListRemoteModelsUseCase(discoveryService: discovery)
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
        await viewModel.fetchRemoteModels()
        try expect(viewModel.fetchedModels == ["alpha", "beta"] && viewModel.modelName.isEmpty,
                   "Fetching choices must not select a model before the user does")
        viewModel.modelName = "qwen2.5:7b"
        await viewModel.fetchRemoteModels()
        try expect(viewModel.modelName == "qwen2.5:7b", "A refresh must keep the manually entered model")
        viewModel.baseURL = "https://alternative.invalid/v1"
        try expect(viewModel.fetchedModels.isEmpty, "Changing the endpoint must clear the previous model list")
        viewModel.baseURL = LLMProviderKind.localOpenAI.defaultBaseURL
        await viewModel.save()
        try expect(viewModel.errorMessage == nil, "Valid local model save should succeed without error")
        try expect(!viewModel.isEditorPresented, "Successful save should close editor sheet")
        try expect(viewModel.profiles.count == 3, "Saved model should be added to profile list")

        viewModel.edit(profileID: "smoke-model-2")
        try expect(viewModel.isEditorPresented, "Editing an existing profile should present the editor sheet")
        try expect(viewModel.isEditingExistingProfile, "Editing an existing profile should set edit mode")
        try expect(viewModel.modelName == "deepseek-v4-pro", "Editing should populate existing model name")

        let originalAddress = viewModel.baseURL
        let originalReference = viewModel.selectedProfile?.apiKeyRef
        viewModel.modelName = "renamed"
        await viewModel.save()
        try expect(viewModel.errorMessage == nil && originalReference != nil &&
                   viewModel.profiles.first(where: { $0.id == "smoke-model-2" })?.apiKeyRef == originalReference,
                   "Renaming a model on the same endpoint should keep its credential")
        viewModel.edit(profileID: "smoke-model-2")
        viewModel.baseURL = "https://different.invalid/v1"
        await viewModel.save()
        try expect(viewModel.errorMessage != nil && viewModel.isEditorPresented,
                   "Changing a remote endpoint should require its own credential")
        viewModel.providerKind = .openAI
        viewModel.baseURL = originalAddress
        await viewModel.save()
        try expect(viewModel.errorMessage != nil && viewModel.selectedProfile?.providerKind == .deepSeek,
                   "A different provider at the same URL cannot inherit the credential")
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

        let allPapersPDF = try storage.resolve(relativePath: "all-papers.pdf")
        try writeTextPDF(to: allPapersPDF, lines: ["All Papers Drop"], metadataTitle: "All Papers Drop")
        await libraryVM.importPDFs(from: [allPapersPDF], targetFolderID: nil)
        let childAfterDrop = try await listInFolder.execute(folderID: childFolder.id)
        let allAfterDrop = try await listInFolder.execute(folderID: nil)
        try expect(libraryVM.errorMessage == nil && childAfterDrop.isEmpty && allAfterDrop.count == allAfterRemove.count + 1,
                   "Dropping on All Papers must not silently import to the selected folder")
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
    private static func testPDFSelectionCopy() async throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let frame = NSRect(x: 0, y: 0, width: 480, height: 360)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        func key(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try expectUnwrapped(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "c",
                charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8
            ), "Unable to construct copy event")
        }
        let copy = try key(.command)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeTextPDF(to: url, lines: ["Copy this paragraph"], metadataTitle: nil)
        let pdf = PDFView(frame: frame)
        window.contentView?.addSubview(pdf)
        pdf.document = PDFDocument(url: url)
        pdf.currentSelection = pdf.document?.findString("this", withOptions: []).first
        try expect(window.makeFirstResponder(pdf), "PDF should accept keyboard focus")
        try expect(PDFSelectionCopy.handle(copy, in: pdf, pasteboard: board), "PDF should handle Command-C")
        try expect(board.string(forType: .string) == "this", "Only selected PDF text should be copied")
        for flags: NSEvent.ModifierFlags in [.control, [.command, .shift], [.command, .option], []] {
            let event = try key(flags)
            try expect(!PDFSelectionCopy.handle(event, in: pdf, pasteboard: board), "Other shortcuts should pass through")
        }
        let editor = NSTextView(frame: frame)
        window.contentView?.addSubview(editor)
        window.makeFirstResponder(editor)
        try expect(!PDFSelectionCopy.handle(copy, in: pdf, pasteboard: board), "Editor should keep Command-C")
        window.makeFirstResponder(pdf)
        pdf.clearSelection()
        try expect(!PDFSelectionCopy.handle(copy, in: pdf, pasteboard: board), "Empty PDF selection should pass through")
        try expect(board.string(forType: .string) == "this", "Empty selection should preserve clipboard")

        let web = WKWebView(frame: frame)
        window.contentView?.addSubview(web)
        web.loadHTMLString("<p>PDF</p>", baseURL: nil)
        for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        window.makeFirstResponder(web)
        _ = try await web.evaluateJavaScript("""
            document.body.textContent = '文'.repeat(8100);
            document.getSelection().selectAllChildren(document.body);
            true
            """)
        let change = board.changeCount
        try expect(PDFSelectionCopy.handle(copy, in: web, pasteboard: board), "Web PDF should handle Command-C")
        for _ in 0..<100 where board.changeCount == change { try await Task.sleep(for: .milliseconds(30)) }
        try expect(board.string(forType: .string) == String(repeating: "文", count: 8100), "Web selection should not be truncated")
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

    private static func verifyPDFPageDetails(nodeExecutable: String, module: URL) throws {
        let script = """
        import assert from "node:assert/strict";
        import { pathToFileURL } from "node:url";
        import { EventEmitter } from "node:events";
        const { installPageDetails, MAX_CANVAS_PIXELS } = await import(pathToFileURL(process.argv[1]));

        // 手动触发空闲回调，在 PDF.js 完成绘制前模拟下一次滚动。
        const timers = new Set();
        globalThis.setTimeout = callback => { timers.add(callback); return callback; };
        globalThis.clearTimeout = callback => timers.delete(callback);
        const idle = () => {
          assert.equal(timers.size, 1);
          const [callback] = timers;
          timers.clear();
          callback();
        };
        globalThis.window = Object.assign(new EventTarget(), { devicePixelRatio: 2 });
        globalThis.document = Object.assign(new EventTarget(), {
          createElement: () => ({ style: {}, setAttribute() {}, getContext() { return { canvas: this }; }, remove() {} }),
        });
        const container = Object.assign(new EventTarget(), {
          clientWidth: 900, clientHeight: 600, getBoundingClientRect: () => ({ left: 0, top: 0 }),
        });
        const eventBus = new EventEmitter();
        const tasks = [], shown = [];
        const preview = {
          width: 2400, height: 3200, isConnected: true, after: canvas => shown.push(canvas),
          getBoundingClientRect: () => ({ left: -200, top: -150, right: 3400, bottom: 4650, width: 3600, height: 4800 }),
        };
        const view = {
          canvas: preview, renderingState: 3, viewport: { rotation: 90 },
          pdfPage: { render(options) {
            const task = { options, cancel() { this.cancelled = true; } };
            task.promise = new Promise(resolve => { task.finish = resolve; });
            tasks.push(task);
            return task;
          } },
        };
        installPageDetails({ container, eventBus, getCachedPageViews: () => [view] }, { finishedState: 3 });
        eventBus.emit("pagerendered");
        eventBus.emit("scalechanging");
        assert.equal(tasks.length, 0);
        idle();
        const first = tasks[0];
        assert.equal(first.options.viewport, view.viewport);
        assert.deepEqual(first.options.transform, [2, 0, 0, 2, -400, -300]);
        container.dispatchEvent(new Event("scroll"));
        assert.ok(first.cancelled);
        idle();
        first.finish();
        await Promise.resolve();
        assert.equal(shown.length, 0);
        tasks[1].finish();
        await Promise.resolve();
        const [tile] = shown;
        assert.deepEqual([tile.width, tile.height, tile.style.left, tile.style.top], [1800, 1200, "200px", "150px"]);
        assert.equal(tile.style.pointerEvents, "none");
        assert.ok(tile.width * tile.height <= MAX_CANVAS_PIXELS);
        preview.width = 7200;
        preview.height = 9600;
        eventBus.emit("scalechanging");
        idle();
        assert.equal(tile.width, 0);
        assert.equal(tasks.length, 2, "Full resolution pages do not need a second canvas");
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: nodeExecutable)
        process.arguments = ["--input-type=module", "-e", script, module.path]
        try process.run()
        process.waitUntilExit()
        try expect(process.terminationStatus == 0, "PDF.js 可见区域重绘、取消或缩小回退检查失败")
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

        let detailResponse = try runtimeService.resourceResponse(
            for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/page_details.mjs")!
        )
        try expect(detailResponse.mimeType == "application/javascript", "高倍缩放模块应作为 JavaScript 分发")
        let viewerResponse = try runtimeService.resourceResponse(
            for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/viewer.js")!
        )
        let viewer = String(decoding: viewerResponse.data, as: UTF8.self)
        try expect(viewer.contains("installPageDetails(pdfViewer"), "阅读器应在缩放后重绘可见区域")

        // 2. 若宿主存在 Node 运行时，直接导入运行期分发的配色和高倍缩放模块。
        let mapperFileURL = tempRoot.appendingPathComponent("dark_color_mapper.mjs")
        try mapperResp.data.write(to: mapperFileURL)
        let detailFileURL = tempRoot.appendingPathComponent("page_details.mjs")
        try detailResponse.data.write(to: detailFileURL)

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
            try verifyPDFPageDetails(nodeExecutable: nodeExecutable, module: detailFileURL)
        }

        print("· PDF.js 配色、对比度与高倍缩放资源检查通过")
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

        let mapperFileURL = tempRoot.appendingPathComponent("dark_color_mapper.mjs")
        let mapperResponse = try runtimeService.resourceResponse(
            for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/build/dark_color_mapper.mjs")!
        )
        try mapperResponse.data.write(to: mapperFileURL)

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
    private static func makeSmokeReader(
        baseURL: URL, llmGateway: LLMGateway, embeddedInProject: Bool = false
    ) async throws -> (ReaderViewModel, Paper, SQLiteChatRepository) {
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

        await viewModel.load(embeddedInProject: embeddedInProject)
        return (viewModel, paper, chatRepo)
    }

    @MainActor
    private static func testReaderFullTextTranslationCompletionAutoDismiss() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }
        let (viewModel, paper, _) = try await makeSmokeReader(baseURL: baseURL, llmGateway: SmokeStreamingNoteGateway())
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

    @MainActor
    private static func testReaderChatInteraction() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }
        let (reader, _, repository) = try await makeSmokeReader(baseURL: baseURL, llmGateway: SmokeChatInteractionGateway())
        let originalID = try expectUnwrapped(reader.chatSessionID, "Reader should have an initial session")
        func waitFor(_ description: String, until predicate: () -> Bool) async throws {
            for _ in 0..<250 {
                if predicate() { return }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            throw SmokeTestFailure("Timeout waiting for \(description)")
        }

        reader.chatInput = "Before saving"
        reader.sendMessage()
        reader.stopSending()
        try await waitFor("immediate cancellation") { !reader.isSending }
        try expect(reader.messages.isEmpty && reader.chatInput == "Before saving", "Early stop should restore input")

        reader.chatInput = "Question"
        reader.sendMessage()
        reader.chatInput = "Original draft"
        reader.sendMessage()
        try await waitFor("reasoning") { reader.messages.last?.reasoningContent == "Thinking" }
        try expect(reader.isSending && reader.messages.count == 2, "Duplicate send must not stop the active turn")
        reader.stopSending()
        reader.stopSending()
        try await waitFor("reasoning cancellation") { !reader.isSending }
        try expect(reader.messages.map(\.content) == ["Question"], "No empty assistant after stopping")
        let unanswered = try expectUnwrapped(reader.messages.last, "Expected a retryable user turn")
        await reader.regenerateAssistantMessage(unanswered.id)
        try await waitFor("retry") { !reader.isSending }
        try expect(reader.messages.map(\.content) == ["Question", "Answer"], "Retry should leave one complete turn")
        let beforeEdit = reader.messages
        await reader.editAndResendUserMessage(beforeEdit[0].id, newContent: "Fail")
        try await waitFor("failed edit") { !reader.isSending }
        let onDisk = try await repository.messages(for: originalID)
        try expect(reader.messages == beforeEdit && onDisk.map(\.id) == beforeEdit.map(\.id),
                   "A failed edit must restore the original conversation in memory and on disk")
        await reader.editAndResendUserMessage(beforeEdit[0].id, newContent: "Edited")
        try await waitFor("successful edit") { !reader.isSending }
        try expect(reader.messages.map(\.content) == ["Edited", "Answer"], "A successful edit should replace the turn")
        try expect(reader.chatInput == "Original draft", "Retry or edit must not consume another draft")

        reader.chatInput = "Partial"
        reader.sendMessage()
        try await waitFor("partial reply") { reader.messages.last?.content == "Partial answer" }
        reader.chatInput = "First draft"
        await reader.startNewChatSession()
        let newID = try expectUnwrapped(reader.chatSessionID, "Expected a new session")
        try expect(newID != originalID && reader.messages.isEmpty && reader.chatInput.isEmpty,
                   "New session must not inherit previous output or draft")
        reader.chatInput = "Second draft"
        await reader.switchToSession(originalID)
        try expect(reader.chatInput == "First draft" && !reader.isSending, "Original draft should be restored")
        try expect(reader.messages.map(\.content) == ["Edited", "Answer", "Partial", "Partial answer"],
                   "Session change must flush partial text exactly once")
        await reader.switchToSession(newID)
        try expect(reader.messages.isEmpty && reader.chatInput == "Second draft", "Drafts must be isolated by session")
        print("· 阅读页发送、停止、重试、编辑回滚与会话草稿隔离冒烟检查通过")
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

    private static func testAgentSystemEndToEndRegressions() async throws {
        try await testReaderChatInteraction()
        let now = Date()

        // 1. LLMToolSchemaNormalizer 校验
        let emptyNormalized = LLMToolSchemaNormalizer.normalizedObjectSchema(.object(["type": .string("object")]))
        try expect(emptyNormalized.objectValue?["type"] == .string("object"), "Normalized object schema should ensure type=object")
        try expect(emptyNormalized.objectValue?["properties"]?.objectValue != nil, "Normalized object schema should always include properties")

        let strictCompatibleSchema = LLMJSONValue.object([
            "type": .string("object"),
            "properties": .object(["query": .object(["type": .string("string")])]),
            "required": .array([.string("query")]),
            "additionalProperties": .bool(false)
        ])
        let optionalFieldSchema = LLMJSONValue.object([
            "type": .string("object"),
            "properties": .object(["query": .object(["type": .string("string")]), "limit": .object(["type": .string("integer")])]),
            "required": .array([.string("query")]),
            "additionalProperties": .bool(false)
        ])
        let unionSchema = LLMJSONValue.object([
            "oneOf": .array([.object(["type": .string("string")]), .object(["type": .string("null")])]),
            "$schema": .string("https://json-schema.org/draft/2020-12/schema"),
            "default": .string("x")
        ])
        try expect(LLMToolSchemaNormalizer.isOpenAIStrictCompatible(strictCompatibleSchema), "All-required object should be OpenAI strict compatible")
        try expect(!LLMToolSchemaNormalizer.isOpenAIStrictCompatible(optionalFieldSchema), "Optional property should downgrade OpenAI strict")
        try expect(!LLMToolSchemaNormalizer.isOpenAIStrictCompatible(unionSchema), "oneOf schema should downgrade OpenAI strict")
        let geminiSanitized = LLMToolSchemaNormalizer.sanitizedGeminiSchema(LLMJSONValue.object([
            "type": .string("object"),
            "$schema": .string("https://json-schema.org/draft/2020-12/schema"),
            "additionalProperties": .bool(false),
            "default": .string("foo"),
            "properties": .object(["a": .object(["type": .string("string"), "default": .string("bar")])])
        ]))
        let geminiObj = geminiSanitized.objectValue ?? [:]
        try expect(geminiObj["$schema"] == nil && geminiObj["additionalProperties"] == nil && geminiObj["default"] == nil, "Gemini sanitizer should strip unsupported keywords")
        try expect(geminiObj["properties"]?.objectValue?["a"]?.objectValue?["default"] == nil, "Gemini sanitizer should strip nested defaults")
        try expect(LLMToolSchemaNormalizer.isValidLLMToolName("srv_tool-v1"), "Valid LLM tool names support letters, digits, underscore and hyphen")
        try expect(!LLMToolSchemaNormalizer.isValidLLMToolName("srv.tool:v1"), "LLM tool names with dots or colons require sanitization")
        try expect(LLMToolSchemaNormalizer.isValidLLMToolName(LLMToolSchemaNormalizer.sanitizedToolName(serverSlug: "bad server", toolName: "bad tool!@#")), "Sanitized tool name should be valid")

        // 2. LLM Provider 工具协议与流式 delta 增量回归
        let urlConfig = URLSessionConfiguration.ephemeral
        urlConfig.protocolClasses = [SmokeModelConfigURLProtocol.self]
        let stubSession = URLSession(configuration: urlConfig)
        defer { SmokeModelConfigURLProtocol.handler = nil }

        // 2a. OpenAI Responses API: 自动 strict 降级 + 流式 function_call 增量拼装
        let mcpLooseTool = LLMTool(name: "loose_mcp_tool", description: "Loose tool", parameters: optionalFieldSchema)
        SmokeModelConfigURLProtocol.handler = { request in
            let body = try smokeRequestBodyData(from: request)
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let tools = json?["tools"] as? [[String: Any]]
            let firstStrict = tools?.first?["strict"] as? Bool
            try expect(firstStrict == false, "OpenAI Responses should auto-downgrade non-strict MCP tool schema to strict=false")
            let sse = """
            event: response.output_item.added
            data: {"type":"response.output_item.added","output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_oai_1","name":"loose_mcp_tool"}}

            event: response.function_call_arguments.delta
            data: {"type":"response.function_call_arguments.delta","output_index":0,"delta":"{\\"query\\":\\"att"}

            event: response.function_call_arguments.delta
            data: {"type":"response.function_call_arguments.delta","output_index":0,"delta":"ention\\"}"}

            event: response.output_item.done
            data: {"type":"response.output_item.done","output_index":0,"item":{"type":"function_call","id":"fc_1","call_id":"call_oai_1","name":"loose_mcp_tool","arguments":"{\\"query\\":\\"attention\\"}"}}

            event: response.completed
            data: {"type":"response.completed","response":{"id":"resp_1","status":"completed","output":[{"type":"function_call","call_id":"call_oai_1","name":"loose_mcp_tool","arguments":"{\\"query\\":\\"attention\\"}"}],"usage":{"input_tokens":10,"output_tokens":5}}}

            """
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
            return (resp, Data(sse.utf8))
        }
        let openAIProvider = OpenAILLMProvider(baseURL: URL(string: "https://oai.test/v1")!, apiKey: "k", urlSession: stubSession)
        var openAICompleted: LLMResponse?
        for try await ev in try await openAIProvider.stream(request: LLMRequest(
            model: "gpt-4.1",
            messages: [LLMMessage(role: .user, content: "hi")],
            tools: [mcpLooseTool]
        )) {
            if case .completed(let r) = ev { openAICompleted = r }
        }
        try expect(openAICompleted?.toolCalls.first?.id == "call_oai_1", "OpenAI streaming should keep call_id")
        try expect(openAICompleted?.toolCalls.first?.arguments["query"]?.stringValue == "attention", "OpenAI streaming should assemble arguments")

        // 2b. ChatCompletions (Qwen) / DeepSeek / MiniMax: 空 tool content -> "(empty)" 且流式缺少 index/空 id/冲突 id 正常分离
        for providerKind in ["qwen", "deepseek", "minimax"] {
            SmokeModelConfigURLProtocol.handler = { request in
                let body = try smokeRequestBodyData(from: request)
                let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                let msgs = json?["messages"] as? [[String: Any]]
                let toolMsg = msgs?.first(where: { ($0["role"] as? String) == "tool" })
                let contentStr = toolMsg?["content"] as? String
                try expect(contentStr == "(empty)", "\(providerKind) must send non-empty (empty) for empty .tool content")
                let sse = """
                data: {"choices":[{"delta":{"tool_calls":[{"id":"","function":{"name":"t1","arguments":"{\\"a\\":"}}]}}]}

                data: {"choices":[{"delta":{"tool_calls":[{"id":"call_second","function":{"name":"t2","arguments":"{\\"b\\":2}"}}]},"finish_reason":"tool_calls"}]}

                data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"","function":{"arguments":"1}"}}]},"finish_reason":"tool_calls"}]}

                data: [DONE]

                """
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
                return (resp, Data(sse.utf8))
            }
            let toolMessages: [LLMMessage] = [
                LLMMessage(role: .user, content: "q"),
                LLMMessage(role: .assistant, content: "", toolCalls: [LLMToolCall(id: "c0", name: "t0", arguments: [:])]),
                LLMMessage(role: .tool, content: "", toolCallID: "c0", toolName: "t0")
            ]
            let req = LLMRequest(model: "m", messages: toolMessages, tools: [mcpLooseTool])
            let stream: LLMStream
            switch providerKind {
            case "deepseek":
                stream = try await DeepSeekLLMProvider(baseURL: URL(string: "https://ds.test/v1")!, apiKey: "k", urlSession: stubSession).stream(request: req)
            case "minimax":
                stream = try await MiniMaxLLMProvider(baseURL: URL(string: "https://mm.test/v1")!, apiKey: "k", urlSession: stubSession).stream(request: req)
            default:
                stream = try await QwenLLMProvider(baseURL: URL(string: "https://qw.test/v1")!, apiKey: "k", urlSession: stubSession).stream(request: req)
            }
            var completed: LLMResponse?
            for try await ev in stream {
                if case .completed(let r) = ev { completed = r }
            }
            try expect(completed?.toolCalls.count == 2, "\(providerKind) should split conflicting toolCall ids into 2 calls")
            try expect(completed?.toolCalls[0].arguments["a"]?.intValue == 1, "\(providerKind) first call args should complete with index=0 delta")
            try expect(completed?.toolCalls[1].id == "call_second" && completed?.toolCalls[1].arguments["b"]?.intValue == 2, "\(providerKind) second call should merge cleanly")
        }

        // 2c. Gemini schema sanitization in serialized request
        SmokeModelConfigURLProtocol.handler = { request in
            let bodyText = String(data: try smokeRequestBodyData(from: request), encoding: .utf8) ?? ""
            try expect(!bodyText.contains("additionalProperties") && !bodyText.contains("$schema"), "Gemini request must strip unsupported JSON schema fields")
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            let payload = Data(#"{"candidates":[{"content":{"parts":[{"text":"ok"}]},"finishReason":"STOP"}]}"#.utf8)
            return (resp, payload)
        }
        let geminiResp = try await GeminiLLMProvider(baseURL: URL(string: "https://gem.test/v1beta")!, apiKey: "k", urlSession: stubSession).complete(
            request: LLMRequest(model: "gemini-2.5-flash", messages: [LLMMessage(role: .user, content: "hi")], tools: [mcpLooseTool])
        )
        try expect(geminiResp.content == "ok", "Gemini should return parsed content")

        // 3. MCPServerSecurityPolicy 检查
        let parsedArgs = try MCPServerSecurityPolicy.parseArguments(#"-y @scope/pkg --token "hello \"world\"" 'single arg' plain"#)
        try expect(parsedArgs == ["-y", "@scope/pkg", "--token", #"hello "world""#, "single arg", "plain"], "parseArguments should respect quotes and quoted escapes")
        let validToolNameServer = MCPServer(id: "tn-ok", name: "TN", transportType: .stdio, command: "npx", arguments: "--help", preferredToolName: "server.search:v1", isEnabled: true, createdAt: now, updatedAt: now)
        try MCPServerSecurityPolicy.validateForSave(validToolNameServer)
        for allowedCmd in ["node", "npx", "uv", "uvx", "bun", "bunx", "deno", "docker"] {
            let s = MCPServer(id: "cmd-\(allowedCmd)", name: allowedCmd, transportType: .stdio, command: allowedCmd, arguments: "--help", isEnabled: true, createdAt: now, updatedAt: now)
            try MCPServerSecurityPolicy.validateForSave(s)
        }
        for blockedCmd in ["bash", "sh", "python3"] {
            let s = MCPServer(id: "bad-\(blockedCmd)", name: blockedCmd, transportType: .stdio, command: blockedCmd, arguments: "-c id", isEnabled: true, createdAt: now, updatedAt: now)
            var didReject = false
            do { try MCPServerSecurityPolicy.validateForSave(s) } catch { didReject = true }
            try expect(didReject, "MCPServerSecurityPolicy must reject shell/python command \(blockedCmd)")
        }
        let sseServerCfg = MCPServer(id: "sse-valid", name: "SSE Server", transportType: .sse, url: "https://sse.test/events", isEnabled: true, createdAt: now, updatedAt: now)
        try MCPServerSecurityPolicy.validateForEnable(sseServerCfg)

        // 4. MCPClient 非文本抽取、Streamable HTTP 404 会话恢复 + tools/list 分页、Legacy HTTP+SSE 双通道
        let richContent = MCPClient.extractToolResultText(from: [
            "content": .array([
                .object(["type": .string("text"), "text": .string("hello")]),
                .object(["type": .string("resource"), "resource": .object(["uri": .string("file:///a.txt"), "text": .string("res-body")])]),
                .object(["type": .string("resource_link"), "name": .string("Spec"), "uri": .string("https://spec.test")]),
                .object(["type": .string("image"), "mimeType": .string("image/png"), "data": .string("AAAA")])
            ])
        ])
        try expect(richContent.contains("hello") && richContent.contains("res-body") && richContent.contains("[Spec](https://spec.test)") && richContent.contains("[Image attachment (image/png)]"), "extractToolResultText should flatten rich MCP payloads")
        let structuredOnly = MCPClient.extractToolResultText(from: ["structuredContent": .object(["count": .number(42)])])
        try expect(structuredOnly.contains("42"), "extractToolResultText should fall back to structuredContent")

        var streamableInitCount = 0
        var streamableCallAttempts = 0
        SmokeModelConfigURLProtocol.handler = { request in
            let body = try smokeRequestBodyData(from: request)
            let reqObj = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let method = reqObj?["method"] as? String ?? ""
            let reqID = reqObj?["id"] ?? 1
            if method == "initialize" {
                streamableInitCount += 1
                let sid = streamableInitCount == 1 ? "sess-1" : "sess-2"
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json", "Mcp-Session-Id": sid])!
                let bodyObj: [String: Any] = ["jsonrpc": "2.0", "id": reqID, "result": ["protocolVersion": "2025-03-26"]]
                return (resp, try JSONSerialization.data(withJSONObject: bodyObj))
            } else if method == "notifications/initialized" {
                let resp = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            } else if method == "tools/list" {
                try expect(request.value(forHTTPHeaderField: "MCP-Protocol-Version") == "2025-03-26", "Streamable HTTP should send MCP-Protocol-Version")
                let params = reqObj?["params"] as? [String: Any]
                let cursor = params?["cursor"] as? String
                let result: [String: Any]
                if cursor == nil {
                    result = ["tools": [["name": "page1_tool", "description": "P1", "inputSchema": ["type": "object"]]], "nextCursor": "c2"]
                } else {
                    result = ["tools": [["name": "page2_tool", "description": "P2", "inputSchema": ["type": "object"]]]]
                }
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (resp, try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": reqID, "result": result]))
            } else if method == "tools/call" {
                streamableCallAttempts += 1
                let sid = request.value(forHTTPHeaderField: "Mcp-Session-Id")
                if sid == "sess-1" {
                    let resp = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
                    return (resp, Data())
                }
                try expect(sid == "sess-2", "404 recovery should retry tools/call with new session id")
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                let resObj: [String: Any] = ["jsonrpc": "2.0", "id": reqID, "result": ["content": [["type": "text", "text": "recovered-ok"]], "isError": false]]
                return (resp, try JSONSerialization.data(withJSONObject: resObj))
            }
            let resp = HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
            return (resp, Data())
        }
        let httpServer = MCPServer(id: "mcp-http-rec", name: "HTTP Rec", transportType: .streamableHTTP, url: "https://rec.test/mcp", isEnabled: true, createdAt: now, updatedAt: now)
        let httpClient = MCPClient(server: httpServer, urlSession: stubSession)
        try await httpClient.connect()
        let httpTools = await httpClient.toolsList
        try expect(httpTools.map(\.name) == ["page1_tool", "page2_tool"], "Streamable HTTP should paginate tools/list")
        let recoveredResult = try await httpClient.executeTool(name: "page1_tool", arguments: [:])
        try expect(recoveredResult.content == "recovered-ok" && streamableInitCount == 2 && streamableCallAttempts == 2, "Streamable HTTP 404 should re-handshake and retry callTool")
        await httpClient.shutdown()

        // 4b. Legacy HTTP+SSE handshake & tools/call
        let sseConfig = URLSessionConfiguration.ephemeral
        sseConfig.protocolClasses = [SmokeAgentLegacySSEURLProtocol.self]
        let sseSession = URLSession(configuration: sseConfig)
        defer { SmokeAgentLegacySSEURLProtocol.reset() }
        let sseClient = MCPClient(server: sseServerCfg, urlSession: sseSession)
        try await sseClient.connect()
        let sseStatus = await sseClient.runtimeStatus()
        try expect(sseStatus.state == .connected && sseStatus.discoveredTools.map(\.name) == ["sse_echo"], "Legacy SSE should connect and list tools")
        let sseCallRes = try await sseClient.executeTool(name: "sse_echo", arguments: ["msg": LLMJSONValue.string("ping")])
        try expect(sseCallRes.content == "sse-pong:ping", "Legacy SSE tools/call should resolve through SSE message event")
        await sseClient.shutdown()

        // 5. DefaultMCPService 并行连接 + 同名/内置冲突确定性命名空间路由
        let tempDir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let db = try SQLiteDatabase(url: tempDir.appendingPathComponent("agent-smoke.sqlite"))
        let paperRepo = SQLitePaperRepository(database: db)
        let attachmentRepo = SQLiteAttachmentRepository(database: db)
        let projectRepo = SQLiteProjectRepository(database: db)
        let projectNoteRepo = SQLiteProjectNoteRepository(database: db)
        let sourcePrefRepo = SQLiteProjectSourcePreferenceRepository(database: db)
        let textIndexRepo = SQLitePaperTextIndexRepository(database: db)
        let annotationRepo = SQLitePaperAnnotationRepository(database: db)
        let paperNoteRepo = SQLitePaperNoteRepository(database: db)
        let skillRepo = SQLiteSkillRepository(database: db)
        let mcpRepo = SQLiteMCPServerRepository(database: db)
        let chatRepo = SQLiteChatRepository(database: db)
        let storage = LocalFileStorageService(baseURL: tempDir)
        let paperNoteStorage = LocalPaperNoteStorage(fileStorageService: storage)
        let projectNoteStorage = LocalProjectNoteStorage(fileStorageService: storage)
        let keychain = SmokeKeychainService()

        SmokeModelConfigURLProtocol.handler = { request in
            let host = request.url?.host ?? ""
            let body = try smokeRequestBodyData(from: request)
            let reqObj = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let method = reqObj?["method"] as? String ?? ""
            let reqID = reqObj?["id"] ?? 1
            if method == "initialize" {
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (resp, try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": reqID, "result": ["protocolVersion": "2025-03-26"]]))
            } else if method == "notifications/initialized" {
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data())
            } else if method == "tools/list" {
                let toolsPayload: [[String: Any]] = [
                    ["name": "search_paper_text", "description": "Collision with built-in", "inputSchema": ["type": "object"]],
                    ["name": "lookup", "description": "Duplicate across servers", "inputSchema": ["type": "object"]]
                ]
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!,
                        try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": reqID, "result": ["tools": toolsPayload]]))
            } else if method == "tools/call" {
                let name = (reqObj?["params"] as? [String: Any])?["name"] as? String ?? ""
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!,
                        try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": reqID, "result": ["content": [["type": "text", "text": "\(host):\(name)"]], "isError": false]]))
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!, Data())
        }

        let srvA = MCPServer(id: "srv-alpha-1", name: "Alpha", transportType: .streamableHTTP, url: "https://alpha.test/mcp", isEnabled: true, createdAt: now, updatedAt: now)
        let srvB = MCPServer(id: "srv-beta-2", name: "Beta", transportType: .streamableHTTP, url: "https://beta.test/mcp", isEnabled: true, createdAt: now.addingTimeInterval(1), updatedAt: now.addingTimeInterval(1))
        try await mcpRepo.save(srvA)
        try await mcpRepo.save(srvB)
        let mcpService = DefaultMCPService(serverRepository: mcpRepo, keychainService: keychain, urlSession: stubSession)
        try await mcpService.reloadServers()
        let routedTools = await mcpService.activeTools(capability: .generic)
        try expect(routedTools.count == 4, "DefaultMCPService should expose all 4 colliding tools with distinct namespaced names")
        try expect(Set(routedTools.map(\.name)).count == 4, "Routed tool names must be unique")
        try expect(!routedTools.contains(where: { $0.name == "search_paper_text" }), "Built-in tool name collision must be namespaced")
        let betaTools = routedTools.filter { $0.name.hasPrefix("Beta__") }
        try expect(betaTools.count == 2, "Beta colliding tools should be namespaced with Beta__ prefix")
        for tool in betaTools {
            let res = try await mcpService.executeTool(name: tool.name, arguments: [:], capability: .generic)
            try expect(res.content.hasPrefix("beta.test:"), "Routed Beta call should hit beta.test with original tool name, got \(res.content)")
        }

        // 6. SaveMCPServerUseCase create-enabled & preservedSecretKeys + ImportMCPServersFromJSONUseCase + Skill Import/Export
        let saveMCP = SaveMCPServerUseCase(repository: mcpRepo, mcpService: mcpService, keychainService: keychain)
        let savedEnabled = try await saveMCP.execute(
            id: "created-enabled-stdio",
            name: "Preserved Secrets",
            transportType: .stdio,
            command: "npx",
            arguments: "-y @modelcontextprotocol/server-everything",
            url: nil,
            preferredToolName: nil,
            environmentSecrets: ["KEEP_KEY": "secret-keep", "DROP_KEY": "secret-drop"],
            isEnabled: false
        )
        let disabledCheck = try await mcpRepo.find(id: savedEnabled.id)
        try expect(disabledCheck?.isEnabled == false, "Explicit isEnabled=false should persist")
        let keepAccount = try expectUnwrapped(savedEnabled.environmentSecretRefs["KEEP_KEY"] as String?, "KEEP_KEY account expected")
        let dropAccount = try expectUnwrapped(savedEnabled.environmentSecretRefs["DROP_KEY"] as String?, "DROP_KEY account expected")

        _ = try await saveMCP.execute(
            id: savedEnabled.id,
            name: "Preserved Secrets",
            transportType: .stdio,
            command: "npx",
            arguments: "-y @modelcontextprotocol/server-everything",
            url: nil,
            preferredToolName: nil,
            environmentSecrets: [:],
            preservedSecretKeys: Set(["KEEP_KEY"]),
            isEnabled: false
        )
        let keepSecretAfterUpdate = try keychain.readSecret(service: KeychainConstants.mcpEnvironmentService, account: keepAccount)
        let dropSecretAfterUpdate = try keychain.readSecret(service: KeychainConstants.mcpEnvironmentService, account: dropAccount)
        try expect(keepSecretAfterUpdate == "secret-keep", "preservedSecretKeys must retain untouched secret")
        try expect(dropSecretAfterUpdate == nil, "Unpreserved secret key must be deleted from keychain")

        let createdEnabledDirect = try await saveMCP.execute(
            id: nil,
            name: "Enabled On Create",
            transportType: .streamableHTTP,
            command: nil,
            arguments: nil,
            url: "https://alpha.test/mcp",
            preferredToolName: nil,
            isEnabled: true
        )
        let foundCreatedEnabled = try await mcpRepo.find(id: createdEnabledDirect.id)
        try expect(foundCreatedEnabled?.isEnabled == true, "SaveMCPServerUseCase must honor isEnabled=true when creating a new server")

        let importMCPJSON = ImportMCPServersFromJSONUseCase(repository: mcpRepo, mcpService: mcpService, keychainService: keychain)
        let importedServers = try await importMCPJSON.execute(jsonString: #"""
        {"mcpServers":{"docs":{"command":"uvx","args":["mcp-server-fetch"],"env":{"API_TOKEN":"tok-123"},"disabled":true}}}
        """#)
        try expect(importedServers.count == 1 && importedServers[0].isEnabled == false && importedServers[0].command == "uvx", "ImportMCPServersFromJSONUseCase should parse Claude/Cursor JSON")
        let importedSecretAcc = try expectUnwrapped(importedServers[0].environmentSecretRefs["API_TOKEN"] as String?, "Imported env secret should save to keychain")
        let importedSecretValue = try keychain.readSecret(service: KeychainConstants.mcpEnvironmentService, account: importedSecretAcc)
        try expect(importedSecretValue == "tok-123", "Imported secret value must match")

        try expect(BuiltInSkillTemplates.all.count == 5, "Should provide 5 built-in Skill templates")
        let saveSkill = SaveSkillUseCase(repository: skillRepo)
        let importSkill = ImportSkillUseCase(saveSkillUseCase: saveSkill)
        let exportSkills = ExportSkillsUseCase()
        let batchSkills = try await importSkill.executeBatch(
            content: #"[{"name":"JSON Skill","description":"desc","system_prompt":"Analyze equations."}]"#,
            fileExtension: "json"
        )
        let mdSkill = try await importSkill.executeBatch(
            content: """
            ---
            name: Markdown Critique
            description: Review assumptions
            ---
            Critique every claim systematically.
            """,
            fileExtension: "md"
        )
        try expect(batchSkills.count == 1 && batchSkills[0].systemPrompt == "Analyze equations.", "ImportSkillUseCase should support JSON batch and system_prompt alias")
        try expect(mdSkill.count == 1 && mdSkill[0].name == "Markdown Critique" && mdSkill[0].description == "Review assumptions", "ImportSkillUseCase should support SKILL.md frontmatter")
        let exportedJSON = try exportSkills.execute(skills: batchSkills + mdSkill)
        try expect(exportedJSON.contains("JSON Skill") && exportedJSON.contains("Markdown Critique"), "ExportSkillsUseCase should serialize selected skills")

        // 7. DefaultLLMToolExecutor 新增学术工具 + exact page 检索不丢命中 + 自适应视觉参数
        let pMain = Paper(id: "agent-p1", title: "Attention Is All You Need", authors: ["Vaswani"], year: 2017, venue: "NeurIPS", doi: nil, abstract: "Transformer architecture", tags: ["transformer"], mainAttachmentID: "agent-att1", createdAt: now, updatedAt: now)
        let pLib = Paper(id: "agent-p2", title: "Retrieval-Augmented Generation for Knowledge Tasks", authors: ["Lewis"], year: 2020, venue: nil, doi: nil, abstract: "RAG overview", tags: ["rag"], mainAttachmentID: nil, createdAt: now, updatedAt: now)
        try await paperRepo.insert(pMain)
        try await paperRepo.insert(pLib)
        let attMain = Attachment(id: "agent-att1", paperID: pMain.id, fileName: "attention.pdf", fileType: .pdf, role: .paper, relativePath: "Papers/nonexistent.pdf", fileSize: 100, checksum: nil, createdAt: now)
        try await attachmentRepo.insert(attMain)
        try await textIndexRepo.replaceIndex(
            PaperTextIndex(
                paperID: pMain.id,
                attachmentID: attMain.id,
                sourceKind: .paperPDF,
                sourceFileSize: 100,
                sourceSignature: "metadata:size=100",
                extractorVersion: "full-document-text.v1",
                chunkerVersion: PaperTextChunker().version,
                chunkCount: 2,
                state: .ready,
                createdAt: now,
                updatedAt: now
            ),
            chunks: [
                PaperTextChunk(id: "c0", paperID: pMain.id, attachmentID: attMain.id, chunkIndex: 0, text: "Page 1 scaled dot-product attention baseline.", searchableText: "page 1 scaled dot product attention baseline", pageStart: 0, pageEnd: 0, createdAt: now, updatedAt: now),
                PaperTextChunk(id: "c1", paperID: pMain.id, attachmentID: attMain.id, chunkIndex: 1, text: "Page 2 multi-head self-attention table results.", searchableText: "page 2 multi head self attention table results", pageStart: 1, pageEnd: 1, createdAt: now, updatedAt: now)
            ],
            sections: [
                PaperTextSection(id: "sec1", paperID: pMain.id, attachmentID: attMain.id, sourceKind: .paperPDF, sectionKey: "s3", title: "3 Model Architecture", level: 1, pageStart: 1, pageEnd: 3, documentCharStart: 0, documentCharEnd: 100, chunkStartIndex: 0, chunkEndIndex: 1, createdAt: now, updatedAt: now)
            ]
        )
        try await annotationRepo.insert(PaperAnnotation(
            id: "ann1", paperID: pMain.id, attachmentID: attMain.id, kind: .highlight, color: .yellow, pageIndex: 1,
            rects: [NormalizedPDFRect(x: 0.1, y: 0.2, width: 0.3, height: 0.05)], quote: "Multi-Head Attention", comment: "Key block", createdAt: now, updatedAt: now
        ))
        try paperNoteStorage.save(content: "# 精读笔记\n\n重点关注公式(1)。", relativePath: "Notes/agent-n1.md")
        try await paperNoteRepo.insert(PaperNote(id: "note1", paperID: pMain.id, title: "Transformer 笔记", relativePath: "Notes/agent-n1.md", createdAt: now, updatedAt: now))

        let ensureIndex = EnsurePaperTextIndexUseCase(attachmentRepository: attachmentRepo, fileStorageService: storage, textExtractionService: SmokePDFTextExtractionService(text: ""), indexRepository: textIndexRepo)
        let retrieveChunks = RetrievePaperTextChunksUseCase(paperRepository: paperRepo, attachmentRepository: attachmentRepo, indexRepository: textIndexRepo, ensureIndexUseCase: ensureIndex)
        let buildProjCtx = BuildProjectContextUseCase(projectRepository: projectRepo, attachmentRepository: attachmentRepo, fileStorageService: storage, textExtractionService: SmokePDFTextExtractionService(text: ""), projectNoteRepository: projectNoteRepo, projectNoteStorage: projectNoteStorage, sourcePreferenceRepository: sourcePrefRepo)
        let visionMockMCP = SmokeAgentVisionMockMCPService()
        let executor = DefaultLLMToolExecutor(
            retrievePaperTextChunksUseCase: retrieveChunks,
            buildProjectContextUseCase: buildProjCtx,
            mcpService: visionMockMCP,
            visualContextProvider: SmokeAgentVisualProvider(tempDir: tempDir),
            fileStorageService: storage,
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            paperTextIndexRepository: textIndexRepo,
            pdfTextExtractionService: SmokePDFTextExtractionService(text: ""),
            paperAnnotationRepository: annotationRepo,
            paperNoteRepository: paperNoteRepo,
            paperNoteStorage: paperNoteStorage,
            projectNoteRepository: projectNoteRepo,
            projectNoteStorage: projectNoteStorage
        )

        let noProjectTools = await executor.getTools(for: LLMToolExecutionContext(
            session: ChatSession(id: "s-np", paperID: pMain.id, title: "S", createdAt: now, updatedAt: now),
            currentPage: 0, projectID: nil, contextRefs: []
        ))
        try expect(!noProjectTools.contains(where: { $0.name == "get_project_outline" }), "getTools(for:) without projectID must omit get_project_outline")
        try expect(noProjectTools.contains(where: { $0.name == "read_paper_pages" }) && noProjectTools.contains(where: { $0.name == "get_paper_outline" }), "getTools(for:) must expose new reading tools")

        let toolCtx = LLMToolExecutionContext(session: ChatSession(id: "s-p", paperID: pMain.id, title: "S", createdAt: now, updatedAt: now), currentPage: 1, currentAttachmentID: attMain.id, projectID: nil, contextRefs: [])
        let outlineRes = try await executor.execute(call: LLMToolCall(id: "t-out", name: "get_paper_outline", arguments: [:]), context: toolCtx)
        try expect(!outlineRes.isError && outlineRes.content.contains("3 Model Architecture"), "get_paper_outline should include indexed section titles")

        let readPagesRes = try await executor.execute(call: LLMToolCall(id: "t-pg", name: "read_paper_pages", arguments: ["start_page": .number(1), "end_page": .number(2)]), context: toolCtx)
        try expect(!readPagesRes.isError && readPagesRes.content.contains("indexed_chunks") && readPagesRes.content.contains("scaled dot-product"), "read_paper_pages should fall back to indexed chunks when PDF file missing")

        let notesRes = try await executor.execute(call: LLMToolCall(id: "t-note", name: "get_paper_notes_and_annotations", arguments: [:]), context: toolCtx)
        try expect(!notesRes.isError && notesRes.content.contains("Multi-Head Attention") && notesRes.content.contains("重点关注公式"), "get_paper_notes_and_annotations should return annotations and markdown notes")

        let libRes = try await executor.execute(call: LLMToolCall(id: "t-lib", name: "search_library_papers", arguments: ["query": .string("Knowledge")]), context: toolCtx)
        try expect(!libRes.isError && libRes.content.contains("Retrieval-Augmented Generation"), "search_library_papers should match papers in library")

        let pageSearchRes = try await executor.execute(call: LLMToolCall(id: "t-ps", name: "search_paper_text", arguments: ["query": .string("zzzzunmatchedtoken"), "page": .number(1)]), context: toolCtx)
        try expect(!pageSearchRes.isError && pageSearchRes.content.contains("scaled dot-product"), "search_paper_text with explicit page must keep page chunk despite low lexical score")

        let visRes = try await executor.execute(call: LLMToolCall(id: "t-vis", name: "analyze_current_visual", arguments: ["question": .string("读出图中数字")]), context: toolCtx)
        try expect(!visRes.isError && visionMockMCP.lastArgs["imagePath"] != nil && visionMockMCP.lastArgs["question"]?.stringValue == "读出图中数字", "analyze_current_visual should adapt arguments to vision MCP schema")

        // 8. GeneratePaperNoteWithSkillUseCase 缺失模型配置护栏 + LoadAgentToolsStatusUseCase + SendChatMessageUseCase + ChatContextTrace 兼容
        let skill = Skill(id: "sk-note", name: "Note", description: "d", systemPrompt: "Extract the main research question.", createdAt: now, updatedAt: now)
        try await skillRepo.save(skill)
        let missingConfigNoteUC = GeneratePaperNoteWithSkillUseCase(
            paperRepository: paperRepo,
            paperNoteRepository: paperNoteRepo,
            paperNoteStorage: paperNoteStorage,
            skillRepository: skillRepo,
            contextBuilder: SmokeToolLoopContextBuilder(),
            llmGateway: SmokeAgentMissingConfigGateway()
        )
        var threwSyncMissingConfig = false
        do {
            _ = try await missingConfigNoteUC.execute(paperID: pMain.id, skillID: skill.id, currentPage: 0, projectID: nil, modelProfileID: nil, thinkingEnabled: true)
        } catch {
            threwSyncMissingConfig = error.localizedDescription.contains("设置")
        }
        var threwStreamMissingConfig = false
        do {
            _ = try await missingConfigNoteUC.executeStreaming(paperID: pMain.id, skillID: skill.id, currentPage: 0, projectID: nil, modelProfileID: nil, thinkingEnabled: true, onChunk: { _ in })
        } catch {
            threwStreamMissingConfig = error.localizedDescription.contains("设置")
        }
        try expect(threwSyncMissingConfig && threwStreamMissingConfig, "GeneratePaperNoteWithSkillUseCase should throw validation error on missing_api_configuration")

        let statusUC = LoadAgentToolsStatusUseCase(toolExecutor: executor, mcpService: visionMockMCP)
        let toolsSummary = await statusUC.execute(context: toolCtx)
        try expect(toolsSummary.availableTools.map(\.name) == noProjectTools.map(\.name),
                   "Mention list must use the same routed tools as the executor")
        try expect(toolsSummary.builtInToolCount >= 6 && toolsSummary.hasActiveVisionMCP && toolsSummary.connectedMCPServerCount == 1, "LoadAgentToolsStatusUseCase should summarize built-in and MCP status")

        let chatSession = ChatSession(id: "agent-chat-s1", paperID: pMain.id, title: "Agent", createdAt: now, updatedAt: now)
        try await chatRepo.createSession(chatSession)
        let streamGateway = SmokeAgentStreamLoopGateway()
        let mentionContext = DefaultContextBuilder(
            paperRepository: paperRepo, attachmentRepository: attachmentRepo, fileStorageService: storage,
            textExtractionService: SmokePDFTextExtractionService(text: ""), buildProjectContextUseCase: buildProjCtx,
            skillRepository: skillRepo
        )
        try await testChatMentions(context: mentionContext, session: chatSession)
        let sendUC = SendChatMessageUseCase(chatRepository: chatRepo, contextBuilder: mentionContext, llmGateway: streamGateway, toolExecutor: executor)
        try await testUnavailableChatTool(
            send: sendUC, session: chatSession, repository: chatRepo, previouslyOffered: routedTools
        )
        try expect(streamGateway.requests.isEmpty, "Unavailable tool mentions must not reach the model")
        let stepRecorder = SmokeAgentStepRecorder()
        try await sendUC.executeStreaming(
            session: chatSession,
            currentMessages: [],
            userMessage: ChatMessage(id: "u1", sessionID: chatSession.id, role: .user, content: "$Note @get_paper_outline Check outline", createdAt: now),
            currentPage: 1,
            projectID: nil,
            includeAutomaticContext: false,
            allowToolCalls: true,
            onEvent: { event in
                stepRecorder.append(event)
            }
        )
        let finalSaved = try await chatRepo.messages(for: chatSession.id).last
        try expect(streamGateway.requests.count == 2 && streamGateway.requests.allSatisfy {
            $0.tools.map(\.name) == ["get_paper_outline"]
        }, "Only the explicitly mentioned tool should be offered in every model round")
        try expect(streamGateway.requests.first?.context.messages.first?.content.contains(skill.systemPrompt) == true,
                   "The mentioned saved skill must reach the model's system message")
        try expect(stepRecorder.steps.contains(where: { $0.status == .running && $0.toolName == "get_paper_outline" }), "Stream should emit running AgentToolStep")
        try expect(stepRecorder.steps.contains(where: { $0.status == .succeeded && $0.toolName == "get_paper_outline" }), "Stream should emit succeeded AgentToolStep")
        try expect(finalSaved?.contextTrace?.toolSteps.count == 1 && finalSaved?.contextTrace?.toolSteps.first?.status == .succeeded, "Persisted ChatContextTrace should store completed toolSteps")
        try await testChatRetryAndSessionIsolation(repository: chatRepo, session: chatSession)

        let legacyTraceData = Data(#"{"contextWindowTokens":4096,"inputTokenBudget":2048,"reservedResponseTokens":512,"totalInputTokens":256,"entries":[]}"#.utf8)
        let decodedLegacyTrace = try JSONDecoder().decode(ChatContextTrace.self, from: legacyTraceData)
        try expect(decodedLegacyTrace.toolSteps.isEmpty, "ChatContextTrace should backward-compatibly default missing toolSteps to empty")

        await mcpService.shutdown()
        print("· Agent 全链路（Schema/Provider/MCP/内置工具/Skill/UI状态/对话轨迹）冒烟检查通过")
    }

    private static func testUnavailableChatTool(
        send: SendChatMessageUseCase, session: ChatSession, repository: SQLiteChatRepository,
        previouslyOffered: [LLMTool]
    ) async throws {
        let missing = try expectUnwrapped(
            previouslyOffered.first { $0.name.hasPrefix("Beta__") }, "Expected a routed MCP tool"
        )
        let catalog = Set(previouslyOffered.map(\.name) + ["get_paper_outline"])
        for enabled in [true, false] {
            let message = ChatMessage(
                id: UUID().uuidString, sessionID: session.id, role: .user,
                content: "@get_paper_outline @\(missing.name) 查询", createdAt: Date()
            )
            do {
                try await send.executeStreaming(
                    session: session, currentMessages: [], userMessage: message, currentPage: 0,
                    projectID: nil, allowToolCalls: enabled, previouslyOfferedTools: catalog, onEvent: { _ in }
                )
                throw SmokeTestFailure("An offline or disabled tool must not silently fall back to automatic routing")
            } catch AppError.validation(let error) {
                try expect(error.contains(enabled ? missing.name : "已关闭"), "Expected a specific tool availability error")
            }
        }
        let messages = try await repository.messages(for: session.id)
        try expect(messages.isEmpty, "A rejected tool selection must not leave a phantom user message")
    }

    private static func testChatMentions(context: DefaultContextBuilder, session: ChatSession) async throws {
        func query(_ text: String) -> ChatMentionQuery? {
            ChatMentionQuery(text: text, selection: NSRange(location: text.utf16.count, length: 0))
        }
        try expect(query("$")?.trigger == "$" && query("@")?.trigger == "@", "Both mention lists should open")
        for text in ["/Note", "user@example.com", "$5", "$$x", "$x$", "$均值$", "\\$escaped", "已完成 @tool "] {
            try expect(query(text) == nil, "No mention query expected for \(text)")
        }
        let prefix = "📄 请用@目录"
        let text = prefix + " 总结章节"
        let partial = try expectUnwrapped(
            ChatMentionQuery(text: text, selection: NSRange(location: prefix.utf16.count, length: 0)),
            "Chinese tool search after emoji should be detected"
        )
        let insertion = try expectUnwrapped(partial.inserting("@get_paper_outline", in: text), "Should insert at caret")
        try expect(partial.filter == "目录" && insertion.text == "📄 请用@get_paper_outline 总结章节"
                   && insertion.selection.location == "📄 请用@get_paper_outline ".utf16.count,
                   "Insertion must preserve prefix, suffix and the UTF-16 caret")
        let ranges = ChatMention.matches(in: insertion.text, tokens: ["@get_paper_outline"]).map(\.range)
        let removal = try expectUnwrapped(
            ChatMentionQuery.deletionRange(in: insertion.text, selection: insertion.selection, mentions: ranges),
            "Backspace after a completed mention should remove the whole token"
        )
        try expect((insertion.text as NSString).replacingCharacters(in: removal, with: "") == "📄 请用总结章节",
                   "Backspace should preserve surrounding text")
        try expect(ChatMentionQuery.deletionRange(
            in: insertion.text, selection: NSRange(location: removal.location + 3, length: 0), mentions: ranges
        ) == nil, "Backspace inside a token must remain a normal edit")
        let tokens = ["$Paper", "$Paper review", "@docs_search", "@docs_search_v2"]
        let matches = ChatMention.matches(in: "$Paper review @docs_search_v2，name@docs_search $Paper$", tokens: tokens)
        try expect(matches.map(\.token) == ["$Paper review", "@docs_search_v2"], "Prefer exact names and avoid math/email")

        func prompt(_ content: String) async throws -> String {
            let message = ChatMessage(
                id: UUID().uuidString, sessionID: session.id, role: .user, content: content, createdAt: Date()
            )
            let result = try await context.buildContext(request: ContextBuildRequest(
                session: session, userMessage: message, recentMessages: [], contextRefs: [], currentPage: 0,
                projectID: nil, modelProfile: nil, automaticContextEnabled: false
            ))
            return result.messages.first?.content ?? ""
        }
        let template = try expectUnwrapped(BuiltInSkillTemplates.all.first, "Expected built-in template")
        let withSkill = try await prompt("$" + template.name + " 总结")
        let withoutSkill = try await prompt("继续")
        try expect(withSkill.contains(template.systemPrompt) && !withoutSkill.contains(template.systemPrompt),
                   "Built-in mention must work for one turn without persisting a selection")
        print("· @ 工具和 $ 技能的触发、光标插入、名称匹配与单轮提示词检查通过")
    }

    private static func testChatRetryAndSessionIsolation(
        repository: SQLiteChatRepository, session: ChatSession
    ) async throws {
        let switchSession = SwitchChatSessionUseCase(chatRepository: repository)
        let original = try await switchSession.execute(
            sessionID: session.id, scope: .paper, paperID: session.paperID, projectID: session.projectID
        )
        try expect(original.messages.count == 2, "Expected one completed turn before retry")
        do {
            _ = try await switchSession.execute(
                sessionID: session.id, scope: .project, paperID: "", projectID: UUID().uuidString
            )
            throw SmokeTestFailure("Opening a paper chat from project chat must fail")
        } catch AppError.notFound {}

        let now = Date()
        let oldQuestion = ChatMessage(
            id: UUID().uuidString, sessionID: session.id, role: .user, content: "Original", createdAt: now
        )
        let oldAnswer = ChatMessage(
            id: UUID().uuidString, sessionID: session.id, role: .assistant, content: "Original answer", createdAt: now
        )
        try await repository.appendMessage(oldQuestion)
        try await repository.appendMessage(oldAnswer)
        let replacement = ChatMessage(
            id: UUID().uuidString, sessionID: session.id, role: .user, content: "Edited", createdAt: now
        )
        let suffix = [oldQuestion.id, oldAnswer.id]
        let before = try await repository.messages(for: session.id)
        let missingModel = SendChatMessageUseCase(
            chatRepository: repository, contextBuilder: SmokeToolLoopContextBuilder(),
            llmGateway: SmokeAgentMissingConfigGateway()
        )
        do {
            try await missingModel.executeStreaming(
                session: session, currentMessages: original.messages, userMessage: replacement,
                currentPage: 0, projectID: session.projectID, replacingMessageIDs: suffix, onEvent: { _ in }
            )
            throw SmokeTestFailure("Missing model configuration must fail a retry")
        } catch AppError.validation {}
        let unchanged = try await repository.messages(for: session.id)
        try expect(unchanged == before, "A failed retry must keep both original messages")

        // 同时间戳的消息按 rowid 排序。冲突和第二次 INSERT 失败都必须保留原记录。
        let duplicate = ChatMessage(
            id: original.messages[0].id, sessionID: session.id, role: .assistant, content: "Collision", createdAt: now
        )
        do {
            try await repository.replaceTurn(expectedSuffix: [oldQuestion.id], user: replacement, assistant: duplicate)
            throw SmokeTestFailure("Retry must reject a changed suffix")
        } catch AppError.validation {}
        do {
            try await repository.replaceTurn(expectedSuffix: suffix, user: replacement, assistant: duplicate)
            throw SmokeTestFailure("Duplicate ID must roll back the whole transaction")
        } catch AppError.database {}
        let afterRollback = try await repository.messages(for: session.id)
        try expect(afterRollback == before, "Retry transaction must restore the deleted suffix on failure")

        let retry = SendChatMessageUseCase(
            chatRepository: repository, contextBuilder: SmokeToolLoopContextBuilder(),
            llmGateway: SmokeAgentStreamLoopGateway(), toolExecutor: SmokeToolLoopExecutor()
        )
        try await retry.executeStreaming(
            session: session, currentMessages: original.messages, userMessage: replacement,
            currentPage: 0, projectID: session.projectID, replacingMessageIDs: suffix, onEvent: { _ in }
        )
        let reloaded = try await repository.messages(for: session.id)
        try expect(reloaded.count == 4 && Array(reloaded.prefix(2)) == original.messages,
                   "Successful retry must preserve the prefix and replace just one turn")
        try expect(reloaded[2].id == replacement.id && reloaded.last?.content == "Outline summarized.",
                   "Reopening the conversation should show the edited question and final answer")
    }

    private static func testBrowserConnectorFolderSelectionAndLastFolderPersistence() async throws {
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let suiteName = "PaperReaderSmokeConnectorFolders-\(UUID().uuidString)"
        let tempDefaults = try expectUnwrapped(UserDefaults(suiteName: suiteName), "Should create isolated UserDefaults suite")
        defer { tempDefaults.removePersistentDomain(forName: suiteName) }

        let db = try SQLiteDatabase(url: dir.appendingPathComponent("connector-folders.sqlite"))
        let paperRepo = SQLitePaperRepository(database: db)
        let attachmentRepo = SQLiteAttachmentRepository(database: db)
        let folderRepo = SQLiteFolderRepository(database: db)
        let storage = LocalFileStorageService(baseURL: dir)

        let now = Date()
        let folderParent = Folder(id: "cf-parent", name: "Research", parentFolderID: nil, sortOrder: 0, createdAt: now, updatedAt: now)
        let folderA = Folder(id: "cf-a", name: "Agents", parentFolderID: "cf-parent", sortOrder: 0, createdAt: now, updatedAt: now)
        let folderB = Folder(id: "cf-b", name: "Systems", parentFolderID: nil, sortOrder: 1, createdAt: now, updatedAt: now)
        try await folderRepo.insert(folderParent)
        try await folderRepo.insert(folderA)
        try await folderRepo.insert(folderB)

        let pdf1 = dir.appendingPathComponent("connector-one.pdf")
        let pdf2 = dir.appendingPathComponent("connector-two.pdf")
        try writeTextPDF(to: pdf1, lines: ["Connector Paper One"], metadataTitle: "Connector Paper One")
        try writeTextPDF(to: pdf2, lines: ["Connector Paper Two"], metadataTitle: "Connector Paper Two")

        let importPaperUC = ImportPaperUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            folderRepository: folderRepo
        )
        let connectorImportUC = ImportPaperFromBrowserConnectorUseCase(
            downloadService: SmokeMappedPaperAssetDownloadService(mapping: [
                "https://example.org/one.pdf": pdf1,
                "https://example.org/two.pdf": pdf2
            ]),
            importPaperUseCase: importPaperUC,
            folderRepository: folderRepo
        )
        let listFoldersUC = ListFoldersUseCase(folderRepository: folderRepo)
        let reassignFolderUC = ReassignPaperFolderUseCase(paperRepository: paperRepo, folderRepository: folderRepo)

        let server = LocalBrowserConnectorHTTPServer(
            userDefaults: tempDefaults,
            listFoldersHandler: { try await listFoldersUC.execute() },
            assignFolderHandler: { paperID, previousFolderID, targetFolderID in
                try await reassignFolderUC.execute(
                    paperID: paperID,
                    previousFolderID: previousFolderID,
                    targetFolderID: targetFolderID
                )
            },
            importHandler: { capture in
                try await connectorImportUC.execute(capture: capture)
            }
        )

        func makeReq(method: String, path: String, jsonObject: Any? = nil) throws -> Data {
            var header = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nOrigin: chrome-extension://smoke\r\n"
            let body: Data
            if let jsonObject {
                body = try JSONSerialization.data(withJSONObject: jsonObject)
                header += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n"
            } else {
                body = Data()
            }
            header += "\r\n"
            var data = Data(header.utf8)
            data.append(body)
            return data
        }

        func parseResp(_ raw: Data) throws -> (status: Int, json: [String: Any]) {
            let separator = Data("\r\n\r\n".utf8)
            guard let range = raw.range(of: separator),
                  let headerText = String(data: raw[..<range.lowerBound], encoding: .utf8),
                  let statusLine = headerText.components(separatedBy: "\r\n").first,
                  let statusCode = statusLine.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else {
                throw SmokeTestFailure("Invalid HTTP response payload")
            }
            let json = try JSONSerialization.jsonObject(with: raw[range.upperBound...]) as? [String: Any] ?? [:]
            return (statusCode, json)
        }

        // 1. 首次查询文件夹列表应返回完整嵌套路径且 lastFolderID 为 null
        let folders1 = try parseResp(await server.handleHTTPRequestData(try makeReq(method: "GET", path: "/connector/folders")))
        try expect(folders1.status == 200, "GET /connector/folders should return 200")
        try expect(folders1.json["lastFolderID"] is NSNull, "Initial lastFolderID should be null")
        let items1 = try expectUnwrapped(folders1.json["folders"] as? [[String: Any]], "folders array missing")
        try expect(items1.count == 3 && (items1[1]["path"] as? String) == "Research / Agents" && (items1[1]["depth"] as? Int) == 1,
                   "GET /connector/folders should include nested folder path and depth")

        // 2. 指定 folderID 保存论文并记住上次文件夹
        let save1 = try parseResp(await server.handleHTTPRequestData(try makeReq(
            method: "POST",
            path: "/connector/savePaper",
            jsonObject: [
                "pdfURL": "https://example.org/one.pdf",
                "title": "Connector Paper One",
                "folderID": folderA.id
            ]
        )))
        try expect(save1.status == 201 && (save1.json["folderID"] as? String) == folderA.id,
                   "savePaper should persist paper into selected folder")
        let paper1ID = try expectUnwrapped(save1.json["paperID"] as? String, "paperID missing")
        let folderAPaperIDsAfterSave = try await folderRepo.paperIDs(folderID: folderA.id)
        try expect(folderAPaperIDsAfterSave == [paper1ID],
                   "Folder A should contain saved paper")

        // 3. 再次查询应返回上次使用的 folderA
        let folders2 = try parseResp(await server.handleHTTPRequestData(try makeReq(method: "GET", path: "/connector/folders")))
        try expect((folders2.json["lastFolderID"] as? String) == folderA.id,
                   "GET /connector/folders should remember last saved folder")

        // 4. 保存后直接切换文件夹（assignFolder）并同步更新 lastFolderID
        let assign1 = try parseResp(await server.handleHTTPRequestData(try makeReq(
            method: "POST",
            path: "/connector/assignFolder",
            jsonObject: [
                "paperID": paper1ID,
                "previousFolderID": folderA.id,
                "targetFolderID": folderB.id
            ]
        )))
        try expect(assign1.status == 200 && (assign1.json["folderID"] as? String) == folderB.id,
                   "assignFolder should move paper to target folder")
        let folderAPaperIDsAfterMove = try await folderRepo.paperIDs(folderID: folderA.id)
        let folderBPaperIDsAfterMove = try await folderRepo.paperIDs(folderID: folderB.id)
        try expect(folderAPaperIDsAfterMove.isEmpty && folderBPaperIDsAfterMove == [paper1ID],
                   "Paper should be moved from folder A to folder B")
        try expect(LocalBrowserConnectorHTTPServer.loadLastSavedFolderID(userDefaults: tempDefaults) == folderB.id,
                   "assignFolder should update remembered last folder")

        // 5. 删除目标文件夹后查询应自动清理失效记忆并回退为 null
        try await folderRepo.delete(id: folderB.id)
        let folders3 = try parseResp(await server.handleHTTPRequestData(try makeReq(method: "GET", path: "/connector/folders")))
        try expect(folders3.json["lastFolderID"] is NSNull && LocalBrowserConnectorHTTPServer.loadLastSavedFolderID(userDefaults: tempDefaults) == nil,
                   "Deleted lastFolderID should fall back to null cleanly")

        // 6. 先保存回 folderA，再显式以 folderID: null 保存第二篇，重置 lastFolderID 为 nil
        _ = try parseResp(await server.handleHTTPRequestData(try makeReq(
            method: "POST",
            path: "/connector/assignFolder",
            jsonObject: ["paperID": paper1ID, "targetFolderID": folderA.id]
        )))
        try expect(LocalBrowserConnectorHTTPServer.loadLastSavedFolderID(userDefaults: tempDefaults) == folderA.id,
                   "assignFolder should record folderA")

        let save2 = try parseResp(await server.handleHTTPRequestData(try makeReq(
            method: "POST",
            path: "/connector/savePaper",
            jsonObject: [
                "pdfURL": "https://example.org/two.pdf",
                "title": "Connector Paper Two",
                "folderID": NSNull()
            ]
        )))
        try expect(save2.status == 201 && (save2.json["folderID"] is NSNull),
                   "Explicit null folderID should save to root library")
        try expect(LocalBrowserConnectorHTTPServer.loadLastSavedFolderID(userDefaults: tempDefaults) == nil,
                   "Saving to root library should clear lastFolderID")

        print("· 浏览器连接器快速文件夹选择与默认记忆冒烟检查通过")
    }

    @MainActor
    private static func testReadingStatusSliderGeometryPaletteAndViewModel() async throws {
        // 1. 滑块纯几何计算与边界吸附
        try expect(PaperReadingStatusSliderGeometry.index(for: .unread) == 0, "unread index should be 0")
        try expect(PaperReadingStatusSliderGeometry.index(for: .reading) == 1, "reading index should be 1")
        try expect(PaperReadingStatusSliderGeometry.index(for: .finished) == 2, "finished index should be 2")
        try expect(PaperReadingStatusSliderGeometry.thumbOffset(for: .unread) == 0, "unread offset should be 0")
        try expect(PaperReadingStatusSliderGeometry.thumbOffset(for: .reading) == 48, "reading offset should be 48")
        try expect(PaperReadingStatusSliderGeometry.thumbOffset(for: .finished) == 96, "finished offset should be 96")

        try expect(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: -20) == .unread, "negative offset should clamp to unread")
        try expect(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 23.9) == .unread, "before midpoint 24 should snap to unread")
        try expect(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 24.0) == .reading, "midpoint 24 should snap to reading")
        try expect(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 71.9) == .reading, "before midpoint 72 should snap to reading")
        try expect(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 72.0) == .finished, "midpoint 72 should snap to finished")
        try expect(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 160) == .finished, "overflow offset should clamp to finished")

        try expect(PaperReadingStatusSliderGeometry.status(forTapLocationX: 10) == .unread, "left segment tap should select unread")
        try expect(PaperReadingStatusSliderGeometry.status(forTapLocationX: 74) == .reading, "middle segment tap should select reading")
        try expect(PaperReadingStatusSliderGeometry.status(forTapLocationX: 130) == .finished, "right segment tap should select finished")
        try expect(PaperReadingStatusSliderGeometry.dragStartOffset(currentStatus: .reading, startLocationX: 70) == 48, "dragging inside active thumb should keep current offset")
        try expect(PaperReadingStatusSliderGeometry.dragStartOffset(currentStatus: .unread, startLocationX: 122) == 96, "dragging from outside thumb should center on pointer")
        try expect(PaperReadingStatusSliderGeometry.adjacentStatus(from: .unread, delta: -1) == .unread, "decrement at unread should stay unread")
        try expect(PaperReadingStatusSliderGeometry.adjacentStatus(from: .unread, delta: 1) == .reading, "increment at unread should move to reading")
        try expect(PaperReadingStatusSliderGeometry.adjacentStatus(from: .finished, delta: 1) == .finished, "increment at finished should stay finished")

        // 2. 三态浅红 / 浅绿 / 浅蓝配色解析（深浅色外观）
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            try expect(PaperReadingStatusPalette.resolve(for: .unread, colorScheme: scheme).hue == .lightRed, "unread must map to lightRed")
            try expect(PaperReadingStatusPalette.resolve(for: .reading, colorScheme: scheme).hue == .lightGreen, "reading must map to lightGreen")
            try expect(PaperReadingStatusPalette.resolve(for: .finished, colorScheme: scheme).hue == .lightBlue, "finished must map to lightBlue")
        }

        // 3. LibraryViewModel 乐观更新、无跳动排序、持久化、筛选同步与失败回滚
        let tempDir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let db = try SQLiteDatabase(url: tempDir.appendingPathComponent("smoke.sqlite"))
        let sqlitePaperRepo = SQLitePaperRepository(database: db)
        let spyPaperRepo = SmokeSpyPaperRepository(base: sqlitePaperRepo)
        let attachmentRepo = SQLiteAttachmentRepository(database: db)
        let folderRepo = SQLiteFolderRepository(database: db)
        let projectRepo = SQLiteProjectRepository(database: db)
        let textIndexRepo = SQLitePaperTextIndexRepository(database: db)
        let storage = LocalFileStorageService(baseURL: tempDir)

        let now = Date()
        let p1 = Paper(
            id: "slider-p1",
            title: "Newer Unread Paper",
            authors: ["Alice"],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            readingStatus: .unread,
            lastOpenedAt: nil,
            createdAt: now,
            updatedAt: now
        )
        let p2 = Paper(
            id: "slider-p2",
            title: "Older Unread Paper",
            authors: ["Bob"],
            year: 2025,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            readingStatus: .unread,
            lastOpenedAt: nil,
            createdAt: now.addingTimeInterval(-3600),
            updatedAt: now.addingTimeInterval(-3600)
        )
        try await spyPaperRepo.insert(p1)
        try await spyPaperRepo.insert(p2)

        // 只有相邻操作不足五分钟才确认整段时长。切换焦点、迟到的关闭和重新打开不能重复计时。
        let tracker = ReadingTimeTracker(recorder: RecordReadingTimeUseCase(repository: sqlitePaperRepo))
        let first = UUID(), second = UUID()
        tracker.start(owner: first, paperID: p1.id, at: 0)
        tracker.activity(owner: first, paperID: p1.id, at: 45)
        tracker.activity(owner: first, paperID: p1.id, at: 345)
        tracker.start(owner: second, paperID: p2.id, at: 360)
        tracker.stop(owner: first, at: 365)
        tracker.activity(owner: second, paperID: p2.id, at: 659)
        tracker.stop(owner: second, at: 1000)
        tracker.start(owner: first, paperID: p1.id, at: 2000)
        await tracker.finish(at: 2020)
        let savedFirst = try await sqlitePaperRepo.find(id: p1.id)
        let savedSecond = try await sqlitePaperRepo.find(id: p2.id)
        try expect(savedFirst?.readingTime == 80 && savedSecond?.readingTime == 299, "Exclude complete idle gaps and background time")
        try expect(ReadingTimeFormatter.string(59.99) == "0分" && ReadingTimeFormatter.string(80) == "1分"
                   && ReadingTimeFormatter.string(4321) == "1小时12分", "Show completed reading minutes only")

        let vm = LibraryViewModel(
            listPapersUseCase: ListPapersUseCase(paperRepository: spyPaperRepo),
            listPaperItemsUseCase: ListPaperItemsUseCase(paperRepository: spyPaperRepo, attachmentRepository: attachmentRepo),
            listPapersInFolderUseCase: ListPapersInFolderUseCase(
                paperRepository: spyPaperRepo,
                attachmentRepository: attachmentRepo,
                folderRepository: folderRepo
            ),
            importPaperUseCase: ImportPaperUseCase(
                paperRepository: spyPaperRepo,
                attachmentRepository: attachmentRepo,
                fileStorageService: storage
            ),
            importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase(
                paperRepository: spyPaperRepo,
                attachmentRepository: attachmentRepo,
                fileStorageService: storage
            ),
            renamePaperUseCase: RenamePaperUseCase(paperRepository: spyPaperRepo),
            deletePaperUseCase: DeletePaperUseCase(
                paperRepository: spyPaperRepo,
                projectRepository: projectRepo,
                fileStorageService: storage
            ),
            deleteSupplementaryAttachmentUseCase: DeleteSupplementaryAttachmentUseCase(
                attachmentRepository: attachmentRepo,
                fileStorageService: storage
            ),
            updatePaperReadingStatusUseCase: UpdatePaperReadingStatusUseCase(paperRepository: spyPaperRepo),
            searchLibraryUseCase: SearchLibraryUseCase(textIndexRepository: textIndexRepo)
        )

        await vm.selectFolder(nil)
        try expect(vm.items.map(\.id) == ["slider-p1", "slider-p2"], "Initial order should be [p1, p2]")

        // 原地切换状态且不触发整表重排跳动
        await vm.setReadingStatus(paperID: "slider-p2", status: .reading)
        try expect(vm.errorMessage == nil, "Updating status should succeed cleanly")
        try expect(vm.items.map(\.id) == ["slider-p1", "slider-p2"], "Updating status without status filter must preserve row order")
        try expect(vm.items[1].paper.readingStatus == .reading, "In-memory item should reflect .reading")
        let persistedReading = try await spyPaperRepo.find(id: "slider-p2")
        try expect(persistedReading?.readingStatus == .reading, "SQLite should persist .reading")
        try expect(persistedReading?.readingTime == 299, "Reading status edits must preserve elapsed time")

        // 重复设置相同状态应直接跳过持久化
        let updatesBeforeNoOp = spyPaperRepo.updateCallCount
        await vm.setReadingStatus(paperID: "slider-p2", status: .reading)
        try expect(spyPaperRepo.updateCallCount == updatesBeforeNoOp, "Setting identical status should be a no-op")

        // 开启阅读状态筛选后，切出当前筛选状态应刷新并移除条目
        vm.filterCriteria = LibraryFilterCriteria(readingStatusFilter: .unread)
        await vm.selectFolder(nil)
        try expect(vm.items.map(\.id) == ["slider-p1"], "Filtered unread list should contain p1")
        await vm.setReadingStatus(paperID: "slider-p1", status: .finished)
        try expect(vm.items.isEmpty, "Paper switched away from active filter should be removed from filtered list")
        let persistedFinished = try await spyPaperRepo.find(id: "slider-p1")
        try expect(persistedFinished?.readingStatus == .finished, "SQLite should persist .finished")

        // 持久化失败时自动回滚状态并反馈错误
        vm.filterCriteria = LibraryFilterCriteria()
        await vm.selectFolder(nil)
        spyPaperRepo.updateError = AppError.database("smoke simulated failure")
        await vm.setReadingStatus(paperID: "slider-p2", status: .finished)
        try expect(vm.items.first(where: { $0.id == "slider-p2" })?.paper.readingStatus == .reading, "Failed update should roll back to previous status")
        try expect(vm.errorMessage != nil, "Failed update should expose errorMessage")

        print("· 阅读状态三选项滑动按钮几何、配色与视图模型冒烟检查通过")
    }

    private static func testReaderTabBarLayoutBrowserSizing() throws {
        // 1. 空标签与无效容器宽度回退
        let empty = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 0)
        try expect(empty.tabWidth == 0, "Empty tab bar should compute tabWidth 0")
        try expect(!empty.needsScroll, "Empty tab bar should not scroll")
        try expect(empty.showsIcon && empty.alwaysShowsCloseButton, "Empty tab bar defaults should enable icon and close button")

        for invalidWidth in [CGFloat(0), -120, .nan, .infinity] {
            let fallback = ReaderTabBarLayout.compute(containerWidth: invalidWidth, tabCount: 4)
            try expect(fallback.tabWidth == ReaderTabBarLayout.defaultMaxTabWidth, "Invalid container width should fall back to maxTabWidth")
            try expect(!fallback.needsScroll, "Fallback layout should not force scroll")
        }

        // 2. 少量标签保持上限宽度（224pt）且不滚动
        for count in 1...4 {
            let metrics = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: count)
            try expect(metrics.tabWidth == ReaderTabBarLayout.defaultMaxTabWidth, "Few tabs (\(count)) should stay at max width 224")
            try expect(!metrics.needsScroll, "Few tabs should not need scroll")
            try expect(metrics.showsIcon && metrics.alwaysShowsCloseButton, "Few tabs should show icon and close button")
        }

        // 3. 标签增多时等比缩小且严格不超出可用总宽度，宽度随数量单调不增
        let containerWidth: CGFloat = 980
        var previousWidth = ReaderTabBarLayout.defaultMaxTabWidth
        for count in [5, 6, 8, 10, 14] {
            let metrics = ReaderTabBarLayout.compute(containerWidth: containerWidth, tabCount: count)
            try expect(metrics.tabWidth < ReaderTabBarLayout.defaultMaxTabWidth, "Tab width for \(count) tabs should shrink below max")
            try expect(metrics.tabWidth >= ReaderTabBarLayout.defaultMinTabWidth, "Tab width for \(count) tabs should stay >= min")
            try expect(!metrics.needsScroll, "Layout for \(count) tabs at 980pt should fit without scrolling")
            try expect(metrics.tabWidth <= previousWidth, "Tab width should decrease monotonically as tab count increases")
            previousWidth = metrics.tabWidth

            let usableWidth = containerWidth - metrics.horizontalPadding * 2
            let occupiedWidth = CGFloat(count) * metrics.tabWidth + CGFloat(count - 1) * metrics.spacing
            try expect(occupiedWidth <= usableWidth, "Total occupied tab strip width must not exceed usable container width")
        }

        // 4. 紧凑阈值：图标隐藏（<104pt）与常驻关闭按钮隐藏（<84pt）
        let eightTabs = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 8)
        try expect(eightTabs.tabWidth == 114, "8 tabs in 980pt should compute width 114")
        try expect(eightTabs.showsIcon && eightTabs.alwaysShowsCloseButton, "114pt tab should show icon and close button")

        let tenTabs = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 10)
        try expect(tenTabs.tabWidth == 90, "10 tabs in 980pt should compute width 90")
        try expect(!tenTabs.showsIcon, "90pt tab should hide icon")
        try expect(tenTabs.alwaysShowsCloseButton, "90pt tab should keep close button visible")

        let fourteenTabs = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 14)
        try expect(fourteenTabs.tabWidth == 62, "14 tabs in 980pt should compute width 62")
        try expect(!fourteenTabs.showsIcon && !fourteenTabs.alwaysShowsCloseButton, "62pt tab should hide icon and non-active close button")

        // 5. 极多标签触达最小可读宽度（56pt）并启用横向滚动
        let twentyTabs = ReaderTabBarLayout.compute(containerWidth: 980, tabCount: 20)
        try expect(twentyTabs.tabWidth == ReaderTabBarLayout.defaultMinTabWidth, "20 tabs in 980pt should clamp to minTabWidth 56")
        try expect(twentyTabs.needsScroll, "20 tabs in 980pt should enable horizontal scroll")
        try expect(!twentyTabs.showsIcon && !twentyTabs.alwaysShowsCloseButton, "56pt tab should stay compact")

        // 6. 窗口变宽后标签随之放宽但受上限约束
        let wideTen = ReaderTabBarLayout.compute(containerWidth: 1440, tabCount: 10)
        try expect(wideTen.tabWidth > tenTabs.tabWidth, "Wider window should widen tabs")
        try expect(wideTen.showsIcon && !wideTen.needsScroll, "10 tabs in 1440pt should restore icon without scrolling")
        let wideThree = ReaderTabBarLayout.compute(containerWidth: 1440, tabCount: 3)
        try expect(wideThree.tabWidth == ReaderTabBarLayout.defaultMaxTabWidth, "Few tabs in wide window should stay capped at 224pt")

        print("· 阅读器浏览器风格自适应标签栏布局冒烟检查通过")
    }

    private static func testPaperDialogPolicyAndThemeTokens() throws {
        // 1. 弹窗宽度随按钮数量分级
        try expect(
            PaperDialogLayoutPolicy.preferredWidth(actionCount: 1) == PaperDialogLayoutPolicy.standardWidth,
            "Single-action dialog should use standard width"
        )
        try expect(
            PaperDialogLayoutPolicy.preferredWidth(actionCount: 2) == PaperDialogLayoutPolicy.standardWidth,
            "Two-action dialog should use standard width"
        )
        try expect(
            PaperDialogLayoutPolicy.preferredWidth(actionCount: 3) == PaperDialogLayoutPolicy.wideActionWidth,
            "Three-action dialog should use wide action width"
        )

        // 2. 语义图标解析与显式覆盖
        try expect(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .destructive,
                title: "删除对话",
                primaryActionTitle: "删除",
                explicitImage: nil
            ) == "trash",
            "Delete destructive dialog should resolve trash icon"
        )
        try expect(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .destructive,
                title: "停止生成并切换对话？",
                primaryActionTitle: "停止并切换",
                explicitImage: nil
            ) == "exclamationmark.triangle",
            "Non-delete destructive dialog should resolve warning triangle icon"
        )
        try expect(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .destructive,
                title: "删除对话",
                primaryActionTitle: "删除",
                explicitImage: "  bolt.slash  "
            ) == "bolt.slash",
            "Explicit icon override should win when non-empty"
        )
        try expect(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .error,
                title: "操作失败",
                primaryActionTitle: "确定",
                explicitImage: nil
            ) == "exclamationmark.triangle",
            "Error dialog should resolve triangle icon"
        )
        try expect(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .success,
                title: "版本检查",
                primaryActionTitle: "好",
                explicitImage: nil
            ) == "checkmark.circle",
            "Success dialog should resolve checkmark circle icon"
        )
        try expect(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .info,
                title: "提示",
                primaryActionTitle: "确定",
                explicitImage: "  "
            ) == "info.circle",
            "Info dialog with blank override should fall back to info circle icon"
        )

        // 3. 按钮排列：1/2 按钮全右对齐且取消在左；3+ 按钮取消居左，主动作居最右
        let oneButton = PaperDialogLayoutPolicy.orderedActionIndices(roles: [.primary])
        try expect(oneButton.leading.isEmpty && oneButton.trailing == [0], "Single button should align trailing")

        let twoButtons = PaperDialogLayoutPolicy.orderedActionIndices(roles: [.destructive, .cancel])
        try expect(
            twoButtons.leading.isEmpty && twoButtons.trailing == [1, 0],
            "Two-button dialog should place cancel left of destructive action"
        )

        let threeButtons = PaperDialogLayoutPolicy.orderedActionIndices(roles: [.primary, .secondary, .cancel])
        try expect(
            threeButtons.leading == [2] && threeButtons.trailing == [1, 0],
            "Three-button dialog should place cancel on leading side and primary rightmost"
        )

        // 4. 按钮突出度与快捷键安全约束（破坏性操作绝不绑定回车默认键）
        try expect(
            PaperDialogActionRole.cancel.buttonProminence(actionCount: 2) == .secondary,
            "Cancel in two-action dialog should use secondary prominence"
        )
        try expect(
            PaperDialogActionRole.cancel.buttonProminence(actionCount: 3) == .ghost,
            "Cancel in three-action dialog should use ghost prominence"
        )
        try expect(
            PaperDialogActionRole.primary.isDefaultShortcutCandidate,
            "Primary role should accept default Return shortcut"
        )
        try expect(
            !PaperDialogActionRole.destructive.isDefaultShortcutCandidate,
            "Destructive role must never accept default Return shortcut"
        )
        try expect(
            PaperDialogActionRole.cancel.isCancelShortcutCandidate,
            "Cancel role should bind Esc cancel shortcut"
        )

        // 5. 文本输入规范化与危险按钮主题令牌
        try expect(
            PaperDialogLayoutPolicy.normalizedTextInput("   \n\t ") == nil,
            "Blank input should normalize to nil"
        )
        try expect(
            PaperDialogLayoutPolicy.normalizedTextInput("  新文件夹  ") == "新文件夹",
            "Text input should trim surrounding whitespace"
        )

        let light = ThemeTokens.forColorScheme(.light)
        let dark = ThemeTokens.forColorScheme(.dark)
        try expect(light.dangerFill == Color(red: 0.760, green: 0.220, blue: 0.220), "Light dangerFill mismatch")
        try expect(light.dangerForeground == Color.white, "Light dangerForeground mismatch")
        try expect(dark.dangerFill == Color(red: 0.780, green: 0.240, blue: 0.245), "Dark dangerFill mismatch")
        try expect(dark.dangerForeground == Color.white, "Dark dangerForeground mismatch")

        print("· 统一弹窗策略（PaperDialog）与危险按钮主题令牌冒烟检查通过")
    }

    private static func testChatSessionAutoTitleAndLegacyBackfill() async throws {
        // 1. 标题策略：默认识别、清洗与本地兜底
        try expect(ChatSessionTitlePolicy.isDefaultTitle("新对话"), "新对话 should be treated as default title")
        try expect(ChatSessionTitlePolicy.isDefaultTitle("Chat about AutoScientists"), "Legacy English title should be default")
        try expect(ChatSessionTitlePolicy.isDefaultTitle("项目对话：科研课题"), "Legacy project title should be default")
        try expect(!ChatSessionTitlePolicy.isDefaultTitle("公式渲染错误修复"), "Concise summary title should not be default")
        try expect(
            ChatSessionTitlePolicy.sanitize("<think>分析中</think>\n标题：「公式渲染错误修复。」\n更多解释") == "公式渲染错误修复",
            "Sanitizer should strip think blocks, prefixes, quotes, trailing punctuation and extra lines"
        )

        let baseDir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseDir) }
        let db = try SQLiteDatabase(url: baseDir.appendingPathComponent("chat-title.sqlite"))
        let paperRepo = SQLitePaperRepository(database: db)
        let chatRepo = SQLiteChatRepository(database: db)
        let now = Date()
        let paper = Paper(
            id: "paper-title-smoke",
            title: "AutoScientists: Self-Organizing Agent Teams for Long-Running Scientific Experimentation",
            authors: ["Alice"],
            year: 2026,
            venue: "NeurIPS",
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepo.insert(paper)

        // 2. 新建单篇与项目会话默认标题统一为“新对话”
        let createUseCase = CreateChatSessionUseCase(chatRepository: chatRepo)
        let createdPaperChat = try await createUseCase.execute(
            paperID: paper.id,
            paperTitle: paper.title,
            projectID: nil,
            modelProfileID: nil,
            thinkingEnabled: true
        )
        try expect(createdPaperChat.session.title == ChatSessionTitlePolicy.defaultTitle, "New paper chat should default to 新对话")

        // 3. LLM 自动总结（关闭思考）并保留 updated_at
        let u1 = ChatMessage(
            id: "u1",
            sessionID: createdPaperChat.session.id,
            role: .user,
            content: "请分析第3节的消融实验设计并说明核心发现",
            createdAt: now
        )
        let a1 = ChatMessage(
            id: "a1",
            sessionID: createdPaperChat.session.id,
            role: .assistant,
            content: "第3节通过移除反思代理验证了长期规划稳定性。",
            createdAt: now.addingTimeInterval(2)
        )
        try await chatRepo.appendMessage(u1)
        try await chatRepo.appendMessage(a1)
        let beforeAutoTitle = try expectUnwrapped(try await chatRepo.findSession(id: createdPaperChat.session.id), "Session should exist")

        let successGateway = SmokeAutoTitleLLMGateway(mode: .success("标题：第3节消融实验分析。"))
        let autoTitleUseCase = GenerateChatSessionTitleUseCase(chatRepository: chatRepo, llmGateway: successGateway)
        let generated = await autoTitleUseCase.executeIfNeeded(
            session: beforeAutoTitle,
            messages: [u1, a1],
            preferredModelProfileID: "model-1"
        )
        try expect(generated == "第3节消融实验分析", "Auto title should return cleaned LLM summary")
        let lastReq = await successGateway.lastRequest()
        try expect(lastReq?.thinkingEnabled == false, "Auto title generation must disable thinking mode")
        let afterAutoTitle = try expectUnwrapped(try await chatRepo.findSession(id: createdPaperChat.session.id), "Session should exist")
        try expect(afterAutoTitle.title == "第3节消融实验分析", "Persisted title should match generated title")
        try expect(
            abs(afterAutoTitle.updatedAt.timeIntervalSince(beforeAutoTitle.updatedAt)) < 0.01,
            "Auto title update must preserve session updated_at"
        )

        // 4. 离线/未配置模型时自动降级为本地规则标题
        let fallbackSession = ChatSession(
            id: "session-fallback-smoke",
            paperID: paper.id,
            title: ChatSessionTitlePolicy.defaultTitle,
            createdAt: now,
            updatedAt: now
        )
        try await chatRepo.createSession(fallbackSession)
        let fallbackGateway = SmokeAutoTitleLLMGateway(mode: .missingConfig)
        let fallbackUseCase = GenerateChatSessionTitleUseCase(chatRepository: chatRepo, llmGateway: fallbackGateway)
        let fallbackTitle = await fallbackUseCase.executeIfNeeded(
            session: fallbackSession,
            messages: [
                ChatMessage(id: "fu1", sessionID: fallbackSession.id, role: .user, content: "$公式推导 请帮我推导注意力缩放因子？", createdAt: now),
                ChatMessage(id: "fa1", sessionID: fallbackSession.id, role: .assistant, content: "缩放因子用于防止点积方差过大。", createdAt: now.addingTimeInterval(1))
            ],
            preferredModelProfileID: nil
        )
        try expect(fallbackTitle == "推导注意力缩放因子", "Fallback title should strip mentions and polite prefixes")

        // 5. 并发手动重命名保护：绝不覆盖用户手动重命名
        let manualSession = ChatSession(
            id: "session-manual-smoke",
            paperID: paper.id,
            title: ChatSessionTitlePolicy.defaultTitle,
            createdAt: now,
            updatedAt: now
        )
        try await chatRepo.createSession(manualSession)
        let raceGateway = SmokeAutoTitleLLMGateway(mode: .hookedSuccess("自动生成的标题") {
            try? await chatRepo.renameSession(sessionID: manualSession.id, title: "手动命名标题")
        })
        let raceUseCase = GenerateChatSessionTitleUseCase(chatRepository: chatRepo, llmGateway: raceGateway)
        let raceResult = await raceUseCase.executeIfNeeded(
            session: manualSession,
            messages: [
                ChatMessage(id: "mu1", sessionID: manualSession.id, role: .user, content: "对比实验成本", createdAt: now),
                ChatMessage(id: "ma1", sessionID: manualSession.id, role: .assistant, content: "成本主要来自工具调用。", createdAt: now.addingTimeInterval(1))
            ],
            preferredModelProfileID: nil
        )
        try expect(raceResult == nil, "Auto title should bail out when user manually renamed concurrently")
        let manualAfter = try expectUnwrapped(try await chatRepo.findSession(id: manualSession.id), "Manual session should exist")
        try expect(manualAfter.title == "手动命名标题", "Manual rename must be preserved")

        // 6. 旧版 "Chat about ..." 历史会话自动回填与空会话归一
        let legacyFilled = ChatSession(
            id: "legacy-filled-smoke",
            paperID: paper.id,
            title: "Chat about \(paper.title)",
            createdAt: now.addingTimeInterval(-600),
            updatedAt: now.addingTimeInterval(-600)
        )
        let legacyEmpty = ChatSession(
            id: "legacy-empty-smoke",
            paperID: paper.id,
            title: "Chat about \(paper.title)",
            createdAt: now.addingTimeInterval(-300),
            updatedAt: now.addingTimeInterval(-300)
        )
        try await chatRepo.createSession(legacyFilled)
        try await chatRepo.createSession(legacyEmpty)
        try await chatRepo.appendMessage(ChatMessage(
            id: "lu1",
            sessionID: legacyFilled.id,
            role: .user,
            content: "多智能体如何避免实验陷入死循环？",
            createdAt: now.addingTimeInterval(-590)
        ))
        try await chatRepo.appendMessage(ChatMessage(
            id: "la1",
            sessionID: legacyFilled.id,
            role: .assistant,
            content: "通过周期性监督者和预算上限避免死循环。",
            createdAt: now.addingTimeInterval(-585)
        ))

        let backfillGateway = SmokeAutoTitleLLMGateway(mode: .success("多智能体防死循环机制"))
        let backfillUseCase = GenerateChatSessionTitleUseCase(chatRepository: chatRepo, llmGateway: backfillGateway)
        let allSessions = try await chatRepo.listSessions(for: paper.id, projectID: nil)
        let backfilled = await backfillUseCase.backfillDefaultTitlesIfNeeded(
            sessions: allSessions,
            preferredModelProfileID: nil,
            maxCount: 8,
            onTitleUpdated: nil
        )
        try expect(backfilled[legacyFilled.id] == "多智能体防死循环机制", "Legacy non-empty session should be summarized")
        try expect(backfilled[legacyEmpty.id] == ChatSessionTitlePolicy.defaultTitle, "Legacy empty session should normalize to 新对话")

        print("· 历史对话标题自动总结与旧版回填冒烟检查通过")
    }

    @MainActor
    private static func testChatPanelMessageListLayoutAndScrollBounds() async throws {
        // 1. 纯几何边界验证：零宽跳过、短内容保底视口高度、长折行内容撑开文档、缩小时钳制滚动偏移
        try expect(
            ChatMessageListLayoutGeometry.computeDocumentMetrics(
                viewportSize: CGSize(width: 0, height: 420),
                measuredContentHeight: 600
            ) == nil,
            "Zero-width viewport should skip document measurement"
        )
        let shortMetrics = try expectUnwrapped(
            ChatMessageListLayoutGeometry.computeDocumentMetrics(
                viewportSize: CGSize(width: 340, height: 480),
                measuredContentHeight: 118.2
            ),
            "Short content should compute valid metrics"
        )
        try expect(shortMetrics.hostingFrame == CGRect(x: 0, y: 0, width: 340, height: 119), "Short hosting frame should match ceiled content height")
        try expect(shortMetrics.documentSize == CGSize(width: 340, height: 480), "Short document height should fill viewport")

        let tallMetrics = try expectUnwrapped(
            ChatMessageListLayoutGeometry.computeDocumentMetrics(
                viewportSize: CGSize(width: 340, height: 480),
                measuredContentHeight: 965.4
            ),
            "Tall content should compute valid metrics"
        )
        try expect(tallMetrics.hostingFrame == CGRect(x: 0, y: 0, width: 340, height: 966), "Tall hosting frame should match full wrapped height")
        try expect(tallMetrics.documentSize == CGSize(width: 340, height: 966), "Tall document size should expand to full wrapped height")
        try expect(
            ChatMessageListLayoutGeometry.clampedOriginY(currentOriginY: 900, documentHeight: 620, viewportHeight: 400) == 220,
            "clampedOriginY should clamp overscrolled bottom origin"
        )
        try expect(
            ChatMessageListLayoutGeometry.resolveViewportProposal(
                proposedWidth: 340,
                proposedHeight: .infinity,
                fallbackSize: CGSize(width: 340, height: 400)
            ) == nil,
            "Infinite proposal should defer to flexible SwiftUI layout"
        )

        // 2. 真实离屏 NSWindow 渲染 ChatPanelView：验证长中文 Markdown 折行消息在窄宽/宽屏/引用卡片下均不被裁切或压入底部输入区
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let now = Date()
        let longMarkdown = """
        ### (a) 团队组织与协作
        - 名册随证据演化：可创建 / 合并 / 拆分 / 再平衡团队，但变更需受影响团队的背书 (endorsement) 才生效。

        ### (b) 长周期并行实验
        每队运行"提议—执行"循环，每个 agent 跑 heartbeat 循环（读 S -> 按角色行动 -> 写回 S），并有持久身份与 memory 文件。队内两种角色：
        - **Analyst (分析者)**：审计实验日志 L，找出从未测过的方向，向队列 Q_k 投提案；提案按 L 中观测到的效应量排序（欠探索方向优先、效应持续很小的方向降权）；champion 更新后要归因改善所对应的特征并提议其变体。
        - **Experiment (实验者)**：从 Q_k 认领实验，把代码改动打到 p* 上、训练、把结果记入 L 和 F；由于指标可能随机（如随机种子），落在噪声带内的提升必须换第二个种子复现才能升为 champion。
        - 死路登记表 D_k 记录失败实验以避免重复；"最近 10 次实验无提升"之类的条件触发回到讨论、重组团队。所有结果（含失败）跨队全员可见。

        ### (c) 共享状态 S
        包含：champion p*（含完整超参与复现说明）、实验日志 L、共享论坛 F（结构化帖子：辩论、结果公告、机理分析）、以及跨队可读的团队局部状态（Q_k、D_k、假设文档）。细节见附录 A。

        ### (d) 输出
        最终 champion p* + model card（图 2 是 hERG 任务产出的模型卡）+ 研究结论报告；另外保留研究过程的可追溯产物：死路登记（含方向、性能变化、否决理由）、失败与成功的完整链条，用来回答"假设如何演化、哪些方向被放弃、最终模型如何从思想和证据中浮现"。
        """
        let messages = [
            ChatMessage(
                id: "smoke-layout-u1",
                sessionID: "layout-preview-session",
                role: .user,
                content: "请详细总结这篇论文的核心架构与输出产物",
                createdAt: now
            ),
            ChatMessage(
                id: "smoke-layout-a1",
                sessionID: "layout-preview-session",
                role: .assistant,
                content: longMarkdown,
                createdAt: now.addingTimeInterval(1)
            )
        ]
        let pendingRefs = [
            ContextReference(
                type: .pdfSelection,
                paperID: "layout-preview-paper",
                attachmentID: nil,
                pageStart: 2,
                pageEnd: 2,
                quote: "测试引用卡片出现时底部输入区高度增加，仍不能遮挡对话滚动视口。"
            )
        ]

        let themeManager = ThemeManager()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 500),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        let rootView = ChatPanelView.makeLayoutPreview(
            messages: messages,
            pendingContextRefs: pendingRefs,
            sessionTitle: "Chat about AutoScientists"
        )
        .environmentObject(themeManager)
        let host = NSHostingView(rootView: rootView)
        window.contentView = host

        func pumpLayout(_ duration: TimeInterval = 0.12) {
            let deadline = Date().addingTimeInterval(duration)
            while Date() < deadline {
                window.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            window.layoutIfNeeded()
        }

        func findMessageScrollView(in view: NSView) -> NSScrollView? {
            if let sv = view as? NSScrollView,
               sv.hasVerticalScroller,
               let doc = sv.documentView,
               doc.isFlipped {
                return sv
            }
            for subview in view.subviews {
                if let found = findMessageScrollView(in: subview) {
                    return found
                }
            }
            return nil
        }

        var previousWrappedHeight: CGFloat = 0
        for size in [NSSize(width: 620, height: 500), NSSize(width: 340, height: 500), NSSize(width: 280, height: 420)] {
            window.setContentSize(size)
            pumpLayout()

            let scrollView = try expectUnwrapped(findMessageScrollView(in: host), "Message scroll view should exist in ChatPanelView")
            let documentView = try expectUnwrapped(scrollView.documentView, "Message scroll view should have flipped documentView")
            let hostingView = try expectUnwrapped(documentView.subviews.first, "documentView should host SwiftUI content")

            let svWindowRect = scrollView.convert(scrollView.bounds, to: nil)
            try expect(
                svWindowRect.minY > 140,
                "Message scroll view bottom (\(svWindowRect.minY)) must stay strictly above footer at \(size)"
            )
            try expect(
                svWindowRect.maxY < size.height - 30,
                "Message scroll view top (\(svWindowRect.maxY)) must stay strictly below header at \(size)"
            )
            try expect(
                abs(documentView.frame.width - scrollView.contentView.bounds.width) <= 1.0,
                "documentView width (\(documentView.frame.width)) should match viewport width (\(scrollView.contentView.bounds.width))"
            )
            try expect(
                documentView.frame.height >= hostingView.frame.height - 0.5
                    && documentView.frame.height >= scrollView.contentView.bounds.height - 0.5,
                "documentView height (\(documentView.frame.height)) must cover hostingView (\(hostingView.frame.height)) and viewport (\(scrollView.contentView.bounds.height))"
            )
            try expect(
                hostingView.frame.height > 420,
                "Wrapped Chinese markdown height (\(hostingView.frame.height)) should be much taller than single-line intrinsic height at \(size)"
            )
            if previousWrappedHeight > 0 {
                try expect(
                    hostingView.frame.height > previousWrappedHeight + 40,
                    "Narrowing chat panel to \(size.width) should strictly increase wrapped content height (\(hostingView.frame.height) vs \(previousWrappedHeight))"
                )
            }
            previousWrappedHeight = hostingView.frame.height

            var minSubY = CGFloat.greatestFiniteMagnitude
            var maxSubY: CGFloat = 0
            func scan(_ v: NSView) {
                let rect = v.convert(v.bounds, to: documentView)
                if rect.height > 0.5 {
                    minSubY = min(minSubY, rect.minY)
                    maxSubY = max(maxSubY, rect.maxY)
                }
                for s in v.subviews { scan(s) }
            }
            for sub in hostingView.subviews { scan(sub) }

            try expect(
                minSubY >= -0.5,
                "Top of rendered chat content (\(minSubY)) must not be pushed above y=0 at \(size)"
            )
            try expect(
                maxSubY <= documentView.frame.height + 0.5,
                "Bottom of rendered chat content (\(maxSubY)) must not overflow documentView height (\(documentView.frame.height)) at \(size)"
            )

            let maxOriginY = max(0, documentView.frame.height - scrollView.contentView.bounds.height)
            scrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: maxOriginY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            try expect(
                maxSubY <= scrollView.contentView.bounds.maxY + 0.5,
                "Scrolling to bottom must reveal the full bottom line (\(maxSubY) <= \(scrollView.contentView.bounds.maxY)) at \(size)"
            )
        }

        print("· 对话面板分区布局与长折行消息滚动边界冒烟检查通过")
    }

    @MainActor
    private static func testChatMarkdownAndMathRendering() async throws {
        // 1. LaTeX AST: \arg\max, \mathcal, \mathbb, \limits, multi-line, align*
        let argMaxNodes = LatexParser.parse(#"p^* = \arg\max_{p \in \mathcal{P}} \ell_{\text{eval}}(p; D)"#)
        try expect(
            argMaxNodes.contains {
                if case let .largeOp(symbol, _, sub, limits) = $0 {
                    return symbol == "arg max" && limits && sub != nil
                }
                return false
            },
            "LatexParser should combine \\arg\\max_{...} into a single largeOp node"
        )

        let renderedMath = LatexInlineAttributedRenderer.render(
            #"p^* = \arg\max_{p \in \mathcal{P}} \ell_{\text{eval}}(p; D) + \mathbb{R}^{n \times d_k}"#,
            fontSize: 13
        )
        let renderedString = String(renderedMath.characters)
        try expect(renderedString.contains("arg max"), "Inline math should render upright arg max")
        try expect(renderedString.contains("𝒫"), "Inline math should render \\mathcal{P} as 𝒫")
        try expect(renderedString.contains("ℝ"), "Inline math should render \\mathbb{R} as ℝ")
        try expect(!renderedString.contains("\\arg") && !renderedString.contains("\\mathbb"), "Inline math should not leak raw LaTeX commands")
        try expect(renderedMath.runs.contains { ($0.baselineOffset ?? 0) < -1.0 }, "Inline math should apply negative baselineOffset for subscripts")
        try expect(renderedMath.runs.contains { ($0.baselineOffset ?? 0) > 1.0 }, "Inline math should apply positive baselineOffset for superscripts")

        let alignNodes = LatexParser.parse(#"\begin{align*} x &= 1 \\ y &= \left(\frac{a}{b}\right)^2 \end{align*}"#)
        if case let .matrix(style, rows)? = alignNodes.first {
            try expect(style == .aligned && rows.count == 2 && rows[0].count == 2, "align* should parse into aligned 2x2 grid")
        } else {
            throw SmokeTestFailure("Expected aligned matrix for align* environment")
        }

        let limitsNodes = LatexParser.parse(#"\sum\limits_{i=1}^{N} x_i"#)
        if case let .largeOp(sym, sup, sub, limits)? = limitsNodes.first {
            try expect(sym == "∑" && limits && sup != nil && sub != nil, "\\sum\\limits_{i=1}^{N} should attach limits cleanly")
        } else {
            throw SmokeTestFailure("Expected largeOp for \\sum\\limits")
        }

        // 2. Backtick-wrapped math recovery (exact user screenshot regression) + CJK bold
        let screenshotText = #"每个候选程序 `p` 在 `D_train` 上训练、用 `ℓ_eval` 评估，目标是 `p* = argmax_p ℓ_eval(p; D)`，`P` 为搜索过程中实际探索到的程序空间（可由 `p₀` 初始化）；指标统一取**"越大越好"**(loss 类取负)。"#
        let inlineNodes = ChatInlineMarkdownParser.parse(screenshotText)
        let mathCount = inlineNodes.filter { if case .math = $0 { return true }; return false }.count
        try expect(mathCount >= 6, "Backtick-wrapped math tokens in screenshot regression should recover as .math (got \(mathCount))")
        let renderedLine = ChatInlineMarkdownRenderer.attributedString(
            from: inlineNodes,
            baseFontSize: 13,
            textColor: .primary,
            codeBackgroundColor: .gray.opacity(0.2),
            linkColor: .blue
        )
        let plainLine = String(renderedLine.characters)
        try expect(!plainLine.contains("D_train") && !plainLine.contains("ℓ_eval") && !plainLine.contains("argmax_p"), "Recovered math should not leak raw underscore shorthand: \(plainLine)")
        try expect(!plainLine.contains("**"), "CJK-adjacent bold markers must parse cleanly: \(plainLine)")

        // 3. Real code identifiers, snake_case, and currency must stay intact
        let codeNodes = ChatInlineMarkdownParser.parse("调用 `read_paper_pages` 与 `max_tokens`，价格 $100 省 $50，变量 foo_bar_baz 不斜体。")
        let codeTexts: [String] = codeNodes.compactMap { if case .code(let c) = $0 { return c }; return nil }
        try expect(codeTexts == ["read_paper_pages", "max_tokens"], "Real code identifiers must stay .code, got \(codeTexts)")
        let codePlain = ChatInlineMarkdownRenderer.plainText(from: codeNodes)
        try expect(codePlain.contains("$100") && codePlain.contains("$50") && codePlain.contains("foo_bar_baz"), "Currency and snake_case must remain untouched")

        // 4. Embedded display math splitting
        let embeddedBlocks = MarkdownMessageParser.parse(#"目标为：$$p^* = \arg\max_p \ell(p)$$ 以及行内 $x_i$。"#)
        try expect(embeddedBlocks.count == 3, "Embedded $$...$$ should split into paragraph + mathBlock + paragraph (got \(embeddedBlocks.count))")
        if case .mathBlock(let latex) = embeddedBlocks[1].kind {
            try expect(latex == #"p^* = \arg\max_p \ell(p)"#, "Extracted display math should match inner LaTeX")
        } else {
            throw SmokeTestFailure("Second block should be .mathBlock")
        }

        // 5. Real offscreen SwiftUI/AppKit layout verification for block & inline math views
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let now = Date()
        let richMathMarkdown = #"""
        - 每个候选程序 `p` 在 `D_train` 上训练、用 `ℓ_eval` 评估，目标是 `p* = argmax_p ℓ_eval(p; D)`，`P` 为搜索过程中实际探索到的程序空间（可由 `p₀` 初始化）；指标统一取**"越大越好"**(loss 类取负)。
        - 行内标准公式：$\text{Attention}(Q, K, V) = \text{softmax}\left(\frac{QK^\top}{\sqrt{d_k}}\right)V$，其中 $Q, K, V \in \mathbb{R}^{n \times d_k}$ 且 $h_t^{(l)}$ 为隐藏状态。

        $$
        \begin{align*}
        p^* &= \arg\max_{p \in \mathcal{P}} \ell_{\text{eval}}(p; D) \\
        \mathcal{L}(\theta) &= -\frac{1}{N} \sum\limits_{i=1}^{N} \log p_\theta(y_i \mid x_i) + \lambda \sqrt{\frac{\|W\|_2^2}{d_k}}
        \end{align*}
        $$

        $$
        f(x) = \begin{cases} \underbrace{x^2 + 1}_{\text{positive}} & x \ge 0 \\ 0 & x < 0 \end{cases}
        $$
        """#
        let themeManager = ThemeManager()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 520),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        let preview = ChatPanelView.makeLayoutPreview(
            messages: [
                ChatMessage(id: "math-u1", sessionID: "math-s1", role: .user, content: "解释公式", createdAt: now),
                ChatMessage(id: "math-a1", sessionID: "math-s1", role: .assistant, content: richMathMarkdown, createdAt: now.addingTimeInterval(1))
            ],
            pendingContextRefs: [],
            sessionTitle: "Math Rendering Preview"
        )
        .environmentObject(themeManager)
        let host = NSHostingView(rootView: preview)
        window.contentView = host
        window.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 80_000_000)
        window.layoutIfNeeded()
        try expect(host.frame.width > 300 && host.frame.height > 300, "Offscreen math ChatPanelView should lay out cleanly")

        print("· 对话 Markdown 与 LaTeX 数学公式渲染冒烟检查通过")
    }

    @MainActor
    private static func testHorizontalResizeHandleStateAndAppKitCursorContract() async throws {
        // 1) 状态机纯逻辑校验：悬停、拖拽移出手柄保活拉伸指针、松手恢复与重置
        var state = PaneResizeHandleState()
        try expect(!state.showsResizeCursor, "Idle resize handle should not show resize cursor")
        try expect(state.setHovering(true), "Hover enter should report state change")
        try expect(state.showsResizeCursor && state.isHighlighted, "Hovered handle should show resize cursor and highlight")
        state.beginDrag(atScreenX: 500)
        try expect(state.dragDelta(atScreenX: 430) == -70, "Dragging left should report negative screen delta")
        state.setHovering(false)
        try expect(state.showsResizeCursor && state.isHighlighted, "Dragging outside handle bounds must keep resize cursor active")
        try expect(state.endDrag(pointerStillInside: false), "endDrag should report previous dragging state")
        try expect(!state.showsResizeCursor && !state.isHighlighted, "Ending drag outside handle should clear resize cursor")
        state.beginDrag(atScreenX: 500)
        try expect(state.endDrag(pointerStillInside: true), "Ending drag inside handle should end drag")
        try expect(state.showsResizeCursor && !state.isDragging, "Ending drag inside handle should keep hover cursor active")
        try expect(!state.reset(), "Resetting hovered-only state should report not dragging")
        try expect(!state.showsResizeCursor && !state.isHighlighted, "Reset should clear hover and highlight state")

        // 2) 真实 NSWindow + NSHostingView 挂载校验：1pt 布局 + 10pt 命中区、追踪区选项与命中测试
        let tokens = ThemeTokens.forColorScheme(.dark)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 320),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )

        func pump(_ duration: TimeInterval = 0.08) {
            let deadline = Date().addingTimeInterval(duration)
            while Date() < deadline {
                window.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            window.layoutIfNeeded()
        }

        func findSplitterView(in root: NSView) -> NSView? {
            if root.accessibilityRole() == .splitter {
                return root
            }
            for sub in root.subviews {
                if let found = findSplitterView(in: sub) {
                    return found
                }
            }
            return nil
        }

        let enabledRoot = HStack(spacing: 0) {
            Color.black.frame(maxWidth: .infinity, maxHeight: .infinity)
            PaperHorizontalResizeHandle(
                tokens: tokens,
                layoutWidth: 1,
                hitWidth: 10,
                isEnabled: true,
                helpText: "拖动调整对话面板宽度",
                accessibilityLabel: "调整对话面板宽度",
                onDragChanged: { _ in }
            )
            Color.gray.frame(width: 240).frame(maxHeight: .infinity)
        }
        .frame(width: 600, height: 320)

        let enabledHost = NSHostingView(rootView: enabledRoot)
        window.contentView = enabledHost
        pump()

        let splitter = try expectUnwrapped(findSplitterView(in: enabledHost), "Enabled PaperHorizontalResizeHandle must mount an AppKit splitter view")
        try expect(abs(splitter.bounds.width - 10) <= 0.5, "Overlay hit area should be 10pt wide even when layoutWidth is 1pt (got \(splitter.bounds.width))")
        try expect(!splitter.isHidden, "Enabled splitter should not be hidden")
        try expect(splitter.acceptsFirstMouse(for: nil), "Enabled splitter should accept first mouse click")
        let hasCursorTracking = splitter.trackingAreas.contains { area in
            area.options.contains(.cursorUpdate)
                && area.options.contains(.mouseMoved)
                && area.options.contains(.mouseEnteredAndExited)
        }
        try expect(hasCursorTracking, "Splitter must install NSTrackingArea with cursorUpdate, mouseMoved, and mouseEnteredAndExited")

        let splitterCenterInHost = splitter.convert(NSPoint(x: splitter.bounds.midX, y: splitter.bounds.midY), to: enabledHost)
        let hitView = enabledHost.hitTest(splitterCenterInHost)
        try expect(
            hitView === splitter || (hitView?.isDescendant(of: splitter) ?? false),
            "NSHostingView hitTest at handle center must resolve to the AppKit splitter view (got \(String(describing: hitView)))"
        )

        // 3) 停用态校验（模拟后台保活阅读标签页）：不参与命中、无追踪区、已隐藏
        let disabledRoot = HStack(spacing: 0) {
            Color.black.frame(maxWidth: .infinity, maxHeight: .infinity)
            PaperHorizontalResizeHandle(
                tokens: tokens,
                layoutWidth: 12,
                hitWidth: 12,
                isEnabled: false,
                helpText: "拖动调整对话面板宽度",
                accessibilityLabel: "调整对话面板宽度",
                onDragChanged: { _ in }
            )
            Color.gray.frame(width: 240).frame(maxHeight: .infinity)
        }
        .frame(width: 600, height: 320)

        let disabledHost = NSHostingView(rootView: disabledRoot)
        window.contentView = disabledHost
        pump()

        let disabledSplitter = try expectUnwrapped(findSplitterView(in: disabledHost), "Disabled handle should still exist in hierarchy")
        try expect(disabledSplitter.isHidden, "Disabled splitter must be hidden so background tabs cannot hijack cursor")
        try expect(disabledSplitter.toolTip == nil, "Disabled splitter must clear tooltip")
        let disabledHasCursorTracking = disabledSplitter.trackingAreas.contains { area in
            area.owner === disabledSplitter
        }
        try expect(!disabledHasCursorTracking, "Disabled splitter must not keep active cursor tracking areas")
        let disabledCenter = disabledSplitter.convert(NSPoint(x: disabledSplitter.bounds.midX, y: disabledSplitter.bounds.midY), to: disabledHost)
        let disabledHit = disabledHost.hitTest(disabledCenter)
        try expect(
            disabledHit !== disabledSplitter && !(disabledHit?.isDescendant(of: disabledSplitter) ?? false),
            "Disabled splitter must not intercept hitTest"
        )

        print("· 水平分栏拉伸手柄状态机与 AppKit 指针合约冒烟检查通过")
    }
}

private actor SmokeAutoTitleLLMGateway: LLMGateway {
    enum Mode {
        case success(String)
        case missingConfig
        case hookedSuccess(String, @Sendable () async -> Void)
    }

    private let mode: Mode
    private var capturedRequests: [LLMGatewayRequest] = []

    init(mode: Mode) {
        self.mode = mode
    }

    func lastRequest() -> LLMGatewayRequest? {
        capturedRequests.last
    }

    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        capturedRequests.append(request)
        switch mode {
        case .success(let content):
            return LLMResponse(content: content, finishReason: "stop")
        case .missingConfig:
            return LLMResponse(
                content: DefaultLLMGateway.missingAPIConfigurationMessage,
                finishReason: "missing_api_configuration"
            )
        case .hookedSuccess(let content, let hook):
            await hook()
            return LLMResponse(content: content, finishReason: "stop")
        }
    }

    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        let response = try await complete(request: request)
        return LLMStream { continuation in
            continuation.yield(.completed(response))
            continuation.finish()
        }
    }
}

private struct SmokeMappedPaperAssetDownloadService: PaperAssetDownloadService {
    let mapping: [String: URL]

    func downloadPDF(from url: URL, suggestedFileName: String?) async throws -> DownloadedPaperAsset {
        guard let localURL = mapping[url.absoluteString] else {
            throw AppError.notFound("Missing smoke download mapping for \(url.absoluteString)")
        }
        return DownloadedPaperAsset(localURL: localURL, originalFileName: localURL.lastPathComponent)
    }

    func removeTemporaryAsset(_ asset: DownloadedPaperAsset) {}
}

private final class SmokeAgentLegacySSEURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var activeSSEProtocol: SmokeAgentLegacySSEURLProtocol?

    static func reset() {
        lock.withLock {
            if let active = activeSSEProtocol {
                active.client?.urlProtocolDidFinishLoading(active)
                activeSSEProtocol = nil
            }
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: AppError.database("Missing URL"))
            return
        }
        if request.httpMethod?.uppercased() == "GET" {
            let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            Self.lock.withLock { Self.activeSSEProtocol = self }
            let endpointEvent = "event: endpoint\ndata: /messages?session=1\n\n"
            client?.urlProtocol(self, didLoad: Data(endpointEvent.utf8))
            return
        }

        do {
            let body = try smokeRequestBodyData(from: request)
            let obj = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let method = obj?["method"] as? String ?? ""
            let reqID = obj?["id"]

            let postResp = HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: postResp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data())
            client?.urlProtocolDidFinishLoading(self)

            guard let reqID else { return }
            let resultPayload: [String: Any]
            switch method {
            case "initialize":
                resultPayload = ["protocolVersion": "2024-11-05"]
            case "tools/list":
                resultPayload = ["tools": [["name": "sse_echo", "description": "Echo SSE", "inputSchema": ["type": "object"]]]]
            case "tools/call":
                let msg = ((obj?["params"] as? [String: Any])?["arguments"] as? [String: Any])?["msg"] as? String ?? ""
                resultPayload = ["content": [["type": "text", "text": "sse-pong:\(msg)"]], "isError": false]
            default:
                resultPayload = [:]
            }
            let jsonData = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": reqID, "result": resultPayload])
            let msgText = "event: message\ndata: \(String(data: jsonData, encoding: .utf8) ?? "{}")\n\n"
            if let active = Self.lock.withLock({ Self.activeSSEProtocol }) {
                active.client?.urlProtocol(active, didLoad: Data(msgText.utf8))
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {
        Self.lock.withLock {
            if Self.activeSSEProtocol === self {
                Self.activeSSEProtocol = nil
            }
        }
    }
}

private final class SmokeAgentVisionMockMCPService: MCPService, @unchecked Sendable {
    var lastArgs: [String: LLMJSONValue] = [:]

    func activeTools(capability: MCPServerCapability?) async -> [LLMTool] {
        guard capability == .vision else { return [] }
        return [
            LLMTool(
                name: "vision_probe",
                description: "Vision probe",
                parameters: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "imagePath": .object(["type": .string("string")]),
                        "question": .object(["type": .string("string")])
                    ])
                ])
            )
        ]
    }

    func executeTool(name: String, arguments: [String: LLMJSONValue], capability: MCPServerCapability?) async throws -> LLMToolResult {
        lastArgs = arguments
        return LLMToolResult(toolCallID: "", toolName: name, content: "detected-value-42")
    }

    func hasActiveServer(capability: MCPServerCapability) async -> Bool { capability == .vision }
    func preferredToolName(capability: MCPServerCapability) async -> String? { capability == .vision ? "vision_probe" : nil }
    func serverStatuses() async -> [MCPServerRuntimeStatus] {
        [MCPServerRuntimeStatus(serverID: "v1", serverName: "VisionProbe", state: .connected, discoveredTools: [MCPDiscoveredToolSummary(name: "vision_probe", description: "")])]
    }
    func reloadServers() async throws {}
    func shutdown() async {}
}

private struct SmokeAgentVisualProvider: VisualContextProvider {
    let tempDir: URL
    func prepareCurrentVisual(paperID: String, attachmentID: String?, currentPage: Int) async throws -> PreparedVisualContextAsset {
        let imgURL = tempDir.appendingPathComponent("smoke-visual.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imgURL)
        return PreparedVisualContextAsset(id: "vis-1", filePath: imgURL.path, mimeType: "image/png", source: "page_\(currentPage + 1)")
    }
    func release(asset: PreparedVisualContextAsset) async {}
}

private actor SmokeChatInteractionGateway: LLMGateway {
    private var firstQuestion = true

    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        throw SmokeTestFailure("Expected a streaming request")
    }

    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        let prompt = request.context.messages.last?.content
        let reasoningOnly = prompt == "Question" && firstQuestion
        if reasoningOnly { firstQuestion = false }
        return LLMStream { continuation in
            if reasoningOnly {
                continuation.yield(.reasoningDelta("Thinking"))
            } else if prompt == "Partial" {
                continuation.yield(.textDelta("Partial answer"))
            } else if prompt == "Fail" {
                continuation.yield(.textDelta("Interrupted edit"))
                continuation.finish(throwing: URLError(.networkConnectionLost))
            } else {
                continuation.yield(.completed(LLMResponse(content: "Answer", finishReason: "stop")))
                continuation.finish()
            }
        }
    }
}

private struct SmokeAgentMissingConfigGateway: LLMGateway {
    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        LLMResponse(content: "尚未配置可用模型，请前往设置", finishReason: "missing_api_configuration")
    }
    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        AsyncThrowingStream { continuation in
            continuation.yield(.completed(LLMResponse(content: "尚未配置可用模型，请前往设置", finishReason: "missing_api_configuration")))
            continuation.finish()
        }
    }
}

private final class SmokeAgentStreamLoopGateway: LLMGateway, @unchecked Sendable {
    private var round = 0
    private(set) var requests: [LLMGatewayRequest] = []
    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        LLMResponse(content: "done")
    }
    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        round += 1
        requests.append(request)
        let currentRound = round
        let toolName = request.tools.first?.name ?? "get_paper_outline"
        return AsyncThrowingStream { continuation in
            if currentRound == 1 {
                continuation.yield(.completed(LLMResponse(content: "", finishReason: "tool_calls", toolCalls: [LLMToolCall(id: "c1", name: toolName, arguments: [:])])))
            } else {
                continuation.yield(.textDelta("Outline summarized."))
                continuation.yield(.completed(LLMResponse(content: "Outline summarized.", finishReason: "stop")))
            }
            continuation.finish()
        }
    }
}

private final class SmokeAgentStepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [AgentToolStep] = []
    var steps: [AgentToolStep] { lock.withLock { recorded } }
    func append(_ event: SendChatMessageStreamEvent) {
        if case .toolStepUpdated(let step) = event {
            lock.withLock { recorded.append(step) }
        }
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

private final class SmokeSpyPaperRepository: PaperRepository, @unchecked Sendable {
    private let base: PaperRepository
    private let lock = NSLock()
    private var _updateCallCount = 0
    var updateError: Error?

    init(base: PaperRepository) {
        self.base = base
    }

    var updateCallCount: Int {
        lock.withLock { _updateCallCount }
    }

    func insert(_ paper: Paper) async throws {
        try await base.insert(paper)
    }

    func update(_ paper: Paper) async throws {
        let errorToThrow = lock.withLock { () -> Error? in
            _updateCallCount += 1
            return updateError
        }
        if let errorToThrow {
            throw errorToThrow
        }
        try await base.update(paper)
    }

    func list() async throws -> [Paper] {
        try await base.list()
    }

    func find(id: String) async throws -> Paper? {
        try await base.find(id: id)
    }

    func delete(id: String) async throws {
        try await base.delete(id: id)
    }

    func deleteIfUnreferenced(id: String) async throws -> Bool {
        try await base.deleteIfUnreferenced(id: id)
    }
}

// MARK: - 系统缺陷与逻辑修复专项回归冒烟验证

extension PaperReaderSmokeTests {
    private static func findFreeSmokePort(startingAt startPort: UInt16) -> UInt16 {
        var candidate = startPort
        for _ in 0..<80 {
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            if fd >= 0 {
                defer { Darwin.close(fd) }
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = candidate.bigEndian
                addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
                let bindResult = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                        Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                if bindResult == 0 {
                    return candidate
                }
            }
            candidate &+= 1
        }
        return startPort
    }

    @MainActor
    private static func testSystemBugfixRegressions() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PaperReader-BugfixSmoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let database = try SQLiteDatabase(url: root.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let attRepo = SQLiteAttachmentRepository(database: database)
        let folderRepo = SQLiteFolderRepository(database: database)
        let projectRepo = SQLiteProjectRepository(database: database)
        let projectNoteRepo = SQLiteProjectNoteRepository(database: database)
        let prefRepo = SQLiteProjectSourcePreferenceRepository(database: database)
        let indexRepo = SQLitePaperTextIndexRepository(database: database)
        let noteRepo = SQLitePaperNoteRepository(database: database)
        let annotationRepo = SQLitePaperAnnotationRepository(database: database)
        let stateRepo = SQLiteReaderStateRepository(database: database)
        let chatRepo = SQLiteChatRepository(database: database)
        let skillRepo = SQLiteSkillRepository(database: database)
        let embeddingSettingsRepo = SQLiteEmbeddingSettingsRepository(database: database)
        let profileRepo = SQLiteModelProfileRepository(database: database)
        let translationRepo = SQLiteTranslationSettingsRepository(database: database)
        let storage = LocalFileStorageService(baseURL: root)
        let noteStorage = LocalPaperNoteStorage(fileStorageService: storage)
        let projectNoteStorage = LocalProjectNoteStorage(fileStorageService: storage)
        let keychain = SmokeKeychainService()
        let now = Date()

        // Stage 1: MCP client cancellation & DefaultMCPService serialization
        do {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.protocolClasses = [SmokeBugfixURLProtocol.self]
            SmokeBugfixURLProtocol.handler = { req in
                Thread.sleep(forTimeInterval: 3.0)
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            }
            let server = MCPServer(
                id: "smoke-mcp-cancel",
                name: "Cancel",
                transportType: .streamableHTTP,
                url: "https://mcp.smoke.test/mcp",
                createdAt: now,
                updatedAt: now
            )
            let client = MCPClient(server: server, urlSession: URLSession(configuration: cfg))
            let mcpTask = Task {
                try await client.connect()
            }
            try await Task.sleep(nanoseconds: 60_000_000)
            mcpTask.cancel()
            var didCancel = false
            do {
                try await mcpTask.value
            } catch is CancellationError {
                didCancel = true
            } catch let err as URLError where err.code == .cancelled {
                didCancel = true
            } catch {
                didCancel = true
            }
            try expect(didCancel, "Cancelled MCPClient connect should terminate cleanly")

            let mcpService = DefaultMCPService(serverRepository: SQLiteMCPServerRepository(database: database), keychainService: keychain)
            await withTaskGroup(of: Void.self) { group in
                group.addTask { try? await mcpService.reloadServers() }
                group.addTask { try? await mcpService.reloadServers() }
                group.addTask { await mcpService.shutdown() }
            }
            SmokeBugfixURLProtocol.handler = nil
        }

        // Stage 2: RAG exclusion, RRF scoring, Embedding cancellation, Keychain isolation
        do {
            let pInc = Paper(
                id: "smoke-p-inc",
                title: "Quantum Retrieval Baseline",
                authors: [],
                year: 2026,
                venue: nil,
                doi: nil,
                abstract: "Quantum baseline.",
                tags: [],
                mainAttachmentID: "smoke-att-inc",
                lastOpenedAt: now.addingTimeInterval(-10),
                createdAt: now,
                updatedAt: now.addingTimeInterval(-100)
            )
            let pExc = Paper(
                id: "smoke-p-exc",
                title: "Excluded Banana Study",
                authors: [],
                year: 2026,
                venue: nil,
                doi: nil,
                abstract: "Confidential banana protocol.",
                tags: [],
                mainAttachmentID: "smoke-att-exc",
                lastOpenedAt: nil,
                createdAt: now.addingTimeInterval(100),
                updatedAt: now.addingTimeInterval(100)
            )
            try await paperRepo.insert(pInc)
            try await paperRepo.insert(pExc)

            let attInc = Attachment(
                id: "smoke-att-inc",
                paperID: pInc.id,
                fileName: "inc.pdf",
                fileType: .pdf,
                role: .paper,
                relativePath: "Library/papers/smoke-p-inc/paper/inc.pdf",
                fileSize: 12,
                checksum: nil,
                createdAt: now
            )
            let attExc = Attachment(
                id: "smoke-att-exc",
                paperID: pExc.id,
                fileName: "exc.pdf",
                fileType: .pdf,
                role: .paper,
                relativePath: "Library/papers/smoke-p-exc/paper/exc.pdf",
                fileSize: 12,
                checksum: nil,
                createdAt: now
            )
            try await attRepo.insert(attInc)
            try await attRepo.insert(attExc)
            for rel in [attInc.relativePath, attExc.relativePath] {
                let u = try storage.resolve(relativePath: rel)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("%PDF-1.7".utf8).write(to: u)
            }

            let project = ResearchProject(id: "smoke-proj-exc", name: "Proj", description: nil, mainPaperID: pInc.id, createdAt: now, updatedAt: now)
            try await projectRepo.insert(project)
            try await projectRepo.addPaper(projectID: project.id, paperID: pInc.id, role: .main, orderIndex: 0)
            try await projectRepo.addPaper(projectID: project.id, paperID: pExc.id, role: .related, orderIndex: 1)
            try projectNoteStorage.save(content: "Secret Banana Project Note", relativePath: "Projects/\(project.id)/note.md")
            try await projectNoteRepo.upsert(ProjectNote(id: "spn-1", projectID: project.id, relativePath: "Projects/\(project.id)/note.md", createdAt: now, updatedAt: now))
            try await prefRepo.setSourceExcluded(projectID: project.id, paperID: pExc.id, attachmentID: attExc.id, sourceKind: .paperPDF, isExcluded: true)

            let textSrc = SmokeTextExtractionService(pagesByAttachmentID: [
                attInc.id: [
                    PaperTextPage(pageIndex: 0, text: Array(repeating: "Pure semantic latent manifold discussion.", count: 4).joined(separator: " ")),
                    PaperTextPage(pageIndex: 1, text: Array(repeating: "Exact keyword uniqueness evidence.", count: 4).joined(separator: " "))
                ],
                attExc.id: [
                    PaperTextPage(pageIndex: 0, text: "Excluded banana secrets.")
                ]
            ])
            let ensure = EnsurePaperTextIndexUseCase(
                attachmentRepository: attRepo,
                fileStorageService: storage,
                textExtractionService: SmokePDFTextExtractionService(text: "Quantum baseline"),
                sourceTextExtractionService: textSrc,
                indexRepository: indexRepo,
                chunker: PaperTextChunker(maxCharacters: 200, overlapCharacters: 0)
            )
            let rag = EnsurePaperRAGIndexUseCase(
                ensureTextIndexUseCase: ensure,
                indexRepository: indexRepo,
                embeddingProvider: SmokeBugfixRRFDualEmbedder()
            )
            let hidden = Attachment(
                id: UUID().uuidString, paperID: pInc.id, fileName: "omitted.md", fileType: .other,
                role: .supplementary, relativePath: "Library/papers/\(pInc.id)/attachments/omitted.md",
                fileSize: 3, checksum: nil, createdAt: now
            )
            try await attRepo.insert(hidden)
            _ = try storage.saveData(Data("abc".utf8), relativePath: hidden.relativePath)
            try await prefRepo.setSourceExcluded(projectID: project.id, paperID: pInc.id, attachmentID: hidden.id,
                                                 sourceKind: .markdown, isExcluded: true)
            let warm = WarmProjectTextIndexesUseCase(
                projectRepository: projectRepo, listStatusUseCase: ListProjectSourceIndexStatusUseCase(
                    projectRepository: projectRepo, attachmentRepository: attRepo, fileStorageService: storage,
                    indexRepository: indexRepo, sourcePreferenceRepository: prefRepo, sourceTextExtractionService: textSrc,
                    chunker: PaperTextChunker(maxCharacters: 200, overlapCharacters: 0)
                ),
                warmIndexUseCase: WarmPaperTextIndexUseCase(
                    paperRepository: paperRepo, ensureIndexUseCase: ensure, ragIndexUseCase: rag
                )
            )
            let statuses = try await warm.execute(projectID: project.id)
            try expect(statuses.first { $0.attachmentID == attInc.id }?.state == .ready, "Included project source should warm")
            let scopedSearch = RetrievePaperTextChunksUseCase(
                paperRepository: paperRepo, attachmentRepository: attRepo, indexRepository: indexRepo,
                ensureIndexUseCase: ensure, ragIndexUseCase: rag, sourcePreferenceRepository: prefRepo
            )
            _ = try await scopedSearch.execute(paperIDs: [pInc.id, pExc.id], query: "uniqueness", projectID: project.id)
            let hiddenIndex = try await indexRepo.index(paperID: pInc.id, attachmentID: hidden.id)
            let excludedIndex = try await indexRepo.index(paperID: pExc.id, attachmentID: attExc.id)
            try expect(hiddenIndex == nil && excludedIndex == nil, "Project warm-up and retrieval must skip excluded sources before indexing")
            try await attRepo.delete(id: hidden.id, paperID: pInc.id)
            _ = try await rag.execute(paper: pInc)
            _ = try await ensure.execute(paper: pExc)

            let retrieve = RetrievePaperTextChunksUseCase(
                paperRepository: paperRepo,
                attachmentRepository: attRepo,
                indexRepository: indexRepo,
                ensureIndexUseCase: ensure,
                ragIndexUseCase: rag,
                embeddingProvider: SmokeBugfixRRFDualEmbedder(),
                embeddingCache: InMemoryTextEmbeddingCache()
            )
            let rrfHits = try await retrieve.execute(paperIDs: [pInc.id], query: "uniqueness", limit: 2)
            try expect(rrfHits.first?.chunk.pageStart == 1, "RRF dual FTS+vector hit must outrank pure vector hit")

            let buildProj = BuildProjectContextUseCase(
                projectRepository: projectRepo,
                attachmentRepository: attRepo,
                fileStorageService: storage,
                textExtractionService: SmokePDFTextExtractionService(text: "Quantum baseline"),
                projectNoteRepository: projectNoteRepo,
                projectNoteStorage: projectNoteStorage,
                sourcePreferenceRepository: prefRepo
            )
            let executor = DefaultLLMToolExecutor(
                retrievePaperTextChunksUseCase: retrieve,
                buildProjectContextUseCase: buildProj,
                fileStorageService: storage,
                paperRepository: paperRepo,
                attachmentRepository: attRepo,
                paperTextIndexRepository: indexRepo,
                pdfTextExtractionService: SmokePDFTextExtractionService(text: "Quantum baseline"),
                paperAnnotationRepository: annotationRepo,
                paperNoteRepository: noteRepo,
                paperNoteStorage: noteStorage,
                projectNoteRepository: projectNoteRepo,
                projectNoteStorage: projectNoteStorage,
                sourcePreferenceRepository: prefRepo
            )
            let projCtx = LLMToolExecutionContext(
                session: ChatSession(id: "sp-chat", paperID: pInc.id, projectID: project.id, sessionScope: .project, title: "新对话", createdAt: now, updatedAt: now),
                currentPage: 0,
                currentAttachmentID: attInc.id,
                projectID: project.id,
                contextRefs: []
            )
            let libSearch = try await executor.execute(call: LLMToolCall(id: "t1", name: "search_library_papers", arguments: ["query": .string("banana")]), context: projCtx)
            try expect(!libSearch.content.contains(pExc.id) && !libSearch.content.contains(pInc.id), "Project search must exclude excluded paper and reject noise")

            let projNotes = try await executor.execute(call: LLMToolCall(id: "t2", name: "get_paper_notes_and_annotations", arguments: ["paper_id": .string(pInc.id)]), context: projCtx)
            try expect(!projNotes.content.contains("Secret Banana Project Note"), "Project note must be withheld when exclusions exist")

            // Embedding provider isolation & clear & cancellation
            let saveEmb = SaveEmbeddingSettingsUseCase(repository: embeddingSettingsRepo, keychainService: keychain)
            let loadEmb = LoadEmbeddingSettingsUseCase(repository: embeddingSettingsRepo, keychainService: keychain)
            _ = try await saveEmb.execute(
                settings: EmbeddingSettings(providerKind: .openAICompatible, baseURL: "https://api.openai.com/v1", modelName: "text-embedding-3-small"),
                apiKey: "oa-key"
            )
            _ = try await saveEmb.execute(
                settings: EmbeddingSettings(providerKind: .gemini, baseURL: EmbeddingProviderKind.gemini.defaultBaseURL, modelName: "gemini-embedding-001"),
                apiKey: nil
            )
            let gemLoaded = try await loadEmb.execute()
            try expect(!gemLoaded.hasSavedAPIKey, "Gemini embedding slot must not inherit OpenAI key")
            _ = try await saveEmb.execute(
                settings: EmbeddingSettings(providerKind: .openAICompatible, baseURL: "https://api.openai.com/v1", modelName: "text-embedding-3-small"),
                apiKey: nil
            )
            let oaBack = try await loadEmb.execute()
            try expect(oaBack.hasSavedAPIKey, "OpenAI embedding slot must remain intact")
            _ = try await saveEmb.execute(
                settings: EmbeddingSettings(providerKind: .openAICompatible, baseURL: "https://api.openai.com/v1", modelName: "text-embedding-3-small"),
                apiKey: nil,
                clearAPIKey: true
            )
            let oaCleared = try await loadEmb.execute()
            try expect(!oaCleared.hasSavedAPIKey, "Clearing embedding key should delete slot")

            let cancelCfg = URLSessionConfiguration.ephemeral
            cancelCfg.protocolClasses = [SmokeBugfixURLProtocol.self]
            SmokeBugfixURLProtocol.handler = { _ in throw URLError(.cancelled) }
            try keychain.saveSecret("k", service: KeychainConstants.embeddingService, account: LoadEmbeddingSettingsUseCase.accountSlot(for: .openAICompatible))
            _ = try await saveEmb.execute(
                settings: EmbeddingSettings(providerKind: .openAICompatible, baseURL: "https://embed.smoke.test/v1", modelName: "text-embedding-3-small"),
                apiKey: "k"
            )
            let cancelEmbed = ConfigurableTextEmbeddingProvider(
                settingsRepository: embeddingSettingsRepo,
                keychainService: keychain,
                urlSession: URLSession(configuration: cancelCfg)
            )
            var embedThrewCancel = false
            do {
                _ = try await cancelEmbed.embeddings(for: ["hello"])
            } catch is CancellationError {
                embedThrewCancel = true
            } catch let err as URLError where err.code == .cancelled {
                embedThrewCancel = true
            }
            SmokeBugfixURLProtocol.handler = nil
            try expect(embedThrewCancel, "Embedding cancellation must rethrow rather than falling back to local hash")

            // Stage 3: Built-in Skill template note generation & ReaderViewModel navigation/context/save
            let noteWithBuiltin = GeneratePaperNoteWithSkillUseCase(
                paperRepository: paperRepo,
                paperNoteRepository: noteRepo,
                paperNoteStorage: noteStorage,
                skillRepository: skillRepo,
                contextBuilder: SmokeBugfixContextBuilder(),
                llmGateway: SmokeStreamingNoteGateway()
            )
            let builtInGenerated = try await noteWithBuiltin.execute(
                paperID: pInc.id,
                skillID: "builtin-deep-reading-note",
                currentPage: 0,
                projectID: nil,
                modelProfileID: nil,
                thinkingEnabled: false
            )
            try expect(builtInGenerated.note.paperID == pInc.id, "GeneratePaperNoteWithSkillUseCase must resolve built-in templates directly")

            let warmPaper = WarmPaperTextIndexUseCase(paperRepository: paperRepo, ensureIndexUseCase: ensure)
            let warmProject = WarmProjectTextIndexesUseCase(
                projectRepository: projectRepo,
                listStatusUseCase: ListProjectSourceIndexStatusUseCase(
                    projectRepository: projectRepo,
                    attachmentRepository: attRepo,
                    fileStorageService: storage,
                    indexRepository: indexRepo,
                    sourcePreferenceRepository: prefRepo
                ),
                warmIndexUseCase: warmPaper
            )
            let fullTextUC = TranslatePaperFullTextUseCase(
                paperRepository: paperRepo,
                attachmentRepository: attRepo,
                fileStorageService: storage,
                layoutExtractionService: PDFKitLayoutExtractionService(),
                translationEngine: SmokeCapturingDocumentTranslationEngine(),
                composer: DefaultTranslatedPDFComposer(),
                importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase(
                    paperRepository: paperRepo,
                    attachmentRepository: attRepo,
                    fileStorageService: storage
                ),
                workspace: SystemTranslationWorkspace(),
                translationSettingsRepository: translationRepo
            )
            let readerVM = ReaderViewModel(
                paperID: pInc.id,
                attachmentID: attInc.id,
                projectID: project.id,
                loadPaperForReadingUseCase: LoadPaperForReadingUseCase(
                    paperRepository: paperRepo,
                    attachmentRepository: attRepo,
                    readerStateRepository: stateRepo,
                    fileStorageService: storage
                ),
                saveReaderStateUseCase: SaveReaderStateUseCase(readerStateRepository: stateRepo),
                loadChatUseCase: LoadChatUseCase(chatRepository: chatRepo),
                createChatSessionUseCase: CreateChatSessionUseCase(chatRepository: chatRepo),
                saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase(chatRepository: chatRepo),
                sendChatMessageUseCase: SendChatMessageUseCase(
                    chatRepository: chatRepo,
                    contextBuilder: SmokeBugfixContextBuilder(),
                    llmGateway: SmokeStreamingNoteGateway()
                ),
                listChatSessionsUseCase: ListChatSessionsUseCase(chatRepository: chatRepo),
                switchChatSessionUseCase: SwitchChatSessionUseCase(chatRepository: chatRepo),
                loadModelProfilesUseCase: LoadModelProfilesUseCase(repository: profileRepo, keychainService: keychain),
                resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase(projectRepository: projectRepo),
                translateSelectionUseCase: TranslateSelectionUseCase(translationProvider: SmokeStaticTranslationProvider(label: "译文")),
                translatePaperFullTextUseCase: fullTextUC,
                loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase(repository: translationRepo, keychainService: keychain),
                warmPaperTextIndexUseCase: warmPaper,
                warmProjectTextIndexesUseCase: warmProject,
                listPaperNotesUseCase: ListPaperNotesUseCase(paperNoteRepository: noteRepo),
                createPaperNoteUseCase: CreatePaperNoteUseCase(paperNoteRepository: noteRepo, paperNoteStorage: noteStorage, paperRepository: paperRepo),
                updatePaperNoteUseCase: UpdatePaperNoteUseCase(paperNoteRepository: noteRepo, paperNoteStorage: noteStorage),
                deletePaperNoteUseCase: DeletePaperNoteUseCase(paperNoteRepository: noteRepo, paperNoteStorage: noteStorage),
                loadPaperNoteContentUseCase: LoadPaperNoteContentUseCase(paperNoteRepository: noteRepo, paperNoteStorage: noteStorage),
                generatePaperNoteWithSkillUseCase: noteWithBuiltin,
                listSkillsUseCase: ListSkillsUseCase(repository: skillRepo)
            )
            readerVM.navigateToPage(3, recordHistory: true)
            await readerVM.load()
            readerVM.pageCount = 10
            readerVM.applyPendingNavigationIfReady()
            try expect(readerVM.currentPage == 3, "ReaderViewModel pending navigation must survive pageCount == 0")
            try expect(readerVM.selectedProjectID == project.id, "ReaderViewModel should start with requested projectID")
            await readerVM.syncRequestedProjectContext(nil as String?)
            try expect(readerVM.selectedProjectID == nil, "syncRequestedProjectContext(nil) must clear selectedProjectID")
            try expect(!readerVM.noteSkillOptions.isEmpty, "ReaderViewModel.noteSkillOptions must include built-in Skill templates")
            let emptyNoteSaved = await readerVM.saveMessageToCurrentNote("   ")
            try expect(!emptyNoteSaved, "saveMessageToCurrentNote must return false for whitespace")
            let validNoteSaved = await readerVM.saveMessageToCurrentNote("Valid AI takeaway")
            try expect(validNoteSaved, "saveMessageToCurrentNote must return true on persisted save")

            // Stage 4: Folder subtree cleanup on move + .lastOpenedDesc sorting
            let fParent = Folder(id: "sf-p", name: "P", parentFolderID: nil, sortOrder: 0, createdAt: now, updatedAt: now)
            let fChild = Folder(id: "sf-c", name: "C", parentFolderID: fParent.id, sortOrder: 0, createdAt: now, updatedAt: now)
            let fGrand = Folder(id: "sf-g", name: "G", parentFolderID: fChild.id, sortOrder: 0, createdAt: now, updatedAt: now)
            try await folderRepo.insert(fParent)
            try await folderRepo.insert(fChild)
            try await folderRepo.insert(fGrand)
            try await folderRepo.addPaper(folderID: fParent.id, paperID: pInc.id)
            try await folderRepo.addPaper(folderID: fChild.id, paperID: pInc.id)

            let treeVM = FolderTreeViewModel(
                listFoldersUseCase: ListFoldersUseCase(folderRepository: folderRepo),
                createFolderUseCase: CreateFolderUseCase(folderRepository: folderRepo),
                renameFolderUseCase: RenameFolderUseCase(folderRepository: folderRepo),
                deleteFolderUseCase: DeleteFolderUseCase(folderRepository: folderRepo),
                movePaperToFolderUseCase: MovePaperToFolderUseCase(folderRepository: folderRepo),
                removePaperFromFolderUseCase: RemovePaperFromFolderUseCase(folderRepository: folderRepo)
            )
            await treeVM.load()
            treeVM.selectedFolderID = fParent.id
            await treeVM.movePaper(paperID: pInc.id, toFolderID: fGrand.id, keepInSource: false)
            let directParent = try await folderRepo.paperIDs(folderID: fParent.id)
            let directChild = try await folderRepo.paperIDs(folderID: fChild.id)
            let directGrand = try await folderRepo.paperIDs(folderID: fGrand.id)
            try expect(!directParent.contains(pInc.id) && !directChild.contains(pInc.id) && directGrand.contains(pInc.id), "Folder move to grandchild should clean source parent and intermediate subfolders")

            var criteria = LibraryFilterCriteria()
            criteria.sortOrder = .lastOpenedDesc
            let sorted = try await SearchLibraryUseCase(textIndexRepository: indexRepo).execute(
                items: [
                    PaperLibraryItem(paper: pExc, paperAttachment: nil, supplementaryAttachments: [], readerState: nil),
                    PaperLibraryItem(paper: pInc, paperAttachment: nil, supplementaryAttachments: [], readerState: nil)
                ],
                criteria: criteria
            )
            try expect(sorted.items.map { $0.paper.id } == [pInc.id, pExc.id], ".lastOpenedDesc must rank opened papers ahead of never-opened papers")
        }

        // Stage 5: llmAPIProtocol, fallback profile, UUID title strip, language detection
        do {
            let profile = try await SaveModelProfileUseCase(repository: profileRepo, keychainService: keychain).execute(
                existingID: nil,
                providerKind: .openAI,
                baseURL: "https://api.openai.com/v1",
                modelName: "gpt-4.1-mini",
                apiKey: "chat-key",
                apiProtocol: .openAIResponses,
                temperature: 0.2,
                maxTokens: 2048,
                isDefault: true
            )
            let saveTranslation = SaveTranslationSettingsUseCase(repository: translationRepo, keychainService: keychain)
            let imported = try await ImportTranslationLLMConfigUseCase(
                modelProfileRepository: profileRepo,
                keychainService: keychain,
                saveTranslationSettingsUseCase: saveTranslation
            ).execute(profileID: profile.id, serviceKind: .llm, targetLanguage: "zh-Hans")
            try expect(imported.llmAPIProtocol == .openAIResponses, "ImportTranslationLLMConfigUseCase must preserve apiProtocol")

            let emptyDedicated = TranslationSettings(serviceKind: .llm, targetLanguage: "zh-Hans", llmModelName: "")
            let engineCfg = try BabelDOCPDFTranslationEngine.makeEngineConfiguration(
                settings: emptyDedicated,
                keychainService: keychain,
                fallbackProfile: profile
            )
            try expect(engineCfg.model == "gpt-4.1-mini" && engineCfg.apiKey == "chat-key", "BabelDOC must fall back to default chat profile when dedicated llmModelName is empty")
            try expect(
                BabelDOCPDFTranslationEngine.originalTitle(from: "12345678-1234-1234-1234-1234567890ab_Attention.no_watermark.zh-CN.dual") == "Attention",
                "BabelDOC.originalTitle should strip leading storage UUID prefix"
            )
            try expect(
                BabelDOCPDFTranslationEngine.detectSourceLanguage(
                    sampleText: "Dies ist eine wissenschaftliche Arbeit über tiefe neuronale Netze.",
                    targetLanguage: "zh-Hans"
                ) == "de",
                "BabelDOC should detect German source language when target is zh-Hans"
            )
            try expect(
                BabelDOCPDFTranslationEngine.detectSourceLanguage(sampleText: "这是中文文本", targetLanguage: "zh-Hans") == "en",
                "Existing CJK->zh-Hans fallback behavior must be preserved"
            )
        }

        // Stage 6: Browser connector port rollback
        do {
            let suiteName = "PaperReader.SmokeBugfix.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let portA = findFreeSmokePort(startingAt: 49510)
            let portB = findFreeSmokePort(startingAt: portA + 1)
            let blocker = LocalBrowserConnectorHTTPServer(port: portB) { _ in throw AppError.validation("unused") }
            try blocker.start()
            defer { blocker.stop() }

            let connector = LocalBrowserConnectorHTTPServer(port: portA, userDefaults: defaults) { _ in throw AppError.validation("unused") }
            try connector.start()
            defer { connector.stop() }
            try await Task.sleep(nanoseconds: 120_000_000)

            var didThrow = false
            do {
                try await connector.restartAndVerify(port: portB, userDefaults: defaults, timeoutNanoseconds: 1_500_000_000)
            } catch {
                didThrow = true
            }
            try expect(didThrow, "restartAndVerify must fail when target port is already bound")
            try expect(connector.port == portA, "Server port should roll back cleanly to previous port")
            try expect(LocalBrowserConnectorHTTPServer.loadSavedPort(userDefaults: defaults) == LocalBrowserConnectorHTTPServer.defaultPort, "Failed restart must not persist occupied port")
        }

        // Stage 7: LaTeX stray }, MiniMax incremental reasoning, AppContainer terminate flush
        do {
            let strayNodes = LatexParser.parse(#"a} + b"#)
            let renderedStray = String(LatexInlineAttributedRenderer.render(#"a} + b"#, fontSize: 13).characters)
            try expect(strayNodes.count >= 3 && renderedStray.contains("b"), "LatexParser must not truncate at stray top-level }")

            let cfg = URLSessionConfiguration.ephemeral
            cfg.protocolClasses = [SmokeBugfixURLProtocol.self]
            SmokeBugfixURLProtocol.handler = { req in
                let sse = """
                data: {"id":"m1","model":"MiniMax-M2.7","choices":[{"delta":{"reasoning_details":[{"text":"First "}]},"finish_reason":null}]}

                data: {"id":"m1","model":"MiniMax-M2.7","choices":[{"delta":{"reasoning_details":[{"text":"second"}],"content":"Done"},"finish_reason":"stop"}]}

                data: [DONE]

                """
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
                return (resp, Data(sse.utf8))
            }
            let minimax = MiniMaxLLMProvider(baseURL: URL(string: "https://api.minimaxi.com/v1")!, apiKey: "k", urlSession: URLSession(configuration: cfg))
            let stream = try await minimax.stream(request: LLMRequest(model: "MiniMax-M2.7", messages: [LLMMessage(role: .user, content: "hi")], stream: true))
            var reasoningChunks: [String] = []
            var finalResponse: LLMResponse?
            for try await event in stream {
                if case .reasoningDelta(let d) = event { reasoningChunks.append(d) }
                if case .completed(let r) = event { finalResponse = r }
            }
            SmokeBugfixURLProtocol.handler = nil
            try expect(reasoningChunks.joined() == "First second", "MiniMax incremental reasoning deltas should stream completely")
            try expect(finalResponse?.reasoningContent == "First second", "MiniMax final response should retain concatenated incremental reasoning")
            try expect(finalResponse?.providerPayloads["minimax.reasoning_details"]?.count == 2, "MiniMax payloads should preserve all reasoning blocks")

            let pdfjsService = PDFJSRuntimeService(temporaryDirectory: root)
            defer { pdfjsService.cleanupRuntimeFiles() }
            let pdfFixtureURL = root.appendingPathComponent("pdfjs-big-smoke.pdf")
            try Data("%PDF-1.7\nfixture".utf8).write(to: pdfFixtureURL)
            _ = try pdfjsService.prepareViewer(documentURL: pdfFixtureURL, currentPage: 0, zoomScale: 1.0)
            let servedPDFURL = pdfjsService.runtimeDirectory.appendingPathComponent("current.pdf")
            let fh = try FileHandle(forWritingTo: servedPDFURL)
            try fh.truncate(atOffset: 55 * 1024 * 1024)
            try fh.close()
            let bigPDF = try pdfjsService.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/current.pdf")!)
            try expect(bigPDF.mimeType == "application/pdf" && bigPDF.data.count == 55 * 1024 * 1024, "PDFJSRuntimeService must serve /current.pdf files > 50MB up to 512MB")

            let liveContainer = try AppContainer.makeLive(storage: LocalFileStorageService(baseURL: temporaryDirectory()))
            defer { liveContainer.shutdown() }
            actor Counter {
                var value = 0
                func bump() { value += 1 }
                func current() -> Int { value }
            }
            let counter = Counter()
            let token = liveContainer.registerBeforeTerminateFlush {
                await counter.bump()
            }
            await liveContainer.flushPendingStateBeforeTerminate()
            let afterFirstFlush = await counter.current()
            try expect(afterFirstFlush == 1, "Before-terminate flush should invoke registered handlers")
            liveContainer.unregisterBeforeTerminateFlush(token)
            await liveContainer.flushPendingStateBeforeTerminate()
            let afterUnregister = await counter.current()
            try expect(afterUnregister == 1, "Unregistered flush handler should not fire again")
        }

        print("· 系统级 Bug 与逻辑修复专项回归冒烟检查通过")
    }
}

private struct SmokeBugfixRRFDualEmbedder: TextEmbeddingProvider {
    let providerID = "smoke-rrf-dual"
    let modelID = "fixture"
    let version = "smoke-rrf-dual.v1"

    func embeddings(for texts: [String]) async throws -> [TextEmbedding] {
        texts.map { text in
            if text.contains("Pure semantic") || (text.contains("uniqueness") && !text.contains("Exact keyword")) {
                return TextEmbedding(values: [1, 0])
            }
            return TextEmbedding(values: [0.7, 0.7])
        }
    }
}

private struct SmokeBugfixContextBuilder: ContextBuilder {
    func buildContext(request: ContextBuildRequest) async throws -> LLMContext {
        LLMContext(messages: [LLMMessage(role: .user, content: request.userMessage.content)], contextRefs: request.contextRefs)
    }
}

private final class SmokeBugfixURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: AppError.llm("Missing handler"))
            return
        }
        do {
            let (resp, data) = try handler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}
