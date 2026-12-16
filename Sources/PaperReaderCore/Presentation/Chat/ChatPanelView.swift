//
//  ChatPanelView.swift
//  PaperReaderCore
//
//  作用：对话助手面板视图，包含对话历史列表、待发送引用卡片、Codex 风格模型与推理强度选择器、智能技能（Skill）选择以及流式输入条。
//  运行：嵌入在 ReaderView 与 ProjectDetailView 的右侧抽屉面板中，作为用户与 LLM/Agent 交互的主要入口。
//  输入：方法参数接收历史消息、挂起上下文引用、模型配置列表、当前推理强度、可用技能列表以及各按钮交互回调。
//  输出：展示渲染后的对话 UI，并将发送、新建会话、模型/推理强度切换、停止生成等指令回传给 ViewModel 处理。
//  注意事项：由于此组件在侧边栏渲染，宽度较窄，模型选择器首次点击展示模型名与 4 档推理强度滑块，点击模型名再展开全部模型列表；
//            主框架采用 VStack 分区隔离头部、消息列表与底部输入区，消息滚动区通过单个 NSHostingController 按可视宽度测高，防止折行文本被裁切或压入输入区下方。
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

/// 对话消息列表 AppKit 滚动容器的纯几何布局计算器，供视图布局与回归测试共用。
package enum ChatMessageListLayoutGeometry {
    package struct DocumentMetrics: Equatable, Sendable {
        package let hostingFrame: CGRect
        package let documentSize: CGSize
    }

    package static func resolveViewportProposal(
        proposedWidth: CGFloat?,
        proposedHeight: CGFloat?,
        fallbackSize: CGSize
    ) -> CGSize? {
        guard let proposedWidth, let proposedHeight,
              proposedWidth.isFinite, proposedHeight.isFinite else {
            return nil
        }
        return CGSize(
            width: max(0, proposedWidth),
            height: max(0, proposedHeight)
        )
    }

    package static func computeDocumentMetrics(
        viewportSize: CGSize,
        measuredContentHeight: CGFloat
    ) -> DocumentMetrics? {
        guard viewportSize.width.isFinite, viewportSize.width >= 1 else {
            return nil
        }
        let safeViewportHeight = viewportSize.height.isFinite ? max(0, viewportSize.height) : 0
        let safeContentHeight = measuredContentHeight.isFinite ? max(0, ceil(measuredContentHeight)) : 0
        let documentHeight = max(safeContentHeight, safeViewportHeight)
        return DocumentMetrics(
            hostingFrame: CGRect(x: 0, y: 0, width: viewportSize.width, height: safeContentHeight),
            documentSize: CGSize(width: viewportSize.width, height: documentHeight)
        )
    }

    package static func clampedOriginY(
        currentOriginY: CGFloat,
        documentHeight: CGFloat,
        viewportHeight: CGFloat
    ) -> CGFloat {
        let maxOriginY = max(0, documentHeight - viewportHeight)
        guard currentOriginY.isFinite else {
            return 0
        }
        return min(max(0, currentOriginY), maxOriginY)
    }
}

