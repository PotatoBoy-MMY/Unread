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
//   - 阅读器顶部标签栏采用浏览器式自适应缩宽布局（ReaderTabBarLayout），标签增多时在容器宽度内等比缩小单标签宽度，达到最小可读宽度后切换横向滚动并定位当前激活标签。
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
    @State private var recentTabs = ReaderTabRecency()
    @State private var isConfiguringModel = false
    @State private var isImmersiveReadingMode = false
    @State private var isLibraryExpanded = true
    @State private var sidebarDragStartWidth: Double?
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
            if !route.isReader && !route.isProjectDetail {
                sidebar(tokens: tokens)
                    .zIndex(1)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    tokens.backgroundPrimary.ignoresSafeArea(.container, edges: .top)
                }
        }
        .frame(minWidth: 980, minHeight: 640)
        .tint(tokens.accent)
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderConfigureModel)) { _ in
            isConfiguringModel = true
        }
        .sheet(isPresented: $isConfiguringModel) {
            ModelSettingsView(container: container, onBack: { isConfiguringModel = false })
                .frame(width: 820, height: 560)
        }
        .environmentObject(container.themeManager)
        .environmentObject(container.readingTimeTracker)
        .onReceive(container.readingTimeTracker.saveErrors) { message in
            libraryViewModel.errorMessage = message
        }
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
        .paperDialog(presentation: activeUpdateDialog)
        .paperErrorAlert(
            "文件夹操作失败",
            message: folderTreeViewModel.errorMessage ?? "",
            isPresented: folderTreeErrorBinding
        )
        .task(id: folderTreeViewModel.selectedFolderID) {
            let newID = folderTreeViewModel.selectedFolderID
            guard newID != libraryViewModel.selectedFolderID else { return }
            await libraryViewModel.selectFolder(newID)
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
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderPaperMetadataDidChange)) { notification in
            guard let updatedPaperID = notification.userInfo?["paperID"] as? String,
                  let updatedTitle = notification.userInfo?["title"] as? String,
                  !updatedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            for idx in openReaderTabs.indices where openReaderTabs[idx].paperID == updatedPaperID {
                openReaderTabs[idx].title = updatedTitle
            }
        }
    }

    private var folderTreeErrorBinding: Binding<Bool> {
        Binding(
            get: { folderTreeViewModel.errorMessage != nil },
            set: { newValue in
                if !newValue {
                    folderTreeViewModel.errorMessage = nil
                }
            }
        )
    }

    // MARK: - 更新弹窗状态

    private var activeUpdateDialog: PaperDialogPresentation? {
        if let prompt = updateViewModel.errorPrompt {
            var actions: [PaperDialogAction] = [
                PaperDialogAction(id: "close", title: "关闭", role: .cancel) {
                    updateViewModel.errorPrompt = nil
                }
            ]
            if let release = prompt.release {
                actions.append(
                    PaperDialogAction(id: "github", title: "前往 GitHub 下载", role: .secondary) {
                        updateViewModel.errorPrompt = nil
                        updateViewModel.openReleasePage(for: release)
                    }
                )
                actions.append(
                    PaperDialogAction(id: "retry", title: "重试", role: .primary) {
                        updateViewModel.errorPrompt = nil
                        updateViewModel.startDownload(release: release)
                    }
                )
            }
            return PaperDialogPresentation(
                tone: .error,
                title: prompt.title,
                message: prompt.message,
                isMessageSelectable: true,
                actions: actions,
                onCancelDismiss: { updateViewModel.errorPrompt = nil }
            )
        }

        if let release = updateViewModel.restartPromptRelease {
            return PaperDialogPresentation(
                tone: .success,
                systemImage: "arrow.clockwise.circle",
                title: "更新已准备就绪",
                message: "新版本 \(release.tagName) 已校验完成，重启「\(AppBranding.displayName)」即可生效。",
                actions: [
                    PaperDialogAction(id: "later", title: "稍后", role: .cancel) {
                        updateViewModel.restartPromptRelease = nil
                    },
                    PaperDialogAction(id: "restart", title: "立即重启更新", role: .primary) {
                        updateViewModel.confirmRestartAndApply()
                    }
                ],
                onCancelDismiss: { updateViewModel.restartPromptRelease = nil }
            )
        }

        if let release = updateViewModel.manualAvailableReleasePrompt {
            return PaperDialogPresentation(
                tone: .info,
                systemImage: "arrow.down.circle",
                title: "发现新版本",
                message: "检测到云端新版本 \(release.tagName)（当前版本 v\(AppBranding.currentVersion())）。",
                actions: [
                    PaperDialogAction(id: "later", title: "稍后", role: .cancel) {
                        updateViewModel.manualAvailableReleasePrompt = nil
                    },
                    PaperDialogAction(id: "github", title: "前往 GitHub", role: .secondary) {
                        updateViewModel.manualAvailableReleasePrompt = nil
                        updateViewModel.openReleasePage(for: release)
                    },
                    PaperDialogAction(id: "download", title: "立即下载更新", role: .primary) {
                        updateViewModel.manualAvailableReleasePrompt = nil
                        updateViewModel.startDownload(release: release)
                    }
                ],
                onCancelDismiss: { updateViewModel.manualAvailableReleasePrompt = nil }
            )
        }

        if let message = updateViewModel.manualCheckNoticeMessage {
            return PaperDialogPresentation(
                tone: .success,
                systemImage: "checkmark.circle",
                title: "版本检查",
                message: message,
                actions: [
                    PaperDialogAction(id: "ok", title: "好", role: .primary) {
                        updateViewModel.manualCheckNoticeMessage = nil
                    }
                ],
                onCancelDismiss: { updateViewModel.manualCheckNoticeMessage = nil }
            )
        }

        return nil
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
            if case .library = route {
                NotificationCenter.default.post(name: .paperReaderFocusLibrarySearch, object: nil)
                return
            }
            guard route.isReader || route.isProjectDetail else {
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
        let resolvedProjectID = projectID
        let matchedIndex: Int?
        if let targetAttachmentID = attachmentID {
            matchedIndex = openReaderTabs.firstIndex {
                $0.paperID == paperID && $0.attachmentID == targetAttachmentID
            }
        } else {
            matchedIndex = openReaderTabs.firstIndex {
                $0.paperID == paperID && ($0.isPrimaryAttachment || $0.attachmentID == nil)
            }
        }

        let targetTabID: String
        let routeAttachmentID: String?
        if let index = matchedIndex {
            var existing = openReaderTabs[index]
            existing.projectID = resolvedProjectID
            if !title.isEmpty {
                existing.title = title
            }
            if let initialPage {
                existing.navigationPage = initialPage
                existing.navigationToken = UUID()
            }
            openReaderTabs[index] = existing
            targetTabID = existing.id
            routeAttachmentID = existing.attachmentID
        } else {
            let newTab = ReaderTab(
                id: UUID().uuidString,
                paperID: paperID,
                title: title.isEmpty ? "加载中…" : title,
                projectID: resolvedProjectID,
                attachmentID: attachmentID,
                isPrimaryAttachment: attachmentID == nil,
                initialPage: initialPage
            )
            openReaderTabs.append(newTab)
            targetTabID = newTab.id
            routeAttachmentID = newTab.attachmentID
        }
        recentTabs.activate(targetTabID)
        route = .reader(
            tabID: targetTabID,
            paperID: paperID,
            projectID: resolvedProjectID,
            attachmentID: routeAttachmentID,
            initialPage: nil
        )
    }

    private func resumeLastReaderTab() {
        let target = openReaderTabs.first(where: { $0.id == recentTabs.lastActiveID }) ?? openReaderTabs.last
        guard let target else { return }
        recentTabs.activate(target.id)
        route = .reader(
            tabID: target.id,
            paperID: target.paperID,
            projectID: target.projectID,
            attachmentID: target.attachmentID,
            initialPage: nil
        )
    }

    private func closeReaderTab(_ tab: ReaderTab) {
        let wasCurrent = route.matchesTab(tab)
        openReaderTabs.removeAll { $0.id == tab.id }
        recentTabs.remove(tab.id)
        guard wasCurrent else { return }
        if let next = openReaderTabs.first(where: { $0.id == recentTabs.lastActiveID }) ?? openReaderTabs.last {
            recentTabs.activate(next.id)
            route = .reader(
                tabID: next.id,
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

            GeometryReader { proxy in
                let metrics = ReaderTabBarLayout.compute(
                    containerWidth: proxy.size.width,
                    tabCount: openReaderTabs.count
                )
                let activeTabID = openReaderTabs.first(where: { route.matchesTab($0) })?.id
                let tabRow = readerTabRow(metrics: metrics, tokens: tokens)

                if metrics.needsScroll {
                    ScrollViewReader { scrollProxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            tabRow
                        }
                        .frame(width: proxy.size.width, height: ReaderTabBarLayout.barHeight, alignment: .leading)
                        .onAppear {
                            guard let activeTabID else { return }
                            scrollProxy.scrollTo(activeTabID, anchor: .center)
                        }
                        .onChange(of: activeTabID) { nextID in
                            guard let nextID else { return }
                            scrollProxy.scrollTo(nextID, anchor: .center)
                        }
                        .onChange(of: openReaderTabs.count) { _ in
                            guard let activeTabID else { return }
                            scrollProxy.scrollTo(activeTabID, anchor: .center)
                        }
                    }
                } else {
                    tabRow
                        .frame(width: proxy.size.width, height: ReaderTabBarLayout.barHeight, alignment: .leading)
                }
            }
            .frame(height: ReaderTabBarLayout.barHeight)

            PaperDivider(tokens: tokens)
                .allowsHitTesting(false)
        }
        .background(tokens.backgroundPrimary)
    }

    private func readerTabRow(metrics: ReaderTabBarMetrics, tokens: ThemeTokens) -> some View {
        HStack(spacing: metrics.spacing) {
            ForEach(openReaderTabs) { tab in
                ReaderTabPill(
                    title: tab.title,
                    isSelected: route.matchesTab(tab),
                    metrics: metrics,
                    tokens: tokens,
                    onSelect: {
                        recentTabs.activate(tab.id)
                        route = .reader(
                            tabID: tab.id,
                            paperID: tab.paperID,
                            projectID: tab.projectID,
                            attachmentID: tab.attachmentID,
                            initialPage: nil
                        )
                    },
                    onClose: {
                        if let index = openReaderTabs.firstIndex(where: { $0.id == tab.id }) {
                            openReaderTabs[index].closeRequested = true
                        }
                    }
                )
                .id(tab.id)
            }
        }
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.vertical, 6)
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
        PaperHorizontalResizeHandle(
            tokens: tokens,
            layoutWidth: 1,
            hitWidth: 10,
            helpText: "拖动调整侧边栏宽度",
            accessibilityLabel: "调整侧边栏宽度",
            onDragBegan: {
                sidebarDragStartWidth = sidebarWidth
            },
            onDragChanged: { deltaX in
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
                        max(startWidth + Double(deltaX), Self.minSidebarWidth),
                        Self.maxSidebarWidth
                    )
                }
            },
            onDragEnded: {
                sidebarDragStartWidth = nil
            }
        )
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
                                keepsRendererLoaded: recentTabs.keepsRenderer(for: tab.id),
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
                                closeRequested: tab.closeRequested,
                                onCloseResult: { saved in
                                    guard let index = openReaderTabs.firstIndex(where: { $0.id == tab.id }) else { return }
                                    if saved {
                                        closeReaderTab(openReaderTabs[index])
                                    } else {
                                        openReaderTabs[index].closeRequested = false
                                        let current = openReaderTabs[index]
                                        recentTabs.activate(current.id)
                                        route = .reader(tabID: current.id, paperID: current.paperID, projectID: current.projectID,
                                                        attachmentID: current.attachmentID, initialPage: nil)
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
                                onAttachmentChanged: { newAttachment in
                                    if let idx = openReaderTabs.firstIndex(where: { $0.id == tab.id }) {
                                        openReaderTabs[idx].attachmentID = newAttachment.id
                                        openReaderTabs[idx].isPrimaryAttachment = (newAttachment.role == .paper)
                                        if route.matchesTab(openReaderTabs[idx]) {
                                            route = .reader(
                                                tabID: openReaderTabs[idx].id,
                                                paperID: openReaderTabs[idx].paperID,
                                                projectID: openReaderTabs[idx].projectID,
                                                attachmentID: newAttachment.id,
                                                initialPage: nil
                                            )
                                        }
                                    }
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
                onOpenMatch: { paper, match in
                    openInReaderTab(paperID: paper.id, title: paper.title, projectID: nil,
                                    attachmentID: match.attachmentID, initialPage: match.pageIndex)
                },
                onOpenAttachment: { paper, attachment in
                    openInReaderTab(
                        paperID: paper.id,
                        title: paper.title,
                        projectID: nil,
                        attachmentID: attachment.role == .paper ? nil : attachment.id
                    )
                },
                onOpenProject: { project in
                    route = .projectDetail(projectID: project.id)
                },
                onPaperDeleted: { paperID in
                    for tab in openReaderTabs where tab.paperID == paperID {
                        recentTabs.remove(tab.id)
                    }
                    openReaderTabs.removeAll { $0.paperID == paperID }
                },
                onAttachmentDeleted: { attachment in
                    for tab in openReaderTabs where tab.attachmentID == attachment.id {
                        recentTabs.remove(tab.id)
                    }
                    openReaderTabs.removeAll { $0.attachmentID == attachment.id }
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
    let metrics: ReaderTabBarMetrics
    let tokens: ThemeTokens
    let onSelect: () -> Void
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHoveringTab = false
    @State private var isHoveringClose = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
        let showsCloseButton = metrics.alwaysShowsCloseButton || isSelected || isHoveringTab
        let leadingPadding: CGFloat = metrics.showsIcon ? 10 : (metrics.alwaysShowsCloseButton ? 8 : 6)
        let trailingPadding: CGFloat = showsCloseButton ? (metrics.alwaysShowsCloseButton ? 5 : 3) : 6
        let itemSpacing: CGFloat = metrics.alwaysShowsCloseButton ? 4 : 2

        HStack(spacing: itemSpacing) {
            Button(action: onSelect) {
                HStack(spacing: 5) {
                    if metrics.showsIcon {
                        Image(systemName: "doc.text")
                            .font(.caption2)
                            .fixedSize()
                    }
                    Text(title)
                        .font(.caption.weight(isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(title)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            if showsCloseButton {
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
                .onDisappear { isHoveringClose = false }
                .paperAnimation(PaperMotion.quick, value: isHoveringClose)
                .help("关闭标签页")
                .accessibilityLabel("关闭标签页")
            }
        }
        .foregroundStyle(isSelected ? tokens.textPrimary : tokens.textSecondary)
        .padding(.leading, leadingPadding)
        .padding(.trailing, trailingPadding)
        .frame(width: metrics.tabWidth, height: ReaderTabBarLayout.pillHeight)
        .background(
            isSelected
                ? tokens.accentSoft.opacity(colorScheme == .dark ? 0.35 : 0.45)
                : (isHoveringTab ? tokens.accentSoft.opacity(colorScheme == .dark ? 0.16 : 0.22) : Color.clear),
            in: shape
        )
        .overlay {
            shape
                .strokeBorder(isSelected ? tokens.borderStrong : tokens.borderSubtle, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .contentShape(shape)
        .onHover { isHoveringTab = $0 }
        .paperAnimation(PaperMotion.quick, value: isHoveringTab)
    }
}

private struct ReaderTab: Identifiable, Equatable {
    let id: String
    let paperID: String
    var title: String
    var projectID: String?
    var attachmentID: String?
    var isPrimaryAttachment: Bool = true
    var initialPage: Int?
    var navigationPage: Int? = nil
    var navigationToken: UUID = UUID()
    var closeRequested = false
}

private enum AppRoute: Equatable {
    case library
    case projects
    case projectDetail(projectID: String)
    case reader(tabID: String, paperID: String, projectID: String?, attachmentID: String?, initialPage: Int?)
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
        if case .reader(let tabID, _, _, _, _) = self {
            return tabID == tab.id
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
