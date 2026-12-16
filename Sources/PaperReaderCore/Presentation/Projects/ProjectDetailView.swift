//
//  ProjectDetailView.swift
//  PaperReaderCore
//
//  作用：展示研究项目详情，包括项目编辑与删除、文献排序、全文索引状态管理、来源排除开关、项目笔记、批量导出与项目级多篇 AI 对话。
//  运行：从 ProjectsView 或论文库信息栏点击某个研究项目后进入。
//  输入：projectID、AppContainer 与导航/删除/跨论文跳转回调。
//  输出：可交互的项目工作区、RAG 索引控制面板与可拖拽调宽的右侧多篇论文问答抽屉。
//  注意事项：点击项目对话中的引用角标可通过 onOpenCitationPaper 直接跳转到对应论文和页码。
//

import AppKit
import SwiftUI

/// 项目级笔记块编辑器的最小高度。
private let projectNoteEditorMinHeight: CGFloat = 260

struct ProjectDetailView: View {
    private static let minChatDrawerWidth: Double = 320
    private static let maxChatDrawerWidth: Double = 640

    private let container: AppContainer
    private let projectID: String
    @StateObject private var viewModel: ProjectDetailViewModel
    /// 项目笔记块编辑器控制器
    @StateObject private var noteEditorController = BlockEditorController()
    @State private var pendingJumpPage: Int?
    @ObservedObject private var commandRelay = AppCommandRelay.shared
    @State private var isShowingAddPaperSheet = false
    @State private var isShowingDeleteConfirmation = false
    @State private var chatDrawerDragStartWidth: Double?
    @State private var terminateFlushToken: UUID?
    @AppStorage("PaperReader.projectChatDrawerWidth") private var chatDrawerWidth: Double = 380
    let onBack: () -> Void
    var onProjectDeleted: ((String) -> Void)? = nil
    let onOpenPaper: (String, String) -> Void
    let onOpenCitationPaper: ((String, String?, Int?) -> Void)?
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    init(
        projectID: String,
        container: AppContainer,
        onBack: @escaping () -> Void,
        onProjectDeleted: ((String) -> Void)? = nil,
        onOpenPaper: @escaping (String, String) -> Void,
        onOpenCitationPaper: ((String, String?, Int?) -> Void)? = nil
    ) {
        self.container = container
        self.projectID = projectID
        _viewModel = StateObject(wrappedValue: ProjectDetailViewModel(
            projectID: projectID,
            loadProjectDetailUseCase: container.loadProjectDetailUseCase,
            updateProjectUseCase: container.updateProjectUseCase,
            deleteProjectUseCase: container.deleteProjectUseCase,
            listPapersUseCase: container.listPapersUseCase,
            listFoldersUseCase: container.listFoldersUseCase,
            listPapersInFolderUseCase: container.listPapersInFolderUseCase,
            addPaperToProjectUseCase: container.addPaperToProjectUseCase,
            addPapersToProjectUseCase: container.addPapersToProjectUseCase,
            setProjectMainPaperUseCase: container.setProjectMainPaperUseCase,
            reorderProjectPapersUseCase: container.reorderProjectPapersUseCase,
            removePaperFromProjectUseCase: container.removePaperFromProjectUseCase,
            loadProjectNoteUseCase: container.loadProjectNoteUseCase,
            saveProjectNoteUseCase: container.saveProjectNoteUseCase,
            listProjectSourceIndexStatusUseCase: container.listProjectSourceIndexStatusUseCase,
            setProjectSourceExclusionUseCase: container.setProjectSourceExclusionUseCase,
            warmProjectTextIndexesUseCase: container.warmProjectTextIndexesUseCase,
            rebuildPaperTextIndexUseCase: container.rebuildPaperTextIndexUseCase,
            loadChatUseCase: container.loadChatUseCase,
            createChatSessionUseCase: container.createChatSessionUseCase,
            saveChatSessionConfigurationUseCase: container.saveChatSessionConfigurationUseCase,
            sendChatMessageUseCase: container.sendChatMessageUseCase,
            listChatSessionsUseCase: container.listChatSessionsUseCase,
            switchChatSessionUseCase: container.switchChatSessionUseCase,
            renameChatSessionUseCase: container.renameChatSessionUseCase,
            generateChatSessionTitleUseCase: container.generateChatSessionTitleUseCase,
            deleteChatSessionUseCase: container.deleteChatSessionUseCase,
            loadModelProfilesUseCase: container.loadModelProfilesUseCase,
            listSkillsUseCase: container.listSkillsUseCase,
            exportLibraryUseCase: container.exportLibraryUseCase,
            loadChatPreferencesUseCase: container.loadChatPreferencesUseCase,
            saveChatPreferencesUseCase: container.saveChatPreferencesUseCase,
            loadAgentToolsStatusUseCase: container.loadAgentToolsStatusUseCase
        ))
        self.onBack = onBack
        self.onProjectDeleted = onProjectDeleted
        self.onOpenPaper = onOpenPaper
        self.onOpenCitationPaper = onOpenCitationPaper
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: PaperSpacing.lg) {
                toolbar(tokens: tokens)
                PaperDivider(tokens: tokens, strength: .standard)
                if let notice = viewModel.actionNoticeMessage {
                    Text(notice)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(tokens.success)
                }
                PaperScrollView {
                    VStack(alignment: .leading, spacing: PaperSpacing.lg) {
                        paperList(tokens: tokens)
                        noteEditor(tokens: tokens).disabled(!viewModel.hasLoadedNote)
                    }
                    .padding(.bottom, 6)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tokens.backgroundPrimary)

            if viewModel.isChatDrawerVisible {
                chatDrawerResizeHandle(tokens: tokens)
                projectChatDrawer(tokens: tokens)
                    .frame(width: CGFloat(clampedChatDrawerWidth))
            }
        }
        .task {
            await viewModel.load()
        }
        .task {
            if commandRelay.consumeToggleChatPanel() {
                viewModel.toggleChatDrawer()
            }
        }
        .onChange(of: commandRelay.pendingToggleChatPanel) { isPending in
            guard isPending, commandRelay.consumeToggleChatPanel() else { return }
            viewModel.toggleChatDrawer()
        }
        .onChange(of: isShowingAddPaperSheet) { isShowing in
            if !isShowing {
                viewModel.resetAddPaperPickerState()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderModelProfilesDidChange)) { _ in
            Task<Void, Never> { @MainActor in
                await viewModel.refreshAvailableChatModels()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderSkillsDidChange)) { _ in
            Task<Void, Never> { @MainActor in
                await viewModel.refreshAvailableSkills(allowClearingSelection: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderMCPServersDidChange)) { _ in
            Task<Void, Never> { @MainActor in
                await viewModel.refreshAgentToolsStatus()
            }
        }
        .onAppear {
            if terminateFlushToken == nil {
                let controller = noteEditorController
                let vm = viewModel
                terminateFlushToken = container.registerBeforeTerminateFlush {
                    let liveContent = await controller.getContentIfReady()
                    await vm.flushNoteSave(liveContent: liveContent)
                }
            }
        }
        .onDisappear {
            if let token = terminateFlushToken {
                container.unregisterBeforeTerminateFlush(token)
                terminateFlushToken = nil
            }
            viewModel.stopProjectChat()
            let controller = noteEditorController
            let vm = viewModel
            Task { @MainActor in
                let liveContent = await controller.getContentIfReady()
                await vm.flushNoteSave(liveContent: liveContent)
            }
        }
        .confirmationDialog(
            "打开第 \((pendingJumpPage ?? 0) + 1) 页",
            isPresented: Binding(get: { pendingJumpPage != nil }, set: { if !$0 { pendingJumpPage = nil } }),
            titleVisibility: .visible, presenting: pendingJumpPage
        ) { page in
            ForEach(viewModel.projectPapers) { paper in
                Button(paper.title) { openSource(paperID: paper.id, attachmentID: nil, page: page) }
            }
        }
        .sheet(isPresented: $isShowingAddPaperSheet) {
            addPaperSheet(tokens: tokens)
        }
        .sheet(isPresented: $viewModel.isEditingProject) {
            editProjectSheet(tokens: tokens)
        }
        .destructiveConfirm(
            "删除项目",
            message: "只会删除项目、项目关系和项目 Markdown 笔记，不会删除论文库中的 PDF。",
            isPresented: $isShowingDeleteConfirmation
        ) {
            Task {
                let deleted = await viewModel.deleteCurrentProject()
                if deleted {
                    onProjectDeleted?(projectID)
                }
            }
        }
        .paperErrorAlert("操作失败", message: viewModel.errorMessage ?? "", isPresented: errorBinding)
    }

