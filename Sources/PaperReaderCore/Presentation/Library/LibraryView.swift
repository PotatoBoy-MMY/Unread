//
//  LibraryView.swift
//  PaperReaderCore
//
//  作用：展示可展开附件的紧凑论文列表（含行尾三选项阅读状态滑动按钮），以及可折叠、可调宽度的右侧信息栏。
//  运行：由 RootView 加载，通过 LibraryViewModel 管理论文选择、筛选与条目操作。
//  输入：LibraryViewModel、论文阅读回调及附属文件打开回调。
//  输出：处理论文选择与打开、阅读状态滑动切换、题录编辑、导入导出及附件管理。
//  注意事项：单击选择、双击阅读，展开箭头和行尾阅读状态滑动按钮均独立于行双击与拖拽操作；向文件夹拖动时传递论文 ID。
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @ObservedObject var viewModel: LibraryViewModel
    let onOpenPaper: (Paper) -> Void
    let onOpenMatch: (Paper, LibraryTextMatch) -> Void
    @FocusState private var searchFocused: Bool
    let onOpenAttachment: (Paper, Attachment) -> Void
    var onOpenProject: ((ResearchProject) -> Void)? = nil
    var onPaperDeleted: ((String) -> Void)? = nil
    var onAttachmentDeleted: ((Attachment) -> Void)? = nil
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var commandRelay = AppCommandRelay.shared
    @AppStorage("PaperReader.libraryInspectorVisible") private var isInspectorVisible = true
    @AppStorage("PaperReader.libraryInspectorWidth") private var inspectorWidth: Double = 320
    @State private var dropTargetPaperID: String?
    @State private var isLibraryDropTargeted = false
    @State private var isShowingIdentifierImportSheet = false
    @State private var identifierInput = ""
    @State private var identifierTask: Task<Void, Never>?
    @State private var identifierError: String?
    @State private var expandedPaperIDs: Set<String> = []
    @State private var renamingPaperID: String?
    @State private var inspectorDragStartWidth: Double?

    static func inspectorWidth(preferred: Double, available: CGFloat) -> CGFloat {
        // 为标题、累计时长和完整的三段阅读状态条留出空间。
        let maxWidth = max(260, min(460, available - PaperReadingStatusSliderGeometry.trackWidth - 184 - 80))
        return min(max(preferred, 260), maxWidth)
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        GeometryReader { geometry in
            let width = geometry.size.width
            VStack(alignment: .leading, spacing: 0) {
                toolbar(tokens: tokens, available: width)
                PaperDivider(tokens: tokens, strength: .standard)
                filterBar(tokens: tokens, available: width)
                PaperDivider(tokens: tokens, strength: .subtle)
                HStack(spacing: 0) {
                    paperList(tokens: tokens)
                        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)

                    if isInspectorVisible {
                        inspectorResizeHandle(tokens: tokens, available: width)
                            .zIndex(1)
                        inspector(tokens: tokens)
                            .frame(width: Self.inspectorWidth(preferred: inspectorWidth, available: width))
                    }
                }
                .paperAnimation(PaperMotion.standard, value: isInspectorVisible)
            }
        }
        .background(tokens.backgroundPrimary)
        .task {
            await viewModel.load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderFocusLibrarySearch)) { _ in
            searchFocused = true
        }
        .onChange(of: viewModel.filterCriteria) { _ in
            viewModel.scheduleFilterRefresh()
        }
        .onChange(of: viewModel.selectedPaperID) { paperID in
            if renamingPaperID != paperID {
                renamingPaperID = nil
            }
            Task { await viewModel.refreshSelectedPaperProjects() }
        }
        // 挂载时补取：解决「菜单命令先到、论文库页后挂载」的时序问题
        .task {
            if commandRelay.consumeImportPDF() {
                choosePDF()
            }
        }
        // 已挂载时即时响应：解决「论文库页已在、菜单命令后到」
        .onChange(of: commandRelay.pendingImportPDF) { isPending in
            guard isPending, commandRelay.consumeImportPDF() else {
                return
            }
            choosePDF()
        }
        .sheet(item: $viewModel.editingMetadataItem) { item in
            PaperMetadataEditorSheet(
                item: item,
                onSave: { title, authors, year, venue, doi, abstract, tags, status in
                    let saved = await viewModel.updateMetadata(
                        paperID: item.paper.id,
                        title: title,
                        authors: authors,
                        year: year,
                        venue: venue,
                        doi: doi,
                        abstract: abstract,
                        tags: tags,
                        readingStatus: status
                    )
                    if !saved {
                        let error = viewModel.errorMessage ?? "保存题录失败。"
                        viewModel.errorMessage = nil
                        throw AppError.validation(error)
                    }
                },
                onEnrich: { draft, query in
                    try await viewModel.previewMetadata(draft, query: query)
                }
            )
        }
        .sheet(isPresented: $isShowingIdentifierImportSheet) {
            identifierImportSheet(tokens: tokens)
                .onDisappear {
                    identifierTask?.cancel()
                    identifierTask = nil
                }
        }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderProjectsDidChange)) { _ in
            Task {
                await viewModel.refreshProjects()
                await viewModel.refreshSelectedPaperProjects()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .paperReaderLibraryDidChange)) { _ in
            Task {
                await viewModel.load()
            }
        }
        .paperErrorAlert("操作失败", message: viewModel.errorMessage ?? "", isPresented: errorBinding)
    }

    private func toolbar(tokens: ThemeTokens, available: CGFloat) -> some View {
        let compact = available < 700
        return HStack(spacing: compact ? 8 : 12) {
            Text("论文库")
                .font(.title2.weight(.semibold))
                .foregroundStyle(tokens.textPrimary)
                .fixedSize()

            if let progress = viewModel.importProgress {
                ProgressView().controlSize(.small)
                Text(progress).font(.caption.monospacedDigit()).foregroundStyle(tokens.textSecondary)
                    .lineLimit(1).truncationMode(.head).help(progress)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if let notice = viewModel.statusNoticeMessage {
                Text(notice)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tokens.success)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(notice)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(tokens.success.opacity(0.12), in: Capsule(style: .continuous))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if viewModel.statusNoticeMessage == nil && viewModel.importProgress == nil {
                Spacer(minLength: 0)
            }

            PaperMenuButton(
                tokens: tokens,
                title: compact ? "导出" : "导出文献",
                systemImage: "square.and.arrow.up",
                prominence: .secondary,
                size: .regular
            ) {
                Button("导出 BibTeX (.bib)...") {
                    exportBibTeXWithPanel()
                }
                Button("导出 Obsidian Markdown 目录...") {
                    exportObsidianWithPanel()
                }
            }
            .help("导出论文库文献")

            Button {
                identifierInput = ""
                identifierError = nil
                isShowingIdentifierImportSheet = true
            } label: {
                Label(compact ? "DOI / arXiv" : "DOI / arXiv 导入", systemImage: "link.badge.plus")
            }
            .buttonStyle(PaperGlassButtonStyle(.secondary))
            .fixedSize()
            .help("通过 DOI 或 arXiv 导入")
            .accessibilityLabel("通过 DOI 或 arXiv 导入")

            Button {
                choosePDF()
            } label: {
                Label("导入 PDF", systemImage: "plus")
            }
            .buttonStyle(PaperGlassButtonStyle(.primary))
            .fixedSize()

            Button {
                isInspectorVisible.toggle()
            } label: {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(isInspectorVisible ? tokens.accent : tokens.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(
                        isInspectorVisible ? tokens.accentSoft.opacity(0.45) : .clear,
                        in: RoundedRectangle(cornerRadius: PaperRadius.sm)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isInspectorVisible ? "收起右侧信息栏" : "展开右侧信息栏")
            .accessibilityLabel(isInspectorVisible ? "收起右侧信息栏" : "展开右侧信息栏")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(tokens.backgroundPrimary)
    }

    private func filterBar(tokens: ThemeTokens, available: CGFloat) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(tokens.textTertiary)
                TextField(available < 700 ? "搜索论文" : "搜索标题、作者、期刊、DOI 或标签…", text: $viewModel.filterCriteria.searchQuery)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onExitCommand {
                        if viewModel.filterCriteria.searchQuery.isEmpty { searchFocused = false }
                        else { viewModel.filterCriteria.searchQuery = "" }
                    }
                    .onSubmit {
                        Task {
                            if let item = await viewModel.submittedSearchItem() {
                                openResult(item.paper)
                            }
                        }
                    }
                if !viewModel.filterCriteria.searchQuery.isEmpty {
                    Button {
                        viewModel.filterCriteria.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(tokens.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tokens.backgroundElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                    .strokeBorder(tokens.borderSubtle, lineWidth: 1)
            }

            Toggle("搜正文", isOn: $viewModel.filterCriteria.includeFullTextSearch)
                .toggleStyle(.checkbox)
                .font(.caption)
                .help("在已索引的正文和附属文件中查找")

            PaperMenuButton(
                tokens: tokens,
                title: viewModel.filterCriteria.readingStatusFilter?.displayName ?? "阅读状态",
                systemImage: viewModel.filterCriteria.readingStatusFilter?.systemImage ?? "line.3.horizontal.decrease.circle",
                prominence: viewModel.filterCriteria.readingStatusFilter == nil ? .secondary : .primary,
                size: .small
            ) {
                Button {
                    viewModel.filterCriteria.readingStatusFilter = nil
                } label: {
                    if viewModel.filterCriteria.readingStatusFilter == nil {
                        Label("全部状态", systemImage: "checkmark")
                    } else {
                        Text("全部状态")
                    }
                }
                Divider()
                ForEach(PaperReadingStatus.allCases, id: \.self) { status in
                    Button {
                        viewModel.filterCriteria.readingStatusFilter = status
                    } label: {
                        if viewModel.filterCriteria.readingStatusFilter == status {
                            Label(status.displayName, systemImage: "checkmark")
                        } else {
                            Label(status.displayName, systemImage: status.systemImage)
                        }
                    }
                }
            }
            .help("按阅读状态筛选")

            if viewModel.showsTagFilter {
                PaperMenuButton(
                    tokens: tokens,
                    title: viewModel.filterCriteria.selectedTag ?? "标签筛选",
                    systemImage: "tag",
                    prominence: viewModel.filterCriteria.selectedTag == nil ? .secondary : .primary,
                    size: .small,
                    maxLabelWidth: min(140, max(65, available - 545))
                ) {
                    Button {
                        viewModel.filterCriteria.selectedTag = nil
                    } label: {
                        if viewModel.filterCriteria.selectedTag == nil {
                            Label("全部标签", systemImage: "checkmark")
                        } else {
                            Text("全部标签")
                        }
                    }
                    Divider()
                    ForEach(viewModel.availableTags, id: \.self) { tag in
                        Button {
                            viewModel.filterCriteria.selectedTag = tag
                        } label: {
                            if viewModel.filterCriteria.selectedTag == tag {
                                Label(tag, systemImage: "checkmark")
                            } else {
                                Text(tag)
                            }
                        }
                    }
                }
                .help(viewModel.filterCriteria.selectedTag ?? "按标签筛选")
            }

            PaperMenuButton(
                tokens: tokens,
                title: viewModel.filterCriteria.sortOrder.displayName,
                systemImage: "arrow.up.arrow.down",
                prominence: .secondary,
                size: .small
            ) {
                ForEach(LibrarySortOrder.allCases, id: \.self) { order in
                    Button {
                        viewModel.filterCriteria.sortOrder = order
                    } label: {
                        if viewModel.filterCriteria.sortOrder == order {
                            Label(order.displayName, systemImage: "checkmark")
                        } else {
                            Text(order.displayName)
                        }
                    }
                }
            }
            .help("调整论文排序方式")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(tokens.backgroundPrimary)
    }

    private func paperList(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: PaperSpacing.sm) {
                Text("标题")
                    .padding(.leading, 54)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text("阅读状态")
                    .frame(width: PaperReadingStatusSliderGeometry.trackWidth, alignment: .center)
                    .padding(.trailing, PaperSpacing.md)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(tokens.textSecondary)
            .frame(height: 28)
            .background(tokens.backgroundSecondary)
            .accessibilityAddTraits(.isHeader)
            PaperDivider(tokens: tokens)
            listContent(tokens: tokens)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay {
            if isLibraryDropTargeted && dropTargetPaperID == nil {
                RoundedRectangle(cornerRadius: PaperRadius.md)
                    .strokeBorder(tokens.accent, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .background(tokens.accentSoft.opacity(0.18))
                    .padding(PaperSpacing.sm)
                    .overlay {
                        Text(viewModel.selectedFolderID == nil ? "松开以导入 PDF 到论文库" : "松开以导入 PDF 到当前文件夹")
                            .font(.headline)
                            .foregroundStyle(tokens.accent)
                    }
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isLibraryDropTargeted) { providers in
            importDroppedPDFsToLibrary(providers)
        }
    }

    @ViewBuilder
    private func listContent(tokens: ThemeTokens) -> some View {
        if viewModel.isLoading && viewModel.items.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.listLoadFailed {
            PaperEmptyState(tokens: tokens, systemImage: "exclamationmark.triangle", title: "论文列表加载失败", message: nil) {
                Button("重新加载") { Task { await viewModel.load() } }
                    .buttonStyle(PaperGlassButtonStyle(.secondary))
            }
        } else if viewModel.allItems.isEmpty {
            PaperEmptyState(
                tokens: tokens,
                systemImage: "doc.richtext",
                title: "还没有论文",
                message: nil
            ) {
                Button {
                    choosePDF()
                } label: {
                    Label("导入 PDF", systemImage: "plus")
                }
                .buttonStyle(PaperGlassButtonStyle(.primary))
            }
        } else if viewModel.items.isEmpty {
            PaperEmptyState(
                tokens: tokens,
                systemImage: "magnifyingglass",
                title: "没有匹配的论文",
                message: nil
            ) {
                Button("清除筛选") {
                    viewModel.clearFilters()
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))
            }
        } else {
            PaperScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(viewModel.items) { item in
                        VStack(spacing: 0) {
                            paperRow(for: item, tokens: tokens)
                            if expandedPaperIDs.contains(item.id) {
                                attachmentRows(for: item, tokens: tokens)
                            }
                        }
                    }
                }
            }
        }
    }

    private func paperRow(for item: PaperLibraryItem, tokens: ThemeTokens) -> some View {
        PaperRowView(
            item: item,
            tokens: tokens,
            isSelected: viewModel.selectedPaperID == item.id,
            isExpanded: expandedPaperIDs.contains(item.id),
            isDropTargeted: dropTargetPaperID == item.id,
            isEditingTitle: renamingPaperID == item.id,
            isEnriching: viewModel.enrichingPaperIDs.contains(item.id),
            onToggleExpanded: { toggleExpanded(item.id) },
            onSelect: { viewModel.selectPaper(item.id) },
            onOpenPaper: { openResult(item.paper) },
            onShowInspector: {
                viewModel.selectPaper(item.id)
                isInspectorVisible = true
            },
            onEditMetadata: { viewModel.editingMetadataItem = item },
            onEnrichMetadata: { enrichMetadata(for: item.id) },
            onCopyCitation: { copyCitation($0, for: item.paper) },
            onSetReadingStatus: { setReadingStatus($0, for: item.id) },
            onBeginRenaming: {
                viewModel.selectPaper(item.id)
                renamingPaperID = item.id
            },
            onRenamePaper: { newTitle in
                renamingPaperID = nil
                if newTitle != item.paper.title {
                    Task { await viewModel.renamePaper(item.id, newTitle: newTitle) }
                }
            },
            onCancelRenaming: { renamingPaperID = nil },
            onAddAttachments: { chooseSupplementaryFiles(for: item.id) },
            availableProjects: viewModel.availableProjects,
            onAddToProject: { project in
                Task { await viewModel.addPaper(item.id, toProject: project) }
            },
            onRemoveFromCurrentFolder: viewModel.selectedFolderID == nil ? nil : { removePaperFromCurrentFolder(item.id) },
            onDeletePaper: { deletePaper(item.id) }
        )
        .onDrop(
            of: [UTType.fileURL.identifier],
            isTargeted: Binding(
                get: { dropTargetPaperID == item.id },
                set: { isTargeted in
                    if isTargeted {
                        dropTargetPaperID = item.id
                    } else if dropTargetPaperID == item.id {
                        dropTargetPaperID = nil
                    }
                }
            )
        ) { providers in
            importDroppedFiles(providers, paperID: item.id)
        }
    }

    private func attachmentRows(for item: PaperLibraryItem, tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            if let mainFile = item.paperAttachment {
                LibraryAttachmentRow(
                    attachment: mainFile,
                    tokens: tokens,
                    label: "主文件",
                    onOpen: { onOpenPaper(item.paper) }
                )
            }
            ForEach(item.supplementaryAttachments) { attachment in
                LibraryAttachmentRow(
                    attachment: attachment,
                    tokens: tokens,
                    onOpen: { onOpenAttachment(item.paper, attachment) },
                    onDelete: { deleteAttachment(attachment) }
                )
            }
            if item.paperAttachment == nil && item.supplementaryAttachments.isEmpty {
                Text("暂无文件")
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 28)
            }
        }
        .padding(.leading, 30)
        .padding(.trailing, PaperSpacing.md)
        .background(tokens.backgroundSecondary.opacity(0.65))
        .overlay(alignment: .bottom) {
            PaperDivider(tokens: tokens).allowsHitTesting(false)
        }
    }

    private func openResult(_ paper: Paper) {
        if let match = viewModel.searchMatches[paper.id] {
            onOpenMatch(paper, match)
        } else {
            onOpenPaper(paper)
        }
    }

    private func inspector(tokens: ThemeTokens) -> some View {
        let item = viewModel.selectedItem
        return PaperInspectorView(
            item: item,
            tokens: tokens,
            fullTextSnippet: item.flatMap { viewModel.searchMatches[$0.id]?.snippet },
            onOpenMatch: openResult,
            isEnriching: item.map { viewModel.enrichingPaperIDs.contains($0.id) } ?? false,
            onClose: { isInspectorVisible = false },
            onOpenPaper: onOpenPaper,
            onEditMetadata: { viewModel.editingMetadataItem = $0 },
            onEnrichMetadata: { enrichMetadata(for: $0) },
            onCopyCitation: { copyCitation($0, for: $1) },
            onCopyDOI: { copyToPasteboard($0, notice: "已复制 DOI") },
            onDeletePaper: { deletePaper($0) },
            onSetReadingStatus: { setReadingStatus($0, for: $1) },
            onAddAttachments: { chooseSupplementaryFiles(for: $0) },
            onOpenAttachment: onOpenAttachment,
            onDeleteAttachment: { deleteAttachment($0) },
            projects: viewModel.selectedPaperProjects,
            availableProjects: viewModel.availableProjects,
            onOpenProject: onOpenProject,
            onAddToProject: { project, paperID in
                Task { await viewModel.addPaper(paperID, toProject: project) }
            }
        )
        .id(item?.id)
    }

    private func inspectorResizeHandle(tokens: ThemeTokens, available: CGFloat) -> some View {
        PaperHorizontalResizeHandle(
            tokens: tokens,
            layoutWidth: 1,
            hitWidth: 10,
            helpText: "拖动调整信息栏宽度",
            accessibilityLabel: "调整信息栏宽度",
            onDragBegan: {
                inspectorDragStartWidth = Self.inspectorWidth(preferred: inspectorWidth, available: available)
            },
            onDragChanged: { deltaX in
                let startWidth = inspectorDragStartWidth ?? Self.inspectorWidth(preferred: inspectorWidth, available: available)
                inspectorDragStartWidth = startWidth
                let width = startWidth - Double(deltaX)
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    inspectorWidth = Self.inspectorWidth(preferred: width, available: available)
                }
            },
            onDragEnded: {
                inspectorDragStartWidth = nil
            }
        )
    }

    private func enrichMetadata(for paperID: String) {
        Task { _ = await viewModel.enrichMetadata(paperID: paperID) }
    }

    private func setReadingStatus(_ status: PaperReadingStatus, for paperID: String) {
        Task { await viewModel.setReadingStatus(paperID: paperID, status: status) }
    }

    private func copyCitation(_ format: CitationFormat, for paper: Paper) {
        copyToPasteboard(CitationFormatter.format(paper, format: format), notice: "已复制 \(format.displayName) 引用")
    }

    private func copyToPasteboard(_ text: String, notice: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(text, forType: .string) {
            viewModel.showStatusNotice(notice)
        }
    }

    private func deletePaper(_ paperID: String) {
        Task {
            if await viewModel.deletePaper(paperID) {
                onPaperDeleted?(paperID)
            }
        }
    }

    private func removePaperFromCurrentFolder(_ paperID: String) {
        Task {
            await viewModel.removePaperFromCurrentFolder(paperID)
        }
    }

    private func deleteAttachment(_ attachment: Attachment) {
        Task {
            if await viewModel.deleteSupplementaryAttachment(attachment) {
                onAttachmentDeleted?(attachment)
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

    private func choosePDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK {
            let urls = panel.urls
            let folderID = viewModel.selectedFolderID
            Task {
                await viewModel.importPDFs(from: urls, targetFolderID: folderID)
            }
        }
    }

    private func toggleExpanded(_ paperID: String) {
        if expandedPaperIDs.contains(paperID) {
            expandedPaperIDs.remove(paperID)
        } else {
            expandedPaperIDs.insert(paperID)
        }
    }

    private func chooseSupplementaryFiles(for paperID: String) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK {
            let urls = panel.urls
            Task {
                await viewModel.importSupplementaryAttachments(for: paperID, urls: urls)
            }
        }
    }

    private func importDroppedPDFsToLibrary(_ providers: [NSItemProvider]) -> Bool {
        let folderID = viewModel.selectedFolderID
        DroppedFileURLLoader.loadFileURLs(from: providers) { urls in
            let pdfURLs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
            guard !pdfURLs.isEmpty else { return }
            Task {
                await viewModel.importPDFs(from: pdfURLs, targetFolderID: folderID)
            }
        }
        return true
    }

    private func exportBibTeXWithPanel() {
        let panel = NSSavePanel()
        panel.title = "导出 BibTeX 文献库"
        panel.nameFieldStringValue = "library.bib"
        panel.allowedContentTypes = [UTType(filenameExtension: "bib") ?? .plainText]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.exportBibTeX(to: url)
        }
    }

    private func exportObsidianWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "选择 Obsidian 笔记导出目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task { await viewModel.exportObsidianVault(to: url) }
        }
    }

    private func identifierImportSheet(tokens: ThemeTokens) -> some View {
        let submitAction: () -> Void = {
            guard identifierTask == nil, !viewModel.isImportingIdentifier,
                  !identifierInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            let input = identifierInput
            let folderID = viewModel.selectedFolderID
            identifierError = nil
            identifierTask = Task {
                guard !Task.isCancelled else { return }
                let saved = await viewModel.importFromIdentifier(input, targetFolderID: folderID)
                guard !Task.isCancelled else { return }
                identifierTask = nil
                if saved {
                    isShowingIdentifierImportSheet = false
                } else {
                    identifierError = viewModel.errorMessage ?? "未能导入这篇论文。"
                    viewModel.errorMessage = nil
                }
            }
        }

        return VStack(alignment: .leading, spacing: PaperSpacing.lg) {
            HStack(spacing: PaperSpacing.md) {
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tokens.textPrimary)
                    .frame(width: 34, height: 34)
                    .background(tokens.accentSoft.opacity(0.48), in: Circle())
                    .overlay {
                        LiquidGlassRimStroke(shape: Circle(), base: tokens.borderDefault)
                    }
                    .accessibilityHidden(true)

                Text("从链接 / arXiv / DOI 导入论文")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)

                Spacer()
            }

            PaperTextFieldSurface(tokens: tokens) {
                PaperPasteableTextField(
                    "PDF URL / arXiv ID / DOI",
                    text: $identifierInput,
                    autoFocus: true,
                    onSubmit: submitAction
                )
            }
            .disabled(identifierTask != nil)

            if let identifierError {
                Text(identifierError)
                    .font(.callout)
                    .foregroundStyle(tokens.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: PaperSpacing.sm) {
                Spacer()
                Button("取消") {
                    identifierTask?.cancel()
                    isShowingIdentifierImportSheet = false
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary))
                .keyboardShortcut(.cancelAction)

                Button {
                    submitAction()
                } label: {
                    if viewModel.isImportingIdentifier {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("下载并导入")
                    }
                }
                .buttonStyle(PaperGlassButtonStyle(.primary))
                .disabled(viewModel.isImportingIdentifier || identifierInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(tokens.backgroundPrimary)
    }

    private func importDroppedFiles(_ providers: [NSItemProvider], paperID: String) -> Bool {
        DroppedFileURLLoader.loadFileURLs(from: providers) { urls in
            guard !urls.isEmpty else {
                return
            }
            Task {
                await viewModel.importSupplementaryAttachments(for: paperID, urls: urls)
            }
        }
        return true
    }
}

