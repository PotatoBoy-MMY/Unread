//
//  AppContainer.swift
//  PaperReaderCore
//
//  作用：应用容器，负责整合并统一进行依赖注入（DI），管理所有 Repository、Service 和 UseCase 的生命周期与初始化。
//  运行：在应用启动时通过 AppBootstrap 调用 makeLive() 进行全局实例化，注入到各个 View 和 ViewModel。
//  输入：通过本地 SQLite 数据库、网络客户端、文件系统等进行底层配置。
//  输出：暴露各个功能模块的 UseCase 供 Presentation 层使用。
//  注意事项：由于有些服务依赖异步初始化（如 MCP 服务），在 makeLive() 中将以异步 Task 启动；语音及 MCP 失败时需优雅降级。
//

import Foundation
import SwiftUI

@MainActor
public final class AppContainer {
    public let runtimeConfiguration: AppRuntimeConfiguration
    public let themeManager: ThemeManager
    let importPaperUseCase: ImportPaperUseCase
    let importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase
    let listPapersUseCase: ListPapersUseCase
    let listPaperItemsUseCase: ListPaperItemsUseCase
    let resolveAttachmentFileUseCase: ResolveAttachmentFileUseCase
    let loadPaperForReadingUseCase: LoadPaperForReadingUseCase
    let saveReaderStateUseCase: SaveReaderStateUseCase
    let readingTimeTracker: ReadingTimeTracker
    let loadChatUseCase: LoadChatUseCase
    let createChatSessionUseCase: CreateChatSessionUseCase
    let saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase
    let sendChatMessageUseCase: SendChatMessageUseCase
    let listChatSessionsUseCase: ListChatSessionsUseCase
    let switchChatSessionUseCase: SwitchChatSessionUseCase
    let renameChatSessionUseCase: RenameChatSessionUseCase
    let generateChatSessionTitleUseCase: GenerateChatSessionTitleUseCase
    let deleteChatSessionUseCase: DeleteChatSessionUseCase
    let listProjectsUseCase: ListProjectsUseCase
    let createProjectUseCase: CreateProjectUseCase
    let updateProjectUseCase: UpdateProjectUseCase
    let deleteProjectUseCase: DeleteProjectUseCase
    let loadProjectDetailUseCase: LoadProjectDetailUseCase
    let addPaperToProjectUseCase: AddPaperToProjectUseCase
    let addPapersToProjectUseCase: AddPapersToProjectUseCase
    let setProjectMainPaperUseCase: SetProjectMainPaperUseCase
    let reorderProjectPapersUseCase: ReorderProjectPapersUseCase
    let removePaperFromProjectUseCase: RemovePaperFromProjectUseCase
    let resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase
    let loadProjectNoteUseCase: LoadProjectNoteUseCase
    let saveProjectNoteUseCase: SaveProjectNoteUseCase
    let buildProjectContextUseCase: BuildProjectContextUseCase
    let listProjectSourceIndexStatusUseCase: ListProjectSourceIndexStatusUseCase
    let setProjectSourceExclusionUseCase: SetProjectSourceExclusionUseCase
    let warmPaperTextIndexUseCase: WarmPaperTextIndexUseCase
    let rebuildPaperTextIndexUseCase: RebuildPaperTextIndexUseCase
    let warmProjectTextIndexesUseCase: WarmProjectTextIndexesUseCase
    let loadModelProfilesUseCase: LoadModelProfilesUseCase
    let saveModelProfileUseCase: SaveModelProfileUseCase
    let setDefaultModelProfileUseCase: SetDefaultModelProfileUseCase
    let deleteModelProfileUseCase: DeleteModelProfileUseCase
    let loadChatPreferencesUseCase: LoadChatPreferencesUseCase
    let saveChatPreferencesUseCase: SaveChatPreferencesUseCase
    let testModelConnectionUseCase: TestModelConnectionUseCase
    let listRemoteModelsUseCase: ListRemoteModelsUseCase
    let loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase
    let saveTranslationSettingsUseCase: SaveTranslationSettingsUseCase
    let testMicrosoftTranslationUseCase: TestMicrosoftTranslationUseCase
    let testGoogleTranslationUseCase: TestGoogleTranslationUseCase
    let translateSelectionUseCase: TranslateSelectionUseCase
    let translatePaperFullTextUseCase: TranslatePaperFullTextUseCase
    let loadPDFTranslationEngineStatusUseCase: LoadPDFTranslationEngineStatusUseCase
    let preparePDFTranslationEngineUseCase: PreparePDFTranslationEngineUseCase
    let importTranslationLLMConfigUseCase: ImportTranslationLLMConfigUseCase
    let renamePaperUseCase: RenamePaperUseCase
    let deletePaperUseCase: DeletePaperUseCase
    let deleteSupplementaryAttachmentUseCase: DeleteSupplementaryAttachmentUseCase
    let updatePaperMetadataUseCase: UpdatePaperMetadataUseCase
    let updatePaperReadingStatusUseCase: UpdatePaperReadingStatusUseCase
    let enrichPaperMetadataUseCase: EnrichPaperMetadataUseCase
    let importPaperFromIdentifierUseCase: ImportPaperFromIdentifierUseCase
    let exportLibraryUseCase: ExportLibraryUseCase
    let searchLibraryUseCase: SearchLibraryUseCase
    let listPaperAnnotationsUseCase: ListPaperAnnotationsUseCase
    let createPaperAnnotationUseCase: CreatePaperAnnotationUseCase
    let updatePaperAnnotationUseCase: UpdatePaperAnnotationUseCase
    let deletePaperAnnotationUseCase: DeletePaperAnnotationUseCase
    let formatAnnotationsAsMarkdownUseCase: FormatAnnotationsAsMarkdownUseCase
    let loadPaperSectionsUseCase: LoadPaperSectionsUseCase
    let resolvePDFReferencePreviewUseCase: ResolvePDFReferencePreviewUseCase
    let createPaperNoteUseCase: CreatePaperNoteUseCase
    let listPaperNotesUseCase: ListPaperNotesUseCase
    let updatePaperNoteUseCase: UpdatePaperNoteUseCase
    let deletePaperNoteUseCase: DeletePaperNoteUseCase
    let loadPaperNoteContentUseCase: LoadPaperNoteContentUseCase
    let generatePaperNoteWithSkillUseCase: GeneratePaperNoteWithSkillUseCase
    let createFolderUseCase: CreateFolderUseCase
    let renameFolderUseCase: RenameFolderUseCase
    let deleteFolderUseCase: DeleteFolderUseCase
    let listFoldersUseCase: ListFoldersUseCase
    let movePaperToFolderUseCase: MovePaperToFolderUseCase
    let removePaperFromFolderUseCase: RemovePaperFromFolderUseCase
    let listPapersInFolderUseCase: ListPapersInFolderUseCase
    let loadEmbeddingSettingsUseCase: LoadEmbeddingSettingsUseCase
    let saveEmbeddingSettingsUseCase: SaveEmbeddingSettingsUseCase
    let testEmbeddingConnectionUseCase: TestEmbeddingConnectionUseCase
    let chatImageAttachmentUseCase: ChatImageAttachmentUseCase
    let visualContextProvider: VisualContextProvider
    let browserConnectorServer: LocalBrowserConnectorHTTPServer?

