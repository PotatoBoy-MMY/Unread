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
    @Published private var conversation = ChatTurnState()
    private var drafts: [String: ChatDraft] = [:]
    package var messages: [ChatMessage] { conversation.messages }
    package var isSending: Bool { conversation.isSending }
    var isStopping: Bool { conversation.isStopping }
    var generationProgressText: String? { conversation.progress }
    var activeToolSteps: [AgentToolStep] { conversation.steps }
    var pendingContextTrace: ChatContextTrace? { conversation.trace }
    var streamingAssistantMessageID: String? { conversation.streamingID }
    @Published package var currentPage = 0
    @Published package var pageCount = 0
    @Published var zoomScale = 1.0
    @Published var selectedContext: PDFSelectionContext?
    @Published var selectionAnchorRect: CGRect?
    @Published private(set) var pendingContextRefs: [ContextReference] = []
    @Published private(set) var availableProjectContexts: [ResearchProject] = []
    @Published public private(set) var availableChatModelProfiles: [ModelProfile] = []
    @Published public private(set) var selectedModelProfileID: String?
    @Published public private(set) var thinkingEffort: LLMThinkingEffort = .defaultEffort
    @Published private(set) var agentToolsSummary: AgentToolsSummary = .empty
    private var previouslyOfferedTools: Set<String> = []
    private var toolsRefreshID = UUID()
    @Published var allowToolCalls: Bool = true
    @Published private(set) var isChangingChat = false
    @Published private(set) var chatSessions: [ChatSession] = []
    @Published var isShowingSessionList = false

    package var chatSessionID: String? {
        chatSession?.id
    }
    @Published package var selectedProjectID: String?
    @Published package var chatInput = ""
    @Published var isChatVisible = true
    @Published private(set) var isImmersiveMode = false
    @Published private(set) var isLoading = false
    @Published private(set) var isTranslatingSelection = false
    @Published private(set) var translationResult: TranslationResult?
    @Published private(set) var translationNoticeMessage: String?
    @Published private(set) var defaultTranslationServiceKind: TranslationServiceKind = .google
    @Published public private(set) var fullTextTranslationState: FullTextTranslationState = .idle
    @Published var errorMessage: String?

    // MARK: - 笔记面板
    @Published private(set) var paperNotes: [PaperNote] = []
    @Published package private(set) var selectedNoteID: String?
    @Published package private(set) var noteContent: String = ""
    @Published var newNoteTitle: String = ""
    @Published var activeRightPanel: RightPanel = .chat
    @Published private(set) var isGeneratingSkillNote = false
    @Published private(set) var streamingSkillNotePreview = ""
    @Published private(set) var noteActionNoticeMessage: String?

    // MARK: - 区域框选截图与多模态对话附件（Wave 5）
    let snapshotScopeID = UUID().uuidString
    var mainReaderSnapshotScopeID: String { "\(snapshotScopeID)-main" }
    var splitScreenSnapshotScopeID: String { "\(snapshotScopeID)-split" }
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
    @Published var isSplitScreenVisible = false {
        didSet {
            if !isSplitScreenVisible { splitRequestToken = UUID() }
        }
    }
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
    @Published private(set) var hasUnsavedNoteChanges = false
    private var activeNoteLoadToken: UUID?
    private var activeSkillNoteToken: UUID?
    private let noteSaves = NoteSaveQueue()
    private var savedNoteContent = ""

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
    private var pendingNavigationRequest: (page: Int, recordHistory: Bool)?
    private let loadPaperForReadingUseCase: LoadPaperForReadingUseCase
    private let saveReaderStateUseCase: SaveReaderStateUseCase
    private let loadChatUseCase: LoadChatUseCase
    private let createChatSessionUseCase: CreateChatSessionUseCase
    private let saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase
    private let sendChatMessageUseCase: SendChatMessageUseCase
    private let listChatSessionsUseCase: ListChatSessionsUseCase
    private let switchChatSessionUseCase: SwitchChatSessionUseCase
    private let renameChatSessionUseCase: RenameChatSessionUseCase?
    private let generateChatSessionTitleUseCase: ChatSessionTitleGenerating?
    private let deleteChatSessionUseCase: DeleteChatSessionUseCase?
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
    private var splitRequestToken = UUID()
    private let visualContextProvider: VisualContextProvider?
    private let chatImageAttachmentUseCase: ChatImageAttachmentUseCase?
    private let loadChatPreferencesUseCase: LoadChatPreferencesUseCase?
    private let saveChatPreferencesUseCase: SaveChatPreferencesUseCase?
    private let listProjectSourceIndexStatusUseCase: ListProjectSourceIndexStatusUseCase?
    private let loadAgentToolsStatusUseCase: LoadAgentToolsStatusUseCase?
    private var chatSession: ChatSession?
    private var sendTask: Task<Void, Never>?
    private var saveConfigurationTask: Task<Void, Never>?
    private var autoTitleTasks: [String: Task<Void, Never>] = [:]
    private var backfillAutoTitleTask: Task<Void, Never>?
    private var sessionListRequest = UUID()
    private var translationTask: Task<Void, Never>?
    private var fullTextTranslationTask: Task<Void, Never>?
    private var fullTextTranslationCompletionClearTask: Task<Void, Never>?
    private var saveReaderStateTask: Task<Void, Never>?
    private var regionCaptureTask: Task<Void, Never>?
    private var capturedLocation: ProjectReadingLocation?
    private var indexWarmTask: Task<Void, Never>?
    private var generateSkillNoteTask: Task<Void, Never>?
    private var noticeClearTask: Task<Void, Never>?
    private var savePreferencesTask: Task<Void, Never>?
    private var readerStateSaveGeneration = 0
    private var lastSavedReaderState: ReaderState?
    private var attachmentSwitchToken = UUID()
    private var attachmentRefreshToken = UUID()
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
        generateChatSessionTitleUseCase: ChatSessionTitleGenerating? = nil,
        deleteChatSessionUseCase: DeleteChatSessionUseCase? = nil,
        truncateChatMessagesUseCase _: TruncateChatMessagesUseCase? = nil,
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
        resolveAttachmentFileUseCase _: ResolveAttachmentFileUseCase? = nil,
        visualContextProvider: VisualContextProvider? = nil,
        chatImageAttachmentUseCase: ChatImageAttachmentUseCase? = nil,
        loadChatPreferencesUseCase: LoadChatPreferencesUseCase? = nil,
        saveChatPreferencesUseCase: SaveChatPreferencesUseCase? = nil,
        listProjectSourceIndexStatusUseCase: ListProjectSourceIndexStatusUseCase? = nil,
        loadAgentToolsStatusUseCase: LoadAgentToolsStatusUseCase? = nil,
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
        self.generateChatSessionTitleUseCase = generateChatSessionTitleUseCase
        self.deleteChatSessionUseCase = deleteChatSessionUseCase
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
        self.visualContextProvider = visualContextProvider
        self.chatImageAttachmentUseCase = chatImageAttachmentUseCase
        self.loadChatPreferencesUseCase = loadChatPreferencesUseCase
        self.saveChatPreferencesUseCase = saveChatPreferencesUseCase
        self.listProjectSourceIndexStatusUseCase = listProjectSourceIndexStatusUseCase
        self.loadAgentToolsStatusUseCase = loadAgentToolsStatusUseCase
        self.fullTextTranslationCompletionDisplayNanoseconds = fullTextTranslationCompletionDisplayNanoseconds
        self.selectedProjectID = projectID
        if let initialPageOverride {
            self.pendingNavigationRequest = (max(0, initialPageOverride), false)
        }
    }

    package var noteSkillOptions: [BuiltInSkillTemplate] {
        ListSkillsUseCase.chatTemplates(saved: availableSkills)
    }

    package func syncLiveNoteContentIfNeeded(_ liveMarkdown: String) {
        guard selectedNoteID != nil, liveMarkdown != noteContent else {
            return
        }
        noteContent = liveMarkdown
        hasUnsavedNoteChanges = true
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
        do {
            paperNotes = try await listPaperNotesUseCase.execute(paperID: paperID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 创建新笔记
    func createNote() async {
        guard await flushPendingNoteSave() else { return }
        let token = UUID()
        activeNoteLoadToken = token
        defer { if activeNoteLoadToken == token { activeNoteLoadToken = nil } }
        do {
            let note = try await createPaperNoteUseCase.execute(paperID: paperID, title: newNoteTitle.isEmpty ? nil : newNoteTitle)
            NoteEditorScope.paperNote(note.id).remember(.outline)
            newNoteTitle = ""
            paperNotes.insert(note, at: 0)
            guard activeNoteLoadToken == token, !hasUnsavedNoteChanges else { return }
            selectedNoteID = note.id
            savedNoteContent = ""
            noteContent = ""
            hasUnsavedNoteChanges = false
            noteLoadRequest = NoteLoadRequest(markdown: "")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 选中笔记并加载内容
    @discardableResult
    func selectNote(_ noteID: String) async -> Bool {
        guard selectedNoteID != noteID else {
            return true
        }
        guard await flushPendingNoteSave() else { return false }

        let token = UUID()
        activeNoteLoadToken = token
        defer { if activeNoteLoadToken == token { activeNoteLoadToken = nil } }
        do {
            let (_, content) = try await loadPaperNoteContentUseCase.execute(noteID: noteID)
            guard activeNoteLoadToken == token, !hasUnsavedNoteChanges else { return false }
            savedNoteContent = content
            selectedNoteID = noteID
            noteContent = content
            hasUnsavedNoteChanges = false
            noteLoadRequest = NoteLoadRequest(markdown: content)
            return true
        } catch {
            guard activeNoteLoadToken == token else {
                return false
            }
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// 退出单条笔记编辑，返回笔记目录（先刷写待保存修改）
    package func closeNoteEditor() async {
        activeNoteLoadToken = nil
        guard await flushPendingNoteSave() else { return }
        savedNoteContent = ""
        selectedNoteID = nil
        noteContent = ""
        hasUnsavedNoteChanges = false
        noteLoadRequest = nil
    }

    /// 刷新尚未落盘的防抖笔记保存
    @discardableResult
    func flushPendingNoteSave() async -> Bool {
        guard hasUnsavedNoteChanges || noteSaveTask != nil else { return true }
        return await saveCurrentNote() && !hasUnsavedNoteChanges
    }

    @discardableResult
    func saveCurrentNote() async -> Bool {
        noteSaveTask?.cancel()
        noteSaveTask = nil
        return await noteSaves.perform { [self] in
            guard let noteID = selectedNoteID else { return false }
            let content = noteContent
            do {
                let updated = try await updatePaperNoteUseCase.execute(
                    noteID: noteID, title: nil, content: content, replacing: savedNoteContent
                )
                guard selectedNoteID == noteID else { return false }
                if updated.id != noteID {
                    NoteEditorScope.paperNote(updated.id).remember(NoteEditorScope.paperNote(noteID).mode(for: content))
                    paperNotes.insert(updated, at: 0)
                    selectedNoteID = updated.id
                    showTransientNotice("其他标签已修改原笔记，当前内容已保存到冲突副本")
                } else if let index = paperNotes.firstIndex(where: { $0.id == noteID }) {
                    paperNotes[index] = updated
                }
                savedNoteContent = content
                hasUnsavedNoteChanges = noteContent != content
                return true
            } catch {
                hasUnsavedNoteChanges = true
                errorMessage = error.localizedDescription
                return false
            }
        }
    }

    /// 重命名笔记标题（不改动正文内容）
    func renameNote(_ noteID: String, title: String) async {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        // 自动保存也会更新笔记元数据，串行执行，避免旧标题覆盖刚提交的改名。
        _ = await noteSaves.perform { [self] in
            do {
                let updated = try await updatePaperNoteUseCase.execute(
                    noteID: noteID, title: trimmedTitle, content: nil
                )
                if let idx = paperNotes.firstIndex(where: { $0.id == noteID }) {
                    paperNotes[idx] = updated
                }
                return true
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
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
                self?.noteSaveTask = nil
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
            guard await flushPendingNoteSave(), selectedNoteID == noteID else { return }
            activeNoteLoadToken = nil
        }
        do {
            try await deletePaperNoteUseCase.execute(noteID: noteID)
            NoteEditorScope.paperNote(noteID).forget()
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
        guard noteSkillOptions.contains(where: { $0.id == skillID }) else {
            errorMessage = "未找到指定 Skill。"
            return
        }
        guard paper != nil else {
            errorMessage = "论文尚未加载完成。"
            return
        }

        generateSkillNoteTask?.cancel()
        isGeneratingSkillNote = true
        let token = UUID()
        activeSkillNoteToken = token
        let originalNoteID = selectedNoteID
        let originalContent = noteContent
        streamingSkillNotePreview = ""
        let paperID = self.paperID
        let page = currentPage
        let projectID = selectedProjectID
        let modelProfileID = selectedModelProfileID
        let effort = thinkingEffort
        let contextRefs = selectedContext.map { [ContextReference(selection: $0)] } ?? []

        generateSkillNoteTask = Task { [weak self, generatePaperNoteWithSkillUseCase] in
            defer {
                if self?.activeSkillNoteToken == token { self?.finishSkillNoteGeneration() }
            }
            do {
                guard await self?.flushPendingNoteSave() == true else { throw CancellationError() }
                try Task.checkCancellation()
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
                            guard self?.activeSkillNoteToken == token else { return }
                            self?.streamingSkillNotePreview = accumulated
                        }
                    }
                )
                try Task.checkCancellation()
                guard let self, self.activeSkillNoteToken == token else { return }
                NoteEditorScope.paperNote(generated.note.id).remember(.outline)
                self.paperNotes.removeAll { $0.id == generated.note.id }
                self.paperNotes.insert(generated.note, at: 0)
                // 不抢走生成期间切换或编辑的笔记。
                if self.selectedNoteID == originalNoteID, self.noteContent == originalContent, self.activeNoteLoadToken == nil,
                   await self.flushPendingNoteSave(), self.activeSkillNoteToken == token,
                   self.selectedNoteID == originalNoteID, self.noteContent == originalContent, self.activeNoteLoadToken == nil {
                    self.selectedNoteID = generated.note.id
                    self.savedNoteContent = generated.content
                    self.noteContent = generated.content
                    self.noteLoadRequest = NoteLoadRequest(markdown: generated.content)
                    self.activeRightPanel = .notes
                } else if self.activeSkillNoteToken == token {
                    self.showTransientNotice("已生成笔记「\(generated.note.title)」")
                }
            } catch is CancellationError {
                return
            } catch {
                if self?.activeSkillNoteToken == token { self?.errorMessage = error.localizedDescription }
            }
        }
    }

    private func finishSkillNoteGeneration() {
        activeSkillNoteToken = nil
        generateSkillNoteTask = nil
        isGeneratingSkillNote = false
        streamingSkillNotePreview = ""
    }

    func cancelSkillNoteGeneration() {
        generateSkillNoteTask?.cancel()
        finishSkillNoteGeneration()
    }

    deinit {
        sendTask?.cancel()
        regionCaptureTask?.cancel()
        translationTask?.cancel()
        fullTextTranslationTask?.cancel()
        fullTextTranslationCompletionClearTask?.cancel()
        saveReaderStateTask?.cancel()
        indexWarmTask?.cancel()
        noteSaveTask?.cancel()
        generateSkillNoteTask?.cancel()
        noticeClearTask?.cancel()
        savePreferencesTask?.cancel()
        autoTitleTasks.values.forEach { $0.cancel() }
        backfillAutoTitleTask?.cancel()
    }

    public func load(embeddedInProject: Bool = false) async {
        isLoading = true
        defer {
            isLoading = false
            applyPendingNavigationIfReady()
        }

        do {
            let bundle = try await loadPaperForReadingUseCase.execute(
                paperID: paperID,
                attachmentID: attachmentID
            )
            try Task.checkCancellation()
            paper = bundle.paper
            attachment = bundle.attachment
            allAttachments = bundle.attachments
            documentURL = bundle.fileURL
            lastSavedReaderState = bundle.readerState
            currentPage = max(0, pendingNavigationRequest?.page ?? initialPageOverride ?? bundle.readerState?.currentPage ?? 0)
            if embeddedInProject, bundle.attachment.previewKind == .pdf, pendingNavigationRequest == nil {
                pendingNavigationRequest = (currentPage, false)
            }
            zoomScale = bundle.readerState?.zoomScale ?? 1.0

            if !embeddedInProject { await loadNotes() }
            await reloadAnnotations()
            await reloadFallbackOutline()
            await reloadTranslationSettings()
            try Task.checkCancellation()
            // 嵌入模式的会话、技能、笔记和检索预热由项目统一编排。
            guard !embeddedInProject else { return }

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
                    if chatSession == nil, !isChangingChat, selectedProjectID == initialProjectID {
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
            if chatSession == nil, !isChangingChat, selectedProjectID == nil, mainProjects.count == 1 {
                selectedProjectID = mainProjects[0].id
            }
            if chatSession == nil, !isChangingChat {
                isChangingChat = true
                defer { isChangingChat = false }
                try await reloadChat()
                await reloadChatSessions()
                await refreshProjectSourceExclusionStatus(projectID: selectedProjectID)
            }
            try Task.checkCancellation()
            warmIndexesInBackground(paperID: bundle.paper.id, projectID: selectedProjectID)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func selectProjectContext(_ projectID: String?) async {
        guard !isChangingChat, selectedProjectID != projectID || chatSession == nil else { return }
        isChangingChat = true
        defer { isChangingChat = false }
        await prepareForSessionChange()
        do {
            guard let paper else { return }
            let loaded = try await loadChatUseCase.execute(
                paperID: paper.id, paperTitle: paper.title, projectID: projectID
            )
            try Task.checkCancellation()
            selectedProjectID = projectID
            hasExcludedProjectSources = false
            backfillAutoTitleTask?.cancel()
            backfillAutoTitleTask = nil
            chatSessions = []
            applyChat(loaded)
            warmIndexesInBackground(paperID: paper.id, projectID: projectID)
            try await reloadChatModelProfiles(for: loaded.session)
            await reloadChatSessions()
            await refreshProjectSourceExclusionStatus(projectID: projectID)
            await reloadSkills()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func syncRequestedProjectContext(_ requestedProjectID: String?) async {
        guard let requestedProjectID else {
            await refreshProjectContexts()
            if selectedProjectID != nil {
                await selectProjectContext(nil)
            }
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
        guard !isChangingChat, let paper else { return }
        isChangingChat = true
        defer { isChangingChat = false }
        await prepareForSessionChange()
        do {
            try Task.checkCancellation()
            let loaded = try await createChatSessionUseCase.execute(
                paperID: paper.id, paperTitle: paper.title, projectID: selectedProjectID,
                modelProfileID: selectedModelProfileID, thinkingEnabled: true, thinkingEffort: thinkingEffort
            )
            applyChat(loaded)
            isChatVisible = true
            try await reloadChatModelProfiles(for: loaded.session)
            await reloadChatSessions()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func flushReaderStateForClose() async -> Bool {
        let saved = await flushPendingNoteSave()
        await saveReaderState()
        return saved && !hasUnsavedNoteChanges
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
        // 同一附件可同时出现在项目和单篇标签。后台未改动的标签退出时不能覆盖前台更新的进度。
        if let last = lastSavedReaderState, last.attachmentID == attachmentID,
           last.currentPage == page, last.zoomScale == zoom, total == 0 || last.totalPages == total {
            return
        }
        let generation = readerStateSaveGeneration

        do {
            try await saveReaderStateUseCase.execute(
                paperID: paperID,
                attachmentID: attachmentID,
                currentPage: page,
                zoomScale: zoom,
                totalPages: total
            )
            if generation == readerStateSaveGeneration, self.attachment?.id == attachmentID {
                lastSavedReaderState = ReaderState(
                    paperID: paperID, attachmentID: attachmentID, currentPage: page,
                    zoomScale: zoom, totalPages: total, updatedAt: Date()
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func sendMessage() {
        guard !isSending, !isChangingChat else { return }
        guard let chatSession, chatSession.projectID == selectedProjectID else {
            errorMessage = "对话尚未就绪，请稍后重试。"
            return
        }
        let trimmed = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !pendingChatImages.isEmpty else { return }
        let message = ChatMessage(
            id: UUID().uuidString, sessionID: chatSession.id, role: .user,
            content: trimmed.isEmpty ? "请结合附带的论文截图回答或解释关键信息。" : trimmed,
            contextRefs: pendingContextRefs, attachments: pendingChatImages, createdAt: Date()
        )
        startStreamingSend(ChatTurn(user: message, prior: messages))
    }

    private func startStreamingSend(_ turn: ChatTurn) {
        guard !isChangingChat, var session = chatSession, session.projectID == selectedProjectID,
              conversation.begin(turn, sessionID: session.id) else { return }
        if turn.replaced.isEmpty { currentDraft = ChatDraft(text: "") }
        session.modelProfileID = selectedModelProfileID
        session.thinkingEnabled = true
        session.thinkingEffort = thinkingEffort
        session.selectedSkillID = selectedSkillID
        chatSession = session
        persistLastChatPreferences(
            modelProfileID: selectedModelProfileID,
            updateModelProfileID: selectedModelProfileID != nil, thinkingEffort: thinkingEffort
        )
        sendTask = turn.send(
            using: sendChatMessageUseCase, session: session, currentPage: currentPage,
            attachmentID: attachment?.id ?? attachmentID, allowToolCalls: allowToolCalls,
            previouslyOfferedTools: previouslyOfferedTools,
            receive: { [weak self] event in
                guard let self, self.chatSession?.id == turn.user.sessionID else { return }
                self.conversation.receive(event, for: turn)
            },
            finish: { [weak self] error in
                guard let self, self.conversation.isCurrent(turn) else { return }
                var draft = self.currentDraft
                self.conversation.finish(turn, draft: &draft)
                self.currentDraft = draft
                self.sendTask = nil
                if let error { self.errorMessage = error }
                if let currentSession = self.chatSession, currentSession.id == turn.user.sessionID {
                    if self.messages.count > turn.prior.count {
                        let now = Date()
                        self.chatSession?.updatedAt = now
                        if let index = self.chatSessions.firstIndex(where: { $0.id == currentSession.id }) {
                            self.chatSessions[index].updatedAt = now
                        }
                    }
                    self.scheduleAutoTitleIfNeeded(for: currentSession, messages: self.messages)
                }
            }
        )
    }

    package func regenerateAssistantMessage(_ messageID: String) async {
        guard !isSending, let turn = ChatTurn(retrying: messageID, in: messages) else { return }
        startStreamingSend(turn)
    }

    package func editAndResendUserMessage(_ messageID: String, newContent: String) async {
        guard !isSending,
              let turn = ChatTurn(retrying: messageID, in: messages, editedContent: newContent) else { return }
        startStreamingSend(turn)
    }

    func renameChatSession(_ sessionID: String, title: String) async {
        guard let renameChatSessionUseCase else { return }
        autoTitleTasks.removeValue(forKey: sessionID)?.cancel()
        do {
            let updatedTitle = try await renameChatSessionUseCase.execute(sessionID: sessionID, title: title)
            applyGeneratedChatTitle(updatedTitle, for: sessionID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteChatSession(_ sessionID: String) async {
        guard !isSending, !isChangingChat, let deleteChatSessionUseCase,
              chatSessions.contains(where: { $0.id == sessionID }) else { return }
        autoTitleTasks.removeValue(forKey: sessionID)?.cancel()
        isChangingChat = true
        defer { isChangingChat = false }
        await prepareForSessionChange()
        do {
            try await deleteChatSessionUseCase.execute(sessionID: sessionID)
            chatSessions.removeAll { $0.id == sessionID }
            drafts[sessionID] = nil
            if chatSession?.id == sessionID {
                chatSession = nil
                conversation = ChatTurnState()
                currentDraft = ChatDraft(text: "")
                try await reloadChat()
                await reloadChatSessions()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    package func saveMessageToCurrentNote(_ content: String) async -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let block = "### AI 回答摘录\n\n\(trimmed)"
        return await appendMarkdownToCurrentNote(titleSuggestion: "阅读摘录与对话", markdown: block, switchToNotesPanel: false)
    }

    func clipSelectionToCurrentNote() async {
        guard let selectedContext, selectedContext.paperID == paperID else { return }
        let quote = selectedContext.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty else { return }
        let page = ProjectSourceLink.pageMarkdown(
            paperID: paperID, attachmentID: selectedContext.attachmentID ?? attachment?.id,
            pageIndex: selectedContext.pageRange?.lowerBound ?? currentPage
        )
        var lines = quote
            .components(separatedBy: .newlines)
            .map { "> \($0)" }
            .joined(separator: "\n")
        lines += "\n>\n> —— \(page)"
        if let translation = translationResult?.translatedText.trimmingCharacters(in: .whitespacesAndNewlines),
           !translation.isEmpty {
            lines += "\n\n**译文**：\(translation)"
        }
        await appendMarkdownToCurrentNote(titleSuggestion: "论文划词摘录", markdown: lines, switchToNotesPanel: false)
    }

    @discardableResult
    private func appendMarkdownToCurrentNote(
        titleSuggestion: String,
        markdown: String,
        switchToNotesPanel: Bool
    ) async -> Bool {
        do {
            if selectedNoteID == nil {
                if let firstNote = paperNotes.first {
                    guard await selectNote(firstNote.id) else {
                        return false
                    }
                } else {
                    let note = try await createPaperNoteUseCase.execute(paperID: paperID, title: titleSuggestion)
                    NoteEditorScope.paperNote(note.id).remember(.outline)
                    paperNotes.insert(note, at: 0)
                    selectedNoteID = note.id
                    savedNoteContent = ""
                    noteContent = ""
                }
            }
            let separator = noteContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
            noteContent += separator + markdown
            noteLoadRequest = NoteLoadRequest(markdown: noteContent)
            hasUnsavedNoteChanges = true
            guard await saveCurrentNote() else {
                return false
            }
            if switchToNotesPanel {
                activeRightPanel = .notes
                isChatVisible = true
            }
            let noteTitle = paperNotes.first(where: { $0.id == selectedNoteID })?.title ?? "当前笔记"
            showTransientNotice("已保存到「\(noteTitle)」")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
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

    package func stopSending() {
        guard isSending, !isStopping else { return }
        conversation.stop()
        sendTask?.cancel()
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
                    .execute(paperID: currentPaperID, attachmentID: currentAttachmentID, recordOpen: false)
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
                    NotificationCenter.default.post(name: .paperReaderAttachmentsDidChange, object: nil,
                                                    userInfo: ["paperID": currentPaperID])
                    NotificationCenter.default.post(name: .paperReaderLibraryDidChange, object: nil)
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
        if contentKind != .pdf, let primary = allAttachments.first(where: { $0.role == .paper }) {
            Task { await switchAttachment(primary.id, targetPage: pageIndex) }
        } else {
            navigateToPage(pageIndex, recordHistory: true)
        }
    }

    package func navigateToPage(_ pageIndex: Int, recordHistory: Bool = true) {
        guard pageCount > 0, documentURL != nil, !isLoading else {
            pendingNavigationRequest = (max(0, pageIndex), recordHistory)
            return
        }
        pendingNavigationRequest = nil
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

    package func applyPendingNavigationIfReady() {
        guard let request = pendingNavigationRequest,
              pageCount > 0,
              documentURL != nil,
              !isLoading else {
            return
        }
        pendingNavigationRequest = nil
        navigateToPage(request.page, recordHistory: request.recordHistory)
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

    func openReadingLocation(_ location: ProjectReadingLocation) async {
        guard location.paperID == paperID,
              let targetID = location.attachmentID ?? paper?.mainAttachmentID,
              let target = allAttachments.first(where: { $0.id == targetID && $0.paperID == paperID }) else {
            errorMessage = "在当前论文中找不到这份来源文件。"
            return
        }
        await switchAttachment(target.id, targetPage: target.previewKind == .pdf ? location.pageIndex : nil)
    }

    func openCitation(_ entry: ChatContextTraceEntry) {
        if entry.paperID == nil, let page = entry.pageStart {
            jumpToPage(page)
            return
        }
        if entry.paperID == paper?.id {
            if let targetAttachmentID = entry.attachmentID, targetAttachmentID != attachment?.id {
                let targetPage = entry.pageStart
                Task { @MainActor [weak self] in
                    await self?.switchAttachment(targetAttachmentID, targetPage: targetPage)
                }
                return
            }
            if let pageStart = entry.pageStart {
                jumpToPage(pageStart)
            } else if entry.sourceType == .paperAnnotations {
                isLeftDrawerVisible = true
                leftDrawerTab = .annotations
            } else {
                showTransientNotice("当前来源已打开")
            }
            return
        }
        if let targetPaperID = entry.paperID {
            onOpenCitationPaper?(targetPaperID, entry.attachmentID, entry.pageStart)
        }
    }

    // MARK: - 附件切换、标注、书签、查找与对照分屏

    func switchAttachment(_ newAttachmentID: String, targetPage: Int? = nil) async {
        let token = UUID()
        attachmentSwitchToken = token
        if attachment?.id == newAttachmentID {
            if let targetPage {
                navigateToPage(targetPage, recordHistory: true)
            }
            return
        }
        await saveReaderState()
        guard token == attachmentSwitchToken, !Task.isCancelled else { return }
        do {
            let bundle = try await loadPaperForReadingUseCase.execute(
                paperID: paperID,
                attachmentID: newAttachmentID
            )
            guard token == attachmentSwitchToken, !Task.isCancelled else { return }
            closeFindBar()
            attachmentID = bundle.attachment.id
            lastSavedReaderState = bundle.readerState
            attachment = bundle.attachment
            allAttachments = bundle.attachments
            pageCount = 0
            documentURL = bundle.fileURL
            if let targetPage, bundle.attachment.previewKind == .pdf {
                let normalized = max(0, targetPage)
                pendingNavigationRequest = (normalized, false)
                currentPage = normalized
            } else {
                pendingNavigationRequest = nil
                currentPage = bundle.readerState?.currentPage ?? 0
            }
            zoomScale = bundle.readerState?.zoomScale ?? 1.0
            outlineItems = []
            fallbackOutlineItems = []
            annotations = []
            navBackStack = []
            navForwardStack = []
            clearSelection()
            dismissAnnotationPopover()
            if bundle.attachment.previewKind != .pdf {
                exitImmersiveMode()
            }
            await reloadAnnotations()
            await reloadFallbackOutline()
            applyPendingNavigationIfReady()
        } catch {
            guard token == attachmentSwitchToken, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    func applyExternalPaperTitle(_ newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var currentPaper = paper, currentPaper.title != trimmed else {
            return
        }
        currentPaper.title = trimmed
        paper = currentPaper
    }

    func refreshAttachmentsAfterExternalChange(deletedAttachmentID: String?) async {
        let token = UUID()
        attachmentRefreshToken = token
        let originalID = attachment?.id
        do {
            let requestedAttachmentID = (deletedAttachmentID != nil && attachment?.id == deletedAttachmentID)
                ? nil
                : attachment?.id
            let bundle = try await loadPaperForReadingUseCase.execute(
                paperID: paperID,
                attachmentID: requestedAttachmentID, recordOpen: false
            )
            guard token == attachmentRefreshToken, attachment?.id == originalID, !Task.isCancelled else { return }
            paper = bundle.paper
            allAttachments = bundle.attachments
            if attachment?.id != bundle.attachment.id || documentURL != bundle.fileURL {
                closeFindBar()
                attachmentID = bundle.attachment.id
                lastSavedReaderState = bundle.readerState
                attachment = bundle.attachment
                pageCount = 0
                documentURL = bundle.fileURL
                pendingNavigationRequest = nil
                currentPage = bundle.readerState?.currentPage ?? 0
                zoomScale = bundle.readerState?.zoomScale ?? 1.0
                outlineItems = []
                fallbackOutlineItems = []
                annotations = []
                navBackStack = []
                navForwardStack = []
                clearSelection()
                dismissAnnotationPopover()
                if bundle.attachment.previewKind != .pdf {
                    exitImmersiveMode()
                }
                await reloadAnnotations()
                await reloadFallbackOutline()
                applyPendingNavigationIfReady()
            }
        } catch {
            // 外部同步失败时不打断当前阅读会话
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
            let requestedID = attachment?.id
            let loaded = try await listPaperAnnotationsUseCase.execute(
                paperID: paperID,
                attachmentID: requestedID
            )
            guard attachment?.id == requestedID else { return }
            annotations = loaded
        } catch {
            // 静默失败
        }
    }

    func reloadFallbackOutline() async {
        guard let loadPaperSectionsUseCase,
              let attID = attachment?.id else {
            return
        }
        let items = await loadPaperSectionsUseCase.execute(paperID: paperID, attachmentID: attID)
        guard attachment?.id == attID else { return }
        fallbackOutlineItems = items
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
        guard activeAnnotationPopoverID != nil || activeAnnotationPopoverAnchorRect != nil else { return }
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
            showTransientNotice("当前暂无可汇总的标注或书签")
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
        guard searchState.isVisible, !searchState.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              searchState.isSearching || current != searchState.currentMatchIndex || total != searchState.totalMatches else { return }
        searchState = PDFSearchState(
            query: searchState.query, currentMatchIndex: current, totalMatches: total, isVisible: true
        )
    }

    func resolveChatImageURL(relativePath: String) -> URL? {
        chatImageAttachmentUseCase?.resolveURL(relativePath: relativePath)
    }

    func removePendingChatImage(id: String) {
        pendingChatImages.removeAll { $0.id == id }
    }

    func toggleRegionCropMode() {
        if isRegionCropMode { cancelRegionCrop() }
        else { isRegionCropMode = true }
    }

    func cancelRegionCrop() {
        isRegionCropMode = false
        resetRegionSelection()
    }

    func resetRegionSelection() {
        regionCaptureTask?.cancel()
        regionCaptureTask = nil
        capturedRegionPNGData = nil
        capturedLocation = nil
        regionCaptureRequest = nil
    }

    func didCaptureRegionImage(_ data: Data?, fallbackNormalizedRect: NormalizedPDFRect? = nil) {
        resetRegionSelection()
        capturedLocation = ProjectReadingLocation(paperID: paperID, attachmentID: attachment?.id, pageIndex: currentPage)
        if let data, !data.isEmpty {
            capturedRegionPNGData = data
            return
        }
        guard let fallbackNormalizedRect,
              let visualContextProvider else {
            errorMessage = "截图失败，请重新框选。"
            return
        }
        let pid = paperID
        let attID = attachment?.id
        let page = currentPage
        regionCaptureTask = Task { [weak self] in
            do {
                let png = try await visualContextProvider.readerCropPNG(
                    paperID: pid,
                    attachmentID: attID,
                    pageIndex: page,
                    normalizedRect: fallbackNormalizedRect
                )
                try Task.checkCancellation()
                guard let self, isRegionCropMode, attachment?.id == attID else { return }
                capturedRegionPNGData = png
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self?.isRegionCropMode == true else { return }
                self?.errorMessage = error.localizedDescription
            }
        }
    }

    func attachCapturedRegionToChat() {
        guard let data = capturedRegionPNGData else { return }
        if addChatImage(data, caption: "第 \((capturedLocation?.pageIndex ?? currentPage) + 1) 页框选截图") {
            cancelRegionCrop()
        }
    }

    @discardableResult
    func addChatImage(_ data: Data, caption: String? = nil) -> Bool {
        guard !data.isEmpty, data.count <= 32 * 1024 * 1024 else {
            errorMessage = "请选择不超过 32 MB 的有效图片。"
            return false
        }
        guard let chatImageAttachmentUseCase else {
            errorMessage = "图片附件服务不可用。"
            return false
        }
        guard !isChangingChat else {
            errorMessage = "正在切换对话，请稍后再添加图片。"
            return false
        }
        do {
            let saved = try chatImageAttachmentUseCase.saveImage(
                data: data,
                paperID: paperID,
                caption: caption
            )
            pendingChatImages.append(saved)
            activeRightPanel = .chat
            isChatVisible = true
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func insertCapturedRegionIntoNote() async {
        guard let data = capturedRegionPNGData else {
            return
        }
        let base64 = data.base64EncodedString()
        let page = capturedLocation?.pageIndex ?? currentPage
        let source = ProjectSourceLink.pageMarkdown(
            paperID: paperID, attachmentID: capturedLocation?.attachmentID ?? attachment?.id, pageIndex: page
        )
        let markdown = "![第 \(page + 1) 页截图](data:image/png;base64,\(base64))\n\n> 来源：\(source)"
        cancelRegionCrop()
        await appendMarkdownToCurrentNote(
            titleSuggestion: "图表截图摘录",
            markdown: markdown,
            switchToNotesPanel: true
        )
    }

    func loadSplitScreenLibraryPapers() async {
        guard let listPapersUseCase else { return }
        do {
            let papers = try await listPapersUseCase.execute()
            guard isSplitScreenVisible, !Task.isCancelled else { return }
            splitScreenLibraryPapers = papers
        } catch {
            guard isSplitScreenVisible, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    func toggleSplitScreen() async {
        isSplitScreenVisible.toggle()
        guard isSplitScreenVisible, splitScreenDocumentURL == nil else { return }
        if let alternate = allAttachments.first(where: { $0.id != attachment?.id && $0.previewKind == .pdf }) {
            await loadSplitScreenAttachment(alternate)
        } else if let attachment, let documentURL {
            splitScreenPaper = paper
            splitScreenAttachment = attachment
            splitScreenDocumentURL = documentURL
            splitScreenPage = currentPage
            splitScreenPageCount = pageCount
            splitScreenZoomScale = zoomScale
        }
    }

    func loadSplitScreenAttachment(_ target: Attachment) async {
        guard target.paperID == paperID else { return }
        await loadSplitScreenDocument(paperID: target.paperID, attachmentID: target.id)
    }

    func loadSplitScreenPaper(_ target: Paper) async {
        await loadSplitScreenDocument(paperID: target.id, attachmentID: nil)
    }

    private func loadSplitScreenDocument(paperID: String, attachmentID: String?) async {
        guard isSplitScreenVisible else { return }
        let token = UUID()
        splitRequestToken = token
        do {
            let bundle = try await loadPaperForReadingUseCase.execute(
                paperID: paperID, attachmentID: attachmentID, recordOpen: false
            )
            guard token == splitRequestToken, !Task.isCancelled else { return }
            guard bundle.attachment.previewKind == .pdf else {
                throw AppError.validation("分屏对照需要 PDF 文件。")
            }
            guard splitScreenAttachment?.id != bundle.attachment.id || splitScreenDocumentURL != bundle.fileURL else { return }
            splitScreenPaper = bundle.paper
            splitScreenAttachment = bundle.attachment
            splitScreenDocumentURL = bundle.fileURL
            splitScreenPage = bundle.readerState?.currentPage ?? 0
            splitScreenPageCount = bundle.readerState?.totalPages ?? 0
            splitScreenZoomScale = bundle.readerState?.zoomScale ?? 1
        } catch {
            guard token == splitRequestToken, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private var currentDraft: ChatDraft {
        get { ChatDraft(text: chatInput, references: pendingContextRefs, images: pendingChatImages) }
        set {
            chatInput = newValue.text
            pendingContextRefs = newValue.references
            pendingChatImages = newValue.images
        }
    }

    private func prepareForSessionChange() async {
        isShowingSessionList = false
        sessionListRequest = UUID()
        stopSending()
        await sendTask?.value
        await saveConfigurationTask?.value
        await savePreferencesTask?.value
    }

    private func applyChat(_ loaded: LoadedChat) {
        if let previous = chatSession?.id, previous != loaded.session.id {
            drafts[previous] = currentDraft.isEmpty ? nil : currentDraft
        }
        if chatSession?.id != loaded.session.id {
            currentDraft = drafts.removeValue(forKey: loaded.session.id) ?? ChatDraft(text: "")
        }
        chatSession = loaded.session
        conversation = ChatTurnState(messages: loaded.messages)
        selectedModelProfileID = loaded.session.modelProfileID
        thinkingEffort = loaded.session.thinkingEffort
        selectedSkillID = loaded.session.selectedSkillID
    }

    private func reloadChat() async throws {
        guard let paper else { return }
        let loaded = try await loadChatUseCase.execute(
            paperID: paper.id, paperTitle: paper.title, projectID: selectedProjectID
        )
        applyChat(loaded)
        try await reloadChatModelProfiles(for: loaded.session)
        await reloadSkills()
    }

    private func reloadChatSessions() async {
        guard let paper else { return }
        let request = UUID()
        sessionListRequest = request
        let projectID = selectedProjectID
        do {
            let sessions = try await listChatSessionsUseCase.execute(paperID: paper.id, projectID: projectID)
            guard sessionListRequest == request, selectedProjectID == projectID else { return }
            chatSessions = sessions
            scheduleAutoTitleBackfillIfNeeded(for: sessions)
        } catch {
            if sessionListRequest == request, isShowingSessionList { errorMessage = error.localizedDescription }
        }
    }

    private func applyGeneratedChatTitle(_ title: String, for sessionID: String) {
        if let index = chatSessions.firstIndex(where: { $0.id == sessionID }) {
            chatSessions[index].title = title
        }
        if chatSession?.id == sessionID {
            chatSession?.title = title
        }
    }

    private func scheduleAutoTitleIfNeeded(for session: ChatSession, messages: [ChatMessage]) {
        guard let generateChatSessionTitleUseCase else { return }
        guard ChatSessionTitlePolicy.isDefaultTitle(session.title) else { return }
        guard messages.contains(where: {
            $0.role == .assistant && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else {
            return
        }
        guard autoTitleTasks[session.id] == nil else { return }
        let preferredModelProfileID = selectedModelProfileID ?? session.modelProfileID
        autoTitleTasks[session.id] = Task { [weak self] in
            defer { self?.autoTitleTasks[session.id] = nil }
            let updatedTitle = await generateChatSessionTitleUseCase.executeIfNeeded(
                session: session,
                messages: messages,
                preferredModelProfileID: preferredModelProfileID
            )
            guard !Task.isCancelled, let updatedTitle else { return }
            self?.applyGeneratedChatTitle(updatedTitle, for: session.id)
        }
    }

    private func scheduleAutoTitleBackfillIfNeeded(for sessions: [ChatSession]) {
        guard let generateChatSessionTitleUseCase else { return }
        let activeStreamingSessionID = isSending ? chatSession?.id : nil
        let candidates = sessions.filter { session in
            ChatSessionTitlePolicy.isDefaultTitle(session.title)
                && autoTitleTasks[session.id] == nil
                && session.id != activeStreamingSessionID
        }
        guard !candidates.isEmpty else { return }
        backfillAutoTitleTask?.cancel()
        let preferredModelProfileID = selectedModelProfileID
        backfillAutoTitleTask = Task { [weak self] in
            let applyTitle: @MainActor @Sendable (String, String) -> Void = { [weak self] sessionID, title in
                self?.applyGeneratedChatTitle(title, for: sessionID)
            }
            _ = await generateChatSessionTitleUseCase.backfillDefaultTitlesIfNeeded(
                sessions: candidates,
                preferredModelProfileID: preferredModelProfileID,
                maxCount: 8,
                onTitleUpdated: { sessionID, title in
                    await applyTitle(sessionID, title)
                }
            )
            guard !Task.isCancelled else { return }
            self?.backfillAutoTitleTask = nil
        }
    }

    func toggleChatHistoryList() async {
        guard !isChangingChat else { return }
        isShowingSessionList.toggle()
        if isShowingSessionList { await reloadChatSessions() }
    }

    public func switchToSession(_ sessionID: String) async {
        guard !isChangingChat else { return }
        isShowingSessionList = false
        guard sessionID != chatSession?.id else { return }
        isChangingChat = true
        defer { isChangingChat = false }
        await prepareForSessionChange()
        do {
            try Task.checkCancellation()
            let loaded = try await switchChatSessionUseCase.execute(
                sessionID: sessionID, scope: .paper, paperID: paperID, projectID: selectedProjectID
            )
            try Task.checkCancellation()
            applyChat(loaded)
            try await reloadChatModelProfiles(for: loaded.session)
            await reloadSkills()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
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

        let previous = saveConfigurationTask
        saveConfigurationTask = Task { [weak self, saveChatSessionConfigurationUseCase] in
            await previous?.value
            do {
                try await saveChatSessionConfigurationUseCase.execute(
                    sessionID: chatSession.id,
                    modelProfileID: modelProfileID,
                    thinkingEnabled: true,
                    thinkingEffort: effort,
                    selectedSkillID: selectedSkillID
                )
            } catch {
                guard self?.chatSession?.id == chatSession.id else { return }
                self?.errorMessage = error.localizedDescription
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

    func reloadSkills(allowClearingSelection: Bool = true) async {
        do {
            availableSkills = try await listSkillsUseCase.execute()
            if allowClearingSelection,
               let currentSkillID = selectedSkillID,
               !availableSkills.contains(where: { $0.id == currentSkillID }) {
                selectedSkillID = nil
                persistChatConfiguration()
            }
        } catch {
            // ignore
        }
        await refreshAgentToolsStatus()
    }

    func refreshAgentToolsStatus() async {
        guard let loadAgentToolsStatusUseCase else {
            return
        }
        let sessionForContext = chatSession ?? ChatSession(
            id: "preview-\(paperID)",
            paperID: paper?.id ?? paperID,
            projectID: selectedProjectID,
            sessionScope: .paper,
            title: paper?.title ?? "",
            createdAt: Date(),
            updatedAt: Date()
        )
        let context = LLMToolExecutionContext(
            session: sessionForContext,
            currentPage: currentPage,
            currentAttachmentID: attachment?.id ?? attachmentID,
            projectID: selectedProjectID ?? chatSession?.projectID,
            contextRefs: pendingContextRefs
        )
        let refreshID = UUID()
        toolsRefreshID = refreshID
        let summary = await loadAgentToolsStatusUseCase.execute(context: context)
        guard !Task.isCancelled, refreshID == toolsRefreshID, selectedProjectID == context.projectID else { return }
        previouslyOfferedTools.formUnion(summary.availableTools.map(\.name))
        agentToolsSummary = summary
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
            return "正在调用工具检索"
        case .organizingAnswer:
            return "正在组织回答"
        }
    }
}
