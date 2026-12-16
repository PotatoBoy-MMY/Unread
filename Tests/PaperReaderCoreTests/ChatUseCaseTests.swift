//
//  ChatUseCaseTests.swift
//  PaperReaderCoreTests
//
//  作用：测试聊天相关 UseCases，包含创建会话等逻辑。
//  运行：通过 swift test 运行。
//  输入：使用 Mock 仓库和模拟输入进行单元测试。
//  输出：验证 UseCase 执行结果是否正确。
//  注意事项：所有用例的执行都不涉及真实的 SQLite，完全通过内存 Mock 快速测试。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ChatUseCaseTests: XCTestCase {
    func testCreateChatSessionCreatesFreshEmptySessionWithCurrentConfiguration() async throws {
        let repository = ChatUseCaseRepository()
        let useCase = CreateChatSessionUseCase(chatRepository: repository)

        let loadedChat = try await useCase.execute(
            paperID: "paper-1",
            paperTitle: "Interesting Paper",
            projectID: "project-1",
            modelProfileID: "model-1",
            thinkingEnabled: true
        )

        XCTAssertEqual(repository.createdSessions.count, 1)
        XCTAssertEqual(loadedChat.session, repository.createdSessions[0])
        XCTAssertTrue(loadedChat.messages.isEmpty)
        XCTAssertEqual(loadedChat.session.paperID, "paper-1")
        XCTAssertEqual(loadedChat.session.projectID, "project-1")
        XCTAssertEqual(loadedChat.session.title, ChatSessionTitlePolicy.defaultTitle)
        XCTAssertEqual(loadedChat.session.modelProfileID, "model-1")
        XCTAssertTrue(loadedChat.session.thinkingEnabled)
    }
}

private final class ChatUseCaseRepository: ChatRepository, @unchecked Sendable {
    var createdSessions: [ChatSession] = []

    func latestSession(for paperID: String) async throws -> ChatSession? {
        createdSessions.last { $0.paperID == paperID && $0.projectID == nil }
    }

    func latestSession(for paperID: String, projectID: String?) async throws -> ChatSession? {
        createdSessions.last { $0.paperID == paperID && $0.projectID == projectID }
    }

    func listSessions(for paperID: String, projectID: String?) async throws -> [ChatSession] {
        createdSessions.filter { $0.paperID == paperID && $0.projectID == projectID }
    }

    func findSession(id: String) async throws -> ChatSession? {
        createdSessions.first { $0.id == id }
    }

    func createSession(_ session: ChatSession) async throws {
        createdSessions.append(session)
    }

    func updateSessionConfiguration(sessionID: String, modelProfileID: String?, thinkingEnabled: Bool, selectedSkillID: String?) async throws {}

    func messages(for sessionID: String) async throws -> [ChatMessage] {
        []
    }

    func appendMessage(_ message: ChatMessage) async throws {}
}
#endif
