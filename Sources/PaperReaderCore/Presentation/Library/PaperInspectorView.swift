//
//  PaperInspectorView.swift
//  PaperReaderCore
//
//  作用：在论文库右侧展示所选论文的题录、阅读进度、标签和附件。
//  运行：由 LibraryView 挂载，随当前选择刷新并可从栏头收起。
//  输入：所选 PaperLibraryItem、主题样式、检索片段、补全状态及操作回调。
//  输出：显示可选取的题录文本，并转发阅读、编辑、复制及删除等操作。
//  注意事项：作者和摘要按需展开，标签在 macOS 13 的布局协议中自动换行。
//

import SwiftUI

struct PaperInspectorView: View {
    let item: PaperLibraryItem?
    let tokens: ThemeTokens
    let fullTextSnippet: String?
    let isEnriching: Bool
    let onClose: () -> Void
    let onOpenPaper: (Paper) -> Void
    let onEditMetadata: (PaperLibraryItem) -> Void
    let onEnrichMetadata: (String) -> Void
    let onCopyCitation: (CitationFormat, Paper) -> Void
    let onCopyDOI: (String) -> Void
    let onDeletePaper: (String) -> Void
    let onSetReadingStatus: (PaperReadingStatus, String) -> Void
    let onAddAttachments: (String) -> Void
    let onOpenAttachment: (Paper, Attachment) -> Void
    let onDeleteAttachment: (Attachment) -> Void
    var projects: [ResearchProject] = []
    var availableProjects: [ResearchProject] = []
    var onOpenProject: ((ResearchProject) -> Void)? = nil
    var onAddToProject: ((ResearchProject, String) -> Void)? = nil