enum DroppedFileURLLoader {
    static func loadFileURLs(
        from providers: [NSItemProvider],
        completion: @escaping @MainActor @Sendable ([URL]) -> Void
    ) {
        let group = DispatchGroup()
        let collector = DroppedURLCollector()

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }

                let url: URL?
                if let loadedURL = item as? URL {
                    url = loadedURL
                } else if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = nil
                }

                if let url {
                    collector.append(url)
                }
            }
        }

        group.notify(queue: .main) {
            Task { @MainActor in
                completion(collector.urls)
            }
        }
    }
}

private final class DroppedURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []

    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ url: URL) {
        lock.lock()
        storage.append(url)
        lock.unlock()
    }
}

private struct PaperRowView: View {
    let item: PaperLibraryItem
    let tokens: ThemeTokens
    let isSelected: Bool
    let isExpanded: Bool
    let isDropTargeted: Bool
    let isEditingTitle: Bool
    let isEnriching: Bool
    let onToggleExpanded: () -> Void
    let onSelect: () -> Void
    let onOpenPaper: () -> Void
    let onShowInspector: () -> Void
    let onEditMetadata: () -> Void
    let onEnrichMetadata: () -> Void
    let onCopyCitation: (CitationFormat) -> Void
    let onSetReadingStatus: (PaperReadingStatus) -> Void
    let onBeginRenaming: () -> Void
    let onRenamePaper: (String) -> Void
    let onCancelRenaming: () -> Void
    let onAddAttachments: () -> Void
    let availableProjects: [ResearchProject]
    let onAddToProject: (ResearchProject) -> Void
    let onRemoveFromCurrentFolder: (() -> Void)?
    let onDeletePaper: () -> Void