    // Agent & MCP
    let skillRepository: SkillRepository
    let mcpServerRepository: MCPServerRepository
    let mcpService: MCPService
    let listSkillsUseCase: ListSkillsUseCase
    let saveSkillUseCase: SaveSkillUseCase
    let deleteSkillUseCase: DeleteSkillUseCase
    let importSkillUseCase: ImportSkillUseCase
    let exportSkillsUseCase: ExportSkillsUseCase
    let listMCPServersUseCase: ListMCPServersUseCase
    let saveMCPServerUseCase: SaveMCPServerUseCase
    let deleteMCPServerUseCase: DeleteMCPServerUseCase
    let toggleMCPServerUseCase: ToggleMCPServerUseCase
    let reconnectMCPServerUseCase: ReconnectMCPServerUseCase
    let testMCPServerUseCase: TestMCPServerUseCase
    let importMCPServersUseCase: ImportMCPServersFromJSONUseCase
    let loadAgentToolsStatusUseCase: LoadAgentToolsStatusUseCase
    let checkForAppUpdateUseCase: CheckForAppUpdateUseCase
    let performAppUpdateUseCase: PerformAppUpdateUseCase
    let pdfTranslationEngineManager: PDFTranslationEngineManager
    private var beforeTerminateFlushHandlers: [UUID: @MainActor @Sendable () async -> Void] = [:]

