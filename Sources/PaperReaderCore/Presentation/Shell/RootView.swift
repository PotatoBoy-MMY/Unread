//
//  RootView.swift
//  PaperReaderCore
//
//  作用：应用的主壳（Shell）视图，包含左侧边栏（导航与文件夹树）与右侧主内容区，管理页面路由与全局初始化。
//  运行：作为 macOS 应用的主窗口根视图运行。
//  输入：通过 AppContainer 容器注入所有层级的依赖。
//  输出：展示论文库、项目管理、设置和阅读器界面，处理不同界面间的交互状态同步。
//  注意事项：
//   - 在 .task 块中将 folderTreeViewModel.onPaperMoved 绑定至 libraryViewModel.load()，确保论文拖拽移动文件夹后，论文列表自动刷新。
//   - 侧边栏宽度与折叠状态通过 AppStorage 持久化；文件夹树占据侧边栏剩余高度。
//   - 菜单栏命令通过 NotificationCenter 下发（见 AppCommands.swift），本视图负责路由切换与向子页面转发。
//

import AppKit
import SwiftUI

public struct RootView: View {
    private static let minSidebarWidth: Double = 184
    private static let maxSidebarWidth: Double = 360
    private static let collapsedSidebarWidth: CGFloat = 72

    private let container: AppContainer
    @StateObject private var libraryViewModel: LibraryViewModel
    @StateObject private var projectsViewModel: ProjectsViewModel
    @StateObject private var folderTreeViewModel: FolderTreeViewModel
    @StateObject private var updateViewModel: AppUpdateViewModel
    @State private var route: AppRoute = .library
    @State private var openReaderTabs: [ReaderTab] = []
    @State private var lastActiveReaderTabID: String?
    @State private var isImmersiveReadingMode = false
    @State private var isLibraryExpanded = true
    @State private var sidebarDragStartWidth: Double?
    @State private var isHoveringSidebarResizeHandle = false
    @AppStorage("PaperReader.sidebarWidth") private var sidebarWidth: Double = 216
    @AppStorage("PaperReader.sidebarCollapsed") private var isSidebarCollapsed = false
    @Environment(\.colorScheme) private var colorScheme

    public init(container: AppContainer) {
        self.container = container
        _libraryViewModel = StateObject(wrappedValue: LibraryViewModel(
            listPapersUseCase: container.listPapersUseCase,
            listPaperItemsUseCase: container.listPaperItemsUseCase,
            listPapersInFolderUseCase: container.listPapersInFolderUseCase,
            importPaperUseCase: container.importPaperUseCase,
            importSupplementaryAttachmentUseCase: container.importSupplementaryAttachmentUseCase,
            renamePaperUseCase: container.renamePaperUseCase,
            deletePaperUseCase: container.deletePaperUseCase,
            deleteSupplementaryAttachmentUseCase: container.deleteSupplementaryAttachmentUseCase,
            updatePaperMetadataUseCase: container.updatePaperMetadataUseCase,
            updatePaperReadingStatusUseCase: container.updatePaperReadingStatusUseCase,
            enrichPaperMetadataUseCase: container.enrichPaperMetadataUseCase,
            importPaperFromIdentifierUseCase: container.importPaperFromIdentifierUseCase,
            exportLibraryUseCase: container.exportLibraryUseCase,
            searchLibraryUseCase: container.searchLibraryUseCase,
            removePaperFromFolderUseCase: container.removePaperFromFolderUseCase,
            listProjectsUseCase: container.listProjectsUseCase,
            addPapersToProjectUseCase: container.addPapersToProjectUseCase,
            resolveReaderProjectContextUseCase: container.resolveReaderProjectContextUseCase
        ))
        _projectsViewModel = StateObject(wrappedValue: ProjectsViewModel(
            listProjectsUseCase: container.listProjectsUseCase,
            createProjectUseCase: container.createProjectUseCase,
            updateProjectUseCase: container.updateProjectUseCase,
            deleteProjectUseCase: container.deleteProjectUseCase,
            listPapersUseCase: container.listPapersUseCase,
            loadProjectDetailUseCase: container.loadProjectDetailUseCase
        ))
        _folderTreeViewModel = StateObject(wrappedValue: FolderTreeViewModel(
            listFoldersUseCase: container.listFoldersUseCase,
            createFolderUseCase: container.createFolderUseCase,
            renameFolderUseCase: container.renameFolderUseCase,
            deleteFolderUseCase: container.deleteFolderUseCase,
            movePaperToFolderUseCase: container.movePaperToFolderUseCase,
            removePaperFromFolderUseCase: container.removePaperFromFolderUseCase
        ))
        _updateViewModel = StateObject(wrappedValue: AppUpdateViewModel(
            checkUseCase: container.checkForAppUpdateUseCase,
            performUseCase: container.performAppUpdateUseCase
        ))
    }

