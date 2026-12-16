//
//  ContextEvaluationTests.swift
//  PaperReaderCoreTests
//
//  作用：覆盖上下文检索命中率、Prompt 快照稳定性及混合检索/邻域扩展回归评测。
//  运行：安装完整 Xcode 后通过 `swift test --filter ContextEvaluationTests` 运行。
//  输入：预设固定页文本与项目笔记的 SQLite 评测夹具。
//  输出：验证 Top1/TopK 命中率、Prompt 结构标题顺序及异常回退策略。
//  注意事项：缺失 XCTest 环境下通过 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ContextEvaluationTests: XCTestCase {
    func testGoldenQuestionEvaluationTracksRetrievalHitsAndFallbacks() async throws {
        let fixture = try await makeFixture()
        let questions = [
            GoldenQuestion(
                id: "chapter-four",
                question: "第四章讲了什么？",
                expectedTop1: ExpectedHit(paperID: "eval-main-paper", sourceKind: .paperPDF, pageStart: 3, textFragment: "上下文构建评测体系"),
                expectedTopK: [
                    ExpectedHit(paperID: "eval-main-paper", sourceKind: .paperPDF, pageStart: 3, textFragment: "golden questions")
                ]
            ),
            GoldenQuestion(
                id: "algorithm-experiment",
                question: "算法部分和实验部分有什么关系？",
                expectedTopK: [
                    ExpectedHit(paperID: "eval-main-paper", sourceKind: .paperPDF, pageStart: 1, textFragment: "算法部分"),
                    ExpectedHit(paperID: "eval-main-paper", sourceKind: .paperPDF, pageStart: 2, textFragment: "实验部分")
                ]
            ),
            GoldenQuestion(
                id: "cross-paper-conflict",
                question: "项目主论文和相关论文在哪个点上冲突？",
                expectedTopK: [
                    ExpectedHit(paperID: "eval-main-paper", sourceKind: .paperPDF, pageStart: 4, textFragment: "局部章节证据"),
                    ExpectedHit(paperID: "eval-related-paper", sourceKind: .paperPDF, pageStart: 1, textFragment: "跨论文证据")
                ]
            ),
            GoldenQuestion(
                id: "markdown-source",
                question: "prompt snapshot 评测记录在哪里？",
                expectedTop1: ExpectedHit(paperID: "eval-main-paper", sourceKind: .markdown, fileName: "context-notes.md", pageStart: 0, textFragment: "prompt snapshot"),
                expectedTopK: [
                    ExpectedHit(paperID: "eval-main-paper", sourceKind: .markdown, fileName: "context-notes.md", pageStart: 0, textFragment: "prompt snapshot")
                ]
            ),
            GoldenQuestion(
                id: "no-hit",
                question: "unmatched galaxy phrase",
                expectedTopK: [],
                expectsFallback: true
            )
        ]

        let evaluations = try await questions.mapAsync { question in
            let hits = try await fixture.retrieve.execute(
                paperIDs: fixture.projectPaperIDs,
                query: question.question,
                limit: 4
            )
            return GoldenQuestionEvaluation(question: question, hits: hits)
        }
        let summary = ContextEvaluationSummary(evaluations: evaluations)

        XCTAssertEqual(summary.evaluableTop1Count, 2)
        XCTAssertEqual(summary.top1HitRate, 1.0, accuracy: 0.001)
        XCTAssertEqual(summary.topKCoverageRate, 1.0, accuracy: 0.001)
        XCTAssertEqual(summary.fallbackQuestionIDs, ["no-hit"])
        XCTAssertTrue(evaluations.allSatisfy(\.passes), "Golden retrieval regressions: \(summary.failureSummary)")
    }

    func testHybridRetrievalUsesOptionalEmbeddingAndNeighborExpansion() async throws {
        let fixture = try await makeHybridFixture(
            embeddingProvider: ContextEvaluationEmbeddingProvider(),
            embeddingCache: InMemoryTextEmbeddingCache()
        )

        let semanticHits = try await fixture.retrieve.execute(
            paperIDs: [fixture.currentPaperID],
            query: "semantic bridge",
            limit: 1
        )
        XCTAssertEqual(semanticHits.first?.chunk.pageStart, 1)
        XCTAssertTrue(semanticHits.first?.chunk.text.contains("latent alignment evidence") == true)

        let neighborHits = try await fixture.retrieve.execute(
            paperIDs: [fixture.currentPaperID],
            query: "anchor-first-only",
            limit: 2
        )
        XCTAssertTrue(neighborHits.contains {
            $0.chunk.pageStart == 3 && $0.chunk.text.contains("neighbor continuation")
        })
    }

    func testHybridRetrievalFallsBackWhenEmbeddingProviderFails() async throws {
        let fixture = try await makeHybridFixture(
            embeddingProvider: ContextEvaluationFailingEmbeddingProvider(),
            embeddingCache: InMemoryTextEmbeddingCache()
        )

        let hits = try await fixture.retrieve.execute(
            paperIDs: [fixture.currentPaperID],
            query: "lexical anchor",
            limit: 1
        )

        XCTAssertEqual(hits.first?.chunk.pageStart, 3)
        XCTAssertTrue(hits.first?.chunk.text.contains("lexical anchor") == true)
    }

    func testPromptSnapshotAndBudgetStayStableForFourthChapterRegression() async throws {
        let fixture = try await makeFixture()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let session = ChatSession(
            id: "eval-session",
            paperID: fixture.currentPaperID,
            projectID: fixture.projectID,
            title: "Evaluation Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(
            id: "eval-user",
            sessionID: session.id,
            role: .user,
            content: "第四章讲了什么？",
            createdAt: now
        )
        let modelProfile = ModelProfile(
            id: "eval-model",
            displayName: "Evaluation Model",
            providerKind: .openAI,
            baseURL: nil,
            modelName: "gpt-eval",
            apiKeyRef: nil,
            temperature: nil,
            maxTokens: 512,
            contextWindowTokens: 4_096,
            isDefault: true,
            createdAt: now,
            updatedAt: now
        )

        let context = try await fixture.contextBuilder.buildContext(request: ContextBuildRequest(
            session: session,
            userMessage: userMessage,
            recentMessages: [
                ChatMessage(id: "history-user", sessionID: session.id, role: .user, content: "先记住评测目标。", createdAt: now),
                ChatMessage(id: "history-assistant", sessionID: session.id, role: .assistant, content: "会保持上下文评测目标。", createdAt: now)
            ],
            contextRefs: [],
            currentPage: 3,
            projectID: fixture.projectID,
            modelProfile: modelProfile,
            automaticContextEnabled: true
        ))

        let composition = try XCTUnwrap(context.composition)
        let systemPrompt = try XCTUnwrap(context.messages.first?.content)
        let inputCeiling = composition.budget.contextWindowTokens - composition.budget.reservedResponseTokens

        XCTAssertLessThanOrEqual(composition.totalInputTokens, inputCeiling)
        XCTAssertLessThanOrEqual(
            composition.entries.filter { $0.sourceType == .retrievedPaperChunk }.count,
            3
        )
        XCTAssertTrue(composition.entries.contains {
            $0.sourceType == .retrievedPaperChunk
                && $0.paperTitle == "Main Evaluation Paper"
                && $0.pageStart == 3
                && $0.decision == .included
        })
        XCTAssertTrue(systemPrompt.contains("第四章讲上下文构建评测体系"))
        XCTAssertTrue(systemPrompt.contains("在本地文献库检索其他论文：调用 `search_library_papers`"))
        XCTAssertTrue(systemPrompt.contains("[上下文组成]"))
        XCTAssertEqual(promptHeadingSnapshot(from: systemPrompt), [
            "[系统指令] 回答规则",
            "[当前论文] Main Evaluation Paper（论文：Main Evaluation Paper）",
            "[检索片段] 来源 1，main.pdf，片段 4（论文：Main Evaluation Paper，第 4 页，相关度 <score>）",
            "[项目笔记] GPT Project Evaluation 项目笔记",
            "[当前页附近文本] 当前论文第 4 页附近文本（论文：Main Evaluation Paper，第 3-5 页）",
            "[项目论文] 相关论文（论文：Related Evaluation Paper）",
            "[项目描述] GPT Project Evaluation",
            "[上下文组成]"
        ])
    }

    func testContextBuilderDoesNotPrefetchFallbackRetrievalHits() async throws {
        let fixture = try await makeFixture()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let session = ChatSession(
            id: "eval-fallback-session",
            paperID: fixture.currentPaperID,
            projectID: fixture.projectID,
            title: "Evaluation Chat",
            createdAt: now,
            updatedAt: now
        )

        let context = try await fixture.contextBuilder.buildContext(request: ContextBuildRequest(
            session: session,
            userMessage: ChatMessage(
                id: "eval-fallback-user",
                sessionID: session.id,
                role: .user,
                content: "unmatched galaxy phrase",
                createdAt: now
            ),
            recentMessages: [],
            contextRefs: [],
            currentPage: 0,
            projectID: fixture.projectID,
            modelProfile: nil,
            automaticContextEnabled: true
        ))

        XCTAssertFalse(context.composition?.entries.contains { $0.sourceType == .retrievedPaperChunk } == true)
    }

    private func makeFixture() async throws -> ContextEvaluationFixture {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let mainPaper = Paper(
            id: "eval-main-paper",
            title: "Main Evaluation Paper",
            authors: ["Ada"],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: "Main paper abstract for context evaluation.",
            tags: [],
            mainAttachmentID: "eval-main-pdf",
            createdAt: now,
            updatedAt: now
        )
        let relatedPaper = Paper(
            id: "eval-related-paper",
            title: "Related Evaluation Paper",
            authors: ["Grace"],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: "Related paper abstract explaining a conflicting project retrieval stance.",
            tags: [],
            mainAttachmentID: "eval-related-pdf",
            createdAt: now,
            updatedAt: now
        )
        let attachments = [
            Attachment(
                id: "eval-main-pdf",
                paperID: mainPaper.id,
                fileName: "main.pdf",
                fileType: .pdf,
                role: .paper,
                relativePath: "Library/papers/eval-main-paper/paper/eval-main-pdf_main.pdf",
                fileSize: 8,
                checksum: nil,
                createdAt: now
            ),
            Attachment(
                id: "eval-main-notes",
                paperID: mainPaper.id,
                fileName: "context-notes.md",
                fileType: .other,
                role: .supplementary,
                relativePath: "Library/papers/eval-main-paper/attachments/eval-main-notes_context-notes.md",
                fileSize: 8,
                checksum: nil,
                createdAt: now.addingTimeInterval(1)
            ),
            Attachment(
                id: "eval-related-pdf",
                paperID: relatedPaper.id,
                fileName: "related.pdf",
                fileType: .pdf,
                role: .paper,
                relativePath: "Library/papers/eval-related-paper/paper/eval-related-pdf_related.pdf",
                fileSize: 8,
                checksum: nil,
                createdAt: now
            )
        ]

        try await paperRepository.insert(mainPaper)
        try await paperRepository.insert(relatedPaper)
        for attachment in attachments {
            try await attachmentRepository.insert(attachment)
            let fileURL = try storage.resolve(relativePath: attachment.relativePath)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: fileURL)
        }

        try await projectRepository.insert(ResearchProject(
            id: "eval-project",
            name: "GPT Project Evaluation",
            description: "固定上下文构建评测项目。",
            mainPaperID: mainPaper.id,
            createdAt: now,
            updatedAt: now
        ))
        try await projectRepository.addPaper(projectID: "eval-project", paperID: mainPaper.id, role: .main, orderIndex: 0)
        try await projectRepository.addPaper(projectID: "eval-project", paperID: relatedPaper.id, role: .related, orderIndex: 1)
        _ = try await SaveProjectNoteUseCase(
            projectRepository: projectRepository,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        ).execute(projectID: "eval-project", content: "项目笔记：固定评测覆盖第四章不可见、冲突来源和 prompt snapshot。")

        let textExtraction = ContextEvaluationPDFTextExtractionService(pageRangeText: "当前页附近：第四章固定回归。")
        let sourceExtraction = ContextEvaluationTextExtractionService(pagesByAttachmentID: [
            "eval-main-pdf": [
                PaperTextPage(pageIndex: 0, text: repeated("Introduction defines metaproductivity mismatch for project context evaluation", count: 2) + "."),
                PaperTextPage(pageIndex: 1, text: repeated("第二章说明算法部分会收集候选证据", count: 9) + "。"),
                PaperTextPage(pageIndex: 2, text: repeated("第三章描述实验部分用消融实验验证算法选择", count: 8) + "。"),
                PaperTextPage(pageIndex: 3, text: repeated("第四章讲上下文构建评测体系包含 golden questions 和 prompt snapshot", count: 3) + "."),
                PaperTextPage(pageIndex: 4, text: repeated("冲突点主论文认为检索优先依赖局部章节证据", count: 8) + "。")
            ],
            "eval-main-notes": [
                PaperTextPage(pageIndex: 0, text: repeated("prompt snapshot prompt snapshot 评测记录来自 Markdown 来源", count: 5) + ".")
            ],
            "eval-related-pdf": [
                PaperTextPage(pageIndex: 0, text: repeated("Related setup defines project comparison", count: 4) + "."),
                PaperTextPage(pageIndex: 1, text: repeated("冲突点相关论文认为项目级回答应优先聚合跨论文证据", count: 7) + "。")
            ]
        ])
        let ensureIndex = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            sourceTextExtractionService: sourceExtraction,
            indexRepository: indexRepository,
            chunker: PaperTextChunker(maxCharacters: 200, overlapCharacters: 0)
        )
        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensureIndex
        )
        let projectContextUseCase = BuildProjectContextUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        )
        let contextBuilder = DefaultContextBuilder(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            buildProjectContextUseCase: projectContextUseCase,
            retrievePaperTextChunksUseCase: retrieve
        )

        return ContextEvaluationFixture(
            retrieve: retrieve,
            contextBuilder: contextBuilder,
            currentPaperID: mainPaper.id,
            projectID: "eval-project",
            projectPaperIDs: [mainPaper.id, relatedPaper.id]
        )
    }

    private func makeHybridFixture(
        embeddingProvider: TextEmbeddingProvider?,
        embeddingCache: TextEmbeddingCache?
    ) async throws -> ContextEvaluationFixture {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let paper = Paper(
            id: "hybrid-main-paper",
            title: "Hybrid Retrieval Paper",
            authors: ["Ada"],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: "Hybrid retrieval fixture.",
            tags: [],
            mainAttachmentID: "hybrid-main-pdf",
            createdAt: now,
            updatedAt: now
        )
        let attachment = Attachment(
            id: "hybrid-main-pdf",
            paperID: paper.id,
            fileName: "hybrid.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/hybrid-main-paper/paper/hybrid.pdf",
            fileSize: 8,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(paper)
        try await attachmentRepository.insert(attachment)
        let fileURL = try storage.resolve(relativePath: attachment.relativePath)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("hybrid fixture".utf8).write(to: fileURL)

        try await projectRepository.insert(ResearchProject(
            id: "hybrid-project",
            name: "Hybrid Project",
            description: nil,
            mainPaperID: paper.id,
            createdAt: now,
            updatedAt: now
        ))
        try await projectRepository.addPaper(projectID: "hybrid-project", paperID: paper.id, role: .main, orderIndex: 0)

        let textExtraction = ContextEvaluationPDFTextExtractionService(pageRangeText: "hybrid nearby page text")
        let sourceExtraction = ContextEvaluationTextExtractionService(pagesByAttachmentID: [
            attachment.id: [
                PaperTextPage(pageIndex: 0, text: repeated("irrelevant preface with no semantic target", count: 4) + "."),
                PaperTextPage(pageIndex: 1, text: repeated("latent alignment evidence explains semantic retrieval", count: 3) + "."),
                PaperTextPage(pageIndex: 2, text: repeated("anchor-first-only starts a section", count: 4) + "."),
                PaperTextPage(pageIndex: 3, text: repeated("neighbor continuation adds supporting detail and lexical anchor", count: 3) + ".")
            ]
        ])
        let ensureIndex = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            sourceTextExtractionService: sourceExtraction,
            indexRepository: indexRepository,
            chunker: PaperTextChunker(maxCharacters: 200, overlapCharacters: 0)
        )
        let ragIndexUseCase = embeddingProvider.map {
            EnsurePaperRAGIndexUseCase(
                ensureTextIndexUseCase: ensureIndex,
                indexRepository: indexRepository,
                embeddingProvider: $0
            )
        }
        if let ragIndexUseCase {
            _ = try? await ragIndexUseCase.execute(paper: paper)
        }
        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensureIndex,
            ragIndexUseCase: ragIndexUseCase,
            embeddingProvider: embeddingProvider,
            embeddingCache: embeddingCache
        )
        let projectContextUseCase = BuildProjectContextUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        )
        let contextBuilder = DefaultContextBuilder(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            buildProjectContextUseCase: projectContextUseCase,
            retrievePaperTextChunksUseCase: retrieve
        )

        return ContextEvaluationFixture(
            retrieve: retrieve,
            contextBuilder: contextBuilder,
            currentPaperID: paper.id,
            projectID: "hybrid-project",
            projectPaperIDs: [paper.id]
        )
    }

    private func promptHeadingSnapshot(from systemPrompt: String) -> [String] {
        systemPrompt
            .split(separator: "\n")
            .map(String.init)
            .filter { $0.hasPrefix("[") }
            .map { line in
                line.replacingOccurrences(
                    of: #"相关度 \d+\.\d+"#,
                    with: "相关度 <score>",
                    options: .regularExpression
                )
            }
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func repeated(_ text: String, count: Int) -> String {
        Array(repeating: text, count: count).joined(separator: " ")
    }
}

