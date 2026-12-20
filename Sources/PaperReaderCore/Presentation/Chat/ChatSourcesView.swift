import SwiftUI

private extension ContextReference {
    var sourceLocation: ProjectReadingLocation {
        ProjectReadingLocation(paperID: paperID, attachmentID: attachmentID, pageIndex: pageStart)
    }

    var pageLabel: String? {
        guard let start = pageStart else { return nil }
        if let end = pageEnd, end > start { return "p.\(start + 1)–\(end + 1)" }
        return "p.\(start + 1)"
    }
}

/// 检索范围和正在阅读的文件独立。收窄到选段后，隐藏不会随这一轮发送的阅读焦点。
struct ChatScopeRow: View {
    let project: ProjectChatControls
    let tokens: ThemeTokens
    let selectionCount: Int

    var body: some View {
        let limited = project.scope == .selectionsOnly
        HStack(spacing: 7) {
            Menu {
                Button {
                    project.onChangeScope(.project)
                } label: {
                    if limited { Text("全项目") } else { Label("全项目", systemImage: "checkmark") }
                }
                Button {
                    project.onChangeScope(.selectionsOnly)
                } label: {
                    if limited { Label("仅选段", systemImage: "checkmark") } else { Text("仅选段") }
                }
                .disabled(selectionCount == 0)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: limited ? "text.quote" : "folder")
                    Text(limited ? "仅选段 · \(selectionCount)" : "全项目 · \(project.fileCount)")
                        .monospacedDigit()
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(tokens.textPrimary)
                .padding(.horizontal, 8)
                .frame(height: 25)
                .background(tokens.accentSoft.opacity(limited ? 0.6 : 0.3), in: Capsule())
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(limited ? "只使用已加入的选段和图片" : "优先使用选段，允许检索项目")
            .accessibilityLabel("检索范围")
            .accessibilityValue(limited ? "仅选段" : "全项目")

            if !limited, let location = project.focus {
                ChatLocationButton(location: location, tokens: tokens, project: project)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChatLocationButton: View {
    let location: ProjectReadingLocation
    let tokens: ThemeTokens
    let project: ProjectChatControls
    var symbol: String = "book"
    var reference: ContextReference?

    var body: some View {
        let name = project.sourceName(location)
        Button {
            if let reference {
                project.onShowReference(reference)
            } else {
                project.onJump(location)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(name)
                    .truncationMode(.middle)
                if let page = location.pageIndex {
                    Text("p.\(page + 1)").monospacedDigit().fixedSize()
                }
            }
            .lineLimit(1)
            .font(.system(size: 11.5))
            .foregroundStyle(tokens.textSecondary)
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(reference.map { "\(name)\n\($0.quote.prefix(300))" } ?? name)
    }
}

/// 文件、选段及截图共用一行。横向追加不会持续挤压对话视口。
struct ChatPendingMaterials: View {
    let tokens: ThemeTokens
    let references: [ContextReference]
    let images: [ChatMessageAttachment]
    let project: ProjectChatControls?
    let onClear: () -> Void
    let onJumpToPage: ((Int) -> Void)?
    let onJumpToSource: ((ProjectReadingLocation) -> Void)?
    let resolveImageURL: ((String) -> URL?)?
    let onRemoveImage: ((String) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let cardWidth = references.count > 1
                ? min(204, max(115, floor((width - 10) / 2)))
                : min(310, max(150, width - (images.isEmpty ? 2 : 64)))
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: PaperSpacing.sm) {
                        ForEach(references) { ref in
                            referenceCard(ref, compact: cardWidth < 145)
                                .frame(width: cardWidth)
                                .id(ref.id)
                        }
                        ForEach(images) { image in
                            imageCard(image)
                                .id(image.id)
                        }
                    }
                    .padding(.horizontal, 1)
                }
                .onChange(of: references.last?.id) { id in
                    if let id { proxy.scrollTo(id, anchor: .trailing) }
                }
                .onChange(of: images.last?.id) { id in
                    if let id { proxy.scrollTo(id, anchor: .trailing) }
                }
            }
        }
        .frame(height: 56)
    }

    private func referenceCard(_ ref: ContextReference, compact: Bool) -> some View {
        let name = project?.sourceName(ref.sourceLocation) ?? "选段"
        let shape = RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous)
        return HStack(spacing: 0) {
            Button {
                if let project { project.onShowReference(ref) }
                else if let onJumpToSource { onJumpToSource(ref.sourceLocation) }
                else if let page = ref.pageStart { onJumpToPage?(page) }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        if !compact {
                            Image(systemName: "text.quote")
                                .foregroundStyle(tokens.textSecondary)
                        }
                        Text(name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let label = ref.pageLabel {
                            Text(label)
                                .monospacedDigit()
                                .foregroundStyle(tokens.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .layoutPriority(1)
                        }
                    }
                    .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                    Text(verbatim: ref.quote)
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(tokens.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, compact ? 8 : 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(project != nil || onJumpToSource != nil || (onJumpToPage != nil && ref.pageStart != nil))
            .help("\(name)\n\(ref.quote.prefix(300))")

            ChatIconButton(tokens: tokens, symbol: "xmark", label: "移除引用", size: 22) {
                if let project { project.onRemove(ref.id) } else { onClear() }
            }
            .padding(.trailing, 4)
        }
        .frame(height: 54)
        .background(tokens.backgroundSecondary, in: shape)
        .overlay { shape.strokeBorder(tokens.borderSubtle, lineWidth: 1) }
    }

    private func imageCard(_ image: ChatMessageAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                if let location = image.sourceLocation { project?.onJump(location) }
            } label: {
                ChatImageThumbnail(relativePath: image.relativePath, resolveURL: resolveImageURL, mode: .fill)
                    .foregroundStyle(tokens.textSecondary)
                    .frame(width: 54, height: 54)
                    .background(tokens.backgroundSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous))
            }
            .buttonStyle(.plain)
            .allowsHitTesting(image.sourceLocation != nil && project != nil)
            .help(image.sourceLabel ?? "图片")

            if let onRemoveImage {
                Button { onRemoveImage(image.id) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(tokens.backgroundPrimary, tokens.textPrimary)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("移除图片")
                .help("移除图片")
            }
        }
    }
}

/// 历史问题的文档位置始终取自发送时的快照，切换原文不会改变已有消息的指代。
struct ChatQuestionSources: View {
    let message: ChatMessage
    let project: ProjectChatControls
    let tokens: ThemeTokens

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if message.projectTurn?.scope == .selectionsOnly {
                Text("仅选段")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tokens.textSecondary)
            } else {
                if let focus = message.projectTurn?.current, !isExplicit(focus) {
                    ChatLocationButton(location: focus, tokens: tokens, project: project)
                }
                if let comparison = message.projectTurn?.comparison, !isExplicit(comparison) {
                    ChatLocationButton(location: comparison, tokens: tokens, project: project, symbol: "rectangle.split.2x1")
                }
            }
            ForEach(message.contextRefs) { ref in
                ChatLocationButton(location: ref.sourceLocation, tokens: tokens, project: project,
                                   symbol: "text.quote", reference: ref)
            }
            ForEach(message.attachments) { image in
                if let location = image.sourceLocation {
                    ChatLocationButton(location: location, tokens: tokens, project: project, symbol: "photo")
                }
            }
        }
    }

    private func isExplicit(_ location: ProjectReadingLocation) -> Bool {
        message.contextRefs.contains { $0.sourceLocation == location }
            || message.attachments.contains { $0.sourceLocation == location }
    }
}