    private init(
        runtimeConfiguration: AppRuntimeConfiguration,
        themeManager: ThemeManager,
        importPaperUseCase: ImportPaperUseCase,
        importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase,
        listPapersUseCase: ListPapersUseCase,
        listPaperItemsUseCase: ListPaperItemsUseCase,
        resolveAttachmentFileUseCase: ResolveAttachmentFileUseCase,
        loadPaperForReadingUseCase: LoadPaperForReadingUseCase,
        saveReaderStateUseCase: SaveReaderStateUseCase,
        recordReadingTimeUseCase: RecordReadingTimeUseCase,
        loadChatUseCase: LoadChatUseCase,
        createChatSessionUseCase: CreateChatSessionUseCase,
        saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase,
        sendChatMessageUseCase: SendChatMessageUseCase,
        listChatSessionsUseCase: ListChatSessionsUseCase,
        switchChatSessionUseCase: SwitchChatSessionUseCase,
        renameChatSessionUseCase: RenameChatSessionUseCase,
        generateChatSessionTitleUseCase: GenerateChatSessionTitleUseCase,
        deleteChatSessionUseCase: DeleteChatSessionUseCase,
        listProjectsUseCase: ListProjectsUseCase,
        createProjectUseCase: CreateProjectUseCase,
        updateProjectUseCase: UpdateProjectUseCase,
        deleteProjectUseCase: DeleteProjectUseCase,
        loadProjectDetailUseCase: LoadProjectDetailUseCase,
        addPaperToProjectUseCase: AddPaperToProjectUseCase,
        addPapersToProjectUseCase: AddPapersToProjectUseCase,
        setProjectMainPaperUseCase: SetProjectMainPaperUseCase,
        reorderProjectPapersUseCase: ReorderProjectPapersUseCase,
        removePaperFromProjectUseCase: RemovePaperFromProjectUseCase,
        resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase,
        loadProjectNoteUseCase: LoadProjectNoteUseCase,
        saveProjectNoteUseCase: SaveProjectNoteUseCase,
        buildProjectContextUseCase: BuildProjectContextUseCase,
        listProjectSourceIndexStatusUseCase: ListProjectSourceIndexStatusUseCase,
        setProjectSourceExclusionUseCase: SetProjectSourceExclusionUseCase,
        warmPaperTextIndexUseCase: WarmPaperTextIndexUseCase,
        rebuildPaperTextIndexUseCase: RebuildPaperTextIndexUseCase,
        warmProjectTextIndexesUseCase: WarmProjectTextIndexesUseCase,
        loadModelProfilesUseCase: LoadModelProfilesUseCase,
        saveModelProfileUseCase: SaveModelProfileUseCase,
        setDefaultModelProfileUseCase: SetDefaultModelProfileUseCase,
        deleteModelProfileUseCase: DeleteModelProfileUseCase,
        loadChatPreferencesUseCase: LoadChatPreferencesUseCase,
        saveChatPreferencesUseCase: SaveChatPreferencesUseCase,
        testModelConnectionUseCase: TestModelConnectionUseCase,
        listRemoteModelsUseCase: ListRemoteModelsUseCase,
        loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase,
        saveTranslationSettingsUseCase: SaveTranslationSettingsUseCase,
        testMicrosoftTranslationUseCase: TestMicrosoftTranslationUseCase,
        testGoogleTranslationUseCase: TestGoogleTranslationUseCase,
        translateSelectionUseCase: TranslateSelectionUseCase,
        translatePaperFullTextUseCase: TranslatePaperFullTextUseCase,
        loadPDFTranslationEngineStatusUseCase: LoadPDFTranslationEngineStatusUseCase,
        preparePDFTranslationEngineUseCase: PreparePDFTranslationEngineUseCase,
        importTranslationLLMConfigUseCase: ImportTranslationLLMConfigUseCase,
        renamePaperUseCase: RenamePaperUseCase,
        deletePaperUseCase: DeletePaperUseCase,
        deleteSupplementaryAttachmentUseCase: DeleteSupplementaryAttachmentUseCase,
        updatePaperMetadataUseCase: UpdatePaperMetadataUseCase,
        updatePaperReadingStatusUseCase: UpdatePaperReadingStatusUseCase,
        enrichPaperMetadataUseCase: EnrichPaperMetadataUseCase,
        importPaperFromIdentifierUseCase: ImportPaperFromIdentifierUseCase,
        exportLibraryUseCase: ExportLibraryUseCase,
        searchLibraryUseCase: SearchLibraryUseCase,
        listPaperAnnotationsUseCase: ListPaperAnnotationsUseCase,
        createPaperAnnotationUseCase: CreatePaperAnnotationUseCase,
        updatePaperAnnotationUseCase: UpdatePaperAnnotationUseCase,
        deletePaperAnnotationUseCase: DeletePaperAnnotationUseCase,
        formatAnnotationsAsMarkdownUseCase: FormatAnnotationsAsMarkdownUseCase,
        loadPaperSectionsUseCase: LoadPaperSectionsUseCase,
        resolvePDFReferencePreviewUseCase: ResolvePDFReferencePreviewUseCase,
        createPaperNoteUseCase: CreatePaperNoteUseCase,
        listPaperNotesUseCase: ListPaperNotesUseCase,
        updatePaperNoteUseCase: UpdatePaperNoteUseCase,
        deletePaperNoteUseCase: DeletePaperNoteUseCase,
        loadPaperNoteContentUseCase: LoadPaperNoteContentUseCase,
        generatePaperNoteWithSkillUseCase: GeneratePaperNoteWithSkillUseCase,
        createFolderUseCase: CreateFolderUseCase,
        renameFolderUseCase: RenameFolderUseCase,
        deleteFolderUseCase: DeleteFolderUseCase,
        listFoldersUseCase: ListFoldersUseCase,
        movePaperToFolderUseCase: MovePaperToFolderUseCase,
        removePaperFromFolderUseCase: RemovePaperFromFolderUseCase,
        listPapersInFolderUseCase: ListPapersInFolderUseCase,
        loadEmbeddingSettingsUseCase: LoadEmbeddingSettingsUseCase,
        saveEmbeddingSettingsUseCase: SaveEmbeddingSettingsUseCase,
        testEmbeddingConnectionUseCase: TestEmbeddingConnectionUseCase,
        chatImageAttachmentUseCase: ChatImageAttachmentUseCase,
        visualContextProvider: VisualContextProvider,
        browserConnectorServer: LocalBrowserConnectorHTTPServer? = nil,
        // Agent & MCP
        skillRepository: SkillRepository,
        mcpServerRepository: MCPServerRepository,
        mcpService: MCPService,
        listSkillsUseCase: ListSkillsUseCase,
        saveSkillUseCase: SaveSkillUseCase,
        deleteSkillUseCase: DeleteSkillUseCase,
        importSkillUseCase: ImportSkillUseCase,
        exportSkillsUseCase: ExportSkillsUseCase,
        listMCPServersUseCase: ListMCPServersUseCase,
        saveMCPServerUseCase: SaveMCPServerUseCase,
        deleteMCPServerUseCase: DeleteMCPServerUseCase,
        toggleMCPServerUseCase: ToggleMCPServerUseCase,
        reconnectMCPServerUseCase: ReconnectMCPServerUseCase,
        testMCPServerUseCase: TestMCPServerUseCase,
        importMCPServersUseCase: ImportMCPServersFromJSONUseCase,
        loadAgentToolsStatusUseCase: LoadAgentToolsStatusUseCase,
        checkForAppUpdateUseCase: CheckForAppUpdateUseCase,
        performAppUpdateUseCase: PerformAppUpdateUseCase,
        pdfTranslationEngineManager: PDFTranslationEngineManager
    ) {
        self.runtimeConfiguration = runtimeConfiguration
        self.themeManager = themeManager
        self.importPaperUseCase = importPaperUseCase
        self.importSupplementaryAttachmentUseCase = importSupplementaryAttachmentUseCase
        self.listPapersUseCase = listPapersUseCase
        self.listPaperItemsUseCase = listPaperItemsUseCase
        self.resolveAttachmentFileUseCase = resolveAttachmentFileUseCase
        self.loadPaperForReadingUseCase = loadPaperForReadingUseCase
        self.saveReaderStateUseCase = saveReaderStateUseCase
        self.readingTimeTracker = ReadingTimeTracker(recorder: recordReadingTimeUseCase)
        self.loadChatUseCase = loadChatUseCase
        self.createChatSessionUseCase = createChatSessionUseCase
        self.saveChatSessionConfigurationUseCase = saveChatSessionConfigurationUseCase
        self.sendChatMessageUseCase = sendChatMessageUseCase
        self.listChatSessionsUseCase = listChatSessionsUseCase
        self.switchChatSessionUseCase = switchChatSessionUseCase
        self.renameChatSessionUseCase = renameChatSessionUseCase
        self.generateChatSessionTitleUseCase = generateChatSessionTitleUseCase
        self.deleteChatSessionUseCase = deleteChatSessionUseCase
        self.listProjectsUseCase = listProjectsUseCase
        self.createProjectUseCase = createProjectUseCase
        self.updateProjectUseCase = updateProjectUseCase
        self.deleteProjectUseCase = deleteProjectUseCase
        self.loadProjectDetailUseCase = loadProjectDetailUseCase
        self.addPaperToProjectUseCase = addPaperToProjectUseCase
        self.addPapersToProjectUseCase = addPapersToProjectUseCase
        self.setProjectMainPaperUseCase = setProjectMainPaperUseCase
        self.reorderProjectPapersUseCase = reorderProjectPapersUseCase
        self.removePaperFromProjectUseCase = removePaperFromProjectUseCase
        self.resolveReaderProjectContextUseCase = resolveReaderProjectContextUseCase
        self.loadProjectNoteUseCase = loadProjectNoteUseCase
        self.saveProjectNoteUseCase = saveProjectNoteUseCase
        self.buildProjectContextUseCase = buildProjectContextUseCase
        self.listProjectSourceIndexStatusUseCase = listProjectSourceIndexStatusUseCase
        self.setProjectSourceExclusionUseCase = setProjectSourceExclusionUseCase
        self.warmPaperTextIndexUseCase = warmPaperTextIndexUseCase
        self.rebuildPaperTextIndexUseCase = rebuildPaperTextIndexUseCase
        self.warmProjectTextIndexesUseCase = warmProjectTextIndexesUseCase
        self.loadModelProfilesUseCase = loadModelProfilesUseCase
        self.saveModelProfileUseCase = saveModelProfileUseCase
        self.setDefaultModelProfileUseCase = setDefaultModelProfileUseCase
        self.deleteModelProfileUseCase = deleteModelProfileUseCase
        self.loadChatPreferencesUseCase = loadChatPreferencesUseCase
        self.saveChatPreferencesUseCase = saveChatPreferencesUseCase
        self.testModelConnectionUseCase = testModelConnectionUseCase
        self.listRemoteModelsUseCase = listRemoteModelsUseCase
        self.loadTranslationSettingsUseCase = loadTranslationSettingsUseCase
        self.saveTranslationSettingsUseCase = saveTranslationSettingsUseCase
        self.testMicrosoftTranslationUseCase = testMicrosoftTranslationUseCase
        self.testGoogleTranslationUseCase = testGoogleTranslationUseCase
        self.translateSelectionUseCase = translateSelectionUseCase
        self.translatePaperFullTextUseCase = translatePaperFullTextUseCase
        self.loadPDFTranslationEngineStatusUseCase = loadPDFTranslationEngineStatusUseCase
        self.preparePDFTranslationEngineUseCase = preparePDFTranslationEngineUseCase
        self.importTranslationLLMConfigUseCase = importTranslationLLMConfigUseCase
        self.renamePaperUseCase = renamePaperUseCase
        self.deletePaperUseCase = deletePaperUseCase
        self.deleteSupplementaryAttachmentUseCase = deleteSupplementaryAttachmentUseCase
        self.updatePaperMetadataUseCase = updatePaperMetadataUseCase
        self.updatePaperReadingStatusUseCase = updatePaperReadingStatusUseCase
        self.enrichPaperMetadataUseCase = enrichPaperMetadataUseCase
        self.importPaperFromIdentifierUseCase = importPaperFromIdentifierUseCase
        self.exportLibraryUseCase = exportLibraryUseCase
        self.searchLibraryUseCase = searchLibraryUseCase
        self.listPaperAnnotationsUseCase = listPaperAnnotationsUseCase
        self.createPaperAnnotationUseCase = createPaperAnnotationUseCase
        self.updatePaperAnnotationUseCase = updatePaperAnnotationUseCase
        self.deletePaperAnnotationUseCase = deletePaperAnnotationUseCase
        self.formatAnnotationsAsMarkdownUseCase = formatAnnotationsAsMarkdownUseCase
        self.loadPaperSectionsUseCase = loadPaperSectionsUseCase
        self.resolvePDFReferencePreviewUseCase = resolvePDFReferencePreviewUseCase
        self.createPaperNoteUseCase = createPaperNoteUseCase
        self.listPaperNotesUseCase = listPaperNotesUseCase
        self.updatePaperNoteUseCase = updatePaperNoteUseCase
        self.deletePaperNoteUseCase = deletePaperNoteUseCase
        self.loadPaperNoteContentUseCase = loadPaperNoteContentUseCase
        self.generatePaperNoteWithSkillUseCase = generatePaperNoteWithSkillUseCase
        self.createFolderUseCase = createFolderUseCase
        self.renameFolderUseCase = renameFolderUseCase
        self.deleteFolderUseCase = deleteFolderUseCase
        self.listFoldersUseCase = listFoldersUseCase
        self.movePaperToFolderUseCase = movePaperToFolderUseCase
        self.removePaperFromFolderUseCase = removePaperFromFolderUseCase
        self.listPapersInFolderUseCase = listPapersInFolderUseCase
        self.loadEmbeddingSettingsUseCase = loadEmbeddingSettingsUseCase
        self.saveEmbeddingSettingsUseCase = saveEmbeddingSettingsUseCase
        self.testEmbeddingConnectionUseCase = testEmbeddingConnectionUseCase
        self.chatImageAttachmentUseCase = chatImageAttachmentUseCase
        self.visualContextProvider = visualContextProvider
        self.browserConnectorServer = browserConnectorServer
        // Agent & MCP
        self.skillRepository = skillRepository
        self.mcpServerRepository = mcpServerRepository
        self.mcpService = mcpService
        self.listSkillsUseCase = listSkillsUseCase
        self.saveSkillUseCase = saveSkillUseCase
        self.deleteSkillUseCase = deleteSkillUseCase
        self.importSkillUseCase = importSkillUseCase
        self.exportSkillsUseCase = exportSkillsUseCase
        self.listMCPServersUseCase = listMCPServersUseCase
        self.saveMCPServerUseCase = saveMCPServerUseCase
        self.deleteMCPServerUseCase = deleteMCPServerUseCase
        self.toggleMCPServerUseCase = toggleMCPServerUseCase
        self.reconnectMCPServerUseCase = reconnectMCPServerUseCase
        self.testMCPServerUseCase = testMCPServerUseCase
        self.importMCPServersUseCase = importMCPServersUseCase
        self.loadAgentToolsStatusUseCase = loadAgentToolsStatusUseCase
        self.checkForAppUpdateUseCase = checkForAppUpdateUseCase
        self.performAppUpdateUseCase = performAppUpdateUseCase
        self.pdfTranslationEngineManager = pdfTranslationEngineManager
    }

