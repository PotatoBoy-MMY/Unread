//
//  ProjectDetailViewModel.swift
//  PaperReaderCore
//
//  作用：管理项目详情页的状态编排，包括项目信息编辑/删除、项目论文增删排序、来源 RAG 索引管理、项目级笔记、导出与项目级多篇 AI 对话。
//  运行：由 ProjectDetailView 以 @StateObject 持有。
//  输入：projectID 与 AppContainer 注入的项目、索引、对话及导出用例。
//  输出：发布项目论文列表、各论文索引状态、笔记负载请求与项目多篇流式对话状态。
//  注意事项：项目多篇对话采用 sessionScope = .project，通过 DefaultContextBuilder 自动汇聚项目内未排除文献。
//

import Foundation

@MainActor
final class ProjectDetailViewModel: ObservableObject {
    @Published private(set) var project: ResearchProject?
    @Published private(set) var projectPapers: [Paper] = []
    @Published private(set) var projectPaperRefs: [ProjectPaperRef] = []
    @Published private(set) var allPapers: [Paper] = []
    @Published private(set) var folders: [Folder] = []
    @Published private(set) var addPaperCandidates: [Paper] = []
    @Published private(set) var isLoadingAddPaperCandidates = false
    @Published private(set) var isAddingPapers = false
    @Published var selectedPaperIDsToAdd: Set<String> = []
    @Published var selectedAddPaperFolderID: String?
    @Published var paperSearchText = ""
    @Published var isEditingProject = false
    @Published var editingProjectName = ""
    @Published var editingProjectDescription = ""
    @Published private(set) var isSavingProjectEdit = false
    @Published private(set) var isDeletingProject = false
    @Published var noteContent = ""
    @Published private(set) var noteLoadRequest: NoteLoadRequest?
    @Published private(set) var noteStatusMessage: String?
    @Published private(set) var sourceIndexStatusesByPaperID: [String: [ProjectSourceIndexStatus]] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var isSavingNote = false
    @Published private(set) var isWarmingIndexes = false
    @Published private(set) var rebuildingPaperIDs: Set<String> = []
    @Published var errorMessage: String?
    @Published private(set) var actionNoticeMessage: String?

    // MARK: - 项目多篇对话
    @Published var isChatDrawerVisible = true
    @Published private(set) var chatSession: ChatSession?
    @Published private var conversation = ChatTurnState()
    private var drafts: [String: ChatDraft] = [:]
    var chatMessages: [ChatMessage] { conversation.messages }
    var isSending: Bool { conversation.isSending }
    var isStopping: Bool { conversation.isStopping }
    var generationProgressText: String? { conversation.progress }
    var activeToolSteps: [AgentToolStep] { conversation.steps }
    @Published private(set) var chatSessions: [ChatSession] = []
    @Published var isShowingSessionList = false
    @Published var draft = ChatDraft(text: "")
    var chatInput: String {
        get { draft.text }
        set { draft.text = newValue }
    }
    @Published private(set) var isChangingChat = false
    @Published private(set) var agentToolsSummary: AgentToolsSummary = .empty
    private var previouslyOfferedTools: Set<String> = []
    private var toolsRefreshID = UUID()
    @Published var allowToolCalls: Bool = true
    @Published private(set) var availableChatModelProfiles: [ModelProfile] = []
    @Published private(set) var selectedModelProfileID: String?
    @Published private(set) var thinkingEffort: LLMThinkingEffort = .defaultEffort
    @Published private(set) var availableSkills: [Skill] = []
    @Published private(set) var selectedSkillID: String?

    let projectID: String
    private let loadProjectDetailUseCase: LoadProjectDetailUseCase
    private let updateProjectUseCase: UpdateProjectUseCase?
    private let deleteProjectUseCase: DeleteProjectUseCase?
    private let listPapersUseCase: ListPapersUseCase
    private let listFoldersUseCase: ListFoldersUseCase
    private let listPapersInFolderUseCase: ListPapersInFolderUseCase
    private let addPaperToProjectUseCase: AddPaperToProjectUseCase
    private let addPapersToProjectUseCase: AddPapersToProjectUseCase
    private let setProjectMainPaperUseCase: SetProjectMainPaperUseCase
    private let reorderProjectPapersUseCase: ReorderProjectPapersUseCase
    private let removePaperFromProjectUseCase: RemovePaperFromProjectUseCase
    private let loadProjectNoteUseCase: LoadProjectNoteUseCase
    private let saveProjectNoteUseCase: SaveProjectNoteUseCase
    private let listProjectSourceIndexStatusUseCase: ListProjectSourceIndexStatusUseCase
    private let setProjectSourceExclusionUseCase: SetProjectSourceExclusionUseCase
    private let warmProjectTextIndexesUseCase: WarmProjectTextIndexesUseCase
    private let rebuildPaperTextIndexUseCase: RebuildPaperTextIndexUseCase
    private let loadChatUseCase: LoadChatUseCase?
    private let createChatSessionUseCase: CreateChatSessionUseCase?
    private let saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase?
    private let sendChatMessageUseCase: SendChatMessageUseCase?
    private let listChatSessionsUseCase: ListChatSessionsUseCase?
    private let switchChatSessionUseCase: SwitchChatSessionUseCase?
    private let renameChatSessionUseCase: RenameChatSessionUseCase?
    private let generateChatSessionTitleUseCase: ChatSessionTitleGenerating?
    private let deleteChatSessionUseCase: DeleteChatSessionUseCase?
    private let loadModelProfilesUseCase: LoadModelProfilesUseCase?
    private let listSkillsUseCase: ListSkillsUseCase?
    private let exportLibraryUseCase: ExportLibraryUseCase?
    private let loadChatPreferencesUseCase: LoadChatPreferencesUseCase?
    private let saveChatPreferencesUseCase: SaveChatPreferencesUseCase?
    private let loadAgentToolsStatusUseCase: LoadAgentToolsStatusUseCase?
    let chatImageAttachmentUseCase: ChatImageAttachmentUseCase?