/// 正文实际引用与送给模型的参考材料分开显示。所有条目都可展开，重复页码仍保留各自摘录。
struct ChatResponseSources: View {
    let message: ChatMessage
    let trace: ChatContextTrace
    let tokens: ThemeTokens
    let project: ProjectChatControls?
    let onOpen: (ChatContextTraceEntry) -> Void
    @State private var expanded = false

    var body: some View {
        let all = trace.citationEntries.filter {
            $0.paperID != nil || $0.pageStart != nil || ($0.sourceType == .projectNote && project != nil)
        }
        let cited = ProjectCitations.citedEntries(in: message)
        let citedIDs = Set(cited.map(\.id))
        let other = all.filter { !citedIDs.contains($0.id) }
        let visible = cited.isEmpty ? other : cited

        if !visible.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text(cited.isEmpty ? "参考材料 \(other.count)" : "引用 \(cited.count)")
                                .font(.caption.weight(.medium))
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(tokens.textSecondary)
                        .frame(height: 25)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help(expanded ? "收起来源" : "查看全部来源")
                    .accessibilityValue(expanded ? "已展开" : "已收起")
                    if !expanded {
                        GeometryReader { geometry in
                            let limit = min(4, max(1, Int(geometry.size.width / 108)))
                            HStack(spacing: 5) {
                                ForEach(visible.prefix(limit)) { entry in
                                    source(entry, compact: true)
                                }
                            }
                            .frame(width: geometry.size.width, height: 26, alignment: .leading)
                        }
                        .frame(height: 26)
                    }
                }