    @State private var isShowingDeleteConfirmation = false

    var body: some View {
        HStack(spacing: PaperSpacing.xs) {
            Button(action: onToggleExpanded) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(tokens.textSecondary)
                    .frame(width: 20, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "收起文件" : "展开文件")
            .accessibilityLabel(isExpanded ? "收起文件" : "展开文件")

            if isEditingTitle {
                paperIcon
                PaperTitleEditor(title: item.paper.title, onSave: onRenamePaper, onCancel: onCancelRenaming)
                enrichmentIndicator
            } else {
                titleTarget
                PaperReadingTimeLabel(paper: item.paper, tokens: tokens)
                    .fixedSize()
                PaperReadingStatusSlider(
                    status: item.paper.readingStatus,
                    tokens: tokens,
                    onSelect: onSetReadingStatus
                )
                .padding(.leading, PaperSpacing.xs)
            }
        }
        .padding(.horizontal, PaperSpacing.md)
        .frame(height: 32)
        .background(isSelected || isDropTargeted ? tokens.accentSoft.opacity(0.65) : .clear)
        .overlay(alignment: .bottom) {
            PaperDivider(tokens: tokens).allowsHitTesting(false)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: PaperRadius.sm)
                    .strokeBorder(tokens.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("打开", action: onOpenPaper)
            Button("查看右侧信息", action: onShowInspector)
            Button("编辑题录与摘要", action: onEditMetadata)
            Button("联网补全题录", action: onEnrichMetadata)
                .disabled(isEnriching)
            Menu("复制引用") {
                ForEach(CitationFormat.allCases, id: \.self) { format in
                    Button(format.displayName) { onCopyCitation(format) }
                }
            }
            Menu("阅读状态") {
                ForEach(PaperReadingStatus.allCases, id: \.self) { status in
                    Button(status.displayName) { onSetReadingStatus(status) }
                }
            }
            Button("重命名", action: onBeginRenaming)
                .disabled(isEditingTitle)
            Button("添加附属文件", action: onAddAttachments)
            if !availableProjects.isEmpty {
                Menu("添加到项目") {
                    ForEach(availableProjects) { project in
                        Button(project.name) { onAddToProject(project) }
                    }
                }
            }
            if let onRemoveFromCurrentFolder {
                Divider()
                Button("从当前文件夹移除", action: onRemoveFromCurrentFolder)
            }
            Divider()
            Button("删除", role: .destructive) {
                isShowingDeleteConfirmation = true
            }
        }
        .destructiveConfirm(
            "确定要删除「\(item.paper.title)」吗？",
            message: "此操作将删除论文及其所有附件文件，且不可撤销。",
            isPresented: $isShowingDeleteConfirmation,
            onConfirm: onDeletePaper
        )
    }

