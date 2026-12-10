//
//  ProjectDetailViewModel.swift
//  PaperReaderCore
//
//  作用：管理项目详情页的状态编排，包括项目论文增删排序、来源 RAG 索引管理、项目级笔记、导出与项目级多篇 AI 对话。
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
    @Published var selectedPaperIDsToAdd: Set<String> = []
    @Published var selectedAddPaperFolderID: String?
    @Published var paperSearchText = ""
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
    @Published var isChatDrawerVisible = false
    @Published private(set) var chatSession: ChatSession?
    @Published private(set) var chatMessages: [ChatMessage] = []
    @Published private(set) var chatSessions: [ChatSession] = []
    @Published var isShowingSessionList = false
    @Published var chatInput = ""
    @Published private(set) var isSending = false
    @Published private(set) var isCreatingNewChat = false
    @Published private(set) var generationProgressText: String?
    @Published private(set) var availableChatModelProfiles: [ModelProfile] = []
    @Published private(set) var selectedModelProfileID: String?
    @Published private(set) var thinkingEffort: LLMThinkingEffort = .defaultEffort
    @Published private(set) var availableSkills: [Skill] = []
    @Published private(set) var selectedSkillID: String?

    private let projectID: String
    private let loadProjectDetailUseCase: LoadProjectDetailUseCase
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
    private let deleteChatSessionUseCase: DeleteChatSessionUseCase?
    private let truncateChatMessagesUseCase: TruncateChatMessagesUseCase?
    private let loadModelProfilesUseCase: LoadModelProfilesUseCase?
    private let listSkillsUseCase: ListSkillsUseCase?
    private let exportLibraryUseCase: ExportLibraryUseCase?
    private let loadChatPreferencesUseCase: LoadChatPreferencesUseCase?
    private let saveChatPreferencesUseCase: SaveChatPreferencesUseCase?
    private var warmIndexTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var activeSendToken: UUID?
    private var streamingAssistantMessageID: String?
    private var savePreferencesTask: Task<Void, Never>?
    /// 笔记防抖保存任务
    private var noteSaveTask: Task<Void, Never>?
    private var hasUnsavedNoteChanges = false

    init(
        projectID: String,
        loadProjectDetailUseCase: LoadProjectDetailUseCase,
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
        deleteChatSessionUseCase: DeleteChatSessionUseCase? = nil,
        truncateChatMessagesUseCase: TruncateChatMessagesUseCase? = nil,
        loadModelProfilesUseCase: LoadModelProfilesUseCase? = nil,
        listSkillsUseCase: ListSkillsUseCase? = nil,
        exportLibraryUseCase: ExportLibraryUseCase? = nil,
        loadChatPreferencesUseCase: LoadChatPreferencesUseCase? = nil,
        saveChatPreferencesUseCase: SaveChatPreferencesUseCase? = nil
    ) {
        self.projectID = projectID
        self.loadProjectDetailUseCase = loadProjectDetailUseCase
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
        self.deleteChatSessionUseCase = deleteChatSessionUseCase
        self.truncateChatMessagesUseCase = truncateChatMessagesUseCase
        self.loadModelProfilesUseCase = loadModelProfilesUseCase
        self.listSkillsUseCase = listSkillsUseCase
        self.exportLibraryUseCase = exportLibraryUseCase
        self.loadChatPreferencesUseCase = loadChatPreferencesUseCase
        self.saveChatPreferencesUseCase = saveChatPreferencesUseCase
    }

    deinit {
        warmIndexTask?.cancel()
        noteSaveTask?.cancel()
        sendTask?.cancel()
        savePreferencesTask?.cancel()
    }

    var availablePapersToAdd: [Paper] {
        let existingIDs = Set(projectPapers.map(\.id))
        let query = paperSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return addPaperCandidates
            .filter { !existingIDs.contains($0.id) }
            .filter { paper in
                query.isEmpty
                    || paper.title.lowercased().contains(query)
            }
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
        return projectPapers.map { paper in
            ProjectPaperRow(
                paper: paper,
                ref: refsByID[paper.id],
                isMain: project?.mainPaperID == paper.id || refsByID[paper.id]?.role == .main
            )
        }
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await reloadProjectMetadata()
            let note = try await loadProjectNoteUseCase.execute(projectID: projectID)
            noteContent = note.content
            hasUnsavedNoteChanges = false
            noteLoadRequest = NoteLoadRequest(markdown: note.content)
            try? await refreshSourceIndexStatuses()
            await reloadProjectChatIfAvailable()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reloadProjectMetadata() async throws {
        let detail = try await loadProjectDetailUseCase.execute(projectID: projectID)
        project = detail.project
        projectPapers = detail.papers
        projectPaperRefs = detail.paperRefs
        try await refreshAddPaperSources()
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

    @discardableResult
    func addSelectedPapers() async -> Bool {
        guard !selectedPaperIDsToAdd.isEmpty else {
            return false
        }
        do {
            try await addPapersToProjectUseCase.execute(
                projectID: projectID,
                paperIDs: Array(selectedPaperIDsToAdd)
            )
            selectedPaperIDsToAdd = []
            try await reloadProjectMetadata()
            try? await refreshSourceIndexStatuses()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func prepareAddPaperPicker() async {
        isLoadingAddPaperCandidates = true
        defer { isLoadingAddPaperCandidates = false }
        do {
            try await refreshAddPaperSources()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func selectAddPaperFolder(_ folderID: String?) async {
        guard selectedAddPaperFolderID != folderID else {
            return
        }
        selectedAddPaperFolderID = folderID
        isLoadingAddPaperCandidates = true
        defer { isLoadingAddPaperCandidates = false }
        do {
            try await refreshAddPaperCandidates()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setMainPaper(_ paperID: String) async {
        do {
            try await setProjectMainPaperUseCase.execute(projectID: projectID, paperID: paperID)
            try await reloadProjectMetadata()
            try? await refreshSourceIndexStatuses()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func movePaper(_ paperID: String, direction: ProjectPaperMoveDirection) async {
        guard let index = projectPapers.firstIndex(where: { $0.id == paperID }) else {
            return
        }
        if project?.mainPaperID == paperID {
            return
        }

        let minimumIndex = project?.mainPaperID != nil ? 1 : 0
        let targetIndex: Int
        switch direction {
        case .up:
            targetIndex = index - 1
        case .down:
            targetIndex = index + 1
        }
        guard targetIndex >= minimumIndex, targetIndex >= 0, targetIndex < projectPapers.count else {
            return
        }

        var orderedIDs = projectPapers.map(\.id)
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
            try? await refreshSourceIndexStatuses()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func warmIndexesInBackground() {
        warmIndexTask?.cancel()
        warmIndexTask = Task { [weak self, projectID, warmProjectTextIndexesUseCase] in
            await MainActor.run {
                self?.isWarmingIndexes = true
            }
            do {
                let statuses = try await warmProjectTextIndexesUseCase.execute(projectID: projectID)
                try Task.checkCancellation()
                await MainActor.run {
                    self?.sourceIndexStatusesByPaperID = Dictionary(grouping: statuses, by: { $0.paper.id })
                    self?.isWarmingIndexes = false
                    self?.warmIndexTask = nil
                }
            } catch is CancellationError {
                await MainActor.run {
                    self?.isWarmingIndexes = false
                    self?.warmIndexTask = nil
                }
            } catch {
                await MainActor.run {
                    self?.errorMessage = error.localizedDescription
                    self?.isWarmingIndexes = false
                    self?.warmIndexTask = nil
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
            _ = try await rebuildPaperTextIndexUseCase.execute(paperID: paperID)
        } catch {
            errorMessage = error.localizedDescription
        }
        do {
            try await refreshSourceIndexStatuses()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setSourceExcluded(_ status: ProjectSourceIndexStatus, isExcluded: Bool) async {
        guard let attachmentID = status.attachmentID else {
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
                to: directoryURL
            )
            let rawProjectName = project?.name ?? "研究项目"
            let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|")
            let cleanedProjectName = String(rawProjectName.unicodeScalars.map { invalid.contains($0) ? "_" : Character($0) })
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let safeProjectName = cleanedProjectName.isEmpty ? "研究项目" : cleanedProjectName
            let summaryURL = directoryURL.appendingPathComponent("项目汇总 - \(safeProjectName).md", isDirectory: false)
            try exportSummaryText.write(to: summaryURL, atomically: true, encoding: .utf8)
            showActionNotice("已导出 \(count) 篇论文 Markdown 及项目汇总")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 项目多篇对话操作

    func reloadProjectChatIfAvailable() async {
        guard let loadChatUseCase, let project else { return }
        do {
            let loaded = try await loadChatUseCase.executeForProject(
                projectID: project.id,
                projectName: project.name
            )
            chatSession = loaded.session
            chatMessages = loaded.messages
            if let listChatSessionsUseCase {
                chatSessions = (try? await listChatSessionsUseCase.executeForProject(projectID: project.id)) ?? []
            }
            if let listSkillsUseCase {
                availableSkills = (try? await listSkillsUseCase.execute()) ?? []
            }
            if let loadModelProfilesUseCase {
                let profiles = try await loadModelProfilesUseCase.chatEnabledProfiles()
                availableChatModelProfiles = profiles
                let preferences = try? await loadChatPreferencesUseCase?.execute()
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
                if loaded.session.modelProfileID != selectedModelProfileID || !loaded.session.thinkingEnabled || loaded.session.thinkingEffort != thinkingEffort {
                    persistChatConfiguration()
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleChatDrawer() {
        isChatDrawerVisible.toggle()
        if isChatDrawerVisible {
            if chatSession == nil {
                Task { await reloadProjectChatIfAvailable() }
            } else {
                Task { await refreshAvailableChatModels() }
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
        Task {
            try? await saveChatSessionConfigurationUseCase.execute(
                sessionID: session.id,
                modelProfileID: profileID,
                thinkingEnabled: true,
                thinkingEffort: effort,
                selectedSkillID: skillID
            )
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
        guard !isSending, !isCreatingNewChat,
              let createChatSessionUseCase, let project else { return }
        await savePreferencesTask?.value
        isCreatingNewChat = true
        defer { isCreatingNewChat = false }
        do {
            let loaded = try await createChatSessionUseCase.executeForProject(
                projectID: project.id,
                projectName: project.name,
                modelProfileID: selectedModelProfileID,
                thinkingEnabled: true,
                thinkingEffort: thinkingEffort
            )
            chatSession = loaded.session
            chatMessages = []
            chatInput = ""
            if let listChatSessionsUseCase {
                chatSessions = (try? await listChatSessionsUseCase.executeForProject(projectID: project.id)) ?? []
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleProjectChatHistoryList() async {
        if isShowingSessionList {
            isShowingSessionList = false
            return
        }
        if let listChatSessionsUseCase {
            chatSessions = (try? await listChatSessionsUseCase.executeForProject(projectID: projectID)) ?? []
        }
        isShowingSessionList = true
    }

    func switchProjectChatSession(_ sessionID: String) async {
        guard !isSending, let switchChatSessionUseCase else { return }
        isShowingSessionList = false
        do {
            let loaded = try await switchChatSessionUseCase.execute(sessionID: sessionID)
            chatSession = loaded.session
            chatMessages = loaded.messages
            let preferences = try? await loadChatPreferencesUseCase?.execute()
            if loaded.messages.isEmpty {
                selectedModelProfileID = validProfileID(preferences?.lastModelProfileID, in: availableChatModelProfiles)
                    ?? validProfileID(loaded.session.modelProfileID, in: availableChatModelProfiles)
                    ?? availableChatModelProfiles.first?.id
                thinkingEffort = preferences?.lastThinkingEffort ?? loaded.session.thinkingEffort
            } else {
                selectedModelProfileID = validProfileID(loaded.session.modelProfileID, in: availableChatModelProfiles)
                    ?? validProfileID(preferences?.lastModelProfileID, in: availableChatModelProfiles)
                    ?? availableChatModelProfiles.first?.id
                thinkingEffort = loaded.session.thinkingEffort
            }
            selectedSkillID = loaded.session.selectedSkillID
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renameProjectChatSession(_ sessionID: String, title: String) async {
        guard let renameChatSessionUseCase else { return }
        do {
            _ = try await renameChatSessionUseCase.execute(sessionID: sessionID, title: title)
            if chatSession?.id == sessionID {
                chatSession?.title = title
            }
            if let listChatSessionsUseCase {
                chatSessions = (try? await listChatSessionsUseCase.executeForProject(projectID: projectID)) ?? []
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteProjectChatSession(_ sessionID: String) async {
        guard let deleteChatSessionUseCase else { return }
        do {
            try await deleteChatSessionUseCase.execute(sessionID: sessionID)
            chatSessions.removeAll { $0.id == sessionID }
            if chatSession?.id == sessionID {
                await reloadProjectChatIfAvailable()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func sendProjectChatMessage() {
        guard !isSending else {
            stopProjectChat()
            return
        }
        guard let chatSession else { return }
        let trimmed = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let userMessage = ChatMessage(
            id: UUID().uuidString,
            sessionID: chatSession.id,
            role: .user,
            content: trimmed,
            createdAt: Date()
        )
        chatInput = ""
        startProjectStreamingSend(session: chatSession, userMessage: userMessage, priorMessages: chatMessages)
    }

    func regenerateProjectAssistantMessage(_ messageID: String) async {
        guard !isSending, let chatSession, let truncateChatMessagesUseCase else { return }
        guard let assistantIdx = chatMessages.firstIndex(where: { $0.id == messageID && $0.role == .assistant }),
              let userIdx = chatMessages[..<assistantIdx].lastIndex(where: { $0.role == .user }) else {
            return
        }
        let targetUser = chatMessages[userIdx]
        let prior = Array(chatMessages[..<userIdx])
        do {
            try await truncateChatMessagesUseCase.execute(sessionID: chatSession.id, fromMessageIDInclusive: targetUser.id)
            chatMessages = prior
            let retryUser = ChatMessage(
                id: UUID().uuidString,
                sessionID: chatSession.id,
                role: .user,
                content: targetUser.content,
                contextRefs: targetUser.contextRefs,
                attachments: targetUser.attachments,
                createdAt: Date()
            )
            startProjectStreamingSend(session: chatSession, userMessage: retryUser, priorMessages: prior)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func editAndResendProjectUserMessage(_ messageID: String, newContent: String) async {
        guard !isSending, let chatSession, let truncateChatMessagesUseCase else { return }
        let trimmed = newContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let userIdx = chatMessages.firstIndex(where: { $0.id == messageID && $0.role == .user }) else {
            return
        }
        let prior = Array(chatMessages[..<userIdx])
        do {
            try await truncateChatMessagesUseCase.execute(sessionID: chatSession.id, fromMessageIDInclusive: messageID)
            chatMessages = prior
            let edited = ChatMessage(
                id: UUID().uuidString,
                sessionID: chatSession.id,
                role: .user,
                content: trimmed,
                createdAt: Date()
            )
            startProjectStreamingSend(session: chatSession, userMessage: edited, priorMessages: prior)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveProjectChatMessageToNote(_ content: String) async {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let sep = noteContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
        noteContent += "\(sep)### 项目 AI 对话摘录\n\n\(trimmed)"
        noteLoadRequest = NoteLoadRequest(markdown: noteContent)
        hasUnsavedNoteChanges = true
        await saveNote()
        showActionNotice("已写入项目笔记")
    }

    func stopProjectChat() {
        sendTask?.cancel()
        sendTask = nil
        activeSendToken = nil
        isSending = false
        streamingAssistantMessageID = nil
        generationProgressText = nil
    }

    private func startProjectStreamingSend(
        session: ChatSession,
        userMessage: ChatMessage,
        priorMessages: [ChatMessage]
    ) {
        guard let sendChatMessageUseCase else { return }
        let token = UUID()
        activeSendToken = token
        streamingAssistantMessageID = nil
        chatMessages.append(userMessage)
        isSending = true
        generationProgressText = SendChatMessageProgress.preparingContext.readerProgressText

        let profileID = selectedModelProfileID
        let effort = thinkingEffort
        var configured = session
        configured.modelProfileID = profileID
        configured.thinkingEnabled = true
        configured.thinkingEffort = effort
        configured.selectedSkillID = selectedSkillID
        let expectedSessionID = configured.id

        persistLastChatPreferences(
            modelProfileID: profileID,
            updateModelProfileID: profileID != nil,
            thinkingEffort: effort
        )

        sendTask = Task { [weak self] in
            do {
                try await sendChatMessageUseCase.executeStreaming(
                    session: configured,
                    currentMessages: priorMessages,
                    userMessage: userMessage,
                    currentPage: 0,
                    currentAttachmentID: nil,
                    projectID: configured.projectID ?? self?.projectID,
                    modelProfileID: profileID,
                    thinkingEnabled: true,
                    thinkingEffort: effort,
                    onEvent: { [weak self] event in
                        await MainActor.run {
                            guard let self,
                                  self.activeSendToken == token,
                                  self.chatSession?.id == expectedSessionID else { return }
                            switch event {
                            case .progress(let progress):
                                self.generationProgressText = progress.readerProgressText
                            case .assistantStarted(let msg):
                                self.streamingAssistantMessageID = msg.id
                                if !self.chatMessages.contains(where: { $0.id == msg.id }) {
                                    self.chatMessages.append(msg)
                                }
                            case .contextPrepared:
                                break
                            case .assistantReasoningDelta(let id, let delta):
                                if let idx = self.chatMessages.firstIndex(where: { $0.id == id }) {
                                    self.chatMessages[idx].reasoningContent = (self.chatMessages[idx].reasoningContent ?? "") + delta
                                }
                            case .assistantDelta(let id, let delta):
                                if let idx = self.chatMessages.firstIndex(where: { $0.id == id }) {
                                    self.chatMessages[idx].content += delta
                                    self.generationProgressText = nil
                                }
                            case .assistantCompleted(let msg):
                                if let idx = self.chatMessages.firstIndex(where: { $0.id == msg.id }) {
                                    self.chatMessages[idx] = msg
                                } else {
                                    self.chatMessages.append(msg)
                                }
                                self.streamingAssistantMessageID = nil
                                self.generationProgressText = nil
                            }
                        }
                    }
                )
                await MainActor.run {
                    if self?.activeSendToken == token {
                        self?.isSending = false
                        self?.sendTask = nil
                        self?.activeSendToken = nil
                        self?.generationProgressText = nil
                    }
                }
            } catch is CancellationError {
                await MainActor.run {
                    if self?.activeSendToken == token {
                        self?.isSending = false
                        self?.sendTask = nil
                        self?.activeSendToken = nil
                        self?.generationProgressText = nil
                    }
                }
            } catch {
                await MainActor.run {
                    if self?.activeSendToken == token {
                        if let streamingID = self?.streamingAssistantMessageID,
                           let idx = self?.chatMessages.firstIndex(where: { $0.id == streamingID }),
                           self?.chatMessages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true,
                           (self?.chatMessages[idx].reasoningContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self?.chatMessages.remove(at: idx)
                        }
                        self?.errorMessage = error.localizedDescription
                        self?.isSending = false
                        self?.sendTask = nil
                        self?.activeSendToken = nil
                        self?.streamingAssistantMessageID = nil
                        self?.generationProgressText = nil
                    }
                }
            }
        }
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

    func saveNote() async {
        noteSaveTask?.cancel()
        noteSaveTask = nil
        isSavingNote = true
        defer { isSavingNote = false }
        let contentSnapshot = noteContent
        do {
            _ = try await saveProjectNoteUseCase.execute(projectID: projectID, content: contentSnapshot)
            if noteContent == contentSnapshot {
                hasUnsavedNoteChanges = false
            }
            noteStatusMessage = "笔记已保存。"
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

    func flushNoteSave() async {
        guard hasUnsavedNoteChanges || noteSaveTask != nil else {
            return
        }
        await saveNote()
    }

    private func refreshSourceIndexStatuses() async throws {
        let statuses = try await listProjectSourceIndexStatusUseCase.execute(projectID: projectID)
        sourceIndexStatusesByPaperID = Dictionary(grouping: statuses, by: { $0.paper.id })
    }

    private func showActionNotice(_ text: String) {
        actionNoticeMessage = text
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self?.actionNoticeMessage == text {
                self?.actionNoticeMessage = nil
            }
        }
    }

    private func refreshAddPaperSources() async throws {
        async let loadedPapers = listPapersUseCase.execute()
        async let loadedFolders = listFoldersUseCase.execute()
        allPapers = try await loadedPapers
        folders = try await loadedFolders

        if let selectedAddPaperFolderID,
           !folders.contains(where: { $0.id == selectedAddPaperFolderID }) {
            self.selectedAddPaperFolderID = nil
        }

        try await refreshAddPaperCandidates()
        let existingProjectPaperIDs = Set(projectPapers.map(\.id))
        let libraryPaperIDs = Set(allPapers.map(\.id))
        selectedPaperIDsToAdd = selectedPaperIDsToAdd.filter { paperID in
            libraryPaperIDs.contains(paperID) && !existingProjectPaperIDs.contains(paperID)
        }
    }

    private func refreshAddPaperCandidates() async throws {
        guard let selectedAddPaperFolderID else {
            addPaperCandidates = allPapers
            return
        }
        addPaperCandidates = try await listPapersInFolderUseCase
            .execute(folderID: selectedAddPaperFolderID)
            .map(\.paper)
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
