//
//  ProjectDetailView.swift
//  PaperReaderCore
//
//  作用：展示研究项目详情，包括项目内文献排序、全文索引状态管理、来源排除开关、项目笔记、批量导出与项目级多篇 AI 对话。
//  运行：从 ProjectsView 点击某个研究项目后进入。
//  输入：projectID、AppContainer 与导航/跨论文跳转回调。
//  输出：可交互的项目工作区、RAG 索引控制面板与右侧多篇论文问答抽屉。
//  注意事项：点击项目对话中的引用角标可通过 onOpenCitationPaper 直接跳转到对应论文和页码。
//

import AppKit
import SwiftUI

/// 项目级笔记块编辑器的最小高度。
private let projectNoteEditorMinHeight: CGFloat = 260

struct ProjectDetailView: View {
    @StateObject private var viewModel: ProjectDetailViewModel
    /// 项目笔记块编辑器控制器
    @StateObject private var noteEditorController = BlockEditorController()
    @State private var isShowingAddPaperSheet = false
    let onBack: () -> Void
    let onOpenPaper: (String, String) -> Void
    let onOpenCitationPaper: ((String, String?, Int?) -> Void)?
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    init(
        projectID: String,
        container: AppContainer,
        onBack: @escaping () -> Void,
        onOpenPaper: @escaping (String, String) -> Void,
        onOpenCitationPaper: ((String, String?, Int?) -> Void)? = nil
    ) {
        _viewModel = StateObject(wrappedValue: ProjectDetailViewModel(
            projectID: projectID,
            loadProjectDetailUseCase: container.loadProjectDetailUseCase,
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
            deleteChatSessionUseCase: container.deleteChatSessionUseCase,
            truncateChatMessagesUseCase: container.truncateChatMessagesUseCase,
            loadModelProfilesUseCase: container.loadModelProfilesUseCase,
            listSkillsUseCase: container.listSkillsUseCase,
            exportLibraryUseCase: container.exportLibraryUseCase,
            loadChatPreferencesUseCase: container.loadChatPreferencesUseCase,
            saveChatPreferencesUseCase: container.saveChatPreferencesUseCase
        ))
        self.onBack = onBack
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
                        noteEditor(tokens: tokens)
                    }
                    .padding(.bottom, 6)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tokens.backgroundPrimary)

            if viewModel.isChatDrawerVisible {
                PaperDivider(tokens: tokens, strength: .standard, isVertical: true)
                projectChatDrawer(tokens: tokens)
                    .frame(width: 368)
            }
        }
        .task {
            await viewModel.load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderModelProfilesDidChange)) { _ in
            Task {
                await viewModel.refreshAvailableChatModels()
            }
        }
        .onDisappear {
            Task {
                await viewModel.flushNoteSave()
            }
        }
        .sheet(isPresented: $isShowingAddPaperSheet) {
            addPaperSheet(tokens: tokens)
        }
        .alert("操作失败", isPresented: errorBinding) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private func toolbar(tokens: ThemeTokens) -> some View {
        HStack(spacing: PaperSpacing.sm) {
            Button {
                Task {
                    await viewModel.flushNoteSave()
                    onBack()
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
                }
            }

            Spacer()

            Button {
                viewModel.warmIndexesInBackground()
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
            .help("为项目内全部文献构建全文与向量索引")
            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

            Button {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.title = "选择导出文件夹（Obsidian Markdown + 项目汇总）"
                if panel.runModal() == .OK, let dirURL = panel.url {
                    Task { await viewModel.exportProjectBundle(to: dirURL) }
                }
            } label: {
                Label("导出项目", systemImage: "square.and.arrow.up")
            }
            .disabled(viewModel.projectPapers.isEmpty)
            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

            Button {
                viewModel.toggleChatDrawer()
            } label: {
                Label("项目对话", systemImage: "bubble.left.and.bubble.right")
            }
            .buttonStyle(PaperGlassButtonStyle(viewModel.isChatDrawerVisible ? .primary : .secondary, compact: true))

            Button {
                isShowingAddPaperSheet = true
                Task {
                    await viewModel.prepareAddPaperPicker()
                }
            } label: {
                Label("添加论文", systemImage: "plus")
            }
            .help("从现有论文库加入项目")
            .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
        }
    }

    private func paperList(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.md) {
            PaperSectionHeader(
                tokens: tokens,
                title: "项目论文",
                countText: "\(viewModel.projectPapers.count) 篇"
            )

            if viewModel.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else if viewModel.projectPapers.isEmpty {
                emptyProjectPapers(tokens: tokens)
            } else {
                LazyVStack(spacing: PaperSpacing.sm) {
                    ForEach(Array(viewModel.projectPaperRows.enumerated()), id: \.element.id) { index, row in
                        paperRow(row: row, index: index, tokens: tokens)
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

    private func paperRow(row: ProjectPaperRow, index: Int, tokens: ThemeTokens) -> some View {
        PaperCard(
            tokens: tokens,
            padding: PaperSpacing.md,
            fillOpacity: 0.56,
            borderStrength: .standard
        ) {
            HStack(spacing: PaperSpacing.md) {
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
                        }
                    }

                    if let metadata = paperMetadataText(row.paper) {
                        Text(metadata)
                            .font(.caption)
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                    }

                    if let statuses = viewModel.sourceIndexStatusesByPaperID[row.paper.id], !statuses.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(statuses) { status in
                                indexStatusBadge(status: status, isRebuilding: viewModel.rebuildingPaperIDs.contains(row.paper.id), tokens: tokens)
                            }
                        }
                    }
                }

                Spacer(minLength: PaperSpacing.md)

                if viewModel.rebuildingPaperIDs.contains(row.paper.id) {
                    ProgressView().controlSize(.small)
                } else {
                    PaperIconButton(
                        tokens: tokens,
                        systemImage: "arrow.clockwise",
                        label: "重建该论文索引",
                        prominence: .ghost,
                        action: {
                            Task {
                                await viewModel.rebuildIndex(for: row.paper.id)
                            }
                        }
                    )
                }

                PaperIconButton(
                    tokens: tokens,
                    systemImage: "book",
                    label: "从项目中打开",
                    prominence: .secondary,
                    action: {
                        onOpenPaper(row.paper.id, viewModel.project?.id ?? "")
                    }
                )

                PaperIconButton(
                    tokens: tokens,
                    systemImage: "star",
                    label: row.isMain ? "已是主论文" : "设为主论文",
                    prominence: .ghost,
                    isEnabled: !row.isMain,
                    action: {
                        Task {
                            await viewModel.setMainPaper(row.paper.id)
                        }
                    }
                )

                PaperIconButton(
                    tokens: tokens,
                    systemImage: "chevron.up",
                    label: "上移",
                    prominence: .ghost,
                    isEnabled: !row.isMain && index > (viewModel.project?.mainPaperID != nil ? 1 : 0),
                    action: {
                        Task {
                            await viewModel.movePaper(row.paper.id, direction: .up)
                        }
                    }
                )

                PaperIconButton(
                    tokens: tokens,
                    systemImage: "chevron.down",
                    label: "下移",
                    prominence: .ghost,
                    isEnabled: !row.isMain && index < viewModel.projectPaperRows.count - 1,
                    action: {
                        Task {
                            await viewModel.movePaper(row.paper.id, direction: .down)
                        }
                    }
                )

                PaperIconButton(
                    tokens: tokens,
                    systemImage: "minus.circle",
                    label: row.isMain ? "主论文不能从项目移除" : "从项目移除",
                    prominence: .ghost,
                    isDestructive: true,
                    isEnabled: !row.isMain,
                    action: {
                        Task {
                            await viewModel.removePaper(row.paper.id)
                        }
                    }
                )
            }
        }
    }

    private func indexStatusBadge(status: ProjectSourceIndexStatus, isRebuilding: Bool, tokens: ThemeTokens) -> some View {
        let (stateLabel, tint): (String, Color) = {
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

        return Button {
            Task {
                await viewModel.setSourceExcluded(status, isExcluded: !status.isExcluded)
            }
        } label: {
            HStack(spacing: 4) {
                Text("\(status.sourceTitle): \(stateLabel)")
                Text(status.isExcluded ? "· 已排除" : "· 参与检索")
            }
            .font(.caption2)
            .foregroundStyle(status.isExcluded ? tokens.textTertiary : tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(status.isExcluded ? 0.06 : 0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .help(status.isExcluded ? "点击恢复参与项目 AI 检索" : "点击从项目 AI 检索中排除此来源")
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
            isCreatingNewChat: viewModel.isCreatingNewChat,
            onSelectModelProfile: { viewModel.selectChatModelProfile($0) },
            onSelectThinkingEffort: { viewModel.setChatThinkingEffort($0) },
            onClearPendingReference: {},
            onNewChat: { Task { await viewModel.startNewProjectChat() } },
            onSend: { viewModel.sendProjectChatMessage() },
            onStop: { viewModel.stopProjectChat() },
            onOpenCitation: { entry in
                if let paperID = entry.paperID {
                    if let onOpenCitationPaper {
                        onOpenCitationPaper(paperID, entry.attachmentID, entry.pageStart)
                    } else {
                        onOpenPaper(paperID, viewModel.project?.id ?? "")
                    }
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
            onSaveMessageToNote: { content in Task { await viewModel.saveProjectChatMessageToNote(content) } },
            onJumpToPage: nil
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
                                .foregroundStyle(tokens.textSecondary)
                                .accessibilityLabel("笔记状态：\(status)")
                        }

                        Button {
                            let projectTitle = viewModel.project?.name ?? "项目笔记"
                            let fallbackContent = viewModel.noteContent
                            noteEditorController.getContent { liveMarkdown in
                                let content = liveMarkdown.isEmpty ? fallbackContent : liveMarkdown
                                Task { @MainActor in
                                    if case .failure(let error) = NoteMarkdownExporter.exportWithSavePanel(defaultTitle: projectTitle, markdown: content) {
                                        viewModel.errorMessage = error.localizedDescription
                                    }
                                }
                            }
                        } label: {
                            Label("导出 Markdown", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

                        Button {
                            Task {
                                await viewModel.saveNote()
                            }
                        } label: {
                            if viewModel.isSavingNote {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label("保存笔记", systemImage: "square.and.arrow.down")
                            }
                        }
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
                    }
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
                .buttonStyle(PaperGlassButtonStyle(.ghost, compact: true))

                Button {
                    Task {
                        let didAdd = await viewModel.addSelectedPapers()
                        if didAdd {
                            isShowingAddPaperSheet = false
                        }
                    }
                } label: {
                    Label("添加选中", systemImage: "plus")
                }
                .disabled(viewModel.selectedPaperIDsToAdd.isEmpty)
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
            TextField("搜索论文标题关键词", text: $viewModel.paperSearchText)
                .textFieldStyle(.roundedBorder)

            PaperSectionHeader(
                tokens: tokens,
                title: viewModel.selectedAddPaperFolderName,
                countText: "\(viewModel.availablePapersToAdd.count) 篇可添加"
            )

            if viewModel.isLoadingAddPaperCandidates {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.availablePapersToAdd.isEmpty {
                VStack(spacing: PaperSpacing.sm) {
                    Image(systemName: "magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(tokens.textSecondary)
                    Text(viewModel.paperSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "没有可添加论文" : "没有匹配的标题")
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
