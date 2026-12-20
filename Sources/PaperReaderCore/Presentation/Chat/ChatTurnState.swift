import Foundation

/// 发送时冻结问题与历史。只有重发成功后才用新的一轮替换原来的消息。
struct ChatTurn: Sendable {
    let user: ChatMessage
    let prior: [ChatMessage]
    let replaced: [ChatMessage]

    init(user: ChatMessage, prior: [ChatMessage]) {
        self.user = user
        self.prior = prior
        self.replaced = []
    }

    init?(retrying id: String, in messages: [ChatMessage], editedContent: String? = nil) {
        guard let target = messages.firstIndex(where: { $0.id == id }) else { return nil }
        let index: Int
        switch messages[target].role {
        case .assistant:
            guard editedContent == nil,
                  let question = messages[..<target].lastIndex(where: { $0.role == .user }) else { return nil }
            index = question
        case .user:
            guard editedContent != nil || target == messages.indices.last else { return nil }
            index = target
        default:
            return nil
        }
        let original = messages[index]
        let content = editedContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? original.content
        guard !content.isEmpty || !original.attachments.isEmpty else { return nil }
        user = ChatMessage(
            id: UUID().uuidString, sessionID: original.sessionID, role: .user, content: content,
            contextRefs: original.contextRefs, attachments: original.attachments,
            projectTurn: original.projectTurn, createdAt: Date()
        )
        prior = Array(messages[..<index])
        replaced = Array(messages[index...])
    }

    @MainActor
    func send(
        using useCase: SendChatMessageUseCase,
        session: ChatSession,
        currentPage: Int,
        attachmentID: String?,
        allowToolCalls: Bool,
        previouslyOfferedTools: Set<String>,
        prepare: (@MainActor () async throws -> Void)? = nil,
        receive: @escaping @MainActor @Sendable (SendChatMessageStreamEvent) -> Void,
        finish: @escaping @MainActor @Sendable (String?) -> Void
    ) -> Task<Void, Never> {
        Task {
            do {
                try Task.checkCancellation()
                try await prepare?()
                try await useCase.executeStreaming(
                    session: session, currentMessages: prior, userMessage: user,
                    currentPage: currentPage, currentAttachmentID: attachmentID, projectID: session.projectID,
                    modelProfileID: session.modelProfileID, thinkingEnabled: session.thinkingEnabled,
                    thinkingEffort: session.thinkingEffort, allowToolCalls: allowToolCalls,
                    replacingMessageIDs: replaced.isEmpty ? nil : replaced.map(\.id),
                    previouslyOfferedTools: previouslyOfferedTools,
                    onEvent: { event in await receive(event) }
                )
                finish(nil)
            } catch is CancellationError {
                finish(nil)
            } catch AppError.database(let message) {
                finish(AppError.database(message).localizedDescription)
            } catch {
                finish(Task.isCancelled || (error as? URLError)?.code == .cancelled ? nil : error.localizedDescription)
            }
        }
    }
}

struct ChatDraft {
    var text: String
    var references: [ContextReference] = []
    var images: [ChatMessageAttachment] = []
    var scope: ProjectQuestionScope = .project

    var isEmpty: Bool { text.isEmpty && references.isEmpty && images.isEmpty }

    mutating func restore(_ user: ChatMessage) {
        text = text.isEmpty ? user.content : user.content + "\n" + text
        references = user.contextRefs + references.filter { !user.contextRefs.contains($0) }
        images = user.attachments + images.filter { !user.attachments.contains($0) }
        if user.projectTurn?.scope == .selectionsOnly {
            scope = .selectionsOnly
        }
    }
}

/// 两种对话面板共用同一套流式事件与停止规则。一次请求的 ID 就是新问题的 UUID。
struct ChatTurnState {
    private(set) var messages: [ChatMessage]
    private(set) var streamingID: String?
    private(set) var progress: String?
    private(set) var trace: ChatContextTrace?
    private(set) var steps: [AgentToolStep] = []
    private(set) var isStopping = false
    private var requestID: String?
    private var savedUser = false
    private var savedAssistant = false

    init(messages: [ChatMessage] = []) {
        self.messages = messages
    }

    var isSending: Bool { requestID != nil }

    func isCurrent(_ turn: ChatTurn) -> Bool { requestID == turn.user.id }

    mutating func begin(_ turn: ChatTurn, sessionID: String) -> Bool {
        guard !isSending, turn.user.sessionID == sessionID,
              messages.count == turn.prior.count + turn.replaced.count,
              messages.prefix(turn.prior.count).elementsEqual(turn.prior, by: { $0.id == $1.id }),
              messages.suffix(turn.replaced.count).elementsEqual(turn.replaced, by: { $0.id == $1.id }) else {
            return false
        }
        requestID = turn.user.id
        messages = turn.prior + [turn.user]
        progress = SendChatMessageProgress.preparingContext.readerProgressText
        return true
    }

    mutating func stop() {
        guard isSending, !isStopping else { return }
        isStopping = true
        progress = "正在停止"
        steps = []
    }

    mutating func receive(_ event: SendChatMessageStreamEvent, for turn: ChatTurn) {
        guard requestID == turn.user.id, !savedAssistant else { return }
        switch event {
        case .userMessageSaved(let id):
            if id == requestID { savedUser = true }
        case .assistantCompleted(let message):
            guard message.sessionID == turn.user.sessionID, message.role == .assistant,
                  streamingID == nil || streamingID == message.id else { return }
            messages = turn.prior + [turn.user, message]
            savedAssistant = true
            streamingID = nil
            progress = nil
            trace = nil
            steps = []
        case _ where isStopping:
            return
        case .progress(let value):
            let hasReasoning = !(messages.last?.reasoningContent ?? "").isEmpty
            progress = value == .thinking && hasReasoning ? nil : value.readerProgressText
        case .contextPrepared(let context):
            trace = context
        case .toolStepUpdated(let step):
            if let index = steps.firstIndex(where: { $0.id == step.id }) {
                steps[index] = step
            } else {
                steps.append(step)
            }
            if step.status == .running {
                progress = step.argumentsSummary.isEmpty
                    ? "正在\(step.displayTitle)…" : "正在\(step.displayTitle)：\(step.argumentsSummary)"
            }
        case .assistantStarted(let message):
            guard streamingID == nil, message.sessionID == turn.user.sessionID,
                  message.role == .assistant else { return }
            streamingID = message.id
            messages.append(message)
        case .assistantReasoningDelta(let id, let delta):
            guard id == streamingID, let index = messages.indices.last else { return }
            messages[index].reasoningContent = (messages[index].reasoningContent ?? "") + delta
            progress = nil
        case .assistantDelta(let id, let delta):
            guard id == streamingID, let index = messages.indices.last else { return }
            messages[index].content += delta
            progress = nil
        }
    }

    /// 仅保留已写入的消息。未能保存的新问题退回输入框。
    mutating func finish(_ turn: ChatTurn, draft: inout ChatDraft) {
        guard requestID == turn.user.id else { return }
        if !savedAssistant {
            if !turn.replaced.isEmpty {
                messages = turn.prior + turn.replaced
            } else if savedUser {
                messages = turn.prior + [turn.user]
            } else {
                messages = turn.prior
                draft.restore(turn.user)
            }
        }
        self = ChatTurnState(messages: messages)
    }
}
