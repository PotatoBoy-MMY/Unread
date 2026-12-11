//
//  RepositoryTests.swift
//  PaperReaderCoreTests
//
//  作用：验证 SQLite 仓储和依赖持久化的用例。
//  运行：由 SwiftPM 的 XCTest 目标运行。
//  输入：临时数据库、附件和替身服务。
//  输出：题录、关系和持久化结果的断言。
//  注意事项：测试使用临时目录和本地依赖。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class RepositoryTests: XCTestCase {
    func testImportPaperPersistsPaperAndAttachment() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let useCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )

        let sourceURL = baseURL.appendingPathComponent("Interesting Paper.pdf")
        try Data("pdf".utf8).write(to: sourceURL)

        let paper = try await useCase.execute(sourceURL: sourceURL)
        let papers = try await paperRepository.list()
        let attachments = try await attachmentRepository.attachments(for: paper.id)

        XCTAssertEqual(papers.count, 1)
        XCTAssertEqual(papers.first?.title, "Interesting Paper")
        XCTAssertEqual(attachments.count, 1)
        XCTAssertEqual(attachments.first?.paperID, paper.id)
        XCTAssertEqual(attachments.first?.role, .paper)
        XCTAssertFalse(attachments.first?.relativePath.hasPrefix("/") ?? true)
        XCTAssertTrue(attachments.first?.relativePath.contains("/paper/") ?? false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try storage.resolve(relativePath: attachments[0].relativePath).path))
    }

    func testImportPaperUsesExtractedMetadataForItemTitle() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let useCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            metadataExtractionService: StubPaperMetadataExtractionService(metadata: PaperMetadata(
                title: "Recognized Paper Title",
                authors: ["Wang"],
                year: 2026,
                venue: "arXiv",
                tags: ["agent"]
            ))
        )

        let sourceURL = baseURL.appendingPathComponent("17184_Huxley_G_odel_Machine_Hu.pdf")
        try Data("pdf".utf8).write(to: sourceURL)

        let paper = try await useCase.execute(sourceURL: sourceURL)

        XCTAssertEqual(paper.title, "Recognized Paper Title")
        XCTAssertEqual(paper.authors, ["Wang"])
        XCTAssertEqual(paper.year, 2026)
        XCTAssertEqual(paper.venue, "arXiv")
        XCTAssertEqual(paper.tags, ["agent"])
    }

    func testImportPaperPrefersPDFExtractedTitleOverNoisyCapturedTitle() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let useCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            metadataExtractionService: StubPaperMetadataExtractionService(metadata: PaperMetadata(
                title: "Learning to Read Papers with Local Agents",
                authors: ["Alice Wang"]
            ))
        )

        let sourceURL = baseURL.appendingPathComponent("download.pdf")
        try Data("pdf".utf8).write(to: sourceURL)

        let paper = try await useCase.execute(
            sourceURL: sourceURL,
            metadataOverride: PaperMetadata(
                title: "arxiv.org/pdf/2405.00622",
                authors: ["Captured Author"],
                year: 2026
            )
        )

        XCTAssertEqual(paper.title, "Learning to Read Papers with Local Agents")
        XCTAssertEqual(paper.authors, ["Captured Author"])
        XCTAssertEqual(paper.year, 2026)
    }

    func testRenamePaperUseCaseUpdatesItemTitle() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "paper-rename",
            title: "Original Title",
            authors: ["Alice"],
            year: 2026,
            venue: "arXiv",
            doi: nil,
            abstract: nil,
            tags: ["reading"],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepository.insert(paper)

        let renamed = try await RenamePaperUseCase(paperRepository: paperRepository).execute(
            paperID: paper.id,
            newTitle: "  Updated Item Title  "
        )
        let stored = try await paperRepository.find(id: paper.id)

        XCTAssertEqual(renamed.title, "Updated Item Title")
        XCTAssertEqual(stored?.title, "Updated Item Title")
        XCTAssertEqual(stored?.authors, ["Alice"])
        XCTAssertGreaterThanOrEqual(stored?.updatedAt.timeIntervalSince1970 ?? 0, floor(now.timeIntervalSince1970))

        do {
            _ = try await RenamePaperUseCase(paperRepository: paperRepository).execute(
                paperID: paper.id,
                newTitle: "   "
            )
            XCTFail("Expected blank item title to be rejected.")
        } catch AppError.validation(let message) {
            XCTAssertEqual(message, "条目名不能为空。")
        }
    }

    func testPDFMetadataExtractionFiltersNoisyTitleAndInfersFirstPageTitle() {
        XCTAssertNil(PDFKitPaperMetadataExtractionService.trustedTitleCandidate("Microsoft Word - 17184_draft.docx"))
        XCTAssertNil(PDFKitPaperMetadataExtractionService.trustedTitleCandidate("alice@example.com, Bob Li, Carol Chen"))
        XCTAssertNil(PDFKitPaperMetadataExtractionService.trustedTitleCandidate("arXiv:2401.01234v2 [cs.CL] 12 Jan 2024"))
        XCTAssertEqual(
            PDFKitPaperMetadataExtractionService.trustedTitleCandidate("  Recognized\nPaper   Title  "),
            "Recognized Paper Title"
        )

        let firstPageText = """
        arXiv:2401.01234v2 [cs.CL] 12 Jan 2024
        Published as a conference paper at ICLR 2026
        Learning to Read Papers
        with Local Agents
        Alice Wang, Bob Li
        University of Example
        Abstract
        We study local paper reading workflows.
        """

        XCTAssertEqual(
            PDFKitPaperMetadataExtractionService.inferTitle(from: firstPageText),
            "Learning to Read Papers with Local Agents"
        )
    }

    func testSupplementaryAttachmentsStayOutOfPaperZone() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let importPaper = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let importSupplementary = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )

        let paperURL = baseURL.appendingPathComponent("Paper.pdf")
        let notesURL = baseURL.appendingPathComponent("notes.md")
        try Data("pdf".utf8).write(to: paperURL)
        try Data("notes".utf8).write(to: notesURL)

        let paper = try await importPaper.execute(sourceURL: paperURL)
        let supplementary = try await importSupplementary.execute(paperID: paper.id, sourceURL: notesURL)
        let paperAttachments = try await attachmentRepository.attachments(for: paper.id, role: .paper)
        let supplementaryAttachments = try await attachmentRepository.supplementaryAttachments(for: paper.id)
        let item = try await ListPaperItemsUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository
        ).execute().first

        XCTAssertEqual(paperAttachments.count, 1)
        XCTAssertEqual(paperAttachments.first?.id, paper.mainAttachmentID)
        XCTAssertEqual(supplementaryAttachments.count, 1)
        assertAttachmentMatches(supplementaryAttachments.first, supplementary)
        XCTAssertTrue(supplementary.relativePath.contains("/attachments/"))
        XCTAssertEqual(item?.paperAttachment?.id, paper.mainAttachmentID)
        XCTAssertEqual(item?.supplementaryAttachments.map(\.id), [supplementary.id])
    }

    func testDeleteSupplementaryAttachmentRemovesOnlySelectedFile() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let importPaper = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let importSupplementary = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let deleteSupplementary = DeleteSupplementaryAttachmentUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )

        let paperURL = baseURL.appendingPathComponent("Paper.pdf")
        let notesURL = baseURL.appendingPathComponent("notes.md")
        let figureURL = baseURL.appendingPathComponent("figure.png")
        try Data("paper".utf8).write(to: paperURL)
        try Data("notes".utf8).write(to: notesURL)
        try Data("figure".utf8).write(to: figureURL)

        let paper = try await importPaper.execute(sourceURL: paperURL)
        let notes = try await importSupplementary.execute(paperID: paper.id, sourceURL: notesURL)
        let figure = try await importSupplementary.execute(paperID: paper.id, sourceURL: figureURL)
        let notesStoredURL = try storage.resolve(relativePath: notes.relativePath)
        let figureStoredURL = try storage.resolve(relativePath: figure.relativePath)
        let mainAttachment = try await attachmentRepository.attachments(for: paper.id, role: .paper)[0]
        let mainStoredURL = try storage.resolve(relativePath: mainAttachment.relativePath)

        try await deleteSupplementary.execute(paperID: paper.id, attachmentID: notes.id)

        XCTAssertFalse(FileManager.default.fileExists(atPath: notesStoredURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: figureStoredURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: mainStoredURL.path))
        let remainingSupplementaryIDs = try await attachmentRepository.supplementaryAttachments(for: paper.id).map(\.id)
        let remainingPaperIDs = try await attachmentRepository.attachments(for: paper.id, role: .paper).map(\.id)
        XCTAssertEqual(remainingSupplementaryIDs, [figure.id])
        XCTAssertEqual(remainingPaperIDs, [paper.mainAttachmentID])
    }

    func testDeleteSupplementaryAttachmentRejectsPaperZoneFile() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let importPaper = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let deleteSupplementary = DeleteSupplementaryAttachmentUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )

        let paperURL = baseURL.appendingPathComponent("Paper.pdf")
        try Data("paper".utf8).write(to: paperURL)
        let paper = try await importPaper.execute(sourceURL: paperURL)
        let mainAttachment = try await attachmentRepository.attachments(for: paper.id, role: .paper)[0]
        let mainStoredURL = try storage.resolve(relativePath: mainAttachment.relativePath)

        do {
            try await deleteSupplementary.execute(paperID: paper.id, attachmentID: mainAttachment.id)
            XCTFail("Expected paper zone file deletion through supplementary use case to be rejected.")
        } catch AppError.validation(let message) {
            XCTAssertEqual(message, "论文区文件不能作为附属文件删除。")
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: mainStoredURL.path))
        let paperAttachments = try await attachmentRepository.attachments(for: paper.id, role: .paper).map(\.id)
        XCTAssertEqual(paperAttachments, [mainAttachment.id])
    }

    func testLoadPaperForReadingCanLoadSpecificSupplementaryAttachment() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let readerStateRepository = SQLiteReaderStateRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let importPaper = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let importSupplementary = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let loadForReading = LoadPaperForReadingUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            readerStateRepository: readerStateRepository,
            fileStorageService: storage
        )

        let paperURL = baseURL.appendingPathComponent("Paper.pdf")
        let supplementURL = baseURL.appendingPathComponent("Supplement.pdf")
        let imageURL = baseURL.appendingPathComponent("figure.png")
        let otherPaperURL = baseURL.appendingPathComponent("Other.pdf")
        try Data("paper".utf8).write(to: paperURL)
        try Data("supplement".utf8).write(to: supplementURL)
        try Data("image".utf8).write(to: imageURL)
        try Data("other".utf8).write(to: otherPaperURL)

        let paper = try await importPaper.execute(sourceURL: paperURL)
        let supplement = try await importSupplementary.execute(paperID: paper.id, sourceURL: supplementURL)
        let image = try await importSupplementary.execute(paperID: paper.id, sourceURL: imageURL)
        let otherPaper = try await importPaper.execute(sourceURL: otherPaperURL)
        let otherSupplement = try await importSupplementary.execute(paperID: otherPaper.id, sourceURL: supplementURL)

        let mainBundle = try await loadForReading.execute(paperID: paper.id)
        let supplementBundle = try await loadForReading.execute(paperID: paper.id, attachmentID: supplement.id)
        let imageBundle = try await loadForReading.execute(paperID: paper.id, attachmentID: image.id)

        XCTAssertEqual(mainBundle.attachment.id, paper.mainAttachmentID)
        assertAttachmentMatches(supplementBundle.attachment, supplement)
        XCTAssertTrue(supplementBundle.fileURL.path.contains("/attachments/"))
        XCTAssertEqual(imageBundle.attachment.previewKind, .image)

        do {
            _ = try await loadForReading.execute(paperID: paper.id, attachmentID: otherSupplement.id)
            XCTFail("Expected attachment ownership check to reject another paper's attachment.")
        } catch AppError.notFound(let message) {
            XCTAssertEqual(message, "未找到指定附件。")
        }
    }

    func testPaperTextIndexSearchHandlesMultipleScopesForSamePaper() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "paper-shared-scope",
            title: "Shared Scope Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "main-source",
            createdAt: now,
            updatedAt: now
        )
        let mainAttachment = Attachment(
            id: "main-source",
            paperID: paper.id,
            fileName: "main.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-shared-scope/paper/main.pdf",
            fileSize: 100,
            checksum: nil,
            createdAt: now
        )
        let supplementaryAttachment = Attachment(
            id: "supplement-source",
            paperID: paper.id,
            fileName: "supplement.pdf",
            fileType: .pdf,
            role: .supplementary,
            relativePath: "Library/papers/paper-shared-scope/attachments/supplement.pdf",
            fileSize: 80,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(paper)
        try await attachmentRepository.insert(mainAttachment)
        try await attachmentRepository.insert(supplementaryAttachment)

        try await indexRepository.replaceIndex(PaperTextIndex(
            paperID: paper.id,
            attachmentID: mainAttachment.id,
            sourceKind: .paperPDF,
            sourceFileSize: mainAttachment.fileSize,
            chunkCount: 1,
            createdAt: now,
            updatedAt: now
        ), chunks: [
            PaperTextChunk(
                id: "main-chunk",
                paperID: paper.id,
                attachmentID: mainAttachment.id,
                sourceKind: .paperPDF,
                chunkIndex: 0,
                text: "shared retrieval",
                searchableText: "shared retrieval",
                createdAt: now,
                updatedAt: now
            )
        ])
        try await indexRepository.replaceIndex(PaperTextIndex(
            paperID: paper.id,
            attachmentID: supplementaryAttachment.id,
            sourceKind: .supplementaryPDF,
            sourceFileSize: supplementaryAttachment.fileSize,
            chunkCount: 1,
            createdAt: now,
            updatedAt: now
        ), chunks: [
            PaperTextChunk(
                id: "supplement-chunk",
                paperID: paper.id,
                attachmentID: supplementaryAttachment.id,
                sourceKind: .supplementaryPDF,
                chunkIndex: 0,
                text: "shared retrieval",
                searchableText: "shared retrieval",
                createdAt: now,
                updatedAt: now
            )
        ])

        let scopes = [
            PaperTextSearchScope(paperID: paper.id, attachmentID: mainAttachment.id),
            PaperTextSearchScope(paperID: paper.id, attachmentID: supplementaryAttachment.id)
        ]
        let fallbackHits = try await indexRepository.searchChunks(scopes: scopes, query: "", terms: [], limit: 10)
        let scoredHits = try await indexRepository.searchChunks(scopes: scopes, query: "shared retrieval", terms: ["shared", "retrieval"], limit: 10)
        let reversedScopes = scopes.reversed()
        let reversedFallbackHits = try await indexRepository.searchChunks(scopes: Array(reversedScopes), query: "", terms: [], limit: 10)
        let reversedScoredHits = try await indexRepository.searchChunks(scopes: Array(reversedScopes), query: "shared retrieval", terms: ["shared", "retrieval"], limit: 10)
        let duplicateScopeHits = try await indexRepository.searchChunks(scopes: [scopes[0], scopes[1], scopes[0]], query: "", terms: [], limit: 10)
        try database.execute("DROP TABLE IF EXISTS paper_text_chunks_fts;")
        let inMemoryScoredHits = try await indexRepository.searchChunks(scopes: Array(reversedScopes), query: "shared retrieval", terms: ["shared", "retrieval"], limit: 10)
        try await indexRepository.replaceIndex(PaperTextIndex(
            paperID: paper.id,
            attachmentID: mainAttachment.id,
            sourceKind: .paperPDF,
            sourceFileSize: mainAttachment.fileSize,
            chunkCount: 1,
            createdAt: now,
            updatedAt: now.addingTimeInterval(1)
        ), chunks: [
            PaperTextChunk(
                id: "main-chunk-reindexed",
                paperID: paper.id,
                attachmentID: mainAttachment.id,
                sourceKind: .paperPDF,
                chunkIndex: 0,
                text: "restored shared retrieval",
                searchableText: "restored shared retrieval",
                createdAt: now,
                updatedAt: now.addingTimeInterval(1)
            )
        ])
        let reindexedHits = try await indexRepository.searchChunks(scopes: scopes, query: "restored", terms: ["restored"], limit: 10)

        XCTAssertEqual(fallbackHits.map(\.chunk.attachmentID), [mainAttachment.id, supplementaryAttachment.id])
        XCTAssertEqual(scoredHits.map(\.chunk.attachmentID), [mainAttachment.id, supplementaryAttachment.id])
        XCTAssertEqual(reversedFallbackHits.map(\.chunk.attachmentID), [supplementaryAttachment.id, mainAttachment.id])
        XCTAssertEqual(reversedScoredHits.map(\.chunk.attachmentID), [supplementaryAttachment.id, mainAttachment.id])
        XCTAssertEqual(duplicateScopeHits.map(\.chunk.attachmentID), [mainAttachment.id, supplementaryAttachment.id])
        XCTAssertEqual(inMemoryScoredHits.map(\.chunk.attachmentID), [supplementaryAttachment.id, mainAttachment.id])
        XCTAssertEqual(reindexedHits.map(\.chunk.id), ["main-chunk-reindexed"])
    }

    func testChatRepositoryPersistsSessionAndMessages() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let now = Date()
        try await paperRepository.insert(Paper(
            id: "paper-1",
            title: "Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        ))
        let session = ChatSession(id: "session-1", paperID: "paper-1", title: "Chat", createdAt: now, updatedAt: now)

        try await chatRepository.createSession(session)
        try await chatRepository.appendMessage(ChatMessage(
            id: "message-1",
            sessionID: session.id,
            role: .user,
            content: "Hello",
            contextRefs: [
                ContextReference(
                    paperID: "paper-1",
                    attachmentID: nil,
                    pageStart: 0,
                    pageEnd: 0,
                    quote: "Quoted text"
                )
            ],
            createdAt: now
        ))
        try await chatRepository.appendMessage(ChatMessage(
            id: "message-2",
            sessionID: session.id,
            role: .assistant,
            content: "World",
            tokenUsage: TokenUsage(inputTokens: 12, outputTokens: 4),
            createdAt: now
        ))

        let latest = try await chatRepository.latestSession(for: "paper-1")
        let messages = try await chatRepository.messages(for: session.id)

        XCTAssertEqual(latest?.id, session.id)
        XCTAssertEqual(messages.map(\.content), ["Hello", "World"])
        XCTAssertEqual(messages.first?.contextRefs.first?.quote, "Quoted text")
        XCTAssertEqual(messages.last?.tokenUsage, TokenUsage(inputTokens: 12, outputTokens: 4))

        try await chatRepository.updateSessionConfiguration(
            sessionID: session.id,
            modelProfileID: "model-1",
            thinkingEnabled: true,
            selectedSkillID: nil
        )
        let configured = try await chatRepository.latestSession(for: "paper-1")
        XCTAssertEqual(configured?.modelProfileID, "model-1")
        XCTAssertEqual(configured?.thinkingEnabled, true)
    }

    func testChatRepositoryLatestSessionUsesInsertionTieBreakerWhenTimestampsMatch() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let now = Date()
        try await paperRepository.insert(Paper(
            id: "paper-1",
            title: "Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        ))
        try await chatRepository.createSession(ChatSession(
            id: "session-1",
            paperID: "paper-1",
            title: "First",
            createdAt: now,
            updatedAt: now
        ))
        try await chatRepository.createSession(ChatSession(
            id: "session-2",
            paperID: "paper-1",
            title: "Second",
            createdAt: now,
            updatedAt: now
        ))
        try await chatRepository.createSession(ChatSession(
            id: "project-session",
            paperID: "paper-1",
            projectID: "project-1",
            title: "Project",
            createdAt: now,
            updatedAt: now
        ))

        let latestPaperSession = try await chatRepository.latestSession(for: "paper-1")
        let latestProjectSession = try await chatRepository.latestSession(for: "paper-1", projectID: "project-1")

        XCTAssertEqual(latestPaperSession?.id, "session-2")
        XCTAssertEqual(latestProjectSession?.id, "project-session")
    }

    func testDeletingPaperCascadesChatHistory() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let now = Date()
        try await paperRepository.insert(Paper(
            id: "paper-delete-chat",
            title: "Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        ))
        let session = ChatSession(
            id: "session-delete-chat",
            paperID: "paper-delete-chat",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        try await chatRepository.createSession(session)
        try await chatRepository.appendMessage(ChatMessage(
            id: "message-delete-chat",
            sessionID: session.id,
            role: .user,
            content: "Hello",
            createdAt: now
        ))

        try await DeletePaperUseCase(
            paperRepository: paperRepository,
            projectRepository: projectRepository,
            fileStorageService: storage
        ).execute(paperID: "paper-delete-chat")

        let deletedSession = try await chatRepository.findSession(id: session.id)
        let remainingSessions = try await chatRepository.listSessions(for: "paper-delete-chat", projectID: nil)
        let remainingMessages = try await chatRepository.messages(for: session.id)
        XCTAssertNil(deletedSession)
        XCTAssertEqual(remainingSessions, [])
        XCTAssertEqual(remainingMessages, [])
    }

    func testChatHistoryRemainsBoundToPaperAfterFolderMove() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let folderRepository = SQLiteFolderRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let now = Date()
        try await paperRepository.insert(Paper(
            id: "paper-move-chat",
            title: "Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        ))
        let folderA = try await CreateFolderUseCase(folderRepository: folderRepository).execute(
            name: "A",
            parentFolderID: nil
        )
        let folderB = try await CreateFolderUseCase(folderRepository: folderRepository).execute(
            name: "B",
            parentFolderID: nil
        )
        let session = ChatSession(
            id: "session-move-chat",
            paperID: "paper-move-chat",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        try await chatRepository.createSession(session)
        try await chatRepository.appendMessage(ChatMessage(
            id: "message-move-chat",
            sessionID: session.id,
            role: .assistant,
            content: "Stored answer",
            createdAt: now
        ))

        try await MovePaperToFolderUseCase(folderRepository: folderRepository).execute(
            paperID: "paper-move-chat",
            folderID: folderA.id
        )
        try await RemovePaperFromFolderUseCase(folderRepository: folderRepository).execute(
            paperID: "paper-move-chat",
            folderID: folderA.id
        )
        try await MovePaperToFolderUseCase(folderRepository: folderRepository).execute(
            paperID: "paper-move-chat",
            folderID: folderB.id
        )

        let sessions = try await ListChatSessionsUseCase(chatRepository: chatRepository).execute(
            paperID: "paper-move-chat",
            projectID: nil
        )
        let loadedChat = try await SwitchChatSessionUseCase(chatRepository: chatRepository).execute(
            sessionID: session.id
        )

        XCTAssertEqual(sessions.map(\.id), [session.id])
        XCTAssertEqual(loadedChat.session.paperID, "paper-move-chat")
        XCTAssertEqual(loadedChat.messages.map(\.content), ["Stored answer"])
    }

    func testChatMemoryRepositoryPersistsSessionAndProjectSummaries() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let chatRepository = SQLiteChatRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let memoryRepository = SQLiteChatMemoryRepository(database: database)
        let now = Date()
        try await paperRepository.insert(Paper(
            id: "paper-1",
            title: "Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        ))
        try await projectRepository.insert(ResearchProject(
            id: "project-1",
            name: "Project",
            description: nil,
            mainPaperID: "paper-1",
            createdAt: now,
            updatedAt: now
        ))
        try await chatRepository.createSession(ChatSession(
            id: "session-1",
            paperID: "paper-1",
            projectID: "project-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        ))

        try await memoryRepository.upsertSessionSummary(ChatSessionSummary(
            id: "summary-1",
            sessionID: "session-1",
            summary: "Early objective summary",
            summarizedMessageCount: 12,
            lastSummarizedMessageID: "message-12",
            createdAt: now,
            updatedAt: now
        ))
        try await memoryRepository.upsertProjectSummary(ProjectContextSummary(
            id: "project-summary-1",
            projectID: "project-1",
            summary: "Project memory",
            sourceSessionIDs: ["session-1"],
            createdAt: now,
            updatedAt: now
        ))

        let sessionSummary = try await memoryRepository.sessionSummary(sessionID: "session-1")
        let projectSummary = try await memoryRepository.projectSummary(projectID: "project-1")

        XCTAssertEqual(sessionSummary?.summary, "Early objective summary")
        XCTAssertEqual(sessionSummary?.summarizedMessageCount, 12)
        XCTAssertEqual(sessionSummary?.lastSummarizedMessageID, "message-12")
        XCTAssertEqual(projectSummary?.summary, "Project memory")
        XCTAssertEqual(projectSummary?.sourceSessionIDs, ["session-1"])
    }

    func testModelProfileRepositoryPersistsThinkingAndChatFlags() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let repository = SQLiteModelProfileRepository(database: database)
        let now = Date()
        let profile = ModelProfile(
            id: "profile-1",
            displayName: "DeepSeek · deepseek-chat",
            providerKind: .deepSeek,
            baseURL: nil,
            modelName: "deepseek-chat",
            apiKeyRef: "model-profile-profile-1",
            temperature: 0.2,
            maxTokens: 1200,
            contextWindowTokens: 64_000,
            isDefault: true,
            allowsThinking: true,
            isEnabledInChat: true,
            createdAt: now,
            updatedAt: now
        )

        try await repository.upsert(profile)

        let foundProfile = try await repository.find(id: profile.id)
        let loaded = try XCTUnwrap(foundProfile)
        let chatEnabled = try await repository.chatEnabledProfiles()

        XCTAssertEqual(loaded.providerKind, .deepSeek)
        XCTAssertEqual(loaded.effectiveBaseURL, "https://api.deepseek.com")
        XCTAssertEqual(loaded.contextWindowTokens, 64_000)
        XCTAssertEqual(loaded.effectiveContextWindowTokens, 64_000)
        XCTAssertTrue(loaded.allowsThinking)
        XCTAssertTrue(loaded.isEnabledInChat)
        XCTAssertEqual(chatEnabled.map(\.id), [profile.id])
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func assertAttachmentMatches(
        _ actual: Attachment?,
        _ expected: Attachment,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let actual else {
            XCTFail("Expected non-nil attachment.", file: file, line: line)
            return
        }
        XCTAssertEqual(actual.id, expected.id, file: file, line: line)
        XCTAssertEqual(actual.paperID, expected.paperID, file: file, line: line)
        XCTAssertEqual(actual.fileName, expected.fileName, file: file, line: line)
        XCTAssertEqual(actual.fileType, expected.fileType, file: file, line: line)
        XCTAssertEqual(actual.role, expected.role, file: file, line: line)
        XCTAssertEqual(actual.relativePath, expected.relativePath, file: file, line: line)
        XCTAssertEqual(actual.fileSize, expected.fileSize, file: file, line: line)
        XCTAssertEqual(actual.checksum, expected.checksum, file: file, line: line)
        XCTAssertLessThan(abs(actual.createdAt.timeIntervalSince(expected.createdAt)), 1.0, file: file, line: line)
    }
}

private struct StubPaperMetadataExtractionService: PaperMetadataExtractionService {
    let metadata: PaperMetadata

    func metadata(from url: URL) async throws -> PaperMetadata {
        metadata
    }
}
#endif