    private var paperIcon: some View {
        Image(systemName: "doc.text")
            .font(.system(size: 12))
            .foregroundStyle(tokens.textSecondary)
            .frame(width: 14)
            .accessibilityHidden(true)
    }

    private var titleTarget: some View {
        HStack(spacing: PaperSpacing.xs) {
            paperIcon
            Text(item.paper.title)
                .font(.subheadline)
                .foregroundStyle(tokens.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(item.paper.title)
                .frame(maxWidth: .infinity, alignment: .leading)
            enrichmentIndicator
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onOpenPaper() }
        .simultaneousGesture(TapGesture(count: 1).onEnded { onSelect() })
        .onDrag {
            NSItemProvider(object: item.paper.id as NSString)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { onSelect() }
        .accessibilityAction(named: Text("打开")) { onOpenPaper() }
    }

    @ViewBuilder
    private var enrichmentIndicator: some View {
        if isEnriching {
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel("正在补全题录")
        }
    }
}

private struct PaperTitleEditor: View {
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var draftTitle: String
    @FocusState private var isTitleFieldFocused: Bool

    init(title: String, onSave: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        _draftTitle = State(initialValue: title)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var trimmedTitle: String {
        draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        HStack(spacing: PaperSpacing.xs) {
            TextField("条目名", text: $draftTitle)
                .textFieldStyle(.roundedBorder)
                .font(.subheadline)
                .focused($isTitleFieldFocused)
                .onSubmit(save)
                .onExitCommand(perform: onCancel)

            Button(action: save) {
                Label("保存条目名", systemImage: "checkmark")
                    .labelStyle(.iconOnly)
                    .frame(width: 20, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(trimmedTitle.isEmpty)
            .help("保存条目名")

            Button(action: onCancel) {
                Label("取消修改", systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .frame(width: 20, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("取消修改")
        }
        .controlSize(.small)
        .onAppear {
            DispatchQueue.main.async {
                isTitleFieldFocused = true
            }
        }
    }

    private func save() {
        guard !trimmedTitle.isEmpty else { return }
        onSave(trimmedTitle)
    }
}

struct LibraryAttachmentRow: View {
    let attachment: Attachment
    let tokens: ThemeTokens
    var label: String?
    var actionTitle: String?
    let onOpen: () -> Void
    var onDelete: (() -> Void)?

    @State private var isShowingDeleteConfirmation = false

    var body: some View {
        HStack(spacing: PaperSpacing.xs) {
            Button(action: onOpen) {
                HStack(spacing: PaperSpacing.sm) {
                    Image(systemName: systemImage)
                        .foregroundStyle(tokens.textSecondary)
                        .frame(width: 16)

                    Text(attachment.fileName)
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let label {
                        Text(label)
                            .foregroundStyle(tokens.textSecondary)
                            .fixedSize()
                    }

                    Text(ByteCountFormatter.string(fromByteCount: attachment.fileSize, countStyle: .file))
                        .monospacedDigit()
                        .foregroundStyle(tokens.textSecondary)
                        .fixedSize()

                    if let actionTitle {
                        Text(actionTitle)
                            .foregroundStyle(tokens.accent)
                            .fixedSize()
                    }
                }
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(attachment.fileName)
            .accessibilityLabel("\(actionTitle ?? "打开") \(attachment.fileName)")

            if let onDelete {
                Button {
                    isShowingDeleteConfirmation = true
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(tokens.textSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("删除附属文件")
                .accessibilityLabel("删除附属文件 \(attachment.fileName)")
                .destructiveConfirm(
                    "确定要删除「\(attachment.fileName)」吗？",
                    message: "此操作将删除这个附属文件，且不可撤销。",
                    isPresented: $isShowingDeleteConfirmation,
                    onConfirm: onDelete
                )
            }
        }
        .font(.caption)
        .frame(height: 28)
    }

    private var systemImage: String {
        switch attachment.previewKind {
        case .pdf: return "doc.richtext"
        case .image: return "photo"
        case .text: return "doc.text"
        case .unsupported: return "doc"
        }
    }
}
