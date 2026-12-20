import Foundation
@testable import PaperReaderCore

#if canImport(Testing)
import Testing

@MainActor
struct InteractionRegressionTests {
    private final class Fixture {
        let scratch = LocalFileStorageService(baseURL: FileManager.default.temporaryDirectory)
        let id = UUID().uuidString
        let storage: LocalFileStorageService
        let db: SQLiteDatabase
        let profiles: SQLiteModelProfileRepository
        let keys: LocalFileKeychainService
        let papers: SQLitePaperRepository
        let folders: SQLiteFolderRepository
        let attachments: SQLiteAttachmentRepository

        init() throws {
            storage = LocalFileStorageService(baseURL: try scratch.resolve(relativePath: id))
            db = try SQLiteDatabase(url: storage.resolve(relativePath: "paperreader.sqlite"))
            keys = try LocalFileKeychainService(fileStorageService: storage)
            profiles = SQLiteModelProfileRepository(database: db)
            papers = SQLitePaperRepository(database: db)
            attachments = SQLiteAttachmentRepository(database: db)
            folders = SQLiteFolderRepository(database: db)
        }

        func clean() { try? scratch.removeDirectory(relativePath: id) }

        @MainActor func library() -> LibraryViewModel {
            LibraryViewModel(
                listPapersUseCase: ListPapersUseCase(paperRepository: papers),
                listPaperItemsUseCase: ListPaperItemsUseCase(paperRepository: papers, attachmentRepository: attachments),
                listPapersInFolderUseCase: ListPapersInFolderUseCase(
                    paperRepository: papers, attachmentRepository: attachments, folderRepository: folders
                ),
                importPaperUseCase: ImportPaperUseCase(
                    paperRepository: papers, attachmentRepository: attachments,
                    fileStorageService: storage, folderRepository: folders
                ),
                importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase(
                    paperRepository: papers, attachmentRepository: attachments, fileStorageService: storage
                ),
                renamePaperUseCase: RenamePaperUseCase(paperRepository: papers),
                deletePaperUseCase: DeletePaperUseCase(
                    paperRepository: papers, projectRepository: SQLiteProjectRepository(database: db), fileStorageService: storage
                ),
                deleteSupplementaryAttachmentUseCase: DeleteSupplementaryAttachmentUseCase(
                    attachmentRepository: attachments, fileStorageService: storage
                ),
                searchLibraryUseCase: SearchLibraryUseCase(textIndexRepository: SQLitePaperTextIndexRepository(database: db))
            )
        }
    }

    private actor Discovery: LLMModelDiscoveryService {
        var sentStoredValue: [Bool] = []
        var pending: CheckedContinuation<[String], Never>?
        func testConnection(providerKind: LLMProviderKind, apiProtocol: LLMAPIProtocol, baseURL: String,
                            modelName: String, apiKey: String) async throws -> LLMConnectionTestResult {
            sentStoredValue.append(!apiKey.isEmpty)
            return LLMConnectionTestResult(modelName: modelName, latencyMilliseconds: 1, previewText: "")
        }
        func listModels(providerKind: LLMProviderKind, baseURL: String, apiKey: String) async throws -> [String] {
            sentStoredValue.append(!apiKey.isEmpty)
            return await withCheckedContinuation { pending = $0 }
        }
        func finish() { pending?.resume(returning: ["stale-model"]); pending = nil }
        var isWaiting: Bool { pending != nil }
    }

    private struct Lookup: ScholarlyMetadataLookupService {
        func lookup(identifierOrTitle: String) async throws -> ScholarlyMetadataMatch? {
            ScholarlyMetadataMatch(metadata: PaperMetadata(title: "A Study of Local Document Retrieval", year: 2025),
                                   pdfURL: nil, sourceName: "fixture")
        }
    }