    public static func makeLive() throws -> AppContainer {
        try makeLive(storage: LocalFileStorageService.applicationSupport(), connectServices: true)
    }

    /// 让冒烟测试使用独立文库，验证迁移时不接触用户数据或本机的模型配置。
    package static func makeLive(storage: LocalFileStorageService, connectServices: Bool = false) throws -> AppContainer {
        let databaseURL = storage.baseURL.appendingPathComponent("paperreader.sqlite", isDirectory: false)
        let database = try SQLiteDatabase(url: databaseURL)

        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let readerStateRepository = SQLiteReaderStateRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let chatMemoryRepository = SQLiteChatMemoryRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let projectSourcePreferenceRepository = SQLiteProjectSourcePreferenceRepository(database: database)
        let paperTextIndexRepository = SQLitePaperTextIndexRepository(database: database)
        let translationSettingsRepository = SQLiteTranslationSettingsRepository(database: database)
        let paperNoteRepository = SQLitePaperNoteRepository(database: database)
        let paperNoteStorage = LocalPaperNoteStorage(fileStorageService: storage)
        let folderRepository = SQLiteFolderRepository(database: database)
        let paperAnnotationRepository = SQLitePaperAnnotationRepository(database: database)
        let embeddingSettingsRepository = SQLiteEmbeddingSettingsRepository(database: database)
        let keychainService = try LocalFileKeychainService(fileStorageService: storage)
        let modelProfileRepository = SQLiteModelProfileRepository(database: database)
        let chatPreferencesRepository = SQLiteChatPreferencesRepository(database: database)
        let textExtractionService = PDFKitTextExtractionService()
        let pageTextExtractionService = PDFKitPageTextExtractionService()
        let sourceTextExtractionService = DefaultTextExtractionService(
            pdfTextExtractionService: textExtractionService,
            pdfPageTextExtractionService: pageTextExtractionService
        )
        let metadataExtractionService = PDFKitPaperMetadataExtractionService()
        let projectNoteStorage = LocalProjectNoteStorage(fileStorageService: storage)
        let buildProjectContextUseCase = BuildProjectContextUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtractionService,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: projectNoteStorage,
            sourcePreferenceRepository: projectSourcePreferenceRepository
        )
        let ensurePaperTextIndexUseCase = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtractionService,
            pageTextExtractionService: pageTextExtractionService,
            sourceTextExtractionService: sourceTextExtractionService,
            indexRepository: paperTextIndexRepository
        )
        let textEmbeddingProvider = ConfigurableTextEmbeddingProvider(
            settingsRepository: embeddingSettingsRepository,
            keychainService: keychainService
        )
        let embeddingCache = InMemoryTextEmbeddingCache()
        let ensurePaperRAGIndexUseCase = EnsurePaperRAGIndexUseCase(
            ensureTextIndexUseCase: ensurePaperTextIndexUseCase,
            indexRepository: paperTextIndexRepository,
            embeddingProvider: textEmbeddingProvider
        )
        let retrievePaperTextChunksUseCase = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: paperTextIndexRepository,
            ensureIndexUseCase: ensurePaperTextIndexUseCase,
            ragIndexUseCase: ensurePaperRAGIndexUseCase,
            sourcePreferenceRepository: projectSourcePreferenceRepository,
            embeddingProvider: textEmbeddingProvider,
            embeddingCache: embeddingCache
        )
        let listProjectSourceIndexStatusUseCase = ListProjectSourceIndexStatusUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            indexRepository: paperTextIndexRepository,
            sourcePreferenceRepository: projectSourcePreferenceRepository,
            pageTextExtractionService: pageTextExtractionService,
            sourceTextExtractionService: sourceTextExtractionService
        )
        let setProjectSourceExclusionUseCase = SetProjectSourceExclusionUseCase(
            projectRepository: projectRepository,
            sourcePreferenceRepository: projectSourcePreferenceRepository
        )
        let visualContextProvider = DefaultVisualContextProvider(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let warmPaperTextIndexUseCase = WarmPaperTextIndexUseCase(
            paperRepository: paperRepository,
            ensureIndexUseCase: ensurePaperTextIndexUseCase,
            ragIndexUseCase: ensurePaperRAGIndexUseCase
        )
        let rebuildPaperTextIndexUseCase = RebuildPaperTextIndexUseCase(
            paperRepository: paperRepository,
            ensureIndexUseCase: ensurePaperTextIndexUseCase,
            ragIndexUseCase: ensurePaperRAGIndexUseCase
        )
        let warmProjectTextIndexesUseCase = WarmProjectTextIndexesUseCase(
            projectRepository: projectRepository,
            listStatusUseCase: listProjectSourceIndexStatusUseCase,
            warmIndexUseCase: warmPaperTextIndexUseCase
        )
        let scholarlyLookupService = DefaultScholarlyMetadataLookupService()
        let importPaperUseCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            metadataExtractionService: metadataExtractionService,
            warmIndexUseCase: warmPaperTextIndexUseCase,
            scholarlyMetadataLookupService: scholarlyLookupService,
            folderRepository: folderRepository
        )
        // Agent & MCP repositories
        let skillRepository = SQLiteSkillRepository(database: database)
        let mcpServerRepository = SQLiteMCPServerRepository(database: database)
        let mcpService = DefaultMCPService(serverRepository: mcpServerRepository, keychainService: keychainService)

        // 异步后台加载已配置的 MCP 服务器
        if connectServices {
            Task {
                do {
                    try await mcpService.reloadServers()
                } catch {
                    #if DEBUG
                    print("[AppContainer] 初始化 MCP 服务失败: \(error.localizedDescription)")
                    #endif
                }
            }
        }

        let contextBuilder = DefaultContextBuilder(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtractionService,
            buildProjectContextUseCase: buildProjectContextUseCase,
            retrievePaperTextChunksUseCase: retrievePaperTextChunksUseCase,
            modelProfileRepository: modelProfileRepository,
            chatPreferencesRepository: chatPreferencesRepository,
            chatMemoryRepository: chatMemoryRepository,
            sourcePreferenceRepository: projectSourcePreferenceRepository,
            skillRepository: skillRepository,
            paperAnnotationRepository: paperAnnotationRepository,
            sourceTextExtractionService: sourceTextExtractionService
        )
        let llmGateway = DefaultLLMGateway(
            modelProfileRepository: modelProfileRepository,
            keychainService: keychainService,
            chatPreferencesRepository: chatPreferencesRepository
        )
        let updateChatMemoryUseCase = UpdateChatMemoryUseCase(
            memoryRepository: chatMemoryRepository,
            llmGateway: llmGateway,
            modelProfileRepository: modelProfileRepository,
            chatPreferencesRepository: chatPreferencesRepository
        )
        let generateChatSessionTitleUseCase = GenerateChatSessionTitleUseCase(
            chatRepository: chatRepository,
            llmGateway: llmGateway,
            modelProfileRepository: modelProfileRepository,
            chatPreferencesRepository: chatPreferencesRepository
        )
        let llmToolExecutor = DefaultLLMToolExecutor(
            retrievePaperTextChunksUseCase: retrievePaperTextChunksUseCase,
            buildProjectContextUseCase: buildProjectContextUseCase,
            mcpService: mcpService,
            visualContextProvider: visualContextProvider,
            fileStorageService: storage,
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            paperTextIndexRepository: paperTextIndexRepository,
            pdfTextExtractionService: textExtractionService,
            paperAnnotationRepository: paperAnnotationRepository,
            paperNoteRepository: paperNoteRepository,
            paperNoteStorage: paperNoteStorage,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: projectNoteStorage,
            sourcePreferenceRepository: projectSourcePreferenceRepository
        )
        let googleTranslationProvider = GoogleTranslationProvider()
        let microsoftTranslationProvider = MicrosoftTranslationProvider(
            settingsRepository: translationSettingsRepository,
            keychainService: keychainService
        )
        let llmTranslationProvider = PreferredLLMTranslationProvider(
            settingsRepository: translationSettingsRepository,
            dedicatedProvider: LLMTranslationProvider(
                settingsRepository: translationSettingsRepository,
                keychainService: keychainService
            ),
            fallbackProvider: ModelProfileTranslationProvider(
                modelProfileRepository: modelProfileRepository,
                keychainService: keychainService,
                translationSettingsRepository: translationSettingsRepository,
                chatPreferencesRepository: chatPreferencesRepository
            )
        )
        let translationProvider = DefaultTranslationProvider(
            settingsRepository: translationSettingsRepository,
            googleProvider: googleTranslationProvider,
            microsoftProvider: microsoftTranslationProvider,
            llmProvider: llmTranslationProvider
        )
        let translateSelectionUseCase = TranslateSelectionUseCase(
            translationProvider: translationProvider
        )
        let importSupplementaryAttachmentUseCase = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            warmIndexUseCase: warmPaperTextIndexUseCase
        )
        let documentTranslationEngine = DefaultDocumentTranslationEngine(
            settingsRepository: translationSettingsRepository,
            googleEngine: GooglePerBlockDocumentTranslationEngine(provider: googleTranslationProvider),
            microsoftEngine: ProviderPerBlockDocumentTranslationEngine(
                provider: microsoftTranslationProvider,
                maxConcurrentRequests: 2
            ),
            llmEngine: LLMBatchDocumentTranslationEngine(
                settingsRepository: translationSettingsRepository,
                keychainService: keychainService,
                modelProfileRepository: modelProfileRepository,
                chatPreferencesRepository: chatPreferencesRepository
            )
        )
        let babeldocEngine = BabelDOCPDFTranslationEngine(
            settingsRepository: translationSettingsRepository,
            keychainService: keychainService,
            modelProfileRepository: modelProfileRepository,
            chatPreferencesRepository: chatPreferencesRepository
        )
        let translatePaperFullTextUseCase = TranslatePaperFullTextUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            layoutExtractionService: PDFKitLayoutExtractionService(),
            translationEngine: documentTranslationEngine,
            composer: DefaultTranslatedPDFComposer(),
            importSupplementaryAttachmentUseCase: importSupplementaryAttachmentUseCase,
            highFidelityEngine: babeldocEngine,
            workspace: SystemTranslationWorkspace(),
            translationSettingsRepository: translationSettingsRepository
        )
        let loadPDFTranslationEngineStatusUseCase = LoadPDFTranslationEngineStatusUseCase(engine: babeldocEngine)
        let preparePDFTranslationEngineUseCase = PreparePDFTranslationEngineUseCase(engine: babeldocEngine)
        let pdfTranslationEngineManager = PDFTranslationEngineManager(
            loadStatusUseCase: loadPDFTranslationEngineStatusUseCase,
            prepareUseCase: preparePDFTranslationEngineUseCase
        )
        let saveTranslationSettingsUseCase = SaveTranslationSettingsUseCase(
            repository: translationSettingsRepository,
            keychainService: keychainService
        )
        let importTranslationLLMConfigUseCase = ImportTranslationLLMConfigUseCase(
            modelProfileRepository: modelProfileRepository,
            keychainService: keychainService,
            saveTranslationSettingsUseCase: saveTranslationSettingsUseCase
        )
        let downloadService = URLSessionPaperAssetDownloadService()
        let listFoldersUseCase = ListFoldersUseCase(folderRepository: folderRepository)
        let reassignPaperFolderUseCase = ReassignPaperFolderUseCase(
            paperRepository: paperRepository,
            folderRepository: folderRepository
        )
        let browserConnectorImportUseCase = ImportPaperFromBrowserConnectorUseCase(
            downloadService: downloadService,
            importPaperUseCase: importPaperUseCase,
            folderRepository: folderRepository
        )
        let browserConnectorServer = LocalBrowserConnectorHTTPServer(
            port: LocalBrowserConnectorHTTPServer.loadSavedPort(),
            listFoldersHandler: {
                try await listFoldersUseCase.execute()
            },
            assignFolderHandler: { paperID, previousFolderID, targetFolderID in
                try await reassignPaperFolderUseCase.execute(
                    paperID: paperID,
                    previousFolderID: previousFolderID,
                    targetFolderID: targetFolderID
                )
                await MainActor.run {
                    NotificationCenter.default.post(name: .paperReaderLibraryDidChange, object: nil)
                }
            },
            importHandler: { capture in
                let paper = try await browserConnectorImportUseCase.execute(capture: capture)
                await MainActor.run {
                    NotificationCenter.default.post(name: .paperReaderLibraryDidChange, object: nil)
                }
                return paper
            }
        )
        if connectServices {
            do {
                try browserConnectorServer.start()
            } catch {
                #if DEBUG
                print("[AppContainer] 浏览器抓取服务启动失败: \(error.localizedDescription)")
                #endif
            }
        }
        let appUpdateFeedService = GitHubReleaseUpdateService()
        let appUpdateInstallService = MacOSAppUpdateInstallService()
        let checkForAppUpdateUseCase = CheckForAppUpdateUseCase(feedService: appUpdateFeedService)
        let performAppUpdateUseCase = PerformAppUpdateUseCase(installService: appUpdateInstallService)

        return AppContainer(
            runtimeConfiguration: .localOpenSource,
            themeManager: ThemeManager(),
            importPaperUseCase: importPaperUseCase,
            importSupplementaryAttachmentUseCase: importSupplementaryAttachmentUseCase,
            listPapersUseCase: ListPapersUseCase(paperRepository: paperRepository),
            listPaperItemsUseCase: ListPaperItemsUseCase(
                paperRepository: paperRepository,
                attachmentRepository: attachmentRepository,
                readerStateRepository: readerStateRepository
            ),
            resolveAttachmentFileUseCase: ResolveAttachmentFileUseCase(fileStorageService: storage),
            loadPaperForReadingUseCase: LoadPaperForReadingUseCase(
                paperRepository: paperRepository,
                attachmentRepository: attachmentRepository,
                readerStateRepository: readerStateRepository,
                fileStorageService: storage,
                sourceTextExtractionService: sourceTextExtractionService,
                excerptLocator: PDFKitExcerptLocator()
            ),
            saveReaderStateUseCase: SaveReaderStateUseCase(readerStateRepository: readerStateRepository),
            recordReadingTimeUseCase: RecordReadingTimeUseCase(repository: paperRepository),
            loadChatUseCase: LoadChatUseCase(chatRepository: chatRepository),
            createChatSessionUseCase: CreateChatSessionUseCase(chatRepository: chatRepository),
            saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase(chatRepository: chatRepository),
            sendChatMessageUseCase: SendChatMessageUseCase(
                chatRepository: chatRepository,
                contextBuilder: contextBuilder,
                llmGateway: llmGateway,
                toolExecutor: llmToolExecutor,
                chatMemoryUpdater: updateChatMemoryUseCase
            ),
            listChatSessionsUseCase: ListChatSessionsUseCase(chatRepository: chatRepository),
            switchChatSessionUseCase: SwitchChatSessionUseCase(chatRepository: chatRepository),
            renameChatSessionUseCase: RenameChatSessionUseCase(chatRepository: chatRepository),
            generateChatSessionTitleUseCase: generateChatSessionTitleUseCase,
            deleteChatSessionUseCase: DeleteChatSessionUseCase(chatRepository: chatRepository),
            listProjectsUseCase: ListProjectsUseCase(projectRepository: projectRepository),
            createProjectUseCase: CreateProjectUseCase(projectRepository: projectRepository, warmIndexUseCase: warmPaperTextIndexUseCase),
            updateProjectUseCase: UpdateProjectUseCase(projectRepository: projectRepository),
            deleteProjectUseCase: DeleteProjectUseCase(
                projectRepository: projectRepository,
                projectNoteRepository: projectNoteRepository,
                projectNoteStorage: projectNoteStorage
            ),
            loadProjectDetailUseCase: LoadProjectDetailUseCase(projectRepository: projectRepository),
            addPaperToProjectUseCase: AddPaperToProjectUseCase(projectRepository: projectRepository, warmIndexUseCase: warmPaperTextIndexUseCase),
            addPapersToProjectUseCase: AddPapersToProjectUseCase(projectRepository: projectRepository, warmIndexUseCase: warmPaperTextIndexUseCase),
            setProjectMainPaperUseCase: SetProjectMainPaperUseCase(projectRepository: projectRepository, warmIndexUseCase: warmPaperTextIndexUseCase),
            reorderProjectPapersUseCase: ReorderProjectPapersUseCase(projectRepository: projectRepository),
            removePaperFromProjectUseCase: RemovePaperFromProjectUseCase(projectRepository: projectRepository),
            resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase(projectRepository: projectRepository),
            loadProjectNoteUseCase: LoadProjectNoteUseCase(
                projectNoteRepository: projectNoteRepository,
                projectNoteStorage: projectNoteStorage
            ),
            saveProjectNoteUseCase: SaveProjectNoteUseCase(
                projectRepository: projectRepository,
                projectNoteRepository: projectNoteRepository,
                projectNoteStorage: projectNoteStorage
            ),
            buildProjectContextUseCase: buildProjectContextUseCase,
            listProjectSourceIndexStatusUseCase: listProjectSourceIndexStatusUseCase,
            setProjectSourceExclusionUseCase: setProjectSourceExclusionUseCase,
            warmPaperTextIndexUseCase: warmPaperTextIndexUseCase,
            rebuildPaperTextIndexUseCase: rebuildPaperTextIndexUseCase,
            warmProjectTextIndexesUseCase: warmProjectTextIndexesUseCase,
            loadModelProfilesUseCase: LoadModelProfilesUseCase(
                repository: modelProfileRepository,
                keychainService: keychainService
            ),
            saveModelProfileUseCase: SaveModelProfileUseCase(
                repository: modelProfileRepository,
                keychainService: keychainService
            ),
            setDefaultModelProfileUseCase: SetDefaultModelProfileUseCase(
                repository: modelProfileRepository
            ),
            deleteModelProfileUseCase: DeleteModelProfileUseCase(
                repository: modelProfileRepository,
                keychainService: keychainService
            ),
            loadChatPreferencesUseCase: LoadChatPreferencesUseCase(
                repository: chatPreferencesRepository
            ),
            saveChatPreferencesUseCase: SaveChatPreferencesUseCase(
                repository: chatPreferencesRepository
            ),
            testModelConnectionUseCase: TestModelConnectionUseCase(
                discoveryService: DefaultLLMModelDiscoveryService()
            ),
            listRemoteModelsUseCase: ListRemoteModelsUseCase(
                discoveryService: DefaultLLMModelDiscoveryService()
            ),
            loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase(
                repository: translationSettingsRepository,
                keychainService: keychainService
            ),
            saveTranslationSettingsUseCase: saveTranslationSettingsUseCase,
            testMicrosoftTranslationUseCase: TestMicrosoftTranslationUseCase(service: microsoftTranslationProvider),
            testGoogleTranslationUseCase: TestGoogleTranslationUseCase(provider: googleTranslationProvider),
            translateSelectionUseCase: translateSelectionUseCase,
            translatePaperFullTextUseCase: translatePaperFullTextUseCase,
            loadPDFTranslationEngineStatusUseCase: loadPDFTranslationEngineStatusUseCase,
            preparePDFTranslationEngineUseCase: preparePDFTranslationEngineUseCase,
            importTranslationLLMConfigUseCase: importTranslationLLMConfigUseCase,
            renamePaperUseCase: RenamePaperUseCase(paperRepository: paperRepository),
            deletePaperUseCase: DeletePaperUseCase(
                paperRepository: paperRepository,
                projectRepository: projectRepository,
                fileStorageService: storage
            ),
            deleteSupplementaryAttachmentUseCase: DeleteSupplementaryAttachmentUseCase(
                attachmentRepository: attachmentRepository,
                fileStorageService: storage
            ),
            updatePaperMetadataUseCase: UpdatePaperMetadataUseCase(paperRepository: paperRepository),
            updatePaperReadingStatusUseCase: UpdatePaperReadingStatusUseCase(paperRepository: paperRepository),
            enrichPaperMetadataUseCase: EnrichPaperMetadataUseCase(
                paperRepository: paperRepository,
                lookupService: scholarlyLookupService,
                attachmentRepository: attachmentRepository,
                fileStorageService: storage,
                metadataExtractionService: metadataExtractionService
            ),
            importPaperFromIdentifierUseCase: ImportPaperFromIdentifierUseCase(
                lookupService: scholarlyLookupService,
                downloadService: downloadService,
                importPaperUseCase: importPaperUseCase
            ),
            exportLibraryUseCase: ExportLibraryUseCase(
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage
            ),
            searchLibraryUseCase: SearchLibraryUseCase(textIndexRepository: paperTextIndexRepository),
            listPaperAnnotationsUseCase: ListPaperAnnotationsUseCase(repository: paperAnnotationRepository),
            createPaperAnnotationUseCase: CreatePaperAnnotationUseCase(repository: paperAnnotationRepository),
            updatePaperAnnotationUseCase: UpdatePaperAnnotationUseCase(repository: paperAnnotationRepository),
            deletePaperAnnotationUseCase: DeletePaperAnnotationUseCase(repository: paperAnnotationRepository),
            formatAnnotationsAsMarkdownUseCase: FormatAnnotationsAsMarkdownUseCase(),
            loadPaperSectionsUseCase: LoadPaperSectionsUseCase(textIndexRepository: paperTextIndexRepository),
            resolvePDFReferencePreviewUseCase: ResolvePDFReferencePreviewUseCase(
                previewService: DefaultPDFReferencePreviewService(textIndexRepository: paperTextIndexRepository)
            ),
            createPaperNoteUseCase: CreatePaperNoteUseCase(
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage,
                paperRepository: paperRepository
            ),
            listPaperNotesUseCase: ListPaperNotesUseCase(
                paperNoteRepository: paperNoteRepository
            ),
            updatePaperNoteUseCase: UpdatePaperNoteUseCase(
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage
            ),
            deletePaperNoteUseCase: DeletePaperNoteUseCase(
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage
            ),
            loadPaperNoteContentUseCase: LoadPaperNoteContentUseCase(
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage
            ),
            generatePaperNoteWithSkillUseCase: GeneratePaperNoteWithSkillUseCase(
                paperRepository: paperRepository,
                paperNoteRepository: paperNoteRepository,
                paperNoteStorage: paperNoteStorage,
                skillRepository: skillRepository,
                contextBuilder: contextBuilder,
                llmGateway: llmGateway,
                paperTextIndexRepository: paperTextIndexRepository,
                paperAnnotationRepository: paperAnnotationRepository,
                attachmentRepository: attachmentRepository
            ),
            createFolderUseCase: CreateFolderUseCase(folderRepository: folderRepository),
            renameFolderUseCase: RenameFolderUseCase(folderRepository: folderRepository),
            deleteFolderUseCase: DeleteFolderUseCase(folderRepository: folderRepository),
            listFoldersUseCase: listFoldersUseCase,
            movePaperToFolderUseCase: MovePaperToFolderUseCase(folderRepository: folderRepository),
            removePaperFromFolderUseCase: RemovePaperFromFolderUseCase(folderRepository: folderRepository),
            listPapersInFolderUseCase: ListPapersInFolderUseCase(
                paperRepository: paperRepository,
                attachmentRepository: attachmentRepository,
                folderRepository: folderRepository,
                readerStateRepository: readerStateRepository
            ),
            loadEmbeddingSettingsUseCase: LoadEmbeddingSettingsUseCase(
                repository: embeddingSettingsRepository,
                keychainService: keychainService
            ),
            saveEmbeddingSettingsUseCase: SaveEmbeddingSettingsUseCase(
                repository: embeddingSettingsRepository,
                keychainService: keychainService
            ),
            testEmbeddingConnectionUseCase: TestEmbeddingConnectionUseCase(
                provider: textEmbeddingProvider
            ),
            chatImageAttachmentUseCase: ChatImageAttachmentUseCase(fileStorageService: storage),
            visualContextProvider: visualContextProvider,
            browserConnectorServer: browserConnectorServer,
            // Agent & MCP
            skillRepository: skillRepository,
            mcpServerRepository: mcpServerRepository,
            mcpService: mcpService,
            listSkillsUseCase: ListSkillsUseCase(repository: skillRepository),
            saveSkillUseCase: SaveSkillUseCase(repository: skillRepository),
            deleteSkillUseCase: DeleteSkillUseCase(repository: skillRepository),
            importSkillUseCase: ImportSkillUseCase(saveSkillUseCase: SaveSkillUseCase(repository: skillRepository)),
            exportSkillsUseCase: ExportSkillsUseCase(),
            listMCPServersUseCase: ListMCPServersUseCase(repository: mcpServerRepository),
            saveMCPServerUseCase: SaveMCPServerUseCase(
                repository: mcpServerRepository,
                mcpService: mcpService,
                keychainService: keychainService
            ),
            deleteMCPServerUseCase: DeleteMCPServerUseCase(
                repository: mcpServerRepository,
                mcpService: mcpService,
                keychainService: keychainService
            ),
            toggleMCPServerUseCase: ToggleMCPServerUseCase(repository: mcpServerRepository, mcpService: mcpService),
            reconnectMCPServerUseCase: ReconnectMCPServerUseCase(mcpService: mcpService),
            testMCPServerUseCase: TestMCPServerUseCase(mcpService: mcpService),
            importMCPServersUseCase: ImportMCPServersFromJSONUseCase(
                repository: mcpServerRepository,
                mcpService: mcpService,
                keychainService: keychainService
            ),
            loadAgentToolsStatusUseCase: LoadAgentToolsStatusUseCase(
                toolExecutor: llmToolExecutor,
                mcpService: mcpService
            ),
            checkForAppUpdateUseCase: checkForAppUpdateUseCase,
            performAppUpdateUseCase: performAppUpdateUseCase,
            pdfTranslationEngineManager: pdfTranslationEngineManager
        )
    }

    @discardableResult
    public func registerBeforeTerminateFlush(_ handler: @escaping @MainActor @Sendable () async -> Void) -> UUID {
        let token = UUID()
        beforeTerminateFlushHandlers[token] = handler
        return token
    }

    public func unregisterBeforeTerminateFlush(_ token: UUID) {
        beforeTerminateFlushHandlers.removeValue(forKey: token)
    }

    public func flushPendingStateBeforeTerminate(timeoutNanoseconds: UInt64 = 2_500_000_000) async {
        let handlers = Array(beforeTerminateFlushHandlers.values)
        final class ResumeGate: @unchecked Sendable {
            private let lock = NSLock()
            private var resumed = false
            private let continuation: CheckedContinuation<Void, Never>

            init(_ continuation: CheckedContinuation<Void, Never>) {
                self.continuation = continuation
            }

            func resumeOnce() {
                lock.lock()
                guard !resumed else {
                    lock.unlock()
                    return
                }
                resumed = true
                lock.unlock()
                continuation.resume()
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = ResumeGate(continuation)
            Task { @MainActor in
                await readingTimeTracker.finish()
                for handler in handlers {
                    await handler()
                }
                gate.resumeOnce()
            }
            Task {
                try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                gate.resumeOnce()
            }
        }
    }

    public func shutdown() {
        pdfTranslationEngineManager.shutdown()
        browserConnectorServer?.stop()
        mcpService.terminateAllProcessesSync()
        let mcpService = self.mcpService
        Task {
            await mcpService.shutdown()
        }
    }

}

@MainActor
public final class AppBootstrap: ObservableObject {
    @Published public private(set) var container: AppContainer?
    @Published public private(set) var errorMessage: String?

    public init() {
        do {
            container = try AppContainer.makeLive()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
