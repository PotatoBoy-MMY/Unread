//
//  ChatPanelView.swift
//  PaperReaderCore
//
//  作用：对话助手面板视图，包含对话历史列表、待发送引用卡片、Codex 风格模型与推理强度选择器、智能技能（Skill）选择以及流式输入条。
//  运行：嵌入在 ReaderView 与 ProjectDetailView 的右侧抽屉面板中，作为用户与 LLM/Agent 交互的主要入口。
//  输入：方法参数接收历史消息、挂起上下文引用、模型配置列表、当前推理强度、可用技能列表以及各按钮交互回调。
//  输出：展示渲染后的对话 UI，并将发送、新建会话、模型/推理强度切换、停止生成等指令回传给 ViewModel 处理。
//  注意事项：由于此组件在侧边栏渲染，宽度较窄，模型选择器首次点击展示模型名与 4 档推理强度滑块，点击模型名再展开全部模型列表。
//

import AppKit
import SwiftUI

private enum ChatPanelMeasuredSection: Hashable {
    case header
    case footer
}

private struct ChatPanelSectionHeightPreferenceKey: PreferenceKey {
    static let defaultValue: [ChatPanelMeasuredSection: CGFloat] = [:]

    static func reduce(
        value: inout [ChatPanelMeasuredSection: CGFloat],
        nextValue: () -> [ChatPanelMeasuredSection: CGFloat]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private extension View {
    func chatPanelSectionHeight(_ section: ChatPanelMeasuredSection) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ChatPanelSectionHeightPreferenceKey.self,
                    value: [section: proxy.size.height]
                )
            }
        }
    }
}

private struct ModelTriggerFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

/// 推理强度 4 档离散滑块的纯几何计算器，便于视图渲染与单元测试共用。
public enum ThinkingEffortSliderGeometry {
    public static func thumbCenterX(
        for effort: LLMThinkingEffort,
        trackWidth: CGFloat,
        thumbDiameter: CGFloat,
        edgeInset: CGFloat = 2
    ) -> CGFloat {
        let minCenterX = edgeInset + thumbDiameter / 2
        let maxCenterX = max(minCenterX, trackWidth - edgeInset - thumbDiameter / 2)
        let span = maxCenterX - minCenterX
        let maxIndex = CGFloat(max(1, LLMThinkingEffort.allCases.count - 1))
        let fraction = CGFloat(effort.sliderIndex) / maxIndex
        return minCenterX + fraction * span
    }

    public static func effort(
        forLocationX x: CGFloat,
        trackWidth: CGFloat,
        thumbDiameter: CGFloat,
        edgeInset: CGFloat = 2
    ) -> LLMThinkingEffort {
        let minCenterX = edgeInset + thumbDiameter / 2
        let maxCenterX = max(minCenterX, trackWidth - edgeInset - thumbDiameter / 2)
        let span = maxCenterX - minCenterX
        guard span > 0 else {
            return .defaultEffort
        }
        let clamped = min(max(x, minCenterX), maxCenterX)
        let normalized = (clamped - minCenterX) / span
        let maxIndex = Double(max(1, LLMThinkingEffort.allCases.count - 1))
        let index = Int((Double(normalized) * maxIndex).rounded())
        return LLMThinkingEffort.from(sliderIndex: index)
    }
}

struct ChatPanelView: View {
    private static let chatPanelCoordinateSpace = "ChatPanelCoordinateSpace"

    let messages: [ChatMessage]
    let pendingContextRefs: [ContextReference]
    let modelProfiles: [ModelProfile]
    let selectedModelProfileID: String?
    let thinkingEffort: LLMThinkingEffort
    let chatSessions: [ChatSession]
    let currentSessionID: String?
    let isShowingSessionList: Bool
    @Binding var inputText: String
    let isSending: Bool
    let generationProgressText: String?
    let isCreatingNewChat: Bool
    let onSelectModelProfile: (String?) -> Void
    let onSelectThinkingEffort: (LLMThinkingEffort) -> Void
    let onClearPendingReference: () -> Void
    let onNewChat: () -> Void
    let onSend: () -> Void
    let onStop: () -> Void
    let onOpenCitation: (ChatContextTraceEntry) -> Void
    let onToggleSessionList: () -> Void
    let onSelectSession: (String) -> Void
    let availableSkills: [Skill]
    let selectedSkillID: String?
    let onSelectSkill: (String?) -> Void
    var onRenameSession: ((String, String) -> Void)? = nil
    var onDeleteSession: ((String) -> Void)? = nil
    var onRegenerateMessage: ((String) -> Void)? = nil
    var onEditUserMessage: ((String, String) -> Void)? = nil
    var onSaveMessageToNote: ((String) -> Void)? = nil
    var onJumpToPage: ((Int) -> Void)? = nil
    var pendingImageAttachments: [ChatMessageAttachment] = []
    var onRemovePendingImage: ((String) -> Void)? = nil
    var resolveImageURL: ((String) -> URL?)? = nil
    var isShortcutActive: Bool = true
    var hasExcludedProjectSources: Bool = false
    @State private var editingSessionID: String?
    @State private var editingSessionTitle: String = ""
    @State private var pendingDeleteSession: ChatSession?
    @State private var inputHeight: CGFloat = 20
    @State private var inputHasMarkedText = false
    @State private var inputSelectionRange = NSRange(location: 0, length: 0)
    @State private var highlightedSkillSlashOptionID: String?
    @State private var dismissedSkillSlashQuerySignature: String?
    @State private var isMessageListNearBottom = true
    @State private var shouldPinMessageListToBottom = true
    @State private var didInitialMessageListScroll = false
    @State private var messageListScrollRequest = MessageListScrollRequest(id: 0, animated: false)
    @State private var headerSectionHeight: CGFloat = 0
    @State private var footerSectionHeight: CGFloat = 0
    @State private var isModelEffortPopoverPresented = false
    @State private var isShowingAllModelsInPicker = false
    @State private var modelTriggerFrame: CGRect = .zero
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme

    private let fallbackSessionListDropdownTopOffset: CGFloat = 53
    private let fallbackFooterSectionHeight: CGFloat = 128
    private let minimumMessageListHeight: CGFloat = 56
    private let sessionListDropdownMaxHeight: CGFloat = 260
    private let messageListNearBottomThreshold: CGFloat = 56

    private var selectedSkillName: String? {
        selectedSkill?.name
    }

    private var selectedSkill: Skill? {
        guard let selectedSkillID else {
            return nil
        }
        return availableSkills.first { $0.id == selectedSkillID }
    }

    private var inputPlaceholder: String {
        if let selectedSkillName {
            return "向 \(selectedSkillName) 提问"
        }
        return "向模型提问"
    }

    private var activeSkillSlashQuery: SkillSlashQuery? {
        guard let query = makeSkillSlashQuery(
            text: inputText,
            selectionRange: inputSelectionRange
        ) else {
            return nil
        }
        guard query.signature != dismissedSkillSlashQuerySignature else {
            return nil
        }
        return query
    }

    private var skillSlashOptions: [SkillSlashOption] {
        guard let slashQuery = activeSkillSlashQuery else {
            return []
        }

        let query = slashQuery.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = query.lowercased()
        var options: [SkillSlashOption] = []
        if normalizedQuery.isEmpty || "默认助手".contains(query) || "default".contains(normalizedQuery) {
            options.append(SkillSlashOption(
                id: SkillSlashOption.defaultID,
                skillID: nil,
                title: "默认助手",
                subtitle: "",
                isCurrent: selectedSkillID == nil
            ))
        }

        let matchedSkills = availableSkills.filter { skill in
            guard !normalizedQuery.isEmpty else {
                return true
            }
            return skill.name.lowercased().contains(normalizedQuery)
                || skill.description.lowercased().contains(normalizedQuery)
        }

        options.append(contentsOf: matchedSkills.map { skill in
            SkillSlashOption(
                id: skill.id,
                skillID: skill.id,
                title: skill.name,
                subtitle: skill.description,
                isCurrent: selectedSkillID == skill.id
            )
        })

        return Array(options.prefix(8))
    }

    private var skillSlashOptionSignature: String {
        skillSlashOptions.map(\.id).joined(separator: "|")
    }

    var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        GeometryReader { geometry in
            let insets = messageListInsets(in: geometry.size.height)

            ZStack(alignment: .top) {
                messageList(tokens: tokens)
                    .padding(.top, insets.top)
                    .padding(.bottom, insets.bottom)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()

                headerSection(tokens: tokens)
                    .chatPanelSectionHeight(.header)
                    .frame(width: geometry.size.width, alignment: .top)
            }
            .overlay(alignment: .bottom) {
                footerSection(tokens: tokens)
                    .chatPanelSectionHeight(.footer)
                    .frame(width: geometry.size.width, alignment: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                if isModelEffortPopoverPresented {
                    modelEffortPopoverOverlay(tokens: tokens, containerSize: geometry.size)
                        .zIndex(5)
                }
            }
            .coordinateSpace(name: Self.chatPanelCoordinateSpace)
            .onPreferenceChange(ChatPanelSectionHeightPreferenceKey.self) { heights in
                updateMeasuredSectionHeights(heights)
            }
            .onPreferenceChange(ModelTriggerFramePreferenceKey.self) { frame in
                if frame != .zero {
                    modelTriggerFrame = frame
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: currentSessionID) { _ in
            dismissModelEffortPopover()
        }
        .onChange(of: isSending) { sending in
            if sending {
                dismissModelEffortPopover()
            }
        }
        .onChange(of: isShowingSessionList) { showing in
            if showing {
                dismissModelEffortPopover()
            }
        }
        .overlay(alignment: .top) {
            if isShowingSessionList {
                ZStack(alignment: .top) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onToggleSessionList()
                        }
                    sessionListOverlay(tokens: tokens)
                        .padding(.horizontal, PaperSpacing.sm)
                        .padding(.top, sessionListDropdownTopOffset)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .onExitCommand {
                            onToggleSessionList()
                        }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .zIndex(3)
            }
        }
        .destructiveConfirm(
            "删除对话",
            message: "确定要删除「\(pendingDeleteSession?.title ?? "该对话")」吗？删除后聊天记录无法恢复。",
            isPresented: Binding(
                get: { pendingDeleteSession != nil },
                set: { if !$0 { pendingDeleteSession = nil } }
            )
        ) {
            if let sessionID = pendingDeleteSession?.id {
                onDeleteSession?(sessionID)
            }
            pendingDeleteSession = nil
        }
        .background(tokens.backgroundPrimary)
    }

    private var sessionListDropdownTopOffset: CGFloat {
        effectiveHeaderSectionHeight
    }

    private var effectiveHeaderSectionHeight: CGFloat {
        headerSectionHeight > 0 ? headerSectionHeight : fallbackSessionListDropdownTopOffset
    }

    private var effectiveFooterSectionHeight: CGFloat {
        footerSectionHeight > 0 ? footerSectionHeight : fallbackFooterSectionHeight
    }

    private func updateMeasuredSectionHeights(_ heights: [ChatPanelMeasuredSection: CGFloat]) {
        if let headerHeight = heights[.header],
           abs(headerSectionHeight - headerHeight) > 0.5 {
            headerSectionHeight = headerHeight
        }
        if let footerHeight = heights[.footer],
           abs(footerSectionHeight - footerHeight) > 0.5 {
            footerSectionHeight = footerHeight
        }
    }

    private func messageListInsets(in totalHeight: CGFloat) -> (top: CGFloat, bottom: CGFloat) {
        let topInset = effectiveHeaderSectionHeight
        let bottomInset = effectiveFooterSectionHeight

        guard totalHeight.isFinite, totalHeight > minimumMessageListHeight else {
            return (topInset, bottomInset)
        }

        let maximumCombinedInset = max(0, totalHeight - minimumMessageListHeight)
        let cappedTopInset = min(topInset, maximumCombinedInset)
        let cappedBottomInset = min(bottomInset, max(0, maximumCombinedInset - cappedTopInset))
        return (cappedTopInset, cappedBottomInset)
    }

    private func headerSection(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            header(tokens: tokens)
            PaperDivider(tokens: tokens, strength: .standard)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func footerSection(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            if !pendingContextRefs.isEmpty {
                selectionCard(tokens: tokens)
                    .fixedSize(horizontal: false, vertical: true)
            }
            inputBar(tokens: tokens)
                .fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func header(tokens: ThemeTokens) -> some View {
        HStack(spacing: PaperSpacing.sm) {
            HStack(spacing: 6) {
                Image(systemName: "message")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tokens.textSecondary)
                Text(currentSessionTitle)
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                onToggleSessionList()
            } label: {
                Label("历史", systemImage: "clock.arrow.circlepath")
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.semibold))
            }
            .disabled(isCreatingNewChat)
            .help(isShowingSessionList ? "关闭历史对话" : "历史对话")
            .accessibilityLabel(isShowingSessionList ? "关闭历史对话" : "历史对话")
            .buttonStyle(PaperGlassButtonStyle(isShowingSessionList ? .primary : .ghost, compact: true))

            Button {
                onNewChat()
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .disabled(isSending || isCreatingNewChat)
            .help("新建对话")
            .accessibilityLabel("新建对话")
            .buttonStyle(PaperGlassButtonStyle(.ghost, compact: true))
        }
        .padding(.horizontal, PaperSpacing.md)
        .padding(.vertical, PaperSpacing.md)
        .background(tokens.backgroundPrimary)
    }

    private var currentSessionTitle: String {
        guard let currentSessionID,
              let session = chatSessions.first(where: { $0.id == currentSessionID }) else {
            return "对话"
        }
        return session.title
    }

    private func sessionListOverlay(tokens: ThemeTokens) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("历史对话")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tokens.textSecondary)
                Spacer()
                Text("\(chatSessions.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(tokens.textSecondary)
            }
            .padding(.horizontal, PaperSpacing.md)
            .padding(.vertical, PaperSpacing.sm)