private struct ContextEvaluationFixture {
    let retrieve: RetrievePaperTextChunksUseCase
    let contextBuilder: DefaultContextBuilder
    let currentPaperID: String
    let projectID: String
    let projectPaperIDs: [String]
}

private struct GoldenQuestion {
    let id: String
    let question: String
    let expectedTop1: ExpectedHit?
    let expectedTopK: [ExpectedHit]
    let expectsFallback: Bool

    init(
        id: String,
        question: String,
        expectedTop1: ExpectedHit? = nil,
        expectedTopK: [ExpectedHit],
        expectsFallback: Bool = false
    ) {
        self.id = id
        self.question = question
        self.expectedTop1 = expectedTop1
        self.expectedTopK = expectedTopK
        self.expectsFallback = expectsFallback
    }
}

private struct ExpectedHit {
    let paperID: String?
    let sourceKind: PaperTextSourceKind?
    let fileName: String?
    let pageStart: Int?
    let textFragment: String?

    init(
        paperID: String? = nil,
        sourceKind: PaperTextSourceKind? = nil,
        fileName: String? = nil,
        pageStart: Int? = nil,
        textFragment: String? = nil
    ) {
        self.paperID = paperID
        self.sourceKind = sourceKind
        self.fileName = fileName
        self.pageStart = pageStart
        self.textFragment = textFragment
    }

