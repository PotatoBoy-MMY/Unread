import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class PaperNoteGenerationUseCaseTests: XCTestCase {
    func testGeneratePaperNoteWithSkillPersistsMarkdownNote() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let paperNoteRepository = SQLitePaperNoteRepository(database: database)
        let paperNoteStorage = LocalPaperNoteStorage(baseURL: baseURL)
        let skillRepository = SQLiteSkillRepository(database: database)
        let contextBuilder = PaperNoteGenerationContextBuilder()
        let gateway = PaperNoteGenerationGateway(content: """
        # 生成笔记

        - 核心问题：测试 Skill 是否能基于论文上下文写笔记。
        - 待补充：完整实验细节。
        """)

        let paper = makePaper(id: "paper-note-generation")
        try await paperRepository.insert(paper)
        let skill = Skill(
            id: "skill-note-writer",
            name: "精读笔记",
            description: "把论文整理成阅读笔记",
            systemPrompt: "用结构化中文 Markdown 写论文精读笔记。",
            createdAt: Date(),
            updatedAt: Date()
        )
        try await skillRepository.save(skill)

        let useCase = GeneratePaperNoteWithSkillUseCase(
            paperRepository: paperRepository,
            paperNoteRepository: paperNoteRepository,
            paperNoteStorage: paperNoteStorage,
            skillRepository: skillRepository,
            contextBuilder: contextBuilder,
            llmGateway: gateway
        )

        let generated = try await useCase.execute(
            paperID: paper.id,
            skillID: skill.id,
            currentPage: 2,
            projectID: "project-1",
            modelProfileID: "model-1",
            thinkingEnabled: true
        )

        XCTAssertEqual(generated.note.paperID, paper.id)
        XCTAssertEqual(generated.note.title, "生成笔记")
        XCTAssertEqual(generated.content, gateway.content)
        XCTAssertEqual(generated.tokenUsage, TokenUsage(inputTokens: 11, outputTokens: 7))

        let notes = try await paperNoteRepository.list(paperID: paper.id)
        XCTAssertEqual(notes.map(\.id), [generated.note.id])
        XCTAssertEqual(try paperNoteStorage.read(relativePath: generated.note.relativePath), gateway.content)
        XCTAssertEqual(contextBuilder.lastRequest?.session.selectedSkillID, skill.id)
        XCTAssertEqual(contextBuilder.lastRequest?.session.modelProfileID, "model-1")
        XCTAssertEqual(contextBuilder.lastRequest?.session.thinkingEnabled, true)
        XCTAssertEqual(contextBuilder.lastRequest?.currentPage, 2)
        XCTAssertEqual(contextBuilder.lastRequest?.projectID, "project-1")
        XCTAssertTrue(contextBuilder.lastRequest?.userMessage.content.contains("当前论文标题：测试论文") == true)
        XCTAssertEqual(gateway.lastRequest?.modelProfileID, "model-1")
        XCTAssertEqual(gateway.lastRequest?.thinkingEnabled, true)
        XCTAssertTrue(gateway.lastRequest?.context.messages.last?.content.contains("当前论文标题：测试论文") == true)
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makePaper(id: String) -> Paper {
        Paper(
            id: id,
            title: "测试论文",
            authors: ["张三"],
            year: 2026,
            venue: "测试会议",
            doi: nil,
            abstract: "这是一篇测试论文摘要。",
            tags: [],
            mainAttachmentID: nil,
            createdAt: Date(),
            updatedAt: Date()
        )
    }
}

private final class PaperNoteGenerationContextBuilder: ContextBuilder, @unchecked Sendable {
    var lastRequest: ContextBuildRequest?

    func buildContext(request: ContextBuildRequest) async throws -> LLMContext {
        lastRequest = request
        return LLMContext(
            messages: [
                LLMMessage(role: .system, content: "论文上下文"),
                LLMMessage(role: .user, content: request.userMessage.content)
            ],
            contextRefs: request.contextRefs
        )
    }
}

private final class PaperNoteGenerationGateway: LLMGateway, @unchecked Sendable {
    let content: String
    var lastRequest: LLMGatewayRequest?

    init(content: String) {
        self.content = content
    }

    func complete(request: LLMGatewayRequest) async throws -> LLMResponse {
        lastRequest = request
        return LLMResponse(
            content: content,
            finishReason: "stop",
            usage: TokenUsage(inputTokens: 11, outputTokens: 7)
        )
    }

    func stream(request: LLMGatewayRequest) async throws -> LLMStream {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }
}
#endif