    private var warmIndexTask: Task<Void, Never>?
    private var warmIndexToken: UUID?
    private var sourceRefreshToken = UUID()
    private var addPaperCandidatesRequestToken = UUID()
    private var sendTask: Task<Void, Never>?
    private var saveConfigurationTask: Task<Void, Never>?
    private var autoTitleTasks: [String: Task<Void, Never>] = [:]
    private var backfillAutoTitleTask: Task<Void, Never>?
    private var sessionListRequest = UUID()
    private var savePreferencesTask: Task<Void, Never>?
    private var actionNoticeTask: Task<Void, Never>?
    /// 笔记防抖保存任务
    private var noteSaveTask: Task<Void, Never>?
    private let noteSaves = NoteSaveQueue()
    @Published private(set) var hasLoadedNote = false
    @Published private(set) var isLoadingNote = false
    private var hasUnsavedNoteChanges = false

    init(
        projectID: String,
        loadProjectDetailUseCase: LoadProjectDetailUseCase,
        updateProjectUseCase: UpdateProjectUseCase? = nil,
        deleteProjectUseCase: DeleteProjectUseCase? = nil,
        listPapersUseCase: ListPapersUseCase,
        listFoldersUseCase: ListFoldersUseCase,
        listPapersInFolderUseCase: ListPapersInFolderUseCase,
        addPaperToProjectUseCase: AddPaperToProjectUseCase,
        addPapersToProjectUseCase: AddPapersToProjectUseCase,
        setProjectMainPaperUseCase: SetProjectMainPaperUseCase,
        reorderProjectPapersUseCase: ReorderProjectPapersUseCase,
        removePaperFromProjectUseCase: RemovePaperFromProjectUseCase,
        loadProjectNoteUseCase: LoadProjectNoteUseCase,
        saveProjectNoteUseCase: SaveProjectNoteUseCase,
        listProjectSourceIndexStatusUseCase: ListProjectSourceIndexStatusUseCase,
        setProjectSourceExclusionUseCase: SetProjectSourceExclusionUseCase,
        warmProjectTextIndexesUseCase: WarmProjectTextIndexesUseCase,
        rebuildPaperTextIndexUseCase: RebuildPaperTextIndexUseCase,
        loadChatUseCase: LoadChatUseCase? = nil,
        createChatSessionUseCase: CreateChatSessionUseCase? = nil,
        saveChatSessionConfigurationUseCase: SaveChatSessionConfigurationUseCase? = nil,
        sendChatMessageUseCase: SendChatMessageUseCase? = nil,
        listChatSessionsUseCase: ListChatSessionsUseCase? = nil,
        switchChatSessionUseCase: SwitchChatSessionUseCase? = nil,
        renameChatSessionUseCase: RenameChatSessionUseCase? = nil,
        generateChatSessionTitleUseCase: ChatSessionTitleGenerating? = nil,
        deleteChatSessionUseCase: DeleteChatSessionUseCase? = nil,
        loadModelProfilesUseCase: LoadModelProfilesUseCase? = nil,
        listSkillsUseCase: ListSkillsUseCase? = nil,
        exportLibraryUseCase: ExportLibraryUseCase? = nil,
        loadChatPreferencesUseCase: LoadChatPreferencesUseCase? = nil,
        saveChatPreferencesUseCase: SaveChatPreferencesUseCase? = nil,
        loadAgentToolsStatusUseCase: LoadAgentToolsStatusUseCase? = nil,
        chatImageAttachmentUseCase: ChatImageAttachmentUseCase? = nil
    ) {
        self.projectID = projectID
        self.loadProjectDetailUseCase = loadProjectDetailUseCase
        self.updateProjectUseCase = updateProjectUseCase
        self.deleteProjectUseCase = deleteProjectUseCase
        self.listPapersUseCase = listPapersUseCase
        self.listFoldersUseCase = listFoldersUseCase
        self.listPapersInFolderUseCase = listPapersInFolderUseCase
        self.addPaperToProjectUseCase = addPaperToProjectUseCase
        self.addPapersToProjectUseCase = addPapersToProjectUseCase
        self.setProjectMainPaperUseCase = setProjectMainPaperUseCase
        self.reorderProjectPapersUseCase = reorderProjectPapersUseCase
        self.removePaperFromProjectUseCase = removePaperFromProjectUseCase
        self.loadProjectNoteUseCase = loadProjectNoteUseCase
        self.saveProjectNoteUseCase = saveProjectNoteUseCase
        self.listProjectSourceIndexStatusUseCase = listProjectSourceIndexStatusUseCase
        self.setProjectSourceExclusionUseCase = setProjectSourceExclusionUseCase
        self.warmProjectTextIndexesUseCase = warmProjectTextIndexesUseCase
        self.rebuildPaperTextIndexUseCase = rebuildPaperTextIndexUseCase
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
        self.listSkillsUseCase = listSkillsUseCase
        self.exportLibraryUseCase = exportLibraryUseCase
        self.loadChatPreferencesUseCase = loadChatPreferencesUseCase
        self.saveChatPreferencesUseCase = saveChatPreferencesUseCase
        self.loadAgentToolsStatusUseCase = loadAgentToolsStatusUseCase
        self.chatImageAttachmentUseCase = chatImageAttachmentUseCase
    }

    deinit {
        warmIndexTask?.cancel()
        noteSaveTask?.cancel()
        sendTask?.cancel()
        savePreferencesTask?.cancel()
        actionNoticeTask?.cancel()
        autoTitleTasks.values.forEach { $0.cancel() }
        backfillAutoTitleTask?.cancel()
    }

    var canEditProject: Bool {
        updateProjectUseCase != nil && project != nil
    }