    func matches(_ hit: RetrievedPaperTextChunk) -> Bool {
        if let paperID, hit.paper.id != paperID {
            return false
        }
        if let sourceKind, hit.sourceKind != sourceKind {
            return false
        }
        if let fileName, hit.sourceFileName != fileName {
            return false
        }
        if let pageStart, hit.chunk.pageStart != pageStart {
            return false
        }
        if let textFragment, !hit.chunk.text.contains(textFragment) {
            return false
        }
        return true
    }
}

private struct GoldenQuestionEvaluation {
    let question: GoldenQuestion
    let hits: [RetrievedPaperTextChunk]

    var top1Matches: Bool? {
        guard let expectedTop1 = question.expectedTop1 else {
            return nil
        }
        guard let first = hits.first else {
            return false
        }
        return expectedTop1.matches(first)
    }

    var topKMatches: Bool {
        question.expectedTopK.allSatisfy { expected in
            hits.contains { expected.matches($0) }
        }
    }

    var fallbackMatches: Bool {
        guard question.expectsFallback else {
            return true
        }
        return hits.first?.score == 0.01
    }

    var passes: Bool {
        (top1Matches ?? true) && topKMatches && fallbackMatches
    }
}

private struct ContextEvaluationSummary {
    let evaluations: [GoldenQuestionEvaluation]

