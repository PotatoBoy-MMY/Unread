import AppKit
import SwiftUI

/// 问题右对齐，回复沿正文栏排版。按钮占用自己的行，避免遮挡长段落或选中文本。
struct MessageBubble: View {
    let message: ChatMessage
    let tokens: ThemeTokens
    let rendersMarkdown: Bool
    let isStreaming: Bool
    let isSending: Bool
    let onOpenCitation: (ChatContextTraceEntry) -> Void
    let onRegenerate: (() -> Void)?
    let onEditUserMessage: ((String) -> Void)?
    let onSaveToNote: ((String) async -> Bool)?
    let onJumpToPage: ((Int) -> Void)?
    let resolveImageURL: ((String) -> URL?)?
    let project: ProjectChatControls?
    @Binding var editingQuestionID: String?

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false
    @State private var copied = false
    @State private var saved = false
    @State private var isSaving = false
    @State private var expandedThinking = false
    @State private var editedText = ""
    @FocusState private var editFocused: Bool
    private var editing: Bool { editingQuestionID == message.id }

    var body: some View {
        Group {
            if message.role == .user { question } else { response }
        }
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copied = false
        }
        .task(id: saved) {
            guard saved else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            saved = false
        }
    }

    private var question: some View {
        HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: editing ? 0 : 26)
            VStack(alignment: .trailing, spacing: 4) {
                if let project, message.projectTurn != nil || !message.contextRefs.isEmpty {
                    ChatQuestionSources(message: message, project: project, tokens: tokens)
                }
                if !message.attachments.isEmpty {
                    images
                }
                if editing {
                    editQuestion
                } else {
                    if !message.content.isEmpty {
                        Text(verbatim: message.content)
                            .font(.system(size: 14))
                            .lineSpacing(3)
                            .foregroundStyle(tokens.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                colorScheme == .dark ? tokens.backgroundElevated : tokens.backgroundSecondary,
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                            )
                    }
                    HStack(spacing: 0) {
                        if !message.content.isEmpty { copyButton }
                        if !isSending, onEditUserMessage != nil {
                            ChatIconButton(tokens: tokens, symbol: "pencil", label: "编辑问题并重新发送") {
                                editedText = message.content
                                editingQuestionID = message.id
                            }
                        }
                    }
                    .opacity(hovering || copied ? 1 : 0.78)
                    .paperAnimation(PaperMotion.quick, value: hovering)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .onHover { hovering = $0 }
    }

    private var editQuestion: some View {
        VStack(alignment: .trailing, spacing: 8) {
            TextEditor(text: $editedText)
                .font(.system(size: 14))
                .foregroundStyle(tokens.textPrimary)
                .scrollContentBackground(.hidden)
                .frame(height: 104)
                .focused($editFocused)
                .onAppear { editFocused = true }
                .onExitCommand { editingQuestionID = nil }
                .accessibilityLabel("编辑问题")
            HStack(spacing: 8) {
                Button("取消") { editingQuestionID = nil }
                    .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                Button("重新发送") {
                    let text = editedText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty, !isSending else { return }
                    editingQuestionID = nil
                    onEditUserMessage?(text)
                }
                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                .disabled(isSending || editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(10)
        .background(tokens.backgroundSecondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var images: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 94, maximum: 190), spacing: 6)], alignment: .trailing, spacing: 6) {
            ForEach(message.attachments) { image in
                ChatImageThumbnail(relativePath: image.relativePath, resolveURL: resolveImageURL, mode: .fit)
                    .frame(maxWidth: .infinity)
                    .frame(height: message.attachments.count == 1 ? 134 : 94)
                    .background(tokens.backgroundSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous))
                    .accessibilityLabel(image.sourceLabel ?? "图片")
            }
        }
        .frame(maxWidth: message.attachments.count == 1 ? 190 : 390, alignment: .trailing)
    }

    private var response: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let reasoning = message.reasoningContent?.trimmingCharacters(in: .whitespacesAndNewlines), !reasoning.isEmpty {
                thinking(reasoning)
            }
            if let steps = message.contextTrace?.toolSteps, !steps.isEmpty {
                AgentToolActivityCard(steps: steps, isLive: false, tokens: tokens)
            }
            if !message.attachments.isEmpty {
                images
            }
            if !message.content.isEmpty {
                MarkdownMessageText(
                    messageID: message.id, content: ProjectCitations.linkedMarkdown(for: message),
                    rendersMarkdown: rendersMarkdown, isStreaming: isStreaming, tokens: tokens
                )
                .font(.system(size: 14))
                .foregroundStyle(tokens.textPrimary)
                .textSelection(.enabled)
                .environment(\.openURL, OpenURLAction(handler: handleURL))
            }
            if let trace = message.contextTrace, !isStreaming {
                ChatResponseSources(
                    message: message, trace: trace, tokens: tokens, project: project, onOpen: onOpenCitation
                )
            }
            if !isStreaming, !message.content.isEmpty {
                responseActions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func handleURL(_ url: URL) -> OpenURLAction.Result {
        switch url.scheme?.lowercased() {
        case "paperreader-citation":
            guard let number = url.host.flatMap(Int.init),
                  let entry = ProjectCitations.citedEntries(in: message).first(where: { $0.evidence?.number == number }) else {
                return .discarded
            }
            onOpenCitation(entry)
            return .handled
        case "paperreader-page":
            let hostPage = url.host.flatMap(Int.init)
            let pathPage = Int(url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            guard let page = hostPage ?? pathPage, page > 0 else { return .discarded }
            onJumpToPage?(page - 1)
            return .handled
        case "http", "https", "mailto":
            return .systemAction
        default:
            return .discarded
        }
    }

    private func thinking(_ text: String) -> some View {
        let active = isStreaming && message.content.isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                expandedThinking.toggle()
            } label: {
                HStack(spacing: 6) {
                    if active { ProgressView().controlSize(.mini) }
                    Text(active ? "正在思考" : "思考过程")
                        .font(.system(size: 12.5, weight: .medium))
                    Image(systemName: expandedThinking ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(tokens.textSecondary)
                .frame(height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expandedThinking ? "已展开" : "已收起")
            if expandedThinking {
                Text(verbatim: text)
                    .font(.system(size: 12.5))
                    .lineSpacing(3)
                    .foregroundStyle(tokens.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(tokens.borderStrong).frame(width: 2) }
            }
        }
    }

    private var copyButton: some View {
        let label = copied ? "已复制" : message.role == .user ? "复制问题" : "复制回答"
        return ChatIconButton(tokens: tokens, symbol: copied ? "checkmark" : "doc.on.doc", label: label, success: copied) {
            let board = NSPasteboard.general
            board.clearContents()
            copied = board.setString(message.content, forType: .string)
        }
    }

    private var responseActions: some View {
        HStack(spacing: 2) {
            copyButton
            if !isSending, let onRegenerate {
                ChatIconButton(tokens: tokens, symbol: "arrow.clockwise", label: "重新生成", action: onRegenerate)
            }
            if project != nil || onSaveToNote != nil {
                let label = saved ? "已存入笔记" : project != nil ? "存入项目笔记" : "存入笔记"
                ChatIconButton(tokens: tokens, symbol: saved ? "checkmark" : "bookmark",
                               label: label, success: saved, action: save)
                    .disabled(isSaving || saved)
            }
        }
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            if let project {
                saved = await project.onSave(message)
            } else {
                saved = await onSaveToNote?(message.content) ?? false
            }
        }
    }
}