    var canDeleteProject: Bool {
        deleteProjectUseCase != nil && project != nil
    }

    var hasExcludedSources: Bool {
        sourceIndexStatusesByPaperID.values
            .flatMap { $0 }
            .contains(where: \.isExcluded)
    }

    var projectPaperCountSummary: String {
        let excludedCount = sourceIndexStatusesByPaperID.values
            .flatMap { $0 }
            .filter { $0.isIndexable && $0.attachmentID != nil && $0.isExcluded }
            .count
        if excludedCount > 0 {
            return "\(projectPapers.count) 篇 · 已排除 \(excludedCount) 项"
        }
        return "\(projectPapers.count) 篇"
    }

    var availablePapersToAdd: [Paper] {
        let existingIDs = Set(projectPapers.map(\.id))
        let query = paperSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return addPaperCandidates
            .filter { !existingIDs.contains($0.id) }
            .filter { paper in
                guard !query.isEmpty else { return true }
                if paper.title.lowercased().contains(query) { return true }
                if paper.authors.contains(where: { $0.lowercased().contains(query) }) { return true }
                if let year = paper.year, String(year).contains(query) { return true }
                if let venue = paper.venue?.lowercased(), venue.contains(query) { return true }
                if let doi = paper.doi?.lowercased(), doi.contains(query) { return true }
                if paper.tags.contains(where: { $0.lowercased().contains(query) }) { return true }
                return false
            }
    }

    var areAllAvailablePapersSelected: Bool {
        let candidates = availablePapersToAdd
        return !candidates.isEmpty && candidates.allSatisfy { selectedPaperIDsToAdd.contains($0.id) }
    }

    var selectedAddPaperFolderName: String {
        guard
            let selectedAddPaperFolderID,
            let folder = folders.first(where: { $0.id == selectedAddPaperFolderID })
        else {
            return "全部论文"
        }
        return folder.name
    }

    var addPaperFolderScopeRows: [ProjectAddPaperFolderScopeRow] {
        flattenedFolderRows(parentID: nil, level: 0)
    }

    var projectPaperRows: [ProjectPaperRow] {
        let refsByID = Dictionary(uniqueKeysWithValues: projectPaperRefs.map { ($0.paperID, $0) })
        let mainPaperID = project?.mainPaperID ?? ""
        let rows = projectPapers.map { paper in
            let isMain = (!mainPaperID.isEmpty && mainPaperID == paper.id) || refsByID[paper.id]?.role == .main
            return ProjectPaperRow(
                paper: paper,
                ref: refsByID[paper.id],
                isMain: isMain
            )
        }
        return rows.filter(\.isMain) + rows.filter { !$0.isMain }
    }

    func canMovePaperUp(_ paperID: String) -> Bool {
        let rows = projectPaperRows
        guard let index = rows.firstIndex(where: { $0.id == paperID }) else {
            return false
        }
        return !rows[index].isMain && index > 0 && !rows[index - 1].isMain
    }

