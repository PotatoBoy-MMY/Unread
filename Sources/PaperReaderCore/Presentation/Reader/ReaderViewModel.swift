//
//  ReaderViewModel.swift
//  PaperReaderCore
//
//  作用：论文阅读器主视图模型，负责协调 PDF 阅读状态、流式 AI 对话与思考渲染、划词翻译、全文翻译及论文笔记编辑。
//  运行：由 ReaderView 以 @StateObject 持有，并在打开论文时执行 load()。
//  输入：论文 ID、附件 ID、所属项目 ID 及 AppContainer 注入的各类 UseCase。
//  输出：驱动 PDF 视图、气泡对话面板、翻译浮层与笔记面板的响应式状态。
//  注意事项：长异步任务需校验请求 token 与会话 ID，避免切换会话或项目时串台。
//

import Foundation

@MainActor
public final class ReaderViewModel: ObservableObject {
    static let immersiveModeEntryHint = "已进入沉浸模式，按 Esc 退出"
    public static let defaultFullTextTranslationCompletionDisplayNanoseconds: UInt64 = 3_000_000_000
    private static let selectionTranslationDebounceNanoseconds: UInt64 = 180_000_000

    @Published private(set) var paper: Paper?
    @Published private(set) var availableSkills: [Skill] = []
    @Published private(set) var selectedSkillID: String?
    @Published private(set) var attachment: Attachment?
    @Published private(set) var documentURL: URL?
    @Published private(set) var messages: [ChatMessage] = []
    @Published var currentPage = 0
    @Published var pageCount = 0
    @Published var zoomScale = 1.0
    @Published var selectedContext: PDFSelectionContext?
    @Published var selectionAnchorRect: CGRect?
    @Published private(set) var pendingContextRefs: [ContextReference] = []
    @Published private(set) var availableProjectContexts: [ResearchProject] = []
    @Published public private(set) var availableChatModelProfiles: [ModelProfile] = []
    @Published public private(set) var selectedModelProfileID: String?
    @Published public private(set) var thinkingEffort: LLMThinkingEffort = .defaultEffort
    @Published private(set) var streamingAssistantMessageID: String?
    @Published private(set) var generationProgressText: String?
    @Published private(set) var pendingContextTrace: ChatContextTrace?
    @Published private(set) var isCreatingNewChat = false
    @Published private(set) var chatSessions: [ChatSession] = []
    @Published var isShowingSessionList = false

    var chatSessionID: String? {
        chatSession?.id
    }
    @Published var selectedProjectID: String?
    @Published var chatInput = ""
    @Published var isChatVisible = true
    @Published private(set) var isImmersiveMode = false
    @Published private(set) var isLoading = false
    @Published private(set) var isSending = false
    @Published private(set) var isTranslatingSelection = false
    @Published private(set) var translationResult: TranslationResult?
    @Published private(set) var translationNoticeMessage: String?
    @Published private(set) var defaultTranslationServiceKind: TranslationServiceKind = .google
    @Published public private(set) var fullTextTranslationState: FullTextTranslationState = .idle
    @Published var errorMessage: String?

    // MARK: - 笔记面板
    @Published private(set) var paperNotes: [PaperNote] = []
    @Published var selectedNoteID: String?
    @Published var noteContent: String = ""
    @Published var newNoteTitle: String = ""
    @Published var activeRightPanel: RightPanel = .chat
    @Published private(set) var isGeneratingSkillNote = false
    @Published private(set) var streamingSkillNotePreview = ""
    @Published private(set) var noteActionNoticeMessage: String?

    // MARK: - 区域框选截图与多模态对话附件（Wave 5）
    @Published var isRegionCropMode = false
    @Published var capturedRegionPNGData: Data?
    @Published var regionCaptureRequest: (rect: CGRect, fallbackNormalizedRect: NormalizedPDFRect)?
    @Published private(set) var pendingChatImages: [ChatMessageAttachment] = []
    @Published private(set) var hasExcludedProjectSources = false

    // MARK: - 阅读导航、标注、查找与对照分屏（Wave 4）
    @Published public private(set) var allAttachments: [Attachment] = []
    @Published private(set) var annotations: [PaperAnnotation] = []
    @Published var outlineItems: [PDFOutlineItem] = []
    @Published private(set) var fallbackOutlineItems: [PDFOutlineItem] = []
    @Published var isLeftDrawerVisible = false
    @Published var leftDrawerTab: LeftDrawerTab = .outline
    @Published var selectedAnnotationColorFilter: PaperHighlightColor?
    @Published var selectedAnnotationKindFilter: PaperAnnotationKind?
    @Published var editingAnnotationID: String?
    @Published var editingAnnotationComment = ""
    @Published var activeAnnotationPopoverID: String?
    @Published var activeAnnotationPopoverAnchorRect: CGRect?
    @Published private(set) var selectionClearToken: Int = 0
    @Published var searchState = PDFSearchState()
    @Published var searchNavigationToken = 0
    @Published var searchDirection = 1
    @Published private(set) var navBackStack: [Int] = []
    @Published private(set) var navForwardStack: [Int] = []
    @Published var isSplitScreenVisible = false
    @Published private(set) var splitScreenPaper: Paper?
    @Published private(set) var splitScreenAttachment: Attachment?
    @Published private(set) var splitScreenDocumentURL: URL?
    @Published var splitScreenPage = 0
    @Published var splitScreenPageCount = 0
    @Published var splitScreenZoomScale = 1.0
    @Published private(set) var splitScreenLibraryPapers: [Paper] = []
    @Published private(set) var detectedReferencePreview: PDFReferencePreview?
    @Published private(set) var activeReferencePreview: PDFReferencePreview?
    @Published var isShowingReferencePreview = false
    var onOpenCitationPaper: ((String, String?, Int?) -> Void)?

    enum LeftDrawerTab: String, CaseIterable {
        case outline = "目录"
        case annotations = "标注与书签"
        case attachments = "附件"
    }
    /// 当切换笔记时设为新请求，View 层监听此值变化来调用 controller.loadContent
    @Published private(set) var noteLoadRequest: NoteLoadRequest?
    /// 笔记防抖保存任务
    private var noteSaveTask: Task<Void, Never>?
    private var hasUnsavedNoteChanges = false
    private var activeNoteLoadToken: UUID?

    /// 右侧面板标签
    enum RightPanel: String, CaseIterable {
        case chat = "对话"
        case notes = "笔记"
    }

    /// 全文翻译的界面状态
    public enum FullTextTranslationState: Equatable {
        case idle
        case running(PDFTranslationProgress)
        case completed(PDFTranslationOutcome)
        case failed(String)
    }

    var zoomPercentageText: String {
        "\(Int((zoomScale * 100.0).rounded()))%"
    }

    var isZoomAtDefault: Bool {
        abs(zoomScale - 1.0) < 0.001
    }

    private let paperID: String
    private var attachmentID: String?
    private let initialProjectID: String?
    private var projectContextsRefreshToken = UUID()
    private let initialPageOverride: Int?
    private let loadPaperForReadingUseCase: LoadPaperForReadingUseCase
    private let saveReaderStateUseCase: SaveReaderStateUseCase
    private let loadChatUseCase: LoadChatUseCase
    private let createChatSessionUseCase: CreateChatSessionUseCase
    private let saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase
    private let sendChatMessageUseCase: SendChatMessageUseCase
    private let listChatSessionsUseCase: ListChatSessionsUseCase
    private let switchChatSessionUseCase: SwitchChatSessionUseCase
    private let renameChatSessionUseCase: RenameChatSessionUseCase?
    private let deleteChatSessionUseCase: DeleteChatSessionUseCase?
    private let truncateChatMessagesUseCase: TruncateChatMessagesUseCase?
    private let loadModelProfilesUseCase: LoadModelProfilesUseCase
    private let resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase
    private let translateSelectionUseCase: TranslateSelectionUseCase
    private let translatePaperFullTextUseCase: TranslatePaperFullTextUseCase
    private let loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase
    private let warmPaperTextIndexUseCase: WarmPaperTextIndexUseCase
    private let warmProjectTextIndexesUseCase: WarmProjectTextIndexesUseCase
    private let listPaperNotesUseCase: ListPaperNotesUseCase
    private let createPaperNoteUseCase: CreatePaperNoteUseCase
    private let updatePaperNoteUseCase: UpdatePaperNoteUseCase
    private let deletePaperNoteUseCase: DeletePaperNoteUseCase
    private let loadPaperNoteContentUseCase: LoadPaperNoteContentUseCase
    private let generatePaperNoteWithSkillUseCase: GeneratePaperNoteWithSkillUseCase
    private let listSkillsUseCase: ListSkillsUseCase
    private let listPaperAnnotationsUseCase: ListPaperAnnotationsUseCase?
    private let createPaperAnnotationUseCase: CreatePaperAnnotationUseCase?
    private let updatePaperAnnotationUseCase: UpdatePaperAnnotationUseCase?
    private let deletePaperAnnotationUseCase: DeletePaperAnnotationUseCase?
    private let formatAnnotationsAsMarkdownUseCase: FormatAnnotationsAsMarkdownUseCase?
    private let loadPaperSectionsUseCase: LoadPaperSectionsUseCase?
    private let resolvePDFReferencePreviewUseCase: ResolvePDFReferencePreviewUseCase?
    private let listPapersUseCase: ListPapersUseCase?
    private let resolveAttachmentFileUseCase: ResolveAttachmentFileUseCase?
    private let visualContextProvider: VisualContextProvider?
    private let chatImageAttachmentUseCase: ChatImageAttachmentUseCase?
    private let loadChatPreferencesUseCase: LoadChatPreferencesUseCase?
    private let saveChatPreferencesUseCase: SaveChatPreferencesUseCase?
    private let listProjectSourceIndexStatusUseCase: ListProjectSourceIndexStatusUseCase?
    private var chatSession: ChatSession?
    private var sendTask: Task<Void, Never>?
    private var cancellingSendTask: Task<Void, Never>?
    private var translationTask: Task<Void, Never>?
    private var fullTextTranslationTask: Task<Void, Never>?
    private var fullTextTranslationCompletionClearTask: Task<Void, Never>?
    private var saveReaderStateTask: Task<Void, Never>?
    private var indexWarmTask: Task<Void, Never>?
    private var generateSkillNoteTask: Task<Void, Never>?
    private var noticeClearTask: Task<Void, Never>?
    private var savePreferencesTask: Task<Void, Never>?
    private var readerStateSaveGeneration = 0
    private var activeSendRequestToken: UUID?
    private var lastCancelledSendToken: UUID?
    private var activeNewChatRequestToken: UUID?
    private var activeSessionSwitchToken: UUID?
    private var activeProjectContextToken: UUID?
    private var activeTranslationRequestToken: UUID?
    private var activeFullTextTranslationToken: UUID?
    private let fullTextTranslationCompletionDisplayNanoseconds: UInt64

