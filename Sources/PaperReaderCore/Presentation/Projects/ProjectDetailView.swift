//
//  ProjectDetailView.swift
//  PaperReaderCore
//
//  作用：展示研究项目详情，包括项目编辑与删除、文献排序、全文索引状态管理、来源排除开关、项目笔记、批量导出与项目级多篇 AI 对话。
//  运行：从 ProjectsView 或论文库信息栏点击某个研究项目后进入。
//  输入：projectID、AppContainer 与导航/删除/跨论文跳转回调。
//  输出：可交互的项目工作区、RAG 索引控制面板与可拖拽调宽的右侧多篇论文问答抽屉。
//  注意事项：项目内的来源跳转不离开工作台。只有主动选择单篇阅读器才切换到独立会话。
//

import AppKit
import Combine
import SwiftUI

/// 项目级笔记块编辑器的最小高度。
private let projectNoteEditorMinHeight: CGFloat = 260

struct ProjectDetailView: View {
    private let container: AppContainer
    private let projectID: String
    @StateObject private var viewModel: ProjectDetailViewModel
    /// 项目笔记块编辑器控制器
    @StateObject private var noteEditorController = BlockEditorController()
    @State private var pendingJumpPage: Int?
    @State private var navigation = ProjectWorkspaceNavigation()
    @State private var showsFiles = true
    @State private var isManagingPapers = false
    @State private var hasOpenedNotes = false
    @State private var didDeleteProject = false
    @State private var sourceRevision: UUID?
    @AppStorage private var resumeFileID: String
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
        _resumeFileID = AppStorage(wrappedValue: "", "PaperReader.project.lastFile.\(projectID)")
        _viewModel = StateObject(wrappedValue: ProjectDetailViewModel(projectID: projectID, container: container))
        self.onBack = onBack
        self.onProjectDeleted = onProjectDeleted
        self.onOpenPaper = onOpenPaper
        self.onOpenCitationPaper = onOpenCitationPaper
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)
        workspaceWithLifecycle(tokens)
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
            .sheet(isPresented: $isManagingPapers) {
                managePapersSheet(tokens: tokens)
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
                        didDeleteProject = true
                        resumeFileID = ""
                        onProjectDeleted?(projectID)
                    }
                }
            }
            .paperErrorAlert("操作失败", message: viewModel.errorMessage ?? "", isPresented: errorBinding)
    }

    private func workspaceWithLifecycle(_ tokens: ThemeTokens) -> some View {
        content(tokens)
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
                guard !didDeleteProject else { return }
                let controller = noteEditorController
                let vm = viewModel
                Task { @MainActor in
                    let liveContent = await controller.getContentIfReady()
                    await vm.flushNoteSave(liveContent: liveContent)
                }
            }
    }

    private func content(_ tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            toolbar(tokens: tokens)
            PaperDivider(tokens: tokens, strength: .standard)
            workspace(tokens: tokens)
        }
        .background(tokens.backgroundPrimary)
        .task {
            await viewModel.load()
            guard !Task.isCancelled else { return }
            syncFiles()
        }
        .onChange(of: viewModel.sourceIndexStatusesByPaperID) { _ in syncFiles() }
        .onChange(of: viewModel.projectPaperRefs) { _ in syncFiles() }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderAttachmentsDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .paperReaderPaperMetadataDidChange))) { notification in
            if let id = notification.userInfo?["paperID"] as? String, viewModel.projectPapers.contains(where: { $0.id == id }) {
                sourceRevision = UUID()
            }
        }
        .task(id: sourceRevision) {
            if sourceRevision != nil { await viewModel.refreshWorkspaceSources() }
        }
        .onChange(of: navigation.resumeKey) { key in
            if !key.isEmpty, !didDeleteProject { resumeFileID = key }
        }
        .onChange(of: navigation.showingNotes) { visible in
            if visible { hasOpenedNotes = true }
            else { Task { await flushEditor() } }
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
        .onChange(of: commandRelay.pendingFindInPDF) { isPending in
            if isPending && navigation.focusedFile == nil {
                commandRelay.consumeFindInPDF()
            }
        }
        .onChange(of: isShowingAddPaperSheet) { isShowing in
            if !isShowing {
                viewModel.resetAddPaperPickerState()
            }
        }
    }

    private func syncFiles() {
        navigation.updateFiles(viewModel.workspaceFiles, resume: resumeFileID)
    }

    @discardableResult
    private func flushEditor() async -> Bool {
        let live = await noteEditorController.getContentIfReady()
        return await viewModel.flushNoteSave(liveContent: live)
    }

    private func workspace(tokens: ThemeTokens) -> some View {
        GeometryReader { proxy in
            let layout = ProjectDeskLayout(
                width: proxy.size.width, showsFiles: showsFiles && !navigation.isComparing,
                showsChat: viewModel.isChatDrawerVisible, comparing: navigation.isComparing,
                preferredChatWidth: chatDrawerWidth
            )
            HStack(spacing: 0) {
                if layout.filesWidth > 0 {
                    fileSidebar(tokens: tokens)
                        .frame(width: layout.filesWidth)
                    PaperDivider(tokens: tokens, strength: .standard, isVertical: true)
                }
                ZStack {
                    ProjectReadingDesk(
                        navigation: $navigation, container: container, viewModel: viewModel, tokens: tokens
                    )
                    .opacity(navigation.showingNotes ? 0 : 1)
                    .allowsHitTesting(!navigation.showingNotes)
                    .accessibilityHidden(navigation.showingNotes)

                    if (hasOpenedNotes || navigation.showingNotes) && viewModel.hasLoadedNote {
                        noteEditor(tokens: tokens)
                            .padding(14)
                            .disabled(!navigation.showingNotes)
                            .opacity(navigation.showingNotes ? 1 : 0)
                            .accessibilityHidden(!navigation.showingNotes)
                            .allowsHitTesting(navigation.showingNotes)
                    } else if navigation.showingNotes {
                        if viewModel.isLoading || viewModel.isLoadingNote {
                            ProgressView()
                        } else {
                            Button { Task { await viewModel.loadNoteIfNeeded() } } label: {
                                Label("重新读取项目笔记", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(PaperGlassButtonStyle(.secondary))
                            .disabled(viewModel.project == nil)
                        }
                    }
                    if navigation.files.isEmpty && !navigation.showingNotes {
                        if viewModel.isLoading {
                            ProgressView()
                        } else {
                            Button { isShowingAddPaperSheet = true } label: {
                                Label("添加论文", systemImage: "plus")
                            }
                            .buttonStyle(PaperGlassButtonStyle(.primary))
                        }
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                if viewModel.isChatDrawerVisible {
                    chatDrawerResizeHandle(tokens: tokens, layout: layout)
                    ProjectChatPanel(
                        viewModel: viewModel, navigation: $navigation, noteEditor: noteEditorController,
                        onUnresolvedPage: jumpToProjectPage
                    )
                    .frame(width: layout.chatWidth)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func fileSidebar(tokens: ThemeTokens) -> some View {
        ProjectFileSidebar(
            files: navigation.files, focusedID: navigation.focusedID, otherID: navigation.comparison?.attachmentID,
            showingNotes: navigation.showingNotes, tokens: tokens,
            onOpen: { navigation.open($0.location()) },
            onCompare: { navigation.open($0.location(), alongside: true) },
            onToggleExcluded: { file in
                guard let status = viewModel.sourceIndexStatusesByPaperID[file.paperID]?.first(where: { $0.attachmentID == file.id }) else { return }
                Task { await viewModel.setSourceExcluded(status, isExcluded: !status.isExcluded) }
            },
            onOpenStandalone: openStandalone, onAdd: { isShowingAddPaperSheet = true },
            onManage: { isManagingPapers = true }, onNotes: { navigation.showNotes() }
        )
    }

    private func chatDrawerResizeHandle(tokens: ThemeTokens, layout: ProjectDeskLayout) -> some View {
        PaperHorizontalResizeHandle(
            tokens: tokens, layoutWidth: 1, hitWidth: 10,
            helpText: "拖动调整对话面板宽度", accessibilityLabel: "调整对话面板宽度",
            onDragBegan: { chatDrawerDragStartWidth = layout.chatWidth },
            onDragChanged: { deltaX in
                let proposed = (chatDrawerDragStartWidth ?? layout.chatWidth) - deltaX
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    chatDrawerWidth = min(max(proposed, ProjectDeskLayout.minimumChatWidth), layout.maximumChatWidth)
                }
            },
            onDragEnded: { chatDrawerDragStartWidth = nil }
        )
    }

    private func toolbar(tokens: ThemeTokens) -> some View {
        HStack(spacing: 5) {
            PaperIconButton(tokens: tokens, systemImage: "chevron.left", label: "返回项目列表") {
                Task { if await flushEditor() { onBack() } }
            }
            PaperIconButton(
                tokens: tokens, systemImage: "sidebar.left", label: showsFiles && !navigation.isComparing ? "收起项目文件" : "展开项目文件"
            ) {
                if navigation.isComparing { navigation.toggleComparison(); showsFiles = true }
                else { showsFiles.toggle() }
            }
            PaperDivider(tokens: tokens, strength: .standard, isVertical: true).frame(height: 17).padding(.horizontal, 4)
            PaperIconButton(tokens: tokens, systemImage: "arrow.left", label: "返回上一处", isEnabled: navigation.canGoBack) {
                navigation.navigateBack()
            }
            .keyboardShortcut("[", modifiers: .command)
            PaperIconButton(tokens: tokens, systemImage: "arrow.right", label: "前往下一处", isEnabled: navigation.canGoForward) {
                navigation.navigateForward()
            }
            .keyboardShortcut("]", modifiers: .command)
            Button { viewModel.beginEditingProject() } label: {
                HStack(spacing: 7) {
                    Text(viewModel.project?.name ?? "项目")
                        .font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(tokens.textSecondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canEditProject)
            .help(viewModel.project?.description ?? "编辑项目与研究目标")
            .padding(.leading, 5)

            Spacer(minLength: 8)
            if let notice = viewModel.actionNoticeMessage {
                Text(notice).font(.caption).foregroundStyle(tokens.success).lineLimit(1)
            } else if viewModel.isWarmingIndexes {
                ProgressView().controlSize(.small).help("预热索引中")
            }
            Button { navigation.toggleComparison() } label: {
                Label(navigation.isComparing ? "单页" : "对照", systemImage: "rectangle.split.2x1")
            }
            .fixedSize()
            .disabled(!navigation.canCompare)
            .buttonStyle(PaperGlassButtonStyle(navigation.isComparing ? .secondary : .ghost, compact: true))
            .help(navigation.isComparing ? "结束对照" : "与上次阅读的文件对照")
            PaperIconButton(
                tokens: tokens, systemImage: "square.and.pencil", label: "项目笔记",
                prominence: navigation.showingNotes ? .secondary : .ghost
            ) {
                if navigation.showingNotes && navigation.canGoBack { navigation.navigateBack() }
                else { navigation.showNotes() }
            }
            PaperIconButton(tokens: tokens, systemImage: "sidebar.right", label: viewModel.isChatDrawerVisible ? "收起项目对话" : "展开项目对话",
                            prominence: viewModel.isChatDrawerVisible ? .secondary : .ghost) {
                viewModel.toggleChatDrawer()
            }
            Menu {
                Button { isShowingAddPaperSheet = true } label: { Label("添加论文", systemImage: "plus") }
                Button { isManagingPapers = true } label: { Label("管理文献", systemImage: "slider.horizontal.3") }
                Button { viewModel.beginEditingProject() } label: { Label("编辑项目与研究目标", systemImage: "pencil") }
                Button { viewModel.warmIndexesInBackground() } label: { Label("预热索引", systemImage: "bolt") }
                    .disabled(viewModel.isWarmingIndexes || viewModel.projectPapers.isEmpty)
                Button { chooseExportDirectory() } label: { Label("导出项目", systemImage: "square.and.arrow.up") }
                    .disabled(!viewModel.hasLoadedNote)
                if viewModel.canDeleteProject {
                    Divider()
                    Button(role: .destructive) { isShowingDeleteConfirmation = true } label: {
                        Label("删除项目", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).frame(width: 26, height: 26)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("更多项目操作")
            .disabled(viewModel.project == nil)
        }
        .foregroundStyle(tokens.textPrimary)
        .padding(.horizontal, 13)
        .frame(height: 48)
    }

    private func managePapersSheet(tokens: ThemeTokens) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text("管理文献").font(.title3.weight(.semibold))
                Spacer()
                Button { viewModel.warmIndexesInBackground() } label: {
                    Label(viewModel.isWarmingIndexes ? "预热中" : "预热索引", systemImage: "bolt")
                }
                .disabled(viewModel.isWarmingIndexes)
                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                Button("完成") { isManagingPapers = false }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
            }
            PaperScrollView { paperList(tokens: tokens).padding(.bottom, 8) }
        }
        .padding(20)
        .frame(minWidth: 760, minHeight: 500)
        .frame(idealWidth: 870, idealHeight: 590)
        .background(tokens.backgroundPrimary)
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
                        Text("研究目标")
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
                                isManagingPapers = false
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
        let location = ProjectReadingLocation(paperID: paperID, attachmentID: attachmentID, pageIndex: page)
        if !navigation.open(location) { viewModel.errorMessage = "找不到项目中的这份文件。" }
    }

    private func openStandalone(_ file: ProjectWorkspaceFile) {
        Task {
            guard await flushEditor() else { return }
            if let onOpenCitationPaper {
                let page = navigation.tabs.first { $0.id == file.id }?.position.pageIndex
                onOpenCitationPaper(file.paperID, file.id, page)
            } else {
                onOpenPaper(file.paperID, projectID)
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
                    scope: .project(projectID),
                    title: viewModel.project?.name ?? "项目笔记",
                    isActive: navigation.showingNotes,
                    initialMarkdown: viewModel.noteContent,
                    onContentChange: { md in
                        viewModel.noteContent = md
                        viewModel.scheduleNoteSave()
                    },
                    onRequestImage: {
                        openImagePickerForProjectNote()
                    },
                    onJumpToPage: jumpToProjectPage,
                    onJumpToSource: { openSource(paperID: $0.paperID, attachmentID: $0.attachmentID, page: $0.pageIndex) }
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