    func canMovePaperDown(_ paperID: String) -> Bool {
        let rows = projectPaperRows
        guard let index = rows.firstIndex(where: { $0.id == paperID }) else {
            return false
        }
        return !rows[index].isMain && index < rows.count - 1
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await reloadProjectMetadata()
            try Task.checkCancellation()
            await loadNoteIfNeeded()
            try Task.checkCancellation()
            await refreshSourceIndexStatusesReportingError()
            try Task.checkCancellation()
            await reloadProjectChatIfAvailable()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadNoteIfNeeded() async {
        guard project != nil, !hasLoadedNote, !isLoadingNote, !isDeletingProject else { return }
        isLoadingNote = true
        defer { isLoadingNote = false }
        do {
            let note = try await loadProjectNoteUseCase.execute(projectID: projectID)
            try Task.checkCancellation()
            guard !hasUnsavedNoteChanges, !isDeletingProject else { return }
            if note.note == nil {
                let scope = NoteEditorScope.project(projectID)
                scope.remember(scope.mode(for: ""))
            }
            noteContent = note.content
            noteStatusMessage = nil
            noteLoadRequest = NoteLoadRequest(markdown: note.content)
            hasLoadedNote = true
        } catch is CancellationError {
            return
        } catch {
            errorMessage = "项目笔记读取失败：\(error.localizedDescription)"
        }
    }

    func beginEditingProject() {
        guard let project else { return }
        editingProjectName = project.name
        editingProjectDescription = project.description ?? ""
        isEditingProject = true
    }

    func cancelEditingProject() {
        isEditingProject = false
        editingProjectName = ""
        editingProjectDescription = ""
    }

    @discardableResult
    func saveProjectEdit() async -> Bool {
        guard !isSavingProjectEdit, let updateProjectUseCase else {
            return false
        }
        isSavingProjectEdit = true
        defer { isSavingProjectEdit = false }
        do {
            let updated = try await updateProjectUseCase.execute(
                projectID: projectID,
                name: editingProjectName,
                description: editingProjectDescription
            )
            project = updated
            cancelEditingProject()
            showActionNotice("已更新项目信息")
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func deleteCurrentProject() async -> Bool {
        guard !isDeletingProject, let deleteProjectUseCase else {
            return false
        }
        isDeletingProject = true
        defer { isDeletingProject = false }
        warmIndexTask?.cancel()
        noteSaveTask?.cancel()
        stopProjectChat()
        await sendTask?.value
        do {
            try await deleteProjectUseCase.execute(projectID: projectID)
            NoteEditorScope.project(projectID).forget()
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func reloadProjectMetadata() async throws {
        let detail = try await loadProjectDetailUseCase.execute(projectID: projectID)
        try Task.checkCancellation()
        project = detail.project
        projectPapers = detail.papers
        projectPaperRefs = detail.paperRefs
    }

    func addSelectedPaper() async {
        await addSelectedPapers()
    }

    func togglePaperSelection(_ paperID: String) {
        if selectedPaperIDsToAdd.contains(paperID) {
            selectedPaperIDsToAdd.remove(paperID)
        } else {
            selectedPaperIDsToAdd.insert(paperID)
        }
    }

    func toggleSelectAllAvailablePapers() {
        let candidateIDs = Set(availablePapersToAdd.map(\.id))
        guard !candidateIDs.isEmpty else { return }
        if candidateIDs.isSubset(of: selectedPaperIDsToAdd) {
            selectedPaperIDsToAdd.subtract(candidateIDs)
        } else {
            selectedPaperIDsToAdd.formUnion(candidateIDs)
        }
    }

    func resetAddPaperPickerState() {
        addPaperCandidatesRequestToken = UUID()
        isLoadingAddPaperCandidates = false
        paperSearchText = ""
        selectedPaperIDsToAdd = []
    }

    @discardableResult
    func addSelectedPapers() async -> Bool {
        guard !isAddingPapers, !selectedPaperIDsToAdd.isEmpty else {
            return false
        }
        isAddingPapers = true
        defer { isAddingPapers = false }
        let existingIDs = Set(projectPapers.map(\.id))
        var remaining = selectedPaperIDsToAdd.subtracting(existingIDs)
        let ordered = (addPaperCandidates + allPapers).compactMap { remaining.remove($0.id) }
        let toAdd = ordered + remaining.sorted()
        guard !toAdd.isEmpty else {
            selectedPaperIDsToAdd = []
            return true
        }
        do {
            try await addPapersToProjectUseCase.execute(
                projectID: projectID,
                paperIDs: toAdd
            )
            selectedPaperIDsToAdd = []
            try await reloadProjectMetadata()
            await refreshSourceIndexStatusesReportingError()
            showActionNotice("已添加 \(toAdd.count) 篇论文")
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func prepareAddPaperPicker() async {
        addPaperCandidates = []
        let token = UUID()
        addPaperCandidatesRequestToken = token
        isLoadingAddPaperCandidates = true
        defer {
            if addPaperCandidatesRequestToken == token {
                isLoadingAddPaperCandidates = false
            }
        }
        do {
            try await refreshAddPaperSources(requestToken: token)
        } catch is CancellationError {
            return
        } catch {
            if addPaperCandidatesRequestToken == token {
                errorMessage = error.localizedDescription
            }
        }
    }

    func selectAddPaperFolder(_ folderID: String?) async {
        guard selectedAddPaperFolderID != folderID else {
            return
        }
        selectedAddPaperFolderID = folderID
        addPaperCandidates = []
        let token = UUID()
        addPaperCandidatesRequestToken = token
        isLoadingAddPaperCandidates = true
        defer {
            if addPaperCandidatesRequestToken == token {
                isLoadingAddPaperCandidates = false
            }
        }
        do {
            try await refreshAddPaperCandidates(for: folderID, requestToken: token)
        } catch is CancellationError {
            return
        } catch {
            if addPaperCandidatesRequestToken == token {
                errorMessage = error.localizedDescription
            }
        }
    }

    func setMainPaper(_ paperID: String) async {
        do {
            try await setProjectMainPaperUseCase.execute(projectID: projectID, paperID: paperID)
            try await reloadProjectMetadata()
            await refreshSourceIndexStatusesReportingError()
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func movePaper(_ paperID: String, direction: ProjectPaperMoveDirection) async {
        let rows = projectPaperRows
        guard let index = rows.firstIndex(where: { $0.id == paperID }) else {
            return
        }
        guard !rows[index].isMain else {
            return
        }

        let targetIndex: Int
        switch direction {
        case .up:
            guard canMovePaperUp(paperID) else { return }
            targetIndex = index - 1
        case .down:
            guard canMovePaperDown(paperID) else { return }
            targetIndex = index + 1
        }

        var orderedIDs = rows.map(\.id)
        orderedIDs.swapAt(index, targetIndex)
        do {
            try await reorderProjectPapersUseCase.execute(projectID: projectID, orderedPaperIDs: orderedIDs)
            try await reloadProjectMetadata()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removePaper(_ paperID: String) async {
        do {
            try await removePaperFromProjectUseCase.execute(projectID: projectID, paperID: paperID)
            try await reloadProjectMetadata()
            await refreshSourceIndexStatusesReportingError()
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func warmIndexesInBackground(retryFailed: Bool = true) {
        warmIndexTask?.cancel()
        let token = UUID()
        warmIndexToken = token
        isWarmingIndexes = true
        warmIndexTask = Task { [weak self, projectID, warmProjectTextIndexesUseCase] in
            do {
                let statuses = try await warmProjectTextIndexesUseCase.execute(
                    projectID: projectID,
                    retryFailed: retryFailed
                )
                try Task.checkCancellation()
                await MainActor.run {
                    guard let self, self.warmIndexToken == token else { return }
                    self.sourceIndexStatusesByPaperID = Dictionary(grouping: statuses, by: { $0.paper.id })
                    self.isWarmingIndexes = false
                    self.warmIndexTask = nil
                    let indexable = statuses.filter { $0.isIndexable && $0.attachmentID != nil }
                    let readyCount = indexable.filter { $0.state == .ready }.count
                    let failedCount = indexable.filter { $0.state == .failed }.count
                    if indexable.isEmpty {
                        self.showActionNotice("无可索引来源")
                    } else if failedCount > 0 {
                        self.showActionNotice("索引预热完成（已就绪 \(readyCount)/\(indexable.count)，失败 \(failedCount)）")
                    } else {
                        self.showActionNotice("索引已就绪（\(readyCount)/\(indexable.count)）")
                    }
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard let self, self.warmIndexToken == token else { return }
                    self.isWarmingIndexes = false
                    self.warmIndexTask = nil
                }
            } catch {
                await MainActor.run {
                    guard let self, self.warmIndexToken == token else { return }
                    self.errorMessage = error.localizedDescription
                    self.isWarmingIndexes = false
                    self.warmIndexTask = nil
                }
            }
        }
    }

    func rebuildIndex(for paperID: String) async {
        guard !rebuildingPaperIDs.contains(paperID) else {
            return
        }
        rebuildingPaperIDs.insert(paperID)
        defer {
            rebuildingPaperIDs.remove(paperID)
        }
        do {
            let statuses = try await listProjectSourceIndexStatusUseCase.execute(projectID: projectID)
            let included = statuses.filter { $0.paper.id == paperID && $0.isIndexable && !$0.isExcluded }
            let ids = Set(included.compactMap(\.attachmentID))
            guard !ids.isEmpty else { throw AppError.validation("这篇论文没有已纳入项目的可索引来源。") }
            _ = try await rebuildPaperTextIndexUseCase.execute(paperID: paperID, attachmentIDs: ids)
        } catch {
            errorMessage = error.localizedDescription
        }
        await refreshSourceIndexStatusesReportingError()
    }

    func setSourceExcluded(_ status: ProjectSourceIndexStatus, isExcluded: Bool) async {
        guard let attachmentID = status.attachmentID, status.isIndexable else {
            return
        }
        do {
            try await setProjectSourceExclusionUseCase.execute(
                projectID: projectID,
                paperID: status.paper.id,
                attachmentID: attachmentID,
                sourceKind: status.sourceKind,
                isExcluded: isExcluded
            )
            try await refreshSourceIndexStatuses()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func exportProjectBundle(to directoryURL: URL) async {
        guard let exportLibraryUseCase else { return }
        do {
            let count = try await exportLibraryUseCase.exportObsidianVault(
                papers: projectPapers,
                to: directoryURL,
                projectSummary: (project?.name ?? "研究项目", exportSummaryText)
            )
            showActionNotice("已导出 \(count) 篇论文 Markdown 及项目汇总")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 项目多篇对话操作

    func reloadProjectChatIfAvailable() async {
        guard !isChangingChat, !isDeletingProject, chatSession == nil else { return }
        isChangingChat = true
        defer { isChangingChat = false }
        await loadProjectChat()
    }

    private func loadProjectChat() async {
        guard let loadChatUseCase, let project else { return }
        do {
            let loaded = try await loadChatUseCase.executeForProject(
                projectID: project.id, projectName: project.name
            )
            try Task.checkCancellation()
            applyChat(loaded)
            await refreshChatSessionsList()
            if let loadModelProfilesUseCase {
                let profiles = try await loadModelProfilesUseCase.chatEnabledProfiles()
                availableChatModelProfiles = profiles
                let preferences = try? await loadChatPreferencesUseCase?.execute()
                applyResolvedSessionConfiguration(for: loaded, profiles: profiles, preferences: preferences)
            }
            await refreshAvailableSkills()
            await refreshAgentToolsStatus()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func applyChat(_ loaded: LoadedChat) {
        if let previous = chatSession?.id, previous != loaded.session.id {
            drafts[previous] = draft.isEmpty ? nil : draft
            draft = drafts.removeValue(forKey: loaded.session.id) ?? ChatDraft(text: "")
        } else if let saved = drafts.removeValue(forKey: loaded.session.id) {
            draft = saved
        }
        chatSession = loaded.session
        conversation = ChatTurnState(messages: loaded.messages)
        selectedModelProfileID = loaded.session.modelProfileID
        thinkingEffort = loaded.session.thinkingEffort
        selectedSkillID = loaded.session.selectedSkillID
    }

    private func prepareForSessionChange() async {
        isShowingSessionList = false
        sessionListRequest = UUID()
        stopProjectChat()
        await sendTask?.value
        await saveConfigurationTask?.value
        await savePreferencesTask?.value
    }

    func toggleChatDrawer() {
        isChatDrawerVisible.toggle()
        if isChatDrawerVisible {
            if chatSession == nil {
                Task { await reloadProjectChatIfAvailable() }
            } else {
                Task {
                    await refreshAvailableChatModels()
                    await refreshAvailableSkills(allowClearingSelection: true)
                    await refreshAgentToolsStatus()
                }
            }
        }
    }

    func refreshAvailableChatModels() async {
        guard let loadModelProfilesUseCase else { return }
        do {
            let profiles = try await loadModelProfilesUseCase.chatEnabledProfiles()
            availableChatModelProfiles = profiles
            let preferences = try? await loadChatPreferencesUseCase?.execute()
            let currentIsValid = selectedModelProfileID.map { id in
                profiles.contains { $0.id == id }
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
            // 静默失败
        }
    }

    func refreshAvailableSkills(allowClearingSelection: Bool = true) async {
        guard let listSkillsUseCase else { return }
        do {
            let skills = try await listSkillsUseCase.execute()
            availableSkills = skills
            if allowClearingSelection,
               let currentSkillID = selectedSkillID,
               !skills.contains(where: { $0.id == currentSkillID }) {
                selectedSkillID = nil
                persistChatConfiguration()
            }
        } catch {
            // 静默失败
        }
    }

    func refreshAgentToolsStatus() async {
        guard let loadAgentToolsStatusUseCase else { return }
        let fallbackPaperID = project?.mainPaperID ?? projectPapers.first?.id ?? "project-\(projectID)"
        let sessionForContext = chatSession ?? ChatSession(
            id: "preview-project-\(projectID)",
            paperID: fallbackPaperID,
            projectID: projectID,
            sessionScope: .project,
            title: project?.name ?? "",
            createdAt: Date(),
            updatedAt: Date()
        )
        let context = LLMToolExecutionContext(
            session: sessionForContext,
            currentPage: 0,
            currentAttachmentID: nil,
            projectID: projectID,
            contextRefs: []
        )
        let refreshID = UUID()
        toolsRefreshID = refreshID
        let summary = await loadAgentToolsStatusUseCase.execute(context: context)
        guard !Task.isCancelled, refreshID == toolsRefreshID else { return }
        previouslyOfferedTools.formUnion(summary.availableTools.map(\.name))
        agentToolsSummary = summary
    }

    func selectChatModelProfile(_ id: String?) {
        guard selectedModelProfileID != id else { return }
        selectedModelProfileID = id
        persistChatConfiguration()
        persistLastChatPreferences(
            modelProfileID: id,
            updateModelProfileID: true,
            thinkingEffort: thinkingEffort
        )
    }

    func setChatThinkingEffort(_ effort: LLMThinkingEffort) {
        guard thinkingEffort != effort else { return }
        thinkingEffort = effort
        persistChatConfiguration()
        persistLastChatPreferences(
            modelProfileID: selectedModelProfileID,
            updateModelProfileID: selectedModelProfileID != nil,
            thinkingEffort: effort
        )
    }

    func selectChatSkill(_ id: String?) {
        guard selectedSkillID != id else { return }
        selectedSkillID = id
        persistChatConfiguration()
    }

    private func applyResolvedSessionConfiguration(
        for loaded: LoadedChat,
        profiles: [ModelProfile],
        preferences: ChatPreferences?
    ) {
        if loaded.messages.isEmpty {
            selectedModelProfileID = validProfileID(preferences?.lastModelProfileID, in: profiles)
                ?? validProfileID(loaded.session.modelProfileID, in: profiles)
                ?? profiles.first?.id
            thinkingEffort = preferences?.lastThinkingEffort ?? loaded.session.thinkingEffort
        } else {
            selectedModelProfileID = validProfileID(loaded.session.modelProfileID, in: profiles)
                ?? validProfileID(preferences?.lastModelProfileID, in: profiles)
                ?? profiles.first?.id
            thinkingEffort = loaded.session.thinkingEffort
        }
        selectedSkillID = loaded.session.selectedSkillID
        if loaded.session.modelProfileID != selectedModelProfileID
            || !loaded.session.thinkingEnabled
            || loaded.session.thinkingEffort != thinkingEffort {
            persistChatConfiguration()
        }
    }

    private func validProfileID(_ candidate: String?, in profiles: [ModelProfile]) -> String? {
        guard let candidate else { return nil }
        return profiles.contains { $0.id == candidate } ? candidate : nil
    }

    private func persistChatConfiguration() {
        guard let session = chatSession, let saveChatSessionConfigurationUseCase else { return }
        let profileID = selectedModelProfileID
        let effort = thinkingEffort
        let skillID = selectedSkillID
        chatSession?.modelProfileID = profileID
        chatSession?.thinkingEnabled = true
        chatSession?.thinkingEffort = effort
        chatSession?.selectedSkillID = skillID
        let previous = saveConfigurationTask
        saveConfigurationTask = Task { @MainActor [weak self] in
            await previous?.value
            do {
                try await saveChatSessionConfigurationUseCase.execute(
                    sessionID: session.id,
                    modelProfileID: profileID,
                    thinkingEnabled: true,
                    thinkingEffort: effort,
                    selectedSkillID: skillID
                )
            } catch is CancellationError {
                return
            } catch {
                guard self?.chatSession?.id == session.id else { return }
                self?.errorMessage = error.localizedDescription
            }
        }
    }

    private func persistLastChatPreferences(
        modelProfileID: String?,
        updateModelProfileID: Bool,
        thinkingEffort: LLMThinkingEffort
    ) {
        guard let saveChatPreferencesUseCase else { return }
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

    func startNewProjectChat() async {
        guard !isChangingChat, !isDeletingProject, let createChatSessionUseCase, let project else { return }
        isChangingChat = true
        defer { isChangingChat = false }
        await prepareForSessionChange()
        do {
            try Task.checkCancellation()
            let loaded = try await createChatSessionUseCase.executeForProject(
                projectID: project.id, projectName: project.name, modelProfileID: selectedModelProfileID,
                thinkingEnabled: true, thinkingEffort: thinkingEffort
            )
            applyChat(loaded)
            await refreshChatSessionsList()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleProjectChatHistoryList() async {
        guard !isChangingChat else { return }
        isShowingSessionList.toggle()
        if isShowingSessionList { await refreshChatSessionsList() }
    }

    func switchProjectChatSession(_ sessionID: String) async {
        guard !isChangingChat, !isDeletingProject, let switchChatSessionUseCase else { return }
        isShowingSessionList = false
        guard sessionID != chatSession?.id else { return }
        isChangingChat = true
        defer { isChangingChat = false }
        await prepareForSessionChange()
        do {
            try Task.checkCancellation()
            let loaded = try await switchChatSessionUseCase.execute(
                sessionID: sessionID, scope: .project, paperID: "", projectID: projectID
            )
            let preferences = try? await loadChatPreferencesUseCase?.execute()
            try Task.checkCancellation()
            applyChat(loaded)
            applyResolvedSessionConfiguration(
                for: loaded, profiles: availableChatModelProfiles, preferences: preferences
            )
            await refreshAvailableSkills()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renameProjectChatSession(_ sessionID: String, title: String) async {
        guard let renameChatSessionUseCase else { return }
        autoTitleTasks.removeValue(forKey: sessionID)?.cancel()
        do {
            let normalizedTitle = try await renameChatSessionUseCase.execute(sessionID: sessionID, title: title)
            applyGeneratedChatTitle(normalizedTitle, for: sessionID)
            await refreshChatSessionsList()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteProjectChatSession(_ sessionID: String) async {
        guard !isSending, !isChangingChat, !isDeletingProject, let deleteChatSessionUseCase,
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
                draft = ChatDraft(text: "")
                await loadProjectChat()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func sendProjectChatMessage(reading: ProjectTurnContext = ProjectTurnContext()) {
        guard !isSending, !isChangingChat, !isDeletingProject else { return }
        let trimmed = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !draft.images.isEmpty || !draft.references.isEmpty else { return }
        guard let chatSession else {
            errorMessage = "项目对话尚未就绪，请稍后重试。"
            return
        }
        let turn = ProjectTurnContext(
            scope: draft.scope, current: reading.current, comparison: reading.comparison, previous: reading.previous
        )
        let message = ChatMessage(
            id: UUID().uuidString, sessionID: chatSession.id, role: .user,
            content: trimmed.isEmpty ? "请结合所附材料解释关键信息。" : trimmed,
            contextRefs: draft.references, attachments: draft.images, projectTurn: turn, createdAt: Date()
        )
        startProjectStreamingSend(ChatTurn(user: message, prior: chatMessages))
    }

    func regenerateProjectAssistantMessage(_ messageID: String) async {
        guard !isSending, let turn = ChatTurn(retrying: messageID, in: chatMessages) else { return }
        startProjectStreamingSend(turn)
    }

    func editAndResendProjectUserMessage(_ messageID: String, newContent: String) async {
        guard !isSending,
              let turn = ChatTurn(retrying: messageID, in: chatMessages, editedContent: newContent) else { return }
        startProjectStreamingSend(turn)
    }

    @discardableResult
    func saveProjectChatMessageToNote(
        _ content: String, liveNoteContent: String? = nil, question: String? = nil
    ) async -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard hasLoadedNote else {
            errorMessage = "项目笔记尚未加载，无法写入摘录。"
            return false
        }
        let baseContent = liveNoteContent ?? noteContent
        let sep = baseContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
        let heading = question.flatMap { ChatSessionTitlePolicy.sanitize($0, maxDisplayWidth: 76) } ?? "项目 AI 对话摘录"
        let updatedContent = baseContent + "\(sep)### \(heading)\n\n\(trimmed)"
        noteContent = updatedContent
        noteLoadRequest = NoteLoadRequest(markdown: updatedContent)
        hasUnsavedNoteChanges = true
        let didSave = await saveNote(overrideContent: updatedContent)
        if didSave {
            showActionNotice("已写入项目笔记")
        }
        return didSave
    }

    func stopProjectChat() {
        guard isSending, !isStopping else { return }
        conversation.stop()
        sendTask?.cancel()
    }

    private func refreshChatSessionsList() async {
        guard let listChatSessionsUseCase else { return }
        let request = UUID()
        sessionListRequest = request
        do {
            let sessions = try await listChatSessionsUseCase.executeForProject(projectID: projectID)
            if sessionListRequest == request {
                chatSessions = sessions
                scheduleAutoTitleBackfillIfNeeded(for: sessions)
            }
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

    private func startProjectStreamingSend(_ turn: ChatTurn) {
        guard !isChangingChat, !isDeletingProject, var session = chatSession,
              session.projectID == projectID, session.sessionScope == .project else { return }
        guard let sendChatMessageUseCase else {
            errorMessage = "项目对话服务不可用。"
            return
        }
        guard conversation.begin(turn, sessionID: session.id) else { return }
        if turn.replaced.isEmpty { draft = ChatDraft(text: "") }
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
            using: sendChatMessageUseCase, session: session,
            currentPage: turn.user.projectTurn?.current?.pageIndex ?? 0,
            attachmentID: turn.user.projectTurn?.current?.attachmentID, allowToolCalls: allowToolCalls,
            previouslyOfferedTools: previouslyOfferedTools,
            prepare: { [weak self] in
                guard let self else { throw CancellationError() }
                if turn.user.projectTurn?.scope != .selectionsOnly, !self.hasExcludedSources,
                   self.hasUnsavedNoteChanges, !(await self.flushNoteSave()) {
                    throw AppError.validation("未能保存最新的项目笔记，问题已退回输入框。")
                }
            },
            receive: { [weak self] event in
                guard let self, self.chatSession?.id == turn.user.sessionID else { return }
                self.conversation.receive(event, for: turn)
            },
            finish: { [weak self] error in
                guard let self, self.conversation.isCurrent(turn) else { return }
                var draft = self.draft
                self.conversation.finish(turn, draft: &draft)
                self.draft = draft
                self.sendTask = nil
                if let error { self.errorMessage = error }
                if let currentSession = self.chatSession, currentSession.id == turn.user.sessionID {
                    if self.chatMessages.count > turn.prior.count {
                        let now = Date()
                        self.chatSession?.updatedAt = now
                        if let index = self.chatSessions.firstIndex(where: { $0.id == currentSession.id }) {
                            self.chatSessions[index].updatedAt = now
                        }
                    }
                    self.scheduleAutoTitleIfNeeded(for: currentSession, messages: self.chatMessages)
                }
            }
        )
    }

    var exportSummaryText: String {
        let projectName = project?.name ?? "项目"
        let projectDescription = project?.description?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty ?? "无"
        let paperLines = projectPaperRows.enumerated().map { index, row in
            let role = row.isMain ? "主论文" : "相关论文"
            return "\(index + 1). [\(role)] \(row.paper.title)"
        }
        let sourceLines = sourceIndexStatusesByPaperID.values
            .flatMap { $0 }
            .filter { $0.isIndexable && $0.attachmentID != nil }
            .sorted { lhs, rhs in
                if lhs.paper.title == rhs.paper.title {
                    return lhs.sourceTitle < rhs.sourceTitle
                }
                return lhs.paper.title < rhs.paper.title
            }
            .map { status in
                let state = status.isExcluded ? "已排除" : "已纳入"
                return "- \(status.paper.title) / \(status.sourceTitle)：\(state)"
            }
        let trimmedNote = noteContent.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        \(projectName)

        项目描述：
        \(projectDescription)

        论文清单：
        \(paperLines.isEmpty ? "无" : paperLines.joined(separator: "\n"))

        项目笔记：
        \(trimmedNote.isEmpty ? "无" : trimmedNote)

        来源纳入/排除偏好：
        \(sourceLines.isEmpty ? "无可索引来源" : sourceLines.joined(separator: "\n"))

        导出范围：项目名称、描述、论文清单、项目笔记和来源纳入/排除偏好。
        不导出：本地 PDF 文件、API Key、SQLite 文本索引和 embedding 缓存；索引可在本机重建。
        """
    }

    @discardableResult
    func saveNote(overrideContent: String? = nil) async -> Bool {
        guard hasLoadedNote, !isDeletingProject else { return false }
        noteSaveTask?.cancel()
        noteSaveTask = nil
        if let overrideContent {
            noteContent = overrideContent
        }
        hasUnsavedNoteChanges = true
        return await noteSaves.perform { [self] in
            isSavingNote = true
            defer { isSavingNote = false }
            let contentSnapshot = noteContent
            do {
                _ = try await saveProjectNoteUseCase.execute(projectID: projectID, content: contentSnapshot)
                if noteContent == contentSnapshot {
                    hasUnsavedNoteChanges = false
                    noteStatusMessage = "笔记已保存"
                }
                return true
            } catch {
                noteStatusMessage = "保存失败"
                errorMessage = error.localizedDescription
                return false
            }
        }
    }

    /// 延迟自动保存笔记（防抖 1 秒）
    func scheduleNoteSave() {
        guard hasLoadedNote, !isDeletingProject else { return }
        hasUnsavedNoteChanges = true
        noteStatusMessage = "未保存"
        noteSaveTask?.cancel()
        noteSaveTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 1_000_000_000)
                try Task.checkCancellation()
                self?.noteSaveTask = nil
                await self?.saveNote()
            } catch is CancellationError {
                // 被取消说明有新的编辑，忽略
            } catch {
                await MainActor.run {
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    @discardableResult
    func flushNoteSave(liveContent: String? = nil) async -> Bool {
        guard hasLoadedNote else { return !hasUnsavedNoteChanges }
        if let liveContent, liveContent != noteContent {
            noteContent = liveContent
            hasUnsavedNoteChanges = true
        }
        guard hasUnsavedNoteChanges || noteSaveTask != nil else { return true }
        return await saveNote() && !hasUnsavedNoteChanges
    }

    func refreshWorkspaceSources() async {
        await refreshSourceIndexStatusesReportingError()
    }

    private func refreshSourceIndexStatuses() async throws {
        let token = UUID()
        sourceRefreshToken = token
        let statuses = try await listProjectSourceIndexStatusUseCase.execute(projectID: projectID)
        try Task.checkCancellation()
        guard token == sourceRefreshToken else { return }
        sourceIndexStatusesByPaperID = Dictionary(grouping: statuses, by: { $0.paper.id })
    }

    private func refreshSourceIndexStatusesReportingError() async {
        do {
            try await refreshSourceIndexStatuses()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func showActionNotice(_ text: String) {
        actionNoticeTask?.cancel()
        actionNoticeMessage = text
        actionNoticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            if self?.actionNoticeMessage == text {
                self?.actionNoticeMessage = nil
                self?.actionNoticeTask = nil
            }
        }
    }

    private func refreshAddPaperSources(requestToken: UUID? = nil) async throws {
        async let loadedPapers = listPapersUseCase.execute()
        async let loadedFolders = listFoldersUseCase.execute()
        let papers = try await loadedPapers
        let folderList = try await loadedFolders
        try Task.checkCancellation()
        if let requestToken, addPaperCandidatesRequestToken != requestToken {
            return
        }
        allPapers = papers
        folders = folderList

        if let selectedAddPaperFolderID,
           !folders.contains(where: { $0.id == selectedAddPaperFolderID }) {
            self.selectedAddPaperFolderID = nil
        }

        try await refreshAddPaperCandidates(for: selectedAddPaperFolderID, requestToken: requestToken)
        if let requestToken, addPaperCandidatesRequestToken != requestToken {
            return
        }
        let existingProjectPaperIDs = Set(projectPapers.map(\.id))
        let libraryPaperIDs = Set(allPapers.map(\.id))
        selectedPaperIDsToAdd = selectedPaperIDsToAdd.filter { paperID in
            libraryPaperIDs.contains(paperID) && !existingProjectPaperIDs.contains(paperID)
        }
    }

    private func refreshAddPaperCandidates(for folderID: String?, requestToken: UUID? = nil) async throws {
        let candidates: [Paper]
        if let folderID {
            candidates = try await listPapersInFolderUseCase
                .execute(folderID: folderID)
                .map(\.paper)
        } else {
            candidates = allPapers
        }
        try Task.checkCancellation()
        if let requestToken, addPaperCandidatesRequestToken != requestToken {
            return
        }
        guard selectedAddPaperFolderID == folderID else {
            return
        }
        addPaperCandidates = candidates
    }

    private func flattenedFolderRows(parentID: String?, level: Int) -> [ProjectAddPaperFolderScopeRow] {
        folders
            .filter { $0.parentFolderID == parentID }
            .sorted { lhs, rhs in
                if lhs.sortOrder == rhs.sortOrder {
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
                return lhs.sortOrder < rhs.sortOrder
            }
            .flatMap { folder in
                [ProjectAddPaperFolderScopeRow(folder: folder, level: level)]
                    + flattenedFolderRows(parentID: folder.id, level: level + 1)
            }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

struct ProjectPaperRow: Identifiable, Equatable {
    let paper: Paper
    let ref: ProjectPaperRef?
    let isMain: Bool

    var id: String {
        paper.id
    }
}

struct ProjectAddPaperFolderScopeRow: Identifiable, Equatable {
    let folder: Folder
    let level: Int

    var id: String {
        folder.id
    }
}

enum ProjectPaperMoveDirection {
    case up
    case down
}
