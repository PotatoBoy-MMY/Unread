//
//  ReaderView.swift
//  PaperReaderCore
//
//  作用：论文阅读与交互面板视图，包含 PDF 阅读器组件、划词翻译浮层、沉浸阅读模式、笔记编辑面板及右侧智能聊天助手/语音对话面板。
//  运行：在应用主界面或项目详情页中选中某篇论文时，将其压入导航栈以渲染展示本视图。
//  输入：传入 paperID、可选的 projectID/attachmentID，以及 AppContainer 应用容器。
//  输出：展示可缩放阅读的 PDF 内容与各辅助面板，并驱动用户在 ChatPanelView、BlockEditorView 上的各种交互。
//  注意事项：需协调 PDF 划词状态与侧边栏的交互，确保状态实时保存并优雅响应 UI 宽度拖拽。
//

import AppKit
import PDFKit
import SwiftUI
import WebKit

/// macOS 13 的 onChange 回调会捕获变更前的视图。令牌和目的页必须从同一次变更一起取得。
private struct ReaderPageDestination: Equatable {
    let token: UUID
    let page: Int?
}

struct ReaderView: View {
    private static let defaultChatPanelWidth: CGFloat = 340
    private static let minimumChatPanelWidth: CGFloat = 280
    private static let chatResizeHitWidth: CGFloat = 12
    private static let translatedTextFontSize: CGFloat = 10.5
    private static let translatedTextLineSpacing: CGFloat = 3
    private static let translationStatusFontSize: CGFloat = 12
    private static let translationActionBarHeight: CGFloat = 34

    @StateObject private var viewModel: ReaderViewModel
    /// 论文笔记块编辑器控制器
    @StateObject private var noteEditorController = BlockEditorController()
    @State private var chatPanelWidth = Self.defaultChatPanelWidth
    @State private var chatPanelDragStartWidth: CGFloat?
    /// 接收菜单栏「折叠 / 展开对话面板」命令的中转站
    @ObservedObject private var commandRelay = AppCommandRelay.shared
    @Binding private var isImmersiveMode: Bool
    private let container: AppContainer
    let paperID: String
    let projectID: String?
    let isActiveTab: Bool
    let keepsRendererLoaded: Bool
    let navigationPage: Int?
    let navigationToken: UUID
    let projectActions: ProjectReaderActions?
    let onBack: () -> Void
    var closeRequested = false
    var onCloseResult: ((Bool) -> Void)?
    /// 打开指定附件（切换阅读器到指定 PDF 附件）
    let onOpenAttachment: (String) -> Void
    /// 阅读器当前附件加载或切换后通知父壳层同步标签身份
    let onAttachmentChanged: ((Attachment) -> Void)?
    /// 点击跨论文引用时打开目标论文、可选附件与目标页码
    let onOpenRelatedPaper: ((String, String?, Int?) -> Void)?
    /// 论文加载完成后通知父壳层刷新标签标题
    let onPaperLoaded: ((Paper) -> Void)?
    @State private var isShowingFullTextTranslationConfirm = false
    @State private var fullTextTranslationUseCustomRange = false
    @State private var fullTextTranslationPagesInput = ""
    @State private var isEditingPageInput = false
    @State private var pageInputText = ""
    @FocusState private var isPageInputFocused: Bool
    @FocusState private var isFindFieldFocused: Bool
    @State private var isShowingAnnotationCommentComposer = false
    @State private var pendingHighlightColor: PaperHighlightColor = .yellow
    @State private var pendingAnnotationComment = ""
    @State private var isEditingPopoverAnnotationComment = false
    @State private var popoverAnnotationCommentDraft = ""
    @State private var cropStartPoint: CGPoint?
    @State private var cropCurrentPoint: CGPoint?
    @State private var cropCaptureTrigger: RegionSnapshotTrigger?
    @State private var focusBandQuickToggle = ReaderFocusBandQuickToggleState()
    @State private var terminateFlushToken: UUID?
    @State private var textFindRequest = 0
    @State private var projectMark: PaperAnnotation?
    @State private var cropOrigin: ProjectReadingLocation?
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    private struct TranslationCardMetrics {
        let width: CGFloat
        let estimatedHeight: CGFloat
        let fontSize: CGFloat
        /// 翻译正文文本块的最大高度；同时用于约束滚动区域与定位估算
        let maxCardHeight: CGFloat
    }

    init(
        paperID: String,
        projectID: String? = nil,
        attachmentID: String? = nil,
        initialPage: Int? = nil,
        isActiveTab: Bool = true,
        keepsRendererLoaded: Bool = true,
        navigationPage: Int? = nil,
        navigationToken: UUID = UUID(),
        container: AppContainer,
        isImmersiveMode: Binding<Bool> = .constant(false),
        onBack: @escaping () -> Void,
        closeRequested: Bool = false,
        onCloseResult: ((Bool) -> Void)? = nil,
        onOpenAttachment: @escaping (String) -> Void = { _ in },
        onAttachmentChanged: ((Attachment) -> Void)? = nil,
        onOpenRelatedPaper: ((String, String?, Int?) -> Void)? = nil,
        onPaperLoaded: ((Paper) -> Void)? = nil,
        projectActions: ProjectReaderActions? = nil
    ) {
        _viewModel = StateObject(wrappedValue: ReaderViewModel(
            paperID: paperID,
            attachmentID: attachmentID,
            projectID: projectID,
            initialPageOverride: initialPage,
            loadPaperForReadingUseCase: container.loadPaperForReadingUseCase,
            saveReaderStateUseCase: container.saveReaderStateUseCase,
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
            resolveReaderProjectContextUseCase: container.resolveReaderProjectContextUseCase,
            translateSelectionUseCase: container.translateSelectionUseCase,
            translatePaperFullTextUseCase: container.translatePaperFullTextUseCase,
            loadTranslationSettingsUseCase: container.loadTranslationSettingsUseCase,
            warmPaperTextIndexUseCase: container.warmPaperTextIndexUseCase,
            warmProjectTextIndexesUseCase: container.warmProjectTextIndexesUseCase,
            listPaperNotesUseCase: container.listPaperNotesUseCase,
            createPaperNoteUseCase: container.createPaperNoteUseCase,
            updatePaperNoteUseCase: container.updatePaperNoteUseCase,
            deletePaperNoteUseCase: container.deletePaperNoteUseCase,
            loadPaperNoteContentUseCase: container.loadPaperNoteContentUseCase,
            generatePaperNoteWithSkillUseCase: container.generatePaperNoteWithSkillUseCase,
            listSkillsUseCase: container.listSkillsUseCase,
            listPaperAnnotationsUseCase: container.listPaperAnnotationsUseCase,
            createPaperAnnotationUseCase: container.createPaperAnnotationUseCase,
            updatePaperAnnotationUseCase: container.updatePaperAnnotationUseCase,
            deletePaperAnnotationUseCase: container.deletePaperAnnotationUseCase,
            formatAnnotationsAsMarkdownUseCase: container.formatAnnotationsAsMarkdownUseCase,
            loadPaperSectionsUseCase: container.loadPaperSectionsUseCase,
            resolvePDFReferencePreviewUseCase: container.resolvePDFReferencePreviewUseCase,
            listPapersUseCase: container.listPapersUseCase,
            visualContextProvider: container.visualContextProvider,
            chatImageAttachmentUseCase: container.chatImageAttachmentUseCase,
            loadChatPreferencesUseCase: container.loadChatPreferencesUseCase,
            saveChatPreferencesUseCase: container.saveChatPreferencesUseCase,
            listProjectSourceIndexStatusUseCase: container.listProjectSourceIndexStatusUseCase,
            loadAgentToolsStatusUseCase: container.loadAgentToolsStatusUseCase
        ))
        _isImmersiveMode = isImmersiveMode
        self.container = container
        self.paperID = paperID
        self.projectID = projectID
        self.isActiveTab = isActiveTab
        self.keepsRendererLoaded = keepsRendererLoaded
        self.navigationPage = navigationPage
        self.navigationToken = navigationToken
        self.onBack = onBack
        self.closeRequested = closeRequested
        self.onCloseResult = onCloseResult
        self.onOpenAttachment = onOpenAttachment
        self.onAttachmentChanged = onAttachmentChanged
        self.onOpenRelatedPaper = onOpenRelatedPaper
        self.onPaperLoaded = onPaperLoaded
        self.projectActions = projectActions
    }