    public init(
        paperID: String,
        attachmentID: String? = nil,
        projectID: String?,
        initialPageOverride: Int? = nil,
        loadPaperForReadingUseCase: LoadPaperForReadingUseCase,
        saveReaderStateUseCase: SaveReaderStateUseCase,
        loadChatUseCase: LoadChatUseCase,
        createChatSessionUseCase: CreateChatSessionUseCase,
        saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase,
        sendChatMessageUseCase: SendChatMessageUseCase,
        listChatSessionsUseCase: ListChatSessionsUseCase,
        switchChatSessionUseCase: SwitchChatSessionUseCase,
        renameChatSessionUseCase: RenameChatSessionUseCase? = nil,
        deleteChatSessionUseCase: DeleteChatSessionUseCase? = nil,
        truncateChatMessagesUseCase: TruncateChatMessagesUseCase? = nil,
        loadModelProfilesUseCase: LoadModelProfilesUseCase,
        resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase,
        translateSelectionUseCase: TranslateSelectionUseCase,
        translatePaperFullTextUseCase: TranslatePaperFullTextUseCase,
        loadTranslationSettingsUseCase: LoadTranslationSettingsUseCase,
        warmPaperTextIndexUseCase: WarmPaperTextIndexUseCase,
        warmProjectTextIndexesUseCase: WarmProjectTextIndexesUseCase,
        listPaperNotesUseCase: ListPaperNotesUseCase,
        createPaperNoteUseCase: CreatePaperNoteUseCase,
        updatePaperNoteUseCase: UpdatePaperNoteUseCase,
        deletePaperNoteUseCase: DeletePaperNoteUseCase,
        loadPaperNoteContentUseCase: LoadPaperNoteContentUseCase,
        generatePaperNoteWithSkillUseCase: GeneratePaperNoteWithSkillUseCase,
        listSkillsUseCase: ListSkillsUseCase,
        listPaperAnnotationsUseCase: ListPaperAnnotationsUseCase? = nil,
        createPaperAnnotationUseCase: CreatePaperAnnotationUseCase? = nil,
        updatePaperAnnotationUseCase: UpdatePaperAnnotationUseCase? = nil,
        deletePaperAnnotationUseCase: DeletePaperAnnotationUseCase? = nil,
        formatAnnotationsAsMarkdownUseCase: FormatAnnotationsAsMarkdownUseCase? = nil,
        loadPaperSectionsUseCase: LoadPaperSectionsUseCase? = nil,
        resolvePDFReferencePreviewUseCase: ResolvePDFReferencePreviewUseCase? = nil,
        listPapersUseCase: ListPapersUseCase? = nil,
        resolveAttachmentFileUseCase: ResolveAttachmentFileUseCase? = nil,
        visualContextProvider: VisualContextProvider? = nil,
        chatImageAttachmentUseCase: ChatImageAttachmentUseCase? = nil,
        loadChatPreferencesUseCase: LoadChatPreferencesUseCase? = nil,
        saveChatPreferencesUseCase: SaveChatPreferencesUseCase? = nil,
        listProjectSourceIndexStatusUseCase: ListProjectSourceIndexStatusUseCase? = nil,
        fullTextTranslationCompletionDisplayNanoseconds: UInt64 = ReaderViewModel.defaultFullTextTranslationCompletionDisplayNanoseconds
    ) {
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.initialProjectID = projectID
        self.initialPageOverride = initialPageOverride
        self.loadPaperForReadingUseCase = loadPaperForReadingUseCase
        self.saveReaderStateUseCase = saveReaderStateUseCase
        self.loadChatUseCase = loadChatUseCase
        self.createChatSessionUseCase = createChatSessionUseCase
        self.saveChatSessionConfigurationUseCase = saveChatSessionConfigurationUseCase
        self.sendChatMessageUseCase = sendChatMessageUseCase
        self.listChatSessionsUseCase = listChatSessionsUseCase
        self.switchChatSessionUseCase = switchChatSessionUseCase
        self.renameChatSessionUseCase = renameChatSessionUseCase
        self.deleteChatSessionUseCase = deleteChatSessionUseCase
        self.truncateChatMessagesUseCase = truncateChatMessagesUseCase
        self.loadModelProfilesUseCase = loadModelProfilesUseCase
        self.resolveReaderProjectContextUseCase = resolveReaderProjectContextUseCase
        self.translateSelectionUseCase = translateSelectionUseCase
        self.translatePaperFullTextUseCase = translatePaperFullTextUseCase
        self.loadTranslationSettingsUseCase = loadTranslationSettingsUseCase
        self.warmPaperTextIndexUseCase = warmPaperTextIndexUseCase
        self.warmProjectTextIndexesUseCase = warmProjectTextIndexesUseCase
        self.listPaperNotesUseCase = listPaperNotesUseCase
        self.createPaperNoteUseCase = createPaperNoteUseCase
        self.updatePaperNoteUseCase = updatePaperNoteUseCase
        self.deletePaperNoteUseCase = deletePaperNoteUseCase
        self.loadPaperNoteContentUseCase = loadPaperNoteContentUseCase
        self.generatePaperNoteWithSkillUseCase = generatePaperNoteWithSkillUseCase
        self.listSkillsUseCase = listSkillsUseCase
        self.listPaperAnnotationsUseCase = listPaperAnnotationsUseCase
        self.createPaperAnnotationUseCase = createPaperAnnotationUseCase
        self.updatePaperAnnotationUseCase = updatePaperAnnotationUseCase
        self.deletePaperAnnotationUseCase = deletePaperAnnotationUseCase
        self.formatAnnotationsAsMarkdownUseCase = formatAnnotationsAsMarkdownUseCase
        self.loadPaperSectionsUseCase = loadPaperSectionsUseCase
        self.resolvePDFReferencePreviewUseCase = resolvePDFReferencePreviewUseCase
        self.listPapersUseCase = listPapersUseCase
        self.resolveAttachmentFileUseCase = resolveAttachmentFileUseCase
        self.visualContextProvider = visualContextProvider
        self.chatImageAttachmentUseCase = chatImageAttachmentUseCase
        self.loadChatPreferencesUseCase = loadChatPreferencesUseCase
        self.saveChatPreferencesUseCase = saveChatPreferencesUseCase
        self.listProjectSourceIndexStatusUseCase = listProjectSourceIndexStatusUseCase
        self.fullTextTranslationCompletionDisplayNanoseconds = fullTextTranslationCompletionDisplayNanoseconds
        self.selectedProjectID = projectID
    }

    var selectedChatModelProfile: ModelProfile? {
        guard let selectedModelProfileID else {
            return nil
        }
        return availableChatModelProfiles.first { $0.id == selectedModelProfileID }
    }

    var contentKind: AttachmentPreviewKind {
        attachment?.previewKind ?? .unsupported
    }

    // MARK: - 笔记操作

    /// 加载论文笔记列表
    func loadNotes() async {
        paperNotes = (try? await listPaperNotesUseCase.execute(paperID: paperID)) ?? []
    }