    var evaluableTop1Count: Int {
        evaluations.filter { $0.top1Matches != nil }.count
    }

    var top1HitRate: Double {
        let top1 = evaluations.compactMap(\.top1Matches)
        guard !top1.isEmpty else {
            return 1
        }
        return Double(top1.filter { $0 }.count) / Double(top1.count)
    }

    var topKCoverageRate: Double {
        guard !evaluations.isEmpty else {
            return 1
        }
        return Double(evaluations.filter(\.topKMatches).count) / Double(evaluations.count)
    }

    var fallbackQuestionIDs: [String] {
        evaluations
            .filter { $0.question.expectsFallback && $0.fallbackMatches }
            .map(\.question.id)
    }

    var failureSummary: String {
        evaluations
            .filter { !$0.passes }
            .map { evaluation in
                "\(evaluation.question.id): \(evaluation.hits.map { "\($0.paper.id)/\($0.sourceKind.rawValue)/p\($0.chunk.pageStart)/\($0.score)" })"
            }
            .joined(separator: "; ")
    }
}

private struct ContextEvaluationPDFTextExtractionService: PDFTextExtractionService {
    let pageRangeText: String

    func text(from url: URL, pageRange: ClosedRange<Int>?, maxCharacters: Int) async throws -> String {
        String(pageRangeText.prefix(maxCharacters))
    }
}