                if expanded {
                    ForEach(cited) { entry in
                        source(entry, compact: false)
                    }
                    if !other.isEmpty && !cited.isEmpty {
                        Text("参考材料 \(other.count)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tokens.textSecondary)
                            .padding(.top, 4)
                    }
                    ForEach(other) { entry in
                        source(entry, compact: false)
                    }
                }
            }
            .padding(.top, 3)
        }
    }

    private func source(_ entry: ChatContextTraceEntry, compact: Bool) -> some View {
        let excerpt = entry.evidence?.excerpt ?? message.contextRefs.first(where: { $0.id == entry.id })?.quote
        let label = entry.sourceLabel
        let title = entry.location.flatMap { project?.sourceName($0) } ?? entry.paperTitle ?? entry.title
        let canCompare = entry.location.map { project?.canCompare($0) == true } ?? false
        return HStack(alignment: .top, spacing: 4) {
            Button {
                onOpen(entry)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        if let number = entry.evidence?.number {
                            Text("S\(number)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(tokens.textSecondary)
                                .fixedSize()
                        }
                        if compact {
                            Text(title)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: 94, alignment: .leading)
                        } else {
                            Text(title)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let page = entry.pageStart {
                            Text("p.\(page + 1)")
                                .monospacedDigit()
                                .fixedSize()
                        }
                    }
                    .font(.system(size: compact ? 11.5 : 12, weight: .medium))
                    .foregroundStyle(tokens.textPrimary)
                    if !compact, let excerpt, !excerpt.isEmpty {
                        Text(verbatim: excerpt)
                            .font(.caption)
                            .lineSpacing(2)
                            .foregroundStyle(tokens.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, compact ? 8 : 10)
                .padding(.vertical, compact ? 4 : 8)
                .background(tokens.backgroundSecondary, in: RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help([label, entry.title, excerpt].compactMap { $0 }.joined(separator: "\n"))
            .accessibilityLabel(label)
            .accessibilityHint(entry.pageStart == nil ? "打开来源" : "跳转到引用页")
            .contextMenu {
                Button("打开原文") { onOpen(entry) }
                if let project, canCompare {
                    Button { project.onCompare(entry) } label: {
                        Label("与当前文档对照", systemImage: "rectangle.split.2x1")
                    }
                }
            }
            if !compact, let project, canCompare {
                ChatIconButton(tokens: tokens, symbol: "rectangle.split.2x1", label: "与当前文档对照") {
                    project.onCompare(entry)
                }
            }
        }
    }
}
