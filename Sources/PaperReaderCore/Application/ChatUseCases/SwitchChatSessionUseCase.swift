import Foundation

public struct SwitchChatSessionUseCase: Sendable {
    private let chatRepository: ChatRepository

    public init(chatRepository: ChatRepository) {
        self.chatRepository = chatRepository
    }

    public func execute(sessionID: String) async throws -> LoadedChat {
        guard let session = try await chatRepository.findSession(id: sessionID) else {
            throw AppError.notFound("会话不存在")
        }
        let messages = try await chatRepository.messages(for: session.id)
        return LoadedChat(session: session, messages: messages)
    }

    public func execute(
        sessionID: String, scope: ChatSessionScope, paperID: String, projectID: String?
    ) async throws -> LoadedChat {
        guard let session = try await chatRepository.findSession(id: sessionID),
              session.sessionScope == scope, session.paperID == paperID, session.projectID == projectID else {
            throw AppError.notFound("当前对话不属于所选论文或项目。")
        }
        try Task.checkCancellation()
        let messages = try await chatRepository.messages(for: session.id)
        return LoadedChat(session: session, messages: messages)
    }
}