    private var clampedChatDrawerWidth: Double {
        min(max(chatDrawerWidth, Self.minChatDrawerWidth), Self.maxChatDrawerWidth)
    }

    private func chatDrawerResizeHandle(tokens: ThemeTokens) -> some View {
        PaperHorizontalResizeHandle(
            tokens: tokens,
            layoutWidth: 1,
            hitWidth: 10,
            helpText: "拖动调整对话面板宽度",
            accessibilityLabel: "调整对话面板宽度",
            onDragBegan: {
                chatDrawerDragStartWidth = clampedChatDrawerWidth
            },
            onDragChanged: { deltaX in
                if chatDrawerDragStartWidth == nil {
                    chatDrawerDragStartWidth = clampedChatDrawerWidth
                }
                let proposed = (chatDrawerDragStartWidth ?? clampedChatDrawerWidth) - Double(deltaX)
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    chatDrawerWidth = min(max(proposed, Self.minChatDrawerWidth), Self.maxChatDrawerWidth)
                }
            },
            onDragEnded: {
                chatDrawerDragStartWidth = nil
            }
        )
    }

    private func toolbar(tokens: ThemeTokens) -> some View {
        HStack(spacing: PaperSpacing.sm) {
            Button {
                Task {
                    let liveContent = await noteEditorController.getContentIfReady()
                    if await viewModel.flushNoteSave(liveContent: liveContent) { onBack() }
                }
            } label: {
                Label("返回", systemImage: "chevron.left")
            }
            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

            VStack(alignment: .leading, spacing: PaperSpacing.xs) {
                Text(viewModel.project?.name ?? "项目")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)
                if let description = viewModel.project?.description, !description.isEmpty {
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(1)
                        .help(description)
                }
            }

            Spacer()

            Button {
                viewModel.warmIndexesInBackground(retryFailed: true)
            } label: {
                if viewModel.isWarmingIndexes {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.small)
                        Text("预热索引中")
                    }
                } else {
                    Label("预热索引", systemImage: "bolt")
                }
            }
            .disabled(viewModel.isWarmingIndexes || viewModel.projectPapers.isEmpty)
            .help("为项目内文献构建或重试全文与向量索引")
            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

            Button {
                viewModel.toggleChatDrawer()
            } label: {
                Label("项目对话", systemImage: "bubble.left.and.bubble.right")
            }
            .disabled(viewModel.project == nil)
            .help("展开或收起项目对话")
            .buttonStyle(PaperGlassButtonStyle(viewModel.isChatDrawerVisible ? .primary : .secondary, compact: true))

            Button {
                isShowingAddPaperSheet = true
            } label: {
                Label("添加论文", systemImage: "plus")
            }
            .disabled(viewModel.project == nil)
            .help("从现有论文库加入项目")
            .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))

            Menu {
                if viewModel.canEditProject {
                    Button {
                        viewModel.beginEditingProject()
                    } label: {
                        Label("编辑项目", systemImage: "pencil")
                    }
                }
                Button {
                    chooseExportDirectory()
                } label: {
                    Label("导出项目", systemImage: "square.and.arrow.up")
                }
                .disabled(viewModel.project == nil || !viewModel.hasLoadedNote)
                if viewModel.canDeleteProject {
                    Divider()
                    Button(role: .destructive) {
                        isShowingDeleteConfirmation = true
                    } label: {
                        Label("删除项目", systemImage: "trash")
                    }
                    .disabled(viewModel.isDeletingProject)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tokens.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(tokens.backgroundElevated.opacity(0.6), in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                            .strokeBorder(tokens.border(.standard), lineWidth: 1)
                    }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多项目操作")
            .accessibilityLabel("更多项目操作")
        }
    }

    private func chooseExportDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.title = "选择导出文件夹（Obsidian Markdown + 项目汇总）"
        if panel.runModal() == .OK, let dirURL = panel.url {
            Task {
                let content = await noteEditorController.getContentIfReady()
                guard await viewModel.flushNoteSave(liveContent: content) else { return }
                await viewModel.exportProjectBundle(to: dirURL)
            }
        }
    }

    private func editProjectSheet(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            HStack(spacing: PaperSpacing.md) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tokens.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(tokens.accentSoft.opacity(0.48), in: Circle())
                    .overlay {
                        LiquidGlassRimStroke(shape: Circle(), base: tokens.borderDefault)
                    }
                    .accessibilityHidden(true)

                Text("编辑项目")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)

                Spacer()
            }

            PaperCard(tokens: tokens, padding: PaperSpacing.md) {
                VStack(alignment: .leading, spacing: PaperSpacing.md) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("项目名称")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.textSecondary)
                        PaperTextFieldSurface(tokens: tokens) {
                            PaperPasteableTextField("项目名称", text: $viewModel.editingProjectName, autoFocus: true)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("描述")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.textSecondary)
                        TextEditor(text: $viewModel.editingProjectDescription)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(height: 88)
                            .background(
                                tokens.backgroundSecondary.opacity(0.6),
                                in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                    .strokeBorder(tokens.borderDefault, lineWidth: 1)
                            }
                    }
                }
            }

            HStack(spacing: PaperSpacing.sm) {
                Spacer()
                Button("取消") {
                    viewModel.cancelEditingProject()
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))
                .keyboardShortcut(.cancelAction)

                Button("保存") {
                    Task {
                        await viewModel.saveProjectEdit()
                    }
                }
                .disabled(
                    viewModel.isSavingProjectEdit
                        || viewModel.editingProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .buttonStyle(PaperGlassButtonStyle(.primary))
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(tokens.backgroundPrimary)
    }

    private func paperList(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.md) {
            PaperSectionHeader(
                tokens: tokens,
                title: "项目论文",
                countText: viewModel.projectPaperCountSummary
            )

            if viewModel.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else if viewModel.projectPapers.isEmpty {
                emptyProjectPapers(tokens: tokens)
            } else {
                LazyVStack(spacing: PaperSpacing.sm) {
                    ForEach(viewModel.projectPaperRows) { row in
                        ProjectPaperCardRow(
                            row: row,
                            statuses: viewModel.sourceIndexStatusesByPaperID[row.paper.id] ?? [],
                            metadataText: paperMetadataText(row.paper),
                            isRebuilding: viewModel.rebuildingPaperIDs.contains(row.paper.id),
                            canMoveUp: viewModel.canMovePaperUp(row.paper.id),
                            canMoveDown: viewModel.canMovePaperDown(row.paper.id),
                            tokens: tokens,
                            onOpen: {
                                openSource(paperID: row.paper.id, attachmentID: nil, page: nil)
                            },
                            onRebuildIndex: {
                                Task { await viewModel.rebuildIndex(for: row.paper.id) }
                            },
                            onSetMain: {
                                Task { await viewModel.setMainPaper(row.paper.id) }
                            },
                            onMoveUp: {
                                Task { await viewModel.movePaper(row.paper.id, direction: .up) }
                            },
                            onMoveDown: {
                                Task { await viewModel.movePaper(row.paper.id, direction: .down) }
                            },
                            onRemove: {
                                Task { await viewModel.removePaper(row.paper.id) }
                            },
                            onToggleSourceExcluded: { status in
                                Task { await viewModel.setSourceExcluded(status, isExcluded: !status.isExcluded) }
                            }
                        )
                    }
                }
            }
        }
    }

    private func emptyProjectPapers(tokens: ThemeTokens) -> some View {
        PaperEmptyState(
            tokens: tokens,
            systemImage: "doc.badge.plus",
            title: "项目中还没有论文",
            message: nil
        )
        .frame(minHeight: 200)
    }

    private func openSource(paperID: String, attachmentID: String?, page: Int?) {
        Task {
            let content = await noteEditorController.getContentIfReady()
            guard await viewModel.flushNoteSave(liveContent: content) else { return }
            if let onOpenCitationPaper {
                onOpenCitationPaper(paperID, attachmentID, page)
            } else {
                onOpenPaper(paperID, projectID)
            }
        }
    }

    private func jumpToProjectPage(_ page: Int) {
        if viewModel.projectPapers.count == 1, let paper = viewModel.projectPapers.first {
            openSource(paperID: paper.id, attachmentID: nil, page: page)
        } else if viewModel.projectPapers.isEmpty {
            viewModel.errorMessage = "项目中没有可跳转的论文。"
        } else {
            pendingJumpPage = page
        }
    }

    private func projectChatDrawer(tokens: ThemeTokens) -> some View {
        ChatPanelView(
            messages: viewModel.chatMessages,
            pendingContextRefs: [],
            modelProfiles: viewModel.availableChatModelProfiles,
            selectedModelProfileID: viewModel.selectedModelProfileID,
            thinkingEffort: viewModel.thinkingEffort,
            chatSessions: viewModel.chatSessions,
            currentSessionID: viewModel.chatSession?.id,
            isShowingSessionList: viewModel.isShowingSessionList,
            inputText: $viewModel.chatInput,
            isSending: viewModel.isSending,
            generationProgressText: viewModel.generationProgressText,
            isChangingChat: viewModel.isChangingChat,
            isStopping: viewModel.isStopping,
            onSelectModelProfile: { viewModel.selectChatModelProfile($0) },
            onSelectThinkingEffort: { viewModel.setChatThinkingEffort($0) },
            onClearPendingReference: {},
            onNewChat: { Task { await viewModel.startNewProjectChat() } },
            onSend: { viewModel.sendProjectChatMessage() },
            onStop: { viewModel.stopProjectChat() },
            onOpenCitation: { entry in
                if let paperID = entry.paperID {
                    openSource(paperID: paperID, attachmentID: entry.attachmentID, page: entry.pageStart)
                } else if let page = entry.pageStart {
                    jumpToProjectPage(page)
                }
            },
            onToggleSessionList: { Task { await viewModel.toggleProjectChatHistoryList() } },
            onSelectSession: { sid in Task { await viewModel.switchProjectChatSession(sid) } },
            availableSkills: viewModel.availableSkills,
            selectedSkillID: viewModel.selectedSkillID,
            onSelectSkill: { viewModel.selectChatSkill($0) },
            onRenameSession: { sid, title in Task { await viewModel.renameProjectChatSession(sid, title: title) } },
            onDeleteSession: { sid in Task { await viewModel.deleteProjectChatSession(sid) } },
            onRegenerateMessage: { mid in Task { await viewModel.regenerateProjectAssistantMessage(mid) } },
            onEditUserMessage: { mid, content in Task { await viewModel.editAndResendProjectUserMessage(mid, newContent: content) } },
            onSaveMessageToNote: { content in
                let liveContent = await noteEditorController.getContentIfReady()
                return await viewModel.saveProjectChatMessageToNote(content, liveNoteContent: liveContent)
            },
            onJumpToPage: jumpToProjectPage,
            isShortcutActive: viewModel.isChatDrawerVisible,
            hasExcludedProjectSources: viewModel.hasExcludedSources,
            activeToolSteps: viewModel.activeToolSteps,
            agentToolsSummary: viewModel.agentToolsSummary,
            allowToolCalls: viewModel.allowToolCalls,
            onToggleAllowToolCalls: { enabled in
                viewModel.allowToolCalls = enabled
            },
            onRefreshTools: { await viewModel.refreshAgentToolsStatus() }
        )
    }

    private func paperMetadataText(_ paper: Paper) -> String? {
        var parts: [String] = []
        if !paper.authors.isEmpty {
            parts.append(paper.authors.joined(separator: "、"))
        }
        if let year = paper.year {
            parts.append("\(year)")
        }
        if let venue = paper.venue?.trimmingCharacters(in: .whitespacesAndNewlines), !venue.isEmpty {
            parts.append(venue)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func noteEditor(tokens: ThemeTokens) -> some View {
        PaperCard(
            tokens: tokens,
            padding: PaperSpacing.md,
            fillOpacity: 0.42,
            borderStrength: .standard
        ) {
            VStack(alignment: .leading, spacing: 10) {
                PaperSectionHeader(tokens: tokens, title: "项目级笔记") {
                    HStack(spacing: PaperSpacing.sm) {
                        if let status = viewModel.noteStatusMessage {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(status == "保存失败" ? tokens.danger : tokens.textSecondary)
                                .accessibilityLabel("笔记状态：\(status)")
                        }

                        Button {
                            let projectTitle = viewModel.project?.name ?? "项目笔记"
                            Task { @MainActor in
                                let liveMarkdown = await noteEditorController.getContentIfReady()
                                let content = liveMarkdown ?? viewModel.noteContent
                                if case .failure(let error) = NoteMarkdownExporter.exportWithSavePanel(defaultTitle: projectTitle, markdown: content) {
                                    viewModel.errorMessage = error.localizedDescription
                                }
                            }
                        } label: {
                            Label("导出 Markdown", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

                        Button {
                            Task {
                                let liveContent = await noteEditorController.getContentIfReady()
                                await viewModel.saveNote(overrideContent: liveContent)
                            }
                        } label: {
                            if viewModel.isSavingNote {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label("保存笔记", systemImage: "square.and.arrow.down")
                            }
                        }
                        .disabled(viewModel.isSavingNote || viewModel.project == nil)
                        .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                        .accessibilityLabel(viewModel.isSavingNote ? "正在保存笔记" : "保存笔记")
                    }
                }

                BlockEditorView(
                    controller: noteEditorController,
                    initialMarkdown: viewModel.noteContent,
                    onContentChange: { md in
                        viewModel.noteContent = md
                        viewModel.scheduleNoteSave()
                    },
                    onRequestImage: {
                        openImagePickerForProjectNote()
                    },
                    onJumpToPage: jumpToProjectPage
                )
                .onChange(of: viewModel.noteLoadRequest) { request in
                    if let request {
                        noteEditorController.loadContent(request.markdown)
                    }
                }
                .frame(minHeight: projectNoteEditorMinHeight)
                .background(
                    tokens.backgroundElevated.opacity(0.54),
                    in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                        .strokeBorder(tokens.border(.standard), lineWidth: 1)
                }
            }
        }
    }

    private func addPaperSheet(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: PaperSpacing.md) {
                Text("添加已有论文")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tokens.textPrimary)

                Spacer()

                Text("已选 \(viewModel.selectedPaperIDsToAdd.count) 篇")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tokens.textSecondary)

                Button("取消") {
                    isShowingAddPaperSheet = false
                }
                .disabled(viewModel.isAddingPapers)
                .buttonStyle(PaperGlassButtonStyle(.ghost, compact: true))

                Button {
                    Task {
                        let didAdd = await viewModel.addSelectedPapers()
                        if didAdd {
                            isShowingAddPaperSheet = false
                        }
                    }
                } label: {
                    if viewModel.isAddingPapers {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.small)
                            Text("添加中")
                        }
                    } else {
                        Label("添加选中", systemImage: "plus")
                    }
                }
                .disabled(viewModel.isAddingPapers || viewModel.selectedPaperIDsToAdd.isEmpty)
                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
            }
            .padding(18)

            PaperDivider(tokens: tokens, strength: .standard)

            HStack(spacing: 0) {
                addPaperSourceList(tokens: tokens)
                    .frame(width: 220)

                PaperDivider(tokens: tokens, strength: .standard, isVertical: true)

                addPaperCandidateList(tokens: tokens)
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .background(tokens.backgroundPrimary)
        .task {
            await viewModel.prepareAddPaperPicker()
        }
    }

    private func addPaperSourceList(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.sm) {
            addPaperSourceButton(
                title: "全部论文",
                systemImage: "tray.full",
                isSelected: viewModel.selectedAddPaperFolderID == nil,
                indentation: 0,
                tokens: tokens
            ) {
                Task {
                    await viewModel.selectAddPaperFolder(nil)
                }
            }

            if !viewModel.addPaperFolderScopeRows.isEmpty {
                PaperDivider(tokens: tokens, strength: .subtle)
                    .padding(.vertical, 2)
            }

            PaperScrollView {
                LazyVStack(alignment: .leading, spacing: PaperSpacing.xs) {
                    ForEach(viewModel.addPaperFolderScopeRows) { row in
                        addPaperSourceButton(
                            title: row.folder.name,
                            systemImage: "folder",
                            isSelected: viewModel.selectedAddPaperFolderID == row.folder.id,
                            indentation: CGFloat(row.level) * 14,
                            tokens: tokens
                        ) {
                            Task {
                                await viewModel.selectAddPaperFolder(row.folder.id)
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(tokens.backgroundSecondary.opacity(0.34))
    }

    private func addPaperSourceButton(
        title: String,
        systemImage: String,
        isSelected: Bool,
        indentation: CGFloat,
        tokens: ThemeTokens,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: PaperSpacing.sm) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 16)
                Text(title)
                    .font(.body.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? tokens.textPrimary : tokens.textSecondary)
            .padding(.leading, indentation + 8)
            .padding(.trailing, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                        .fill(tokens.accentSoft.opacity(0.46))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func addPaperCandidateList(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.md) {
            TextField("搜索标题、作者、年份、会议、DOI 或标签", text: $viewModel.paperSearchText)
                .textFieldStyle(.roundedBorder)

            PaperSectionHeader(
                tokens: tokens,
                title: viewModel.selectedAddPaperFolderName,
                countText: "\(viewModel.availablePapersToAdd.count) 篇可添加"
            ) {
                if !viewModel.availablePapersToAdd.isEmpty {
                    Button(viewModel.areAllAvailablePapersSelected ? "取消全选" : "全选当前") {
                        viewModel.toggleSelectAllAvailablePapers()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tokens.accent)
                }
            }

            if viewModel.isLoadingAddPaperCandidates {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.availablePapersToAdd.isEmpty {
                VStack(spacing: PaperSpacing.sm) {
                    Image(systemName: "magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(tokens.textSecondary)
                    Text(viewModel.paperSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "没有可添加论文" : "没有匹配的论文")
                        .font(.headline)
                        .foregroundStyle(tokens.textPrimary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PaperScrollView {
                    LazyVStack(alignment: .leading, spacing: PaperSpacing.sm) {
                        ForEach(viewModel.availablePapersToAdd) { paper in
                            AddPaperCandidateRow(
                                paper: paper,
                                tokens: tokens,
                                isSelected: viewModel.selectedPaperIDsToAdd.contains(paper.id),
                                metadataText: paperMetadataText(paper),
                                onToggle: {
                                    viewModel.togglePaperSelection(paper.id)
                                }
                            )
                        }
                    }
                    .padding(.bottom, 6)
                }
            }
        }
        .padding(16)
    }

    /// 打开图片选择器，为项目笔记插入图片
    private func openImagePickerForProjectNote() {
        let panel = NSOpenPanel()
        panel.title = "选择图片"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let dataURI = try NoteImageDataURIEncoder.encode(fileURL: url)
            noteEditorController.insertImage(dataURI)
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { newValue in
                if !newValue {
                    viewModel.errorMessage = nil
                }
            }
        )
    }
}

/// 项目论文卡片行：支持双击打开阅读、来源索引徽章自动换行，以及重建索引、设为主论文、排序与移除操作。
private struct ProjectPaperCardRow: View {
    let row: ProjectPaperRow
    let statuses: [ProjectSourceIndexStatus]
    let metadataText: String?
    let isRebuilding: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let tokens: ThemeTokens
    let onOpen: () -> Void
    let onRebuildIndex: () -> Void
    let onSetMain: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onRemove: () -> Void
    let onToggleSourceExcluded: (ProjectSourceIndexStatus) -> Void

    @State private var isHovering = false

    var body: some View {
        PaperCard(
            tokens: tokens,
            padding: PaperSpacing.md,
            fillOpacity: 0.56,
            borderStrength: isHovering ? .strong : .standard
        ) {
            HStack(alignment: .center, spacing: PaperSpacing.md) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: PaperSpacing.sm) {
                        Text(row.paper.title)
                            .font(.headline)
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(2)
                        if row.isMain {
                            Text("主论文")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(tokens.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(tokens.accentSoft.opacity(0.35), in: Capsule(style: .continuous))
                                .fixedSize()
                        }
                    }

                    if let metadataText {
                        Text(metadataText)
                            .font(.caption)
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                    }

                    if !statuses.isEmpty {
                        ProjectBadgeFlowLayout(spacing: 6) {
                            ForEach(statuses) { status in
                                indexStatusBadge(status: status)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: onOpen)

                HStack(spacing: PaperSpacing.xs) {
                    if isRebuilding {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 28, height: 28)
                    } else {
                        PaperIconButton(
                            tokens: tokens,
                            systemImage: "arrow.clockwise",
                            label: "重建该论文索引",
                            prominence: .ghost,
                            action: onRebuildIndex
                        )
                    }

                    PaperIconButton(
                        tokens: tokens,
                        systemImage: "book",
                        label: "从项目中打开",
                        prominence: .secondary,
                        action: onOpen
                    )

                    PaperIconButton(
                        tokens: tokens,
                        systemImage: row.isMain ? "star.fill" : "star",
                        label: row.isMain ? "已是主论文" : "设为主论文",
                        prominence: .ghost,
                        isEnabled: !row.isMain,
                        action: onSetMain
                    )

                    PaperIconButton(
                        tokens: tokens,
                        systemImage: "chevron.up",
                        label: "上移",
                        prominence: .ghost,
                        isEnabled: canMoveUp,
                        action: onMoveUp
                    )

                    PaperIconButton(
                        tokens: tokens,
                        systemImage: "chevron.down",
                        label: "下移",
                        prominence: .ghost,
                        isEnabled: canMoveDown,
                        action: onMoveDown
                    )

                    PaperIconButton(
                        tokens: tokens,
                        systemImage: "minus.circle",
                        label: row.isMain ? "主论文不能从项目移除" : "从项目移除",
                        prominence: .ghost,
                        isDestructive: true,
                        isEnabled: !row.isMain,
                        action: onRemove
                    )
                }
                .fixedSize()
            }
        }
        .onHover { hovering in
            isHovering = hovering
        }
        .paperAnimation(PaperMotion.quick, value: isHovering)
    }

    @ViewBuilder
    private func indexStatusBadge(status: ProjectSourceIndexStatus) -> some View {
        let canToggle = status.attachmentID != nil && status.isIndexable
        let (stateLabel, tint): (String, Color) = {
            if status.attachmentID == nil {
                return ("无附件", tokens.textTertiary)
            }
            if !status.isIndexable {
                return ("不可索引", tokens.textTertiary)
            }
            if isRebuilding || status.state == .indexing {
                return ("索引中", tokens.accent)
            }
            switch status.state {
            case .ready:
                return ("已索引(\(status.chunkCount))", tokens.success)
            case .failed:
                return ("索引失败", tokens.danger)
            case .stale:
                return ("待更新", tokens.warning)
            case .notIndexed:
                return ("未索引", tokens.textTertiary)
            case .indexing:
                return ("索引中", tokens.accent)
            }
        }()

        let badgeLabel = HStack(spacing: 4) {
            Text("\(status.sourceTitle): \(stateLabel)")
                .lineLimit(1)
            if canToggle {
                Text(status.isExcluded ? "· 已排除" : "· 参与检索")
                    .lineLimit(1)
            }
        }
        .font(.caption2)
        .foregroundStyle(status.isExcluded ? tokens.textTertiary : tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(tint.opacity(status.isExcluded ? 0.06 : 0.12), in: Capsule())

        if canToggle {
            let toggleHint = status.isExcluded ? "点击恢复参与项目 AI 检索" : "点击从项目 AI 检索中排除此来源"
            let helpText = [status.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines), toggleHint]
                .compactMap { $0?.isEmpty == false ? $0 : nil }
                .joined(separator: "\n")
            Button {
                onToggleSourceExcluded(status)
            } label: {
                badgeLabel
            }
            .buttonStyle(.plain)
            .help(helpText)
        } else {
            badgeLabel
                .help(status.errorMessage ?? (status.attachmentID == nil ? "该论文暂无可索引附件" : "当前文件类型不支持索引"))
        }
    }
}

private struct ProjectBadgeFlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(for: subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrangement(for: subviews, width: bounds.width).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrangement(for subviews: Subviews, width: CGFloat) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var rowX: CGFloat = 0
        var rowY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        let proposal = ProposedViewSize(width: width.isFinite ? width : nil, height: nil)

        for subview in subviews {
            let size = subview.sizeThatFits(proposal)
            if rowX > 0 && rowX + size.width > width {
                rowX = 0
                rowY += rowHeight + spacing
                rowHeight = 0
            }
            let frame = CGRect(origin: CGPoint(x: rowX, y: rowY), size: size)
            frames.append(frame)
            usedWidth = max(usedWidth, frame.maxX)
            rowX = frame.maxX + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: usedWidth, height: rowY + rowHeight), frames)
    }
}

/// 添加论文 sheet 中的候选论文行：hover 时提升描边与填充强度。
private struct AddPaperCandidateRow: View {
    let paper: Paper
    let tokens: ThemeTokens
    let isSelected: Bool
    let metadataText: String?
    let onToggle: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isSelected ? tokens.accent : tokens.textSecondary)
                    .font(.system(size: 16, weight: .medium))

                VStack(alignment: .leading, spacing: PaperSpacing.xs) {
                    Text(paper.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(2)
                    if let metadataText {
                        Text(metadataText)
                            .font(.caption)
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                tokens.backgroundElevated.opacity(isHovering ? 0.62 : 0.46),
                in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                    .strokeBorder(isHovering ? tokens.border(.strong) : tokens.border(.standard), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "取消选择 \(paper.title)" : "选择 \(paper.title)")
        .onHover { hovering in
            isHovering = hovering
        }
        .paperAnimation(PaperMotion.quick, value: isHovering)
    }
}