    private var acceptsReaderCommands: Bool {
        isActiveTab && (projectActions?.isFocused ?? true)
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        let baseView = VStack(spacing: 0) {
            if let projectActions {
                ProjectReaderToolbar(
                    model: viewModel, actions: projectActions, tokens: tokens,
                    onFind: focusFindField,
                    onTranslate: { isShowingFullTextTranslationConfirm = true }
                ) {
                    leftNavigationDrawer(tokens: tokens)
                }
            } else if !viewModel.isImmersiveMode {
                toolbar(tokens: tokens)
            }
            readerContent(tokens: tokens)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .background(tokens.backgroundPrimary)
        .background {
            if isActiveTab, projectActions == nil {
                ReaderImmersiveWindowBridge(isImmersiveMode: viewModel.isImmersiveMode) {
                    viewModel.exitImmersiveMode()
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }

        let withTabLifecycle = attachTabAndCommandModifiers(to: baseView)
        return attachReaderStateAndAlertModifiers(to: withTabLifecycle, tokens: tokens)
    }

    @ViewBuilder
    private func attachTabAndCommandModifiers<Content: View>(to content: Content) -> some View {
        content
            .onChange(of: viewModel.isImmersiveMode) { newValue in
                if isActiveTab && isImmersiveMode != newValue {
                    isImmersiveMode = newValue
                }
            }
            .onChange(of: isImmersiveMode) { newValue in
                if isActiveTab && !newValue && viewModel.isImmersiveMode {
                    viewModel.exitImmersiveMode()
                }
            }
            .onChange(of: projectID) { newProjectID in
                guard projectActions == nil else { return }
                Task {
                    await viewModel.syncRequestedProjectContext(newProjectID)
                }
            }
            .onChange(of: isActiveTab) { active in
                if active {
                    guard projectActions == nil else { return }
                    Task {
                        await viewModel.refreshAvailableChatModels()
                        await viewModel.reloadSkills()
                        await viewModel.refreshProjectContexts()
                        await viewModel.refreshAgentToolsStatus()
                    }
                } else {
                    if projectActions != nil {
                        viewModel.isLeftDrawerVisible = false
                        viewModel.cancelRegionCrop()
                        projectMark = nil
                        isFindFieldFocused = false
                    }
                    if viewModel.isImmersiveMode {
                        viewModel.exitImmersiveMode()
                    }
                    Task {
                        await viewModel.flushReaderStateForClose()
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .paperReaderProjectsDidChange)) { _ in
                guard projectActions == nil else { return }
                Task { await viewModel.refreshProjectContexts() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .paperReaderModelProfilesDidChange)) { _ in
                guard projectActions == nil else { return }
                Task { await viewModel.refreshAvailableChatModels() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .paperReaderSkillsDidChange)) { _ in
                guard projectActions == nil else { return }
                Task { await viewModel.reloadSkills() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .paperReaderMCPServersDidChange)) { _ in
                guard projectActions == nil else { return }
                Task { await viewModel.refreshAgentToolsStatus() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .paperReaderPaperMetadataDidChange)) { notification in
                guard let changedPaperID = notification.userInfo?["paperID"] as? String,
                      changedPaperID == paperID,
                      let newTitle = notification.userInfo?["title"] as? String else {
                    return
                }
                viewModel.applyExternalPaperTitle(newTitle)
            }
            .onReceive(NotificationCenter.default.publisher(for: .paperReaderAttachmentsDidChange)) { notification in
                guard let changedPaperID = notification.userInfo?["paperID"] as? String,
                      changedPaperID == paperID else {
                    return
                }
                let deletedAttachmentID = notification.userInfo?["deletedAttachmentID"] as? String
                Task {
                    await viewModel.refreshAttachmentsAfterExternalChange(deletedAttachmentID: deletedAttachmentID)
                }
            }
    }

    @ViewBuilder
    private func attachReaderStateAndAlertModifiers<Content: View>(to content: Content, tokens: ThemeTokens) -> some View {
        content
            .task(id: closeRequested) {
                guard closeRequested else { return }
                await syncEditor()
                let saved = await viewModel.flushReaderStateForClose()
                guard !Task.isCancelled else { return }
                onCloseResult?(saved)
            }
            .onChange(of: ReaderPageDestination(token: navigationToken, page: navigationPage)) { destination in
                if projectActions != nil {
                    viewModel.cancelRegionCrop()
                    viewModel.clearSelection()
                    viewModel.dismissAnnotationPopover()
                }
                if let targetPage = destination.page {
                    viewModel.navigateToPage(targetPage, recordHistory: projectActions == nil)
                }
            }
            .onChange(of: viewModel.readingLocation) { location in
                if let location { projectActions?.onPosition(location) }
            }
            .onChange(of: projectActions?.captureToken) { token in
                guard token != nil, acceptsReaderCommands, viewModel.contentKind == .pdf else { return }
                viewModel.clearSelection()
                viewModel.isRegionCropMode = true
            }
            .onChange(of: viewModel.pageCount) { _ in
                viewModel.applyPendingNavigationIfReady()
            }
            .onChange(of: viewModel.attachment) { nextAttachment in
                if let nextAttachment {
                    onAttachmentChanged?(nextAttachment)
                }
            }
            .task {
                viewModel.onOpenCitationPaper = onOpenRelatedPaper
                await viewModel.load(embeddedInProject: projectActions != nil)
                guard !Task.isCancelled else { return }
                if let loadedPaper = viewModel.paper {
                    onPaperLoaded?(loadedPaper)
                }
                if let loadedAttachment = viewModel.attachment {
                    onAttachmentChanged?(loadedAttachment)
                }
            }
            .task {
                guard acceptsReaderCommands else { return }
                if projectActions == nil, commandRelay.consumeToggleChatPanel(), !viewModel.isImmersiveMode {
                    viewModel.isChatVisible.toggle()
                }
                if commandRelay.consumeFindInPDF(), !viewModel.isImmersiveMode {
                    focusFindField()
                }
            }
            .onAppear {
                if terminateFlushToken == nil {
                    let controller = noteEditorController
                    let vm = viewModel
                    terminateFlushToken = container.registerBeforeTerminateFlush {
                        if vm.selectedNoteID != nil,
                           let liveContent = await controller.getContentIfReady() {
                            vm.syncLiveNoteContentIfNeeded(liveContent)
                        }
                        await vm.flushReaderStateForClose()
                    }
                }
            }
            .onChange(of: commandRelay.pendingToggleChatPanel) { isPending in
                guard projectActions == nil, isActiveTab, isPending, commandRelay.consumeToggleChatPanel(), !viewModel.isImmersiveMode else {
                    return
                }
                viewModel.isChatVisible.toggle()
            }
            .onChange(of: commandRelay.pendingFindInPDF) { isPending in
                guard acceptsReaderCommands, isPending, commandRelay.consumeFindInPDF(), !viewModel.isImmersiveMode else {
                    return
                }
                focusFindField()
            }
            .onChange(of: viewModel.currentPage) { _ in
                focusBandQuickToggle.dismissQuickToggle()
                viewModel.dismissAnnotationPopover()
                viewModel.scheduleReaderStateSave()
            }
            .onChange(of: viewModel.zoomScale) { _ in
                focusBandQuickToggle.dismissQuickToggle()
                viewModel.dismissAnnotationPopover()
                viewModel.scheduleReaderStateSave()
            }
            .onChange(of: viewModel.attachment?.id) { _ in
                focusBandQuickToggle.dismissQuickToggle()
                if viewModel.isRegionCropMode { viewModel.cancelRegionCrop() }
                isEditingPopoverAnnotationComment = false
                popoverAnnotationCommentDraft = ""
                viewModel.dismissAnnotationPopover()
            }
            .onChange(of: viewModel.activeAnnotationPopoverID) { _ in
                focusBandQuickToggle.dismissQuickToggle()
                isEditingPopoverAnnotationComment = false
                popoverAnnotationCommentDraft = ""
            }
            .onChange(of: viewModel.selectedContext?.id) { _ in
                focusBandQuickToggle.dismissQuickToggle()
                isShowingAnnotationCommentComposer = false
                pendingAnnotationComment = ""
                viewModel.handleSelectionChanged()
            }
            .onChange(of: themeManager.readerAppearance.focusBand.isEnabled) { enabled in
                focusBandQuickToggle.syncMasterSwitch(enabled: enabled)
            }
            .onChange(of: viewModel.documentURL) { _ in
                focusBandQuickToggle.dismissQuickToggle()
            }
            .onChange(of: viewModel.isRegionCropMode) { cropping in
                focusBandQuickToggle.dismissQuickToggle()
                if !cropping {
                    cropOrigin = nil
                    cropCaptureTrigger = nil
                    cropStartPoint = nil
                    cropCurrentPoint = nil
                }
            }
            .onDisappear {
                if let token = terminateFlushToken {
                    container.unregisterBeforeTerminateFlush(token)
                    terminateFlushToken = nil
                }
                viewModel.stopSending()
                viewModel.cancelRegionCrop()
                viewModel.exitImmersiveMode()
                isImmersiveMode = false
                Task {
                    await viewModel.flushReaderStateForClose()
                }
                viewModel.cancelFullTextTranslation()
            }
            .sheet(isPresented: $isShowingFullTextTranslationConfirm) {
                fullTextTranslationOptionsSheet(tokens: tokens)
            }
            .paperErrorAlert(
                "翻译失败",
                message: fullTextTranslationFailureMessage,
                isPresented: fullTextTranslationFailureBinding,
                dismissTitle: "好"
            ) {
                viewModel.acknowledgeFullTextTranslationResult()
            }
            .paperErrorAlert(
                "操作失败",
                message: viewModel.errorMessage ?? "",
                isPresented: errorBinding
            )
    }

    private func syncEditor() async {
        guard let id = viewModel.selectedNoteID,
              let content = await noteEditorController.getContentIfReady(),
              viewModel.selectedNoteID == id else { return }
        viewModel.syncLiveNoteContentIfNeeded(content)
    }

    private func toolbar(tokens: ThemeTokens) -> some View {
        HStack(spacing: 6) {
            Button {
                Task {
                    await syncEditor()
                    if await viewModel.flushReaderStateForClose() { onBack() }
                }
            } label: {
                Label("返回", systemImage: "chevron.left")
            }
            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
            .fixedSize()

            toolbarSeparator(tokens: tokens)

            if viewModel.contentKind == .pdf {
                Button {
                    viewModel.isLeftDrawerVisible.toggle()
                } label: {
                    Image(systemName: "sidebar.left")
                        .opacity(viewModel.isLeftDrawerVisible ? 1 : 0.65)
                }
                .help(viewModel.isLeftDrawerVisible ? "收起目录与标注栏" : "展开目录与标注栏")
                .accessibilityLabel(viewModel.isLeftDrawerVisible ? "收起目录与标注栏" : "展开目录与标注栏")
                .buttonStyle(ReaderToolbarIconButtonStyle(viewModel.isLeftDrawerVisible ? .primary : .ghost))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.paper?.title ?? "加载中")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if viewModel.allAttachments.count > 1, let currentAttachment = viewModel.attachment {
                    PaperMenuButton(
                        tokens: tokens,
                        title: currentAttachment.fileName,
                        systemImage: "doc.text",
                        prominence: .ghost,
                        size: .small,
                        maxLabelWidth: 130
                    ) {
                        ForEach(viewModel.allAttachments) { item in
                            Button {
                                Task { await viewModel.switchAttachment(item.id) }
                            } label: {
                                if item.id == currentAttachment.id {
                                    Label(item.fileName, systemImage: "checkmark")
                                } else {
                                    Text("\(item.fileName) (\(item.role.displayName))")
                                }
                            }
                        }
                    }
                    .help("切换当前阅读的附件")
                } else if let attachment = viewModel.attachment {
                    Text(attachment.fileName)
                        .font(.caption)
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            if viewModel.contentKind != .unsupported, !viewModel.availableProjectContexts.isEmpty {
                projectContextPicker(tokens: tokens)
            }

            if viewModel.contentKind == .pdf {
                HStack(spacing: 2) {
                    Button {
                        viewModel.navigateBack()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(viewModel.navBackStack.isEmpty)
                    .help("后退到上一跳转位置")
                    .accessibilityLabel("后退到上一跳转位置")
                    .buttonStyle(ReaderToolbarIconButtonStyle(.ghost))

                    Button {
                        viewModel.navigateForward()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .disabled(viewModel.navForwardStack.isEmpty)
                    .help("前进到下一跳转位置")
                    .accessibilityLabel("前进到下一跳转位置")
                    .buttonStyle(ReaderToolbarIconButtonStyle(.ghost))

                    Button {
                        viewModel.previousPage()
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .help("上一页")
                    .accessibilityLabel("上一页")
                    .buttonStyle(ReaderToolbarIconButtonStyle(.ghost))

                    Group {
                        if isEditingPageInput {
                            HStack(spacing: 2) {
                                TextField("", text: $pageInputText)
                                    .textFieldStyle(.plain)
                                    .multilineTextAlignment(.center)
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 32)
                                    .focused($isPageInputFocused)
                                    .onSubmit {
                                        if let num = Int(pageInputText.trimmingCharacters(in: .whitespaces)),
                                           num >= 1,
                                           num <= max(viewModel.pageCount, 1) {
                                            viewModel.navigateToPage(num - 1, recordHistory: true)
                                        }
                                        isEditingPageInput = false
                                        isPageInputFocused = false
                                    }
                                    .onExitCommand {
                                        isEditingPageInput = false
                                        isPageInputFocused = false
                                    }
                                Text("/ \(max(viewModel.pageCount, 1))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(tokens.textSecondary)
                            }
                        } else {
                            Button {
                                pageInputText = "\(viewModel.currentPage + 1)"
                                isEditingPageInput = true
                                DispatchQueue.main.async {
                                    isPageInputFocused = true
                                }
                            } label: {
                                Text("\(viewModel.currentPage + 1) / \(max(viewModel.pageCount, 1))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(tokens.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .help("点击输入页码并回车跳转")
                        }
                    }
                    .onChange(of: isPageInputFocused) { focused in
                        if !focused && isEditingPageInput {
                            isEditingPageInput = false
                        }
                    }
                    .frame(width: 72, height: 28)
                    .background(tokens.backgroundSecondary, in: Capsule(style: .continuous))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(tokens.borderDefault, lineWidth: 1)
                    }

                    Button {
                        viewModel.nextPage()
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .help("下一页")
                    .accessibilityLabel("下一页")
                    .buttonStyle(ReaderToolbarIconButtonStyle(.ghost))
                }

                HStack(spacing: 2) {
                    Button {
                        Task { await viewModel.toggleBookmarkOnCurrentPage() }
                    } label: {
                        Image(systemName: viewModel.isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(viewModel.isCurrentPageBookmarked ? tokens.accent : tokens.textSecondary)
                    }
                    .help(viewModel.isCurrentPageBookmarked ? "移除本页书签" : "添加本页书签")
                    .accessibilityLabel(viewModel.isCurrentPageBookmarked ? "移除本页书签" : "添加本页书签")
                    .buttonStyle(ReaderToolbarIconButtonStyle(.ghost))

                    Button {
                        if viewModel.searchState.isVisible {
                            viewModel.closeFindBar()
                        } else {
                            viewModel.openFindBar()
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .help("在 PDF 中查找 (⌘F)")
                    .accessibilityLabel("在 PDF 中查找")
                    .buttonStyle(ReaderToolbarIconButtonStyle(viewModel.searchState.isVisible ? .primary : .ghost))

                    Button {
                        Task { await viewModel.toggleSplitScreen() }
                    } label: {
                        Image(systemName: "rectangle.split.2x1")
                    }
                    .help(viewModel.isSplitScreenVisible ? "关闭对照分屏" : "开启双栏对比阅读")
                    .accessibilityLabel(viewModel.isSplitScreenVisible ? "关闭对照分屏" : "开启双栏对比阅读")
                    .buttonStyle(ReaderToolbarIconButtonStyle(viewModel.isSplitScreenVisible ? .primary : .ghost))

                    Button {
                        viewModel.toggleRegionCropMode()
                    } label: {
                        Image(systemName: "crop")
                    }
                    .help(viewModel.isRegionCropMode ? "退出框选截图" : "框选 PDF 区域截图（用于对话或笔记）")
                    .accessibilityLabel(viewModel.isRegionCropMode ? "退出框选截图" : "框选 PDF 区域截图")
                    .buttonStyle(ReaderToolbarIconButtonStyle(viewModel.isRegionCropMode ? .primary : .ghost))
                }

                toolbarSeparator(tokens: tokens)

                HStack(spacing: 2) {
                    Text(viewModel.zoomPercentageText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(tokens.textSecondary)
                        .frame(width: 48, height: 28)
                        .background(tokens.backgroundSecondary, in: Capsule(style: .continuous))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(tokens.borderDefault, lineWidth: 1)
                        }

                    Button {
                        viewModel.resetZoom()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .help("恢复到 100%")
                    .accessibilityLabel("恢复到 100%")
                    .disabled(viewModel.isZoomAtDefault)
                    .buttonStyle(ReaderToolbarIconButtonStyle(.ghost))
                }

                toolbarSeparator(tokens: tokens)

                HStack(spacing: 4) {
                    fullTextTranslationControls(tokens: tokens)

                    Button {
                        isEditingPageInput = false
                        isPageInputFocused = false
                        isFindFieldFocused = false
                        isShowingFullTextTranslationConfirm = false
                        isShowingAnnotationCommentComposer = false
                        cropStartPoint = nil
                        cropCurrentPoint = nil
                        viewModel.enterImmersiveMode()
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .help("进入沉浸模式（按 Esc 退出）")
                    .accessibilityLabel("进入沉浸模式")
                    .buttonStyle(ReaderToolbarIconButtonStyle(.ghost))

                }
            }
            if viewModel.contentKind != .unsupported {
                Button {
                    viewModel.isChatVisible.toggle()
                } label: {
                    Image(systemName: "sidebar.right")
                        .opacity(viewModel.isChatVisible ? 1 : 0.55)
                }
                .help(viewModel.isChatVisible ? "折叠右侧栏" : "展开右侧栏")
                .accessibilityLabel(viewModel.isChatVisible ? "折叠右侧栏" : "展开右侧栏")
                .buttonStyle(ReaderToolbarIconButtonStyle(viewModel.isChatVisible ? .primary : .secondary))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(tokens.backgroundPrimary)
        .overlay(alignment: .bottom) {
            PaperDivider(tokens: tokens, strength: .standard)
        }
    }

    @ViewBuilder
    private func readerContent(tokens: ThemeTokens) -> some View {
        if viewModel.isLoading && viewModel.documentURL == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let documentURL = viewModel.documentURL {
            switch viewModel.contentKind {
            case .pdf, .image, .text:
                GeometryReader { geometry in
                    let isPDF = viewModel.contentKind == .pdf
                    let showsLeftDrawer = projectActions == nil && isPDF && !viewModel.isImmersiveMode && viewModel.isLeftDrawerVisible
                    let showsSplitScreen = projectActions == nil && isPDF && (isActiveTab || keepsRendererLoaded)
                        && !viewModel.isImmersiveMode && viewModel.isSplitScreenVisible
                    let showsRightPanel = projectActions == nil && !viewModel.isImmersiveMode && viewModel.isChatVisible
                    let leftDrawerWidth: CGFloat = showsLeftDrawer ? 245 : 0
                    let chatAvailableWidth = max(0, geometry.size.width - leftDrawerWidth)
                    let effectiveChatPanelWidth = clampedChatPanelWidth(
                        chatPanelWidth,
                        availableWidth: chatAvailableWidth
                    )
                    let reservedForChat: CGFloat = showsRightPanel ? (effectiveChatPanelWidth + Self.chatResizeHitWidth) : 0
                    let maxSplitWidth = max(240, geometry.size.width - leftDrawerWidth - reservedForChat - 240)
                    let effectiveSplitWidth = min(max(240, geometry.size.width * 0.36), maxSplitWidth)

                    HStack(spacing: 0) {
                        if showsLeftDrawer {
                            leftNavigationDrawer(tokens: tokens)
                            PaperDivider(tokens: tokens, strength: .standard, isVertical: true)
                        }

                        // 只卸载文档视图。保留选区、查找位置和批注草稿所依赖的原生状态。
                        if isActiveTab || keepsRendererLoaded || viewModel.searchState.isVisible
                            || viewModel.selectedContext != nil || viewModel.activeAnnotationPopoverID != nil
                            || viewModel.isRegionCropMode {
                            Group {
                                if isPDF {
                                    pdfContent(documentURL: documentURL, tokens: tokens)
                                } else if viewModel.contentKind == .text, let file = viewModel.attachment {
                                    TextAttachmentPreview(
                                        file: file, url: documentURL,
                                        loader: container.loadPaperForReadingUseCase,
                                        findRequest: textFindRequest, tokens: tokens,
                                        onQuote: projectActions?.onQuote,
                                        highlightRequest: projectHighlightRequest
                                    )
                                    .id(file.id)
                                } else {
                                    AttachmentImagePreview(documentURL: documentURL, tokens: tokens)
                                }
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            Color.clear.frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                        }

                        if showsSplitScreen {
                            PaperDivider(tokens: tokens, strength: .standard, isVertical: true)
                            splitScreenPane(tokens: tokens)
                                .frame(width: effectiveSplitWidth)
                                .clipped()
                        }

                        if showsRightPanel {
                            chatResizeHandle(tokens: tokens, availableWidth: chatAvailableWidth)
                            rightPanel(tokens: tokens, width: effectiveChatPanelWidth)
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .background {
                        if acceptsReaderCommands, let location = viewModel.readingLocation {
                            ReaderActivityBridge(
                                tracker: container.readingTimeTracker,
                                primary: location,
                                comparison: showsSplitScreen ? viewModel.splitScreenAttachment.map {
                                    ProjectReadingLocation(paperID: $0.paperID, attachmentID: $0.id, pageIndex: viewModel.splitScreenPage)
                                } : nil,
                                comparisonFrame: CGRect(
                                    x: geometry.size.width - reservedForChat - effectiveSplitWidth,
                                    y: 0, width: effectiveSplitWidth, height: geometry.size.height
                                )
                            )
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .onAppear {
                        chatPanelWidth = effectiveChatPanelWidth
                    }
                    .onChange(of: geometry.size.width) { width in
                        let newLeftDrawerWidth: CGFloat = (!viewModel.isImmersiveMode && viewModel.isLeftDrawerVisible) ? 245 : 0
                        chatPanelWidth = clampedChatPanelWidth(
                            chatPanelWidth,
                            availableWidth: max(0, width - newLeftDrawerWidth)
                        )
                    }
                }
            case .unsupported:
                UnsupportedAttachmentPreview(
                    documentURL: documentURL,
                    attachment: viewModel.attachment,
                    tokens: tokens
                )
            }
        } else {
            Text("无法加载文件。")
                .foregroundStyle(tokens.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func pdfContent(documentURL: URL, tokens: ThemeTokens) -> some View {
        let paperPalette = themeManager.resolvedPaperPalette(for: colorScheme)
        let focusBand = themeManager.readerAppearance.focusBand
        let showsFocusBand = focusBandQuickToggle.isOverlayVisible(
            modeEnabled: focusBand.isEnabled,
            isRegionCropMode: viewModel.isRegionCropMode
        )

        ZStack(alignment: .topTrailing) {
            if paperPalette.usesPDFJSThemedRenderer {
                ZStack(alignment: .bottom) {
                    DarkPDFJSReaderRepresentable(
                        paperID: viewModel.paper?.id ?? "",
                        attachmentID: viewModel.attachment?.id,
                        documentURL: documentURL,
                        currentPage: $viewModel.currentPage,
                        pageCount: $viewModel.pageCount,
                        zoomScale: $viewModel.zoomScale,
                        selectedContext: $viewModel.selectedContext,
                        selectionAnchorRect: $viewModel.selectionAnchorRect,
                        isActiveTab: isActiveTab,
                        annotations: displayAnnotations,
                        citationHighlightID: projectMark?.id,
                        selectionClearToken: viewModel.selectionClearToken,
                        searchQuery: viewModel.searchState.query,
                        searchNavigationToken: viewModel.searchNavigationToken,
                        searchDirection: viewModel.searchDirection,
                        isImmersiveMode: viewModel.isImmersiveMode,
                        snapshotScopeID: viewModel.mainReaderSnapshotScopeID,
                        paperPalette: paperPalette,
                        onOutlineLoaded: { items in
                            viewModel.outlineItems = items
                        },
                        onSearchMatchStateChanged: { current, total in
                            viewModel.updateFindMatchState(current: current, total: total)
                        },
                        onAnnotationClicked: { annotationID, anchorRect in
                            viewModel.selectClickedAnnotation(id: annotationID, anchorRect: anchorRect)
                        },
                        onAnnotationDismissed: {
                            viewModel.dismissAnnotationPopover()
                        },
                        onBlankSpaceClicked: { point in
                            handlePDFBlankSpaceClick(at: point)
                        },
                        onViewportScrolled: {
                            focusBandQuickToggle.dismissQuickToggle()
                        },
                        onExitImmersiveMode: {
                            viewModel.exitImmersiveMode()
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(readerRGB: paperPalette.canvasBackground))
                    if showsFocusBand {
                        ReaderFocusBandOverlay(
                            settings: focusBand,
                            isDarkSurface: paperPalette.isDarkSurface
                        )
                    }
                    selectionOverlay(tokens: tokens)
                }
            } else {
                ZStack(alignment: .bottom) {
                    PDFReaderRepresentable(
                        paperID: viewModel.paper?.id ?? "",
                        attachmentID: viewModel.attachment?.id,
                        documentURL: documentURL,
                        currentPage: $viewModel.currentPage,
                        pageCount: $viewModel.pageCount,
                        zoomScale: $viewModel.zoomScale,
                        selectedContext: $viewModel.selectedContext,
                        selectionAnchorRect: $viewModel.selectionAnchorRect,
                        isActiveTab: isActiveTab,
                        annotations: displayAnnotations,
                        citationHighlightID: projectMark?.id,
                        selectionClearToken: viewModel.selectionClearToken,
                        searchQuery: viewModel.searchState.query,
                        searchNavigationToken: viewModel.searchNavigationToken,
                        searchDirection: viewModel.searchDirection,
                        isImmersiveMode: viewModel.isImmersiveMode,
                        snapshotScopeID: viewModel.mainReaderSnapshotScopeID,
                        onOutlineLoaded: { items in
                            viewModel.outlineItems = items
                        },
                        onSearchMatchStateChanged: { current, total in
                            viewModel.updateFindMatchState(current: current, total: total)
                        },
                        onAnnotationClicked: { annotationID, anchorRect in
                            viewModel.selectClickedAnnotation(id: annotationID, anchorRect: anchorRect)
                        },
                        onAnnotationDismissed: {
                            viewModel.dismissAnnotationPopover()
                        },
                        onBlankSpaceClicked: { point in
                            handlePDFBlankSpaceClick(at: point)
                        },
                        onViewportScrolled: {
                            focusBandQuickToggle.dismissQuickToggle()
                        },
                        onExitImmersiveMode: {
                            viewModel.exitImmersiveMode()
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(tokens.backgroundPrimary)
                    if showsFocusBand {
                        ReaderFocusBandOverlay(
                            settings: focusBand,
                            isDarkSurface: paperPalette.isDarkSurface
                        )
                    }
                    selectionOverlay(tokens: tokens)
                }
            }

            focusBandQuickToggleOverlay(tokens: tokens)

            if !viewModel.isImmersiveMode && viewModel.searchState.isVisible {
                findBarOverlay(tokens: tokens)
                    .padding(14)
            }

            if !viewModel.isImmersiveMode && viewModel.isRegionCropMode {
                regionCropOverlay(tokens: tokens)
            }
        }
        .task(id: projectHighlightRequest) {
            projectMark = nil
            guard let request = projectHighlightRequest,
                  let page = request.highlight.pageIndex, page >= 0,
                  let attachment = viewModel.attachment else { return }
            do {
                var rects = NormalizedPDFRect.sanitizedHighlightRects(request.highlight.rects)
                if rects.isEmpty {
                    rects = try await container.loadPaperForReadingUseCase.excerptRectangles(
                        for: attachment, pageIndex: page, excerpt: request.highlight.excerpt
                    )
                }
                try Task.checkCancellation()
                guard !rects.isEmpty, viewModel.attachment?.id == request.attachmentID,
                      viewModel.currentPage == page else { return }
                let now = Date()
                projectMark = PaperAnnotation(
                    paperID: paperID, attachmentID: request.attachmentID,
                    kind: .highlight, pageIndex: page, rects: rects, createdAt: now, updatedAt: now
                )
                try await Task.sleep(nanoseconds: 7_000_000_000)
                try Task.checkCancellation()
                projectMark = nil
            } catch is CancellationError {
                return
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private var projectHighlightRequest: ProjectHighlightRequest? {
        guard isActiveTab, !viewModel.isLoading, let highlight = projectActions?.highlight,
              let attachment = viewModel.attachment,
              attachment.previewKind != .pdf || (viewModel.pageCount > 0 && viewModel.currentPage == highlight.pageIndex) else {
            return nil
        }
        return ProjectHighlightRequest(
            navigationToken: navigationToken, attachmentID: attachment.id, highlight: highlight
        )
    }

    /// 引用提示不经批注仓库，也不进入持久批注、摘录或删除流程。
    private var displayAnnotations: [PaperAnnotation] {
        guard let projectMark, projectMark.attachmentID == viewModel.attachment?.id else { return viewModel.annotations }
        return viewModel.annotations + [projectMark]
    }

    private func handlePDFBlankSpaceClick(at point: CGPoint) {
        let hasBlockingOverlay = viewModel.isRegionCropMode
            || viewModel.selectedContext != nil
            || viewModel.activeClickedAnnotation != nil
        focusBandQuickToggle.handleBlankSpaceClick(
            x: point.x,
            y: point.y,
            modeEnabled: themeManager.readerAppearance.focusBand.isEnabled,
            hasBlockingOverlay: hasBlockingOverlay
        )
    }

    @ViewBuilder
    private func focusBandQuickToggleOverlay(tokens: ThemeTokens) -> some View {
        if themeManager.readerAppearance.focusBand.isEnabled,
           !viewModel.isRegionCropMode,
           let anchorX = focusBandQuickToggle.anchorX,
           let anchorY = focusBandQuickToggle.anchorY {
            GeometryReader { geometry in
                let pillWidth: CGFloat = 112
                let pillHeight: CGFloat = 34
                let margin: CGFloat = 12
                let minX = margin + pillWidth * 0.5
                let maxX = max(minX, geometry.size.width - margin - pillWidth * 0.5)
                let clampedX = min(max(anchorX, minX), maxX)
                let minY = margin + pillHeight * 0.5
                let maxY = max(minY, geometry.size.height - margin - pillHeight * 0.5)
                let preferAboveY = anchorY - 28
                let targetY = preferAboveY >= minY ? preferAboveY : anchorY + 28
                let clampedY = min(max(targetY, minY), maxY)

                Button {
                    focusBandQuickToggle.toggleFocusBand()
                } label: {
                    Label(
                        focusBandQuickToggle.buttonTitle,
                        systemImage: focusBandQuickToggle.buttonSystemImage
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tokens.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(tokens.backgroundElevated.opacity(0.96), in: Capsule(style: .continuous))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(tokens.borderStrong, lineWidth: 1)
                    }
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.16), radius: 10, x: 0, y: 4)
                }
                .buttonStyle(.plain)
                .position(x: clampedX, y: clampedY)
                .accessibilityLabel(focusBandQuickToggle.buttonTitle)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.94)))
            .paperAnimation(PaperMotion.quick, value: focusBandQuickToggle)
        }
    }

    private func selectionOverlay(tokens: ThemeTokens) -> some View {
        GeometryReader { geometry in
            if viewModel.selectedContext != nil,
               viewModel.selectionAnchorRect != nil {
                let metrics = translationCardMetrics(in: geometry.size)
                translationCard(tokens: tokens, metrics: metrics)
                    .position(translationCardPosition(in: geometry.size, metrics: metrics))
            } else if let annotation = viewModel.activeClickedAnnotation,
                      let anchorRect = viewModel.activeAnnotationPopoverAnchorRect {
                let cardWidth = min(max(240, geometry.size.width - 28), 320)
                let cardHeight: CGFloat = isEditingPopoverAnnotationComment ? 86 : (annotation.comment.isEmpty ? 48 : 74)
                clickedAnnotationCard(annotation: annotation, width: cardWidth, tokens: tokens)
                    .position(
                        floatingCardPosition(
                            for: anchorRect,
                            cardSize: CGSize(width: cardWidth, height: cardHeight),
                            in: geometry.size,
                            preferAbove: true
                        )
                    )
            }

            if let noteNotice = viewModel.noteActionNoticeMessage {
                Text(noteNotice)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tokens.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(tokens.backgroundElevated, in: Capsule(style: .continuous))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(tokens.borderDefault, lineWidth: 1)
                    }
                    .padding(.top, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func translationCard(tokens: ThemeTokens, metrics: TranslationCardMetrics) -> some View {
        if viewModel.selectedContext != nil {
            VStack(alignment: .leading, spacing: PaperSpacing.sm) {
                if let projectActions {
                    projectSelectionActions(projectActions, tokens: tokens)
                } else {
                    translationActionBar(tokens: tokens)
                }

                if isShowingAnnotationCommentComposer {
                    HStack(spacing: 6) {
                        TextField("输入批注内容…", text: $pendingAnnotationComment)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                        Button("保存批注") {
                            let color = pendingHighlightColor
                            let comment = pendingAnnotationComment
                            isShowingAnnotationCommentComposer = false
                            pendingAnnotationComment = ""
                            Task {
                                await viewModel.createHighlightAnnotation(color: color, comment: comment)
                            }
                        }
                        .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                        .disabled(pendingAnnotationComment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if hasTranslationBody {
                    PaperDivider(tokens: tokens, strength: .subtle)
                }

                translationBody(tokens: tokens, metrics: metrics)
            }
            .padding(PaperSpacing.md)
            .frame(width: metrics.width, alignment: .leading)
            .background(
                tokens.backgroundElevated,
                in: RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous)
            )
            .overlay {
                // 浮层压在 PDF 页面之上，浅色模式下需用更强描边与阴影与白底拉开层次
                RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous)
                    .strokeBorder(tokens.borderStrong, lineWidth: 1)
            }
            .shadow(color: tokens.shadow, radius: 18, x: 0, y: 10)
        }
    }

    private func projectSelectionActions(_ actions: ProjectReaderActions, tokens: ThemeTokens) -> some View {
        HStack(spacing: 5) {
            TranslationActionButton(tokens: tokens, label: "引用到项目对话") {
                guard let selection = viewModel.selectedContext else { return }
                actions.onQuote(selection)
                viewModel.clearSelection()
            } content: {
                Label("引用这段", systemImage: "quote.opening").lineLimit(1)
            }
            TranslationActionButton(tokens: tokens, label: "复制选中文本", action: copySelectedTextToPasteboard) {
                Image(systemName: "doc.on.doc")
            }
            Menu {
                ForEach(TranslationServiceKind.allCases, id: \.self) { kind in
                    Button("使用\(kind.displayName)翻译") { viewModel.translateSelection(using: kind) }
                }
                Divider()
                if let preview = viewModel.detectedReferencePreview {
                    Button("预览文内引用 \(preview.label)") { viewModel.openDetectedReferencePreview() }
                }
                Menu("高亮") {
                    ForEach(PaperHighlightColor.allCases, id: \.self) { color in
                        Button(color.displayName) {
                            pendingHighlightColor = color
                            Task { await viewModel.toggleOrApplyHighlightAnnotation(color: color) }
                        }
                    }
                }
                if !viewModel.overlappingHighlightsForSelection.isEmpty {
                    Button("取消高亮") { Task { await viewModel.removeHighlightsForSelection() } }
                }
                Button("添加文字批注") { isShowingAnnotationCommentComposer.toggle() }
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("更多选段操作")
            .popover(isPresented: $viewModel.isShowingReferencePreview) { referencePreviewPopover(tokens: tokens) }
            Spacer(minLength: 0)
            TranslationActionButton(tokens: tokens, label: "清除选区", action: viewModel.clearSelection) {
                Image(systemName: "xmark")
            }
        }
    }

    /// 翻译浮层操作区：四个有明确边界的操作按钮 + 关闭按钮
    private func translationActionBar(tokens: ThemeTokens) -> some View {
        HStack(spacing: 6) {
            TranslationActionButton(tokens: tokens, label: "将选中文本加入下一轮对话上下文") {
                viewModel.askAboutSelection()
            } content: {
                Label("加入上下文", systemImage: "text.badge.plus")
                    .lineLimit(1)
            }

            TranslationActionButton(
                tokens: tokens,
                label: "翻译选中文本",
                isEnabled: !viewModel.isTranslatingSelection
            ) {
                viewModel.translateSelection()
            } content: {
                Image(systemName: "character.book.closed")
            }

            TranslationActionButton(
                tokens: tokens,
                label: "改用\(viewModel.defaultTranslationServiceKind.alternate.displayName)翻译（右键可切换其他服务）",
                isEnabled: !viewModel.isTranslatingSelection
            ) {
                viewModel.translateSelectionUsingAlternateService()
            } content: {
                Text(alternateTranslationButtonTitle)
            }
            .contextMenu {
                ForEach(TranslationServiceKind.allCases, id: \.self) { kind in
                    Button("使用\(kind.displayName)翻译") {
                        viewModel.translateSelection(using: kind)
                    }
                }
            }

            TranslationActionButton(tokens: tokens, label: "复制选中文本") {
                copySelectedTextToPasteboard()
            } content: {
                Image(systemName: "doc.on.doc")
            }

            TranslationActionButton(tokens: tokens, label: "摘录到当前笔记") {
                Task { await viewModel.clipSelectionToCurrentNote() }
            } content: {
                Image(systemName: "note.text.badge.plus")
            }

            // 5 色快速高亮（命中已有高亮时点击同色可取消，或点击「取消高亮」一键删除）
            let overlappingHighlights = viewModel.overlappingHighlightsForSelection
            let sharedColor: PaperHighlightColor? = {
                guard let first = overlappingHighlights.first else { return nil }
                return overlappingHighlights.allSatisfy { $0.color == first.color } ? first.color : nil
            }()

            HStack(spacing: 4) {
                ForEach(PaperHighlightColor.allCases, id: \.self) { color in
                    let rgb = color.rgbComponents
                    let isActive = sharedColor == color
                    Button {
                        pendingHighlightColor = color
                        Task { await viewModel.toggleOrApplyHighlightAnnotation(color: color) }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color(red: rgb.red, green: rgb.green, blue: rgb.blue))
                                .frame(width: 14, height: 14)
                                .overlay {
                                    Circle().strokeBorder(
                                        isActive ? Color.white : Color.white.opacity(0.6),
                                        lineWidth: isActive ? 1.8 : 1
                                    )
                                }
                            if isActive {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(color == .yellow ? Color.black.opacity(0.85) : Color.white)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .help(
                        isActive
                            ? "再次点击取消\(color.displayName)高亮"
                            : (overlappingHighlights.isEmpty ? "用\(color.displayName)高亮" : "切换为\(color.displayName)高亮")
                    )
                }
            }
            .padding(.horizontal, 4)

            if !overlappingHighlights.isEmpty {
                TranslationActionButton(
                    tokens: tokens,
                    label: "取消高亮",
                    foreground: tokens.danger
                ) {
                    Task { await viewModel.removeHighlightsForSelection() }
                } content: {
                    Label("取消高亮", systemImage: "eraser")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
            }

            TranslationActionButton(tokens: tokens, label: "添加文字批注") {
                isShowingAnnotationCommentComposer.toggle()
            } content: {
                Image(systemName: "bubble.left.and.text.bubble.right")
            }

            if let preview = viewModel.detectedReferencePreview {
                TranslationActionButton(tokens: tokens, label: "预览文内引用 \(preview.label)") {
                    viewModel.openDetectedReferencePreview()
                } content: {
                    Label(preview.label, systemImage: "doc.text.magnifyingglass")
                        .font(.caption2)
                        .lineLimit(1)
                }
                .popover(isPresented: $viewModel.isShowingReferencePreview) {
                    referencePreviewPopover(tokens: tokens)
                }
            }

            Spacer(minLength: PaperSpacing.sm)

            TranslationActionButton(
                tokens: tokens,
                label: "关闭翻译卡片",
                foreground: tokens.textSecondary
            ) {
                viewModel.clearSelection()
            } content: {
                Image(systemName: "xmark")
            }
        }
    }

    private var hasTranslationBody: Bool {
        viewModel.isTranslatingSelection
            || viewModel.translationNoticeMessage != nil
            || viewModel.translationResult != nil
    }

    @ViewBuilder
    private func translationBody(tokens: ThemeTokens, metrics: TranslationCardMetrics) -> some View {
        if viewModel.isTranslatingSelection {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("正在翻译...")
                    .font(.system(size: Self.translationStatusFontSize, weight: .semibold))
                    .foregroundStyle(tokens.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PaperSpacing.md)
            .background(
                tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.36 : 0.68),
                in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
            )
        } else if let notice = viewModel.translationNoticeMessage {
            Text(notice)
                .font(.system(size: Self.translationStatusFontSize, weight: .semibold))
                .lineSpacing(Self.translatedTextLineSpacing)
                .foregroundStyle(tokens.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(PaperSpacing.md)
                .background(
                    tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.36 : 0.68),
                    in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                )
        } else if let result = viewModel.translationResult {
            // 长译文可滚动，短译文按内容高度收缩，避免卡片被可视区域裁掉
            CappedScrollView(maxHeight: metrics.maxCardHeight) {
                Text(result.translatedText)
                    .font(.system(size: metrics.fontSize, weight: .regular))
                    .lineSpacing(Self.translatedTextLineSpacing)
                    .foregroundStyle(tokens.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PaperSpacing.md)
            }
            .background(
                tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.36 : 0.68),
                in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
            )
        }
    }

    private func copySelectedTextToPasteboard() {
        PDFSelectionCopy.write(viewModel.selectedContext?.selectedText)
    }

    private var alternateTranslationButtonTitle: String {
        switch viewModel.defaultTranslationServiceKind.alternate {
        case .google:
            return "谷歌"
        case .microsoft:
            return "微软"
        case .llm:
            return "LLM"
        }
    }

    private func translationCardMetrics(in size: CGSize) -> TranslationCardMetrics {
        let margin: CGFloat = 14
        let maxAvailableWidth = max(180, size.width - margin * 2)
        let characterCount = max(translationCardTextCharacterCount, 24)
        let desiredWidth: CGFloat
        switch characterCount {
        case 0..<90:
            desiredWidth = 288
        case 90..<240:
            desiredWidth = 328
        case 240..<520:
            desiredWidth = 372
        default:
            desiredWidth = min(430, size.width * 0.42)
        }

        let baseActionBarWidth: CGFloat = viewModel.detectedReferencePreview == nil ? 388 : 448
        let minActionBarWidth: CGFloat = projectActions == nil
            ? baseActionBarWidth + (viewModel.overlappingHighlightsForSelection.isEmpty ? 0 : 86)
            : 242
        let width = min(maxAvailableWidth, max(desiredWidth, minActionBarWidth))
        let fontSize = Self.translatedTextFontSize

        // 浮层正文最多占可视高度的 60%，超出部分交给内部滚动，避免卡片被裁掉
        let maxCardHeight = max(120, size.height * 0.6)

        let textWidth = max(160, width - 48)
        let charactersPerLine = max(12, Int(textWidth / max(fontSize * 0.78, 1)))
        let lineCount = max(1, Int(ceil(Double(characterCount) / Double(charactersPerLine))))
        let textLineHeight = fontSize * 1.28 + Self.translatedTextLineSpacing
        let naturalContentHeight = CGFloat(lineCount) * textLineHeight + 24
        let maxAvailableHeight = max(72, size.height - margin * 2)
        let estimatedHeight = min(
            max(naturalContentHeight + Self.translationActionBarHeight + 54, 72),
            maxAvailableHeight,
            maxCardHeight
        )

        return TranslationCardMetrics(
            width: width,
            estimatedHeight: estimatedHeight,
            fontSize: fontSize,
            maxCardHeight: maxCardHeight
        )
    }

    private var translationCardTextCharacterCount: Int {
        if viewModel.isTranslatingSelection {
            return "正在翻译...".count
        }
        if let notice = viewModel.translationNoticeMessage {
            return notice.count
        }
        if let result = viewModel.translationResult {
            return result.translatedText.count
        }
        return 0
    }

    @ViewBuilder
    private func clickedAnnotationCard(annotation: PaperAnnotation, width: CGFloat, tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.sm) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    ForEach(PaperHighlightColor.allCases, id: \.self) { color in
                        let rgb = color.rgbComponents
                        let isActive = annotation.color == color
                        Button {
                            if isActive {
                                Task { await viewModel.deleteAnnotation(annotation.id) }
                            } else {
                                Task { await viewModel.updateAnnotationColor(color, id: annotation.id) }
                            }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(Color(red: rgb.red, green: rgb.green, blue: rgb.blue))
                                    .frame(width: 15, height: 15)
                                    .overlay {
                                        Circle().strokeBorder(
                                            isActive ? Color.white : Color.white.opacity(0.6),
                                            lineWidth: isActive ? 1.8 : 1
                                        )
                                    }
                                if isActive {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(color == .yellow ? Color.black.opacity(0.85) : Color.white)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .help(isActive ? "再次点击取消\(color.displayName)高亮" : "切换为\(color.displayName)高亮")
                    }
                }

                TranslationActionButton(tokens: tokens, label: "编辑批注") {
                    if isEditingPopoverAnnotationComment {
                        isEditingPopoverAnnotationComment = false
                    } else {
                        popoverAnnotationCommentDraft = annotation.comment
                        isEditingPopoverAnnotationComment = true
                    }
                } content: {
                    Image(systemName: "bubble.left.and.text.bubble.right")
                }

                TranslationActionButton(
                    tokens: tokens,
                    label: "取消高亮",
                    foreground: tokens.danger
                ) {
                    Task { await viewModel.deleteAnnotation(annotation.id) }
                } content: {
                    Label("取消高亮", systemImage: "trash")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                TranslationActionButton(
                    tokens: tokens,
                    label: "关闭高亮操作栏",
                    foreground: tokens.textSecondary
                ) {
                    viewModel.dismissAnnotationPopover()
                } content: {
                    Image(systemName: "xmark")
                }
            }

            if isEditingPopoverAnnotationComment {
                HStack(spacing: 6) {
                    TextField("输入批注内容…", text: $popoverAnnotationCommentDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button("保存") {
                        let draft = popoverAnnotationCommentDraft
                        isEditingPopoverAnnotationComment = false
                        Task {
                            await viewModel.updateAnnotationComment(draft, id: annotation.id)
                        }
                    }
                    .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                }
            } else if !annotation.comment.isEmpty {
                Text(annotation.comment)
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(PaperSpacing.md)
        .frame(width: width, alignment: .leading)
        .background(
            tokens.backgroundElevated,
            in: RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous)
                .strokeBorder(tokens.borderStrong, lineWidth: 1)
        }
        .shadow(color: tokens.shadow, radius: 18, x: 0, y: 10)
    }

    private func translationCardPosition(in size: CGSize, metrics: TranslationCardMetrics) -> CGPoint {
        floatingCardPosition(
            for: viewModel.selectionAnchorRect,
            cardSize: CGSize(width: metrics.width, height: metrics.estimatedHeight),
            in: size,
            preferAbove: false
        )
    }

    private func floatingCardPosition(
        for anchor: CGRect?,
        cardSize: CGSize,
        in containerSize: CGSize,
        preferAbove: Bool
    ) -> CGPoint {
        let margin: CGFloat = 14
        let halfWidth = cardSize.width / 2
        let halfHeight = cardSize.height / 2

        guard let anchor else {
            return CGPoint(
                x: max(margin + halfWidth, containerSize.width - margin - halfWidth),
                y: max(margin + halfHeight, containerSize.height - margin - halfHeight)
            )
        }

        let preferredX = anchor.midX
        let belowY = anchor.maxY + margin + halfHeight
        let aboveY = anchor.minY - margin - halfHeight
        let minY = margin + halfHeight
        let maxY = max(minY, containerSize.height - margin - halfHeight)
        let preferredY: CGFloat
        if preferAbove {
            if aboveY - halfHeight >= margin {
                preferredY = aboveY
            } else if belowY + halfHeight <= containerSize.height - margin {
                preferredY = belowY
            } else {
                preferredY = aboveY
            }
        } else {
            if belowY + halfHeight <= containerSize.height - margin {
                preferredY = belowY
            } else if aboveY - halfHeight >= margin {
                preferredY = aboveY
            } else {
                preferredY = belowY
            }
        }

        let x = min(
            max(preferredX, margin + halfWidth),
            max(margin + halfWidth, containerSize.width - margin - halfWidth)
        )
        let y = min(max(preferredY, minY), maxY)
        return CGPoint(x: x, y: y)
    }

    // MARK: - 项目上下文切换菜单

    // MARK: - 右侧面板（对话 / 笔记）

    @ViewBuilder
    private func rightPanel(tokens: ThemeTokens, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            // 面板标签切换
            HStack(spacing: 0) {
                ForEach(ReaderViewModel.RightPanel.allCases, id: \.self) { panel in
                    Button {
                        viewModel.activeRightPanel = panel
                    } label: {
                        Text(panel.rawValue)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(viewModel.activeRightPanel == panel ? tokens.textPrimary : tokens.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(
                                viewModel.activeRightPanel == panel
                                    ? tokens.accentSoft.opacity(colorScheme == .dark ? 0.35 : 0.45)
                                    : Color.clear
                            )
                            .clipShape(RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(tokens.backgroundPrimary)
            .overlay(alignment: .bottom) {
                PaperDivider(tokens: tokens)
            }

            // 面板内容 — 使用 ZStack + opacity 避免切换时重建视图导致的卡顿
            ZStack {
                ChatPanelView(
                    messages: viewModel.messages,
                    pendingContextRefs: viewModel.pendingContextRefs,
                    modelProfiles: viewModel.availableChatModelProfiles,
                    selectedModelProfileID: viewModel.selectedModelProfileID,
                    thinkingEffort: viewModel.thinkingEffort,
                    chatSessions: viewModel.chatSessions,
                    currentSessionID: viewModel.chatSessionID,
                    isShowingSessionList: viewModel.isShowingSessionList,
                    inputText: $viewModel.chatInput,
                    isSending: viewModel.isSending,
                    generationProgressText: viewModel.generationProgressText,
                    isChangingChat: viewModel.isChangingChat,
                    isStopping: viewModel.isStopping,
                    onSelectModelProfile: { id in
                        viewModel.selectModelProfile(id)
                    },
                    onSelectThinkingEffort: { effort in
                        viewModel.setThinkingEffort(effort)
                    },
                    onClearPendingReference: {
                        viewModel.clearPendingReference()
                    },
                    onNewChat: {
                        Task {
                            await viewModel.startNewChatSession()
                        }
                    },
                    onSend: {
                        viewModel.sendMessage()
                    },
                    onStop: {
                        viewModel.stopSending()
                    },
                    onOpenCitation: { entry in
                        viewModel.openCitation(entry)
                    },
                    onToggleSessionList: {
                        Task {
                            await viewModel.toggleChatHistoryList()
                        }
                    },
                    onSelectSession: { sessionID in
                        Task {
                            await viewModel.switchToSession(sessionID)
                        }
                    },
                    availableSkills: viewModel.availableSkills,
                    selectedSkillID: viewModel.selectedSkillID,
                    onSelectSkill: { id in
                        viewModel.selectSkill(id)
                    },
                    onRenameSession: { sessionID, title in
                        Task { await viewModel.renameChatSession(sessionID, title: title) }
                    },
                    onDeleteSession: { sessionID in
                        Task { await viewModel.deleteChatSession(sessionID) }
                    },
                    onRegenerateMessage: { messageID in
                        Task { await viewModel.regenerateAssistantMessage(messageID) }
                    },
                    onEditUserMessage: { messageID, newContent in
                        Task { await viewModel.editAndResendUserMessage(messageID, newContent: newContent) }
                    },
                    onSaveMessageToNote: { content in
                        if viewModel.selectedNoteID != nil,
                           let liveContent = await noteEditorController.getContentIfReady() {
                            viewModel.syncLiveNoteContentIfNeeded(liveContent)
                        }
                        return await viewModel.saveMessageToCurrentNote(content)
                    },
                    onJumpToPage: { pageIndex in
                        viewModel.jumpToPage(pageIndex)
                    },
                    onJumpToSource: { location in
                        Task { await viewModel.openReadingLocation(location) }
                    },
                    pendingImageAttachments: viewModel.pendingChatImages,
                    onRemovePendingImage: { imageID in
                        viewModel.removePendingChatImage(id: imageID)
                    },
                    resolveImageURL: { relativePath in
                        viewModel.resolveChatImageURL(relativePath: relativePath)
                    },
                    isShortcutActive: isActiveTab && viewModel.activeRightPanel == .chat && !viewModel.isImmersiveMode && viewModel.isChatVisible,
                    hasExcludedProjectSources: viewModel.hasExcludedProjectSources,
                    activeToolSteps: viewModel.activeToolSteps,
                    agentToolsSummary: viewModel.agentToolsSummary,
                    allowToolCalls: viewModel.allowToolCalls,
                    onToggleAllowToolCalls: { enabled in
                        viewModel.allowToolCalls = enabled
                    },
                    onRefreshTools: { await viewModel.refreshAgentToolsStatus() },
                    onAddImage: {
                        do {
                            if let png = try ChatImagePicker.choosePNG() {
                                viewModel.addChatImage(png)
                            }
                        } catch {
                            viewModel.errorMessage = error.localizedDescription
                        }
                    },
                    onPasteImage: { png in viewModel.addChatImage(png) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(viewModel.activeRightPanel == .chat ? 1 : 0)
                .allowsHitTesting(viewModel.activeRightPanel == .chat)
                .disabled(!isActiveTab || viewModel.activeRightPanel != .chat)
                .accessibilityHidden(viewModel.activeRightPanel != .chat)

                notesPanel(tokens: tokens)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(viewModel.activeRightPanel == .notes ? 1 : 0)
                    .allowsHitTesting(viewModel.activeRightPanel == .notes)
                    .disabled(!isActiveTab || viewModel.activeRightPanel != .notes)
                    .accessibilityHidden(viewModel.activeRightPanel != .notes)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: width)
        .clipped()
    }

    // MARK: - 笔记面板

    @ViewBuilder
    private func notesPanel(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            if viewModel.isGeneratingSkillNote {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在流式生成结构化阅读笔记…")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Button("停止") {
                            viewModel.cancelSkillNoteGeneration()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tokens.danger)
                    }
                    if !viewModel.streamingSkillNotePreview.isEmpty {
                        PaperScrollView {
                            Text(viewModel.streamingSkillNotePreview)
                                .font(.caption)
                                .foregroundStyle(tokens.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 160)
                        .padding(8)
                        .background(tokens.backgroundPrimary.opacity(0.65), in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tokens.backgroundSecondary.opacity(0.55))
                PaperDivider(tokens: tokens)
            }

            if let selectedNoteID = viewModel.selectedNoteID {
                // 编辑模式：全屏编辑器 + 返回按钮
                noteEditorPanel(tokens: tokens, selectedNoteID: selectedNoteID)
            } else {
                // 目录模式：新建 + 笔记列表
                noteListPanel(tokens: tokens)
            }
        }
    }

    @ViewBuilder
    private func noteEditorPanel(tokens: ThemeTokens, selectedNoteID: String) -> some View {
        let title = viewModel.paperNotes.first(where: { $0.id == selectedNoteID })?.title ?? "论文笔记"
        VStack(spacing: 0) {
            // 顶部返回栏
            HStack(spacing: 8) {
                Button {
                    Task {
                        await syncEditor()
                        await viewModel.closeNoteEditor()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                        Text("笔记")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(tokens.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                if noteEditorController.mode == .markdown {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(1)
                }

                if viewModel.hasUnsavedNoteChanges {
                    Text("未保存").font(.caption).foregroundStyle(tokens.textSecondary)
                }

                Button {
                    Task {
                        let content = await noteEditorController.getContentIfReady() ?? viewModel.noteContent
                        guard viewModel.selectedNoteID == selectedNoteID else { return }
                        if case .failure(let error) = NoteMarkdownExporter.exportWithSavePanel(defaultTitle: title, markdown: content) {
                            viewModel.errorMessage = error.localizedDescription
                        }
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(tokens.textSecondary)
                .help("导出为 Markdown 文件")
                .accessibilityLabel("导出 Markdown")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(tokens.backgroundPrimary)
            .overlay(alignment: .bottom) {
                PaperDivider(tokens: tokens)
            }

            // 全屏编辑器
            BlockEditorView(
                controller: noteEditorController,
                scope: .paperNote(selectedNoteID),
                title: title,
                isActive: isActiveTab && viewModel.activeRightPanel == .notes,
                onRename: { title in
                    Task { await viewModel.renameNote(selectedNoteID, title: title) }
                },
                initialMarkdown: viewModel.noteContent,
                onContentChange: { md in
                    guard viewModel.selectedNoteID == selectedNoteID else { return }
                    viewModel.syncLiveNoteContentIfNeeded(md)
                    viewModel.scheduleNoteSave()
                },
                onRequestImage: {
                    openImagePickerForPaperNote()
                },
                onJumpToPage: { pageIndex in
                    viewModel.jumpToPage(pageIndex)
                },
                onJumpToSource: { location in
                    Task { await viewModel.openReadingLocation(location) }
                }
            )
            .background(tokens.backgroundPrimary)
            .onChange(of: viewModel.noteLoadRequest) { request in
                if let request {
                    noteEditorController.loadContent(request.markdown)
                }
            }
        }
    }

    @ViewBuilder
    private func noteListPanel(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            // 新建笔记区域
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    TextField("笔记标题", text: $viewModel.newNoteTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(tokens.textPrimary)
                        .onSubmit {
                            Task { await viewModel.createNote() }
                        }
                    skillNoteMenu(tokens: tokens)
                    Button {
                        Task { await viewModel.createNote() }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tokens.accentForeground)
                            .frame(width: 26, height: 26)
                            .background(tokens.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("新建笔记")
                    .accessibilityLabel("新建笔记")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(tokens.backgroundPrimary)
            .overlay(alignment: .bottom) {
                PaperDivider(tokens: tokens)
            }

            // 笔记列表
            if viewModel.paperNotes.isEmpty {
                Spacer()
                Text("暂无笔记")
                    .font(.system(size: 13))
                    .foregroundStyle(tokens.textSecondary)
                Spacer()
            } else {
                PaperScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(viewModel.paperNotes) { note in
                            ReaderNoteRow(
                                note: note,
                                tokens: tokens,
                                isSelected: viewModel.selectedNoteID == note.id,
                                isLast: note.id == viewModel.paperNotes.last?.id,
                                onOpen: {
                                    Task { await viewModel.selectNote(note.id) }
                                },
                                onRename: { newTitle in
                                    Task { await viewModel.renameNote(note.id, title: newTitle) }
                                },
                                onDelete: {
                                    Task { await viewModel.deleteNote(note.id) }
                                }
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func skillNoteMenu(tokens: ThemeTokens) -> some View {
        let skillOptions = viewModel.noteSkillOptions
        Menu {
            if skillOptions.isEmpty {
                Text("暂无可用 Skill")
            } else {
                ForEach(skillOptions) { skill in
                    Button {
                        Task {
                            if viewModel.selectedNoteID != nil,
                               let liveContent = await noteEditorController.getContentIfReady() {
                                viewModel.syncLiveNoteContentIfNeeded(liveContent)
                            }
                            viewModel.generateNote(with: skill.id)
                        }
                    } label: {
                        Label(skill.name, systemImage: "sparkles")
                    }
                }
            }
        } label: {
            Group {
                if viewModel.isGeneratingSkillNote {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .foregroundStyle(tokens.textPrimary)
            .frame(width: 26, height: 26)
            .background(tokens.backgroundSecondary, in: Circle())
            .overlay {
                LiquidGlassRimStroke(shape: Circle(), base: tokens.borderDefault)
            }
            .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(skillOptions.isEmpty || viewModel.isGeneratingSkillNote)
        .help("用 Skill 基于当前论文生成笔记")
    }

    /// 打开图片选择器，为论文笔记插入图片
    private func openImagePickerForPaperNote() {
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

    /// 单条笔记行的渲染见文件末尾 `ReaderNoteRow`。

    // MARK: - 项目上下文切换菜单（原有）
    private func projectContextPicker(tokens: ThemeTokens) -> some View {
        let selectedProjectName = viewModel.selectedProjectID.flatMap { selectedID in
            viewModel.availableProjectContexts.first(where: { $0.id == selectedID })?.name
        }

        return PaperMenuButton(
            tokens: tokens,
            title: selectedProjectName ?? "项目上下文",
            systemImage: "folder.fill",
            prominence: viewModel.selectedProjectID == nil ? .secondary : .primary,
            size: .small,
            maxLabelWidth: 96
        ) {
            // 清除项目上下文
            Button {
                Task {
                    await viewModel.selectProjectContext(nil)
                }
            } label: {
                if viewModel.selectedProjectID == nil {
                    Label("无项目上下文", systemImage: "checkmark")
                } else {
                    Text("无项目上下文")
                }
            }
            Divider()
            // 各可用项目
            ForEach(viewModel.availableProjectContexts) { project in
                Button {
                    Task {
                        await viewModel.selectProjectContext(project.id)
                    }
                } label: {
                    if project.id == viewModel.selectedProjectID {
                        Label(project.name, systemImage: "checkmark")
                    } else {
                        Text(project.name)
                    }
                }
            }
        }
        .disabled(viewModel.isChangingChat)
        .help("选择要注入对话的项目上下文")
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { isActiveTab && viewModel.errorMessage != nil },
            set: { newValue in
                if !newValue {
                    viewModel.errorMessage = nil
                }
            }
        )
    }

    // MARK: - 全文翻译

    @ViewBuilder
    private func fullTextTranslationControls(tokens: ThemeTokens) -> some View {
        switch viewModel.fullTextTranslationState {
        case .running(let progress):
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text(progress.failedBlocks > 0
                    ? "\(progress.displayText)（\(progress.failedBlocks) 段失败）"
                    : progress.displayText)
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: 110, alignment: .leading)
                Button {
                    viewModel.cancelFullTextTranslation()
                } label: {
                    Image(systemName: "xmark")
                }
                .help("停止全文翻译")
                .accessibilityLabel("停止全文翻译")
                .buttonStyle(ReaderToolbarIconButtonStyle(.ghost))
            }
        case .completed(let result):
            Menu {
                ForEach(result.allAttachments) { file in
                    Button(file.fileName) { onOpenAttachment(file.id) }
                }
            } label: {
                Label(result.failedBlockCount == 0 ? "翻译完成" : "部分完成", systemImage:
                        result.failedBlockCount == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(result.failedBlockCount == 0 ? tokens.success : tokens.textSecondary)
            }
            .fixedSize()
            .help(result.summaryText)
        case .idle, .failed:
            Button {
                isShowingFullTextTranslationConfirm = true
            } label: {
                Image(systemName: "character.textbox")
            }
            .help("翻译整篇论文")
            .accessibilityLabel("翻译整篇论文")
            .buttonStyle(ReaderToolbarIconButtonStyle(.ghost))
        }
    }

    @ViewBuilder
    private func fullTextTranslationOptionsSheet(tokens: ThemeTokens) -> some View {
        let startAction: () -> Void = {
            let pages = fullTextTranslationUseCustomRange
                ? fullTextTranslationPagesInput.trimmingCharacters(in: .whitespacesAndNewlines)
                : nil
            if fullTextTranslationUseCustomRange, pages?.isEmpty == true {
                return
            }
            isShowingFullTextTranslationConfirm = false
            viewModel.startFullTextTranslation(pagesExpression: pages)
        }

        VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            HStack(spacing: PaperSpacing.md) {
                Image(systemName: "character.book.closed")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tokens.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(tokens.accentSoft.opacity(0.48), in: Circle())
                    .overlay {
                        LiquidGlassRimStroke(shape: Circle(), base: tokens.borderDefault)
                    }
                    .accessibilityHidden(true)

                Text("翻译整篇论文")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)

                Spacer()
            }

            PaperCard(tokens: tokens, padding: PaperSpacing.md) {
                VStack(alignment: .leading, spacing: PaperSpacing.md) {
                    Text("翻译页码范围")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(tokens.textSecondary)

                    SettingsCapsulePicker(
                        options: [false, true],
                        selection: $fullTextTranslationUseCustomRange,
                        tokens: tokens,
                        compact: true,
                        label: { $0 ? "指定页码范围" : "全部页面" }
                    )

                    if fullTextTranslationUseCustomRange {
                        PaperTextFieldSurface(tokens: tokens) {
                            PaperPasteableTextField(
                                "例如：1-5, 8（1 起始页码）",
                                text: $fullTextTranslationPagesInput,
                                autoFocus: true,
                                onSubmit: startAction
                            )
                        }
                    }
                }
            }

            HStack(spacing: PaperSpacing.sm) {
                Spacer()
                Button("取消") {
                    isShowingFullTextTranslationConfirm = false
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))
                .keyboardShortcut(.cancelAction)

                Button("开始翻译") {
                    startAction()
                }
                .buttonStyle(PaperGlassButtonStyle(.primary))
                .disabled(
                    fullTextTranslationUseCustomRange
                        && fullTextTranslationPagesInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
        .padding(22)
        .frame(width: 440)
        .background(tokens.backgroundPrimary)
    }

    private var fullTextTranslationFailureBinding: Binding<Bool> {
        Binding(
            get: {
                guard isActiveTab else { return false }
                if case .failed = viewModel.fullTextTranslationState {
                    return true
                }
                return false
            },
            set: { isPresented in
                if !isPresented {
                    viewModel.acknowledgeFullTextTranslationResult()
                }
            }
        )
    }

    private var fullTextTranslationFailureMessage: String {
        if case .failed(let message) = viewModel.fullTextTranslationState {
            return message
        }
        return ""
    }

    private func toolbarSeparator(tokens: ThemeTokens) -> some View {
        Rectangle()
            .fill(tokens.borderDefault)
            .frame(width: 1, height: 20)
            .padding(.horizontal, 1)
    }

    private func chatResizeHandle(tokens: ThemeTokens, availableWidth: CGFloat) -> some View {
        PaperHorizontalResizeHandle(
            tokens: tokens,
            layoutWidth: Self.chatResizeHitWidth,
            hitWidth: Self.chatResizeHitWidth,
            isEnabled: isActiveTab,
            helpText: "拖动调整对话面板宽度",
            accessibilityLabel: "调整对话面板宽度",
            onDragBegan: {
                chatPanelDragStartWidth = clampedChatPanelWidth(
                    chatPanelWidth,
                    availableWidth: availableWidth
                )
            },
            onDragChanged: { deltaX in
                if chatPanelDragStartWidth == nil {
                    chatPanelDragStartWidth = clampedChatPanelWidth(
                        chatPanelWidth,
                        availableWidth: availableWidth
                    )
                }

                guard let chatPanelDragStartWidth else {
                    return
                }

                updateChatPanelWidth(
                    chatPanelDragStartWidth - deltaX,
                    availableWidth: availableWidth
                )
            },
            onDragEnded: {
                updateChatPanelWidth(
                    chatPanelWidth,
                    availableWidth: availableWidth
                )
                chatPanelDragStartWidth = nil
            }
        )
    }

    private func updateChatPanelWidth(_ width: CGFloat, availableWidth: CGFloat) {
        var transaction = Transaction()
        transaction.disablesAnimations = true

        withTransaction(transaction) {
            chatPanelWidth = clampedChatPanelWidth(width, availableWidth: availableWidth)
        }
    }

    private func clampedChatPanelWidth(_ width: CGFloat, availableWidth: CGFloat) -> CGFloat {
        let maximumWidth = max(0, availableWidth * 0.5)
        guard maximumWidth > 0 else {
            return 0
        }

        let minimumWidth = min(Self.minimumChatPanelWidth, maximumWidth)
        return min(max(width, minimumWidth), maximumWidth)
    }

    // MARK: - 左侧导航抽屉（目录 / 标注与书签 / 附件）

    private func leftNavigationDrawer(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(ReaderViewModel.LeftDrawerTab.allCases, id: \.self) { tab in
                    Button {
                        viewModel.leftDrawerTab = tab
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(viewModel.leftDrawerTab == tab ? tokens.textPrimary : tokens.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(
                                viewModel.leftDrawerTab == tab
                                    ? tokens.accentSoft.opacity(colorScheme == .dark ? 0.35 : 0.45)
                                    : Color.clear,
                                in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .background(tokens.backgroundPrimary)

            PaperDivider(tokens: tokens, strength: .subtle)

            Group {
                switch viewModel.leftDrawerTab {
                case .outline:
                    outlineTabContent(tokens: tokens)
                case .annotations:
                    annotationsTabContent(tokens: tokens)
                case .attachments:
                    attachmentsTabContent(tokens: tokens)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 244)
        .clipped()
        .background(tokens.backgroundPrimary)
    }

    private func outlineTabContent(tokens: ThemeTokens) -> some View {
        let flatItems = viewModel.effectiveOutlineItems.flatMap { $0.flattened() }
        return PaperScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if flatItems.isEmpty {
                    Text("暂无目录")
                        .font(.caption)
                        .foregroundStyle(tokens.textSecondary)
                        .padding(14)
                } else {
                    ForEach(flatItems) { item in
                        Button {
                            if projectActions != nil { viewModel.isLeftDrawerVisible = false }
                            viewModel.navigateToPage(item.pageIndex, recordHistory: projectActions == nil)
                        } label: {
                            HStack(spacing: 6) {
                                Text(item.title)
                                    .font(.system(size: item.level == 0 ? 12 : 11, weight: item.level == 0 ? .medium : .regular))
                                    .foregroundStyle(tokens.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                                Text("\(item.pageIndex + 1)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(tokens.textTertiary)
                            }
                            .padding(.leading, CGFloat(10 + min(item.level, 4) * 12))
                            .padding(.trailing, 10)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func annotationsTabContent(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                PaperMenuButton(
                    tokens: tokens,
                    title: viewModel.selectedAnnotationKindFilter?.displayName ?? "全部类型",
                    prominence: viewModel.selectedAnnotationKindFilter == nil ? .secondary : .primary,
                    size: .small,
                    maxLabelWidth: 64
                ) {
                    Button {
                        viewModel.selectedAnnotationKindFilter = nil
                    } label: {
                        if viewModel.selectedAnnotationKindFilter == nil {
                            Label("全部类型", systemImage: "checkmark")
                        } else {
                            Text("全部类型")
                        }
                    }
                    Divider()
                    ForEach(PaperAnnotationKind.allCases, id: \.self) { kind in
                        Button {
                            viewModel.selectedAnnotationKindFilter = kind
                        } label: {
                            if viewModel.selectedAnnotationKindFilter == kind {
                                Label(kind.displayName, systemImage: "checkmark")
                            } else {
                                Text(kind.displayName)
                            }
                        }
                    }
                }
                .help("按标注类型筛选")

                PaperMenuButton(
                    tokens: tokens,
                    title: viewModel.selectedAnnotationColorFilter?.displayName ?? "全部颜色",
                    prominence: viewModel.selectedAnnotationColorFilter == nil ? .secondary : .primary,
                    size: .small,
                    maxLabelWidth: 64
                ) {
                    Button {
                        viewModel.selectedAnnotationColorFilter = nil
                    } label: {
                        if viewModel.selectedAnnotationColorFilter == nil {
                            Label("全部颜色", systemImage: "checkmark")
                        } else {
                            Text("全部颜色")
                        }
                    }
                    Divider()
                    ForEach(PaperHighlightColor.allCases, id: \.self) { color in
                        Button {
                            viewModel.selectedAnnotationColorFilter = color
                        } label: {
                            if viewModel.selectedAnnotationColorFilter == color {
                                Label(color.displayName, systemImage: "checkmark")
                            } else {
                                Text(color.displayName)
                            }
                        }
                    }
                }
                .help("按高亮颜色筛选")

                Spacer()

                Button {
                    Task { await viewModel.summarizeAnnotationsToCurrentNote() }
                } label: {
                    Label("汇总", systemImage: "square.and.arrow.down")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .help("一键将高亮与批注汇总到当前笔记")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            PaperDivider(tokens: tokens, strength: .subtle)

            PaperScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if viewModel.filteredAnnotations.isEmpty {
                        Text("暂无标注或书签")
                            .font(.caption)
                            .foregroundStyle(tokens.textSecondary)
                            .padding(14)
                    } else {
                        ForEach(viewModel.filteredAnnotations) { item in
                            annotationRow(item, tokens: tokens)
                        }
                    }
                }
                .padding(8)
            }
        }
    }

    private func annotationRow(_ item: PaperAnnotation, tokens: ThemeTokens) -> some View {
        let rgb = item.color.rgbComponents
        let dotColor = Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
                Text("第 \(item.pageIndex + 1) 页 · \(item.kind.displayName)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tokens.textSecondary)
                Spacer()
                Button {
                    if projectActions != nil { viewModel.isLeftDrawerVisible = false }
                    viewModel.navigateToPage(item.pageIndex, recordHistory: projectActions == nil)
                } label: {
                    Image(systemName: "arrow.right.circle")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .help("跳转到第 \(item.pageIndex + 1) 页")

                Button {
                    viewModel.beginEditingAnnotation(item)
                } label: {
                    Image(systemName: "pencil")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .help("编辑批注")

                Button {
                    Task { await viewModel.deleteAnnotation(item.id) }
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(tokens.danger)
                }
                .buttonStyle(.plain)
                .help("删除标注")
            }

            if !item.quote.isEmpty {
                Text(item.quote)
                    .font(.caption)
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(3)
            }

            if viewModel.editingAnnotationID == item.id {
                HStack(spacing: 6) {
                    TextField("批注说明…", text: $viewModel.editingAnnotationComment)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button("保存") {
                        Task { await viewModel.saveEditedAnnotationComment() }
                    }
                    .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                }
            } else if !item.comment.isEmpty {
                Text(item.comment)
                    .font(.caption)
                    .foregroundStyle(tokens.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .background(tokens.backgroundSecondary, in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                .strokeBorder(tokens.borderSubtle, lineWidth: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.navigateToPage(item.pageIndex, recordHistory: true)
        }
    }

    private func attachmentsTabContent(tokens: ThemeTokens) -> some View {
        PaperScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(viewModel.allAttachments) { item in
                    let isCurrent = item.id == viewModel.attachment?.id
                    HStack(spacing: 8) {
                        Image(systemName: item.previewKind == .pdf ? "doc.richtext" : "doc")
                            .foregroundStyle(isCurrent ? tokens.accent : tokens.textSecondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.fileName)
                                .font(.caption.weight(isCurrent ? .semibold : .regular))
                                .foregroundStyle(tokens.textPrimary)
                                .lineLimit(1)
                            Text(item.role.displayName)
                                .font(.caption2)
                                .foregroundStyle(tokens.textTertiary)
                        }
                        Spacer()
                        if projectActions == nil && !isCurrent && item.previewKind == .pdf {
                            Button("对照") {
                                viewModel.isSplitScreenVisible = true
                                Task { await viewModel.loadSplitScreenAttachment(item) }
                            }
                            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                            .help("在分屏右侧对比打开此附件")
                        }
                    }
                    .padding(8)
                    .background(
                        isCurrent ? tokens.accentSoft.opacity(0.25) : tokens.backgroundSecondary,
                        in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let projectActions {
                            viewModel.isLeftDrawerVisible = false
                            projectActions.onOpenAttachment(item.id)
                        } else {
                            Task { await viewModel.switchAttachment(item.id) }
                        }
                    }
                }
            }
            .padding(8)
        }
    }

    // MARK: - 页内查找浮条（⌘F）

    private func focusFindField() {
        if viewModel.contentKind == .text {
            textFindRequest &+= 1
        } else if viewModel.contentKind == .pdf {
            viewModel.openFindBar()
            isFindFieldFocused = true
        }
    }

    private func findBarOverlay(tokens: ThemeTokens) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(tokens.textSecondary)
                .font(.caption)

            TextField("在当前 PDF 中查找…", text: $viewModel.searchState.query)
                .textFieldStyle(.plain)
                .font(.caption)
                .frame(minWidth: 40, idealWidth: 170, maxWidth: 170)
                .focused($isFindFieldFocused)
                .onSubmit {
                    viewModel.findNext()
                }
                .onAppear {
                    DispatchQueue.main.async {
                        isFindFieldFocused = true
                    }
                }
                .onExitCommand {
                    isFindFieldFocused = false
                    viewModel.closeFindBar()
                }

            if !viewModel.searchState.matchStatusText.isEmpty {
                Text(viewModel.searchState.matchStatusText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(tokens.textSecondary)
                    .frame(minWidth: 44)
            }

            Button {
                viewModel.findPrevious()
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.searchState.totalMatches == 0)

            Button {
                viewModel.findNext()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.searchState.totalMatches == 0)

            Button {
                isFindFieldFocused = false
                viewModel.closeFindBar()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tokens.backgroundElevated, in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                .strokeBorder(tokens.borderStrong, lineWidth: 1)
        }
        .shadow(color: tokens.shadow, radius: 10, x: 0, y: 4)
    }

    // MARK: - 引用悬浮预览弹卡

    @ViewBuilder
    private func referencePreviewPopover(tokens: ThemeTokens) -> some View {
        if let preview = viewModel.activeReferencePreview {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("\(preview.kind.displayName)：\(preview.label)", systemImage: "doc.text.magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tokens.textPrimary)
                    Spacer()
                }
                Text(preview.snippet)
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                if let targetPage = preview.targetPageIndex {
                    HStack {
                        Spacer()
                        Button("跳转到第 \(targetPage + 1) 页") {
                            viewModel.isShowingReferencePreview = false
                            viewModel.navigateToPage(targetPage, recordHistory: true)
                        }
                        .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                    }
                }
            }
            .padding(14)
            .frame(width: 340, alignment: .leading)
        } else {
            Text("未找到引用详情")
                .font(.caption)
                .padding(14)
        }
    }

    // MARK: - 双栏对照分屏

    private func splitScreenPane(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                PaperMenuButton(
                    tokens: tokens,
                    title: viewModel.splitScreenAttachment?.fileName ?? viewModel.splitScreenPaper?.title ?? "选择对照文档",
                    systemImage: "rectangle.split.2x1",
                    prominence: .secondary,
                    size: .small,
                    maxLabelWidth: 200
                ) {
                    if !viewModel.allAttachments.isEmpty {
                        Section("本文附件") {
                            ForEach(viewModel.allAttachments.filter { $0.previewKind == .pdf }) { item in
                                Button {
                                    Task { await viewModel.loadSplitScreenAttachment(item) }
                                } label: {
                                    if viewModel.splitScreenAttachment?.id == item.id {
                                        Label(item.fileName, systemImage: "checkmark")
                                    } else {
                                        Text(item.fileName)
                                    }
                                }
                            }
                        }
                    }
                    if !viewModel.splitScreenLibraryPapers.isEmpty {
                        Section("论文库对比") {
                            ForEach(viewModel.splitScreenLibraryPapers) { paper in
                                Button {
                                    Task { await viewModel.loadSplitScreenPaper(paper) }
                                } label: {
                                    if viewModel.splitScreenPaper?.id == paper.id {
                                        Label(paper.title, systemImage: "checkmark")
                                    } else {
                                        Text(paper.title)
                                    }
                                }
                            }
                        }
                    }
                }
                .help("选择分屏对照文档")

                Spacer()

                Text("\(viewModel.splitScreenPage + 1) / \(max(viewModel.splitScreenPageCount, 1))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(tokens.textSecondary)

                Button {
                    viewModel.isSplitScreenVisible = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                        .foregroundStyle(tokens.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(tokens.backgroundPrimary)

            PaperDivider(tokens: tokens, strength: .subtle)

            if let splitURL = viewModel.splitScreenDocumentURL {
                let splitPalette = themeManager.resolvedPaperPalette(for: colorScheme)
                if splitPalette.usesPDFJSThemedRenderer {
                    DarkPDFJSReaderRepresentable(
                        paperID: viewModel.splitScreenPaper?.id ?? "",
                        attachmentID: viewModel.splitScreenAttachment?.id,
                        documentURL: splitURL,
                        currentPage: $viewModel.splitScreenPage,
                        pageCount: $viewModel.splitScreenPageCount,
                        zoomScale: $viewModel.splitScreenZoomScale,
                        selectedContext: .constant(nil),
                        selectionAnchorRect: .constant(nil),
                        isActiveTab: isActiveTab,
                        snapshotScopeID: viewModel.splitScreenSnapshotScopeID,
                        paperPalette: splitPalette
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(readerRGB: splitPalette.canvasBackground))
                } else {
                    PDFReaderRepresentable(
                        paperID: viewModel.splitScreenPaper?.id ?? "",
                        attachmentID: viewModel.splitScreenAttachment?.id,
                        documentURL: splitURL,
                        currentPage: $viewModel.splitScreenPage,
                        pageCount: $viewModel.splitScreenPageCount,
                        zoomScale: $viewModel.splitScreenZoomScale,
                        selectedContext: .constant(nil),
                        selectionAnchorRect: .constant(nil),
                        isActiveTab: isActiveTab,
                        snapshotScopeID: viewModel.splitScreenSnapshotScopeID
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Text("选择对照文档")
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await viewModel.loadSplitScreenLibraryPapers() }
    }

    // MARK: - 区域框选截图覆盖层（Wave 5）

    private func regionCropOverlay(tokens: ThemeTokens) -> some View {
        let paperPalette = themeManager.resolvedPaperPalette(for: colorScheme)

        return GeometryReader { geometry in
            let currentRect = normalizedDragRect(start: cropStartPoint, end: cropCurrentPoint, in: geometry.size)

            ZStack {
                RegionSnapshotBridgeView(
                    trigger: cropCaptureTrigger,
                    prefersWebView: paperPalette.usesPDFJSThemedRenderer,
                    targetScopeID: viewModel.mainReaderSnapshotScopeID
                ) { [request = cropCaptureTrigger] data, fallbackRect in
                    guard viewModel.isRegionCropMode, request?.id == cropCaptureTrigger?.id else { return }
                    viewModel.didCaptureRegionImage(data, fallbackNormalizedRect: fallbackRect)
                }
                .allowsHitTesting(false)

                Color.black.opacity(0.22)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .local)
                            .onChanged { value in
                                if cropStartPoint != value.startLocation || cropCaptureTrigger != nil {
                                    viewModel.resetRegionSelection()
                                    cropStartPoint = value.startLocation
                                    cropCaptureTrigger = nil
                                    cropOrigin = viewModel.readingLocation
                                }
                                cropCurrentPoint = value.location
                            }
                            .onEnded { value in
                                let finalRect = normalizedDragRect(
                                    start: value.startLocation,
                                    end: value.location,
                                    in: geometry.size
                                )
                                guard finalRect.width >= 16, finalRect.height >= 16 else {
                                    cropStartPoint = nil
                                    cropCurrentPoint = nil
                                    return
                                }
                                let normX = Double(finalRect.minX / max(1, geometry.size.width))
                                let normW = Double(finalRect.width / max(1, geometry.size.width))
                                let normH = Double(finalRect.height / max(1, geometry.size.height))
                                let normY = max(0, min(1 - normH, 1.0 - Double(finalRect.maxY / max(1, geometry.size.height))))
                                let fallbackNorm = NormalizedPDFRect(x: normX, y: normY, width: normW, height: normH)
                                cropCaptureTrigger = RegionSnapshotTrigger(rect: finalRect, fallbackNormalizedRect: fallbackNorm)
                            }
                    )

                if currentRect.width >= 4 && currentRect.height >= 4 {
                    let outline = Rectangle().path(in: currentRect)
                    ZStack {
                        outline.fill(Color.white.opacity(0.08))
                        outline.stroke(tokens.accentForeground, lineWidth: 3)
                        outline.stroke(tokens.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
                    }
                    .allowsHitTesting(false)
                }

                VStack {
                    if let actions = projectActions, let png = viewModel.capturedRegionPNGData, let cropOrigin {
                        projectCropActions(actions, png: png, origin: cropOrigin, tokens: tokens)
                    } else if let pngData = viewModel.capturedRegionPNGData,
                       let previewImage = NSImage(data: pngData) {
                        HStack(spacing: 10) {
                            Image(nsImage: previewImage)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 68, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(tokens.borderDefault, lineWidth: 1)
                                }

                            Button {
                                viewModel.attachCapturedRegionToChat()
                                cropStartPoint = nil
                                cropCurrentPoint = nil
                            } label: {
                                Label("添加到对话", systemImage: "bubble.left.and.text.bubble.right")
                            }
                            .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))

                            Button {
                                cropStartPoint = nil
                                cropCurrentPoint = nil
                                Task { await viewModel.insertCapturedRegionIntoNote() }
                            } label: {
                                Label("插入笔记", systemImage: "note.text.badge.plus")
                            }
                            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

                            Button {
                                copyPNGToPasteboard(pngData)
                                viewModel.cancelRegionCrop()
                                cropStartPoint = nil
                                cropCurrentPoint = nil
                            } label: {
                                Label("复制图片", systemImage: "doc.on.doc")
                            }
                            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

                            Button("重选") {
                                viewModel.resetRegionSelection()
                                cropCaptureTrigger = nil
                                cropStartPoint = nil
                                cropCurrentPoint = nil
                            }
                            .buttonStyle(PaperGlassButtonStyle(.ghost, compact: true))

                            Button("取消") {
                                viewModel.cancelRegionCrop()
                                cropStartPoint = nil
                                cropCurrentPoint = nil
                            }
                            .buttonStyle(PaperGlassButtonStyle(.ghost, compact: true))
                        }
                        .padding(10)
                        .background(tokens.backgroundElevated, in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                                .strokeBorder(tokens.borderStrong, lineWidth: 1)
                        }
                        .shadow(color: tokens.shadow, radius: 12, x: 0, y: 6)
                        .padding(.top, 16)
                    } else {
                        HStack(spacing: 10) {
                            Label("拖拽框选区域", systemImage: "crop")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(tokens.textPrimary)
                            Button("退出") {
                                viewModel.cancelRegionCrop()
                                cropStartPoint = nil
                                cropCurrentPoint = nil
                            }
                            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(tokens.backgroundElevated, in: Capsule(style: .continuous))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(tokens.borderStrong, lineWidth: 1)
                        }
                        .padding(.top, 14)
                    }
                    Spacer()
                }
            }
        }
    }

    private func projectCropActions(
        _ actions: ProjectReaderActions, png: Data, origin: ProjectReadingLocation, tokens: ThemeTokens
    ) -> some View {
        HStack(spacing: 2) {
            if let image = NSImage(data: png) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 40, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            Button("加入对话") {
                actions.onImage(png, origin)
                viewModel.cancelRegionCrop()
            }
            .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
            Button {
                copyPNGToPasteboard(png)
                viewModel.cancelRegionCrop()
            } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(ReaderToolbarIconButtonStyle())
                .accessibilityLabel("复制图片")
                .help("复制图片")
            Button {
                viewModel.resetRegionSelection()
                cropCaptureTrigger = nil
                cropOrigin = nil
                cropStartPoint = nil
                cropCurrentPoint = nil
            } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(ReaderToolbarIconButtonStyle())
                .accessibilityLabel("重新框选")
                .help("重新框选")
            Button(action: viewModel.cancelRegionCrop) { Image(systemName: "xmark") }
                .buttonStyle(ReaderToolbarIconButtonStyle())
                .accessibilityLabel("取消框选")
                .help("取消框选")
        }
        .padding(8)
        .background(tokens.backgroundElevated, in: RoundedRectangle(cornerRadius: PaperRadius.md))
        .shadow(color: tokens.shadow, radius: 10, x: 0, y: 6)
        .padding(.top, 12)
    }

    private func normalizedDragRect(start: CGPoint?, end: CGPoint?, in size: CGSize) -> CGRect {
        guard let start, let end else { return .zero }
        let minX = max(0, min(size.width, min(start.x, end.x)))
        let maxX = max(0, min(size.width, max(start.x, end.x)))
        let minY = max(0, min(size.height, min(start.y, end.y)))
        let maxY = max(0, min(size.height, max(start.y, end.y)))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func copyPNGToPasteboard(_ pngData: Data) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        if let image = NSImage(data: pngData) {
            pasteboard.writeObjects([image])
        }
    }
}

private struct RegionSnapshotTrigger: Equatable {
    let id = UUID()
    let rect: CGRect
    let fallbackNormalizedRect: NormalizedPDFRect
}

private struct RegionSnapshotBridgeView: NSViewRepresentable {
    let trigger: RegionSnapshotTrigger?
    let prefersWebView: Bool
    let targetScopeID: String
    let onCaptured: (Data?, NormalizedPDFRect) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = FlippedBridgeView(frame: .zero)
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let trigger, context.coordinator.lastTriggerID != trigger.id else {
            return
        }
        context.coordinator.lastTriggerID = trigger.id
        DispatchQueue.main.async {
            captureFromSiblingPDFView(
                bridgeView: nsView,
                trigger: trigger,
                prefersWebView: prefersWebView,
                targetScopeID: targetScopeID,
                onCaptured: onCaptured
            )
        }
    }

    private func captureFromSiblingPDFView(
        bridgeView: NSView,
        trigger: RegionSnapshotTrigger,
        prefersWebView: Bool,
        targetScopeID: String,
        onCaptured: @escaping (Data?, NormalizedPDFRect) -> Void
    ) {
        guard bridgeView.window != nil else {
            onCaptured(nil, trigger.fallbackNormalizedRect)
            return
        }
        let targetRectInWindow = bridgeView.convert(trigger.rect, to: nil)
        var searchRoot: NSView? = bridgeView.superview
        for _ in 0..<6 {
            guard let current = searchRoot else { break }
            if prefersWebView,
               let webView = findIntersectingDescendant(
                ofType: WKWebView.self,
                in: current,
                bridgeWindow: bridgeView.window,
                targetRectInWindow: targetRectInWindow,
                requiredScopeID: targetScopeID
               ) {
                let rectInTarget = webView.convert(trigger.rect, from: bridgeView).standardized.intersection(webView.bounds)
                guard !rectInTarget.isEmpty else {
                    onCaptured(nil, trigger.fallbackNormalizedRect)
                    return
                }
                let config = WKSnapshotConfiguration()
                config.rect = rectInTarget
                webView.takeSnapshot(with: config) { image, _ in
                    let png = image.flatMap { img -> Data? in
                        guard let tiff = img.tiffRepresentation,
                              let rep = NSBitmapImageRep(data: tiff) else { return nil }
                        return rep.representation(using: .png, properties: [:])
                    }
                    DispatchQueue.main.async {
                        onCaptured(png, trigger.fallbackNormalizedRect)
                    }
                }
                return
            }
            if !prefersWebView,
               let pdfView = findIntersectingDescendant(
                ofType: PDFView.self,
                in: current,
                bridgeWindow: bridgeView.window,
                targetRectInWindow: targetRectInWindow,
                requiredScopeID: targetScopeID
               ) {
                let rectInPDF = pdfView.convert(trigger.rect, from: bridgeView).standardized
                let clamped = rectInPDF.intersection(pdfView.bounds)
                if !clamped.isEmpty,
                   let bitmap = pdfView.bitmapImageRepForCachingDisplay(in: clamped) {
                    pdfView.cacheDisplay(in: clamped, to: bitmap)
                    let png = bitmap.representation(using: .png, properties: [:])
                    onCaptured(png, trigger.fallbackNormalizedRect)
                    return
                }
            }
            searchRoot = current.superview
        }
        onCaptured(nil, trigger.fallbackNormalizedRect)
    }

    private func findIntersectingDescendant<T: NSView>(
        ofType type: T.Type,
        in view: NSView,
        bridgeWindow: NSWindow?,
        targetRectInWindow: CGRect,
        requiredScopeID: String
    ) -> T? {
        guard !view.isHidden,
              view.alphaValue > 0.01,
              (view.layer?.opacity ?? 1) > 0.01 else {
            return nil
        }
        if let matched = view as? T,
           matched.accessibilityIdentifier() == requiredScopeID {
            if let bridgeWindow, matched.window !== bridgeWindow {
                return nil
            }
            if targetRectInWindow.isEmpty {
                return matched
            }
            let matchedRectInWindow = matched.convert(matched.bounds, to: nil)
            let overlap = matchedRectInWindow.intersection(targetRectInWindow)
            if overlap.width > 4 && overlap.height > 4 {
                return matched
            }
        }
        for subview in view.subviews {
            if let found = findIntersectingDescendant(
                ofType: type,
                in: subview,
                bridgeWindow: bridgeWindow,
                targetRectInWindow: targetRectInWindow,
                requiredScopeID: requiredScopeID
            ) {
                return found
            }
        }
        return nil
    }

    private final class FlippedBridgeView: NSView {
        override var isFlipped: Bool { true }
    }

    final class Coordinator {
        var lastTriggerID: UUID?
    }
}

private struct AttachmentImagePreview: View {
    let documentURL: URL
    let tokens: ThemeTokens
    @State private var image: NSImage?
    @State private var didFailLoading = false

    var body: some View {
        Group {
            if let image {
                GeometryReader { geometry in
                    ScrollView([.horizontal, .vertical], showsIndicators: false) {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(
                                width: max(geometry.size.width, 1),
                                height: max(geometry.size.height, 1)
                            )
                    }
                    .background(tokens.backgroundSecondary.opacity(0.30))
                }
            } else if didFailLoading {
                VStack(spacing: 10) {
                    Image(systemName: "photo")
                        .font(.system(size: 36, weight: .regular))
                    Text("无法预览这张图片。")
                        .font(.headline)
                }
                .foregroundStyle(tokens.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: documentURL) {
            image = NSImage(contentsOf: documentURL)
            didFailLoading = image == nil
        }
    }
}

private struct UnsupportedAttachmentPreview: View {
    let documentURL: URL
    let attachment: Attachment?
    let tokens: ThemeTokens

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc")
                .font(.system(size: 38, weight: .regular))
                .foregroundStyle(tokens.textSecondary)
            Text("暂不支持在客户端预览此类型。")
                .font(.headline)
                .foregroundStyle(tokens.textPrimary)
            if let attachment {
                Text(attachment.fileName)
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Button {
                NSWorkspace.shared.open(documentURL)
            } label: {
                Label("用系统默认方式打开", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tokens.backgroundSecondary.opacity(0.30))
    }
}

// MARK: - 翻译浮层操作按钮

/// 翻译浮层里的单个操作按钮：带填充、描边与 hover 反馈的小圆角按钮，
/// 让用户一眼看出这是可点击的操作而不是普通文字/图标。
private struct TranslationActionButton<Content: View>: View {
    private let tokens: ThemeTokens
    private let label: String
    private let isEnabled: Bool
    private let foreground: Color?
    private let action: () -> Void
    private let content: Content

    @State private var isHovering = false

    init(
        tokens: ThemeTokens,
        label: String,
        isEnabled: Bool = true,
        foreground: Color? = nil,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.tokens = tokens
        self.label = label
        self.isEnabled = isEnabled
        self.foreground = foreground
        self.action = action
        self.content = content()
    }

    var body: some View {
        Button(action: action) {
            content
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(foreground ?? tokens.textPrimary)
                .frame(height: 22)
                .padding(.horizontal, 8)
                .background(
                    tokens.backgroundSecondary.opacity(0.62),
                    in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                        .strokeBorder(isHovering ? tokens.borderDefault : tokens.borderSubtle, lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
        .onHover { isHovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - 受最大高度约束的滚动容器

/// 内容不足时按内容高度收缩、超出时可滚动的容器。
/// 直接给 ScrollView 套 `frame(maxHeight:)` 会让短内容也占满最大高度，
/// 因此这里测量内容高度后再决定实际高度。
private struct CappedScrollView<Content: View>: View {
    private let maxHeight: CGFloat
    private let content: Content

    @State private var measuredHeight: CGFloat = 0

    init(maxHeight: CGFloat, @ViewBuilder content: () -> Content) {
        self.maxHeight = maxHeight
        self.content = content()
    }

    var body: some View {
        PaperScrollView {
            content
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: CappedScrollHeightKey.self,
                            value: proxy.size.height
                        )
                    }
                }
        }
        .frame(maxHeight: maxHeight)
        // 测量完成前保持最大高度（避免首帧塌缩），测量后按内容高度收缩
        .frame(height: measuredHeight > 0 ? min(measuredHeight, maxHeight) : nil)
        .onPreferenceChange(CappedScrollHeightKey.self) { height in
            measuredHeight = height
        }
    }
}

private struct CappedScrollHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - 笔记行

/// 单条笔记行：双击标题内联重命名，删除按钮 hover 才显示并需二次确认。
private struct ReaderNoteRow: View {
    let note: PaperNote
    let tokens: ThemeTokens
    let isSelected: Bool
    let isLast: Bool
    let onOpen: () -> Void
    let onRename: (String) -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var isConfirmingDelete = false
    @State private var isEditingTitle = false
    @State private var draftTitle = ""
    @FocusState private var isTitleFieldFocused: Bool

    var body: some View {
        HStack(spacing: PaperSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                if isEditingTitle {
                    TextField("笔记标题", text: $draftTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, weight: .medium))
                        .focused($isTitleFieldFocused)
                        .onSubmit(saveEditedTitle)
                        .onExitCommand(perform: cancelEditingTitle)
                } else {
                    Text(note.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(1)
                        .help("双击重命名笔记")
                        .accessibilityLabel("打开笔记 \(note.title)")
                }

                Text(note.updatedAt.formatted(.dateTime.month().day().hour().minute()))
                    .font(.system(size: 11))
                    .foregroundStyle(tokens.textSecondary)
            }

            Spacer()

            if isEditingTitle {
                Button(action: saveEditedTitle) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(tokens.textPrimary)
                .disabled(trimmedDraftTitle.isEmpty)
                .help("保存笔记标题")
                .accessibilityLabel("保存笔记标题")

                Button(action: cancelEditingTitle) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(tokens.textSecondary)
                .help("取消重命名")
                .accessibilityLabel("取消重命名")
            } else {
                Button {
                    isConfirmingDelete = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(tokens.textSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(isHovering ? 1 : 0)
                .allowsHitTesting(isHovering)
                .help("删除笔记")
                .accessibilityLabel("删除笔记 \(note.title)")
            }
        }
        .padding(.horizontal, PaperSpacing.md)
        .padding(.vertical, PaperSpacing.sm)
        .background(isSelected ? tokens.accentSoft.opacity(colorScheme == .dark ? 0.22 : 0.32) : Color.clear)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        // 双击标题（即双击整行）进入内联重命名；两级手势挂在同一视图上，
        // 避免单击手势在双击首击时抢先触发导致行被切走。
        .onTapGesture(count: 2) {
            if !isEditingTitle {
                beginEditingTitle()
            }
        }
        .onTapGesture {
            if !isEditingTitle {
                onOpen()
            }
        }
        .destructiveConfirm(
            "删除笔记",
            message: "删除后笔记内容无法恢复。",
            isPresented: $isConfirmingDelete
        ) {
            onDelete()
        }
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle()
                    .fill(tokens.borderSubtle)
                    .frame(height: 0.5)
                    .padding(.leading, PaperSpacing.md)
            }
        }
    }

    private var trimmedDraftTitle: String {
        draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func beginEditingTitle() {
        draftTitle = note.title
        isEditingTitle = true
        DispatchQueue.main.async {
            isTitleFieldFocused = true
        }
    }

    private func saveEditedTitle() {
        guard !trimmedDraftTitle.isEmpty else {
            return
        }
        isEditingTitle = false
        isTitleFieldFocused = false
        if trimmedDraftTitle != note.title {
            onRename(trimmedDraftTitle)
        }
    }

    private func cancelEditingTitle() {
        draftTitle = note.title
        isEditingTitle = false
        isTitleFieldFocused = false
    }
}

/// 阅读器顶栏专用的紧凑型 28×28 图标按钮样式，保留单色液态玻璃质感同时避免过宽导致窄屏/全屏溢出。
struct ReaderToolbarIconButtonStyle: ButtonStyle {
    private let prominence: PaperButtonProminence

    init(_ prominence: PaperButtonProminence = .ghost) {
        self.prominence = prominence
    }

    func makeBody(configuration: Configuration) -> some View {
        ReaderToolbarIconButtonBody(configuration: configuration, prominence: prominence)
    }
}

private struct ReaderToolbarIconButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let prominence: PaperButtonProminence

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovering = false

    var body: some View {
        let tokens = ThemeTokens.forColorScheme(colorScheme)
        let shape = Capsule(style: .continuous)

        return configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(foreground(tokens: tokens))
            .frame(width: 28, height: 28)
            .background {
                switch prominence {
                case .primary:
                    shape.fill(tokens.accent)
                    shape.fill(tokens.accentForeground.opacity(configuration.isPressed ? 0.14 : (isHovering ? 0.07 : 0)))
                    LiquidGlassRimStroke(shape: shape, base: Color.black.opacity(0.10), highlightOpacity: 0.26)
                case .secondary:
                    if reduceTransparency {
                        shape.fill(tokens.backgroundSecondary)
                    } else {
                        shape.fill(.ultraThinMaterial)
                    }
                    shape.fill(tokens.accentSoft.opacity(configuration.isPressed ? 0.65 : (isHovering ? 0.48 : 0.32)))
                    LiquidGlassRimStroke(shape: shape, base: tokens.borderDefault)
                case .ghost:
                    shape.fill(tokens.accentSoft.opacity(configuration.isPressed ? 0.44 : (isHovering ? 0.26 : 0)))
                case .destructive:
                    shape.fill(tokens.dangerFill)
                    shape.fill(tokens.dangerForeground.opacity(configuration.isPressed ? 0.14 : (isHovering ? 0.08 : 0)))
                    LiquidGlassRimStroke(shape: shape, base: Color.black.opacity(0.14), highlightOpacity: 0.24)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.48)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .onHover { isHovering = $0 && isEnabled }
            .paperAnimation(PaperMotion.quick, value: configuration.isPressed)
            .paperAnimation(PaperMotion.quick, value: isHovering)
    }

    private func foreground(tokens: ThemeTokens) -> Color {
        switch prominence {
        case .primary:
            return tokens.accentForeground
        case .secondary:
            return tokens.textPrimary
        case .ghost:
            return tokens.textSecondary
        case .destructive:
            return tokens.dangerForeground
        }
    }
}
