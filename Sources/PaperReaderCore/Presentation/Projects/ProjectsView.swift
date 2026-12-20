//
//  ProjectsView.swift
//  PaperReaderCore
//
//  作用：展示研究项目列表、搜索栏与新建项目表单，支持编辑与删除项目。
//  运行：在主窗口切换至项目页时加载。
//  输入：ProjectsViewModel、打开项目回调与删除项目通知回调。
//  输出：含主论文与论文篇数摘要的项目卡片列表及项目详情导航。
//  注意事项：项目引用论文库中已有论文，不复制 PDF 文件；配色取自当前主题。
//

import SwiftUI

struct ProjectsView: View {
    @ObservedObject var viewModel: ProjectsViewModel
    let onOpenProject: (ResearchProject) -> Void
    var onProjectDeleted: ((String) -> Void)? = nil
    @State private var projectToDelete: ResearchProject?
    @FocusState private var isCreatingProjectNameFocused: Bool
    @ObservedObject private var commandRelay = AppCommandRelay.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: PaperSpacing.lg) {
                header(tokens: tokens)
                PaperDivider(tokens: tokens, strength: .standard)
                createProjectBar(tokens: tokens, width: proxy.size.width)
                projectList(tokens: tokens)
            }
            .padding(24)
        }
        .background(tokens.backgroundPrimary)
        .task {
            await viewModel.load()
        }
        // 挂载时补取：解决「菜单命令先到、项目页后挂载」的时序问题
        .task {
            guard commandRelay.consumeNewProject() else { return }
            focusNewProjectName()
        }
        // 已挂载时即时响应：解决「项目页已在、菜单命令后到」
        .onChange(of: commandRelay.pendingNewProject) { isPending in
            guard isPending, commandRelay.consumeNewProject() else { return }
            focusNewProjectName()
        }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderProjectsDidChange)) { _ in
            Task {
                await viewModel.load()
            }
        }
        .paperErrorAlert("操作失败", message: viewModel.errorMessage ?? "", isPresented: errorBinding)
        .sheet(isPresented: editingBinding) {
            editProjectSheet(tokens: tokens)
        }
        .destructiveConfirm(
            "删除项目",
            message: "只会删除项目、项目关系和项目 Markdown 笔记，不会删除论文库中的 PDF。",
            isPresented: deleteBinding
        ) {
            if let project = projectToDelete {
                Task {
                    let deleted = await viewModel.deleteProject(project.id)
                    if deleted {
                        onProjectDeleted?(project.id)
                    }
                }
            }
            projectToDelete = nil
        }
    }

    private func header(tokens: ThemeTokens) -> some View {
        HStack(spacing: PaperSpacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: PaperSpacing.sm) {
                Text("项目")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(tokens.textPrimary)
                if !viewModel.projects.isEmpty {
                    Text("\(viewModel.projects.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(tokens.textTertiary)
                }
            }

            Spacer()

            if !viewModel.projects.isEmpty {
                TextField("搜索项目或主论文", text: $viewModel.searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }
        }
    }

    private func createProjectBar(tokens: ThemeTokens, width: CGFloat) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.md, borderStrength: .standard) {
            HStack(spacing: PaperSpacing.sm) {
                TextField("项目名称", text: $viewModel.newProjectName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: min(180, max(110, width * 0.22)))
                    .focused($isCreatingProjectNameFocused)
                    .onSubmit {
                        guard !isCreateDisabled else { return }
                        Task { await viewModel.createProject() }
                    }

                paperPicker(tokens: tokens, maxLabelWidth: min(220, max(80, width - 540)))

                TextField("研究目标（可选）", text: $viewModel.newProjectDescription, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)

                Button {
                    Task {
                        await viewModel.createProject()
                    }
                } label: {
                    if viewModel.isCreating {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.small)
                            Text("创建中")
                        }
                    } else {
                        Label("创建", systemImage: "plus")
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                .fixedSize()
                .disabled(isCreateDisabled)
            }
        }
    }

    /// 创建按钮禁用条件：正在创建、名称或主论文未填。
    private var isCreateDisabled: Bool {
        viewModel.isCreating
            || viewModel.newProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || viewModel.selectedMainPaperID == nil
    }

    /// 聚焦项目名称输入框。菜单命令与空状态按钮共用，统一走一次主线程跳转。
    private func focusNewProjectName() {
        DispatchQueue.main.async {
            isCreatingProjectNameFocused = true
        }
    }

    /// 主论文选择下拉菜单
    private func paperPicker(tokens: ThemeTokens, maxLabelWidth: CGFloat) -> some View {
        let selectedTitle = viewModel.selectedMainPaperID.flatMap { selectedID in
            viewModel.availablePapers.first(where: { $0.id == selectedID })?.title
        }

        return PaperMenuButton(
            tokens: tokens,
            title: selectedTitle ?? (viewModel.availablePapers.isEmpty ? "暂无论文可选" : "选择主论文…"),
            systemImage: "doc.text",
            prominence: .secondary,
            size: .compact,
            maxLabelWidth: maxLabelWidth
        ) {
            if viewModel.availablePapers.isEmpty {
                Button("论文库中暂无论文") {}
                    .disabled(true)
            } else {
                if viewModel.selectedMainPaperID != nil {
                    Button("清除选择") {
                        viewModel.selectedMainPaperID = nil
                    }
                    Divider()
                }
                ForEach(viewModel.availablePapers) { paper in
                    Button {
                        viewModel.selectedMainPaperID = paper.id
                    } label: {
                        if viewModel.selectedMainPaperID == paper.id {
                            Label(paper.title, systemImage: "checkmark")
                        } else {
                            Text(paper.title)
                        }
                    }
                }
            }
        }
        .disabled(viewModel.isCreating || viewModel.availablePapers.isEmpty)
        .help(selectedTitle ?? "主论文")
        .accessibilityLabel("主论文")
    }

    private func projectList(tokens: ThemeTokens) -> some View {
        Group {
            if viewModel.isLoading && viewModel.projects.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.projects.isEmpty {
                emptyProjects(tokens: tokens)
            } else if viewModel.filteredProjects.isEmpty {
                PaperEmptyState(
                    tokens: tokens,
                    systemImage: "magnifyingglass",
                    title: "没有匹配的项目",
                    message: nil
                )
            } else {
                PaperScrollView {
                    LazyVStack(spacing: PaperSpacing.sm) {
                        ForEach(viewModel.filteredProjects) { project in
                            ProjectCardRow(
                                project: project,
                                mainPaperTitle: viewModel.mainPaperTitlesByProjectID[project.id],
                                paperCount: viewModel.paperCountsByProjectID[project.id],
                                tokens: tokens,
                                onOpen: {
                                    onOpenProject(project)
                                },
                                onEdit: {
                                    viewModel.beginEditing(project)
                                },
                                onDelete: {
                                    projectToDelete = project
                                }
                            )
                        }
                    }
                    .padding(.bottom, PaperSpacing.xs)
                }
            }
        }
    }

    private func emptyProjects(tokens: ThemeTokens) -> some View {
        PaperEmptyState(
            tokens: tokens,
            systemImage: "folder.badge.plus",
            title: "还没有项目",
            message: nil
        ) {
            if !viewModel.availablePapers.isEmpty {
                Button {
                    focusNewProjectName()
                } label: {
                    Label("新建项目", systemImage: "plus")
                }
                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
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
                    viewModel.cancelEditing()
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))
                .keyboardShortcut(.cancelAction)

                Button("保存") {
                    Task {
                        await viewModel.saveEditing()
                    }
                }
                .disabled(
                    viewModel.isSavingEdit
                        || viewModel.editingProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .buttonStyle(PaperGlassButtonStyle(.primary))
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(tokens.backgroundPrimary)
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

    private var editingBinding: Binding<Bool> {
        Binding(
            get: { viewModel.editingProjectID != nil },
            set: { newValue in
                if !newValue {
                    viewModel.cancelEditing()
                }
            }
        )
    }

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { projectToDelete != nil },
            set: { newValue in
                if !newValue {
                    projectToDelete = nil
                }
            }
        )
    }
}