    /// 创建新笔记
    func createNote() async {
        await flushPendingNoteSave()
        activeNoteLoadToken = nil
        do {
            let note = try await createPaperNoteUseCase.execute(paperID: paperID, title: newNoteTitle.isEmpty ? nil : newNoteTitle)
            newNoteTitle = ""
            paperNotes.insert(note, at: 0)
            selectedNoteID = note.id
            noteContent = ""
            hasUnsavedNoteChanges = false
            noteLoadRequest = NoteLoadRequest(markdown: "")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 选中笔记并加载内容
    func selectNote(_ noteID: String) async {
        guard selectedNoteID != noteID else {
            return
        }
        await flushPendingNoteSave()

        let token = UUID()
        activeNoteLoadToken = token
        do {
            let (_, content) = try await loadPaperNoteContentUseCase.execute(noteID: noteID)
            guard activeNoteLoadToken == token else {
                return
            }
            activeNoteLoadToken = nil
            selectedNoteID = noteID
            noteContent = content
            hasUnsavedNoteChanges = false
            noteLoadRequest = NoteLoadRequest(markdown: content)
        } catch {
            guard activeNoteLoadToken == token else {
                return
            }
            activeNoteLoadToken = nil
            errorMessage = error.localizedDescription
        }
    }

    /// 退出单条笔记编辑，返回笔记目录（先刷写待保存修改）
    func closeNoteEditor() async {
        await flushPendingNoteSave()
        activeNoteLoadToken = nil
        selectedNoteID = nil
        noteContent = ""
        hasUnsavedNoteChanges = false
        noteLoadRequest = nil
    }

    /// 刷新尚未落盘的防抖笔记保存
    func flushPendingNoteSave() async {
        guard hasUnsavedNoteChanges || noteSaveTask != nil else {
            return
        }
        await saveCurrentNote()
    }

    /// 保存当前笔记内容
    func saveCurrentNote() async {
        noteSaveTask?.cancel()
        noteSaveTask = nil
        guard let noteID = selectedNoteID else {
            hasUnsavedNoteChanges = false
            return
        }
        let contentSnapshot = noteContent
        do {
            let updated = try await updatePaperNoteUseCase.execute(noteID: noteID, title: nil, content: contentSnapshot)
            if let idx = paperNotes.firstIndex(where: { $0.id == noteID }) {
                paperNotes[idx] = updated
            }
            if selectedNoteID == noteID, noteContent == contentSnapshot {
                hasUnsavedNoteChanges = false
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 重命名笔记标题（不改动正文内容）
    func renameNote(_ noteID: String, title: String) async {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            return
        }
        do {
            let updated = try await updatePaperNoteUseCase.execute(
                noteID: noteID,
                title: trimmedTitle,
                content: nil
            )
            if let idx = paperNotes.firstIndex(where: { $0.id == noteID }) {
                paperNotes[idx] = updated
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 延迟自动保存笔记（防抖 1 秒）
    func scheduleNoteSave() {
        hasUnsavedNoteChanges = true
        noteSaveTask?.cancel()
        noteSaveTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 1_000_000_000)
                try Task.checkCancellation()
                await self?.saveCurrentNote()
            } catch is CancellationError {
                // 被取消说明有新的编辑，忽略
            } catch {
                // 静默失败
            }
        }
    }

    /// 删除笔记
    func deleteNote(_ noteID: String) async {
        if selectedNoteID == noteID {
            noteSaveTask?.cancel()
            noteSaveTask = nil
            hasUnsavedNoteChanges = false
            activeNoteLoadToken = nil
        }
        do {
            try await deletePaperNoteUseCase.execute(noteID: noteID)
            paperNotes.removeAll { $0.id == noteID }
            if selectedNoteID == noteID {
                selectedNoteID = nil
                noteContent = ""
                noteLoadRequest = nil
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func generateNote(with skillID: String) {
        guard !isGeneratingSkillNote else {
            return
        }
        guard availableSkills.contains(where: { $0.id == skillID }) else {
            errorMessage = "未找到指定 Skill。"
            return
        }
        guard paper != nil else {
            errorMessage = "论文尚未加载完成。"
            return
        }

        generateSkillNoteTask?.cancel()
        isGeneratingSkillNote = true
        streamingSkillNotePreview = ""
        let paperID = self.paperID
        let page = currentPage
        let projectID = selectedProjectID
        let modelProfileID = selectedModelProfileID
        let effort = thinkingEffort
        let contextRefs = selectedContext.map { [ContextReference(selection: $0)] } ?? []

        generateSkillNoteTask = Task { [weak self, generatePaperNoteWithSkillUseCase] in
            do {
                await self?.saveCurrentNote()
                let generated = try await generatePaperNoteWithSkillUseCase.executeStreaming(
                    paperID: paperID,
                    skillID: skillID,
                    currentPage: page,
                    projectID: projectID,
                    modelProfileID: modelProfileID,
                    thinkingEnabled: true,
                    thinkingEffort: effort,
                    contextRefs: contextRefs,
                    onChunk: { [weak self] accumulated in
                        await MainActor.run {
                            self?.streamingSkillNotePreview = accumulated
                        }
                    }
                )
                try Task.checkCancellation()
                await MainActor.run {
                    self?.paperNotes.removeAll { $0.id == generated.note.id }
                    self?.paperNotes.insert(generated.note, at: 0)
                    self?.selectedNoteID = generated.note.id
                    self?.noteContent = generated.content
                    self?.hasUnsavedNoteChanges = false
                    self?.noteLoadRequest = NoteLoadRequest(markdown: generated.content)
                    self?.activeRightPanel = .notes
                    self?.isGeneratingSkillNote = false
                    self?.streamingSkillNotePreview = ""
                    self?.generateSkillNoteTask = nil
                }
            } catch is CancellationError {
                await MainActor.run {
                    self?.isGeneratingSkillNote = false
                    self?.streamingSkillNotePreview = ""
                    self?.generateSkillNoteTask = nil
                }
            } catch {
                await MainActor.run {
                    self?.errorMessage = error.localizedDescription
                    self?.isGeneratingSkillNote = false
                    self?.streamingSkillNotePreview = ""
                    self?.generateSkillNoteTask = nil
                }
            }
        }
    }

    func cancelSkillNoteGeneration() {
        generateSkillNoteTask?.cancel()
        generateSkillNoteTask = nil
        isGeneratingSkillNote = false
        streamingSkillNotePreview = ""
    }

    deinit {
        sendTask?.cancel()
        translationTask?.cancel()
        fullTextTranslationTask?.cancel()
        fullTextTranslationCompletionClearTask?.cancel()
        saveReaderStateTask?.cancel()
        indexWarmTask?.cancel()
        noteSaveTask?.cancel()
        generateSkillNoteTask?.cancel()
        noticeClearTask?.cancel()
        savePreferencesTask?.cancel()
        cancellingSendTask?.cancel()
    }

    public func load() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let bundle = try await loadPaperForReadingUseCase.execute(
                paperID: paperID,
                attachmentID: attachmentID
            )
            paper = bundle.paper
            attachment = bundle.attachment
            allAttachments = bundle.attachments
            documentURL = bundle.fileURL
            currentPage = initialPageOverride ?? bundle.readerState?.currentPage ?? 0
            zoomScale = bundle.readerState?.zoomScale ?? 1.0

            let projects: [ResearchProject]
            if let initialProjectID {
                do {
                    projects = try await resolveReaderProjectContextUseCase.execute(
                        paperID: bundle.paper.id,
                        requestedProjectID: initialProjectID
                    )
                } catch AppError.notFound {
                    projects = try await resolveReaderProjectContextUseCase.execute(
                        paperID: bundle.paper.id,
                        requestedProjectID: nil
                    )
                    if selectedProjectID == initialProjectID {
                        selectedProjectID = nil
                    }
                }
            } else {
                projects = try await resolveReaderProjectContextUseCase.execute(
                    paperID: bundle.paper.id,
                    requestedProjectID: nil
                )
            }
            availableProjectContexts = projects
            let mainProjects = projects.filter { $0.mainPaperID == bundle.paper.id }
            if selectedProjectID == nil, mainProjects.count == 1 {
                selectedProjectID = mainProjects[0].id
            }
            await reloadSkills()
            try await reloadChat()
            await reloadChatSessions()
            await refreshProjectSourceExclusionStatus(projectID: selectedProjectID)
            await loadNotes()
            await reloadAnnotations()
            await reloadFallbackOutline()
            await reloadTranslationSettings()
            warmIndexesInBackground(paperID: bundle.paper.id, projectID: selectedProjectID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func selectProjectContext(_ projectID: String?) async {
        guard !isCreatingNewChat else {
            return
        }
        let requestToken = UUID()
        activeProjectContextToken = requestToken
        activeSessionSwitchToken = nil
        activeNewChatRequestToken = nil
        stopSending()
        selectedProjectID = projectID
        pendingContextRefs = []
        pendingChatImages = []
        hasExcludedProjectSources = false
        await awaitPendingCancellationIfNeeded()
        guard activeProjectContextToken == requestToken else {
            return
        }
        warmIndexesInBackground(paperID: paper?.id ?? paperID, projectID: projectID)
        do {
            try await reloadChat()
            guard activeProjectContextToken == requestToken else {
                return
            }
            await reloadChatSessions()
            guard activeProjectContextToken == requestToken else {
                return
            }
            await refreshProjectSourceExclusionStatus(projectID: projectID)
        } catch {
            if activeProjectContextToken == requestToken {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func syncRequestedProjectContext(_ requestedProjectID: String?) async {
        guard let requestedProjectID else {
            await refreshProjectContexts()
            return
        }
        let targetPaperID = paper?.id ?? paperID
        let token = UUID()
        projectContextsRefreshToken = token
        let projects: [ResearchProject]
        do {
            projects = try await resolveReaderProjectContextUseCase.execute(
                paperID: targetPaperID,
                requestedProjectID: requestedProjectID
            )
        } catch AppError.notFound {
            guard let fallback = try? await resolveReaderProjectContextUseCase.execute(
                paperID: targetPaperID,
                requestedProjectID: nil
            ) else {
                return
            }
            projects = fallback
        } catch {
            return
        }
        guard projectContextsRefreshToken == token else {
            return
        }
        availableProjectContexts = projects
        if projects.contains(where: { $0.id == requestedProjectID }) {
            if selectedProjectID != requestedProjectID {
                await selectProjectContext(requestedProjectID)
            } else {
                await refreshProjectSourceExclusionStatus(projectID: requestedProjectID)
            }
        } else if let current = selectedProjectID, !projects.contains(where: { $0.id == current }) {
            await selectProjectContext(nil)
        }
    }

    public func refreshProjectContexts() async {
        let targetPaperID = paper?.id ?? paperID
        let token = UUID()
        projectContextsRefreshToken = token
        guard let projects = try? await resolveReaderProjectContextUseCase.execute(
            paperID: targetPaperID,
            requestedProjectID: nil
        ) else {
            return
        }
        guard projectContextsRefreshToken == token else {
            return
        }
        availableProjectContexts = projects
        if let current = selectedProjectID {
            if !projects.contains(where: { $0.id == current }) {
                await selectProjectContext(nil)
            } else {
                await refreshProjectSourceExclusionStatus(projectID: current)
            }
        }
    }

    public func startNewChatSession() async {
        guard !isSending, !isCreatingNewChat else {
            return
        }
        guard let paper else {
            return
        }

        isCreatingNewChat = true
        let requestToken = UUID()
        activeNewChatRequestToken = requestToken
        activeSessionSwitchToken = nil
        await savePreferencesTask?.value
        await awaitPendingCancellationIfNeeded()
        guard activeNewChatRequestToken == requestToken, !isSending else {
            isCreatingNewChat = false
            return
        }
        let expectedProjectID = selectedProjectID
        defer { isCreatingNewChat = false }

        do {
            let loadedChat = try await createChatSessionUseCase.execute(
                paperID: paper.id,
                paperTitle: paper.title,
                projectID: expectedProjectID,
                modelProfileID: selectedModelProfileID,
                thinkingEnabled: true,
                thinkingEffort: thinkingEffort
            )
            guard activeNewChatRequestToken == requestToken,
                  selectedProjectID == expectedProjectID else {
                if activeNewChatRequestToken == requestToken {
                    activeNewChatRequestToken = nil
                    try await reloadChat()
                }
                return
            }
            activeNewChatRequestToken = nil
            chatSession = loadedChat.session
            messages = loadedChat.messages
            chatInput = ""
            pendingContextRefs = []
            pendingChatImages = []
            streamingAssistantMessageID = nil
            generationProgressText = nil
            pendingContextTrace = nil
            isChatVisible = true
            try await reloadChatModelProfiles(for: loadedChat.session)
            await reloadChatSessions()
        } catch {
            if activeNewChatRequestToken == requestToken {
                activeNewChatRequestToken = nil
            }
            errorMessage = error.localizedDescription
        }
    }

    func flushReaderStateForClose() async {
        await flushPendingNoteSave()
        await saveReaderState()
    }

    func saveReaderState() async {
        saveReaderStateTask?.cancel()
        saveReaderStateTask = nil
        readerStateSaveGeneration += 1
        await persistReaderState()
    }

    func scheduleReaderStateSave() {
        saveReaderStateTask?.cancel()
        readerStateSaveGeneration += 1
        let generation = readerStateSaveGeneration

        saveReaderStateTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                try Task.checkCancellation()
                await self?.saveScheduledReaderState(generation: generation)
            } catch is CancellationError {
            } catch {
            }
        }
    }

    private func saveScheduledReaderState(generation: Int) async {
        guard generation == readerStateSaveGeneration else {
            return
        }

        await persistReaderState()

        if generation == readerStateSaveGeneration {
            saveReaderStateTask = nil
        }
    }

    private func persistReaderState() async {
        guard let paper, let attachment else {
            return
        }

        let paperID = paper.id
        let attachmentID = attachment.id
        let page = currentPage
        let zoom = zoomScale
        let total = pageCount

        do {
            try await saveReaderStateUseCase.execute(
                paperID: paperID,
                attachmentID: attachmentID,
                currentPage: page,
                zoomScale: zoom,
                totalPages: total
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func sendMessage() {
        guard !isSending else {
            stopSending()
            return
        }

        guard !isCreatingNewChat else {
            return
        }

        guard let chatSession else {
            return
        }

        guard chatSession.projectID == selectedProjectID else {
            errorMessage = "项目上下文正在切换，请稍后再发送。"
            return
        }

        let trimmed = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !pendingChatImages.isEmpty else {
            return
        }

        let currentContextRefs = pendingContextRefs
        let currentAttachments = pendingChatImages
        let messageContent = trimmed.isEmpty ? "请结合附带的论文截图回答或解释关键信息。" : trimmed
        let userMessage = ChatMessage(
            id: UUID().uuidString,
            sessionID: chatSession.id,
            role: .user,
            content: messageContent,
            contextRefs: currentContextRefs,
            attachments: currentAttachments,
            createdAt: Date()
        )
        chatInput = ""
        pendingContextRefs = []
        pendingChatImages = []
        pendingContextTrace = nil
        startStreamingSend(
            chatSession: chatSession,
            userMessage: userMessage,
            priorMessages: messages
        )
    }

    private func startStreamingSend(
        chatSession: ChatSession,
        userMessage: ChatMessage,
        priorMessages: [ChatMessage]
    ) {
        let modelProfileIDForRequest = selectedModelProfileID
        let thinkingEffortForRequest = thinkingEffort
        var configuredSession = chatSession
        configuredSession.modelProfileID = modelProfileIDForRequest
        configuredSession.thinkingEnabled = true
        configuredSession.thinkingEffort = thinkingEffortForRequest
        self.chatSession = configuredSession

        persistLastChatPreferences(
            modelProfileID: modelProfileIDForRequest,
            updateModelProfileID: modelProfileIDForRequest != nil,
            thinkingEffort: thinkingEffortForRequest
        )

        let requestToken = UUID()
        let priorCancellation = cancellingSendTask
        cancellingSendTask = nil
        activeSendRequestToken = requestToken
        lastCancelledSendToken = nil
        let expectedSessionID = chatSession.id
        let pageForRequest = currentPage
        let attachmentIDForRequest = attachment?.id ?? attachmentID
        let projectIDForRequest = configuredSession.projectID

        messages.append(userMessage)
        isSending = true
        generationProgressText = SendChatMessageProgress.preparingContext.readerProgressText

        sendTask = Task { [weak self, sendChatMessageUseCase] in
            do {
                await priorCancellation?.value
                try Task.checkCancellation()
                try await sendChatMessageUseCase.executeStreaming(
                    session: configuredSession,
                    currentMessages: priorMessages,
                    userMessage: userMessage,
                    currentPage: pageForRequest,
                    currentAttachmentID: attachmentIDForRequest,
                    projectID: projectIDForRequest,
                    modelProfileID: modelProfileIDForRequest,
                    thinkingEnabled: true,
                    thinkingEffort: thinkingEffortForRequest,
                    onEvent: { [weak self] event in
                        await MainActor.run {
                            self?.handleChatStreamEvent(
                                event,
                                requestToken: requestToken,
                                expectedSessionID: expectedSessionID
                            )
                        }
                    }
                )
                try Task.checkCancellation()
                await MainActor.run {
                    self?.pruneUnpersistedStreamingAssistantIfEmpty(requestToken: requestToken)
                    self?.finishSending(requestToken: requestToken)
                }
            } catch is CancellationError {
                await MainActor.run {
                    self?.pruneUnpersistedStreamingAssistantIfEmpty(requestToken: requestToken)
                    self?.finishSending(requestToken: requestToken)
                }
            } catch {
                await MainActor.run {
                    self?.pruneUnpersistedStreamingAssistantIfEmpty(requestToken: requestToken)
                    self?.errorMessage = error.localizedDescription
                    self?.finishSending(requestToken: requestToken)
                }
            }
        }
    }

    func regenerateAssistantMessage(_ messageID: String) async {
        guard !isSending, !isCreatingNewChat, let truncateChatMessagesUseCase else {
            return
        }
        await awaitPendingCancellationIfNeeded()
        guard !isSending, !isCreatingNewChat, let chatSession else {
            return
        }
        guard let assistantIndex = messages.firstIndex(where: { $0.id == messageID && $0.role == .assistant }) else {
            return
        }
        guard let userIndex = messages[..<assistantIndex].lastIndex(where: { $0.role == .user }) else {
            return
        }
        let targetUser = messages[userIndex]
        let priorMessages = Array(messages[..<userIndex])
        do {
            try await truncateChatMessagesUseCase.execute(sessionID: chatSession.id, fromMessageIDInclusive: targetUser.id)
            messages.removeSubrange(userIndex...)
            let resentUser = ChatMessage(
                id: UUID().uuidString,
                sessionID: chatSession.id,
                role: .user,
                content: targetUser.content,
                contextRefs: targetUser.contextRefs,
                attachments: targetUser.attachments,
                createdAt: Date()
            )
            startStreamingSend(chatSession: chatSession, userMessage: resentUser, priorMessages: priorMessages)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func editAndResendUserMessage(_ messageID: String, newContent: String) async {
        guard !isSending, !isCreatingNewChat, let truncateChatMessagesUseCase else {
            return
        }
        await awaitPendingCancellationIfNeeded()
        guard !isSending, !isCreatingNewChat, let chatSession else {
            return
        }
        let trimmed = newContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let userIndex = messages.firstIndex(where: { $0.id == messageID && $0.role == .user }) else {
            return
        }
        let originalUser = messages[userIndex]
        let priorMessages = Array(messages[..<userIndex])
        do {
            try await truncateChatMessagesUseCase.execute(sessionID: chatSession.id, fromMessageIDInclusive: originalUser.id)
            messages.removeSubrange(userIndex...)
            let editedUser = ChatMessage(
                id: UUID().uuidString,
                sessionID: chatSession.id,
                role: .user,
                content: trimmed,
                contextRefs: originalUser.contextRefs,
                attachments: originalUser.attachments,
                createdAt: Date()
            )
            startStreamingSend(chatSession: chatSession, userMessage: editedUser, priorMessages: priorMessages)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renameChatSession(_ sessionID: String, title: String) async {
        guard let renameChatSessionUseCase else { return }
        do {
            let updatedTitle = try await renameChatSessionUseCase.execute(sessionID: sessionID, title: title)
            if let index = chatSessions.firstIndex(where: { $0.id == sessionID }) {
                chatSessions[index].title = updatedTitle
            }
            if chatSession?.id == sessionID {
                chatSession?.title = updatedTitle
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteChatSession(_ sessionID: String) async {
        guard !isSending, !isCreatingNewChat, let deleteChatSessionUseCase else { return }
        await awaitPendingCancellationIfNeeded()
        guard !isSending, !isCreatingNewChat else { return }
        do {
            try await deleteChatSessionUseCase.execute(sessionID: sessionID)
            chatSessions.removeAll { $0.id == sessionID }
            if chatSession?.id == sessionID {
                try await reloadChat()
                await reloadChatSessions()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveMessageToCurrentNote(_ content: String) async {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let block = "### AI 回答摘录\n\n\(trimmed)"
        await appendMarkdownToCurrentNote(titleSuggestion: "阅读摘录与对话", markdown: block, switchToNotesPanel: false)
    }

    func clipSelectionToCurrentNote() async {
        guard let selectedContext else { return }
        let quote = selectedContext.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty else { return }
        let pageNumber = (selectedContext.pageRange?.lowerBound ?? currentPage) + 1
        var lines = quote
            .components(separatedBy: .newlines)
            .map { "> \($0)" }
            .joined(separator: "\n")
        lines += "\n>\n> —— [第 \(pageNumber) 页](paperreader-page://\(pageNumber))"
        if let translation = translationResult?.translatedText.trimmingCharacters(in: .whitespacesAndNewlines),
           !translation.isEmpty {
            lines += "\n\n**译文**：\(translation)"
        }
        await appendMarkdownToCurrentNote(titleSuggestion: "论文划词摘录", markdown: lines, switchToNotesPanel: false)
    }

    private func appendMarkdownToCurrentNote(
        titleSuggestion: String,
        markdown: String,
        switchToNotesPanel: Bool
    ) async {
        do {
            if selectedNoteID == nil {
                if let firstNote = paperNotes.first {
                    await selectNote(firstNote.id)
                } else {
                    let note = try await createPaperNoteUseCase.execute(paperID: paperID, title: titleSuggestion)
                    paperNotes.insert(note, at: 0)
                    selectedNoteID = note.id
                    noteContent = ""
                }
            }
            let separator = noteContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
            noteContent += separator + markdown
            noteLoadRequest = NoteLoadRequest(markdown: noteContent)
            hasUnsavedNoteChanges = true
            await saveCurrentNote()
            if switchToNotesPanel {
                activeRightPanel = .notes
                isChatVisible = true
            }
            let noteTitle = paperNotes.first(where: { $0.id == selectedNoteID })?.title ?? "当前笔记"
            showTransientNotice("已保存到「\(noteTitle)」")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handleChatStreamEvent(
        _ event: SendChatMessageStreamEvent,
        requestToken: UUID,
        expectedSessionID: String
    ) {
        let isActiveRequest = activeSendRequestToken == requestToken
        let isCancelledCompletion: Bool
        if case .assistantCompleted = event, lastCancelledSendToken == requestToken {
            isCancelledCompletion = true
        } else {
            isCancelledCompletion = false
        }
        guard (isActiveRequest || isCancelledCompletion),
              chatSession?.id == expectedSessionID else {
            return
        }

        switch event {
        case .progress(let progress):
            if progress == .thinking, isShowingStreamingReasoningCard {
                generationProgressText = nil
            } else {
                generationProgressText = progress.readerProgressText
            }

        case .assistantStarted(let message):
            guard message.sessionID == expectedSessionID else {
                return
            }
            streamingAssistantMessageID = message.id
            if !messages.contains(where: { $0.id == message.id }) {
                messages.append(message)
            }

        case .contextPrepared(let trace):
            pendingContextTrace = trace

        case .assistantReasoningDelta(let messageID, let delta):
            guard streamingAssistantMessageID == messageID,
                  let index = messages.firstIndex(where: { $0.id == messageID }),
                  messages[index].sessionID == expectedSessionID else {
                return
            }
            let updatedReasoning = (messages[index].reasoningContent ?? "") + delta
            messages[index].reasoningContent = updatedReasoning
            if !updatedReasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                generationProgressText = nil
            }

        case .assistantDelta(let messageID, let delta):
            guard streamingAssistantMessageID == messageID,
                  let index = messages.firstIndex(where: { $0.id == messageID }),
                  messages[index].sessionID == expectedSessionID else {
                return
            }
            messages[index].content += delta
            generationProgressText = nil

        case .assistantCompleted(let message):
            guard message.sessionID == expectedSessionID else {
                return
            }
            if let index = messages.firstIndex(where: { $0.id == message.id }) {
                messages[index] = message
            } else if !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || !(message.reasoningContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.append(message)
            }
            if streamingAssistantMessageID == message.id {
                streamingAssistantMessageID = nil
            }
            if lastCancelledSendToken == requestToken {
                lastCancelledSendToken = nil
            }
            generationProgressText = nil
            pendingContextTrace = nil
        }
    }

    public func selectModelProfile(_ id: String?) {
        guard selectedModelProfileID != id else {
            return
        }
        selectedModelProfileID = id
        persistChatConfiguration()
        persistLastChatPreferences(
            modelProfileID: id,
            updateModelProfileID: true,
            thinkingEffort: thinkingEffort
        )
    }

    public func setThinkingEffort(_ effort: LLMThinkingEffort) {
        guard thinkingEffort != effort else {
            return
        }
        thinkingEffort = effort
        persistChatConfiguration()
        persistLastChatPreferences(
            modelProfileID: selectedModelProfileID,
            updateModelProfileID: selectedModelProfileID != nil,
            thinkingEffort: effort
        )
    }

    func stopSending() {
        let runningTask = sendTask
        if let activeToken = activeSendRequestToken {
            lastCancelledSendToken = activeToken
        }
        pruneUnpersistedStreamingAssistantIfEmpty()
        runningTask?.cancel()
        if let runningTask {
            cancellingSendTask = runningTask
        }
        finishSending()
    }

    func translateSelection() {
        startSelectionTranslation()
    }

    func translateSelectionUsingAlternateService() {
        startSelectionTranslation(serviceKindOverride: defaultTranslationServiceKind.alternate)
    }

    func translateSelection(using serviceKind: TranslationServiceKind) {
        startSelectionTranslation(serviceKindOverride: serviceKind)
    }

    func handleSelectionChanged() {
        if selectedContext != nil {
            dismissAnnotationPopover()
        }
        startSelectionTranslation(debounceNanoseconds: Self.selectionTranslationDebounceNanoseconds)
        detectReferencePreviewForSelection()
    }

    private func startSelectionTranslation(
        serviceKindOverride: TranslationServiceKind? = nil,
        debounceNanoseconds: UInt64 = 0
    ) {
        resetSelectionTranslationState()
        guard let selectedContext else {
            return
        }

        let selection = selectedContext
        let text = selectedContext.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return
        }

        guard TranslationTextPolicy.isWithinSourceLimit(text) else {
            translationNoticeMessage = TranslationTextPolicy.overLimitMessage
            return
        }

        isTranslatingSelection = true
        let selectionID = selectedContext.id
        let requestToken = UUID()
        activeTranslationRequestToken = requestToken

        translationTask = Task { [weak self, translateSelectionUseCase, loadTranslationSettingsUseCase] in
            do {
                if debounceNanoseconds > 0 {
                    try await Task.sleep(nanoseconds: debounceNanoseconds)
                }
                try Task.checkCancellation()
                if serviceKindOverride == nil {
                    let settings = try await loadTranslationSettingsUseCase.execute()
                    await MainActor.run {
                        guard self?.activeTranslationRequestToken == requestToken else {
                            return
                        }
                        self?.defaultTranslationServiceKind = settings.serviceKind
                    }
                }
                try Task.checkCancellation()
                let result = try await translateSelectionUseCase.execute(
                    selection: selection,
                    serviceKindOverride: serviceKindOverride
                )
                try Task.checkCancellation()
                await MainActor.run {
                    guard self?.activeTranslationRequestToken == requestToken,
                          self?.selectedContext?.id == selectionID else {
                        return
                    }
                    self?.translationResult = result
                    self?.finishTranslating(requestToken: requestToken)
                }
            } catch is CancellationError {
                await MainActor.run {
                    self?.finishTranslating(requestToken: requestToken)
                }
            } catch {
                await MainActor.run {
                    guard self?.activeTranslationRequestToken == requestToken,
                          self?.selectedContext?.id == selectionID else {
                        return
                    }
                    self?.translationNoticeMessage = error.localizedDescription
                    self?.finishTranslating(requestToken: requestToken)
                }
            }
        }
    }

    private func reloadTranslationSettings() async {
        do {
            let settings = try await loadTranslationSettingsUseCase.execute()
            defaultTranslationServiceKind = settings.serviceKind
        } catch {
            defaultTranslationServiceKind = .google
        }
    }

    func dismissTranslationCard() {
        resetSelectionTranslationState()
    }

    // MARK: - 全文翻译

    public var isRunningFullTextTranslation: Bool {
        if case .running = fullTextTranslationState {
            return true
        }
        return false
    }

    public func startFullTextTranslation(pagesExpression: String? = nil) {
        guard !isRunningFullTextTranslation, !isLoading else {
            return
        }
        fullTextTranslationCompletionClearTask?.cancel()
        fullTextTranslationCompletionClearTask = nil
        guard let attachment else {
            fullTextTranslationState = .failed("当前论文没有可翻译的 PDF 附件。")
            return
        }

        fullTextTranslationState = .running(.initial)
        let attachmentID = attachment.id
        let requestToken = UUID()
        activeFullTextTranslationToken = requestToken
        fullTextTranslationTask = Task { [weak self, currentPaperID = paperID, translatePaperFullTextUseCase, loadPaperForReadingUseCase] in
            do {
                let outcome = try await translatePaperFullTextUseCase.execute(
                    paperID: currentPaperID,
                    attachmentID: attachmentID,
                    pagesExpression: pagesExpression,
                    progress: { [weak self] progress in
                        await self?.handleFullTextTranslationProgress(progress, requestToken: requestToken)
                    }
                )
                let currentAttachmentID = await MainActor.run { self?.attachment?.id }
                let refreshedAttachments = try? await loadPaperForReadingUseCase
                    .execute(paperID: currentPaperID, attachmentID: currentAttachmentID)
                    .attachments
                await MainActor.run {
                    guard let self, self.activeFullTextTranslationToken == requestToken else {
                        return
                    }
                    if let refreshedAttachments {
                        self.allAttachments = refreshedAttachments
                    }
                    self.finishFullTextTranslation { $0 = .completed(outcome) }
                    self.scheduleFullTextTranslationCompletionDismiss(for: outcome)
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard let self, self.activeFullTextTranslationToken == requestToken else {
                        return
                    }
                    self.finishFullTextTranslation { $0 = .idle }
                }
            } catch {
                await MainActor.run {
                    guard let self, self.activeFullTextTranslationToken == requestToken else {
                        return
                    }
                    self.finishFullTextTranslation { $0 = .failed(error.localizedDescription) }
                }
            }
        }
    }

    private func finishFullTextTranslation(_ apply: (inout FullTextTranslationState) -> Void) {
        activeFullTextTranslationToken = nil
        fullTextTranslationTask = nil
        apply(&fullTextTranslationState)
    }

    private func scheduleFullTextTranslationCompletionDismiss(for outcome: PDFTranslationOutcome) {
        fullTextTranslationCompletionClearTask?.cancel()
        let duration = fullTextTranslationCompletionDisplayNanoseconds
        fullTextTranslationCompletionClearTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: duration)
                try Task.checkCancellation()
                guard let self else {
                    return
                }
                if case .completed(let currentOutcome) = self.fullTextTranslationState,
                   currentOutcome == outcome {
                    self.fullTextTranslationState = .idle
                }
                self.fullTextTranslationCompletionClearTask = nil
            } catch is CancellationError {
            } catch {
            }
        }
    }

    private func handleFullTextTranslationProgress(_ progress: PDFTranslationProgress, requestToken: UUID) async {
        guard activeFullTextTranslationToken == requestToken, !Task.isCancelled else {
            return
        }
        fullTextTranslationState = .running(progress)
    }

    public func cancelFullTextTranslation() {
        fullTextTranslationTask?.cancel()
        fullTextTranslationTask = nil
        fullTextTranslationCompletionClearTask?.cancel()
        fullTextTranslationCompletionClearTask = nil
        activeFullTextTranslationToken = nil
        fullTextTranslationState = .idle
    }

    public func acknowledgeFullTextTranslationResult() {
        guard !isRunningFullTextTranslation else {
            return
        }
        fullTextTranslationCompletionClearTask?.cancel()
        fullTextTranslationCompletionClearTask = nil
        fullTextTranslationState = .idle
    }

    func enterImmersiveMode() {
        guard !isImmersiveMode else {
            return
        }
        isImmersiveMode = true
        closeFindBar()
        cancelRegionCrop()
        isShowingReferencePreview = false
        dismissAnnotationPopover()
        showTransientNotice(Self.immersiveModeEntryHint)
    }

    func exitImmersiveMode() {
        guard isImmersiveMode else {
            return
        }
        isImmersiveMode = false
        if noteActionNoticeMessage == Self.immersiveModeEntryHint {
            noticeClearTask?.cancel()
            noticeClearTask = nil
            noteActionNoticeMessage = nil
        }
    }

    private func showTransientNotice(_ message: String, durationNanoseconds: UInt64 = 2_000_000_000) {
        noticeClearTask?.cancel()
        noteActionNoticeMessage = message
        noticeClearTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: durationNanoseconds)
                try Task.checkCancellation()
                if self?.noteActionNoticeMessage == message {
                    self?.noteActionNoticeMessage = nil
                }
                self?.noticeClearTask = nil
            } catch is CancellationError {
            } catch {
            }
        }
    }

    func askAboutSelection() {
        guard let selectedContext else {
            return
        }
        pendingContextRefs = [ContextReference(selection: selectedContext)]
        if chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chatInput = "请解释这段选中的内容。"
        }
        activeRightPanel = .chat
        isChatVisible = true
        if isImmersiveMode {
            clearSelection()
            showTransientNotice("已加入对话上下文，按 Esc 退出沉浸模式查看")
        }
    }

    func clearPendingReference() {
        pendingContextRefs = []
    }

    func clearSelection() {
        selectedContext = nil
        selectionAnchorRect = nil
        selectionClearToken &+= 1
        dismissTranslationCard()
    }

    func previousPage() {
        currentPage = max(0, currentPage - 1)
    }

    func nextPage() {
        guard pageCount > 0 else {
            return
        }
        currentPage = min(pageCount - 1, currentPage + 1)
    }

    func resetZoom() {
        zoomScale = 1.0
    }

    func jumpToPage(_ pageIndex: Int) {
        navigateToPage(pageIndex, recordHistory: true)
    }

    func navigateToPage(_ pageIndex: Int, recordHistory: Bool = true) {
        let upperBound = max(pageCount - 1, 0)
        let clamped = min(max(0, pageIndex), upperBound)
        if recordHistory && clamped != currentPage {
            navBackStack.append(currentPage)
            if navBackStack.count > 40 {
                navBackStack.removeFirst()
            }
            navForwardStack.removeAll()
        }
        currentPage = clamped
    }

    func navigateBack() {
        guard let previous = navBackStack.popLast() else { return }
        navForwardStack.append(currentPage)
        currentPage = min(max(0, previous), max(pageCount - 1, 0))
    }

    func navigateForward() {
        guard let next = navForwardStack.popLast() else { return }
        navBackStack.append(currentPage)
        currentPage = min(max(0, next), max(pageCount - 1, 0))
    }

    func openCitation(_ entry: ChatContextTraceEntry) {
        if entry.paperID == paper?.id, let pageStart = entry.pageStart {
            navigateToPage(pageStart, recordHistory: true)
            return
        }
        if let targetPaperID = entry.paperID {
            onOpenCitationPaper?(targetPaperID, entry.attachmentID, entry.pageStart)
        }
    }

    // MARK: - 附件切换、标注、书签、查找与对照分屏

    func switchAttachment(_ newAttachmentID: String) async {
        guard attachment?.id != newAttachmentID else { return }
        await saveReaderState()
        closeFindBar()
        do {
            let bundle = try await loadPaperForReadingUseCase.execute(
                paperID: paperID,
                attachmentID: newAttachmentID
            )
            attachmentID = bundle.attachment.id
            attachment = bundle.attachment
            allAttachments = bundle.attachments
            documentURL = bundle.fileURL
            currentPage = bundle.readerState?.currentPage ?? 0
            zoomScale = bundle.readerState?.zoomScale ?? 1.0
            outlineItems = []
            navBackStack = []
            navForwardStack = []
            clearSelection()
            dismissAnnotationPopover()
            if bundle.attachment.previewKind != .pdf {
                exitImmersiveMode()
            }
            await reloadAnnotations()
            await reloadFallbackOutline()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var effectiveOutlineItems: [PDFOutlineItem] {
        outlineItems.isEmpty ? fallbackOutlineItems : outlineItems
    }

    var filteredAnnotations: [PaperAnnotation] {
        annotations.filter { item in
            let matchesAttachment = attachment == nil || item.attachmentID == attachment?.id
            let matchesColor = selectedAnnotationColorFilter == nil || item.color == selectedAnnotationColorFilter
            let matchesKind = selectedAnnotationKindFilter == nil || item.kind == selectedAnnotationKindFilter
            return matchesAttachment && matchesColor && matchesKind
        }
    }

    var isCurrentPageBookmarked: Bool {
        guard let attID = attachment?.id else { return false }
        return annotations.contains {
            $0.kind == .bookmark && $0.attachmentID == attID && $0.pageIndex == currentPage
        }
    }

    func reloadAnnotations() async {
        guard let listPaperAnnotationsUseCase else { return }
        do {
            annotations = try await listPaperAnnotationsUseCase.execute(
                paperID: paperID,
                attachmentID: attachment?.id
            )
        } catch {
            // 静默失败
        }
    }

    func reloadFallbackOutline() async {
        guard let loadPaperSectionsUseCase,
              let attID = attachment?.id else {
            return
        }
        fallbackOutlineItems = await loadPaperSectionsUseCase.execute(paperID: paperID, attachmentID: attID)
    }

    var activeClickedAnnotation: PaperAnnotation? {
        guard let activeAnnotationPopoverID else {
            return nil
        }
        return annotations.first { $0.id == activeAnnotationPopoverID }
    }

    var overlappingHighlightsForSelection: [PaperAnnotation] {
        guard let selectedContext else {
            return []
        }
        return PaperAnnotation.matchingHighlights(
            for: selectedContext,
            in: annotations,
            fallbackPageIndex: currentPage,
            fallbackAttachmentID: attachment?.id
        )
    }

    func toggleOrApplyHighlightAnnotation(color: PaperHighlightColor) async {
        let overlapping = overlappingHighlightsForSelection
        guard !overlapping.isEmpty else {
            await createHighlightAnnotation(color: color)
            return
        }
        if overlapping.allSatisfy({ $0.color == color }) {
            for item in overlapping {
                await deleteAnnotation(item.id)
            }
        } else {
            for item in overlapping {
                await updateAnnotationColor(color, id: item.id)
            }
        }
        clearSelection()
    }

    func removeHighlightsForSelection() async {
        let overlapping = overlappingHighlightsForSelection
        guard !overlapping.isEmpty else {
            return
        }
        for item in overlapping {
            await deleteAnnotation(item.id)
        }
        clearSelection()
    }

    func selectClickedAnnotation(id: String, anchorRect: CGRect) {
        guard annotations.contains(where: { $0.id == id }) else {
            return
        }
        selectedContext = nil
        selectionAnchorRect = nil
        dismissTranslationCard()
        activeAnnotationPopoverID = id
        activeAnnotationPopoverAnchorRect = anchorRect
    }

    func dismissAnnotationPopover() {
        activeAnnotationPopoverID = nil
        activeAnnotationPopoverAnchorRect = nil
    }

    func createHighlightAnnotation(color: PaperHighlightColor, comment: String = "") async {
        guard let selectedContext,
              let attID = selectedContext.attachmentID ?? attachment?.id else {
            return
        }
        let trimmedComment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        let overlapping = overlappingHighlightsForSelection
        if !trimmedComment.isEmpty,
           overlapping.count == 1,
           let existing = overlapping.first,
           let updatePaperAnnotationUseCase {
            do {
                let updated = try await updatePaperAnnotationUseCase.execute(
                    id: existing.id,
                    color: color,
                    comment: trimmedComment,
                    kind: existing.kind == .bookmark ? .bookmark : .note
                )
                if let idx = annotations.firstIndex(where: { $0.id == existing.id }) {
                    annotations[idx] = updated
                }
                if isImmersiveMode {
                    showTransientNotice("已保存批注")
                } else {
                    leftDrawerTab = .annotations
                    isLeftDrawerVisible = true
                }
                clearSelection()
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }

        guard let createPaperAnnotationUseCase else {
            return
        }
        let targetPage = selectedContext.pageRange?.lowerBound ?? currentPage
        let kind: PaperAnnotationKind = trimmedComment.isEmpty ? .highlight : .note
        do {
            let created = try await createPaperAnnotationUseCase.execute(
                paperID: paperID,
                attachmentID: attID,
                kind: kind,
                color: color,
                pageIndex: targetPage,
                rects: selectedContext.selectionRects,
                quote: selectedContext.selectedText,
                comment: trimmedComment
            )
            annotations.append(created)
            annotations.sort {
                $0.pageIndex == $1.pageIndex ? $0.createdAt < $1.createdAt : $0.pageIndex < $1.pageIndex
            }
            if !trimmedComment.isEmpty {
                if isImmersiveMode {
                    showTransientNotice("已保存批注")
                } else {
                    leftDrawerTab = .annotations
                    isLeftDrawerVisible = true
                }
            }
            clearSelection()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleBookmarkOnCurrentPage() async {
        guard let attID = attachment?.id else { return }
        if let existing = annotations.first(where: {
            $0.kind == .bookmark && $0.attachmentID == attID && $0.pageIndex == currentPage
        }) {
            await deleteAnnotation(existing.id)
            return
        }
        guard let createPaperAnnotationUseCase else { return }
        do {
            let created = try await createPaperAnnotationUseCase.execute(
                paperID: paperID,
                attachmentID: attID,
                kind: .bookmark,
                color: .blue,
                pageIndex: currentPage,
                rects: [],
                quote: "第 \(currentPage + 1) 页书签",
                comment: ""
            )
            annotations.append(created)
            annotations.sort {
                $0.pageIndex == $1.pageIndex ? $0.createdAt < $1.createdAt : $0.pageIndex < $1.pageIndex
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func beginEditingAnnotation(_ annotation: PaperAnnotation) {
        editingAnnotationID = annotation.id
        editingAnnotationComment = annotation.comment
    }

    func saveEditedAnnotationComment() async {
        guard let id = editingAnnotationID,
              let updatePaperAnnotationUseCase else {
            editingAnnotationID = nil
            return
        }
        let nextKind: PaperAnnotationKind = editingAnnotationComment
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ? .highlight : .note
        do {
            let existingKind = annotations.first(where: { $0.id == id })?.kind
            let updated = try await updatePaperAnnotationUseCase.execute(
                id: id,
                comment: editingAnnotationComment,
                kind: existingKind == .bookmark ? .bookmark : nextKind
            )
            if let idx = annotations.firstIndex(where: { $0.id == id }) {
                annotations[idx] = updated
            }
            editingAnnotationID = nil
            editingAnnotationComment = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateAnnotationColor(_ color: PaperHighlightColor, id: String) async {
        guard let updatePaperAnnotationUseCase else { return }
        do {
            let updated = try await updatePaperAnnotationUseCase.execute(id: id, color: color)
            if let idx = annotations.firstIndex(where: { $0.id == id }) {
                annotations[idx] = updated
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateAnnotationComment(_ comment: String, id: String) async {
        guard let updatePaperAnnotationUseCase else { return }
        let nextKind: PaperAnnotationKind = comment
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ? .highlight : .note
        do {
            let existingKind = annotations.first(where: { $0.id == id })?.kind
            let updated = try await updatePaperAnnotationUseCase.execute(
                id: id,
                comment: comment,
                kind: existingKind == .bookmark ? .bookmark : nextKind
            )
            if let idx = annotations.firstIndex(where: { $0.id == id }) {
                annotations[idx] = updated
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteAnnotation(_ id: String) async {
        guard let deletePaperAnnotationUseCase else { return }
        do {
            try await deletePaperAnnotationUseCase.execute(id: id)
            annotations.removeAll { $0.id == id }
            if activeAnnotationPopoverID == id {
                dismissAnnotationPopover()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func summarizeAnnotationsToCurrentNote() async {
        guard let formatAnnotationsAsMarkdownUseCase,
              let paper else {
            return
        }
        let targetAnnotations = annotations.filter { attachment == nil || $0.attachmentID == attachment?.id }
        guard !targetAnnotations.isEmpty else {
            noteActionNoticeMessage = "当前暂无可汇总的标注或书签"
            return
        }
        let markdown = formatAnnotationsAsMarkdownUseCase.execute(
            annotations: targetAnnotations,
            paperTitle: paper.title
        )
        await appendMarkdownToCurrentNote(
            titleSuggestion: "标注与书签汇总",
            markdown: markdown,
            switchToNotesPanel: true
        )
    }

    private func detectReferencePreviewForSelection() {
        detectedReferencePreview = nil
        guard let resolvePDFReferencePreviewUseCase,
              let selectedContext,
              let attID = selectedContext.attachmentID ?? attachment?.id else {
            return
        }
        let text = selectedContext.selectedText
        let pid = paperID
        Task { [weak self] in
            let preview = await resolvePDFReferencePreviewUseCase.execute(
                text: text,
                paperID: pid,
                attachmentID: attID
            )
            await MainActor.run {
                guard self?.selectedContext?.id == selectedContext.id else { return }
                self?.detectedReferencePreview = preview
            }
        }
    }

    func openDetectedReferencePreview() {
        guard let preview = detectedReferencePreview else { return }
        activeReferencePreview = preview
        isShowingReferencePreview = true
    }

    func openFindBar() {
        searchState.isVisible = true
    }

    func closeFindBar() {
        searchState = PDFSearchState(query: "", currentMatchIndex: 0, totalMatches: 0, isVisible: false)
    }

    func findNext() {
        searchDirection = 1
        searchNavigationToken &+= 1
    }

    func findPrevious() {
        searchDirection = -1
        searchNavigationToken &+= 1
    }

    func updateFindMatchState(current: Int, total: Int) {
        searchState.currentMatchIndex = current
        searchState.totalMatches = total
    }

    func resolveChatImageURL(relativePath: String) -> URL? {
        chatImageAttachmentUseCase?.resolveURL(relativePath: relativePath)
    }

    func removePendingChatImage(id: String) {
        pendingChatImages.removeAll { $0.id == id }
    }

    func toggleRegionCropMode() {
        isRegionCropMode.toggle()
        if !isRegionCropMode {
            capturedRegionPNGData = nil
            regionCaptureRequest = nil
        }
    }

    func cancelRegionCrop() {
        isRegionCropMode = false
        capturedRegionPNGData = nil
        regionCaptureRequest = nil
    }

    func didCaptureRegionImage(_ data: Data?, fallbackNormalizedRect: NormalizedPDFRect? = nil) {
        regionCaptureRequest = nil
        if let data, !data.isEmpty {
            capturedRegionPNGData = data
            return
        }
        guard let fallbackNormalizedRect,
              let visualContextProvider else {
            return
        }
        let pid = paperID
        let attID = attachment?.id
        let page = currentPage
        Task { [weak self] in
            do {
                let asset = try await visualContextProvider.renderPDFRegion(
                    paperID: pid,
                    attachmentID: attID,
                    pageIndex: page,
                    normalizedRect: fallbackNormalizedRect
                )
                let png = try Data(contentsOf: URL(fileURLWithPath: asset.filePath))
                await visualContextProvider.release(asset: asset)
                await MainActor.run {
                    self?.capturedRegionPNGData = png
                }
            } catch {
                await MainActor.run {
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func attachCapturedRegionToChat() {
        guard let data = capturedRegionPNGData,
              let chatImageAttachmentUseCase else {
            return
        }
        do {
            let saved = try chatImageAttachmentUseCase.saveImage(
                data: data,
                paperID: paperID,
                caption: "第 \(currentPage + 1) 页框选截图"
            )
            pendingChatImages.append(saved)
            isRegionCropMode = false
            capturedRegionPNGData = nil
            activeRightPanel = .chat
            isChatVisible = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func insertCapturedRegionIntoNote() async {
        guard let data = capturedRegionPNGData else {
            return
        }
        let base64 = data.base64EncodedString()
        let markdown = "![第 \(currentPage + 1) 页截图](data:image/png;base64,\(base64))\n\n> 来源：[第 \(currentPage + 1) 页](paperreader-page://\(currentPage + 1))"
        isRegionCropMode = false
        capturedRegionPNGData = nil
        await appendMarkdownToCurrentNote(
            titleSuggestion: "图表截图摘录",
            markdown: markdown,
            switchToNotesPanel: true
        )
    }

    func loadSplitScreenLibraryPapersIfNeeded() async {
        guard splitScreenLibraryPapers.isEmpty, let listPapersUseCase else {
            return
        }
        splitScreenLibraryPapers = (try? await listPapersUseCase.execute()) ?? []
    }

    func toggleSplitScreen() async {
        if isSplitScreenVisible {
            isSplitScreenVisible = false
            return
        }
        isSplitScreenVisible = true
        if let listPapersUseCase {
            splitScreenLibraryPapers = (try? await listPapersUseCase.execute()) ?? []
        }
        if splitScreenDocumentURL == nil {
            if let alternateAttachment = allAttachments.first(where: { $0.id != attachment?.id && $0.previewKind == .pdf }) {
                await loadSplitScreenAttachment(alternateAttachment)
            } else if let currentAtt = attachment, let currentURL = documentURL {
                splitScreenPaper = paper
                splitScreenAttachment = currentAtt
                splitScreenDocumentURL = currentURL
                splitScreenPage = currentPage
            }
        }
    }

    func loadSplitScreenAttachment(_ targetAttachment: Attachment) async {
        await loadSplitScreenLibraryPapersIfNeeded()
        guard let resolveAttachmentFileUseCase else {
            if let paper,
               let bundle = try? await loadPaperForReadingUseCase.execute(paperID: paper.id, attachmentID: targetAttachment.id) {
                splitScreenPaper = bundle.paper
                splitScreenAttachment = bundle.attachment
                splitScreenDocumentURL = bundle.fileURL
                splitScreenPage = 0
            }
            return
        }
        do {
            let fileURL = try resolveAttachmentFileUseCase.execute(attachment: targetAttachment)
            splitScreenPaper = paper
            splitScreenAttachment = targetAttachment
            splitScreenDocumentURL = fileURL
            splitScreenPage = 0
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadSplitScreenPaper(_ targetPaper: Paper) async {
        do {
            let bundle = try await loadPaperForReadingUseCase.execute(paperID: targetPaper.id, attachmentID: nil)
            splitScreenPaper = bundle.paper
            splitScreenAttachment = bundle.attachment
            splitScreenDocumentURL = bundle.fileURL
            splitScreenPage = bundle.readerState?.currentPage ?? 0
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reloadChat() async throws {
        guard let paper else {
            return
        }
        streamingAssistantMessageID = nil
        activeSendRequestToken = nil
        let loadedChat = try await loadChatUseCase.execute(
            paperID: paper.id,
            paperTitle: paper.title,
            projectID: selectedProjectID
        )
        chatSession = loadedChat.session
        messages = loadedChat.messages
        await reloadSkills()
        try await reloadChatModelProfiles(for: loadedChat.session)
    }

    private func reloadChatSessions() async {
        guard let paper else { return }
        do {
            chatSessions = try await listChatSessionsUseCase.execute(
                paperID: paper.id,
                projectID: selectedProjectID
            )
        } catch {
            // 静默失败，会话列表只是辅助功能
        }
    }

    func toggleChatHistoryList() async {
        guard !isCreatingNewChat else {
            return
        }

        if isShowingSessionList {
            isShowingSessionList = false
            return
        }

        await reloadChatSessions()
        isShowingSessionList = true
    }

    public func switchToSession(_ sessionID: String) async {
        guard !isSending, !isCreatingNewChat else { return }
        isShowingSessionList = false
        let requestToken = UUID()
        activeSessionSwitchToken = requestToken
        activeNewChatRequestToken = nil
        await awaitPendingCancellationIfNeeded()
        guard activeSessionSwitchToken == requestToken, !isSending, !isCreatingNewChat else { return }
        do {
            let loadedChat = try await switchChatSessionUseCase.execute(sessionID: sessionID)
            guard activeSessionSwitchToken == requestToken, !isSending, !isCreatingNewChat else { return }
            chatSession = loadedChat.session
            messages = loadedChat.messages
            chatInput = ""
            pendingContextRefs = []
            pendingChatImages = []
            streamingAssistantMessageID = nil
            generationProgressText = nil
            pendingContextTrace = nil
            try await reloadChatModelProfiles(for: loadedChat.session)
        } catch {
            if activeSessionSwitchToken == requestToken {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func refreshAvailableChatModels() async {
        do {
            let profiles = try await loadModelProfilesUseCase.chatEnabledProfiles()
            availableChatModelProfiles = profiles

            let preferences = try? await loadChatPreferencesUseCase?.execute()
            let currentIsValid = selectedModelProfileID.map { currentID in
                profiles.contains { $0.id == currentID }
            } ?? false

            if !currentIsValid {
                let nextID = validProfileID(preferences?.lastModelProfileID, in: profiles)
                    ?? validProfileID(chatSession?.modelProfileID, in: profiles)
                    ?? profiles.first?.id
                if selectedModelProfileID != nextID {
                    selectedModelProfileID = nextID
                    persistChatConfiguration()
                }
            }
        } catch {
            // 静默失败，避免打断当前阅读
        }
    }

    private func reloadChatModelProfiles(for session: ChatSession) async throws {
        let profiles = try await loadModelProfilesUseCase.chatEnabledProfiles()
        availableChatModelProfiles = profiles

        let preferences = try? await loadChatPreferencesUseCase?.execute()
        let hasMessages = !messages.isEmpty
        let selectedID: String?
        if hasMessages {
            selectedID = validProfileID(session.modelProfileID, in: profiles)
                ?? validProfileID(preferences?.lastModelProfileID, in: profiles)
                ?? profiles.first?.id
            thinkingEffort = session.thinkingEffort
        } else {
            selectedID = validProfileID(preferences?.lastModelProfileID, in: profiles)
                ?? validProfileID(session.modelProfileID, in: profiles)
                ?? profiles.first?.id
            thinkingEffort = preferences?.lastThinkingEffort ?? session.thinkingEffort
        }
        selectedModelProfileID = selectedID
        selectedSkillID = session.selectedSkillID

        if session.modelProfileID != selectedModelProfileID || !session.thinkingEnabled || session.thinkingEffort != thinkingEffort || session.selectedSkillID != selectedSkillID {
            try await saveChatSessionConfigurationUseCase.execute(
                sessionID: session.id,
                modelProfileID: selectedModelProfileID,
                thinkingEnabled: true,
                thinkingEffort: thinkingEffort,
                selectedSkillID: selectedSkillID
            )
            chatSession?.modelProfileID = selectedModelProfileID
            chatSession?.thinkingEnabled = true
            chatSession?.thinkingEffort = thinkingEffort
            chatSession?.selectedSkillID = selectedSkillID
        }
    }

    private func validProfileID(_ candidate: String?, in profiles: [ModelProfile]) -> String? {
        guard let candidate else {
            return nil
        }
        return profiles.contains { $0.id == candidate } ? candidate : nil
    }

    private func persistChatConfiguration() {
        guard let chatSession else {
            return
        }
        let modelProfileID = selectedModelProfileID
        let effort = thinkingEffort
        let selectedSkillID = self.selectedSkillID
        self.chatSession?.modelProfileID = modelProfileID
        self.chatSession?.thinkingEnabled = true
        self.chatSession?.thinkingEffort = effort
        self.chatSession?.selectedSkillID = selectedSkillID

        Task { [weak self, saveChatSessionConfigurationUseCase] in
            do {
                try await saveChatSessionConfigurationUseCase.execute(
                    sessionID: chatSession.id,
                    modelProfileID: modelProfileID,
                    thinkingEnabled: true,
                    thinkingEffort: effort,
                    selectedSkillID: selectedSkillID
                )
            } catch {
                await MainActor.run {
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func persistLastChatPreferences(
        modelProfileID: String?,
        updateModelProfileID: Bool,
        thinkingEffort: LLMThinkingEffort
    ) {
        guard let saveChatPreferencesUseCase else {
            return
        }
        let previousTask = savePreferencesTask
        savePreferencesTask = Task {
            _ = await previousTask?.value
            _ = try? await saveChatPreferencesUseCase.update(
                lastModelProfileID: modelProfileID,
                updateModelProfileID: updateModelProfileID,
                lastThinkingEffort: thinkingEffort
            )
        }
    }

    func selectSkill(_ id: String?) {
        guard selectedSkillID != id else {
            return
        }
        selectedSkillID = id
        persistChatConfiguration()
    }

    func reloadSkills() async {
        do {
            availableSkills = try await listSkillsUseCase.execute()
        } catch {
            // ignore
        }
    }

    private func warmIndexesInBackground(paperID: String, projectID: String?) {
        indexWarmTask?.cancel()
        indexWarmTask = Task { [warmPaperTextIndexUseCase, warmProjectTextIndexesUseCase] in
            do {
                if let projectID {
                    _ = try await warmProjectTextIndexesUseCase.execute(projectID: projectID)
                } else {
                    _ = try await warmPaperTextIndexUseCase.execute(paperID: paperID)
                }
            } catch is CancellationError {
            } catch {
            }
        }
    }

    private var isShowingStreamingReasoningCard: Bool {
        guard let streamingID = streamingAssistantMessageID,
              let message = messages.first(where: { $0.id == streamingID }) else {
            return false
        }
        return !(message.reasoningContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func awaitPendingCancellationIfNeeded() async {
        guard let pending = cancellingSendTask else {
            return
        }
        await pending.value
        if cancellingSendTask == pending {
            cancellingSendTask = nil
        }
    }

    private func pruneUnpersistedStreamingAssistantIfEmpty(requestToken: UUID? = nil) {
        if let requestToken, activeSendRequestToken != requestToken {
            return
        }
        guard let streamingID = streamingAssistantMessageID,
              let index = messages.firstIndex(where: { $0.id == streamingID }),
              messages[index].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        messages.remove(at: index)
    }

    private func refreshProjectSourceExclusionStatus(projectID: String?) async {
        guard let projectID, let listProjectSourceIndexStatusUseCase else {
            if selectedProjectID == projectID {
                hasExcludedProjectSources = false
            }
            return
        }
        let statuses = (try? await listProjectSourceIndexStatusUseCase.execute(projectID: projectID)) ?? []
        guard selectedProjectID == projectID else {
            return
        }
        hasExcludedProjectSources = statuses.contains(where: \.isExcluded)
    }

    private func finishSending(requestToken: UUID? = nil) {
        if let requestToken, activeSendRequestToken != requestToken {
            return
        }
        sendTask = nil
        isSending = false
        streamingAssistantMessageID = nil
        generationProgressText = nil
        pendingContextTrace = nil
        activeSendRequestToken = nil
    }

    private func resetSelectionTranslationState() {
        translationTask?.cancel()
        translationTask = nil
        activeTranslationRequestToken = nil
        translationResult = nil
        translationNoticeMessage = nil
        isTranslatingSelection = false
    }

    private func finishTranslating(requestToken: UUID? = nil) {
        if let requestToken, activeTranslationRequestToken != requestToken {
            return
        }
        translationTask = nil
        activeTranslationRequestToken = nil
        isTranslatingSelection = false
    }
}

extension SendChatMessageProgress {
    var readerProgressText: String {
        switch self {
        case .preparingContext:
            return "正在整理上下文"
        case .submittingToModel:
            return "正在提交给模型"
        case .thinking:
            return "正在思考"
        case .readingContext:
            return "正在构建论文知识库"
        case .organizingAnswer:
            return "正在组织回答"
        }
    }
}
