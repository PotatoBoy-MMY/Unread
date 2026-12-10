// 作用：展示项目列表和新建项目表单。
// 运行：在主窗口切换至项目页时加载。
// 输入：ProjectsViewModel 和打开项目的回调。
// 输出：项目列表、编辑操作和项目详情导航。
// 注意事项：项目关联已入库的论文，页面配色取自当前主题。

import SwiftUI

struct ProjectsView: View {
    @ObservedObject var viewModel: ProjectsViewModel
    let onOpenProject: (ResearchProject) -> Void
    @State private var projectToDelete: ResearchProject?
    @FocusState private var isCreatingProjectNameFocused: Bool
    @ObservedObject private var commandRelay = AppCommandRelay.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            header(tokens: tokens)
            PaperDivider(tokens: tokens, strength: .standard)
            createProjectBar(tokens: tokens)
            projectList(tokens: tokens)
        }
        .padding(24)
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
        .alert("操作失败", isPresented: errorBinding) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .sheet(isPresented: editingBinding) {
            editProjectSheet(tokens: tokens)
                .frame(width: 460)
                .padding(20)
        }
        .destructiveConfirm(
            "删除项目",
            message: "只会删除项目、项目关系和项目 Markdown 笔记，不会删除论文库中的 PDF。",
            isPresented: deleteBinding
        ) {
            if let projectToDelete {
                Task {
                    await viewModel.deleteProject(projectToDelete.id)
                }
            }
            projectToDelete = nil
        }
    }

    private func header(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("项目")
                .font(.title2.weight(.semibold))
                .foregroundStyle(tokens.textPrimary)
        }
    }

    private func createProjectBar(tokens: ThemeTokens) -> some View {
        PaperCard(tokens: tokens, padding: PaperSpacing.md, borderStrength: .standard) {
            HStack(spacing: PaperSpacing.sm) {
                TextField("项目名称", text: $viewModel.newProjectName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                    .focused($isCreatingProjectNameFocused)

                paperPicker(tokens: tokens)

                TextField("描述（可选）", text: $viewModel.newProjectDescription, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...4)

                Button {
                    Task {
                        await viewModel.createProject()
                    }
                } label: {
                    Label("创建", systemImage: "plus")
                }
                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                .disabled(isCreateDisabled)
            }
        }
    }

    /// 创建按钮禁用条件：名称或主论文未填。
    private var isCreateDisabled: Bool {
        viewModel.newProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || viewModel.selectedMainPaperID == nil
    }

    /// 聚焦项目名称输入框。菜单命令与空状态按钮共用，统一走一次主线程跳转。
    private func focusNewProjectName() {
        DispatchQueue.main.async {
            isCreatingProjectNameFocused = true
        }
    }

    /// 主论文选择下拉菜单
    private func paperPicker(tokens: ThemeTokens) -> some View {
        let selectedTitle = viewModel.selectedMainPaperID.flatMap { selectedID in
            viewModel.availablePapers.first(where: { $0.id == selectedID })?.title
        }

        return PaperMenuButton(
            tokens: tokens,
            title: selectedTitle ?? "选择主论文…",
            systemImage: "doc.text",
            prominence: .secondary,
            size: .compact,
            maxLabelWidth: 220
        ) {
            Button {
                viewModel.selectedMainPaperID = nil
            } label: {
                if viewModel.selectedMainPaperID == nil {
                    Label("选择主论文…", systemImage: "checkmark")
                } else {
                    Text("不选择主论文")
                }
            }
            if !viewModel.availablePapers.isEmpty {
                Divider()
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
        .accessibilityLabel("主论文")
    }

    private func projectList(tokens: ThemeTokens) -> some View {
        Group {
            if viewModel.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.projects.isEmpty {
                emptyProjects(tokens: tokens)
            } else {
                PaperScrollView {
                    LazyVStack(spacing: PaperSpacing.sm) {
                        ForEach(viewModel.projects) { project in
                            ProjectCardRow(
                                project: project,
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
            Button {
                focusNewProjectName()
            } label: {
                Label("新建项目", systemImage: "plus")
            }
            .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
        }
    }

    private func editProjectSheet(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("编辑项目")
                .font(.headline)
                .foregroundStyle(tokens.textPrimary)
            TextField("项目名称", text: $viewModel.editingProjectName)
                .textFieldStyle(.roundedBorder)
            TextField("描述", text: $viewModel.editingProjectDescription, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...5)
            HStack {
                Spacer()
                Button("取消") {
                    viewModel.cancelEditing()
                }
                Button("保存") {
                    Task {
                        await viewModel.saveEditing()
                    }
                }
                .disabled(viewModel.editingProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
            }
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

/// 项目列表卡片行：hover 时提升描边强度，右侧保留编辑 / 删除操作。
private struct ProjectCardRow: View {
    let project: ResearchProject
    let tokens: ThemeTokens
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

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
                        if let description = project.description, !description.isEmpty {
                            Text(description)
                                .font(.caption)
                                .foregroundStyle(tokens.textSecondary)
                                .lineLimit(2)
                        }
                        Text(project.updatedAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2)
                            .foregroundStyle(tokens.textTertiary)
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