/// 项目列表卡片行：hover 时提升描边强度，展示主论文、论文篇数与更新时间，右侧保留编辑 / 删除操作。
private struct ProjectCardRow: View {
    let project: ResearchProject
    let mainPaperTitle: String?
    let paperCount: Int?
    let tokens: ThemeTokens
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    private var metadataLine: String {
        var parts: [String] = []
        if let paperCount {
            parts.append("\(paperCount) 篇")
        }
        if let mainPaperTitle, !mainPaperTitle.isEmpty {
            parts.append("主论文：\(mainPaperTitle)")
        }
        parts.append(project.updatedAt.formatted(date: .abbreviated, time: .shortened))
        return parts.joined(separator: " · ")
    }

    var body: some View {
        PaperCard(
            tokens: tokens,
            padding: PaperSpacing.md,
            borderStrength: isHovering ? .strong : .standard
        ) {
            HStack(spacing: PaperSpacing.md) {
                Button(action: onOpen) {
                    VStack(alignment: .leading, spacing: PaperSpacing.xs) {
                        Text(project.name)
                            .font(.headline)
                            .foregroundStyle(tokens.textPrimary)
                            .lineLimit(1)
                        if let description = project.description, !description.isEmpty {
                            Text(description)
                                .font(.caption)
                                .foregroundStyle(tokens.textSecondary)
                                .lineLimit(2)
                        }
                        Text(metadataLine)
                            .font(.caption2)
                            .foregroundStyle(tokens.textTertiary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开项目 \(project.name)")

                HStack(spacing: PaperSpacing.sm) {
                    PaperIconButton(
                        tokens: tokens,
                        systemImage: "pencil",
                        label: "编辑项目",
                        prominence: .ghost,
                        action: onEdit
                    )

                    PaperIconButton(
                        tokens: tokens,
                        systemImage: "trash",
                        label: "删除项目",
                        prominence: .ghost,
                        isDestructive: true,
                        action: onDelete
                    )
                }
            }
        }
        .onHover { hovering in
            isHovering = hovering
        }
        .paperAnimation(PaperMotion.quick, value: isHovering)
    }
}