    @Test func connectorHealthChecksIdentityAndListeningPort() async throws {
        let port: UInt16 = 24983
        let server = LocalBrowserConnectorHTTPServer(port: port) { _ in throw AppError.invalidPDF }
        let response = await server.handleHTTPRequestData(Data("GET /health HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8))
        let boundary = try #require(response.range(of: Data("\r\n\r\n".utf8)))
        let body = Data(response[boundary.upperBound...])
        try LocalBrowserConnectorHTTPServer.validateHealthResponse(body, expectedPort: port)
        for invalid in [body, Data("{}".utf8), Data(#"{"ok":true,"app":"Other","port":24984}"#.utf8)] {
            #expect(throws: AppError.self) {
                try LocalBrowserConnectorHTTPServer.validateHealthResponse(invalid, expectedPort: port + 1)
            }
        }
    }

    @Test func cancelingAnEnrichmentDraftDoesNotModifyTheLibrary() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let original = Paper(id: UUID().uuidString, title: "Original title", authors: [], year: nil,
                             venue: nil, doi: nil, abstract: nil, tags: [], mainAttachmentID: nil,
                             createdAt: Date(), updatedAt: Date())
        try await f.papers.insert(original)
        let enrich = EnrichPaperMetadataUseCase(paperRepository: f.papers, lookupService: Lookup())
        var draft = original
        draft.tags = ["user tag"]
        draft.readingStatus = .finished
        let preview = try await enrich.preview(draft: draft, queryOverride: "query")
        #expect(preview.year == 2025)
        #expect(preview.tags == draft.tags && preview.readingStatus == .finished)
        let saved = try await f.papers.find(id: original.id)
        #expect(saved?.title == original.title && saved?.year == nil && saved?.tags.isEmpty == true)
        _ = try await enrich.execute(paperID: original.id, queryOverride: "query", overwriteExisting: true)
        let committed = try await f.papers.find(id: original.id)
        #expect(committed?.year == 2025)
    }

    @Test func tagFilterAndSortRemainControllableInAnUntaggedFolder() throws {
        let f = try Fixture()
        defer { f.clean() }
        let vm = f.library()
        vm.filterCriteria = LibraryFilterCriteria(searchQuery: "query", includeFullTextSearch: true,
                                                  readingStatusFilter: .reading, selectedTag: "absent", sortOrder: .yearDesc)
        #expect(vm.availableTags.isEmpty && vm.showsTagFilter)
        vm.clearFilters()
        #expect(vm.filterCriteria == LibraryFilterCriteria(includeFullTextSearch: true, sortOrder: .yearDesc))
        #expect(!vm.showsTagFilter)
        #expect(LibraryView.inspectorWidth(preferred: 460, available: 620) <= 290)
        #expect(LibraryView.inspectorWidth(preferred: 460, available: 1200) == 460)
    }

    @Test func failedFolderSelectionNeverShowsOrOpensThePreviousFolder() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let folder = try await CreateFolderUseCase(folderRepository: f.folders).execute(name: "Folder", parentFolderID: nil)
        let vm = f.library()
        let file = try f.storage.saveData(Data("%PDF-1.4\n%review".utf8), relativePath: "sample.pdf")
        await vm.importPDFs(from: [file])
        let initial = try #require(vm.selectedPaperID)
        try await f.folders.addPaper(folderID: folder.id, paperID: initial)
        try f.db.execute("CREATE TEMP VIEW paper_folders AS SELECT * FROM unavailable_source;")
        await vm.selectFolder(folder.id)
        #expect(vm.errorMessage != nil && !vm.isLoading && vm.listLoadFailed)
        #expect(vm.items.isEmpty && vm.selectedPaperID == nil && vm.allItems.isEmpty)
        let opened = await vm.submittedSearchItem()
        #expect(opened == nil)
        try f.db.execute("DROP VIEW temp.paper_folders;")
        vm.errorMessage = nil
        await vm.load()
        #expect(vm.errorMessage == nil && !vm.listLoadFailed && vm.selectedPaperID == initial)
    }

