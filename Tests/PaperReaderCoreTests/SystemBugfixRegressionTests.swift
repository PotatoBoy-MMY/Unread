//
//  SystemBugfixRegressionTests.swift
//  PaperReaderCoreTests
//
//  作用：系统缺陷与用户体验逻辑修复的专项回归测试，覆盖 MCP 取消与串行生命周期、项目排除与 RRF 评分、Embedding Key 隔离与取消、内置 Skill 笔记与页码预跳转、文件夹子树清理与最近打开排序、翻译协议保留与 BabelDOC 默认档案回退、浏览器端口回滚、LaTeX 孤立右花括号与 MiniMax 增量思考及终止前状态刷写。
//  运行：在完整 Xcode 环境下运行 `swift test --filter SystemBugfixRegressionTests`；在 Command Line Tools 环境下由 `PaperReaderSmokeTests` (`PAPERREADER_SMOKE_ONLY=bugfix-regressions`) 同步执行核心校验。
//  输入：临时 SQLite 数据库、隔离 UserDefaults、内存 Keychain 存根与模拟 URLProtocol。
//  输出：断言各修复项行为均满足预期且无回归。
//  注意事项：仅使用隔离临时目录与受控存根，不访问外网、真实钥匙串或宿主用户数据。
//

import Darwin
import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class SystemBugfixRegressionTests: XCTestCase {
    override func tearDown() {
        BugfixStubURLProtocol.handler = nil
        super.tearDown()
    }

    // MARK: - Stage 1: MCP Cancellation & Lifecycle

    func testMCPClientConnectHonorsTaskCancellationPromptly() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BugfixStubURLProtocol.self]
        let session = URLSession(configuration: config)

        let startedExpectation = expectation(description: "MCP HTTP request started")
        BugfixStubURLProtocol.handler = { request in
            startedExpectation.fulfill()
            Thread.sleep(forTimeInterval: 5.0)
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data())
        }

        let now = Date()
        let server = MCPServer(
            id: "mcp-cancel-test",
            name: "CancelTest",
            transportType: .streamableHTTP,
            url: "https://mcp.example.test/mcp",
            createdAt: now,
            updatedAt: now
        )
        let client = MCPClient(server: server, urlSession: session)

        let task = Task {
            try await client.connect()
        }
        await fulfillment(of: [startedExpectation], timeout: 2.0)
        task.cancel()

        do {
            try await task.value
            XCTFail("Cancelled MCPClient.connect() should not succeed")
        } catch is CancellationError {
            // Expected
        } catch let urlError as URLError where urlError.code == .cancelled {
            // Expected
        }
    }

    func testDefaultMCPServiceSerializesReloadAndShutdown() async {
        let repo = InMemoryMCPServerRepository(servers: [])
        let keychain = BugfixMemoryKeychainService()
        let service = DefaultMCPService(serverRepository: repo, keychainService: keychain)

        await withTaskGroup(of: Void.self) { group in
            group.addTask { try? await service.reloadServers() }
            group.addTask { try? await service.reloadServers() }
            group.addTask { await service.shutdown() }
        }
        let statuses = await service.serverStatuses()
        XCTAssertTrue(statuses.isEmpty)
    }

    // MARK: - Stage 2: RAG Exclusion, Scoring, Embedding Keys & Cancellation

    func testLLMToolExecutorEnforcesProjectSourceExclusions() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try SQLiteDatabase(url: root.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let projectRepo = SQLiteProjectRepository(database: database)
        let projectNoteRepo = SQLiteProjectNoteRepository(database: database)
        let prefRepo = SQLiteProjectSourcePreferenceRepository(database: database)
        let indexRepo = SQLitePaperTextIndexRepository(database: database)
        let paperNoteRepo = SQLitePaperNoteRepository(database: database)
        let annotationRepo = SQLitePaperAnnotationRepository(database: database)
        let storage = LocalFileStorageService(baseURL: root)
        let paperNoteStorage = LocalPaperNoteStorage(fileStorageService: storage)
        let projectNoteStorage = LocalProjectNoteStorage(fileStorageService: storage)
        let now = Date()

        let included = Paper(
            id: "paper-inc",
            title: "Included Paper Quantum",
            authors: [],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: "Quantum retrieval baseline.",
            tags: [],
            mainAttachmentID: "att-inc",
            createdAt: now,
            updatedAt: now
        )
        let excluded = Paper(
            id: "paper-exc",
            title: "Excluded Paper Banana",
            authors: [],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: "Secret banana experiment details.",
            tags: [],
            mainAttachmentID: "att-exc",
            createdAt: now,
            updatedAt: now
        )
        try await paperRepo.insert(included)
        try await paperRepo.insert(excluded)

        let attInc = Attachment(
            id: "att-inc",
            paperID: included.id,
            fileName: "inc.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-inc/paper/inc.pdf",
            fileSize: 16,
            checksum: nil,
            createdAt: now
        )
        let attExc = Attachment(
            id: "att-exc",
            paperID: excluded.id,
            fileName: "exc.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-exc/paper/exc.pdf",
            fileSize: 16,
            checksum: nil,
            createdAt: now
        )
        try await attachmentRepo.insert(attInc)
        try await attachmentRepo.insert(attExc)
        for rel in [attInc.relativePath, attExc.relativePath] {
            let fileURL = try storage.resolve(relativePath: rel)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("pdf".utf8).write(to: fileURL)
        }

        let project = ResearchProject(
            id: "proj-exc-test",
            name: "Exclusion Project",
            description: nil,
            mainPaperID: included.id,
            createdAt: now,
            updatedAt: now
        )
        try await projectRepo.insert(project)
        try await projectRepo.addPaper(projectID: project.id, paperID: included.id, role: .main, orderIndex: 0)
        try await projectRepo.addPaper(projectID: project.id, paperID: excluded.id, role: .related, orderIndex: 1)

        try projectNoteStorage.save(content: "Confidential Banana Project Note", relativePath: "Projects/\(project.id)/note.md")
        try await projectNoteRepo.upsert(ProjectNote(
            id: "pnote-1",
            projectID: project.id,
            relativePath: "Projects/\(project.id)/note.md",
            createdAt: now,
            updatedAt: now
        ))

        try await prefRepo.setSourceExcluded(
            projectID: project.id,
            paperID: excluded.id,
            attachmentID: attExc.id,
            sourceKind: .paperPDF,
            isExcluded: true
        )

        let extractor = BugfixStaticExtractor(pages: [
            included.id: "Quantum retrieval baseline evidence.",
            excluded.id: "Secret banana experiment content should stay excluded."
        ])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: extractor,
            sourceTextExtractionService: extractor,
            indexRepository: indexRepo
        )
        try await ensure.execute(paper: included)
        try await ensure.execute(paper: excluded)

        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            indexRepository: indexRepo,
            ensureIndexUseCase: ensure
        )
        let buildProject = BuildProjectContextUseCase(
            projectRepository: projectRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: extractor,
            projectNoteRepository: projectNoteRepo,
            projectNoteStorage: projectNoteStorage,
            sourcePreferenceRepository: prefRepo
        )
        let executor = DefaultLLMToolExecutor(
            retrievePaperTextChunksUseCase: retrieve,
            buildProjectContextUseCase: buildProject,
            fileStorageService: storage,
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            paperTextIndexRepository: indexRepo,
            pdfTextExtractionService: extractor,
            paperAnnotationRepository: annotationRepo,
            paperNoteRepository: paperNoteRepo,
            paperNoteStorage: paperNoteStorage,
            projectNoteRepository: projectNoteRepo,
            projectNoteStorage: projectNoteStorage,
            sourcePreferenceRepository: prefRepo
        )

        let ctx = LLMToolExecutionContext(
            session: ChatSession(
                id: "proj-chat-1",
                paperID: included.id,
                projectID: project.id,
                sessionScope: .project,
                title: "项目对话",
                createdAt: now,
                updatedAt: now
            ),
            currentPage: 0,
            currentAttachmentID: attInc.id,
            projectID: project.id,
            contextRefs: []
        )

        let searchExcluded = try await executor.execute(
            call: LLMToolCall(id: "c1", name: "search_library_papers", arguments: ["query": .string("banana")]),
            context: ctx
        )
        XCTAssertFalse(searchExcluded.content.contains(excluded.id), "Excluded paper must not appear in project search")
        XCTAssertFalse(searchExcluded.content.contains(included.id), "Non-matching query must not return fallback noise <= 0.011")

        let notesResult = try await executor.execute(
            call: LLMToolCall(id: "c2", name: "get_paper_notes_and_annotations", arguments: ["paper_id": .string(included.id)]),
            context: ctx
        )
        XCTAssertFalse(notesResult.content.contains("Confidential Banana Project Note"), "Project note must be withheld when project sources are excluded")

        let rejected = try await executor.execute(
            call: LLMToolCall(id: "c3", name: "read_paper_pages", arguments: ["paper_id": .string(excluded.id), "start_page": .number(1)]),
            context: ctx
        )
        XCTAssertTrue(rejected.isError)
        XCTAssertTrue(rejected.content.contains("No accessible paper in current context"))
        XCTAssertFalse(rejected.content.contains("Secret banana"))
    }

    func testHybridRRFDoesNotDoubleBoostPureVectorHitAndEmbeddingRethrowsCancellation() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try SQLiteDatabase(url: root.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let indexRepo = SQLitePaperTextIndexRepository(database: database)
        let storage = LocalFileStorageService(baseURL: root)
        let now = Date()

        let paper = Paper(
            id: "paper-rrf",
            title: "RRF Verification",
            authors: [],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "att-rrf",
            createdAt: now,
            updatedAt: now
        )
        let att = Attachment(
            id: "att-rrf",
            paperID: paper.id,
            fileName: "rrf.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-rrf/paper/rrf.pdf",
            fileSize: 16,
            checksum: nil,
            createdAt: now
        )
        try await paperRepo.insert(paper)
        try await attachmentRepo.insert(att)
        let rrfFileURL = try storage.resolve(relativePath: att.relativePath)
        try FileManager.default.createDirectory(at: rrfFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("pdf".utf8).write(to: rrfFileURL)

        let extractor = BugfixStaticExtractor(pagesByAttachmentID: [
            att.id: [
                PaperTextPage(pageIndex: 0, text: Array(repeating: "Pure semantic latent manifold discussion.", count: 4).joined(separator: " ")),
                PaperTextPage(pageIndex: 1, text: Array(repeating: "Exact keyword uniqueness evidence.", count: 4).joined(separator: " "))
            ]
        ])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: extractor,
            sourceTextExtractionService: extractor,
            indexRepository: indexRepo,
            chunker: PaperTextChunker(maxCharacters: 200, overlapCharacters: 0)
        )
        let embedder = BugfixDirectionalEmbedder()
        let rag = EnsurePaperRAGIndexUseCase(
            ensureTextIndexUseCase: ensure,
            indexRepository: indexRepo,
            embeddingProvider: embedder
        )
        _ = try await rag.execute(paper: paper)

        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attachmentRepo,
            indexRepository: indexRepo,
            ensureIndexUseCase: ensure,
            ragIndexUseCase: rag,
            embeddingProvider: embedder,
            embeddingCache: InMemoryTextEmbeddingCache()
        )
        let hits = try await retrieve.execute(paperIDs: [paper.id], query: "uniqueness", limit: 2)
        XCTAssertEqual(hits.first?.chunk.pageStart, 1, "Dual FTS+vector hit must outrank pure vector hit even when pure vector rank is higher")

        // Embedding cancellation must rethrow rather than fall back to local hashing
        let settingsRepo = InMemoryEmbeddingSettingsRepository(settings: EmbeddingSettings(
            providerKind: .openAICompatible,
            baseURL: "https://embed.example.test/v1",
            modelName: "text-embedding-3-small",
            apiKeyRef: LoadEmbeddingSettingsUseCase.accountSlot(for: .openAICompatible),
            updatedAt: now
        ))
        let keychain = BugfixMemoryKeychainService()
        try keychain.saveSecret(
            "secret-embed-key",
            service: KeychainConstants.embeddingService,
            account: LoadEmbeddingSettingsUseCase.accountSlot(for: .openAICompatible)
        )
        let sessionCfg = URLSessionConfiguration.ephemeral
        sessionCfg.protocolClasses = [BugfixStubURLProtocol.self]
        BugfixStubURLProtocol.handler = { _ in
            throw URLError(.cancelled)
        }
        let configurable = ConfigurableTextEmbeddingProvider(
            settingsRepository: settingsRepo,
            keychainService: keychain,
            urlSession: URLSession(configuration: sessionCfg)
        )
        do {
            _ = try await configurable.embeddings(for: ["query"])
            XCTFail("Cancelled embedding request must rethrow instead of hashing fallback")
        } catch is CancellationError {
            // Expected
        } catch let urlError as URLError where urlError.code == .cancelled {
            // Expected
        }
    }

    func testEmbeddingKeychainSlotsAreIsolatedPerProviderAndClearable() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try SQLiteDatabase(url: root.appendingPathComponent("paperreader.sqlite"))
        let repo = SQLiteEmbeddingSettingsRepository(database: database)
        let keychain = BugfixMemoryKeychainService()
        let save = SaveEmbeddingSettingsUseCase(repository: repo, keychainService: keychain)
        let load = LoadEmbeddingSettingsUseCase(repository: repo, keychainService: keychain)

        _ = try await save.execute(
            settings: EmbeddingSettings(providerKind: .openAICompatible, baseURL: "https://api.openai.com/v1", modelName: "text-embedding-3-small"),
            apiKey: "openai-secret"
        )
        _ = try await save.execute(
            settings: EmbeddingSettings(providerKind: .gemini, baseURL: EmbeddingProviderKind.gemini.defaultBaseURL, modelName: "gemini-embedding-001"),
            apiKey: nil
        )
        let afterSwitch = try await load.execute()
        XCTAssertFalse(afterSwitch.hasSavedAPIKey, "Gemini must not inherit OpenAI key slot")

        _ = try await save.execute(
            settings: EmbeddingSettings(providerKind: .gemini, baseURL: EmbeddingProviderKind.gemini.defaultBaseURL, modelName: "gemini-embedding-001"),
            apiKey: "gemini-secret"
        )
        let withGeminiKey = try await load.execute()
        XCTAssertTrue(withGeminiKey.hasSavedAPIKey)

        // Switching back preserves OpenAI key in its own slot
        _ = try await save.execute(
            settings: EmbeddingSettings(providerKind: .openAICompatible, baseURL: "https://api.openai.com/v1", modelName: "text-embedding-3-small"),
            apiKey: nil
        )
        let backToOpenAI = try await load.execute()
        XCTAssertTrue(backToOpenAI.hasSavedAPIKey)

        _ = try await save.execute(
            settings: EmbeddingSettings(providerKind: .openAICompatible, baseURL: "https://api.openai.com/v1", modelName: "text-embedding-3-small"),
            apiKey: nil,
            clearAPIKey: true
        )
        let afterClear = try await load.execute()
        XCTAssertFalse(afterClear.hasSavedAPIKey)
    }

    // MARK: - Stage 3: Built-in Skill Notes & ReaderViewModel Navigation/Context

    func testGeneratePaperNoteSupportsUnsavedBuiltInSkillTemplates() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try SQLiteDatabase(url: root.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let noteRepo = SQLitePaperNoteRepository(database: database)
        let storage = LocalFileStorageService(baseURL: root)
        let noteStorage = LocalPaperNoteStorage(fileStorageService: storage)
        let skillRepo = SQLiteSkillRepository(database: database)
        let now = Date()

        let paper = Paper(
            id: "paper-builtin-skill",
            title: "Built-In Skill Target",
            authors: ["Ada"],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: "Abstract",
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepo.insert(paper)

        let useCase = GeneratePaperNoteWithSkillUseCase(
            paperRepository: paperRepo,
            paperNoteRepository: noteRepo,
            paperNoteStorage: noteStorage,
            skillRepository: skillRepo,
            contextBuilder: BugfixContextBuilder(),
            llmGateway: BugfixStaticGateway(content: "# 精读笔记\n\n- 完成")
        )
        let generated = try await useCase.execute(
            paperID: paper.id,
            skillID: "builtin-deep-reading-note",
            currentPage: 0,
            projectID: nil,
            modelProfileID: nil,
            thinkingEnabled: false
        )
        XCTAssertEqual(generated.note.title, "精读笔记")
    }

    @MainActor
    func testReaderViewModelPendingNavigationAndProjectResetAndSaveFailure() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try SQLiteDatabase(url: root.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let attRepo = SQLiteAttachmentRepository(database: database)
        let stateRepo = SQLiteReaderStateRepository(database: database)
        let chatRepo = SQLiteChatRepository(database: database)
        let projectRepo = SQLiteProjectRepository(database: database)
        let noteRepo = SQLitePaperNoteRepository(database: database)
        let skillRepo = SQLiteSkillRepository(database: database)
        let storage = LocalFileStorageService(baseURL: root)
        let noteStorage = LocalPaperNoteStorage(fileStorageService: storage)
        let now = Date()

        let pdfRel = "Library/papers/p-nav/paper/doc.pdf"
        let pdfURL = try storage.resolve(relativePath: pdfRel)
        try FileManager.default.createDirectory(at: pdfURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("%PDF-1.7".utf8).write(to: pdfURL)

        let paper = Paper(
            id: "p-nav",
            title: "Nav Paper",
            authors: [],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "att-nav",
            createdAt: now,
            updatedAt: now
        )
        let att = Attachment(
            id: "att-nav",
            paperID: paper.id,
            fileName: "doc.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: pdfRel,
            fileSize: 8,
            checksum: nil,
            createdAt: now
        )
        try await paperRepo.insert(paper)
        try await attRepo.insert(att)

        let project = ResearchProject(
            id: "proj-nav",
            name: "Nav Project",
            description: nil,
            mainPaperID: paper.id,
            createdAt: now,
            updatedAt: now
        )
        try await projectRepo.insert(project)
        try await projectRepo.addPaper(projectID: project.id, paperID: paper.id, role: .main, orderIndex: 0)

        let settingsRepo = SQLiteTranslationSettingsRepository(database: database)
        let keychain = BugfixMemoryKeychainService()
        let extractor = BugfixStaticExtractor(pages: [paper.id: "text"])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attRepo,
            fileStorageService: storage,
            textExtractionService: extractor,
            indexRepository: SQLitePaperTextIndexRepository(database: database)
        )
        let warmPaper = WarmPaperTextIndexUseCase(paperRepository: paperRepo, ensureIndexUseCase: ensure)
        let warmProject = WarmProjectTextIndexesUseCase(
            projectRepository: projectRepo,
            listStatusUseCase: ListProjectSourceIndexStatusUseCase(
                projectRepository: projectRepo,
                attachmentRepository: attRepo,
                fileStorageService: storage,
                indexRepository: SQLitePaperTextIndexRepository(database: database),
                sourcePreferenceRepository: SQLiteProjectSourcePreferenceRepository(database: database)
            ),
            warmIndexUseCase: warmPaper
        )

        let fullTextUseCase = TranslatePaperFullTextUseCase(
            paperRepository: paperRepo,
            attachmentRepository: attRepo,
            fileStorageService: storage,
            layoutExtractionService: PDFKitLayoutExtractionService(),
            translationEngine: BugfixDummyDocTranslationEngine(),
            composer: DefaultTranslatedPDFComposer(),
            importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase(
                paperRepository: paperRepo,
                attachmentRepository: attRepo,
                fileStorageService: storage
            ),
            workspace: SystemTranslationWorkspace(),
            translationSettingsRepository: settingsRepo
        )
        let noteUseCase = GeneratePaperNoteWithSkillUseCase(
            paperRepository: paperRepo,
            paperNoteRepository: noteRepo,
            paperNoteStorage: noteStorage,
            skillRepository: skillRepo,
            contextBuilder: BugfixContextBuilder(),
            llmGateway: BugfixStaticGateway(content: "ok")
        )
        let vm = ReaderViewModel(
            paperID: paper.id,
            attachmentID: att.id,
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
                contextBuilder: BugfixContextBuilder(),
                llmGateway: BugfixStaticGateway(content: "ok")
            ),
            listChatSessionsUseCase: ListChatSessionsUseCase(chatRepository: chatRepo),
            switchChatSessionUseCase: SwitchChatSessionUseCase(chatRepository: chatRepo),
            loadModelProfilesUseCase: LoadModelProfilesUseCase(
                repository: SQLiteModelProfileRepository(database: database),
                keychainService: keychain
            ),
            resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase(projectRepository: projectRepo),
            translateSelectionUseCase: TranslateSelectionUseCase(translationProvider: BugfixStaticTranslationProvider()),
            translatePaperFullTextUseCase: fullTextUseCase,
            loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase(repository: settingsRepo, keychainService: keychain),
            warmPaperTextIndexUseCase: warmPaper,
            warmProjectTextIndexesUseCase: warmProject,
            listPaperNotesUseCase: ListPaperNotesUseCase(paperNoteRepository: noteRepo),
            createPaperNoteUseCase: CreatePaperNoteUseCase(paperNoteRepository: noteRepo, paperNoteStorage: noteStorage, paperRepository: paperRepo),
            updatePaperNoteUseCase: UpdatePaperNoteUseCase(paperNoteRepository: noteRepo, paperNoteStorage: noteStorage),
            deletePaperNoteUseCase: DeletePaperNoteUseCase(paperNoteRepository: noteRepo, paperNoteStorage: noteStorage),
            loadPaperNoteContentUseCase: LoadPaperNoteContentUseCase(paperNoteRepository: noteRepo, paperNoteStorage: noteStorage),
            generatePaperNoteWithSkillUseCase: noteUseCase,
            listSkillsUseCase: ListSkillsUseCase(repository: skillRepo)
        )

        // Pending navigation requested while pageCount == 0 should apply once PDF pageCount loads
        vm.navigateToPage(4, recordHistory: true)
        await vm.load()
        vm.pageCount = 12
        vm.applyPendingNavigationIfReady()
        XCTAssertEqual(vm.currentPage, 4)

        // Explicit syncRequestedProjectContext(nil) must clear selectedProjectID
        XCTAssertEqual(vm.selectedProjectID, project.id)
        await vm.syncRequestedProjectContext(nil as String?)
        XCTAssertNil(vm.selectedProjectID)

        // Built-in skill templates are exposed even with empty saved skills
        XCTAssertFalse(vm.noteSkillOptions.isEmpty)

        // saveMessageToCurrentNote returns false for whitespace, true when persisted
        let emptySaved = await vm.saveMessageToCurrentNote("   \n  ")
        XCTAssertFalse(emptySaved)
        let okSaved = await vm.saveMessageToCurrentNote("Important answer")
        XCTAssertTrue(okSaved)
    }

    // MARK: - Stage 4: Folder Subtree Move Cleanup & .lastOpenedDesc Sorting

    @MainActor
    func testFolderTreeMoveCleansIntermediateSubfoldersAndSearchSortsOpenedFirst() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try SQLiteDatabase(url: root.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let folderRepo = SQLiteFolderRepository(database: database)
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)

        let parent = Folder(id: "f-parent", name: "Parent", parentFolderID: nil, sortOrder: 0, createdAt: baseDate, updatedAt: baseDate)
        let child = Folder(id: "f-child", name: "Child", parentFolderID: parent.id, sortOrder: 0, createdAt: baseDate, updatedAt: baseDate)
        let grandchild = Folder(id: "f-grand", name: "Grand", parentFolderID: child.id, sortOrder: 0, createdAt: baseDate, updatedAt: baseDate)
        try await folderRepo.insert(parent)
        try await folderRepo.insert(child)
        try await folderRepo.insert(grandchild)

        let neverOpened = Paper(
            id: "p-never",
            title: "Never Opened Newer",
            authors: [],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            lastOpenedAt: nil,
            createdAt: baseDate.addingTimeInterval(5_000),
            updatedAt: baseDate.addingTimeInterval(5_000)
        )
        let opened = Paper(
            id: "p-opened",
            title: "Opened Earlier",
            authors: [],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            lastOpenedAt: baseDate.addingTimeInterval(100),
            createdAt: baseDate,
            updatedAt: baseDate
        )
        try await paperRepo.insert(neverOpened)
        try await paperRepo.insert(opened)
        try await folderRepo.addPaper(folderID: parent.id, paperID: opened.id)
        try await folderRepo.addPaper(folderID: child.id, paperID: opened.id)

        let treeVM = FolderTreeViewModel(
            listFoldersUseCase: ListFoldersUseCase(folderRepository: folderRepo),
            createFolderUseCase: CreateFolderUseCase(folderRepository: folderRepo),
            renameFolderUseCase: RenameFolderUseCase(folderRepository: folderRepo),
            deleteFolderUseCase: DeleteFolderUseCase(folderRepository: folderRepo),
            movePaperToFolderUseCase: MovePaperToFolderUseCase(folderRepository: folderRepo),
            removePaperFromFolderUseCase: RemovePaperFromFolderUseCase(folderRepository: folderRepo)
        )
        await treeVM.load()
        treeVM.selectedFolderID = parent.id
        await treeVM.movePaper(paperID: opened.id, toFolderID: grandchild.id, keepInSource: false)

        let parentIDs = try await folderRepo.paperIDs(folderID: parent.id)
        let childIDs = try await folderRepo.paperIDs(folderID: child.id)
        let grandIDs = try await folderRepo.paperIDs(folderID: grandchild.id)
        XCTAssertFalse(parentIDs.contains(opened.id))
        XCTAssertFalse(childIDs.contains(opened.id), "Intermediate subfolder link should be cleaned")
        XCTAssertTrue(grandIDs.contains(opened.id))

        let searchUseCase = SearchLibraryUseCase(textIndexRepository: SQLitePaperTextIndexRepository(database: database))
        let items = [
            PaperLibraryItem(paper: neverOpened, paperAttachment: nil, supplementaryAttachments: [], readerState: nil),
            PaperLibraryItem(paper: opened, paperAttachment: nil, supplementaryAttachments: [], readerState: nil)
        ]
        var criteria = LibraryFilterCriteria()
        criteria.sortOrder = .lastOpenedDesc
        let result = try await searchUseCase.execute(items: items, criteria: criteria)
        XCTAssertEqual(result.items.map(\.paper.id), [opened.id, neverOpened.id])
    }

    // MARK: - Stage 5: Translation Protocol, Default Profile Fallback & BabelDOC

    func testTranslationProtocolAndDefaultFallbackAndBabelDOCEnhancements() async throws {
        // 1. llmAPIProtocol persistence + legacy decoding
        let settings = TranslationSettings(
            serviceKind: .llm,
            targetLanguage: "zh-Hans",
            llmProviderKind: .openAI,
            llmBaseURL: "https://api.openai.com/v1",
            llmModelName: "gpt-4.1-mini",
            llmAPIProtocol: .openAIResponses
        )
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(TranslationSettings.self, from: encoded)
        XCTAssertEqual(decoded.llmAPIProtocol, .openAIResponses)

        let legacy = try JSONDecoder().decode(
            TranslationSettings.self,
            from: Data(#"{"serviceKind":"llm","targetLanguage":"zh-Hans"}"#.utf8)
        )
        XCTAssertEqual(legacy.llmAPIProtocol, .providerDefault)

        // 2. ImportTranslationLLMConfigUseCase copies apiProtocol
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try SQLiteDatabase(url: root.appendingPathComponent("paperreader.sqlite"))
        let profileRepo = SQLiteModelProfileRepository(database: database)
        let translationRepo = SQLiteTranslationSettingsRepository(database: database)
        let keychain = BugfixMemoryKeychainService()
        let saveProfile = SaveModelProfileUseCase(repository: profileRepo, keychainService: keychain)
        let profile = try await saveProfile.execute(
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
        XCTAssertEqual(imported.llmAPIProtocol, .openAIResponses)

        // 3. BabelDOC & LLMBatchDocumentTranslationEngine fall back to default chat profile when dedicated llmModelName is empty
        let emptyDedicated = TranslationSettings(serviceKind: .llm, targetLanguage: "zh-Hans", llmModelName: "")
        let engineCfg = try BabelDOCPDFTranslationEngine.makeEngineConfiguration(
            settings: emptyDedicated,
            keychainService: keychain,
            fallbackProfile: profile
        )
        XCTAssertEqual(engineCfg.kind, "openai")
        XCTAssertEqual(engineCfg.model, "gpt-4.1-mini")
        XCTAssertEqual(engineCfg.apiKey, "chat-key")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [BugfixStubURLProtocol.self]
        BugfixStubURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            let payload = Data(#"{"id":"resp_1","output":[{"type":"message","content":[{"type":"output_text","text":"{\"schemaVersion\":\"paper-reader.pdf-translation.v1\",\"task\":\"translate_pdf_blocks\",\"translations\":[{\"id\":\"b0000\",\"translation\":\"你好\"}]}"}]}]}"#.utf8)
            return (resp, payload)
        }
        try await translationRepo.save(emptyDedicated)
        let batchEngine = LLMBatchDocumentTranslationEngine(
            settingsRepository: translationRepo,
            keychainService: keychain,
            urlSession: URLSession(configuration: cfg),
            modelProfileRepository: profileRepo
        )
        let translations = try await batchEngine.translate(texts: ["Hello"], targetLanguage: "zh-Hans")
        XCTAssertEqual(translations, ["你好"])

        // 4. UUID prefix stripping + non-English language detection
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.originalTitle(from: "12345678-1234-1234-1234-1234567890ab_Attention.no_watermark.zh-CN.dual"),
            "Attention"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(sampleText: "これは日本語の論文です。", targetLanguage: "zh-Hans"),
            "ja"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(
                sampleText: "Dies ist eine wissenschaftliche Untersuchung über tiefe neuronale Netze und Optimierung.",
                targetLanguage: "zh-Hans"
            ),
            "de"
        )
        XCTAssertEqual(
            BabelDOCPDFTranslationEngine.detectSourceLanguage(sampleText: "这是中文文本", targetLanguage: "zh-Hans"),
            "en"
        )
    }

    // MARK: - Stage 6: Browser Connector Rollback

    func testBrowserConnectorRestartAndVerifyRollsBackOnPortConflict() async throws {
        let suiteName = "PaperReader.BugfixTest.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        userDefaults.removePersistentDomain(forName: suiteName)
        defer { userDefaults.removePersistentDomain(forName: suiteName) }

        let portA = try findFreePort(startingAt: 49410)
        let portB = try findFreePort(startingAt: portA + 1)

        let blocker = LocalBrowserConnectorHTTPServer(port: portB) { _ in
            throw AppError.validation("unused")
        }
        try blocker.start()
        defer { blocker.stop() }

        let server = LocalBrowserConnectorHTTPServer(port: portA, userDefaults: userDefaults) { _ in
            throw AppError.validation("unused")
        }
        try server.start()
        defer { server.stop() }
        try await Task.sleep(nanoseconds: 150_000_000)

        do {
            try await server.restartAndVerify(port: portB, userDefaults: userDefaults, timeoutNanoseconds: 1_500_000_000)
            XCTFail("Expected restartAndVerify to fail when portB is occupied")
        } catch {
            // Expected failure
        }

        XCTAssertEqual(server.port, portA, "Server should roll back to previous port")
        XCTAssertEqual(LocalBrowserConnectorHTTPServer.loadSavedPort(userDefaults: userDefaults), LocalBrowserConnectorHTTPServer.defaultPort)
    }

    // MARK: - Stage 7: LaTeX Stray Brace, MiniMax Reasoning, PDF.js Limit, Terminate Flush

    func testLatexMiniMaxPDFJSLimitAndBeforeTerminateFlush() async throws {
        // 1. LaTeX parser keeps formula tokens after stray '}'
        let strayNodes = LatexParser.parse(#"a} + b"#)
        let renderedStray = String(LatexInlineAttributedRenderer.render(#"a} + b"#, fontSize: 13).characters)
        XCTAssertTrue(renderedStray.contains("b"), "Formula should not truncate at stray top-level }")
        XCTAssertGreaterThanOrEqual(strayNodes.count, 3)

        let fracNodes = LatexParser.parse(#"\frac{a+b}{c}"#)
        let hasFraction = fracNodes.contains {
            if case .fraction = $0 { return true }
            return false
        }
        XCTAssertTrue(hasFraction)

        // 2. MiniMax incremental reasoning_details preserves all chunks
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [BugfixStubURLProtocol.self]
        BugfixStubURLProtocol.handler = { req in
            let sse = """
            data: {"id":"m1","model":"MiniMax-M2.7","choices":[{"delta":{"reasoning_details":[{"text":"First "}]},"finish_reason":null}]}

            data: {"id":"m1","model":"MiniMax-M2.7","choices":[{"delta":{"reasoning_details":[{"text":"second"}],"content":"Ans"},"finish_reason":"stop"}]}

            data: [DONE]

            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
            return (resp, Data(sse.utf8))
        }
        let provider = MiniMaxLLMProvider(
            baseURL: URL(string: "https://api.minimaxi.com/v1")!,
            apiKey: "k",
            urlSession: URLSession(configuration: cfg)
        )
        let stream = try await provider.stream(request: LLMRequest(model: "MiniMax-M2.7", messages: [LLMMessage(role: .user, content: "hi")], stream: true))
        var deltas: [String] = []
        var completed: LLMResponse?
        for try await event in stream {
            switch event {
            case .reasoningDelta(let d):
                deltas.append(d)
            case .completed(let r):
                completed = r
            default:
                break
            }
        }
        XCTAssertEqual(deltas.joined(), "First second")
        XCTAssertEqual(completed?.reasoningContent, "First second")
        XCTAssertEqual(completed?.providerPayloads["minimax.reasoning_details"]?.count, 2)

        // 3. PDF.js serves /current.pdf > 50MB (up to 512MB)
        let pdfjsRoot = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: pdfjsRoot) }
        let pdfjsService = PDFJSRuntimeService(temporaryDirectory: pdfjsRoot)
        defer { pdfjsService.cleanupRuntimeFiles() }
        let pdfFixtureURL = pdfjsRoot.appendingPathComponent("big-fixture.pdf")
        try Data("%PDF-1.7\nfixture".utf8).write(to: pdfFixtureURL)
        _ = try pdfjsService.prepareViewer(documentURL: pdfFixtureURL, currentPage: 0, zoomScale: 1.0)
        let servedPDFURL = pdfjsService.runtimeDirectory.appendingPathComponent("current.pdf")
        let fh = try FileHandle(forWritingTo: servedPDFURL)
        try fh.truncate(atOffset: 55 * 1024 * 1024)
        try fh.close()
        let bigResponse = try pdfjsService.resourceResponse(for: URL(string: "\(PDFJSRuntimeService.scheme)://reader/current.pdf")!)
        XCTAssertEqual(bigResponse.mimeType, "application/pdf")
        XCTAssertEqual(bigResponse.data.count, 55 * 1024 * 1024)

        // 4. Before-terminate flush registry
        let container = try await MainActor.run { try AppContainer.makeLive() }
        actor FlushRecorder {
            var count = 0
            func increment() { count += 1 }
            func current() -> Int { count }
        }
        let recorder = FlushRecorder()
        let token = await MainActor.run {
            container.registerBeforeTerminateFlush {
                await recorder.increment()
            }
        }
        await container.flushPendingStateBeforeTerminate()
        let countAfterFlush = await recorder.current()
        XCTAssertEqual(countAfterFlush, 1)
        await MainActor.run {
            container.unregisterBeforeTerminateFlush(token)
        }
        await container.flushPendingStateBeforeTerminate()
        let countAfterUnregister = await recorder.current()
        XCTAssertEqual(countAfterUnregister, 1)
    }

    // MARK: - Helpers

    private func findFreePort(startingAt port: UInt16) throws -> UInt16 {
        var candidate = port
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
        return port
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BugfixTest-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private final class BugfixMemoryKeychainService: KeychainService, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    func saveSecret(_ secret: String, service: String, account: String) throws {
        lock.withLock { storage["\(service)::\(account)"] = secret }
    }

    func readSecret(service: String, account: String) throws -> String? {
        lock.withLock { storage["\(service)::\(account)"] }
    }

    func deleteSecret(service: String, account: String) throws {
        _ = lock.withLock { storage.removeValue(forKey: "\(service)::\(account)") }
    }
}

private final class InMemoryMCPServerRepository: MCPServerRepository, @unchecked Sendable {
    var servers: [MCPServer]
    init(servers: [MCPServer]) { self.servers = servers }
    func list() async throws -> [MCPServer] { servers }
    func find(id: String) async throws -> MCPServer? { servers.first { $0.id == id } }
    func save(_ server: MCPServer) async throws {
        servers.removeAll { $0.id == server.id }
        servers.append(server)
    }
    func delete(id: String) async throws {
        servers.removeAll { $0.id == id }
    }
}

private final class InMemoryEmbeddingSettingsRepository: EmbeddingSettingsRepository, @unchecked Sendable {
    var settings: EmbeddingSettings
    init(settings: EmbeddingSettings) { self.settings = settings }
    func load() async throws -> EmbeddingSettings { settings }
    func save(_ settings: EmbeddingSettings) async throws { self.settings = settings }
}

private struct BugfixStaticExtractor: PDFTextExtractionService, TextExtractionService {
    let textByPaper: String
    let pagesByAttachmentID: [String: [PaperTextPage]]

    init(pages: [String: String]) {
        self.textByPaper = pages.values.joined(separator: "\n")
        var mapped: [String: [PaperTextPage]] = [:]
        for (paperID, body) in pages {
            let attID = paperID.replacingOccurrences(of: "paper-", with: "att-")
            mapped[attID] = [PaperTextPage(pageIndex: 0, text: body)]
        }
        self.pagesByAttachmentID = mapped
    }

    init(pagesByAttachmentID: [String: [PaperTextPage]]) {
        self.textByPaper = pagesByAttachmentID.values.flatMap { $0.map(\.text) }.joined(separator: "\n")
        self.pagesByAttachmentID = pagesByAttachmentID
    }

    func text(from url: URL, pageRange: ClosedRange<Int>?, maxCharacters: Int) async throws -> String {
        String(textByPaper.prefix(maxCharacters))
    }

    func descriptor(for attachment: Attachment) -> TextExtractionDescriptor {
        let sourceKind = PaperTextSourceKind.classify(attachment: attachment)
        return TextExtractionDescriptor(
            sourceKind: sourceKind,
            extractorVersion: "bugfix.v1",
            isIndexable: sourceKind.isIndexable,
            unsupportedReason: nil
        )
    }

    func pages(from url: URL, attachment: Attachment) async throws -> [PaperTextPage] {
        pagesByAttachmentID[attachment.id] ?? []
    }
}

private struct BugfixDirectionalEmbedder: TextEmbeddingProvider {
    let providerID = "bugfix-embed"
    let modelID = "fixture"
    let version = "bugfix-embed.v1"

    func embeddings(for texts: [String]) async throws -> [TextEmbedding] {
        texts.map { text in
            if text.contains("Pure semantic") || text.contains("uniqueness") && !text.contains("Exact keyword") {
                return TextEmbedding(values: [1.0, 0.0])
            }
            return TextEmbedding(values: [0.7, 0.7])
        }
    }
}

private struct BugfixContextBuilder: ContextBuilder {
    func buildContext(request: ContextBuildRequest) async throws -> LLMContext {
        LLMContext(messages: [LLMMessage(role: .user, content: request.userMessage.content)], contextRefs: request.contextRefs)
    }
}

private struct BugfixStaticGateway: LLMGateway {
    let content: String
    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        LLMResponse(content: content, finishReason: "stop")
    }
    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        AsyncThrowingStream { continuation in
            continuation.yield(.textDelta(content))
            continuation.yield(.completed(LLMResponse(content: content, finishReason: "stop")))
            continuation.finish()
        }
    }
}

private struct BugfixStaticTranslationProvider: TranslationProvider {
    func translate(request: TranslationRequest) async throws -> TranslationResult {
        TranslationResult(sourceText: request.text, sourceLanguage: "en", targetLanguage: request.targetLanguage, translatedText: "译文")
    }
}

private struct BugfixDummyDocTranslationEngine: DocumentTranslationEngine {
    func translate(texts: [String], targetLanguage: String) async throws -> [String?] {
        texts
    }
}

private final class BugfixStubURLProtocol: URLProtocol {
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
#endif
