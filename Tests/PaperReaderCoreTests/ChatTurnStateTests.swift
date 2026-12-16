import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ChatTurnStateTests: XCTestCase {
    private let sessionID = UUID().uuidString

    private func message(_ role: ChatRole, _ text: String) -> ChatMessage {
        ChatMessage(id: UUID().uuidString, sessionID: sessionID, role: role, content: text, createdAt: Date())
    }

    func testStopBeforeUserWriteRestoresDraftWithoutErasingNextInput() {
        var question = message(.user, "原问题")
        question.attachments = [ChatMessageAttachment(relativePath: "images/page.png", mimeType: "image/png")]
        question.contextRefs = [
            ContextReference(paperID: UUID().uuidString, attachmentID: nil, pageStart: 1, pageEnd: 1, quote: "原文")
        ]
        let turn = ChatTurn(user: question, prior: [])
        var state = ChatTurnState()
        var draft = ChatDraft(text: "下一条")
        XCTAssertTrue(state.begin(turn, sessionID: sessionID))
        XCTAssertFalse(state.begin(turn, sessionID: sessionID))
        state.stop()
        state.stop()
        state.finish(turn, draft: &draft)
        XCTAssertFalse(state.isSending)
        XCTAssertFalse(state.isStopping)
        XCTAssertTrue(state.messages.isEmpty)
        XCTAssertEqual(draft.text, "原问题\n下一条")
        XCTAssertEqual(draft.images, question.attachments)
        XCTAssertEqual(draft.references, question.contextRefs)
    }

    func testStoppingReasoningOnlyLeavesRetryableQuestionAndRejectsLateEvents() throws {
        let first = ChatTurn(user: message(.user, "解释图表"), prior: [])
        let placeholder = message(.assistant, "")
        var state = ChatTurnState()
        var draft = ChatDraft(text: "")
        XCTAssertTrue(state.begin(first, sessionID: sessionID))
        state.receive(.userMessageSaved(messageID: first.user.id), for: first)
        state.receive(.assistantStarted(placeholder), for: first)
        state.receive(.assistantReasoningDelta(messageID: placeholder.id, delta: "思考"), for: first)
        state.stop()
        state.receive(.assistantDelta(messageID: placeholder.id, delta: "迟到的正文"), for: first)
        XCTAssertEqual(state.messages.last?.content, "")
        state.finish(first, draft: &draft)
        XCTAssertEqual(state.messages, [first.user])
        XCTAssertNil(state.streamingID)
        XCTAssertNil(state.progress)
        let retry = try XCTUnwrap(ChatTurn(retrying: first.user.id, in: state.messages))
        XCTAssertNotEqual(retry.user.id, first.user.id)
        XCTAssertTrue(state.begin(retry, sessionID: sessionID))
        state.receive(.assistantCompleted(message(.assistant, "旧回复")), for: first)
        state.finish(first, draft: &draft)
        XCTAssertTrue(state.isSending)
        XCTAssertEqual(state.messages, [retry.user])
        let answer = message(.assistant, "新回复")
        state.receive(.assistantCompleted(answer), for: retry)
        state.finish(retry, draft: &draft)
        XCTAssertEqual(state.messages, [retry.user, answer])
    }

    func testStopAcceptsOnlyCommittedPartialAnswerFromMatchingSession() {
        let turn = ChatTurn(user: message(.user, "问题"), prior: [])
        var state = ChatTurnState()
        var draft = ChatDraft(text: "")
        XCTAssertFalse(state.begin(turn, sessionID: UUID().uuidString))
        XCTAssertTrue(state.begin(turn, sessionID: sessionID))
        state.stop()
        state.receive(.userMessageSaved(messageID: turn.user.id), for: turn)
        let foreign = ChatMessage(
            id: UUID().uuidString, sessionID: UUID().uuidString, role: .assistant, content: "其他会话", createdAt: Date()
        )
        state.receive(.assistantCompleted(foreign), for: turn)
        let partial = message(.assistant, "已生成部分")
        state.receive(.assistantCompleted(partial), for: turn)
        state.finish(turn, draft: &draft)
        XCTAssertEqual(state.messages, [turn.user, partial])
        XCTAssertTrue(draft.isEmpty)
    }

    func testFailedEditRestoresEntireHistoryAndPreservesAttachments() throws {
        var original = message(.user, "原问题")
        original.attachments = [ChatMessageAttachment(relativePath: "images/table.png", mimeType: "image/png")]
        let answer = message(.assistant, "原回复")
        let history = [message(.user, "起始问题"), message(.assistant, "开头"), original, answer, message(.user, "后续")]
        let retry = try XCTUnwrap(ChatTurn(retrying: answer.id, in: history))
        XCTAssertEqual(retry.user.content, original.content)
        XCTAssertEqual(retry.prior, Array(history.prefix(2)))
        XCTAssertNil(ChatTurn(retrying: original.id, in: history))
        let edit = try XCTUnwrap(ChatTurn(retrying: original.id, in: history, editedContent: " 修改后 "))
        XCTAssertEqual(edit.user.content, "修改后")
        XCTAssertEqual(edit.user.attachments, original.attachments)
        var state = ChatTurnState(messages: history)
        var draft = ChatDraft(text: "其他草稿")
        XCTAssertTrue(state.begin(edit, sessionID: sessionID))
        state.receive(.assistantStarted(message(.assistant, "未写入的片段")), for: edit)
        state.finish(edit, draft: &draft)
        XCTAssertEqual(state.messages, history)
        XCTAssertEqual(draft.text, "其他草稿")
    }
}
#endif