    @Test func interruptedFolderMoveKeepsTheOriginalAssociation() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let create = CreateFolderUseCase(folderRepository: f.folders)
        let a = try await create.execute(name: "A", parentFolderID: nil)
        let b = try await create.execute(name: "B", parentFolderID: nil)
        let paper = Paper(id: UUID().uuidString, title: "Study", authors: [], year: nil,
                          venue: nil, doi: nil, abstract: nil, tags: [], mainAttachmentID: nil,
                          createdAt: Date(), updatedAt: Date())
        try await f.papers.insert(paper)
        try await f.folders.addPaper(folderID: a.id, paperID: paper.id)
        try f.db.execute("""
            CREATE TEMP TRIGGER block_move BEFORE DELETE ON paper_folders
            BEGIN SELECT RAISE(ABORT, 'simulated interrupted move'); END;
            """)
        do {
            try await MovePaperToFolderUseCase(folderRepository: f.folders)
                .execute(paperID: paper.id, folderID: b.id, from: a.id)
            Issue.record("The interrupted transaction should fail")
        } catch { }
        let origin = try await f.folders.paperIDs(folderID: a.id)
        let target = try await f.folders.paperIDs(folderID: b.id)
        #expect(origin == [paper.id] && target.isEmpty)
    }

    @Test func singleReaderReturnsToTheOriginalAttachmentAndRestoresComparisonState() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let now = Date()
        let mainID = UUID().uuidString
        let supplementID = UUID().uuidString
        let paper = Paper(id: UUID().uuidString, title: "Main", authors: [], year: nil, venue: nil,
                          doi: nil, abstract: nil, tags: [], mainAttachmentID: mainID, createdAt: now, updatedAt: now)
        try await f.papers.insert(paper)
        for id in [mainID, supplementID] {
            let file = Attachment(id: id, paperID: paper.id, fileName: "\(id).pdf", fileType: .pdf,
                                  role: id == mainID ? .paper : .supplementary, relativePath: "test/\(id).pdf",
                                  fileSize: 1, checksum: nil, createdAt: now)
            try await f.attachments.insert(file)
        }
        let app = try AppContainer.makeLive(storage: f.storage)
        defer { app.shutdown() }
        let vm = ReaderViewModel(
            paperID: paper.id, attachmentID: supplementID, projectID: nil,
            loadPaperForReadingUseCase: app.loadPaperForReadingUseCase,
            saveReaderStateUseCase: app.saveReaderStateUseCase, loadChatUseCase: app.loadChatUseCase,
            createChatSessionUseCase: app.createChatSessionUseCase,
            saveChatSessionConfigurationUseCase: app.saveChatSessionConfigurationUseCase,
            sendChatMessageUseCase: app.sendChatMessageUseCase, listChatSessionsUseCase: app.listChatSessionsUseCase,
            switchChatSessionUseCase: app.switchChatSessionUseCase, loadModelProfilesUseCase: app.loadModelProfilesUseCase,
            resolveReaderProjectContextUseCase: app.resolveReaderProjectContextUseCase,
            translateSelectionUseCase: app.translateSelectionUseCase, translatePaperFullTextUseCase: app.translatePaperFullTextUseCase,
            loadTranslationSettingsUseCase: app.loadTranslationSettingsUseCase,
            warmPaperTextIndexUseCase: app.warmPaperTextIndexUseCase, warmProjectTextIndexesUseCase: app.warmProjectTextIndexesUseCase,
            listPaperNotesUseCase: app.listPaperNotesUseCase, createPaperNoteUseCase: app.createPaperNoteUseCase,
            updatePaperNoteUseCase: app.updatePaperNoteUseCase, deletePaperNoteUseCase: app.deletePaperNoteUseCase,
            loadPaperNoteContentUseCase: app.loadPaperNoteContentUseCase,
            generatePaperNoteWithSkillUseCase: app.generatePaperNoteWithSkillUseCase, listSkillsUseCase: app.listSkillsUseCase,
            listPapersUseCase: app.listPapersUseCase
        )
        await vm.load(embeddedInProject: true)
        #expect(vm.attachment?.id == supplementID)
        vm.pageCount = 16
        vm.currentPage = 5
        vm.zoomScale = 1.4
        vm.selectedContext = PDFSelectionContext(paperID: paper.id, attachmentID: supplementID, selectedText: "Quote",
                                                 pageRange: 3...4, rendererKind: .pdfKit)
        await vm.clipSelectionToCurrentNote()
        let link = "paperreader-source://open/\(paper.id)/\(supplementID)/4"
        #expect(vm.noteContent.contains(link))
        vm.didCaptureRegionImage(Data([1, 2, 3]))
        vm.currentPage = 8
        await vm.insertCapturedRegionIntoNote()
        #expect(vm.noteContent.contains("paperreader-source://open/\(paper.id)/\(supplementID)/6"))
        await vm.switchAttachment(mainID)
        #expect(vm.attachment?.id == mainID)
        vm.splitScreenPageCount = 90
        await vm.toggleSplitScreen()
        #expect(vm.splitScreenAttachment?.id == supplementID)
        #expect(vm.splitScreenPage == 8)
        #expect(vm.splitScreenZoomScale == 1.4)
        #expect(vm.splitScreenPageCount == 16)
        await vm.toggleSplitScreen()
        let location = try #require(ProjectSourceLink.parse(link))
        await vm.openReadingLocation(location)
        #expect(vm.attachment?.id == supplementID && vm.currentPage == 3)
        await vm.openReadingLocation(ProjectReadingLocation(paperID: UUID().uuidString, attachmentID: mainID, pageIndex: 2))
        #expect(vm.errorMessage != nil && vm.attachment?.id == supplementID && vm.currentPage == 3)
    }

    @Test func unreadableNoteDoesNotHideFilesOrPreventProjectChat() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let now = Date()
        let attachmentID = UUID().uuidString
        let paper = Paper(id: UUID().uuidString, title: "Main", authors: [], year: nil,
                          venue: nil, doi: nil, abstract: nil, tags: [], mainAttachmentID: attachmentID,
                          createdAt: now, updatedAt: now)
        try await f.papers.insert(paper)
        let file = Attachment(id: attachmentID, paperID: paper.id, fileName: "study.pdf", fileType: .pdf,
                              role: .paper, relativePath: "test/study.pdf", fileSize: 1, checksum: nil, createdAt: now)
        try await f.attachments.insert(file)
        let repo = SQLiteProjectRepository(database: f.db)
        let project = try await CreateProjectUseCase(projectRepository: repo)
            .execute(name: "Study", description: nil, mainPaperID: paper.id)
        let note = ProjectNote(id: UUID().uuidString, projectID: project.id, relativePath: "test/corrupt.md",
                               createdAt: now, updatedAt: now)
        _ = try f.storage.saveData(Data([0xff, 0x80, 0xff]), relativePath: note.relativePath)
        try await SQLiteProjectNoteRepository(database: f.db).upsert(note)
        let app = try AppContainer.makeLive(storage: f.storage)
        defer { app.shutdown() }
        let vm = ProjectDetailViewModel(projectID: project.id, container: app)
        await vm.load()
        #expect(vm.project?.id == project.id)
        #expect(!vm.hasLoadedNote && vm.errorMessage?.contains("项目笔记") == true)
        #expect(vm.workspaceFiles.map(\.id) == [attachmentID])
        #expect(vm.chatSession?.projectID == project.id)
        let didSave = await vm.saveNote(overrideContent: "")
        #expect(!didSave)
        await vm.loadNoteIfNeeded()
        #expect(!vm.hasLoadedNote)
        _ = try f.storage.saveData(Data("Recovered".utf8), relativePath: note.relativePath)
        await vm.loadNoteIfNeeded()
        #expect(vm.hasLoadedNote && vm.noteContent == "Recovered")
        do {
            _ = try await ResolveReaderProjectContextUseCase(projectRepository: repo)
                .execute(paperID: UUID().uuidString, requestedProjectID: project.id)
            Issue.record("A paper outside this project cannot inherit its chat context")
        } catch AppError.notFound { }
    }

    @Test func explicitAllPapersDropDoesNotInheritSelection() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let folder = try await CreateFolderUseCase(folderRepository: f.folders).execute(name: "Reading", parentFolderID: nil)
        let vm = f.library()
        await vm.selectFolder(folder.id)
        let first = try f.storage.saveData(Data("%PDF-1.4\n%review-A".utf8), relativePath: "first.pdf")
        let second = try f.storage.saveData(Data("%PDF-1.4\n%review-B".utf8), relativePath: "second.pdf")
        await vm.importPDFs(from: [first])
        let initial = try await f.folders.paperIDs(folderID: folder.id)
        #expect(initial.count == 1)
        await vm.importPDFs(from: [second], targetFolderID: nil)
        let final = try await f.folders.paperIDs(folderID: folder.id)
        let all = try await f.papers.list()
        #expect(final == initial)
        #expect(all.count == 2)
        let third = try f.storage.saveData(Data("%PDF-1.4\n%review-C".utf8), relativePath: "third.pdf")
        await vm.importPDFs(from: [third], targetFolderID: UUID().uuidString)
        let afterFailedDrop = try await f.papers.list()
        #expect(afterFailedDrop.count == 2 && vm.errorMessage?.contains("文件夹") == true)
    }

    @Test func modelsDoNotReuseCredentialsAcrossEndpoints() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let save = SaveModelProfileUseCase(repository: f.profiles, keychainService: f.keys)
        let a = try await save.execute(existingID: nil, providerKind: .openAI, baseURL: "https://one.invalid/v1",
                                       modelName: "a", apiKey: UUID().uuidString)
        let renamed = try await save.execute(existingID: a.id, providerKind: .openAI, baseURL: "https://ONE.invalid/v1/",
                                             modelName: "b", apiKey: nil)
        #expect(a.apiKeyRef != nil && a.apiKeyRef == renamed.apiKeyRef)
        for (kind, url) in [(LLMProviderKind.openAI, "https://two.invalid/v1"), (.deepSeek, "https://one.invalid/v1")] {
            do {
                _ = try await save.execute(existingID: a.id, providerKind: kind, baseURL: url, modelName: "b", apiKey: "")
                Issue.record("A changed provider or server must require its own credential.")
            } catch AppError.validation { }
        }
        let local = try await save.execute(existingID: a.id, providerKind: .localOpenAI,
                                            baseURL: nil, modelName: "local", apiKey: nil)
        #expect(local.apiKeyRef == nil)
    }

    @Test func failedModelAndEmbeddingWritesPreserveTheWorkingConfiguration() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let save = SaveModelProfileUseCase(repository: f.profiles, keychainService: f.keys)
        let first = try await save.execute(existingID: nil, providerKind: .openAI, baseURL: nil,
                                           modelName: "stable", apiKey: UUID().uuidString)
        try f.db.execute("""
            CREATE TEMP TRIGGER fail_profile BEFORE INSERT ON model_profiles
            WHEN NEW.model_name = 'replacement'
            BEGIN SELECT RAISE(ABORT, 'simulated failed model save'); END;
            """)
        do {
            _ = try await save.execute(existingID: nil, providerKind: .openAI, baseURL: nil, modelName: "replacement",
                                       apiKey: UUID().uuidString, isDefault: true)
            Issue.record("Saving the new default should have failed")
        } catch { }
        let defaults = try await f.profiles.list().filter(\.isDefault)
        #expect(defaults.map(\.id) == [first.id])
        let embeddings = SQLiteEmbeddingSettingsRepository(database: f.db)
        let store = SaveEmbeddingSettingsUseCase(repository: embeddings, keychainService: f.keys)
        let key = UUID().uuidString
        let config = try await store.execute(settings: .init(providerKind: .openAICompatible, baseURL: "https://one.invalid"),
                                             apiKey: key)
        let ref = try #require(config.apiKeyRef)
        try f.db.execute("""
            CREATE TEMP TRIGGER fail_embedding BEFORE INSERT ON embedding_settings
            BEGIN SELECT RAISE(ABORT, 'simulated failed embedding save'); END;
            """)
        for clear in [false, true] {
            do {
                _ = try await store.execute(settings: config, apiKey: clear ? nil : UUID().uuidString, clearAPIKey: clear)
                Issue.record("The embedding save should have failed")
            } catch { }
            let preserved = try f.keys.readSecret(service: KeychainConstants.embeddingService, account: ref) == key
            #expect(preserved)
        }
    }

    @Test func aLateModelListCannotChangeANewEditor() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let discovery = Discovery()
        let save = SaveModelProfileUseCase(repository: f.profiles, keychainService: f.keys)
        let saved = try await save.execute(existingID: nil, providerKind: .localOpenAI,
                                           baseURL: "https://old.invalid", modelName: "old", apiKey: UUID().uuidString)
        let vm = ModelSettingsViewModel(
            loadModelProfilesUseCase: .init(repository: f.profiles, keychainService: f.keys),
            saveModelProfileUseCase: save,
            deleteModelProfileUseCase: .init(repository: f.profiles, keychainService: f.keys),
            testModelConnectionUseCase: .init(discoveryService: discovery),
            listRemoteModelsUseCase: .init(discoveryService: discovery)
        )
        await vm.load()
        vm.edit(profileID: saved.id)
        vm.modelName = "updated"
        await vm.testConnection()
        #expect(vm.connectionTestMessage != nil)
        vm.baseURL = "https://another.invalid"
        #expect(vm.connectionTestMessage == nil)
        await vm.testConnection()
        let request = Task { await vm.fetchRemoteModels() }
        for _ in 0..<100 {
            if await discovery.isWaiting { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let didStart = await discovery.isWaiting
        try #require(didStart)
        vm.dismissEditor()
        vm.startNewProfile()
        await discovery.finish()
        await request.value
        let sent = await discovery.sentStoredValue
        #expect(sent == [true, false, false])
        #expect(vm.modelName.isEmpty && vm.fetchedModels.isEmpty && !vm.isFetchingModels)
    }

    @Test func translationPreviewAndProfileImportRespectTheSelectedServer() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let app = try AppContainer.makeLive(storage: f.storage)
        defer { app.shutdown() }
        let discovery = Discovery()
        let vm = TranslationSettingsViewModel(
            loadTranslationSettingsUseCase: app.loadTranslationSettingsUseCase,
            saveTranslationSettingsUseCase: app.saveTranslationSettingsUseCase,
            loadEngineStatusUseCase: app.loadPDFTranslationEngineStatusUseCase,
            prepareEngineUseCase: app.preparePDFTranslationEngineUseCase,
            importLLMConfigUseCase: app.importTranslationLLMConfigUseCase,
            testModelConnectionUseCase: .init(discoveryService: discovery)
        )
        vm.serviceKind = .llm
        vm.updateLLMProviderKind(.localOpenAI)
        vm.llmBaseURL = "https://one.invalid"
        vm.llmModelName = "one"
        vm.llmAPIKey = UUID().uuidString
        vm.microsoftAPIKey = UUID().uuidString
        await vm.save()
        vm.llmModelName = "two"
        #expect(vm.hasStoredAPIKey)
        await vm.testConnection()
        vm.llmBaseURL = "https://two.invalid"
        #expect(!vm.hasStoredAPIKey && vm.connectionTestMessage == nil)
        await vm.testConnection()
        let sent = await discovery.sentStoredValue
        #expect(sent == [true, false])
        vm.clearMicrosoftAPIKey()
        vm.microsoftAPIKey = UUID().uuidString
        #expect(!vm.pendingClearMicrosoftAPIKey && vm.statusMessage?.contains("清除") != true)
        let local = try await SaveModelProfileUseCase(repository: f.profiles, keychainService: f.keys)
            .execute(existingID: nil, providerKind: .localOpenAI, baseURL: nil, modelName: "local", apiKey: nil)
        await vm.applyModelProfile(local)
        let saved = try await app.loadTranslationSettingsUseCase.execute()
        #expect(saved.llmBaseURL == nil && saved.llmAPIKeyRef == nil && saved.llmModelName == local.modelName)
    }

    @Test func translationAndEmbeddingRespectServerChanges() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let translations = SaveTranslationSettingsUseCase(
            repository: SQLiteTranslationSettingsRepository(database: f.db), keychainService: f.keys
        )
        let first = try await translations.execute(
            serviceKind: .llm, targetLanguage: "zh-Hans", microsoftEndpointURL: "https://one.invalid",
            microsoftAPIKey: UUID().uuidString, llmProviderKind: .localOpenAI, llmBaseURL: "https://one.invalid",
            llmModelName: "a", llmAPIKey: UUID().uuidString
        )
        let second = try await translations.execute(serviceKind: .llm, targetLanguage: "zh-Hans", llmModelName: "b")
        #expect(first.llmAPIKeyRef == second.llmAPIKeyRef && first.microsoftAPIKeyRef == second.microsoftAPIKeyRef)
        let switched = try await translations.execute(
            serviceKind: .llm, targetLanguage: "zh-Hans", microsoftEndpointURL: "https://two.invalid",
            llmProviderKind: .localOpenAI, llmBaseURL: "https://two.invalid", llmModelName: "b"
        )
        #expect(switched.llmAPIKeyRef == nil && switched.microsoftAPIKeyRef == nil)
        let embeddings = SQLiteEmbeddingSettingsRepository(database: f.db)
        let save = SaveEmbeddingSettingsUseCase(repository: embeddings, keychainService: f.keys)
        var previous = try await save.execute(settings: .init(providerKind: .openAICompatible, baseURL: "https://one.invalid"),
                                              apiKey: UUID().uuidString)
        #expect(previous.apiKeyRef != nil)
        previous.baseURL = "https://two.invalid"
        let newSettings = try await save.execute(settings: previous, apiKey: nil)
        #expect(newSettings.apiKeyRef == nil)
        let reloaded = try await LoadEmbeddingSettingsUseCase(repository: embeddings, keychainService: f.keys).execute()
        #expect(!reloaded.hasSavedAPIKey)
    }
}
#endif