    @State private var showsAllAuthors = false
    @State private var showsFullAbstract = false
    @State private var isShowingDeleteConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            header
            PaperDivider(tokens: tokens)
            if let item {
                PaperScrollView {
                    VStack(alignment: .leading, spacing: PaperSpacing.md) {
                        Text(item.paper.title)
                            .font(.headline)
                            .foregroundStyle(tokens.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)

                        quickActions(for: item)
                        readingSection(for: item)
                        if let fullTextSnippet {
                            section("正文检索命中") {
                                Text(fullTextSnippet)
                                    .font(.caption)
                                    .foregroundStyle(tokens.textSecondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(PaperSpacing.sm)
                                    .background(tokens.accentSoft.opacity(0.30), in: RoundedRectangle(cornerRadius: PaperRadius.sm))
                            }
                        }
                        metadataSection(for: item.paper)
                        if onOpenProject != nil || onAddToProject != nil {
                            projectsSection(for: item)
                        }
                        tagsSection(for: item)
                        filesSection(for: item)
                    }
                    .padding(PaperSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                emptyState
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(tokens.backgroundElevated)
        .onChange(of: item?.id) { _ in
            showsAllAuthors = false
            showsFullAbstract = false
        }
    }

    private var header: some View {
        HStack(spacing: PaperSpacing.sm) {
            Text("信息")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tokens.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            iconButton("收起右侧信息栏", systemImage: "sidebar.right", action: onClose)
        }
        .padding(.horizontal, PaperSpacing.md)
        .frame(height: 28)
        .background(tokens.backgroundSecondary)
    }

    private var emptyState: some View {
        VStack(spacing: PaperSpacing.sm) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.title2)
                .foregroundStyle(tokens.textTertiary)
                .accessibilityHidden(true)
            Text("未选择论文")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tokens.textPrimary)
        }
        .padding(PaperSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func quickActions(for item: PaperLibraryItem) -> some View {
        HStack(spacing: PaperSpacing.xs) {
            Button("打开阅读") { onOpenPaper(item.paper) }
                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                .fixedSize()

            iconButton("编辑题录", systemImage: "pencil") { onEditMetadata(item) }

            if isEnriching {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 26, height: 24)
                    .help("正在补全题录")
                    .accessibilityLabel("正在补全题录")
            } else {
                iconButton("联网补全", systemImage: "sparkles") { onEnrichMetadata(item.id) }
            }

            Menu {
                ForEach(CitationFormat.allCases, id: \.self) { format in
                    Button(format.displayName) { onCopyCitation(format, item.paper) }
                }
            } label: {
                actionIcon("doc.on.doc")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("复制引用")
            .accessibilityLabel("复制引用")

            Spacer(minLength: 0)

            iconButton("删除论文", systemImage: "trash") {
                isShowingDeleteConfirmation = true
            }
            .destructiveConfirm(
                "确定要删除「\(item.paper.title)」吗？",
                message: "此操作将删除论文及其所有附件文件，且不可撤销。",
                isPresented: $isShowingDeleteConfirmation
            ) {
                onDeletePaper(item.id)
            }
        }
    }

    private func readingSection(for item: PaperLibraryItem) -> some View {
        section("阅读状态与进度") {
            readingStatusMenu(for: item.paper)
            if let state = item.readerState, let progress = state.progressFraction {
                ProgressView(value: progress)
                    .controlSize(.small)
                    .tint(tokens.accent)
                Text("第 \(state.currentPage + 1)/\(state.totalPages) 页 · \(Int((progress * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(tokens.textSecondary)
            }
            Grid(alignment: .topLeading, horizontalSpacing: PaperSpacing.sm, verticalSpacing: PaperSpacing.xs) {
                infoRow("最近阅读") {
                    selectableValue(item.paper.lastOpenedAt?.formatted(date: .abbreviated, time: .shortened) ?? "尚未阅读")
                }
                infoRow("添加时间") {
                    selectableValue(item.paper.createdAt.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
    }

    private func readingStatusMenu(for paper: Paper) -> some View {
        let status = paper.readingStatus
        return Menu {
            ForEach(PaperReadingStatus.allCases, id: \.self) { option in
                Button {
                    onSetReadingStatus(option, paper.id)
                } label: {
                    Label(option.displayName, systemImage: option.systemImage)
                }
            }
        } label: {
            HStack(spacing: PaperSpacing.xs) {
                Label(status.displayName, systemImage: status.systemImage)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(status == .finished ? tokens.success : tokens.textPrimary)
            .padding(.horizontal, PaperSpacing.sm)
            .padding(.vertical, PaperSpacing.xs)
            .background(tokens.accentSoft.opacity(0.42), in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("切换阅读状态")
        .accessibilityLabel("阅读状态")
        .accessibilityValue(status.displayName)
    }

    private func metadataSection(for paper: Paper) -> some View {
        section("题录信息") {
            Grid(alignment: .topLeading, horizontalSpacing: PaperSpacing.sm, verticalSpacing: PaperSpacing.sm) {
                infoRow("标题") { selectableValue(paper.title) }
                infoRow("作者") { authorsField(paper.authors) }
                infoRow("年份") { selectableValue(paper.year.map(String.init) ?? "—") }
                infoRow("期刊/会议") { selectableValue(paper.venue ?? "—") }
                infoRow("DOI") {
                    if let doi = paper.doi, !doi.isEmpty {
                        HStack(spacing: PaperSpacing.xs) {
                            selectableValue(doi)
                            iconButton("复制 DOI", systemImage: "doc.on.doc") { onCopyDOI(doi) }
                        }
                    } else {
                        selectableValue("—")
                    }
                }
                infoRow("摘要") { abstractField(paper.abstract) }
            }
        }
    }

    private func infoRow<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        GridRow(alignment: .top) {
            Text(label)
                .foregroundStyle(tokens.textSecondary)
                .frame(width: 64, alignment: .trailing)
            value()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.caption)
    }

    private func selectableValue(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(tokens.textPrimary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func authorsField(_ authors: [String]) -> some View {
        let remainingCount = authors.count - 5
        if authors.isEmpty {
            selectableValue("—")
        } else {
            VStack(alignment: .leading, spacing: PaperSpacing.xs) {
                selectableValue((showsAllAuthors ? authors[...] : authors.prefix(5)).joined(separator: "\n"))
                if remainingCount > 0 {
                    textButton(showsAllAuthors ? "收起作者" : "还有 \(remainingCount) 个…") {
                        showsAllAuthors.toggle()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func abstractField(_ abstract: String?) -> some View {
        if let abstract, !abstract.isEmpty {
            let canExpand = abstract.count > 200 || abstract.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count > 4
            VStack(alignment: .leading, spacing: PaperSpacing.xs) {
                Text(abstract)
                    .foregroundStyle(tokens.textPrimary)
                    .textSelection(.enabled)
                    .lineLimit(canExpand && !showsFullAbstract ? 4 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                if canExpand {
                    textButton(showsFullAbstract ? "收起摘要" : "展开摘要") {
                        showsFullAbstract.toggle()
                    }
                }
            }
        } else {
            selectableValue("—")
        }
    }

    private func projectsSection(for item: PaperLibraryItem) -> some View {
        let memberIDs = Set(projects.map(\.id))
        let addableProjects = availableProjects.filter { !memberIDs.contains($0.id) }
        return VStack(alignment: .leading, spacing: PaperSpacing.sm) {
            PaperDivider(tokens: tokens)
            HStack {
                sectionTitle("所属项目")
                    .foregroundStyle(tokens.textPrimary)
                Spacer(minLength: 0)
                if let onAddToProject, !addableProjects.isEmpty {
                    Menu("+ 加入") {
                        ForEach(addableProjects) { project in
                            Button(project.name) { onAddToProject(project, item.paper.id) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tokens.accent)
                }
            }
            if projects.isEmpty {
                Text("未加入项目")
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
            } else {
                TagFlowLayout(spacing: PaperSpacing.xs) {
                    ForEach(projects) { project in
                        Button {
                            onOpenProject?(project)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: project.mainPaperID == item.paper.id ? "star.fill" : "folder")
                                    .font(.system(size: 10, weight: .medium))
                                Text(project.name)
                                    .lineLimit(1)
                            }
                            .font(.caption)
                            .foregroundStyle(tokens.accent)
                            .padding(.horizontal, PaperSpacing.sm)
                            .padding(.vertical, PaperSpacing.xs)
                            .background(tokens.accentSoft.opacity(0.42), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(onOpenProject == nil)
                        .help(project.name)
                    }
                }
            }
        }
    }

    private func tagsSection(for item: PaperLibraryItem) -> some View {
        section("标签") {
            if item.paper.tags.isEmpty {
                HStack(spacing: PaperSpacing.sm) {
                    Text("暂无标签")
                        .foregroundStyle(tokens.textSecondary)
                    textButton("添加标签") { onEditMetadata(item) }
                }
                .font(.caption)
            } else {
                TagFlowLayout(spacing: PaperSpacing.xs) {
                    ForEach(item.paper.tags.indices, id: \.self) { index in
                        let tag = item.paper.tags[index]
                        Text("#\(tag)")
                            .font(.caption)
                            .lineLimit(1)
                            .foregroundStyle(tokens.accent)
                            .padding(.horizontal, PaperSpacing.sm)
                            .padding(.vertical, PaperSpacing.xs)
                            .background(tokens.accentSoft.opacity(0.42), in: Capsule())
                            .help(tag)
                    }
                }
            }
        }
    }

    private func filesSection(for item: PaperLibraryItem) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.sm) {
            PaperDivider(tokens: tokens)
            HStack {
                sectionTitle("文件与附件")
                    .foregroundStyle(tokens.textPrimary)
                Spacer(minLength: 0)
                Button {
                    onAddAttachments(item.id)
                } label: {
                    Label("添加", systemImage: "plus")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(tokens.accent)
                }
                .buttonStyle(.borderless)
                .help("添加附属文件")
            }

            sectionTitle("论文区")
                .foregroundStyle(tokens.textSecondary)
            if let mainFile = item.paperAttachment {
                LibraryAttachmentRow(
                    attachment: mainFile,
                    tokens: tokens,
                    actionTitle: "阅读",
                    onOpen: { onOpenPaper(item.paper) }
                )
            } else {
                filePlaceholder("暂无主文件")
            }

            sectionTitle("附属文件区")
                .foregroundStyle(tokens.textSecondary)
            if item.supplementaryAttachments.isEmpty {
                filePlaceholder("暂无附属文件")
            } else {
                VStack(spacing: 0) {
                    ForEach(item.supplementaryAttachments) { attachment in
                        LibraryAttachmentRow(
                            attachment: attachment,
                            tokens: tokens,
                            actionTitle: attachment.previewKind == .unsupported ? "详情" : "查看",
                            onOpen: { onOpenAttachment(item.paper, attachment) },
                            onDelete: { onDeleteAttachment(attachment) }
                        )
                    }
                }
            }
        }
    }

    private func filePlaceholder(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(tokens.textSecondary)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.sm) {
            PaperDivider(tokens: tokens)
            sectionTitle(title)
                .foregroundStyle(tokens.textPrimary)
            content()
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderless)
            .foregroundStyle(tokens.accent)
    }

    private func iconButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionIcon(systemImage) }
            .buttonStyle(.borderless)
            .help(title)
            .accessibilityLabel(title)
    }

    private func actionIcon(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tokens.textSecondary)
            .frame(width: 26, height: 24)
            .contentShape(Rectangle())
    }
}

private struct TagFlowLayout: Layout {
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