            Divider()

            if chatSessions.isEmpty {
                Text("暂无历史对话")
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PaperSpacing.md)
            } else {
                PaperScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(chatSessions) { session in
                            HStack(spacing: PaperSpacing.xs) {
                                if editingSessionID == session.id {
                                    TextField("会话标题", text: $editingSessionTitle)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.subheadline)
                                        .onSubmit {
                                            commitRename(sessionID: session.id)
                                        }
                                    Button("确定") {
                                        commitRename(sessionID: session.id)
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.caption.weight(.medium))
                                    Button("取消") {
                                        editingSessionID = nil
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.caption)
                                    .foregroundStyle(tokens.textSecondary)
                                } else {
                                    Button {
                                        onSelectSession(session.id)
                                    } label: {
                                        HStack(spacing: PaperSpacing.sm) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(session.title)
                                                    .font(.subheadline.weight(session.id == currentSessionID ? .semibold : .regular))
                                                    .foregroundStyle(tokens.textPrimary)
                                                    .lineLimit(1)
                                                Text(session.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                                    .font(.caption2)
                                                    .foregroundStyle(tokens.textSecondary)
                                            }
                                            Spacer()
                                            if session.id == currentSessionID {
                                                Image(systemName: "checkmark")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(tokens.accent)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isSending)
                                    .opacity(isSending ? 0.55 : 1)
                                    .help(isSending ? "生成中暂不可切换会话" : "")
                                    .accessibilityLabel(session.title)
                                    .accessibilityValue(session.id == currentSessionID ? "当前对话" : "")

                                    if onRenameSession != nil {
                                        Button {
                                            editingSessionID = session.id
                                            editingSessionTitle = session.title
                                        } label: {
                                            Image(systemName: "pencil")
                                                .font(.caption)
                                                .foregroundStyle(tokens.textSecondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help("重命名会话")
                                    }

                                    if onDeleteSession != nil {
                                        Button {
                                            pendingDeleteSession = session
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.caption)
                                                .foregroundStyle(tokens.danger.opacity(0.85))
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(isSending || isCreatingNewChat)
                                        .opacity((isSending || isCreatingNewChat) ? 0.45 : 1)
                                        .help(isSending ? "生成中暂不可删除会话" : "删除会话")
                                    }
                                }
                            }
                            .padding(.horizontal, PaperSpacing.md)
                            .padding(.vertical, PaperSpacing.sm)
                            if session.id != chatSessions.last?.id {
                                Divider()
                            }
                        }
                    }
                }
                .frame(maxHeight: sessionListDropdownMaxHeight)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .background(tokens.backgroundElevated)
        .clipShape(RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                .strokeBorder(tokens.borderDefault, lineWidth: 1)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.38 : 0.14), radius: 16, x: 0, y: 8)
    }

    private func messageList(tokens: ThemeTokens) -> some View {
        ZStack(alignment: .bottomTrailing) {
            MessageListAppKitScrollView(
                threshold: messageListNearBottomThreshold,
                scrollRequest: messageListScrollRequest,
                pinsToBottom: shouldPinMessageListToBottom || !didInitialMessageListScroll
            ) { nearBottom in
                setMessageListNearBottom(nearBottom)
            } onUserScrolledAwayFromBottom: {
                setMessageListNearBottom(false)
            } content: {
                VStack(alignment: .leading, spacing: PaperSpacing.sm) {
                    messageListContent(tokens: tokens)
                }
                .padding(PaperSpacing.md)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                scrollToMessageListBottomIfNeeded(animated: false)
            }
            .onChange(of: messageListReloadID) { _ in
                handleMessageListReloaded()
            }
            .onChange(of: messages.count) { _ in
                handleMessageCountChanged()
            }
            .onChange(of: isSending) { sending in
                if sending {
                    shouldPinMessageListToBottom = true
                    scrollToMessageListBottom(animated: true, force: true)
                } else {
                    shouldPinMessageListToBottom = isMessageListNearBottom
                    scrollToMessageListBottomIfNeeded(animated: false)
                }
            }
            .onChange(of: activeStreamingAssistantContent) { _ in
                guard shouldPinMessageListToBottom else {
                    return
                }
                scrollToMessageListBottom(animated: false, force: false)
            }
            .onChange(of: generationProgressText) { _ in
                guard shouldPinMessageListToBottom else {
                    return
                }
                scrollToMessageListBottom(animated: false, force: false)
            }

            if !isMessageListNearBottom {
                Button {
                    shouldPinMessageListToBottom = true
                    setMessageListNearBottom(true)
                    scrollToMessageListBottom(animated: true, force: true)
                } label: {
                    Image(systemName: "arrow.down")
                }
                .help("滚动到底部")
                .accessibilityLabel("滚动到底部")
                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                .padding(PaperSpacing.lg)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func messageListContent(tokens: ThemeTokens) -> some View {
        if messages.isEmpty && !isSending {
            VStack(alignment: .leading, spacing: PaperSpacing.sm) {
                Text("还没有对话")
                    .font(.headline)
                    .foregroundStyle(tokens.textPrimary)
            }
            .padding(PaperSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                    .fill(tokens.backgroundElevated.opacity(colorScheme == .dark ? 0.28 : 0.62))
            }
            .overlay {
                RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                    .strokeBorder(tokens.borderDefault, lineWidth: 1)
            }
        } else {
            ForEach(messages) { message in
                let isLastAssistantStreaming = isSending && message.role == .assistant && message.id == messages.last?.id
                MessageBubble(
                    message: message,
                    tokens: tokens,
                    rendersMarkdown: shouldRenderMarkdown(for: message),
                    isStreaming: isLastAssistantStreaming,
                    isSending: isSending,
                    onOpenCitation: onOpenCitation,
                    onRegenerate: onRegenerateMessage.map { handler in
                        { handler(message.id) }
                    },
                    onEditUserMessage: onEditUserMessage.map { handler in
                        { newContent in handler(message.id, newContent) }
                    },
                    onSaveToNote: onSaveMessageToNote,
                    onJumpToPage: onJumpToPage,
                    resolveImageURL: resolveImageURL
                )
            }
            if isSending, let selectedSkill {
                SkillInvocationRow(
                    skillName: selectedSkill.name,
                    statusText: "正在调用",
                    isRunning: true,
                    tokens: tokens
                )
            }
            if isSending,
               let generationProgressText,
               !(isStreamingAssistantReasoningOnly && generationProgressText == SendChatMessageProgress.thinking.readerProgressText) {
                AssistantProgressRow(text: generationProgressText, tokens: tokens)
            }
        }
    }

    private func commitRename(sessionID: String) {
        let trimmed = editingSessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        editingSessionID = nil
        guard !trimmed.isEmpty else {
            return
        }
        onRenameSession?(sessionID, trimmed)
    }

    private var activeStreamingAssistantContent: String {
        guard isSending, let lastMessage = messages.last, lastMessage.role == .assistant else {
            return ""
        }
        return "\(lastMessage.id):\(lastMessage.reasoningContent ?? ""):\(lastMessage.content)"
    }

    // 仅以会话 ID 作为重载标识，避免流式输出追加消息时触发 handleMessageListReloaded 强行把用户拽回底部
    private var messageListReloadID: String {
        currentSessionID ?? "no-session"
    }

    private func shouldRenderMarkdown(for message: ChatMessage) -> Bool {
        message.role == .assistant
    }

    private func setMessageListNearBottom(_ nextIsNearBottom: Bool) {
        let wasNearBottom = isMessageListNearBottom
        isMessageListNearBottom = nextIsNearBottom
        if !nextIsNearBottom && wasNearBottom {
            shouldPinMessageListToBottom = false
        } else if nextIsNearBottom {
            shouldPinMessageListToBottom = true
        }
    }

    private func handleMessageListReloaded() {
        guard !messages.isEmpty || isSending else {
            didInitialMessageListScroll = false
            shouldPinMessageListToBottom = true
            setMessageListNearBottom(true)
            return
        }

        didInitialMessageListScroll = false
        shouldPinMessageListToBottom = true
        scrollToMessageListBottom(animated: false, force: true)
    }

    private func handleMessageCountChanged() {
        guard !messages.isEmpty || isSending else {
            didInitialMessageListScroll = false
            shouldPinMessageListToBottom = true
            return
        }

        let lastMessageIsUser = messages.last?.role == .user
        if lastMessageIsUser {
            shouldPinMessageListToBottom = true
            scrollToMessageListBottom(animated: true, force: true)
            return
        }

        scrollToMessageListBottomIfNeeded(animated: true)
    }

    private func scrollToMessageListBottomIfNeeded(animated: Bool) {
        guard !messages.isEmpty || isSending else {
            return
        }

        let isInitial = !didInitialMessageListScroll
        guard isInitial || shouldPinMessageListToBottom || isMessageListNearBottom else {
            return
        }

        scrollToMessageListBottom(animated: animated, force: isInitial)
    }

    private func scrollToMessageListBottom(animated: Bool, force: Bool = false) {
        didInitialMessageListScroll = true
        messageListScrollRequest = MessageListScrollRequest(
            id: messageListScrollRequest.id &+ 1,
            animated: animated,
            force: force
        )
    }

    private var isStreamingAssistantReasoningOnly: Bool {
        guard isSending, let last = messages.last, last.role == .assistant else {
            return false
        }
        let hasReasoning = !(last.reasoningContent?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasReasoning && last.content.isEmpty
    }

    private func selectionCard(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("将作为下一轮上下文")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tokens.textSecondary)
                Spacer()
                Button {
                    onClearPendingReference()
                } label: {
                    Image(systemName: "xmark")
                }
                .help("清除引用")
                .accessibilityLabel("清除引用")
                .buttonStyle(PaperGlassButtonStyle(.ghost, compact: true))
            }
            ForEach(pendingContextRefs) { ref in
                VStack(alignment: .leading, spacing: PaperSpacing.xs) {
                    if let start = ref.pageStart, let end = ref.pageEnd {
                        Text(start == end ? "PDF 选区，第 \(start + 1) 页" : "PDF 选区，第 \(start + 1)-\(end + 1) 页")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(tokens.textSecondary)
                    }
                    Text(ref.quote)
                        .font(.caption)
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(4)
                }
            }
        }
        .padding(PaperSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                .fill(tokens.accentSoft.opacity(colorScheme == .dark ? 0.22 : 0.38))
        }
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                .strokeBorder(tokens.borderDefault, lineWidth: 1)
        }
        .padding(.horizontal, PaperSpacing.md)
        .padding(.bottom, PaperSpacing.sm)
    }

    private func inputBar(tokens: ThemeTokens) -> some View {
        VStack(spacing: PaperSpacing.sm) {
            PaperDivider(tokens: tokens, strength: .standard)
            if hasExcludedProjectSources {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(tokens.textSecondary)
                    Text("已排除部分项目来源，为避免上下文泄漏，本轮不会携带多轮历史对话")
                        .font(.caption2)
                        .foregroundStyle(tokens.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, PaperSpacing.md)
            }
            modelControlRow(tokens: tokens)
            if let selectedSkill {
                selectedSkillStatusBar(skill: selectedSkill, tokens: tokens)
            }
            if !pendingImageAttachments.isEmpty {
                if !selectedModelSupportsVision {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(Color.orange)
                        Text("当前模型未开启“视觉看图”，图片不会直接发送给模型，请在模型设置中开启。")
                            .font(.caption2)
                            .foregroundStyle(tokens.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, PaperSpacing.md)
                }
                pendingImageStrip(tokens: tokens)
            }
            HStack(alignment: .bottom, spacing: PaperSpacing.sm) {
                promptInput(tokens: tokens)

                Button {
                    if isSending {
                        onStop()
                    } else {
                        onSend()
                    }
                } label: {
                    if isSending {
                        Image(systemName: "stop.fill")
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                }
                .modifier(ConditionalCommandReturnShortcut(isActive: isShortcutActive))
                .disabled(!isSending && (isCreatingNewChat || (inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingImageAttachments.isEmpty)))
                .help(isSending ? "停止生成" : "发送")
                .accessibilityLabel(isSending ? "停止生成" : "发送")
                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
            }
            .padding(PaperSpacing.md)
        }
        .background(tokens.backgroundPrimary)
        .onChange(of: inputText) { _ in
            dismissedSkillSlashQuerySignature = nil
        }
        .onChange(of: skillSlashOptionSignature) { _ in
            syncHighlightedSkillSlashOption()
        }
    }

    private func pendingImageStrip(tokens: ThemeTokens) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pendingImageAttachments) { att in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let url = resolveImageURL?(att.relativePath),
                               let nsImage = ChatImageThumbnailCache.image(for: url) {
                                Image(nsImage: nsImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            } else {
                                Image(systemName: "photo")
                                    .foregroundStyle(tokens.textSecondary)
                            }
                        }
                        .frame(width: 56, height: 56)
                        .background(tokens.backgroundSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                .strokeBorder(tokens.borderDefault, lineWidth: 1)
                        }

                        Button {
                            onRemovePendingImage?(att.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(tokens.textPrimary)
                                .background(Circle().fill(tokens.backgroundElevated))
                        }
                        .buttonStyle(.plain)
                        .offset(x: 4, y: -4)
                    }
                }
            }
            .padding(.horizontal, PaperSpacing.md)
            .padding(.top, 4)
        }
    }

    private func modelControlRow(tokens: ThemeTokens) -> some View {
        HStack(spacing: PaperSpacing.sm) {
            modelEffortTriggerButton(tokens: tokens)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PaperSpacing.md)
        .padding(.top, 10)
    }

    private func modelEffortTriggerButton(tokens: ThemeTokens) -> some View {
        Button {
            if isModelEffortPopoverPresented {
                dismissModelEffortPopover()
            } else {
                isShowingAllModelsInPicker = false
                withAnimation(PaperMotion.quick) {
                    isModelEffortPopoverPresented = true
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selectedModelShortName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(modelProfiles.isEmpty ? tokens.textSecondary : tokens.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if !modelProfiles.isEmpty {
                    Text(thinkingEffort.displayName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(1)
                }

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(tokens.textTertiary)
            }
            .padding(.horizontal, PaperSpacing.md)
            .frame(height: 30)
            .background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                Capsule(style: .continuous)
                    .fill(
                        isModelEffortPopoverPresented
                            ? tokens.accentSoft.opacity(colorScheme == .dark ? 0.36 : 0.62)
                            : tokens.backgroundElevated.opacity(colorScheme == .dark ? 0.34 : 0.78)
                    )
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        isModelEffortPopoverPresented ? tokens.borderStrong : tokens.borderDefault,
                        lineWidth: 1
                    )
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(modelProfiles.isEmpty)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ModelTriggerFramePreferenceKey.self,
                    value: proxy.frame(in: .named(Self.chatPanelCoordinateSpace))
                )
            }
        }
        .help(modelProfiles.isEmpty ? "请先在「设置 → 本地 API 与模型」添加模型" : "选择模型或调整推理强度")
        .accessibilityLabel("模型与推理强度")
        .accessibilityValue(modelProfiles.isEmpty ? "未配置模型" : "\(selectedModelShortName) \(thinkingEffort.displayName)")
    }

    private func modelEffortPopoverOverlay(tokens: ThemeTokens, containerSize: CGSize) -> some View {
        let horizontalMargin: CGFloat = PaperSpacing.md
        let maxAllowedWidth = max(200, containerSize.width - horizontalMargin * 2)
        let popoverWidth = min(286, maxAllowedWidth)
        let preferredX = modelTriggerFrame == .zero ? horizontalMargin : modelTriggerFrame.minX
        let leadingPadding = min(
            max(horizontalMargin, preferredX),
            max(horizontalMargin, containerSize.width - popoverWidth - horizontalMargin)
        )
        let bottomPadding: CGFloat
        if modelTriggerFrame != .zero && containerSize.height > 0 {
            bottomPadding = max(12, containerSize.height - modelTriggerFrame.minY + 8)
        } else {
            bottomPadding = max(48, effectiveFooterSectionHeight - 10)
        }

        return ZStack(alignment: .bottomLeading) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissModelEffortPopover()
                }
                .accessibilityHidden(true)

            modelEffortPopoverCard(tokens: tokens)
                .frame(width: popoverWidth, alignment: .leading)
                .padding(.leading, leadingPadding)
                .padding(.bottom, bottomPadding)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
                .onExitCommand {
                    if isShowingAllModelsInPicker {
                        withAnimation(PaperMotion.quick) {
                            isShowingAllModelsInPicker = false
                        }
                    } else {
                        dismissModelEffortPopover()
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    private func modelEffortPopoverCard(tokens: ThemeTokens) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return Group {
            if isShowingAllModelsInPicker {
                expandedModelListView(tokens: tokens)
            } else {
                compactEffortSliderView(tokens: tokens)
            }
        }
        .background(tokens.backgroundElevated, in: shape)
        .overlay {
            shape.strokeBorder(tokens.borderDefault, lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.16), radius: 18, x: 0, y: 8)
    }

    private func compactEffortSliderView(tokens: ThemeTokens) -> some View {
        VStack(spacing: 12) {
            HStack {
                Spacer(minLength: 0)
                ModelPickerHeaderCardButton(
                    effortTitle: thinkingEffort.displayName,
                    modelTitle: selectedModelShortName,
                    tokens: tokens
                ) {
                    withAnimation(PaperMotion.quick) {
                        isShowingAllModelsInPicker = true
                    }
                }
                Spacer(minLength: 0)
            }

            ThinkingEffortCapsuleSlider(
                effort: thinkingEffort,
                tokens: tokens,
                onSelectEffort: onSelectThinkingEffort
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }

    private func expandedModelListView(tokens: ThemeTokens) -> some View {
        let duplicateNames = Set(
            Dictionary(grouping: modelProfiles, by: { $0.modelName })
                .filter { $0.value.count > 1 }
                .keys
        )

        return VStack(spacing: 0) {
            Button {
                withAnimation(PaperMotion.quick) {
                    isShowingAllModelsInPicker = false
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                    Text("推理强度 · \(thinkingEffort.displayName)")
                        .font(.caption.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(tokens.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("返回推理强度调节")

            PaperDivider(tokens: tokens, strength: .subtle)

            if modelProfiles.isEmpty {
                Text("暂无可用模型，请前往设置添加")
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            } else {
                PaperScrollView(indicatorStyle: .scrollOnly) {
                    VStack(spacing: 2) {
                        ForEach(modelProfiles) { profile in
                            ModelPickerOptionRow(
                                modelName: profile.modelName,
                                providerName: duplicateNames.contains(profile.modelName) ? profile.providerKind.displayName : nil,
                                isSelected: profile.id == selectedModelProfileID,
                                tokens: tokens
                            ) {
                                onSelectModelProfile(profile.id)
                                dismissModelEffortPopover()
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(height: min(CGFloat(modelProfiles.count) * 34 + 12, 260))
            }
        }
    }

    private func dismissModelEffortPopover() {
        withAnimation(PaperMotion.quick) {
            isModelEffortPopoverPresented = false
            isShowingAllModelsInPicker = false
        }
    }

    private var selectedModelShortName: String {
        guard let selectedModelProfileID,
              let profile = modelProfiles.first(where: { $0.id == selectedModelProfileID }) else {
            return modelProfiles.isEmpty ? "未配置模型" : "选择模型"
        }
        return profile.modelName
    }

    private var selectedModelSupportsVision: Bool {
        if let selectedModelProfileID,
           let profile = modelProfiles.first(where: { $0.id == selectedModelProfileID }) {
            return profile.supportsVision
        }
        if let defaultProfile = modelProfiles.first(where: { $0.isDefault }) {
            return defaultProfile.supportsVision
        }
        return true
    }

    private func selectedSkillStatusBar(skill: Skill, tokens: ThemeTokens) -> some View {
        HStack(spacing: PaperSpacing.sm) {
            Image(systemName: "cube")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tokens.accent)
                .frame(width: 16)
            Text(skill.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tokens.accent)
                .lineLimit(1)
            Text(isSending ? "正在调用" : "已选择")
                .font(.caption.weight(.medium))
                .foregroundStyle(tokens.textPrimary)
                .lineLimit(1)
            Spacer(minLength: PaperSpacing.sm)
            Button {
                onSelectSkill(nil)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
            }
            .disabled(isSending)
            .help("取消 Skill")
            .accessibilityLabel("取消 Skill")
            .buttonStyle(PaperGlassButtonStyle(.ghost, compact: true))
        }
        .padding(.leading, PaperSpacing.md)
        .padding(.trailing, PaperSpacing.xs)
        .frame(height: 34)
        .background {
            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                .fill(tokens.accentSoft.opacity(colorScheme == .dark ? 0.22 : 0.42))
        }
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                .strokeBorder(tokens.borderDefault, lineWidth: 1)
        }
        .padding(.horizontal, PaperSpacing.md)
    }

    private func promptInput(tokens: ThemeTokens) -> some View {
        ZStack(alignment: .bottomLeading) {
            ZStack(alignment: .topLeading) {
                ChatPromptTextView(
                    text: $inputText,
                    height: $inputHeight,
                    hasMarkedText: $inputHasMarkedText,
                    selectionRange: $inputSelectionRange,
                    onSubmit: {
                        if !isSending && !isCreatingNewChat {
                            onSend()
                        }
                    },
                    onKeyDown: handlePromptKeyDown
                )
                .frame(height: inputHeight)

                if inputText.isEmpty && !inputHasMarkedText {
                    Text(inputPlaceholder)
                        .font(.body)
                        .foregroundStyle(tokens.textSecondary.opacity(0.72))
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, PaperSpacing.md)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous)
                    .strokeBorder(tokens.borderDefault, lineWidth: 1)
            }

            if activeSkillSlashQuery != nil {
                skillSlashMenu(tokens: tokens)
                    .frame(maxWidth: 280, alignment: .leading)
                    .offset(y: -inputHeight - 36)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .zIndex(4)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func skillSlashMenu(tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: PaperSpacing.xs) {
            if skillSlashOptions.isEmpty {
                HStack(spacing: PaperSpacing.sm) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                    Text("没有匹配的 Skill")
                        .font(.caption)
                }
                .foregroundStyle(tokens.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
            } else {
                ForEach(skillSlashOptions) { option in
                    skillSlashMenuRow(option: option, tokens: tokens)
                }
            }
        }
        .padding(6)
        .background(tokens.backgroundElevated, in: RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.md, style: .continuous)
                .strokeBorder(tokens.borderDefault, lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.16), radius: 16, x: 0, y: 10)
        .onAppear {
            syncHighlightedSkillSlashOption()
        }
    }

    private func skillSlashMenuRow(option: SkillSlashOption, tokens: ThemeTokens) -> some View {
        let isHighlighted = highlightedSkillSlashOptionID == option.id
        return Button {
            chooseSkillSlashOption(option)
        } label: {
            HStack(spacing: PaperSpacing.sm) {
                Image(systemName: option.skillID == nil ? "sparkles" : "wand.and.stars")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isHighlighted ? tokens.accent : tokens.textSecondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(1)
                    if !option.subtitle.isEmpty {
                        Text(option.subtitle)
                            .font(.caption2)
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: PaperSpacing.sm)
                if option.isCurrent {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tokens.accent)
                }
            }
            .padding(.horizontal, PaperSpacing.sm)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(
                tokens.accentSoft.opacity(isHighlighted ? (colorScheme == .dark ? 0.30 : 0.46) : 0),
                in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            if isHovering {
                highlightedSkillSlashOptionID = option.id
            }
        }
    }

    private func handlePromptKeyDown(_ event: NSEvent) -> Bool {
        guard let slashQuery = activeSkillSlashQuery else {
            return false
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isReturnKey = event.keyCode == 36 || event.keyCode == 76
        if isReturnKey && flags.contains(.shift) {
            return false
        }

        switch event.keyCode {
        case 48, 36, 76:
            guard let option = highlightedSkillSlashOption() ?? skillSlashOptions.first else {
                return false
            }
            chooseSkillSlashOption(option)
            return true
        case 53:
            dismissedSkillSlashQuerySignature = slashQuery.signature
            return true
        case 125:
            moveSkillSlashHighlight(by: 1)
            return true
        case 126:
            moveSkillSlashHighlight(by: -1)
            return true
        default:
            return false
        }
    }

    private func highlightedSkillSlashOption() -> SkillSlashOption? {
        guard let highlightedSkillSlashOptionID else {
            return nil
        }
        return skillSlashOptions.first { $0.id == highlightedSkillSlashOptionID }
    }

    private func moveSkillSlashHighlight(by offset: Int) {
        let options = skillSlashOptions
        guard !options.isEmpty else {
            highlightedSkillSlashOptionID = nil
            return
        }

        let currentIndex = highlightedSkillSlashOptionID.flatMap { id in
            options.firstIndex { $0.id == id }
        } ?? 0
        let nextIndex = (currentIndex + offset + options.count) % options.count
        highlightedSkillSlashOptionID = options[nextIndex].id
    }

    private func syncHighlightedSkillSlashOption() {
        let options = skillSlashOptions
        guard let firstOption = options.first else {
            highlightedSkillSlashOptionID = nil
            return
        }

        if let highlightedSkillSlashOptionID,
           options.contains(where: { $0.id == highlightedSkillSlashOptionID }) {
            return
        }
        highlightedSkillSlashOptionID = firstOption.id
    }

    private func chooseSkillSlashOption(_ option: SkillSlashOption) {
        if let slashQuery = activeSkillSlashQuery {
            let nextCursorLocation = inputText[..<slashQuery.range.lowerBound].utf16.count
            inputText.removeSubrange(slashQuery.range)
            inputSelectionRange = NSRange(location: nextCursorLocation, length: 0)
        }
        dismissedSkillSlashQuerySignature = nil
        onSelectSkill(option.skillID)
    }

    private func makeSkillSlashQuery(text: String, selectionRange: NSRange) -> SkillSlashQuery? {
        guard selectionRange.length == 0,
              selectionRange.location <= text.utf16.count else {
            return nil
        }

        let cursor = String.Index(utf16Offset: selectionRange.location, in: text)
        let prefix = text[..<cursor]
        let tokenStart = prefix.lastIndex(where: isSlashTokenBoundary).map {
            text.index(after: $0)
        } ?? text.startIndex

        guard tokenStart < text.endIndex,
              text[tokenStart] == "/" else {
            return nil
        }

        let queryStart = text.index(after: tokenStart)
        guard queryStart <= cursor else {
            return nil
        }

        let query = String(text[queryStart..<cursor])
        let lowerOffset = text[..<tokenStart].utf16.count
        return SkillSlashQuery(
            range: tokenStart..<cursor,
            query: query,
            signature: "\(lowerOffset):\(selectionRange.location):\(query)"
        )
    }

    private func isSlashTokenBoundary(_ character: Character) -> Bool {
        String(character).rangeOfCharacter(from: .whitespacesAndNewlines) != nil
    }
}

private struct ChatPromptTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    @Binding var hasMarkedText: Bool
    @Binding var selectionRange: NSRange
    let onSubmit: () -> Void
    let onKeyDown: (NSEvent) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        let textView = PromptNSTextView()
        textView.delegate = context.coordinator
        textView.onSubmit = onSubmit
        textView.onKeyDown = onKeyDown
        textView.onMarkedTextChanged = markedTextChangeHandler(
            coordinator: context.coordinator,
            textView: textView
        )
        textView.string = text
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        scrollView.documentView = textView
        textView.setSelectedRange(clampedSelectionRange(selectionRange, in: textView.string))
        context.coordinator.updateHeight(for: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? PromptNSTextView else {
            return
        }

        context.coordinator.isUpdatingFromSwiftUI = true
        defer { context.coordinator.isUpdatingFromSwiftUI = false }

        textView.onSubmit = onSubmit
        textView.onKeyDown = onKeyDown
        textView.onMarkedTextChanged = markedTextChangeHandler(
            coordinator: context.coordinator,
            textView: textView
        )
        if textView.hasMarkedText() {
            textView.font = .systemFont(ofSize: NSFont.systemFontSize)
            context.coordinator.updateHeight(for: textView)
            return
        }
        let didReplaceFromEmpty = textView.string.isEmpty
            && !text.isEmpty
            && selectionRange.location == 0
            && selectionRange.length == 0
        if textView.string != text {
            textView.string = text
        }
        let nextSelectionRange: NSRange
        if didReplaceFromEmpty {
            nextSelectionRange = NSRange(location: (text as NSString).length, length: 0)
            let coordinator = context.coordinator
            DispatchQueue.main.async {
                coordinator.parent.selectionRange = nextSelectionRange
            }
        } else {
            nextSelectionRange = clampedSelectionRange(selectionRange, in: textView.string)
        }
        if textView.selectedRange() != nextSelectionRange {
            textView.setSelectedRange(nextSelectionRange)
        }
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        context.coordinator.updateHeight(for: textView)
    }

    private func markedTextChangeHandler(
        coordinator: Coordinator,
        textView: PromptNSTextView
    ) -> (Bool) -> Void {
        { [weak coordinator, weak textView] isMarked in
            guard let textView else {
                coordinator?.setMarkedText(isMarked)
                return
            }
            coordinator?.handleMarkedTextChanged(isMarked, textView: textView)
        }
    }

    private func clampedSelectionRange(_ range: NSRange, in text: String) -> NSRange {
        let textLength = text.utf16.count
        let location = min(max(range.location, 0), textLength)
        let length = min(max(range.length, 0), textLength - location)
        return NSRange(location: location, length: length)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ChatPromptTextView
        var isUpdatingFromSwiftUI = false

        init(parent: ChatPromptTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingFromSwiftUI else {
                return
            }
            guard let textView = notification.object as? PromptNSTextView else {
                return
            }
            let isMarked = textView.hasMarkedText()
            if isMarked {
                setMarkedText(true)
            } else {
                parent.text = textView.string
                parent.selectionRange = textView.selectedRange()
                setMarkedText(false)
            }
            updateHeight(for: textView)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdatingFromSwiftUI else {
                return
            }
            guard let textView = notification.object as? PromptNSTextView else {
                return
            }
            let isMarked = textView.hasMarkedText()
            if isMarked {
                setMarkedText(true)
            } else {
                parent.selectionRange = textView.selectedRange()
                setMarkedText(false)
            }
        }

        func handleMarkedTextChanged(_ isMarked: Bool, textView: NSTextView) {
            if isMarked {
                setMarkedText(true)
            } else {
                parent.text = textView.string
                parent.selectionRange = textView.selectedRange()
                setMarkedText(false)
            }
            updateHeight(for: textView)
        }

        func setMarkedText(_ isMarked: Bool) {
            guard parent.hasMarkedText != isMarked else {
                return
            }
            parent.hasMarkedText = isMarked
        }

        func updateHeight(for textView: NSTextView) {
            guard let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                return
            }

            let font = textView.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
            let lineHeight = ceil(font.ascender - font.descender + font.leading)
            let minimumHeight = max(20, lineHeight)
            let maximumHeight = minimumHeight * 4.4
            let width = max(textView.enclosingScrollView?.contentView.bounds.width ?? textView.bounds.width, 1)

            textContainer.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            layoutManager.ensureLayout(for: textContainer)

            let usedHeight = layoutManager.usedRect(for: textContainer).height
            let contentHeight = ceil(max(usedHeight, minimumHeight))
            let nextHeight = min(max(contentHeight, minimumHeight), maximumHeight)

            if let scrollView = textView.enclosingScrollView {
                scrollView.scrollerStyle = .overlay
                scrollView.autohidesScrollers = true
                scrollView.hasVerticalScroller = contentHeight > maximumHeight
            }

            guard abs(parent.height - nextHeight) > 0.5 else {
                return
            }
            Task { @MainActor in
                self.parent.height = nextHeight
            }
        }
    }

    final class PromptNSTextView: NSTextView {
        var onSubmit: (() -> Void)?
        var onKeyDown: ((NSEvent) -> Bool)?
        var onMarkedTextChanged: ((Bool) -> Void)?

        override func keyDown(with event: NSEvent) {
            if hasMarkedText() {
                super.keyDown(with: event)
                onMarkedTextChanged?(hasMarkedText())
                return
            }

            if onKeyDown?(event) == true {
                return
            }

            let isReturnKey = event.keyCode == 36 || event.keyCode == 76
            guard isReturnKey else {
                super.keyDown(with: event)
                return
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.shift) {
                insertNewline(nil)
            } else {
                onSubmit?()
            }
        }

        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            onMarkedTextChanged?(hasMarkedText())
        }

        override func unmarkText() {
            super.unmarkText()
            onMarkedTextChanged?(hasMarkedText())
        }
    }
}

private struct SkillSlashQuery: Equatable {
    let range: Range<String.Index>
    let query: String
    let signature: String
}

private struct SkillSlashOption: Identifiable, Equatable {
    static let defaultID = "__default_skill_option__"

    let id: String
    let skillID: String?
    let title: String
    let subtitle: String
    let isCurrent: Bool
}

private struct SkillInvocationRow: View {
    let skillName: String
    let statusText: String
    let isRunning: Bool
    let tokens: ThemeTokens

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                    .strokeBorder(tokens.accent.opacity(0.86), lineWidth: 1.4)
                    .frame(width: 17, height: 17)
                Image(systemName: "cube")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tokens.accent)
            }
            Text(skillName)
                .font(.body.weight(.semibold))
                .foregroundStyle(tokens.accent)
                .lineLimit(1)
            Text(statusText)
                .font(.body.weight(.medium))
                .foregroundStyle(tokens.textPrimary)
                .lineLimit(1)
            if isRunning {
                ProgressView()
                    .controlSize(.small)
            }
            Spacer(minLength: 20)
        }
        .padding(.vertical, 6)
    }
}

private struct AssistantProgressRow: View {
    let text: String
    let tokens: ThemeTokens

    var body: some View {
        HStack {
            HStack(spacing: PaperSpacing.sm) {
                ProgressView()
                    .controlSize(.small)
                Text(text)
                    .font(.body)
                    .foregroundStyle(tokens.textSecondary)
            }
            .padding(.vertical, PaperSpacing.sm)

            Spacer(minLength: 24)
        }
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
    let tokens: ThemeTokens
    let rendersMarkdown: Bool
    let isStreaming: Bool
    let isSending: Bool
    let onOpenCitation: (ChatContextTraceEntry) -> Void
    let onRegenerate: (() -> Void)?
    let onEditUserMessage: ((String) -> Void)?
    let onSaveToNote: ((String) -> Void)?
    let onJumpToPage: ((Int) -> Void)?
    var resolveImageURL: ((String) -> URL?)? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var didCopyRecently = false
    @State private var didSaveToNoteRecently = false
    @State private var copyFeedbackToken = 0
    @State private var userExpandedThinking: Bool?
    @State private var isEditingUserDraft = false
    @State private var editedUserContent = ""

    private var shouldShowThinkingContent: Bool {
        if let userExpandedThinking {
            return userExpandedThinking
        }
        return isStreaming
    }

    var body: some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 24)

                VStack(alignment: .trailing, spacing: PaperSpacing.xs) {
                    if isEditingUserDraft {
                        VStack(alignment: .trailing, spacing: 6) {
                            TextEditor(text: $editedUserContent)
                                .font(.body)
                                .frame(minHeight: 54, maxHeight: 140)
                                .scrollContentBackground(.hidden)
                                .padding(6)
                                .background(tokens.backgroundPrimary.opacity(0.65), in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))

                            HStack(spacing: 6) {
                                Button("取消") {
                                    isEditingUserDraft = false
                                }
                                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))

                                Button("保存并重发") {
                                    let trimmed = editedUserContent.trimmingCharacters(in: .whitespacesAndNewlines)
                                    isEditingUserDraft = false
                                    guard !trimmed.isEmpty else { return }
                                    onEditUserMessage?(trimmed)
                                }
                                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                                .disabled(editedUserContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        .frame(minWidth: 220)
                    } else {
                        messageContent
                    }
                }
                .padding(PaperSpacing.md)
                .background(
                    tokens.accentSoft.opacity(colorScheme == .dark ? 0.50 : 0.54),
                    in: RoundedRectangle(cornerRadius: PaperRadius.lg, style: .continuous)
                )
            }
            .overlay(alignment: .topLeading) {
                if isHovering && !isEditingUserDraft {
                    userActionBar
                        .offset(y: -12)
                        .transition(.opacity)
                }
            }
            .zIndex(isHovering ? 2 : 0)
            .onHover { hovering in
                isHovering = hovering
            }
            .paperAnimation(PaperMotion.quick, value: isHovering)
        } else {
            HStack {
                messageContent
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 24)
            }
            .overlay(alignment: .topTrailing) {
                if isHovering {
                    assistantActionBar
                        .offset(y: -12)
                        .transition(.opacity)
                }
            }
            .zIndex(isHovering ? 2 : 0)
            .onHover { hovering in
                isHovering = hovering
            }
            .paperAnimation(PaperMotion.quick, value: isHovering)
        }
    }

    private var messageContent: some View {
        VStack(alignment: .leading, spacing: PaperSpacing.xs) {
            if message.role == .assistant,
               let reasoning = message.reasoningContent?.trimmingCharacters(in: .whitespacesAndNewlines),
               !reasoning.isEmpty {
                thinkingDisclosureCard(reasoning: reasoning)
            }

            if !message.attachments.isEmpty {
                HStack(spacing: 8) {
                    ForEach(message.attachments.filter { $0.kind == .image }) { att in
                        if let url = resolveImageURL?(att.relativePath),
                           let nsImage = ChatImageThumbnailCache.image(for: url) {
                            Image(nsImage: nsImage)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: 220, maxHeight: 160)
                                .clipShape(RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                                        .strokeBorder(tokens.borderDefault, lineWidth: 1)
                                }
                        }
                    }
                }
            }

            if !message.content.isEmpty || message.role == .user || !isStreaming {
                MarkdownMessageText(
                    messageID: message.id,
                    content: message.content,
                    rendersMarkdown: rendersMarkdown,
                    isStreaming: isStreaming,
                    tokens: tokens
                )
                    .font(.body)
                    .foregroundStyle(tokens.textPrimary)
                    .textSelection(.enabled)
                    .environment(\.openURL, OpenURLAction { url in
                        if url.scheme?.lowercased() == "paperreader-page" {
                            let hostPage = url.host.flatMap(Int.init)
                            let pathPage = Int(url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
                            if let page = hostPage ?? pathPage, page > 0 {
                                onJumpToPage?(page - 1)
                                return .handled
                            }
                        }
                        return .systemAction
                    })
            }

            if message.role == .assistant, let trace = message.contextTrace {
                citationChips(trace: trace)
            }
        }
    }

    private func thinkingDisclosureCard(reasoning: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                userExpandedThinking = !shouldShowThinkingContent
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tokens.accent)
                    Text(isStreaming && message.content.isEmpty ? "正在深度思考…" : "思考过程")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tokens.textSecondary)
                    Text("· \(reasoning.count) 字")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(tokens.textTertiary)
                    Spacer()
                    Image(systemName: shouldShowThinkingContent ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tokens.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if shouldShowThinkingContent {
                Text(reasoning)
                    .font(.caption)
                    .foregroundStyle(tokens.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(tokens.accent.opacity(0.45))
                            .frame(width: 2)
                    }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.36 : 0.58), in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                .strokeBorder(tokens.borderSubtle, lineWidth: 1)
        }
    }

    // MARK: - 悬停操作条

    private var userActionBar: some View {
        HStack(spacing: PaperSpacing.xs) {
            Button {
                copyMessageContent()
            } label: {
                Image(systemName: didCopyRecently ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(didCopyRecently ? tokens.success : tokens.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .help("复制问题")

            if !isSending, onEditUserMessage != nil {
                Button {
                    editedUserContent = message.content
                    isEditingUserDraft = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .semibold))
                        Text("编辑重发")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(tokens.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .help("编辑问题并重新发送")
            }
        }
        .background {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
            Capsule(style: .continuous)
                .fill(tokens.backgroundElevated.opacity(colorScheme == .dark ? 0.65 : 0.92))
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(tokens.borderDefault, lineWidth: 1)
        }
        .padding(.top, 2)
        .padding(.leading, 2)
    }

    private var assistantActionBar: some View {
        HStack(spacing: PaperSpacing.xs) {
            Button {
                copyMessageContent()
            } label: {
                HStack(spacing: PaperSpacing.xs) {
                    Image(systemName: didCopyRecently ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                    if didCopyRecently {
                        Text("已复制")
                            .font(.caption2.weight(.semibold))
                    }
                }
                .foregroundStyle(didCopyRecently ? tokens.success : tokens.textSecondary)
                .padding(.horizontal, PaperSpacing.sm)
                .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .help(didCopyRecently ? "已复制到剪贴板" : "复制这条回答")
            .accessibilityLabel(didCopyRecently ? "已复制" : "复制回答")

            if !isSending, let onRegenerate {
                Button {
                    onRegenerate()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tokens.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .help("重新生成回答")
                .accessibilityLabel("重新生成")
            }

            if !isStreaming, let onSaveToNote {
                Button {
                    onSaveToNote(message.content)
                    didSaveToNoteRecently = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        didSaveToNoteRecently = false
                    }
                } label: {
                    Image(systemName: didSaveToNoteRecently ? "checkmark.circle.fill" : "note.text.badge.plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(didSaveToNoteRecently ? tokens.success : tokens.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .help("写入当前笔记")
                .accessibilityLabel("存入笔记")
            }
        }
        .background {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
            Capsule(style: .continuous)
                .fill(tokens.backgroundElevated.opacity(colorScheme == .dark ? 0.58 : 0.88))
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(didCopyRecently ? tokens.success.opacity(0.72) : tokens.borderDefault, lineWidth: 1)
        }
        .padding(.top, 2)
        .padding(.trailing, 2)
    }

    private func copyMessageContent() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(message.content, forType: .string)

        didCopyRecently = true
        copyFeedbackToken += 1
        let token = copyFeedbackToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard copyFeedbackToken == token else {
                return
            }
            didCopyRecently = false
        }
    }

    @ViewBuilder
    private func citationChips(trace: ChatContextTrace) -> some View {
        let citations = prioritizedCitations(from: trace.citationEntries, limit: 4)
        if !citations.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("根据来源")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tokens.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(citations) { entry in
                            Button {
                                onOpenCitation(entry)
                            } label: {
                                HStack(spacing: PaperSpacing.xs) {
                                    Image(systemName: "quote.bubble")
                                    Text(citationLabel(entry))
                                        .lineLimit(1)
                                }
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(tokens.textPrimary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, PaperSpacing.xs)
                                .background(tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.36 : 0.68), in: Capsule(style: .continuous))
                                .fixedSize()
                            }
                            .disabled(entry.pageStart == nil)
                            .help(
                                entry.pageStart == nil
                                    ? "\(citationLabel(entry))（该来源没有页码）"
                                    : "\(citationLabel(entry)) · 点击跳转到引用页"
                            )
                            .accessibilityLabel(citationLabel(entry))
                            .accessibilityHint(entry.pageStart == nil ? "该来源没有页码" : "跳转到引用页")
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(.top, PaperSpacing.xs)
        }
    }

    private func prioritizedCitations(from entries: [ChatContextTraceEntry], limit: Int) -> [ChatContextTraceEntry] {
        struct CitationKey: Hashable {
            let paperID: String?
            let attachmentID: String?
            let pageStart: Int?
            let pageEnd: Int?
            let fallbackID: String?
        }

        let indexed = entries.enumerated().sorted { lhs, rhs in
            let lHasPage = lhs.element.pageStart != nil
            let rHasPage = rhs.element.pageStart != nil
            if lHasPage != rHasPage {
                return lHasPage
            }
            let lRank = citationSourceRank(lhs.element.sourceType)
            let rRank = citationSourceRank(rhs.element.sourceType)
            if lRank != rRank {
                return lRank < rRank
            }
            let lScore = lhs.element.score ?? -Double.infinity
            let rScore = rhs.element.score ?? -Double.infinity
            if lScore != rScore {
                return lScore > rScore
            }
            return lhs.offset < rhs.offset
        }

        var seen = Set<CitationKey>()
        var result: [ChatContextTraceEntry] = []
        result.reserveCapacity(limit)
        for item in indexed {
            let entry = item.element
            let key = CitationKey(
                paperID: entry.paperID,
                attachmentID: entry.attachmentID,
                pageStart: entry.pageStart,
                pageEnd: entry.pageEnd,
                fallbackID: (entry.pageStart == nil && entry.paperID == nil) ? entry.id : nil
            )
            if seen.insert(key).inserted {
                result.append(entry)
                if result.count == limit {
                    break
                }
            }
        }
        return result
    }

    private func citationSourceRank(_ sourceType: ContextSourceType) -> Int {
        switch sourceType {
        case .toolResult: return 0
        case .currentSelection: return 1
        case .retrievedPaperChunk: return 2
        case .currentPageNearbyText: return 3
        case .paperAnnotations: return 4
        default: return 5
        }
    }

    private func citationLabel(_ entry: ChatContextTraceEntry) -> String {
        let title = entry.paperTitle ?? entry.title
        if let start = entry.pageStart, let end = entry.pageEnd {
            let pageText = start == end ? "p.\(start + 1)" : "p.\(start + 1)-\(end + 1)"
            return "\(title) \(pageText)"
        }
        return title
    }
}

private struct MarkdownMessageText: View {
    let messageID: String
    let content: String
    let rendersMarkdown: Bool
    let isStreaming: Bool
    let tokens: ThemeTokens
    @State private var cachedContent: CachedMarkdownContent
    @State private var pendingParseTask: Task<Void, Never>?

    init(
        messageID: String,
        content: String,
        rendersMarkdown: Bool = true,
        isStreaming: Bool = false,
        tokens: ThemeTokens
    ) {
        self.messageID = messageID
        self.content = content
        self.rendersMarkdown = rendersMarkdown
        self.isStreaming = isStreaming
        self.tokens = tokens
        _cachedContent = State(wrappedValue: CachedMarkdownContent(
            messageID: messageID,
            content: content,
            rendersMarkdown: rendersMarkdown
        ))
    }

    var body: some View {
        renderedContent
            .onChange(of: messageID) { newMessageID in
                pendingParseTask?.cancel()
                pendingParseTask = nil
                guard cachedContent.messageID != newMessageID else {
                    return
                }
                cachedContent = CachedMarkdownContent(
                    messageID: newMessageID,
                    content: content,
                    rendersMarkdown: rendersMarkdown
                )
            }
            .onChange(of: content) { newContent in
                guard rendersMarkdown else {
                    pendingParseTask?.cancel()
                    pendingParseTask = nil
                    return
                }
                if !isStreaming || cachedContent.blocks.isEmpty {
                    pendingParseTask?.cancel()
                    pendingParseTask = nil
                    cachedContent = CachedMarkdownContent(
                        messageID: messageID,
                        content: newContent,
                        rendersMarkdown: true
                    )
                    return
                }
                let targetMessageID = messageID
                pendingParseTask?.cancel()
                pendingParseTask = Task {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    guard !Task.isCancelled else {
                        return
                    }
                    await MainActor.run {
                        cachedContent = CachedMarkdownContent(
                            messageID: targetMessageID,
                            content: newContent,
                            rendersMarkdown: true
                        )
                    }
                }
            }
            .onChange(of: isStreaming) { streaming in
                guard !streaming else {
                    return
                }
                pendingParseTask?.cancel()
                pendingParseTask = nil
                guard rendersMarkdown else {
                    return
                }
                cachedContent = CachedMarkdownContent(
                    messageID: messageID,
                    content: content,
                    rendersMarkdown: true
                )
            }
            .onChange(of: rendersMarkdown) { shouldRenderMarkdown in
                pendingParseTask?.cancel()
                pendingParseTask = nil
                guard shouldRenderMarkdown else {
                    return
                }
                cachedContent = CachedMarkdownContent(
                    messageID: messageID,
                    content: content,
                    rendersMarkdown: true
                )
            }
            .onDisappear {
                pendingParseTask?.cancel()
                pendingParseTask = nil
            }
    }

    @ViewBuilder
    private var renderedContent: some View {
        if rendersMarkdown, cachedContent.messageID == messageID, !cachedContent.blocks.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(cachedContent.blocks) { block in
                    markdownBlock(block)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(content)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func markdownBlock(_ block: MarkdownMessageBlock) -> some View {
        switch block.kind {
        case let .paragraph(text):
            inlineText(text)
                .fixedSize(horizontal: false, vertical: true)
        case let .heading(level, text):
            inlineText(text)
                .font(headingFont(for: level).weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, level <= 2 ? 3 : 1)
        case .horizontalRule:
            Rectangle()
                .fill(tokens.borderStrong)
                .frame(height: 1)
                .padding(.vertical, PaperSpacing.xs)
        case let .unorderedListItem(indent, text):
            HStack(alignment: .top, spacing: 6) {
                Text("•")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(tokens.textSecondary)
                    .frame(width: 14, alignment: .center)
                inlineText(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 12)
        case let .orderedListItem(indent, number, text):
            HStack(alignment: .top, spacing: 6) {
                Text("\(number).")
                    .monospacedDigit()
                    .foregroundStyle(tokens.textSecondary)
                    .frame(width: max(22, CGFloat(number.count + 1) * 8), alignment: .trailing)
                inlineText(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 12)
        case let .blockquote(text):
            inlineText(text)
                .foregroundStyle(tokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, PaperSpacing.md)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(tokens.borderStrong)
                        .frame(width: 3)
                }
        case let .codeBlock(language, code):
            VStack(alignment: .leading, spacing: 5) {
                if let language {
                    Text(language)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tokens.textSecondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code.isEmpty ? " " : code)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(tokens.textPrimary)
                        .padding(PaperSpacing.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(tokens.backgroundSecondary.opacity(0.62), in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
        case let .mathBlock(latex):
            MarkdownMathBlockView(latex: latex, tokens: tokens)
        case let .table(headers, alignments, rows):
            MarkdownTableView(
                headers: headers,
                alignments: alignments,
                rows: rows,
                tokens: tokens
            )
        }
    }

    private func inlineText(_ text: MarkdownInlineContent) -> Text {
        if let attributedContent = text.attributedContent {
            return Text(attributedContent)
        }
        return Text(text.rawText)
    }

    private func headingFont(for level: Int) -> Font {
        switch level {
        case 1:
            return .title3
        case 2:
            return .headline
        default:
            return .subheadline
        }
    }
}

enum MarkdownTableAlignment {
    case leading
    case center
    case trailing

    var swiftUIAlignment: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

private struct MarkdownTableView: View {
    let headers: [MarkdownInlineContent]
    let alignments: [MarkdownTableAlignment]
    let rows: [[MarkdownInlineContent]]
    let tokens: ThemeTokens
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { colIndex, header in
                        cellView(
                            header,
                            alignment: alignment(for: colIndex),
                            isHeader: true,
                            isLastColumn: colIndex == headers.count - 1
                        )
                    }
                }
                .background(tokens.backgroundElevated.opacity(colorScheme == .dark ? 0.55 : 0.85))

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    Rectangle()
                        .fill(tokens.borderSubtle)
                        .frame(height: 1)
                        .gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        ForEach(0..<headers.count, id: \.self) { colIndex in
                            let cell = colIndex < row.count ? row[colIndex] : MarkdownInlineContent("")
                            cellView(
                                cell,
                                alignment: alignment(for: colIndex),
                                isHeader: false,
                                isLastColumn: colIndex == headers.count - 1
                            )
                        }
                    }
                    .background(
                        rowIndex.isMultiple(of: 2)
                            ? Color.clear
                            : tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.22 : 0.35)
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                    .strokeBorder(tokens.borderDefault, lineWidth: 1)
            }
        }
    }

    private func alignment(for column: Int) -> MarkdownTableAlignment {
        guard column < alignments.count else { return .leading }
        return alignments[column]
    }

    private func cellView(
        _ cell: MarkdownInlineContent,
        alignment: MarkdownTableAlignment,
        isHeader: Bool,
        isLastColumn: Bool
    ) -> some View {
        let content: Text = {
            if let attr = cell.attributedContent {
                return Text(attr)
            }
            return Text(cell.rawText)
        }()
        return content
            .font(isHeader ? .caption.weight(.semibold) : .caption)
            .foregroundStyle(tokens.textPrimary)
            .multilineTextAlignment(alignment == .center ? .center : (alignment == .trailing ? .trailing : .leading))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minWidth: 72, maxWidth: 220, maxHeight: .infinity, alignment: alignment.swiftUIAlignment)
            .gridColumnAlignment(alignment.horizontalAlignment)
            .textSelection(.enabled)
            .overlay(alignment: .trailing) {
                if !isLastColumn {
                    Rectangle()
                        .fill(tokens.borderSubtle.opacity(0.65))
                        .frame(width: 1)
                }
            }
    }
}

struct MarkdownMessageBlock: Identifiable {
    let id: Int
    let kind: Kind

    fileprivate init(id: Int, draft: MarkdownMessageBlockDraft) {
        self.id = id
        switch draft {
        case let .paragraph(text):
            kind = .paragraph(MarkdownInlineContent(text))
        case let .heading(level, text):
            kind = .heading(level: level, text: MarkdownInlineContent(text))
        case .horizontalRule:
            kind = .horizontalRule
        case let .unorderedListItem(indent, text):
            kind = .unorderedListItem(indent: indent, text: MarkdownInlineContent(text))
        case let .orderedListItem(indent, number, text):
            kind = .orderedListItem(indent: indent, number: number, text: MarkdownInlineContent(text))
        case let .blockquote(text):
            kind = .blockquote(MarkdownInlineContent(text))
        case let .codeBlock(language, code):
            kind = .codeBlock(language: language, code: code)
        case let .mathBlock(latex):
            kind = .mathBlock(latex)
        case let .table(headers, alignments, rows):
            kind = .table(
                headers: headers.map(MarkdownInlineContent.init),
                alignments: alignments,
                rows: rows.map { $0.map(MarkdownInlineContent.init) }
            )
        }
    }

    enum Kind {
        case paragraph(MarkdownInlineContent)
        case heading(level: Int, text: MarkdownInlineContent)
        case horizontalRule
        case unorderedListItem(indent: Int, text: MarkdownInlineContent)
        case orderedListItem(indent: Int, number: String, text: MarkdownInlineContent)
        case blockquote(MarkdownInlineContent)
        case codeBlock(language: String?, code: String)
        case mathBlock(String)
        case table(headers: [MarkdownInlineContent], alignments: [MarkdownTableAlignment], rows: [[MarkdownInlineContent]])
    }
}

struct MarkdownInlineContent {
    let rawText: String
    let attributedContent: AttributedString?

    init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        rawText = LatexInlineConverter.formatMarkdownPreservingLinksAndCode(trimmed)
        attributedContent = try? AttributedString(
            markdown: rawText,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        )
    }
}

private enum MarkdownMessageBlockDraft {
    case paragraph(String)
    case heading(level: Int, text: String)
    case horizontalRule
    case unorderedListItem(indent: Int, text: String)
    case orderedListItem(indent: Int, number: String, text: String)
    case blockquote(String)
    case codeBlock(language: String?, code: String)
    case mathBlock(String)
    case table(headers: [String], alignments: [MarkdownTableAlignment], rows: [[String]])
}

enum MarkdownMessageParser {
    static func parse(_ content: String) -> [MarkdownMessageBlock] {
        let normalizedContent = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalizedContent.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var drafts: [MarkdownMessageBlockDraft] = []
        var paragraphLines: [String] = []
        var quoteLines: [String] = []
        var codeFence: String?
        var codeLanguage: String?
        var codeLines: [String] = []
        var mathEndMarker: String?
        var mathLines: [String] = []

        func flushParagraph() {
            let text = paragraphLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                drafts.append(.paragraph(text))
            }
            paragraphLines.removeAll()
        }

        func flushQuote() {
            let text = quoteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                drafts.append(.blockquote(text))
            }
            quoteLines.removeAll()
        }

        func flushTextBlocks() {
            flushParagraph()
            flushQuote()
        }

        var lineIndex = 0
        while lineIndex < lines.count {
            let line = lines[lineIndex]
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)

            if let activeFence = codeFence {
                if trimmedLine.hasPrefix(activeFence) {
                    drafts.append(.codeBlock(language: codeLanguage, code: codeLines.joined(separator: "\n")))
                    codeFence = nil
                    codeLanguage = nil
                    codeLines.removeAll()
                } else {
                    codeLines.append(line)
                }
                lineIndex += 1
                continue
            }

            if let endMarker = mathEndMarker {
                if let range = trimmedLine.range(of: endMarker) {
                    let prefix = String(trimmedLine[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                    let suffix = String(trimmedLine[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if !prefix.isEmpty {
                        mathLines.append(prefix)
                    }
                    if endMarker.hasPrefix("\\end{") {
                        mathLines.append(endMarker)
                    }
                    let latex = mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !latex.isEmpty {
                        drafts.append(.mathBlock(latex))
                    }
                    mathEndMarker = nil
                    mathLines.removeAll()
                    if !suffix.isEmpty, suffix.count < line.count {
                        lines[lineIndex] = suffix
                        continue
                    }
                } else {
                    mathLines.append(line)
                }
                lineIndex += 1
                continue
            }

            if let fence = codeFenceStart(from: trimmedLine) {
                flushTextBlocks()
                codeFence = fence.marker
                codeLanguage = fence.language
                lineIndex += 1
                continue
            }

            if let singleMath = singleLineDisplayMath(from: trimmedLine) {
                flushTextBlocks()
                if !singleMath.latex.isEmpty {
                    drafts.append(.mathBlock(singleMath.latex))
                }
                if !singleMath.trailing.isEmpty, singleMath.trailing.count < line.count {
                    lines[lineIndex] = singleMath.trailing
                    continue
                }
                lineIndex += 1
                continue
            }

            if let mathStart = multiLineDisplayMathStart(from: trimmedLine) {
                flushTextBlocks()
                mathEndMarker = mathStart.endMarker
                if !mathStart.initialContent.isEmpty {
                    mathLines.append(mathStart.initialContent)
                }
                lineIndex += 1
                continue
            }

            if trimmedLine.contains("|"),
               lineIndex + 1 < lines.count,
               let alignments = parseTableSeparatorRow(lines[lineIndex + 1]) {
                let headers = splitTableRow(trimmedLine)
                if !headers.isEmpty {
                    flushTextBlocks()
                    var rows: [[String]] = []
                    lineIndex += 2
                    while lineIndex < lines.count {
                        let rowLine = lines[lineIndex].trimmingCharacters(in: .whitespaces)
                        guard !rowLine.isEmpty, rowLine.contains("|") else {
                            break
                        }
                        rows.append(splitTableRow(rowLine))
                        lineIndex += 1
                    }
                    drafts.append(.table(headers: headers, alignments: alignments, rows: rows))
                    continue
                }
            }

            if trimmedLine.isEmpty {
                flushTextBlocks()
                lineIndex += 1
                continue
            }

            if isHorizontalRule(trimmedLine) {
                flushTextBlocks()
                drafts.append(.horizontalRule)
                lineIndex += 1
                continue
            }

            if let heading = heading(from: line) {
                flushTextBlocks()
                drafts.append(.heading(level: heading.level, text: heading.text))
                lineIndex += 1
                continue
            }

            if let quote = blockquote(from: line) {
                flushParagraph()
                quoteLines.append(quote)
                lineIndex += 1
                continue
            } else {
                flushQuote()
            }

            if let item = unorderedListItem(from: line) {
                flushTextBlocks()
                drafts.append(.unorderedListItem(indent: item.indent, text: item.text))
                lineIndex += 1
                continue
            }

            if let item = orderedListItem(from: line) {
                flushTextBlocks()
                drafts.append(.orderedListItem(indent: item.indent, number: item.number, text: item.text))
                lineIndex += 1
                continue
            }

            paragraphLines.append(line)
            lineIndex += 1
        }

        if codeFence != nil {
            drafts.append(.codeBlock(language: codeLanguage, code: codeLines.joined(separator: "\n")))
        }
        if mathEndMarker != nil {
            let latex = mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !latex.isEmpty {
                drafts.append(.mathBlock(latex))
            }
        }
        flushTextBlocks()

        return drafts.enumerated().map { offset, draft in
            MarkdownMessageBlock(id: offset, draft: draft)
        }
    }

    private static func singleLineDisplayMath(from trimmedLine: String) -> (latex: String, trailing: String)? {
        if trimmedLine.hasPrefix("$$") {
            let searchStart = trimmedLine.index(trimmedLine.startIndex, offsetBy: 2)
            if let closeRange = trimmedLine.range(of: "$$", range: searchStart..<trimmedLine.endIndex) {
                let inner = String(trimmedLine[searchStart..<closeRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let trailing = String(trimmedLine[closeRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                return (inner, trailing)
            }
        }
        if trimmedLine.hasPrefix("\\[") {
            let searchStart = trimmedLine.index(trimmedLine.startIndex, offsetBy: 2)
            if let closeRange = trimmedLine.range(of: "\\]", range: searchStart..<trimmedLine.endIndex) {
                let inner = String(trimmedLine[searchStart..<closeRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let trailing = String(trimmedLine[closeRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                return (inner, trailing)
            }
        }
        if trimmedLine.hasPrefix("\\begin{"),
           let braceClose = trimmedLine.firstIndex(of: "}") {
            let env = String(trimmedLine[trimmedLine.index(trimmedLine.startIndex, offsetBy: 7)..<braceClose])
            let endMarker = "\\end{\(env)}"
            if let closeRange = trimmedLine.range(of: endMarker, range: braceClose..<trimmedLine.endIndex) {
                let latex = String(trimmedLine[..<closeRange.upperBound]).trimmingCharacters(in: .whitespaces)
                let trailing = String(trimmedLine[closeRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                return (latex, trailing)
            }
        }
        return nil
    }

    private static func multiLineDisplayMathStart(from trimmedLine: String) -> (endMarker: String, initialContent: String)? {
        if trimmedLine.hasPrefix("$$") {
            let rest = String(trimmedLine.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return ("$$", rest)
        }
        if trimmedLine.hasPrefix("\\[") {
            let rest = String(trimmedLine.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return ("\\]", rest)
        }
        if trimmedLine.hasPrefix("\\begin{"),
           let braceClose = trimmedLine.firstIndex(of: "}") {
            let env = String(trimmedLine[trimmedLine.index(trimmedLine.startIndex, offsetBy: 7)..<braceClose])
            let mathEnvs: Set<String> = ["equation", "equation*", "align", "align*", "aligned", "gather", "gather*", "pmatrix", "bmatrix", "cases"]
            if mathEnvs.contains(env) {
                return ("\\end{\(env)}", trimmedLine)
            }
        }
        return nil
    }

    static func splitTableRow(_ trimmedLine: String) -> [String] {
        let chars = Array(trimmedLine)
        var index = 0
        if chars.first == "|" {
            index = 1
        }
        var cells: [String] = []
        var current = ""
        var codeTickCount = 0
        var dollarMathCount = 0
        var inParenMath = false
        var endedWithDelimiter = false

        while index < chars.count {
            let ch = chars[index]
            if ch == "\\", index + 1 < chars.count {
                let next = chars[index + 1]
                if codeTickCount == 0 && next == "|" {
                    current.append("|")
                } else {
                    if codeTickCount == 0 && dollarMathCount == 0 {
                        if next == "(" {
                            inParenMath = true
                        } else if next == ")" {
                            inParenMath = false
                        }
                    }
                    current.append(ch)
                    current.append(next)
                }
                endedWithDelimiter = false
                index += 2
                continue
            }
            if ch == "`", dollarMathCount == 0, !inParenMath {
                var run = 0
                while index + run < chars.count, chars[index + run] == "`" {
                    current.append("`")
                    run += 1
                }
                if codeTickCount == 0 {
                    codeTickCount = run
                } else if codeTickCount == run {
                    codeTickCount = 0
                }
                endedWithDelimiter = false
                index += run
                continue
            }
            if ch == "$", codeTickCount == 0, !inParenMath {
                var run = 0
                while index + run < chars.count, chars[index + run] == "$", run < 2 {
                    current.append("$")
                    run += 1
                }
                if dollarMathCount == 0 {
                    dollarMathCount = run
                } else if dollarMathCount == run {
                    dollarMathCount = 0
                }
                endedWithDelimiter = false
                index += run
                continue
            }
            if ch == "|", codeTickCount == 0, dollarMathCount == 0, !inParenMath {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                endedWithDelimiter = true
                index += 1
                continue
            }
            current.append(ch)
            endedWithDelimiter = false
            index += 1
        }

        let trailingCell = current.trimmingCharacters(in: .whitespaces)
        if !endedWithDelimiter || !trailingCell.isEmpty {
            cells.append(trailingCell)
        }
        return cells
    }

    private static func parseTableSeparatorRow(_ line: String) -> [MarkdownTableAlignment]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") && trimmed.contains("-") else {
            return nil
        }
        let cells = splitTableRow(trimmed)
        guard !cells.isEmpty else { return nil }
        var alignments: [MarkdownTableAlignment] = []
        for cell in cells {
            guard !cell.isEmpty else { return nil }
            let startsColon = cell.hasPrefix(":")
            let endsColon = cell.hasSuffix(":")
            let middle = cell.dropFirst(startsColon ? 1 : 0).dropLast(endsColon ? 1 : 0)
            guard !middle.isEmpty, middle.allSatisfy({ $0 == "-" }) else {
                return nil
            }
            if startsColon && endsColon {
                alignments.append(.center)
            } else if endsColon {
                alignments.append(.trailing)
            } else {
                alignments.append(.leading)
            }
        }
        return alignments
    }

    private static func codeFenceStart(from trimmedLine: String) -> (marker: String, language: String?)? {
        guard let first = trimmedLine.first, first == "`" || first == "~" else {
            return nil
        }
        let markerCount = trimmedLine.prefix { $0 == first }.count
        guard markerCount >= 3 else {
            return nil
        }
        let marker = String(repeating: String(first), count: markerCount)
        let language = String(trimmedLine.dropFirst(markerCount)).trimmingCharacters(in: .whitespaces)
        return (marker, language.isEmpty ? nil : language)
    }

    private static func isHorizontalRule(_ trimmedLine: String) -> Bool {
        let compactLine = trimmedLine.filter { !$0.isWhitespace }
        guard compactLine.count >= 3, let first = compactLine.first, first == "-" || first == "*" || first == "_" else {
            return false
        }
        return compactLine.allSatisfy { $0 == first }
    }

    private static func heading(from line: String) -> (level: Int, text: String)? {
        let trimmedLine = line.trimmingCharacters(in: .whitespaces)
        let level = trimmedLine.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else {
            return nil
        }
        let afterHashes = trimmedLine.dropFirst(level)
        guard afterHashes.first?.isWhitespace == true else {
            return nil
        }
        var text = String(afterHashes).trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") {
            text.removeLast()
        }
        text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            return nil
        }
        return (level, text)
    }

    private static func blockquote(from line: String) -> String? {
        let trimmedLine = line.trimmingCharacters(in: .whitespaces)
        guard trimmedLine.hasPrefix(">") else {
            return nil
        }
        return String(trimmedLine.dropFirst()).trimmingCharacters(in: .whitespaces)
    }

    private static func unorderedListItem(from line: String) -> (indent: Int, text: String)? {
        let leadingWhitespace = line.prefix { $0 == " " || $0 == "\t" }
        let rest = line.dropFirst(leadingWhitespace.count)
        guard let marker = rest.first, marker == "-" || marker == "*" || marker == "+" else {
            return nil
        }
        let afterMarker = rest.dropFirst()
        guard afterMarker.first?.isWhitespace == true else {
            return nil
        }
        let text = String(afterMarker).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            return nil
        }
        return (indentationLevel(for: leadingWhitespace), text)
    }

    private static func orderedListItem(from line: String) -> (indent: Int, number: String, text: String)? {
        let leadingWhitespace = line.prefix { $0 == " " || $0 == "\t" }
        let rest = line.dropFirst(leadingWhitespace.count)
        let digits = rest.prefix { $0.isNumber }
        guard !digits.isEmpty else {
            return nil
        }
        let afterDigits = rest.dropFirst(digits.count)
        guard let marker = afterDigits.first, marker == "." || marker == ")" else {
            return nil
        }
        let afterMarker = afterDigits.dropFirst()
        guard afterMarker.first?.isWhitespace == true else {
            return nil
        }
        let text = String(afterMarker).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            return nil
        }
        return (indentationLevel(for: leadingWhitespace), String(digits), text)
    }

    private static func indentationLevel(for whitespace: Substring) -> Int {
        let width = whitespace.reduce(0) { partialResult, character in
            partialResult + (character == "\t" ? 2 : 1)
        }
        return min(width / 2, 4)
    }
}

private struct MessageListScrollRequest: Equatable {
    let id: Int
    let animated: Bool
    let force: Bool

    init(id: Int, animated: Bool, force: Bool = false) {
        self.id = id
        self.animated = animated
        self.force = force
    }
}

private struct MessageListAppKitScrollView<Content: View>: NSViewRepresentable {
    let threshold: CGFloat
    let scrollRequest: MessageListScrollRequest
    let pinsToBottom: Bool
    let onNearBottomChanged: (Bool) -> Void
    let onUserScrolledAwayFromBottom: () -> Void
    let content: Content

    init(
        threshold: CGFloat,
        scrollRequest: MessageListScrollRequest,
        pinsToBottom: Bool,
        onNearBottomChanged: @escaping (Bool) -> Void,
        onUserScrolledAwayFromBottom: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.threshold = threshold
        self.scrollRequest = scrollRequest
        self.pinsToBottom = pinsToBottom
        self.onNearBottomChanged = onNearBottomChanged
        self.onUserScrolledAwayFromBottom = onUserScrolledAwayFromBottom
        self.content = content()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            threshold: threshold,
            scrollRequest: scrollRequest,
            pinsToBottom: pinsToBottom,
            onNearBottomChanged: onNearBottomChanged,
            onUserScrolledAwayFromBottom: onUserScrolledAwayFromBottom
        )
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = MessageListNSScrollView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.onUserScrollStarted = { [weak coordinator = context.coordinator] in
            coordinator?.handleUserScrollStarted()
        }
        scrollView.onUserScrollUpdated = { [weak coordinator = context.coordinator] in
            coordinator?.handleUserScrollUpdated()
        }

        let documentView = FlippedDocumentView()
        documentView.postsFrameChangedNotifications = true
        scrollView.documentView = documentView

        // 仅使用单个 NSHostingView 承载与测高，避免离屏 NSHostingController 重复渲染整棵消息树
        let hostingView = ScrollForwardingHostingView(rootView: content)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        hostingView.onScrollWheel = { [weak scrollView] event in
            scrollView?.scrollWheel(with: event)
        }
        documentView.addSubview(hostingView)
        let widthConstraint = hostingView.widthAnchor.constraint(equalToConstant: 1)
        NSLayoutConstraint.activate([
            hostingView.topAnchor.constraint(equalTo: documentView.topAnchor),
            hostingView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            widthConstraint
        ])

        context.coordinator.install(
            scrollView: scrollView,
            documentView: documentView,
            hostingView: hostingView,
            hostingWidthConstraint: widthConstraint
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.threshold = threshold
        context.coordinator.scrollRequest = scrollRequest
        context.coordinator.pinsToBottom = pinsToBottom
        context.coordinator.onNearBottomChanged = onNearBottomChanged
        context.coordinator.onUserScrolledAwayFromBottom = onUserScrolledAwayFromBottom
        context.coordinator.updateContent(content)
    }

    @MainActor
    final class Coordinator: NSObject {
        var threshold: CGFloat
        var scrollRequest: MessageListScrollRequest
        var pinsToBottom: Bool
        var onNearBottomChanged: (Bool) -> Void
        var onUserScrolledAwayFromBottom: () -> Void
        private weak var scrollView: NSScrollView?
        private weak var documentView: FlippedDocumentView?
        private weak var hostingView: ScrollForwardingHostingView<Content>?
        private var hostingWidthConstraint: NSLayoutConstraint?
        private var handledScrollRequestID = 0
        private var lastNearBottom: Bool?
        private var lastClipViewSize: CGSize = .zero
        private var userDetachedFromBottom = false
        nonisolated(unsafe) private var immediateScrollWorkItem: DispatchWorkItem?
        nonisolated(unsafe) private var settledScrollWorkItem: DispatchWorkItem?

        init(
            threshold: CGFloat,
            scrollRequest: MessageListScrollRequest,
            pinsToBottom: Bool,
            onNearBottomChanged: @escaping (Bool) -> Void,
            onUserScrolledAwayFromBottom: @escaping () -> Void
        ) {
            self.threshold = threshold
            self.scrollRequest = scrollRequest
            self.pinsToBottom = pinsToBottom
            self.onNearBottomChanged = onNearBottomChanged
            self.onUserScrolledAwayFromBottom = onUserScrolledAwayFromBottom
        }

        deinit {
            immediateScrollWorkItem?.cancel()
            settledScrollWorkItem?.cancel()
            NotificationCenter.default.removeObserver(self)
        }

        func install(
            scrollView: NSScrollView,
            documentView: FlippedDocumentView,
            hostingView: ScrollForwardingHostingView<Content>,
            hostingWidthConstraint: NSLayoutConstraint
        ) {
            self.scrollView = scrollView
            self.documentView = documentView
            self.hostingView = hostingView
            self.hostingWidthConstraint = hostingWidthConstraint
            lastClipViewSize = scrollView.contentView.bounds.size

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(boundsDidChange),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(documentFrameDidChange),
                name: NSView.frameDidChangeNotification,
                object: documentView
            )
            resizeDocument()
            scheduleScrollToBottom(animated: false, force: true)
        }

        func updateContent(_ content: Content) {
            hostingView?.rootView = content
            let previousHeight = documentView?.frame.height ?? 0
            let currentHeight = resizeDocument()
            guard !handleScrollRequest() else {
                return
            }

            let contentGrew = currentHeight > previousHeight + 0.5
            if contentGrew && pinsToBottom && !userDetachedFromBottom {
                scheduleScrollToBottom(animated: false)
            } else {
                updateNearBottom()
            }
        }

        @discardableResult
        func handleScrollRequest() -> Bool {
            guard scrollRequest.id != handledScrollRequestID else {
                return false
            }
            handledScrollRequestID = scrollRequest.id
            if scrollRequest.force {
                userDetachedFromBottom = false
                scheduleScrollToBottom(animated: scrollRequest.animated, force: true)
                return true
            }
            guard pinsToBottom && !userDetachedFromBottom else {
                updateNearBottom()
                return false
            }
            scheduleScrollToBottom(animated: scrollRequest.animated, force: false)
            return true
        }

        func handleUserScrollStarted() {
            immediateScrollWorkItem?.cancel()
            immediateScrollWorkItem = nil
            settledScrollWorkItem?.cancel()
            settledScrollWorkItem = nil
            userDetachedFromBottom = true
            lastNearBottom = false
            onUserScrolledAwayFromBottom()
        }

        func handleUserScrollUpdated() {
            updateNearBottom()
        }

        @objc private func boundsDidChange() {
            let clipViewSize = scrollView?.contentView.bounds.size ?? .zero
            let didVisibleSizeChange = abs(clipViewSize.width - lastClipViewSize.width) > 0.5
                || abs(clipViewSize.height - lastClipViewSize.height) > 0.5
            lastClipViewSize = clipViewSize
            if didVisibleSizeChange {
                resizeDocument()
            }

            if didVisibleSizeChange && pinsToBottom && !userDetachedFromBottom {
                scheduleScrollToBottom(animated: false)
            } else {
                updateNearBottom()
            }
        }

        @objc private func documentFrameDidChange() {
            updateNearBottom()
        }

        @discardableResult
        private func resizeDocument() -> CGFloat {
            guard let scrollView, let documentView, let hostingView else {
                return 0
            }

            let width = max(scrollView.contentView.bounds.width, 1)
            if let hostingWidthConstraint, abs(hostingWidthConstraint.constant - width) > 0.5 {
                hostingWidthConstraint.constant = width
            }
            hostingView.layoutSubtreeIfNeeded()
            let fittingHeight = hostingView.fittingSize.height
            let height = max(ceil(fittingHeight), scrollView.contentView.bounds.height)
            let nextSize = NSSize(width: width, height: height)

            if documentView.frame.size != nextSize {
                documentView.setFrameSize(nextSize)
            }
            return nextSize.height
        }

        private func scheduleScrollToBottom(animated: Bool, force: Bool = false) {
            guard force || !userDetachedFromBottom else {
                updateNearBottom()
                return
            }

            if force {
                userDetachedFromBottom = false
            }
            immediateScrollWorkItem?.cancel()
            settledScrollWorkItem?.cancel()
            scrollToBottom(animated: animated)
            let immediate = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, !self.userDetachedFromBottom else {
                        return
                    }
                    self.resizeDocument()
                    self.scrollToBottom(animated: animated)
                }
            }
            let settled = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, !self.userDetachedFromBottom else {
                        return
                    }
                    self.resizeDocument()
                    self.scrollToBottom(animated: false)
                }
            }
            immediateScrollWorkItem = immediate
            settledScrollWorkItem = settled
            DispatchQueue.main.async(execute: immediate)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: settled)
        }

        private func scrollToBottom(animated: Bool) {
            guard let scrollView, let documentView else {
                return
            }

            let clipView = scrollView.contentView
            let documentHeight = documentView.frame.height
            let visibleHeight = clipView.bounds.height
            let targetY = max(0, documentHeight - visibleHeight)
            let targetOrigin = NSPoint(x: 0, y: targetY)

            if animated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    clipView.animator().setBoundsOrigin(targetOrigin)
                } completionHandler: { [weak self, weak scrollView, weak clipView] in
                    DispatchQueue.main.async {
                        guard let scrollView, let clipView else {
                            return
                        }
                        scrollView.reflectScrolledClipView(clipView)
                        self?.updateNearBottom(force: true)
                    }
                }
            } else {
                clipView.setBoundsOrigin(targetOrigin)
                scrollView.reflectScrolledClipView(clipView)
                updateNearBottom(force: true)
            }
        }

        private func updateNearBottom() {
            updateNearBottom(force: false)
        }

        private func updateNearBottom(force: Bool) {
            guard let scrollView, let documentView else {
                return
            }

            let visibleMaxY = scrollView.contentView.bounds.maxY
            let distanceToBottom = max(0, documentView.frame.height - visibleMaxY)
            let canScroll = documentView.frame.height > scrollView.contentView.bounds.height + 1
            let activeThreshold = userDetachedFromBottom ? 1 : threshold
            let nearBottom = !canScroll || distanceToBottom <= activeThreshold
            if nearBottom {
                userDetachedFromBottom = false
            }

            guard force || lastNearBottom != nearBottom else {
                return
            }
            lastNearBottom = nearBottom
            onNearBottomChanged(nearBottom)
        }
    }

    @MainActor
    final class ScrollForwardingHostingView<HostedContent: View>: NSHostingView<HostedContent> {
        var onScrollWheel: ((NSEvent) -> Void)?

        override func scrollWheel(with event: NSEvent) {
            if let onScrollWheel {
                onScrollWheel(event)
            } else {
                super.scrollWheel(with: event)
            }
        }
    }

    @MainActor
    final class MessageListNSScrollView: NSScrollView {
        var onUserScrollStarted: (() -> Void)?
        var onUserScrollUpdated: (() -> Void)?

        override func tile() {
            if scrollerStyle != .overlay {
                scrollerStyle = .overlay
            }
            if !autohidesScrollers {
                autohidesScrollers = true
            }
            super.tile()
        }

        override func scrollWheel(with event: NSEvent) {
            let beforeY = contentView.bounds.minY
            let maxY = max(0, (documentView?.frame.height ?? 0) - contentView.bounds.height)
            let isVerticalDominant = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
            let startedUpwardGesture = isVerticalDominant
                && event.scrollingDeltaY > 0.5
                && event.momentumPhase == []
                && event.phase != []
                && maxY > 1
            if startedUpwardGesture {
                onUserScrollStarted?()
            }
            super.scrollWheel(with: event)
            let afterY = contentView.bounds.minY
            if !startedUpwardGesture && afterY < maxY - 1 && afterY < beforeY - 0.5 {
                onUserScrollStarted?()
            }
            onUserScrollUpdated?()
        }
    }

    @MainActor
    final class FlippedDocumentView: NSView {
        override var isFlipped: Bool {
            true
        }
    }
}

private struct CachedMarkdownContent {
    let messageID: String
    let blocks: [MarkdownMessageBlock]

    init(messageID: String, content: String, rendersMarkdown: Bool) {
        self.messageID = messageID
        blocks = rendersMarkdown ? MarkdownMessageParser.parse(content) : []
    }
}

private struct ModelPickerHeaderCardButton: View {
    let effortTitle: String
    let modelTitle: String
    let tokens: ThemeTokens
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        Button(action: action) {
            VStack(spacing: 3) {
                Text(effortTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tokens.reasoningAccent)
                    .lineLimit(1)

                HStack(spacing: 3) {
                    Text(modelTitle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(tokens.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                tokens.backgroundSecondary.opacity(isHovering ? (colorScheme == .dark ? 0.92 : 0.96) : (colorScheme == .dark ? 0.68 : 0.78)),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    isHovering ? tokens.borderDefault : tokens.borderSubtle,
                    lineWidth: 1
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .paperAnimation(PaperMotion.quick, value: isHovering)
        .help("点击展开所有已配置模型")
        .accessibilityLabel("切换模型，当前为 \(modelTitle)")
    }
}

private struct ModelPickerOptionRow: View {
    let modelName: String
    let providerName: String?
    let isSelected: Bool
    let tokens: ThemeTokens
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)

        Button(action: action) {
            HStack(spacing: 8) {
                Text(modelName)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let providerName {
                    Text(providerName)
                        .font(.caption2)
                        .foregroundStyle(tokens.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tokens.reasoningAccent)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                tokens.accentSoft.opacity(
                    isHovering
                        ? (colorScheme == .dark ? 0.34 : 0.50)
                        : (isSelected ? (colorScheme == .dark ? 0.16 : 0.24) : 0)
                ),
                in: shape
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .paperAnimation(PaperMotion.quick, value: isHovering)
    }
}

private struct ThinkingEffortCapsuleSlider: View {
    let effort: LLMThinkingEffort
    let tokens: ThemeTokens
    let onSelectEffort: (LLMThinkingEffort) -> Void
    @Environment(\.colorScheme) private var colorScheme

    private let trackHeight: CGFloat = 30
    private let thumbDiameter: CGFloat = 26
    private let edgeInset: CGFloat = 2

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, trackHeight)
            let thumbCenterX = ThinkingEffortSliderGeometry.thumbCenterX(
                for: effort,
                trackWidth: width,
                thumbDiameter: thumbDiameter,
                edgeInset: edgeInset
            )
            let fillWidth = min(width, thumbCenterX + thumbDiameter / 2 + edgeInset)

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.88 : 0.92))

                Capsule(style: .continuous)
                    .fill(tokens.reasoningAccent)
                    .frame(width: fillWidth, height: trackHeight)

                ForEach(LLMThinkingEffort.allCases, id: \.self) { step in
                    let dotX = ThinkingEffortSliderGeometry.thumbCenterX(
                        for: step,
                        trackWidth: width,
                        thumbDiameter: thumbDiameter,
                        edgeInset: edgeInset
                    )
                    let isCovered = step.sliderIndex <= effort.sliderIndex
                    Circle()
                        .fill(isCovered ? Color.black.opacity(0.24) : tokens.textTertiary.opacity(0.75))
                        .frame(width: 4.5, height: 4.5)
                        .position(x: dotX, y: trackHeight / 2)
                }

                Circle()
                    .fill(Color.white)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.black.opacity(colorScheme == .dark ? 0.12 : 0.16), lineWidth: 0.5)
                    }
                    .shadow(color: Color.black.opacity(0.26), radius: 2.5, x: 0, y: 1)
                    .position(x: thumbCenterX, y: trackHeight / 2)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(tokens.borderSubtle, lineWidth: 1)
            }
            .contentShape(Capsule(style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let nextEffort = ThinkingEffortSliderGeometry.effort(
                            forLocationX: value.location.x,
                            trackWidth: width,
                            thumbDiameter: thumbDiameter,
                            edgeInset: edgeInset
                        )
                        if nextEffort != effort {
                            onSelectEffort(nextEffort)
                        }
                    }
            )
            .paperAnimation(PaperMotion.quick, value: effort)
        }
        .frame(height: trackHeight)
        .accessibilityElement()
        .accessibilityLabel("推理强度")
        .accessibilityValue(effort.displayName)
        .accessibilityAdjustableAction { direction in
            let current = effort.sliderIndex
            switch direction {
            case .increment:
                let next = LLMThinkingEffort.from(sliderIndex: min(current + 1, LLMThinkingEffort.allCases.count - 1))
                onSelectEffort(next)
            case .decrement:
                let next = LLMThinkingEffort.from(sliderIndex: max(current - 1, 0))
                onSelectEffort(next)
            @unknown default:
                break
            }
        }
    }
}

private struct ConditionalCommandReturnShortcut: ViewModifier {
    let isActive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isActive {
            content.keyboardShortcut(.return, modifiers: [.command])
        } else {
            content
        }
    }
}

@MainActor
private enum ChatImageThumbnailCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    static func image(for url: URL) -> NSImage? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = NSImage(contentsOf: url) else {
            return nil
        }
        cache.setObject(image, forKey: key)
        return image
    }
}