private struct ContextEvaluationTextExtractionService: TextExtractionService {
    let pagesByAttachmentID: [String: [PaperTextPage]]

    func descriptor(for attachment: Attachment) -> TextExtractionDescriptor {
        let sourceKind = PaperTextSourceKind.classify(attachment: attachment)
        return TextExtractionDescriptor(
            sourceKind: sourceKind,
            extractorVersion: sourceKind.isIndexable ? "context-eval-source.v1" : "context-eval-unsupported.v1",
            isIndexable: sourceKind.isIndexable,
            unsupportedReason: sourceKind.isIndexable ? nil : "当前文件类型不可索引。"
        )
    }

    func pages(from url: URL, attachment: Attachment) async throws -> [PaperTextPage] {
        pagesByAttachmentID[attachment.id] ?? []
    }
}

private struct ContextEvaluationEmbeddingProvider: TextEmbeddingProvider {
    let providerID = "context-eval"
    let modelID = "fixture"
    let version = "context-eval.v1"

    func embeddings(for texts: [String]) async throws -> [TextEmbedding] {
        texts.map { text in
            let normalized = text.lowercased()
            if normalized.contains("semantic bridge") || normalized.contains("latent alignment evidence") {
                return TextEmbedding(values: [1, 0, 0])
            }
            if normalized.contains("anchor-first-only") || normalized.contains("neighbor continuation") {
                return TextEmbedding(values: [0, 1, 0])
            }
            return TextEmbedding(values: [0, 0, 1])
        }
    }
}

private struct ContextEvaluationFailingEmbeddingProvider: TextEmbeddingProvider {
    let providerID = "context-eval-failing"
    let modelID = "fixture"
    let version = "context-eval.v1"

    func embeddings(for texts: [String]) async throws -> [TextEmbedding] {
        throw AppError.llm("embedding fixture failure")
    }
}

private extension Array {
    func mapAsync<T>(_ transform: (Element) async throws -> T) async throws -> [T] {
        var values: [T] = []
        values.reserveCapacity(count)
        for element in self {
            values.append(try await transform(element))
        }
        return values
    }
}
#endif