package struct ChatPanelView: View {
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
    let isChangingChat: Bool
    let isStopping: Bool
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
    var onSaveMessageToNote: ((String) async -> Bool)? = nil
    var onJumpToPage: ((Int) -> Void)? = nil
    var pendingImageAttachments: [ChatMessageAttachment] = []
    var onRemovePendingImage: ((String) -> Void)? = nil
    var resolveImageURL: ((String) -> URL?)? = nil
    var isShortcutActive: Bool = true
    var hasExcludedProjectSources: Bool = false
    var activeToolSteps: [AgentToolStep] = []
    var agentToolsSummary: AgentToolsSummary = .empty
    var allowToolCalls: Bool = true
    var onToggleAllowToolCalls: ((Bool) -> Void)? = nil
    var onRefreshTools: (() async -> Void)? = nil
    @State private var editingSessionID: String?
    @State private var editingSessionTitle: String = ""
    @State private var pendingDeleteSession: ChatSession?
    @State private var pendingSessionChange: SessionChange?
    @State private var pendingResend: Resend?

    private enum SessionChange {
        case create
        case select(String)
    }

    private struct Resend {
        let id: String
        let editedContent: String?
    }
    @State private var inputHeight: CGFloat = 20
    @State private var inputHasMarkedText = false
    @State private var inputSelectionRange = NSRange(location: 0, length: 0)
    @State private var highlightedMentionID: String?
    @State private var dismissedMention: ChatMentionQuery?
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

    private var mentionQuery: ChatMentionQuery? {
        guard isShortcutActive, !isChangingChat, !isShowingSessionList, !isModelEffortPopoverPresented,
              !inputHasMarkedText,
              let query = ChatMentionQuery(text: inputText, selection: inputSelectionRange),
              query != dismissedMention else { return nil }
        return query
    }

    private var mentionOptions: [ChatMentionOption] {
        guard let query = mentionQuery else { return [] }
        let options = query.trigger == "$"
            ? ChatMentionOption.skills(availableSkills)
            : ChatMentionOption.tools(agentToolsSummary)
        return options.filter { $0.matches(query.filter) }
    }

    private var mentionRanges: [NSRange] {
        guard inputText.contains("$") || inputText.contains("@") else { return [] }
        let options = ChatMentionOption.skills(availableSkills) + ChatMentionOption.tools(agentToolsSummary)
        return ChatMention.matches(in: inputText, tokens: options.map(\.id)).map(\.range)
    }

    package var body: some View {
        let tokens = themeManager.tokens(for: colorScheme)

        GeometryReader { geometry in
            VStack(spacing: 0) {
                headerSection(tokens: tokens)
                    .chatPanelSectionHeight(.header)
                    .frame(width: geometry.size.width, alignment: .top)

                messageList(tokens: tokens)
                    .simultaneousGesture(TapGesture().onEnded {
                        dismissedMention = mentionQuery
                        highlightedMentionID = nil
                    })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()

                footerSection(tokens: tokens)
                    .disabled(isChangingChat)
                    .chatPanelSectionHeight(.footer)
                    .frame(width: geometry.size.width, alignment: .bottom)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if let query = mentionQuery {
                    ChatMentionMenu(
                        tokens: tokens, query: query, options: mentionOptions,
                        maximumHeight: min(252, max(42, geometry.size.height - inputHeight - 118)),
                        highlightedID: $highlightedMentionID,
                        allowToolCalls: Binding(
                            get: { allowToolCalls },
                            set: { enabled in
                                onToggleAllowToolCalls?(enabled)
                                if !enabled { replaceMention(with: "") }
                            }
                        ),
                        previousSkill: selectedSkillName,
                        clearPreviousSkill: {
                            onSelectSkill(nil)
                            replaceMention(with: "")
                        },
                        choose: chooseMention
                    )
                    .frame(maxWidth: 360)
                    .padding(.horizontal, PaperSpacing.md)
                    .padding(.bottom, inputHeight + PaperSpacing.md + 24)
                    .task(id: query.trigger) {
                        if query.trigger == "@" { await onRefreshTools?() }
                    }
                    .zIndex(5)
                } else if isModelEffortPopoverPresented {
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
            pendingResend = nil
            pendingSessionChange = nil
            editingSessionID = nil
            inputHasMarkedText = false
            highlightedMentionID = nil
            dismissedMention = nil
            inputSelectionRange = NSRange(location: (inputText as NSString).length, length: 0)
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
            "停止生成并切换对话？",
            message: "普通回复会保留已生成的正文。正在重发时会保留原对话。",
            isPresented: Binding(
                get: { pendingSessionChange != nil },
                set: { if !$0 { pendingSessionChange = nil } }
            ),
            confirmTitle: "停止并切换"
        ) {
            if let change = pendingSessionChange { performSessionChange(change) }
            pendingSessionChange = nil
        }
        .destructiveConfirm(
            "从这里重新发送？",
            message: "生成成功后，将替换这一轮及后面的所有消息。",
            isPresented: Binding(
                get: { pendingResend != nil },
                set: { if !$0 { pendingResend = nil } }
            ),
            confirmTitle: "重新发送"
        ) {
            if let resend = pendingResend { performResend(resend) }
            pendingResend = nil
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

    private func requestSessionChange(_ change: SessionChange) {
        if case .select(let id) = change, id == currentSessionID {
            onToggleSessionList()
        } else if isSending && !isStopping {
            pendingSessionChange = change
        } else {
            performSessionChange(change)
        }
    }

    private func performSessionChange(_ change: SessionChange) {
        switch change {
        case .create: onNewChat()
        case .select(let id): onSelectSession(id)
        }
    }

    private func requestResend(_ id: String, editedContent: String? = nil) {
        guard !isSending, !isChangingChat, let index = messages.firstIndex(where: { $0.id == id }) else { return }
        let resend = Resend(id: id, editedContent: editedContent)
        if messages.dropFirst(index + 1).contains(where: { $0.role == .user }) {
            pendingResend = resend
        } else {
            performResend(resend)
        }
    }

    private func performResend(_ resend: Resend) {
        guard !isSending, !isChangingChat else { return }
        if let content = resend.editedContent {
            onEditUserMessage?(resend.id, content)
        } else {
            onRegenerateMessage?(resend.id)
        }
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
                    .help(currentSessionTitle)
            }

            Spacer()

            Button {
                onToggleSessionList()
            } label: {
                Label("历史", systemImage: "clock.arrow.circlepath")
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.semibold))
            }
            .disabled(isChangingChat)
            .help(isShowingSessionList ? "关闭历史对话" : "历史对话")
            .accessibilityLabel(isShowingSessionList ? "关闭历史对话" : "历史对话")
            .buttonStyle(PaperGlassButtonStyle(isShowingSessionList ? .primary : .ghost, compact: true))

            Button {
                requestSessionChange(.create)
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .disabled(isChangingChat)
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
                                        requestSessionChange(.select(session.id))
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
                                    .disabled(isChangingChat)
                                    .help(isSending && session.id != currentSessionID ? "停止生成并切换对话" : "打开对话")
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
                                        .disabled(isSending || isChangingChat)
                                        .opacity((isSending || isChangingChat) ? 0.45 : 1)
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
                    isSending: isSending || isChangingChat,
                    onOpenCitation: onOpenCitation,
                    onRegenerate: onRegenerateMessage.map { _ in
                        { requestResend(message.id) }
                    },
                    onEditUserMessage: onEditUserMessage.map { _ in
                        { newContent in requestResend(message.id, editedContent: newContent) }
                    },
                    onSaveToNote: onSaveMessageToNote,
                    onJumpToPage: onJumpToPage,
                    resolveImageURL: resolveImageURL
                )
            }
            if !isSending, !isChangingChat, let last = messages.last, last.role == .user, onRegenerateMessage != nil {
                Button {
                    requestResend(last.id)
                } label: {
                    Label("重试", systemImage: "arrow.clockwise")
                }
                .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                .accessibilityLabel("重试最后一个问题")
            }
            if isSending, !activeToolSteps.isEmpty {
                AgentToolActivityCard(
                    steps: activeToolSteps,
                    isLive: true,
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

    private struct StreamingProgress: Equatable {
        let id: String
        let reasoningBytes: Int
        let contentBytes: Int
    }

    private var activeStreamingAssistantContent: StreamingProgress? {
        guard isSending, let lastMessage = messages.last, lastMessage.role == .assistant else {
            return nil
        }
        return StreamingProgress(
            id: lastMessage.id,
            reasoningBytes: lastMessage.reasoningContent?.utf8.count ?? 0,
            contentBytes: lastMessage.content.utf8.count
        )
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
            if !pendingImageAttachments.isEmpty {
                if !selectedModelSupportsVision {
                    HStack(spacing: 6) {
                        Image(systemName: allowToolCalls && agentToolsSummary.hasActiveVisionMCP ? "eye" : "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(allowToolCalls && agentToolsSummary.hasActiveVisionMCP ? tokens.accent : Color.orange)
                        Text(
                            allowToolCalls && agentToolsSummary.hasActiveVisionMCP
                                ? "将通过视觉 MCP 分析附带图片"
                                : "当前模型未开启“视觉看图”，图片不会直接发送给模型，请在模型设置中开启。"
                        )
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
                        submitPrompt()
                    }
                } label: {
                    if isSending {
                        Image(systemName: "stop.fill")
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                }
                .modifier(ConditionalCommandReturnShortcut(
                    isActive: isShortcutActive && !isSending && !inputHasMarkedText && !isShowingSessionList
                ))
                .disabled(isStopping || isChangingChat || (!isSending && (inputHasMarkedText || currentSessionID == nil ||
                    (inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingImageAttachments.isEmpty))))
                .help(isSending ? "停止生成" : "发送")
                .accessibilityLabel(isSending ? "停止生成" : "发送")
                .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
            }
            .padding(PaperSpacing.md)
        }
        .background(tokens.backgroundPrimary)
        .onChange(of: inputText) { _ in
            dismissedMention = nil
            highlightedMentionID = nil
        }
        .onChange(of: inputSelectionRange) { _ in
            dismissedMention = nil
            highlightedMentionID = nil
        }
    }

    private func pendingImageStrip(tokens: ThemeTokens) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pendingImageAttachments) { att in
                    ZStack(alignment: .topTrailing) {
                        ChatImageThumbnail(relativePath: att.relativePath, resolveURL: resolveImageURL, mode: .fill)
                            .foregroundStyle(tokens.textSecondary)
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
        HStack(spacing: PaperSpacing.xs) {
            modelEffortTriggerButton(tokens: tokens)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PaperSpacing.md)
        .padding(.top, 10)
    }

    private func submitPrompt() {
        guard !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingImageAttachments.isEmpty else { return }
        if modelProfiles.isEmpty {
            NotificationCenter.default.post(name: .paperReaderConfigureModel, object: nil)
        } else {
            onSend()
        }
    }

    private func modelEffortTriggerButton(tokens: ThemeTokens) -> some View {
        Button {
            if modelProfiles.isEmpty {
                NotificationCenter.default.post(name: .paperReaderConfigureModel, object: nil)
            } else if isModelEffortPopoverPresented {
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
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ModelTriggerFramePreferenceKey.self,
                    value: proxy.frame(in: .named(Self.chatPanelCoordinateSpace))
                )
            }
        }
        .help(modelProfiles.isEmpty ? "配置本地 API 与模型" : "选择模型或调整推理强度")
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
            return modelProfiles.isEmpty ? "配置模型" : "选择模型"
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

    private func promptInput(tokens: ThemeTokens) -> some View {
        ZStack(alignment: .topLeading) {
            ChatPromptTextView(
                text: $inputText,
                height: $inputHeight,
                hasMarkedText: $inputHasMarkedText,
                selectionRange: $inputSelectionRange,
                mentionRanges: mentionRanges,
                onSubmit: {
                    if isShortcutActive && !isSending && !isChangingChat && !isShowingSessionList && currentSessionID != nil {
                        submitPrompt()
                    }
                },
                onKeyDown: handlePromptKeyDown
            )
            .id(currentSessionID)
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
        .frame(maxWidth: .infinity)
    }

    private func chooseMention(_ option: ChatMentionOption) {
        guard let query = mentionQuery, query.trigger != "@" || allowToolCalls else { return }
        replaceMention(with: option.id)
    }

    private func replaceMention(with token: String) {
        guard let change = mentionQuery?.inserting(token, in: inputText) else { return }
        inputText = change.text
        inputSelectionRange = change.selection
        highlightedMentionID = nil
    }

    private func handlePromptKeyDown(_ event: NSEvent) -> Bool {
        guard let query = mentionQuery else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.isDisjoint(with: [.shift, .control, .option, .command]) else { return false }
        if event.keyCode == 53 {
            dismissedMention = query
            highlightedMentionID = nil
            return true
        }
        guard [48, 36, 76, 125, 126].contains(event.keyCode) else { return false }
        let options = mentionOptions
        guard !options.isEmpty, query.trigger != "@" || allowToolCalls else {
            if event.keyCode == 36 || event.keyCode == 76 {
                dismissedMention = query
                return true
            }
            return false
        }
        let current = options.firstIndex { $0.id == highlightedMentionID } ?? 0
        switch event.keyCode {
        case 48, 36, 76:
            chooseMention(options[current])
        default:
            let offset = event.keyCode == 125 ? 1 : -1
            highlightedMentionID = options[(current + offset + options.count) % options.count].id
        }
        return true
    }
}

private struct ChatPromptTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    @Binding var hasMarkedText: Bool
    @Binding var selectionRange: NSRange
    let mentionRanges: [NSRange]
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
        highlightMentions(in: textView)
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
        highlightMentions(in: textView)
        context.coordinator.updateHeight(for: textView)
    }

    private func highlightMentions(in textView: PromptNSTextView) {
        textView.mentionText = textView.string
        textView.mentionRanges = mentionRanges
        guard let layout = textView.layoutManager else { return }
        let length = textView.string.utf16.count
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: length))
        for range in mentionRanges where NSMaxRange(range) <= length {
            layout.addTemporaryAttribute(.foregroundColor, value: NSColor.controlAccentColor, forCharacterRange: range)
        }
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
        var mentionText = ""
        var mentionRanges: [NSRange] = []
        var onSubmit: (() -> Void)?
        var onKeyDown: ((NSEvent) -> Bool)?
        var onMarkedTextChanged: ((Bool) -> Void)?

        override func keyDown(with event: NSEvent) {
            if hasMarkedText() {
                super.keyDown(with: event)
                onMarkedTextChanged?(hasMarkedText())
                return
            }

            if event.keyCode == 51, !mentionRanges.isEmpty, mentionText == string,
               event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]),
               let range = ChatMentionQuery.deletionRange(in: string, selection: selectedRange(), mentions: mentionRanges) {
                insertText("", replacementRange: range)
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

private struct AgentToolActivityCard: View {
    let steps: [AgentToolStep]
    let isLive: Bool
    let tokens: ThemeTokens
    @Environment(\.colorScheme) private var colorScheme
    @State private var userExpanded: Bool?

    private var isExpanded: Bool {
        userExpanded ?? isLive
    }

    private var failedCount: Int {
        steps.filter { $0.status == .failed }.count
    }

    private var hasRunningStep: Bool {
        steps.contains { $0.status == .running }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                userExpanded = !isExpanded
            } label: {
                HStack(spacing: 6) {
                    if isLive && hasRunningStep {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(failedCount > 0 ? Color.orange : tokens.accent)
                    }
                    Text(isLive && hasRunningStep ? "正在调用工具" : "工具调用")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tokens.textSecondary)
                    Text("· \(steps.count) 步")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(tokens.textTertiary)
                    if failedCount > 0 {
                        Text("· \(failedCount) 失败")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.orange)
                    }
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tokens.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(steps) { step in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                stepStatusIcon(for: step.status)
                                Text(step.displayTitle)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(tokens.textPrimary)
                                    .lineLimit(1)
                                if step.isExternalMCP {
                                    Text("MCP")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(tokens.textSecondary)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(tokens.backgroundPrimary.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                }
                                Spacer(minLength: 4)
                                if let ms = step.durationMilliseconds {
                                    Text(formatDuration(ms))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(tokens.textTertiary)
                                }
                            }

                            if !step.argumentsSummary.isEmpty {
                                Text(step.argumentsSummary)
                                    .font(.caption2)
                                    .foregroundStyle(tokens.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .padding(.leading, 18)
                            }

                            if step.status == .failed,
                               let err = step.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !err.isEmpty {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(Color.orange)
                                    .lineLimit(2)
                                    .padding(.leading, 18)
                            } else if let preview = step.resultPreview?.trimmingCharacters(in: .whitespacesAndNewlines),
                                      !preview.isEmpty,
                                      step.status == .succeeded {
                                Text(preview)
                                    .font(.caption2)
                                    .foregroundStyle(tokens.textTertiary)
                                    .lineLimit(2)
                                    .padding(.leading, 18)
                            }
                        }
                    }
                }
                .padding(.leading, 8)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(tokens.borderStrong)
                        .frame(width: 2)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.36 : 0.58),
            in: RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: PaperRadius.sm, style: .continuous)
                .strokeBorder(tokens.borderSubtle, lineWidth: 1)
        }
    }

    @ViewBuilder
    private func stepStatusIcon(for status: AgentToolStepStatus) -> some View {
        switch status {
        case .running:
            ProgressView()
                .controlSize(.mini)
                .frame(width: 12, height: 12)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(tokens.success)
                .frame(width: 12, height: 12)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.orange)
                .frame(width: 12, height: 12)
        }
    }

    private func formatDuration(_ ms: Int) -> String {
        if ms >= 1_000 {
            return String(format: "%.1fs", Double(ms) / 1_000.0)
        }
        return "\(ms)ms"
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
    let onSaveToNote: ((String) async -> Bool)?
    let onJumpToPage: ((Int) -> Void)?
    var resolveImageURL: ((String) -> URL?)? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var didCopyRecently = false
    @State private var didSaveToNoteRecently = false
    @State private var isSavingToNote = false
    @State private var saveToNoteFeedbackToken = 0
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
                                .disabled(isSending || editedUserContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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

            if message.role == .assistant,
               let steps = message.contextTrace?.toolSteps,
               !steps.isEmpty {
                AgentToolActivityCard(steps: steps, isLive: false, tokens: tokens)
            }

            if !message.attachments.isEmpty {
                HStack(spacing: 8) {
                    ForEach(message.attachments.filter { $0.kind == .image }) { att in
                        if let resolveImageURL {
                            ChatImageThumbnail(relativePath: att.relativePath, resolveURL: resolveImageURL, mode: .fit)
                                .frame(maxWidth: 220)
                                .frame(height: 160)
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
                    guard !isSavingToNote else { return }
                    let contentSnapshot = message.content
                    isSavingToNote = true
                    let token = saveToNoteFeedbackToken + 1
                    saveToNoteFeedbackToken = token
                    Task { @MainActor in
                        let didSave = await onSaveToNote(contentSnapshot)
                        isSavingToNote = false
                        guard didSave else { return }
                        didSaveToNoteRecently = true
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if saveToNoteFeedbackToken == token {
                            didSaveToNoteRecently = false
                        }
                    }
                } label: {
                    Image(systemName: didSaveToNoteRecently ? "checkmark.circle.fill" : "note.text.badge.plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(didSaveToNoteRecently ? tokens.success : tokens.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .disabled(isSavingToNote)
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
        let filteredEntries = trace.citationEntries.filter { entry in
            if entry.sourceType == .toolResult {
                return entry.pageStart != nil || entry.paperID != nil
            }
            return true
        }
        let citations = prioritizedCitations(from: filteredEntries, limit: 4)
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
                            .disabled(entry.pageStart == nil && entry.paperID == nil)
                            .help(entry.title)
                            .accessibilityLabel(citationLabel(entry))
                            .accessibilityHint(entry.pageStart == nil ? "打开来源" : "跳转到引用页")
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
        if entry.pageStart == nil, entry.attachmentID != nil { return entry.title }
        let title = entry.paperTitle ?? entry.title
        if let start = entry.pageStart, let end = entry.pageEnd {
            let pageText = start == end ? "p.\(start + 1)" : "p.\(start + 1)-\(end + 1)"
            return "\(title) \(pageText)"
        }
        return title
    }
}

private struct MarkdownMessageText: View {
    let input: ChatMarkdownCache.Input
    let tokens: ThemeTokens
    @StateObject private var cache: ChatMarkdownCache
    @Environment(\.colorScheme) private var colorScheme

    init(
        messageID: String,
        content: String,
        rendersMarkdown: Bool = true,
        isStreaming: Bool = false,
        tokens: ThemeTokens
    ) {
        let input = ChatMarkdownCache.Input(
            id: messageID, content: content, rendersMarkdown: rendersMarkdown, isStreaming: isStreaming
        )
        self.input = input
        self.tokens = tokens
        // StateObject 延迟创建，父视图更新不会重新解析所有历史消息。
        _cache = StateObject(wrappedValue: ChatMarkdownCache(input))
    }

    var body: some View {
        renderedContent
            .onAppear { cache.update(input) }
            .onChange(of: input) { cache.update($0) }
            .onDisappear { cache.cancel() }
    }

    @ViewBuilder
    private var renderedContent: some View {
        if input.rendersMarkdown, cache.rendered.id == input.id, !cache.blocks.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(cache.blocks) { block in
                    markdownBlock(block)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(input.content)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func markdownBlock(_ block: MarkdownMessageBlock) -> some View {
        switch block.kind {
        case let .paragraph(text):
            inlineText(text)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        case let .heading(level, text):
            inlineText(text, fontSize: headingFontSize(for: level), weight: .semibold)
                .lineSpacing(2)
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
                    .lineSpacing(3)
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
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 12)
        case let .blockquote(text):
            inlineText(text, textColor: tokens.textSecondary)
                .lineSpacing(3)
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

    private func inlineText(
        _ text: MarkdownInlineContent,
        fontSize: CGFloat = 13,
        weight: Font.Weight = .regular,
        textColor: Color? = nil
    ) -> Text {
        let codeBackground = tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.62 : 0.86)
        let attributed = text.attributedString(
            baseFontSize: fontSize,
            baseWeight: weight,
            textColor: textColor ?? tokens.textPrimary,
            codeBackgroundColor: codeBackground,
            linkColor: tokens.accent
        )
        return Text(attributed)
    }

    private func headingFontSize(for level: Int) -> CGFloat {
        switch level {
        case 1:
            return 17
        case 2:
            return 15
        default:
            return 13.5
        }
    }
}

public enum MarkdownTableAlignment: Equatable, Sendable {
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
        let codeBackground = tokens.backgroundSecondary.opacity(colorScheme == .dark ? 0.52 : 0.78)
        let content = Text(
            cell.attributedString(
                baseFontSize: 11.5,
                baseWeight: isHeader ? .semibold : .regular,
                textColor: tokens.textPrimary,
                codeBackgroundColor: codeBackground,
                linkColor: tokens.accent
            )
        )
        return content
            .lineSpacing(2)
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

public struct MarkdownMessageBlock: Identifiable, Sendable {
    public let id: Int
    public let kind: Kind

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

    public enum Kind: Sendable {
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

public struct MarkdownInlineContent: Equatable, Sendable {
    public let source: String
    public let nodes: [InlineMarkdownNode]
    public let rawText: String

    public init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.source = trimmed
        let parsedNodes = ChatInlineMarkdownParser.parse(trimmed)
        self.nodes = parsedNodes
        self.rawText = ChatInlineMarkdownRenderer.plainText(from: parsedNodes)
    }

    public func attributedString(
        baseFontSize: CGFloat,
        baseWeight: Font.Weight = .regular,
        textColor: Color,
        codeBackgroundColor: Color,
        linkColor: Color
    ) -> AttributedString {
        ChatInlineMarkdownRenderer.attributedString(
            from: nodes,
            baseFontSize: baseFontSize,
            baseWeight: baseWeight,
            textColor: textColor,
            codeBackgroundColor: codeBackgroundColor,
            linkColor: linkColor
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

public enum MarkdownMessageParser {
    public static func parse(_ content: String) -> [MarkdownMessageBlock] {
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

            // Support mid-line display math (e.g. "目标公式为：$$...$$" or "公式：\[ ... \]")
            if !trimmedLine.contains("|"),
               heading(from: line) == nil,
               blockquote(from: line) == nil,
               unorderedListItem(from: line) == nil,
               orderedListItem(from: line) == nil {
                if let embedded = embeddedDisplayMath(in: trimmedLine) {
                    if !embedded.leading.isEmpty {
                        paragraphLines.append(embedded.leading)
                    }
                    flushTextBlocks()
                    if !embedded.latex.isEmpty {
                        drafts.append(.mathBlock(embedded.latex))
                    }
                    if !embedded.trailing.isEmpty, embedded.trailing.count < line.count {
                        lines[lineIndex] = embedded.trailing
                        continue
                    }
                    lineIndex += 1
                    continue
                }
                if let trailingStart = trailingMultiLineDisplayMathStart(in: trimmedLine) {
                    if !trailingStart.leading.isEmpty {
                        paragraphLines.append(trailingStart.leading)
                    }
                    flushTextBlocks()
                    mathEndMarker = trailingStart.endMarker
                    if !trailingStart.initialContent.isEmpty {
                        mathLines.append(trailingStart.initialContent)
                    }
                    lineIndex += 1
                    continue
                }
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
            let mathEnvs: Set<String> = [
                "equation", "equation*", "align", "align*", "aligned", "alignedat",
                "flalign", "flalign*", "eqnarray", "eqnarray*", "split",
                "gather", "gather*", "gathered", "multline", "multline*",
                "pmatrix", "bmatrix", "Bmatrix", "vmatrix", "Vmatrix", "matrix", "smallmatrix",
                "cases", "dcases", "rcases", "array"
            ]
            if mathEnvs.contains(env) {
                return ("\\end{\(env)}", trimmedLine)
            }
        }
        return nil
    }

    private static func embeddedDisplayMath(in trimmedLine: String) -> (leading: String, latex: String, trailing: String)? {
        guard trimmedLine.contains("$$") || trimmedLine.contains("\\[") else { return nil }
        let chars = Array(trimmedLine)
        var i = 0
        var backtickRun = 0
        while i + 1 < chars.count {
            if chars[i] == "`" {
                var run = 0
                while i + run < chars.count, chars[i + run] == "`" { run += 1 }
                if backtickRun == 0 { backtickRun = run }
                else if backtickRun == run { backtickRun = 0 }
                i += run
                continue
            }
            if backtickRun == 0 {
                if chars[i] == "$", chars[i + 1] == "$", (i == 0 || chars[i - 1] != "\\") {
                    var j = i + 2
                    while j + 1 < chars.count {
                        if chars[j] == "$", chars[j + 1] == "$", chars[j - 1] != "\\" {
                            let leading = String(chars[..<i]).trimmingCharacters(in: .whitespaces)
                            let inner = String(chars[(i + 2)..<j]).trimmingCharacters(in: .whitespaces)
                            let trailing = String(chars[(j + 2)...]).trimmingCharacters(in: .whitespaces)
                            return (leading, inner, trailing)
                        }
                        j += 1
                    }
                }
                if chars[i] == "\\", chars[i + 1] == "[", (i == 0 || chars[i - 1] != "\\") {
                    var j = i + 2
                    while j + 1 < chars.count {
                        if chars[j] == "\\", chars[j + 1] == "]" {
                            let leading = String(chars[..<i]).trimmingCharacters(in: .whitespaces)
                            let inner = String(chars[(i + 2)..<j]).trimmingCharacters(in: .whitespaces)
                            let trailing = String(chars[(j + 2)...]).trimmingCharacters(in: .whitespaces)
                            return (leading, inner, trailing)
                        }
                        j += 1
                    }
                }
            }
            i += 1
        }
        return nil
    }

    private static func trailingMultiLineDisplayMathStart(in trimmedLine: String) -> (leading: String, endMarker: String, initialContent: String)? {
        guard trimmedLine.contains("$$") || trimmedLine.contains("\\[") else { return nil }
        let chars = Array(trimmedLine)
        var i = 0
        var backtickRun = 0
        while i + 1 < chars.count {
            if chars[i] == "`" {
                var run = 0
                while i + run < chars.count, chars[i + run] == "`" { run += 1 }
                if backtickRun == 0 { backtickRun = run }
                else if backtickRun == run { backtickRun = 0 }
                i += run
                continue
            }
            if backtickRun == 0 {
                if chars[i] == "$", chars[i + 1] == "$", (i == 0 || chars[i - 1] != "\\") {
                    let leading = String(chars[..<i]).trimmingCharacters(in: .whitespaces)
                    let rest = String(chars[(i + 2)...]).trimmingCharacters(in: .whitespaces)
                    return (leading, "$$", rest)
                }
                if chars[i] == "\\", chars[i + 1] == "[", (i == 0 || chars[i - 1] != "\\") {
                    let leading = String(chars[..<i]).trimmingCharacters(in: .whitespaces)
                    let rest = String(chars[(i + 2)...]).trimmingCharacters(in: .whitespaces)
                    return (leading, "\\]", rest)
                }
            }
            i += 1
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
        scrollView.contentView.postsFrameChangedNotifications = true
        scrollView.onUserScrollStarted = { [weak coordinator = context.coordinator] in
            coordinator?.handleUserScrollStarted()
        }
        scrollView.onUserScrollUpdated = { [weak coordinator = context.coordinator] in
            coordinator?.handleUserScrollUpdated()
        }
        scrollView.onViewportSizeChanged = { [weak coordinator = context.coordinator] in
            coordinator?.handleViewportSizeChanged()
        }

        let documentView = FlippedDocumentView()
        documentView.postsFrameChangedNotifications = true
        scrollView.documentView = documentView

        // 使用单个 NSHostingController 承载并按当前可视宽度调用 sizeThatFits(in:) 精确测高，
        // 避免离屏重复渲染，也避免 NSHostingView.fittingSize 按单行未折行高度测算导致上下裁切。
        let hostingController = ScrollForwardingHostingController(
            rootView: makeHostedRoot(coordinator: context.coordinator)
        )
        hostingController.sizingOptions = []
        hostingController.onScrollWheel = { [weak scrollView] event in
            scrollView?.scrollWheel(with: event)
        }
        hostingController.onViewDidLayout = { [weak coordinator = context.coordinator] in
            coordinator?.handleHostedLayoutDidChange(reportedHeight: nil)
        }
        hostingController.view.translatesAutoresizingMaskIntoConstraints = true
        documentView.addSubview(hostingController.view)

        context.coordinator.install(
            scrollView: scrollView,
            documentView: documentView,
            hostingController: hostingController
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.threshold = threshold
        context.coordinator.scrollRequest = scrollRequest
        context.coordinator.pinsToBottom = pinsToBottom
        context.coordinator.onNearBottomChanged = onNearBottomChanged
        context.coordinator.onUserScrolledAwayFromBottom = onUserScrolledAwayFromBottom
        context.coordinator.updateContent(makeHostedRoot(coordinator: context.coordinator))
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: NSScrollView,
        context: Context
    ) -> CGSize? {
        ChatMessageListLayoutGeometry.resolveViewportProposal(
            proposedWidth: proposal.width,
            proposedHeight: proposal.height,
            fallbackSize: nsView.frame.size
        )
    }

    private func makeHostedRoot(coordinator: Coordinator) -> MessageListHostedRoot<Content> {
        MessageListHostedRoot(content: content) { [weak coordinator] height in
            coordinator?.handleHostedLayoutDidChange(reportedHeight: height)
        }
    }

    struct MessageListHostedRoot<HostedContent: View>: View {
        let content: HostedContent
        let onMeasuredHeightChanged: (CGFloat) -> Void

        var body: some View {
            content
                .fixedSize(horizontal: false, vertical: true)
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear {
                                onMeasuredHeightChanged(proxy.size.height)
                            }
                            .onChange(of: proxy.size.height) { newHeight in
                                onMeasuredHeightChanged(newHeight)
                            }
                    }
                }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var threshold: CGFloat
        var scrollRequest: MessageListScrollRequest
        var pinsToBottom: Bool
        var onNearBottomChanged: (Bool) -> Void
        var onUserScrolledAwayFromBottom: () -> Void
        private weak var scrollView: MessageListNSScrollView?
        private weak var documentView: FlippedDocumentView?
        private var hostingController: ScrollForwardingHostingController<MessageListHostedRoot<Content>>?
        private var handledScrollRequestID = 0
        private var lastNearBottom: Bool?
        private var lastClipViewSize: CGSize = .zero
        private var lastMeasuredContentHeight: CGFloat = 0
        private var userDetachedFromBottom = false
        private var isResizingDocument = false
        nonisolated(unsafe) private var immediateScrollWorkItem: DispatchWorkItem?
        nonisolated(unsafe) private var settledScrollWorkItem: DispatchWorkItem?
        nonisolated(unsafe) private var intrinsicResizeWorkItem: DispatchWorkItem?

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
            intrinsicResizeWorkItem?.cancel()
            NotificationCenter.default.removeObserver(self)
        }

        func teardown() {
            immediateScrollWorkItem?.cancel()
            immediateScrollWorkItem = nil
            settledScrollWorkItem?.cancel()
            settledScrollWorkItem = nil
            intrinsicResizeWorkItem?.cancel()
            intrinsicResizeWorkItem = nil
            scrollView?.onUserScrollStarted = nil
            scrollView?.onUserScrollUpdated = nil
            scrollView?.onViewportSizeChanged = nil
            hostingController?.onViewDidLayout = nil
            hostingController?.onScrollWheel = nil
            NotificationCenter.default.removeObserver(self)
        }

        func install(
            scrollView: MessageListNSScrollView,
            documentView: FlippedDocumentView,
            hostingController: ScrollForwardingHostingController<MessageListHostedRoot<Content>>
        ) {
            self.scrollView = scrollView
            self.documentView = documentView
            self.hostingController = hostingController
            lastClipViewSize = scrollView.contentView.bounds.size

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(boundsDidChange),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(contentViewFrameDidChange),
                name: NSView.frameDidChangeNotification,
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

        func updateContent(_ content: MessageListHostedRoot<Content>) {
            hostingController?.rootView = content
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

        func handleViewportSizeChanged() {
            let clipViewSize = scrollView?.contentView.bounds.size ?? .zero
            let didVisibleSizeChange = abs(clipViewSize.width - lastClipViewSize.width) > 0.5
                || abs(clipViewSize.height - lastClipViewSize.height) > 0.5
            guard didVisibleSizeChange else {
                return
            }
            lastClipViewSize = clipViewSize
            resizeDocument()

            if pinsToBottom && !userDetachedFromBottom {
                scheduleScrollToBottom(animated: false)
            } else {
                updateNearBottom()
            }
        }

        func handleHostedLayoutDidChange(reportedHeight: CGFloat?) {
            guard !isResizingDocument else {
                return
            }
            if let reportedHeight,
               reportedHeight.isFinite,
               abs(ceil(reportedHeight) - lastMeasuredContentHeight) <= 0.5 {
                return
            }
            intrinsicResizeWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    self?.syncDocumentForIntrinsicContentChange()
                }
            }
            intrinsicResizeWorkItem = work
            DispatchQueue.main.async(execute: work)
        }

        private func syncDocumentForIntrinsicContentChange() {
            let previousHeight = documentView?.frame.height ?? 0
            let currentHeight = resizeDocument()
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

        @objc private func contentViewFrameDidChange() {
            handleViewportSizeChanged()
        }

        @objc private func documentFrameDidChange() {
            updateNearBottom()
        }

        @discardableResult
        private func resizeDocument() -> CGFloat {
            guard !isResizingDocument, let scrollView, let documentView, let hostingController else {
                return documentView?.frame.height ?? 0
            }

            let viewportSize = scrollView.contentView.bounds.size
            guard viewportSize.width >= 1 else {
                return 0
            }

            isResizingDocument = true
            defer { isResizingDocument = false }

            let measuredSize = hostingController.sizeThatFits(
                in: NSSize(width: viewportSize.width, height: CGFloat.greatestFiniteMagnitude)
            )
            guard let metrics = ChatMessageListLayoutGeometry.computeDocumentMetrics(
                viewportSize: viewportSize,
                measuredContentHeight: measuredSize.height
            ) else {
                return 0
            }

            lastMeasuredContentHeight = metrics.hostingFrame.height

            let currentHostingFrame = hostingController.view.frame
            if abs(currentHostingFrame.origin.x - metrics.hostingFrame.origin.x) > 0.5
                || abs(currentHostingFrame.origin.y - metrics.hostingFrame.origin.y) > 0.5
                || abs(currentHostingFrame.width - metrics.hostingFrame.width) > 0.5
                || abs(currentHostingFrame.height - metrics.hostingFrame.height) > 0.5 {
                hostingController.view.frame = metrics.hostingFrame
            }

            let currentDocumentSize = documentView.frame.size
            if abs(currentDocumentSize.width - metrics.documentSize.width) > 0.5
                || abs(currentDocumentSize.height - metrics.documentSize.height) > 0.5 {
                documentView.setFrameSize(metrics.documentSize)
            }

            let clipView = scrollView.contentView
            let clampedY = ChatMessageListLayoutGeometry.clampedOriginY(
                currentOriginY: clipView.bounds.minY,
                documentHeight: metrics.documentSize.height,
                viewportHeight: viewportSize.height
            )
            if abs(clipView.bounds.minY - clampedY) > 0.5 {
                clipView.setBoundsOrigin(NSPoint(x: 0, y: clampedY))
                scrollView.reflectScrolledClipView(clipView)
            }

            return metrics.documentSize.height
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
    final class ScrollForwardingHostingController<HostedContent: View>: NSHostingController<HostedContent> {
        var onViewDidLayout: (() -> Void)?
        var onScrollWheel: ((NSEvent) -> Void)?

        override func viewDidLayout() {
            super.viewDidLayout()
            onViewDidLayout?()
        }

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
        var onViewportSizeChanged: (() -> Void)?
        private var lastReportedViewportSize: CGSize = .zero

        override func layout() {
            super.layout()
            reportViewportSizeIfNeeded()
        }

        override func tile() {
            if scrollerStyle != .overlay {
                scrollerStyle = .overlay
            }
            if !autohidesScrollers {
                autohidesScrollers = true
            }
            super.tile()
            reportViewportSizeIfNeeded()
        }

        private func reportViewportSizeIfNeeded() {
            let size = contentView.bounds.size
            guard abs(size.width - lastReportedViewportSize.width) > 0.5
                || abs(size.height - lastReportedViewportSize.height) > 0.5 else {
                return
            }
            lastReportedViewportSize = size
            onViewportSizeChanged?()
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

private struct ChatImageThumbnail: View {
    let relativePath: String
    let resolveURL: ((String) -> URL?)?
    let mode: ContentMode
    @State private var thumbnail: CGImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 2)
                    .resizable()
                    .aspectRatio(contentMode: mode)
            } else {
                Image(systemName: "photo")
            }
        }
        .task(id: relativePath) {
            thumbnail = nil
            guard let url = resolveURL?(relativePath) else { return }
            let loaded = await ChatImageThumbnailCache.shared.image(for: url)
            guard !Task.isCancelled else { return }
            thumbnail = loaded
        }
    }
}

extension ChatPanelView {
    /// 供同包内的单元测试与冒烟测试构造可离屏渲染的真实对话面板。
    package static func makeLayoutPreview(
        messages: [ChatMessage],
        pendingContextRefs: [ContextReference] = [],
        sessionTitle: String = "测试对话",
        inputText: Binding<String> = .constant("")
    ) -> some View {
        let now = Date()
        let session = ChatSession(
            id: "layout-preview-session",
            paperID: "layout-preview-paper",
            title: sessionTitle,
            createdAt: now,
            updatedAt: now
        )
        return ChatPanelView(
            messages: messages,
            pendingContextRefs: pendingContextRefs,
            modelProfiles: [],
            selectedModelProfileID: nil,
            thinkingEffort: .medium,
            chatSessions: [session],
            currentSessionID: session.id,
            isShowingSessionList: false,
            inputText: inputText,
            isSending: false,
            generationProgressText: nil,
            isChangingChat: false,
            isStopping: false,
            onSelectModelProfile: { _ in },
            onSelectThinkingEffort: { _ in },
            onClearPendingReference: {},
            onNewChat: {},
            onSend: {},
            onStop: {},
            onOpenCitation: { _ in },
            onToggleSessionList: {},
            onSelectSession: { _ in },
            availableSkills: [],
            selectedSkillID: nil,
            onSelectSkill: { _ in }
        )
    }
}