    public var body: some View {
        let tokens = container.themeManager.tokens(for: colorScheme)

        HStack(spacing: 0) {
            if !route.isReader {
                sidebar(tokens: tokens)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    tokens.backgroundPrimary.ignoresSafeArea(.container, edges: .top)
                }
        }
        .frame(minWidth: 980, minHeight: 640)
        .tint(tokens.accent)
        .environmentObject(container.themeManager)
        .task {
            folderTreeViewModel.onPaperMoved = { [weak libraryViewModel] in
                Task {
                    await libraryViewModel?.load()
                }
            }
            folderTreeViewModel.onPDFsDropped = { [weak libraryViewModel] urls, folderID in
                Task {
                    await libraryViewModel?.importPDFs(from: urls, targetFolderID: folderID)
                }
            }
            await folderTreeViewModel.load()
            Task {
                await container.pdfTranslationEngineManager.ensureInstalledOnLaunchIfNeeded()
            }
            await updateViewModel.checkForUpdates(userInitiated: false)
        }
        .alert(
            "更新已准备就绪",
            isPresented: Binding(
                get: { updateViewModel.restartPromptRelease != nil },
                set: { if !$0 { updateViewModel.restartPromptRelease = nil } }
            ),
            presenting: updateViewModel.restartPromptRelease
        ) { _ in
            Button("立即重启更新") {
                updateViewModel.confirmRestartAndApply()
            }
            Button("稍后", role: .cancel) {}
        } message: { release in
            Text("新版本 \(release.tagName) 已校验完成，重启「\(AppBranding.displayName)」即可生效。")
        }
        .alert(
            "发现新版本",
            isPresented: Binding(
                get: { updateViewModel.manualAvailableReleasePrompt != nil },
                set: { if !$0 { updateViewModel.manualAvailableReleasePrompt = nil } }
            ),
            presenting: updateViewModel.manualAvailableReleasePrompt
        ) { release in
            Button("立即下载更新") {
                updateViewModel.startDownload(release: release)
            }
            Button("前往 GitHub") {
                updateViewModel.openReleasePage(for: release)
            }
            Button("稍后", role: .cancel) {}
        } message: { release in
            Text("检测到云端新版本 \(release.tagName)（当前版本 v\(AppBranding.currentVersion())）。")
        }
        .alert(
            updateViewModel.errorPrompt?.title ?? "更新失败",
            isPresented: Binding(
                get: { updateViewModel.errorPrompt != nil },
                set: { if !$0 { updateViewModel.errorPrompt = nil } }
            ),
            presenting: updateViewModel.errorPrompt
        ) { prompt in
            if let release = prompt.release {
                Button("重试") {
                    updateViewModel.startDownload(release: release)
                }
                Button("前往 GitHub 下载") {
                    updateViewModel.openReleasePage(for: release)
                }
            }
            Button("关闭", role: .cancel) {}
        } message: { prompt in
            Text(prompt.message)
        }
        .alert(
            "版本检查",
            isPresented: Binding(
                get: { updateViewModel.manualCheckNoticeMessage != nil },
                set: { if !$0 { updateViewModel.manualCheckNoticeMessage = nil } }
            ),
            presenting: updateViewModel.manualCheckNoticeMessage
        ) { _ in
            Button("好", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .onChange(of: folderTreeViewModel.selectedFolderID) { newID in
            Task {
                await libraryViewModel.selectFolder(newID)
            }
        }
        .onChange(of: route) { nextRoute in
            if !nextRoute.isReader && isImmersiveReadingMode {
                isImmersiveReadingMode = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderMenuCommand)) { notification in
            guard let command = AppMenuCommandSender.command(from: notification) else {
                return
            }
            handleMenuCommand(command)
        }
    }

    // MARK: - 菜单命令

    private func handleMenuCommand(_ command: AppMenuCommand) {
        guard ReaderImmersiveModePolicy.shouldAllowMenuCommand(command, isImmersiveMode: isImmersiveReadingMode) else {
            return
        }
        switch command {
        case .showLibrary:
            route = .library
            isLibraryExpanded = true
            isSidebarCollapsed = false
        case .showProjects:
            route = .projects
        case .showSettings:
            route = .settings
        case .importPDF:
            // 先切路由，再把请求放进中转站：目标页面可能还没挂载，
            // 直接广播通知会在这个时间窗里丢掉（见 AppCommandRelay 的说明）。
            route = .library
            isLibraryExpanded = true
            isSidebarCollapsed = false
            AppCommandRelay.shared.request(.importPDF)
        case .newProject:
            route = .projects
            AppCommandRelay.shared.request(.newProject)
        case .toggleChatPanel:
            guard route.isReader || route.isProjectDetail else {
                return
            }
            AppCommandRelay.shared.request(.toggleChatPanel)
        case .findInPDF:
            guard route.isReader else {
                return
            }
            AppCommandRelay.shared.request(.findInPDF)
        case .checkForUpdates:
            Task {
                await updateViewModel.checkForUpdates(userInitiated: true)
            }
        }
    }

    private func openInReaderTab(
        paperID: String,
        title: String,
        projectID: String?,
        attachmentID: String?,
        initialPage: Int? = nil
    ) {
        let tabID = "\(paperID)::\(attachmentID ?? "main")"
        let resolvedProjectID: String?
        if let index = openReaderTabs.firstIndex(where: { $0.id == tabID }) {
            var existing = openReaderTabs[index]
            existing.projectID = projectID ?? existing.projectID
            resolvedProjectID = existing.projectID
            if !title.isEmpty {
                existing.title = title
            }
            if let initialPage {
                existing.navigationPage = initialPage
                existing.navigationToken = UUID()
            }
            openReaderTabs[index] = existing
        } else {
            resolvedProjectID = projectID
            openReaderTabs.append(ReaderTab(
                id: tabID,
                paperID: paperID,
                title: title.isEmpty ? "加载中…" : title,
                projectID: projectID,
                attachmentID: attachmentID,
                initialPage: initialPage
            ))
        }
        lastActiveReaderTabID = tabID
        route = .reader(
            paperID: paperID,
            projectID: resolvedProjectID,
            attachmentID: attachmentID,
            initialPage: nil
        )
    }

    private func resumeLastReaderTab() {
        let target = openReaderTabs.first(where: { $0.id == lastActiveReaderTabID }) ?? openReaderTabs.last
        guard let target else { return }
        lastActiveReaderTabID = target.id
        route = .reader(
            paperID: target.paperID,
            projectID: target.projectID,
            attachmentID: target.attachmentID,
            initialPage: nil
        )
    }

    private func closeReaderTab(_ tab: ReaderTab) {
        let wasCurrent = route.matchesTab(tab)
        openReaderTabs.removeAll { $0.id == tab.id }
        if lastActiveReaderTabID == tab.id {
            lastActiveReaderTabID = openReaderTabs.last?.id
        }
        guard wasCurrent else { return }
        if let next = openReaderTabs.last {
            lastActiveReaderTabID = next.id
            route = .reader(
                paperID: next.paperID,
                projectID: next.projectID,
                attachmentID: next.attachmentID,
                initialPage: nil
            )
        } else if let projectID = tab.projectID {
            route = .projectDetail(projectID: projectID)
        } else {
            route = .library
        }
    }

    @ViewBuilder
    private func readerTabBar(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            // 顶部 1pt 分隔线可防止紧邻隐藏标题栏的 ScrollView 自动吃入顶部安全区导致文档视图与按钮命中区域错位
            PaperDivider(tokens: tokens)
                .allowsHitTesting(false)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(openReaderTabs) { tab in
                        ReaderTabPill(
                            title: tab.title,
                            isSelected: route.matchesTab(tab),
                            tokens: tokens,
                            onSelect: {
                                lastActiveReaderTabID = tab.id
                                route = .reader(
                                    paperID: tab.paperID,
                                    projectID: tab.projectID,
                                    attachmentID: tab.attachmentID,
                                    initialPage: nil
                                )
                            },
                            onClose: {
                                closeReaderTab(tab)
                            }
                        )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .fixedSize(horizontal: false, vertical: true)

            PaperDivider(tokens: tokens)
                .allowsHitTesting(false)
        }
        .background(tokens.backgroundPrimary)
    }

    // MARK: - 侧边栏

    private func sidebar(tokens: ThemeTokens) -> some View {
        HStack(spacing: 0) {
            Group {
                if isSidebarCollapsed {
                    collapsedSidebar(tokens: tokens)
                } else {
                    expandedSidebar(tokens: tokens)
                }
            }
            .frame(width: isSidebarCollapsed ? Self.collapsedSidebarWidth : CGFloat(sidebarWidth))
            .frame(maxHeight: .infinity, alignment: .top)
            .clipped()
            .background {
                DeepFrostedSidebarBackdrop(tokens: tokens)
                    .ignoresSafeArea(.container, edges: .top)
            }

            if isSidebarCollapsed {
                PaperDivider(tokens: tokens, strength: .standard, isVertical: true)
            } else {
                sidebarResizeHandle(tokens: tokens)
            }
        }
    }

    private func expandedSidebar(tokens: ThemeTokens) -> some View {
        let showsFolderTree = route == .library && isLibraryExpanded

        return VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            brandRow(tokens: tokens)

            // 论文库 + 文件夹树：文件夹树占据侧边栏剩余高度
            VStack(alignment: .leading, spacing: 0) {
                librarySidebarButton(tokens: tokens)

                if showsFolderTree {
                    PaperScrollView(indicatorStyle: .scrollOnly) {
                        FolderTreeView(
                            viewModel: folderTreeViewModel,
                            tokens: tokens
                        )
                    }
                    .frame(maxHeight: .infinity)
                    .padding(.top, 2)
                }
            }
            .frame(maxHeight: showsFolderTree ? .infinity : nil, alignment: .top)

            sidebarButton("项目", systemImage: "folder", route: .projects, isSelected: route.isProjects, tokens: tokens)
            sidebarButton("设置", systemImage: "gearshape", route: .settings, tokens: tokens)

            if !openReaderTabs.isEmpty {
                Button {
                    resumeLastReaderTab()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "book.pages")
                            .font(.body.weight(.semibold))
                            .frame(width: 22, alignment: .center)
                        Text(openReaderTabs.count > 1 ? "继续阅读（\(openReaderTabs.count)）" : "继续阅读")
                            .font(.body.weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(tokens.accent)
                    .padding(.horizontal, PaperSpacing.md)
                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                    .modifier(SidebarGlassRow(tokens: tokens))
                }
                .buttonStyle(.plain)
                .help("返回已打开的阅读标签页")
                .accessibilityLabel("继续阅读")
            }

            if !showsFolderTree {
                Spacer(minLength: 0)
            }
            HStack(spacing: PaperSpacing.sm) {
                SidebarAppearanceButton(tokens: tokens)
                if updateViewModel.shouldShowUpdateButton {
                    SidebarUpdateCapsuleButton(viewModel: updateViewModel, tokens: tokens)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, PaperSpacing.lg)
        .padding(.vertical, PaperSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func collapsedSidebar(tokens: ThemeTokens) -> some View {
        VStack(spacing: PaperSpacing.md) {
            Button {
                isSidebarCollapsed = false
            } label: {
                brandMark(tokens: tokens)
                    .padding(2)
                    .modifier(SidebarGlassRow(tokens: tokens))
            }
            .buttonStyle(.plain)
            .help("展开侧边栏")
            .accessibilityLabel("展开侧边栏")

            Button {
                isSidebarCollapsed = false
            } label: {
                Image(systemName: "sidebar.leading")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tokens.textSecondary)
                    .frame(width: 34, height: 28)
                    .modifier(SidebarGlassRow(tokens: tokens))
            }
            .buttonStyle(.plain)
            .help("展开侧边栏")
            .accessibilityLabel("展开侧边栏")

            PaperDivider(tokens: tokens, strength: .subtle)
                .padding(.horizontal, 6)

            collapsedSidebarButton(
                systemImage: "books.vertical",
                label: "论文库",
                isSelected: route == .library,
                tokens: tokens
            ) {
                route = .library
                isLibraryExpanded = true
            }

            collapsedSidebarButton(
                systemImage: "folder",
                label: "项目",
                isSelected: route.isProjects,
                tokens: tokens
            ) {
                route = .projects
            }

            collapsedSidebarButton(
                systemImage: "gearshape",
                label: "设置",
                isSelected: route == .settings,
                tokens: tokens
            ) {
                route = .settings
            }

            if !openReaderTabs.isEmpty {
                collapsedSidebarButton(
                    systemImage: "book.pages",
                    label: "继续阅读",
                    isSelected: false,
                    tokens: tokens
                ) {
                    resumeLastReaderTab()
                }
            }

            Spacer(minLength: 0)

            if updateViewModel.shouldShowUpdateButton {
                SidebarCollapsedUpdateButton(viewModel: updateViewModel, tokens: tokens)
            }

            SidebarAppearanceButton(tokens: tokens)
        }
        .padding(.vertical, PaperSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func brandRow(tokens: ThemeTokens) -> some View {
        HStack(spacing: 10) {
            brandMark(tokens: tokens)

            Text(AppBranding.displayName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tokens.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 0)

            Button {
                isSidebarCollapsed = true
            } label: {
                Image(systemName: "sidebar.leading")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tokens.textSecondary)
                    .frame(width: 28, height: 28)
                    .modifier(SidebarGlassRow(tokens: tokens))
            }
            .buttonStyle(.plain)
            .help("折叠侧边栏")
            .accessibilityLabel("折叠侧边栏")
        }
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private func brandMark(tokens: ThemeTokens) -> some View {
        if let brandImage = AppBrandIcon.loadNSImage() {
            Image(nsImage: brandImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 34, height: 34)
        } else {
            let shape = RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous)

            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tokens.accentForeground)
                .frame(width: 34, height: 34)
                .background(tokens.accent, in: shape)
                .overlay {
                    LiquidGlassRimStroke(shape: shape, base: Color.black.opacity(0.10), highlightOpacity: 0.26)
                }
        }
    }

    private func sidebarResizeHandle(tokens: ThemeTokens) -> some View {
        Rectangle()
            .fill(tokens.borderDefault)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .overlay {
                Rectangle()
                    .fill(Color.clear)
                    .frame(width: 10)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { value in
                                if sidebarDragStartWidth == nil {
                                    sidebarDragStartWidth = sidebarWidth
                                }
                                guard let startWidth = sidebarDragStartWidth else {
                                    return
                                }
                                var transaction = Transaction()
                                transaction.disablesAnimations = true
                                withTransaction(transaction) {
                                    sidebarWidth = min(
                                        max(startWidth + Double(value.translation.width), Self.minSidebarWidth),
                                        Self.maxSidebarWidth
                                    )
                                }
                            }
                            .onEnded { _ in
                                sidebarDragStartWidth = nil
                            }
                    )
                    .onHover { hovering in
                        guard hovering != isHoveringSidebarResizeHandle else { return }
                        isHoveringSidebarResizeHandle = hovering
                        if hovering {
                            NSCursor.resizeLeftRight.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .help("拖动调整侧边栏宽度")
                    .accessibilityLabel("调整侧边栏宽度")
            }
            .onDisappear {
                sidebarDragStartWidth = nil
                if isHoveringSidebarResizeHandle {
                    isHoveringSidebarResizeHandle = false
                    NSCursor.pop()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        let tokens = container.themeManager.tokens(for: colorScheme)
        ZStack {
            if !openReaderTabs.isEmpty {
                // 保活所有已打开的阅读标签页，避免切标签或临时返回论文库时销毁 ReaderViewModel 中断全文翻译与流式对话
                VStack(spacing: 0) {
                    if !isImmersiveReadingMode {
                        readerTabBar(tokens: tokens)
                    }
                    ZStack {
                        ForEach(openReaderTabs) { tab in
                            let isTabActive = route.matchesTab(tab)
                            ReaderView(
                                paperID: tab.paperID,
                                projectID: tab.projectID,
                                attachmentID: tab.attachmentID,
                                initialPage: tab.initialPage,
                                isActiveTab: isTabActive,
                                navigationPage: tab.navigationPage,
                                navigationToken: tab.navigationToken,
                                container: container,
                                isImmersiveMode: isTabActive ? $isImmersiveReadingMode : .constant(false),
                                onBack: {
                                    if let projectID = tab.projectID {
                                        route = .projectDetail(projectID: projectID)
                                    } else {
                                        route = .library
                                    }
                                },
                                onOpenAttachment: { openedAttachmentID in
                                    let currentTitle = openReaderTabs.first(where: { $0.paperID == tab.paperID })?.title ?? ""
                                    openInReaderTab(
                                        paperID: tab.paperID,
                                        title: currentTitle,
                                        projectID: tab.projectID,
                                        attachmentID: openedAttachmentID
                                    )
                                },
                                onOpenRelatedPaper: { targetPaperID, targetAttachmentID, targetPage in
                                    openInReaderTab(
                                        paperID: targetPaperID,
                                        title: "",
                                        projectID: tab.projectID,
                                        attachmentID: targetAttachmentID,
                                        initialPage: targetPage
                                    )
                                },
                                onPaperLoaded: { loadedPaper in
                                    for idx in openReaderTabs.indices where openReaderTabs[idx].paperID == loadedPaper.id {
                                        openReaderTabs[idx].title = loadedPaper.title
                                    }
                                }
                            )
                            .opacity(isTabActive ? 1 : 0)
                            .allowsHitTesting(isTabActive)
                            .zIndex(isTabActive ? 1 : 0)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .ignoresSafeArea(.container, edges: (route.isReader && isImmersiveReadingMode) ? .top : [])
                .opacity(route.isReader ? 1 : 0)
                .allowsHitTesting(route.isReader)
                .zIndex(route.isReader ? 1 : 0)
            }

            if !route.isReader {
                nonReaderContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(tokens.backgroundPrimary)
                    .zIndex(2)
            }
        }
    }

    @ViewBuilder
    private var nonReaderContent: some View {
        switch route {
        case .library:
            LibraryView(
                viewModel: libraryViewModel,
                onOpenPaper: { paper in
                    openInReaderTab(paperID: paper.id, title: paper.title, projectID: nil, attachmentID: nil)
                },
                onOpenAttachment: { paper, attachment in
                    openInReaderTab(paperID: paper.id, title: paper.title, projectID: nil, attachmentID: attachment.id)
                },
                onOpenProject: { project in
                    route = .projectDetail(projectID: project.id)
                },
                onPaperDeleted: { paperID in
                    openReaderTabs.removeAll { $0.paperID == paperID }
                    if let lastID = lastActiveReaderTabID, !openReaderTabs.contains(where: { $0.id == lastID }) {
                        lastActiveReaderTabID = openReaderTabs.last?.id
                    }
                }
            )
        case .projects:
            ProjectsView(
                viewModel: projectsViewModel,
                onOpenProject: { project in route = .projectDetail(projectID: project.id) },
                onProjectDeleted: { handleProjectDeleted($0) }
            )
        case .projectDetail(let projectID):
            ProjectDetailView(
                projectID: projectID,
                container: container,
                onBack: { route = .projects },
                onProjectDeleted: { handleProjectDeleted($0) },
                onOpenPaper: { paperID, projectID in
                    openInReaderTab(paperID: paperID, title: "", projectID: projectID, attachmentID: nil)
                },
                onOpenCitationPaper: { paperID, attachmentID, targetPage in
                    openInReaderTab(
                        paperID: paperID,
                        title: "",
                        projectID: projectID,
                        attachmentID: attachmentID,
                        initialPage: targetPage
                    )
                }
            )
            .id(projectID)
        case .settings:
            SettingsView(container: container)
        case .reader:
            EmptyView()
        }
    }

    private func handleProjectDeleted(_ deletedProjectID: String) {
        for index in openReaderTabs.indices where openReaderTabs[index].projectID == deletedProjectID {
            openReaderTabs[index].projectID = nil
        }
        if case .projectDetail(let currentID) = route, currentID == deletedProjectID {
            route = .projects
        }
    }

    private func sidebarButton(
        _ title: String,
        systemImage: String,
        route target: AppRoute,
        isSelected: Bool? = nil,
        tokens: ThemeTokens
    ) -> some View {
        let selected = isSelected ?? (route == target)
        return Button {
            route = target
        } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                    .frame(width: 22, alignment: .center)
                Text(title)
                    .font(.body.weight(.semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? tokens.textPrimary : tokens.textSecondary)
            .padding(.horizontal, PaperSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .modifier(SidebarGlassRow(tokens: tokens, isSelected: selected))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func collapsedSidebarButton(
        systemImage: String,
        label: String,
        isSelected: Bool,
        tokens: ThemeTokens,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isSelected ? tokens.textPrimary : tokens.textSecondary)
                .frame(width: 38, height: 38)
                .modifier(SidebarGlassRow(tokens: tokens, isSelected: isSelected))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func librarySidebarButton(tokens: ThemeTokens) -> some View {
        let isLibraryExpandedActive = route == .library && isLibraryExpanded
        let isLibraryCollapsedSelected = route == .library && !isLibraryExpanded

        return Button {
            if route != .library {
                route = .library
                isLibraryExpanded = true
            } else {
                isLibraryExpanded.toggle()
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "books.vertical")
                    .font(.body.weight(.semibold))
                    .frame(width: 22, alignment: .center)
                Text("论文库")
                    .font(.body.weight(.semibold))

                Spacer(minLength: 0)

                Image(systemName: isLibraryExpandedActive ? "chevron.down" : "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tokens.textSecondary)
            }
            .foregroundStyle(route == .library ? tokens.textPrimary : tokens.textSecondary)
            .padding(.horizontal, PaperSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            // 展开文件夹树时，选中态只落在下方具体目录行，避免「论文库」与子项双高亮和常灰
            .modifier(SidebarGlassRow(tokens: tokens, isSelected: isLibraryCollapsedSelected))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("论文库")
        .accessibilityAddTraits(isLibraryCollapsedSelected ? .isSelected : [])
    }
}

private struct SidebarAppearanceButton: View {
    let tokens: ThemeTokens
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        let mode = themeManager.appearanceMode
        let nextMode: AppAppearanceMode = switch mode {
        case .system: .light
        case .light: .dark
        case .dark: .system
        }

        Button {
            themeManager.appearanceMode = nextMode
        } label: {
            Image(systemName: mode.systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tokens.textSecondary)
                .frame(width: 38, height: 32)
                .modifier(SidebarGlassRow(tokens: tokens))
        }
        .buttonStyle(.plain)
        .help("当前外观：\(mode.displayName)。切换为\(nextMode.displayName)")
        .accessibilityLabel("切换外观")
        .accessibilityValue(mode.displayName)
    }
}

private struct SidebarUpdateCapsuleButton: View {
    @ObservedObject var viewModel: AppUpdateViewModel
    let tokens: ThemeTokens
    @State private var isHovering = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        let releaseVersion = viewModel.availableRelease?.tagName ?? ""

        return Button {
            viewModel.handleUpdateButtonTap()
        } label: {
            HStack(spacing: 5) {
                if viewModel.isBusy {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(tokens.accentForeground)
                } else if case .readyToRestart = viewModel.state {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                } else {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                }

                Text(viewModel.capsuleButtonTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(tokens.accentForeground)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background {
                shape.fill(tokens.accent)
                if isHovering && !viewModel.isBusy {
                    shape.fill(tokens.accentForeground.opacity(0.10))
                }
                LiquidGlassRimStroke(shape: shape, base: Color.black.opacity(0.10), highlightOpacity: 0.26)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isBusy)
        .onHover { isHovering = $0 }
        .paperAnimation(PaperMotion.quick, value: isHovering)
        .help(releaseVersion.isEmpty ? "下载更新" : "发现新版本 \(releaseVersion)")
        .accessibilityLabel(viewModel.capsuleButtonTitle)
        .accessibilityValue(releaseVersion)
    }
}

private struct SidebarCollapsedUpdateButton: View {
    @ObservedObject var viewModel: AppUpdateViewModel
    let tokens: ThemeTokens
    @State private var isHovering = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        let releaseVersion = viewModel.availableRelease?.tagName ?? ""

        return Button {
            viewModel.handleUpdateButtonTap()
        } label: {
            Group {
                if viewModel.isBusy {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(tokens.accentForeground)
                } else if case .readyToRestart = viewModel.state {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                } else {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            .foregroundStyle(tokens.accentForeground)
            .frame(width: 38, height: 32)
            .background {
                shape.fill(tokens.accent)
                if isHovering && !viewModel.isBusy {
                    shape.fill(tokens.accentForeground.opacity(0.10))
                }
                LiquidGlassRimStroke(shape: shape, base: Color.black.opacity(0.10), highlightOpacity: 0.26)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isBusy)
        .onHover { isHovering = $0 }
        .paperAnimation(PaperMotion.quick, value: isHovering)
        .help(releaseVersion.isEmpty ? viewModel.capsuleButtonTitle : "\(viewModel.capsuleButtonTitle)（\(releaseVersion)）")
        .accessibilityLabel(viewModel.capsuleButtonTitle)
        .accessibilityValue(releaseVersion)
    }
}

private struct ReaderTabPill: View {
    let title: String
    let isSelected: Bool
    let tokens: ThemeTokens
    let onSelect: () -> Void
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHoveringClose = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)

        HStack(spacing: 4) {
            Button(action: onSelect) {
                HStack(spacing: 5) {
                    Image(systemName: "doc.text")
                        .font(.caption2)
                    Text(title)
                        .font(.caption.weight(isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .frame(maxWidth: 180, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isHoveringClose ? tokens.textPrimary : tokens.textSecondary)
                    .frame(width: 18, height: 18)
                    .background(
                        isHoveringClose
                            ? tokens.accentSoft.opacity(colorScheme == .dark ? 0.55 : 0.65)
                            : Color.clear,
                        in: Circle()
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { isHoveringClose = $0 }
            .paperAnimation(PaperMotion.quick, value: isHoveringClose)
            .help("关闭标签页")
            .accessibilityLabel("关闭标签页")
        }
        .foregroundStyle(isSelected ? tokens.textPrimary : tokens.textSecondary)
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .padding(.vertical, 3)
        .background(
            isSelected
                ? tokens.accentSoft.opacity(colorScheme == .dark ? 0.35 : 0.45)
                : Color.clear,
            in: shape
        )
        .overlay {
            shape
                .strokeBorder(isSelected ? tokens.borderStrong : tokens.borderSubtle, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

private struct ReaderTab: Identifiable, Equatable {
    let id: String
    let paperID: String
    var title: String
    var projectID: String?
    var attachmentID: String?
    var initialPage: Int?
    var navigationPage: Int? = nil
    var navigationToken: UUID = UUID()
}

private enum AppRoute: Equatable {
    case library
    case projects
    case projectDetail(projectID: String)
    case reader(paperID: String, projectID: String?, attachmentID: String?, initialPage: Int?)
    case settings

    var isReader: Bool {
        if case .reader = self {
            return true
        }
        return false
    }

    var isProjects: Bool {
        switch self {
        case .projects, .projectDetail:
            return true
        default:
            return false
        }
    }

    var isProjectDetail: Bool {
        if case .projectDetail = self {
            return true
        }
        return false
    }

    func matchesTab(_ tab: ReaderTab) -> Bool {
        if case .reader(let paperID, _, let attachmentID, _) = self {
            return paperID == tab.paperID && attachmentID == tab.attachmentID
        }
        return false
    }
}

private struct ReaderRouteIdentity: Hashable {
    let paperID: String
    let projectID: String?
    let attachmentID: String?
    let initialPage: Int?
}

public struct BootstrapErrorView: View {
    private let message: String
    @State private var didCopy = false

    public init(message: String) {
        self.message = message
    }

    public var body: some View {
        let tokens = ThemeTokens.forColorScheme(.dark)

        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 38, weight: .regular))
                .foregroundStyle(tokens.warning)

            Text("\(AppBranding.displayName) 启动失败")
                .font(.title3.weight(.semibold))
                .foregroundStyle(tokens.textPrimary)

            Text(message)
                .font(.callout)
                .foregroundStyle(tokens.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            Button {
                copyErrorReport()
            } label: {
                Label(didCopy ? "已复制" : "复制错误信息", systemImage: didCopy ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
            .help("复制错误信息，便于反馈问题")
            .accessibilityLabel("复制错误信息")
        }
        .padding(32)
        .frame(minWidth: 560, minHeight: 320)
        .background(tokens.backgroundPrimary)
    }

    private func copyErrorReport() {
        let report = """
        \(AppBranding.displayName) 启动失败
        \(message)
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        didCopy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            didCopy = false
        }
    }
}
