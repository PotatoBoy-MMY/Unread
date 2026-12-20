//
//  V02FeatureTests.swift
//  PaperReaderCoreTests
//
//  作用：覆盖 SQLite 迁移幂等性、翻译配置持久化、项目管理、正文/向量索引与 RAG 检索的综合单元测试。
//  运行：在安装 Xcode 工具链后通过 `swift test --filter V02FeatureTests` 运行。
//  输入：临时 SQLite 数据库与本地存储目录。
//  输出：验证核心仓储和用例在真实 SQLite 持久化层下的行为一致。
//  注意事项：缺失 XCTest 环境下通过 `#if canImport(XCTest)` 编译跳过。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class V02FeatureTests: XCTestCase {
    func testMigrationCreatesV9TablesAndIsIdempotent() throws {
        let baseURL = temporaryDirectory()
        let databaseURL = baseURL.appendingPathComponent("paperreader.sqlite")
        let database = try SQLiteDatabase(url: databaseURL)

        XCTAssertEqual(try migrationVersions(in: database), Array(1...26))
        XCTAssertTrue(try columnNames(table: "papers", in: database).contains("reading_seconds"))
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'projects';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'model_profiles';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'project_notes';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'app_settings';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'paper_text_indexes';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'paper_text_chunks';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'paper_text_sections';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'paper_text_embedding_indexes';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'paper_text_embeddings';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'chat_session_summaries';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'project_context_summaries';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'project_source_preferences';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'paper_notes';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'embedding_settings';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'paper_annotations';").isEmpty)
        XCTAssertTrue(try columnNames(table: "model_profiles", in: database).contains("allows_thinking"))
        XCTAssertTrue(try columnNames(table: "model_profiles", in: database).contains("is_enabled_in_chat"))
        XCTAssertTrue(try columnNames(table: "model_profiles", in: database).contains("context_window_tokens"))
        XCTAssertTrue(try columnNames(table: "chat_sessions", in: database).contains("thinking_enabled"))
        XCTAssertTrue(try columnNames(table: "chat_messages", in: database).contains("context_trace_json"))
        XCTAssertTrue(try columnNames(table: "attachments", in: database).contains("role"))
        XCTAssertTrue(try columnNames(table: "paper_text_indexes", in: database).contains("source_signature"))
        XCTAssertTrue(try columnNames(table: "paper_text_indexes", in: database).contains("extractor_version"))
        XCTAssertTrue(try columnNames(table: "paper_text_indexes", in: database).contains("chunker_version"))
        XCTAssertTrue(try columnNames(table: "paper_text_indexes", in: database).contains("index_status"))
        XCTAssertTrue(try columnNames(table: "paper_text_indexes", in: database).contains("error_message"))
        XCTAssertTrue(try columnNames(table: "paper_text_indexes", in: database).contains("source_kind"))
        XCTAssertTrue(try columnNames(table: "paper_text_chunks", in: database).contains("source_kind"))
        XCTAssertTrue(try columnNames(table: "paper_text_chunks", in: database).contains("page_start"))
        XCTAssertTrue(try columnNames(table: "paper_text_chunks", in: database).contains("page_end"))
        XCTAssertTrue(try columnNames(table: "paper_text_chunks", in: database).contains("document_char_start"))
        XCTAssertTrue(try columnNames(table: "paper_text_chunks", in: database).contains("document_char_end"))
        XCTAssertTrue(try columnNames(table: "paper_text_chunks", in: database).contains("token_estimate"))
        XCTAssertTrue(try columnNames(table: "paper_text_chunks", in: database).contains("section_id"))
        XCTAssertTrue(try columnNames(table: "paper_text_chunks", in: database).contains("section_key"))
        XCTAssertTrue(try columnNames(table: "paper_text_chunks", in: database).contains("section_title"))
        XCTAssertTrue(try columnNames(table: "paper_text_chunks", in: database).contains("heading_path_json"))
        XCTAssertTrue(try columnNames(table: "paper_text_embeddings", in: database).contains("vector"))
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'idx_attachments_single_paper_file';").isEmpty)
        XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'idx_paper_text_chunks_attachment_order';").isEmpty)
        if try ftsTableExists(in: database) {
            XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name = 'paper_text_chunks_ai';").isEmpty)
            XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name = 'paper_text_chunks_ad';").isEmpty)
            XCTAssertFalse(try database.query("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name = 'paper_text_chunks_au';").isEmpty)
        }

        let reopened = try SQLiteDatabase(url: databaseURL)
        XCTAssertEqual(try migrationVersions(in: reopened), Array(1...26))
    }

    func testStartupRecreatesMissingPaperTextFTSObjects() throws {
        let baseURL = temporaryDirectory()
        let databaseURL = baseURL.appendingPathComponent("paperreader.sqlite")
        do {
            let database = try SQLiteDatabase(url: databaseURL)
            guard try ftsTableExists(in: database) else {
                throw XCTSkip("SQLite build does not support FTS5.")
            }
            try database.execute("DROP TRIGGER IF EXISTS paper_text_chunks_ai;")
            try database.execute("DROP TRIGGER IF EXISTS paper_text_chunks_ad;")
            try database.execute("DROP TRIGGER IF EXISTS paper_text_chunks_au;")
            try database.execute("DROP TABLE IF EXISTS paper_text_chunks_fts;")
            XCTAssertFalse(try ftsTableExists(in: database))
        }

        let reopened = try SQLiteDatabase(url: databaseURL)
        XCTAssertTrue(try ftsTableExists(in: reopened))
        XCTAssertFalse(try reopened.query("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name = 'paper_text_chunks_ai';").isEmpty)
        XCTAssertFalse(try reopened.query("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name = 'paper_text_chunks_ad';").isEmpty)
        XCTAssertFalse(try reopened.query("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name = 'paper_text_chunks_au';").isEmpty)
    }

    func testDefaultTextExtractionRejectsOversizedPlainTextAttachment() async throws {
        let baseURL = temporaryDirectory()
        let textURL = baseURL.appendingPathComponent("oversized.md")
        try Data(repeating: 65, count: 1_025).write(to: textURL)
        let attachment = Attachment(
            id: "text-source",
            paperID: "paper-1",
            fileName: "oversized.md",
            fileType: .other,
            role: .supplementary,
            relativePath: "oversized.md",
            fileSize: 1_025,
            checksum: nil,
            createdAt: Date()
        )
        let service = DefaultTextExtractionService(
            pdfTextExtractionService: StubPDFTextExtractionService(text: ""),
            maxPlainTextBytes: 1_024
        )

        do {
            _ = try await service.pages(from: textURL, attachment: attachment)
            XCTFail("Expected oversized text attachment to be rejected.")
        } catch AppError.validation(let message) {
            XCTAssertTrue(message.contains("大小上限"))
        }
    }

    func testDefaultTextExtractionReadsSmallMarkdownAttachment() async throws {
        let baseURL = temporaryDirectory()
        let textURL = baseURL.appendingPathComponent("notes.md")
        try "# Note\nsmall markdown source".write(to: textURL, atomically: true, encoding: .utf8)
        let attachment = Attachment(
            id: "text-source",
            paperID: "paper-1",
            fileName: "notes.md",
            fileType: .other,
            role: .supplementary,
            relativePath: "notes.md",
            fileSize: 28,
            checksum: nil,
            createdAt: Date()
        )
        let service = DefaultTextExtractionService(
            pdfTextExtractionService: StubPDFTextExtractionService(text: ""),
            maxPlainTextBytes: 128
        )

        let pages = try await service.pages(from: textURL, attachment: attachment)

        XCTAssertEqual(pages, [PaperTextPage(pageIndex: 0, text: "# Note\nsmall markdown source")])
    }

    func testTranslationSettingsPersistAndOverwriteSingleKey() async throws {
        let baseURL = temporaryDirectory()
        let databaseURL = baseURL.appendingPathComponent("paperreader.sqlite")
        let repository = SQLiteTranslationSettingsRepository(database: try SQLiteDatabase(url: databaseURL))

        let defaultSettings = try await repository.load()
        XCTAssertEqual(defaultSettings, .default)

        try await repository.save(TranslationSettings(serviceKind: .google, targetLanguage: "zh-Hans"))
        let loadedGoogle = try await repository.load()
        XCTAssertEqual(loadedGoogle, TranslationSettings(serviceKind: .google, targetLanguage: "zh-Hans"))

        try await repository.save(TranslationSettings(serviceKind: .microsoft, targetLanguage: "zh-Hans"))
        let loadedMicrosoft = try await repository.load()
        XCTAssertEqual(loadedMicrosoft, TranslationSettings(serviceKind: .microsoft, targetLanguage: "zh-Hans"))

        try await repository.save(TranslationSettings(serviceKind: .llm, targetLanguage: "en", llmProviderKind: .anthropic))
        let loadedLLM = try await repository.load()
        XCTAssertEqual(loadedLLM, TranslationSettings(serviceKind: .llm, targetLanguage: "en", llmProviderKind: .anthropic))

        let rows = try SQLiteDatabase(url: databaseURL).query("SELECT * FROM app_settings WHERE key = 'translation';")
        XCTAssertEqual(rows.count, 1)

        let reopened = SQLiteTranslationSettingsRepository(database: try SQLiteDatabase(url: databaseURL))
        let reloadedLLM = try await reopened.load()
        XCTAssertEqual(reloadedLLM, TranslationSettings(serviceKind: .llm, targetLanguage: "en", llmProviderKind: .anthropic))
    }

    func testProjectAddAndSetMainDoesNotCopyPaperFile() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let importUseCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let importSupplementary = ImportSupplementaryAttachmentUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let createProject = CreateProjectUseCase(projectRepository: projectRepository)
        let addPaper = AddPaperToProjectUseCase(projectRepository: projectRepository)
        let setMain = SetProjectMainPaperUseCase(projectRepository: projectRepository)

        let sourceURL = baseURL.appendingPathComponent("Project Paper.pdf")
        let appendixURL = baseURL.appendingPathComponent("Appendix.pdf")
        try Data("pdf".utf8).write(to: sourceURL)
        try Data("appendix".utf8).write(to: appendixURL)
        let paper = try await importUseCase.execute(sourceURL: sourceURL)
        let supplementary = try await importSupplementary.execute(paperID: paper.id, sourceURL: appendixURL)
        let importedAttachments = try await attachmentRepository.attachments(for: paper.id)
        let attachment = importedAttachments[0]
        let importedURL = try storage.resolve(relativePath: attachment.relativePath)
        let project = try await createProject.execute(name: "Reading Group", description: nil, mainPaperID: paper.id)

        try await addPaper.execute(projectID: project.id, paperID: paper.id)
        try await setMain.execute(projectID: project.id, paperID: paper.id)

        let updatedProject = try await projectRepository.find(id: project.id)
        let projectPapers = try await projectRepository.papers(projectID: project.id)
        let attachmentsAfter = try await attachmentRepository.attachments(for: paper.id)

        let mainAttachment = try await attachmentRepository.mainAttachment(for: paper)
        let supplementaryIDs = try await attachmentRepository.supplementaryAttachments(for: paper.id).map(\.id)
        XCTAssertEqual(updatedProject?.mainPaperID, paper.id)
        XCTAssertEqual(projectPapers.map(\.id), [paper.id])
        XCTAssertEqual(mainAttachment?.id, attachment.id)
        XCTAssertEqual(attachmentsAfter.map(\.id).sorted(), [attachment.id, supplementary.id].sorted())
        XCTAssertEqual(supplementaryIDs, [supplementary.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.path))
    }

    func testAddingPaperToProjectWarmsTextAndRAGIndex() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let now = Date()
        let mainPaper = Paper(
            id: "auto-rag-main",
            title: "Auto RAG Main",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        let relatedPaper = Paper(
            id: "auto-rag-related",
            title: "Auto RAG Related",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "auto-rag-attachment",
            createdAt: now,
            updatedAt: now
        )
        let attachment = Attachment(
            id: "auto-rag-attachment",
            paperID: relatedPaper.id,
            fileName: "auto-rag.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/auto-rag-related/paper/auto-rag.pdf",
            fileSize: 64,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(mainPaper)
        try await paperRepository.insert(relatedPaper)
        try await attachmentRepository.insert(attachment)
        let attachmentURL = try storage.resolve(relativePath: attachment.relativePath)
        try FileManager.default.createDirectory(at: attachmentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("auto rag fixture".utf8).write(to: attachmentURL)

        let pageTextExtraction = RecordingPDFPageTextExtractionService(pages: [
            PaperTextPage(pageIndex: 0, text: "Auto RAG content is built immediately when this paper joins the project.")
        ])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: RecordingPDFTextExtractionService(fullDocumentText: "", pageRangeText: ""),
            pageTextExtractionService: pageTextExtraction,
            indexRepository: indexRepository
        )
        let embeddingProvider = RecordingEmbeddingProvider(version: "auto-rag.v1")
        let rag = EnsurePaperRAGIndexUseCase(
            ensureTextIndexUseCase: ensure,
            indexRepository: indexRepository,
            embeddingProvider: embeddingProvider
        )
        let warmIndex = WarmPaperTextIndexUseCase(
            paperRepository: paperRepository,
            ensureIndexUseCase: ensure,
            ragIndexUseCase: rag
        )
        let project = try await CreateProjectUseCase(projectRepository: projectRepository)
            .execute(name: "Auto RAG Project", description: nil, mainPaperID: mainPaper.id)

        try await AddPapersToProjectUseCase(projectRepository: projectRepository, warmIndexUseCase: warmIndex)
            .execute(projectID: project.id, paperIDs: [relatedPaper.id])

        let textIndex = try await indexRepository.index(paperID: relatedPaper.id, attachmentID: attachment.id)
        let embeddingIndex = try await indexRepository.embeddingIndex(
            paperID: relatedPaper.id,
            attachmentID: attachment.id,
            providerID: embeddingProvider.providerID,
            modelID: embeddingProvider.modelID,
            modelVersion: embeddingProvider.version
        )
        let embeddings = try await indexRepository.embeddings(
            scopes: [PaperTextSearchScope(paperID: relatedPaper.id, attachmentID: attachment.id)],
            providerID: embeddingProvider.providerID,
            modelID: embeddingProvider.modelID,
            modelVersion: embeddingProvider.version
        )

        XCTAssertEqual(textIndex?.state, .ready)
        XCTAssertEqual(embeddingIndex?.state, .ready)
        XCTAssertFalse(embeddings.isEmpty)
        XCTAssertEqual(pageTextExtraction.callCount, 1)
        XCTAssertEqual(embeddingProvider.callCount, 1)
    }

    func testProjectNotePersistsAsMarkdownFileAndProjectDeleteKeepsPaperFile() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let importUseCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let createProject = CreateProjectUseCase(projectRepository: projectRepository)
        let addPaper = AddPaperToProjectUseCase(projectRepository: projectRepository)
        let saveNote = SaveProjectNoteUseCase(
            projectRepository: projectRepository,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        )
        let loadNote = LoadProjectNoteUseCase(projectNoteRepository: projectNoteRepository, projectNoteStorage: noteStorage)
        let deleteProject = DeleteProjectUseCase(
            projectRepository: projectRepository,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        )

        let sourceURL = baseURL.appendingPathComponent("Project Note Paper.pdf")
        try Data("pdf".utf8).write(to: sourceURL)
        let paper = try await importUseCase.execute(sourceURL: sourceURL)
        let attachments = try await attachmentRepository.attachments(for: paper.id)
        let attachment = attachments[0]
        let attachmentURL = try storage.resolve(relativePath: attachment.relativePath)
        let project = try await createProject.execute(name: "Notes", description: nil, mainPaperID: paper.id)
        try await addPaper.execute(projectID: project.id, paperID: paper.id)

        let note = try await saveNote.execute(projectID: project.id, content: "# Project Notes\n\nKey idea")
        let loaded = try await loadNote.execute(projectID: project.id)

        XCTAssertFalse(note.relativePath.hasPrefix("/"))
        XCTAssertEqual(note.relativePath, "Library/projects/\(project.id)/notes/project.md")
        XCTAssertEqual(loaded.content, "# Project Notes\n\nKey idea")
        XCTAssertTrue(FileManager.default.fileExists(atPath: noteStorageURL(baseURL: baseURL, relativePath: note.relativePath).path))

        try await deleteProject.execute(projectID: project.id)

        let deletedProject = try await projectRepository.find(id: project.id)
        XCTAssertNil(deletedProject)
        XCTAssertTrue(FileManager.default.fileExists(atPath: attachmentURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteStorageURL(baseURL: baseURL, relativePath: note.relativePath).path))
    }

    func testDeleteProjectRejectsUnsafeProjectNotePathAndKeepsOutsideFile() async throws {
        let baseURL = temporaryDirectory()
        let outsideURL = baseURL.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString).md")
        try Data("keep".utf8).write(to: outsideURL)

        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let now = Date()
        let paper = Paper(id: "unsafe-note-paper", title: "Unsafe Note Paper", authors: [], year: nil, venue: nil, doi: nil, abstract: nil, tags: [], mainAttachmentID: nil, createdAt: now, updatedAt: now)
        try await paperRepository.insert(paper)
        let project = try await CreateProjectUseCase(projectRepository: projectRepository).execute(name: "Unsafe Note", description: nil, mainPaperID: paper.id)
        try await projectNoteRepository.upsert(ProjectNote(
            id: "note-1",
            projectID: project.id,
            relativePath: "../\(outsideURL.lastPathComponent)",
            createdAt: now,
            updatedAt: now
        ))

        do {
            try await DeleteProjectUseCase(
                projectRepository: projectRepository,
                projectNoteRepository: projectNoteRepository,
                projectNoteStorage: noteStorage
            ).execute(projectID: project.id)
            XCTFail("Expected file storage error.")
        } catch AppError.fileStorage {
        } catch {
            XCTFail("Expected file storage error, got \(error).")
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideURL.path))
        let survivingProject = try await projectRepository.find(id: project.id)
        XCTAssertNotNil(survivingProject)
    }

    func testSetMainPaperAndReorderPersistProjectPaperOrder() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let now = Date()
        let p1 = Paper(id: "p1", title: "Paper 1", authors: [], year: nil, venue: nil, doi: nil, abstract: nil, tags: [], mainAttachmentID: nil, createdAt: now, updatedAt: now)
        let p2 = Paper(id: "p2", title: "Paper 2", authors: [], year: nil, venue: nil, doi: nil, abstract: nil, tags: [], mainAttachmentID: nil, createdAt: now, updatedAt: now)
        let p3 = Paper(id: "p3", title: "Paper 3", authors: [], year: nil, venue: nil, doi: nil, abstract: nil, tags: [], mainAttachmentID: nil, createdAt: now, updatedAt: now)
        try await paperRepository.insert(p1)
        try await paperRepository.insert(p2)
        try await paperRepository.insert(p3)
        let project = try await CreateProjectUseCase(projectRepository: projectRepository).execute(name: "Ordering", description: nil, mainPaperID: p1.id)
        try await AddPapersToProjectUseCase(projectRepository: projectRepository).execute(projectID: project.id, paperIDs: [p1.id, p2.id, p3.id])

        let setMain = SetProjectMainPaperUseCase(projectRepository: projectRepository)
        try await setMain.execute(projectID: project.id, paperID: p2.id)
        try await ReorderProjectPapersUseCase(projectRepository: projectRepository).execute(projectID: project.id, orderedPaperIDs: [p2.id, p3.id, p1.id])

        let updatedProject = try await projectRepository.find(id: project.id)
        let refs = try await projectRepository.paperRefs(projectID: project.id)

        XCTAssertEqual(updatedProject?.mainPaperID, p2.id)
        XCTAssertEqual(refs.map(\.paperID), [p2.id, p3.id, p1.id])
        XCTAssertEqual(refs.map(\.orderIndex), [0, 1, 2])
        XCTAssertEqual(refs.filter { $0.role == .main }.map(\.paperID), [p2.id])
    }

    func testPaperTextIndexChunksSearchesAndRebuildsStaleCachedText() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "paper-index",
            title: "Indexed Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "attachment-index",
            createdAt: now,
            updatedAt: now
        )
        let attachment = Attachment(
            id: "attachment-index",
            paperID: paper.id,
            fileName: "indexed.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-index/paper/indexed.pdf",
            fileSize: 100,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(paper)
        try await attachmentRepository.insert(attachment)
        let project = ResearchProject(
            id: "project-index",
            name: "Index Project",
            description: nil,
            mainPaperID: paper.id,
            createdAt: now,
            updatedAt: now
        )
        try await projectRepository.insert(project)
        try await projectRepository.addPaper(projectID: project.id, paperID: paper.id, role: .main, orderIndex: 0)
        let attachmentURL = try storage.resolve(relativePath: attachment.relativePath)
        try FileManager.default.createDirectory(at: attachmentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("pdf-v1".utf8).write(to: attachmentURL)

        let fullTextExtraction = RecordingPDFTextExtractionService(
            fullDocumentText: "unused full document text",
            pageRangeText: ""
        )
        let pageTextExtraction = RecordingPDFPageTextExtractionService(pages: [
            PaperTextPage(pageIndex: 0, text: Array(repeating: "Preface overview introduces background framing.", count: 3).joined(separator: " ")),
            PaperTextPage(pageIndex: 1, text: Array(repeating: "Chapter four explains project-level retrieval.", count: 3).joined(separator: " ")),
            PaperTextPage(pageIndex: 2, text: Array(repeating: "第四章介绍缓存检索。", count: 14).joined()),
            PaperTextPage(pageIndex: 3, text: Array(repeating: "Appendix text about unrelated setup.", count: 4).joined(separator: " "))
        ])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: fullTextExtraction,
            pageTextExtractionService: pageTextExtraction,
            indexRepository: indexRepository,
            chunker: PaperTextChunker(maxCharacters: 200, overlapCharacters: 0)
        )
        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensure
        )
        let listStatuses = ListProjectSourceIndexStatusUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            indexRepository: indexRepository,
            pageTextExtractionService: pageTextExtraction
        )
        let warmPaperIndex = WarmPaperTextIndexUseCase(
            paperRepository: paperRepository,
            ensureIndexUseCase: ensure
        )
        let warmProjectIndexes = WarmProjectTextIndexesUseCase(
            projectRepository: projectRepository,
            listStatusUseCase: listStatuses,
            warmIndexUseCase: warmPaperIndex
        )
        let rebuildIndex = RebuildPaperTextIndexUseCase(
            paperRepository: paperRepository,
            ensureIndexUseCase: ensure
        )

        let initialStatuses = try await listStatuses.execute(projectID: project.id)
        XCTAssertEqual(initialStatuses.map(\.state), [.notIndexed])
        let warmedStatuses = try await warmProjectIndexes.execute(projectID: project.id)
        XCTAssertEqual(warmedStatuses.map(\.state), [.ready])
        XCTAssertEqual(pageTextExtraction.callCount, 1)
        let firstIndex = try await ensure.execute(paper: paper)
        let chunks = try await indexRepository.chunks(paperID: paper.id, attachmentID: attachment.id)
        let results = try await retrieve.execute(paperIDs: [paper.id], query: "project retrieval", limit: 2)
        let chineseResults = try await retrieve.execute(paperIDs: [paper.id], query: "请讲第四章", limit: 1)
        let fallbackResults = try await retrieve.execute(paperIDs: [paper.id], query: "unmatched source phrase", limit: 1)

        XCTAssertEqual(firstIndex?.chunkCount, chunks.count)
        XCTAssertEqual(firstIndex?.extractorVersion, "test-page-extractor.v1")
        XCTAssertEqual(firstIndex?.chunkerVersion, PaperTextChunker.currentVersion)
        XCTAssertTrue(firstIndex?.sourceSignature.hasPrefix("metadata:size=") == true)
        XCTAssertGreaterThanOrEqual(chunks.count, 3)
        XCTAssertEqual(results.first?.paper.id, paper.id)
        XCTAssertTrue(results.first?.chunk.text.contains("project-level retrieval") == true)
        XCTAssertEqual(results.first?.chunk.pageStart, 1)
        XCTAssertEqual(results.first?.chunk.pageEnd, 1)
        XCTAssertGreaterThan(results.first?.chunk.documentCharEnd ?? 0, results.first?.chunk.documentCharStart ?? 0)
        XCTAssertGreaterThan(results.first?.chunk.tokenEstimate ?? 0, 0)
        XCTAssertTrue(chineseResults.first?.chunk.text.contains("第四章") == true)
        XCTAssertEqual(chineseResults.first?.chunk.pageStart, 2)
        XCTAssertEqual(chineseResults.first?.chunk.pageEnd, 2)
        XCTAssertEqual(fallbackResults.first?.chunk.chunkIndex, 0)
        let fallbackScore = try XCTUnwrap(fallbackResults.first?.score)
        XCTAssertEqual(fallbackScore, 0.01, accuracy: 0.001)
        XCTAssertEqual(pageTextExtraction.callCount, 1)
        let rebuiltReadyIndex = try await rebuildIndex.execute(paperID: paper.id)
        XCTAssertEqual(rebuiltReadyIndex?.state, .ready)
        XCTAssertEqual(pageTextExtraction.callCount, 2)
        if try ftsTableExists(in: database) {
            XCTAssertFalse(try database.query("SELECT rowid FROM paper_text_chunks_fts WHERE paper_text_chunks_fts MATCH 'project*';").isEmpty)
        }

        pageTextExtraction.pages = [
            PaperTextPage(pageIndex: 0, text: "Replacement source mentions signature rebuild.")
        ]
        try Data("pdf-v2-with-different-size".utf8).write(to: attachmentURL)

        let staleStatuses = try await listStatuses.execute(projectID: project.id)
        XCTAssertEqual(staleStatuses.map(\.state), [.stale])
        let rebuiltIndex = try await ensure.execute(paper: paper)
        let rebuiltChunks = try await indexRepository.chunks(paperID: paper.id, attachmentID: attachment.id)
        XCTAssertNotEqual(rebuiltIndex?.sourceFileSize, firstIndex?.sourceFileSize)
        XCTAssertEqual(pageTextExtraction.callCount, 3)
        XCTAssertEqual(rebuiltChunks.count, 1)
        XCTAssertTrue(rebuiltChunks.first?.text.contains("signature rebuild") == true)

        let failingEnsure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: fullTextExtraction,
            pageTextExtractionService: FailingPDFPageTextExtractionService(),
            indexRepository: indexRepository,
            chunker: PaperTextChunker(maxCharacters: 200, overlapCharacters: 0)
        )
        do {
            _ = try await RebuildPaperTextIndexUseCase(
                paperRepository: paperRepository,
                ensureIndexUseCase: failingEnsure
            ).execute(paperID: paper.id)
            XCTFail("Expected indexing failure.")
        } catch AppError.fileStorage {
            XCTFail("Expected PDF extraction failure, got file storage error.")
        } catch {
        }
        let failedStatuses = try await ListProjectSourceIndexStatusUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            indexRepository: indexRepository,
            pageTextExtractionService: FailingPDFPageTextExtractionService()
        ).execute(projectID: project.id)
        let chunksAfterFailedRebuild = try await indexRepository.chunks(paperID: paper.id, attachmentID: attachment.id)
        let retrievalAfterFailedRebuild = try await retrieve.execute(paperIDs: [paper.id], query: "signature rebuild", limit: 1)
        XCTAssertEqual(failedStatuses.map(\.state), [.failed])
        XCTAssertEqual(failedStatuses.first?.chunkCount, rebuiltChunks.count)
        XCTAssertTrue(failedStatuses.first?.errorMessage?.contains("synthetic extraction failure") == true)
        XCTAssertEqual(chunksAfterFailedRebuild, rebuiltChunks)
        XCTAssertTrue(retrievalAfterFailedRebuild.first?.chunk.text.contains("signature rebuild") == true)

        let replacement = PaperTextIndex(
            paperID: paper.id,
            attachmentID: attachment.id,
            sourceFileSize: attachment.fileSize,
            chunkCount: 1,
            createdAt: now,
            updatedAt: now.addingTimeInterval(1)
        )
        try await indexRepository.replaceIndex(replacement, chunks: [
            PaperTextChunk(
                id: "replacement",
                paperID: paper.id,
                attachmentID: attachment.id,
                chunkIndex: 0,
                text: "Only replacement chunk mentions search.",
                searchableText: PaperTextChunker.searchableText("Only replacement chunk mentions search."),
                createdAt: now,
                updatedAt: now
            )
        ])
        let replacedChunks = try await indexRepository.chunks(paperID: paper.id, attachmentID: attachment.id)
        XCTAssertEqual(replacedChunks.map(\.id), ["replacement"])
    }

    func testRAGRecordsCascadeWhenAttachmentOrPaperIsDeleted() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let now = Date()

        let firstPaper = Paper(
            id: "paper-rag-cascade-attachment",
            title: "Cascade Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "attachment-rag-cascade",
            createdAt: now,
            updatedAt: now
        )
        let firstAttachment = Attachment(
            id: "attachment-rag-cascade",
            paperID: firstPaper.id,
            fileName: "cascade.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-rag-cascade-attachment/paper/cascade.pdf",
            fileSize: 100,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(firstPaper)
        try await attachmentRepository.insert(firstAttachment)
        try await seedRAGRecords(
            paper: firstPaper,
            attachment: firstAttachment,
            indexRepository: indexRepository,
            now: now
        )

        XCTAssertEqual(try tableCount("paper_text_sections", in: database), 1)
        XCTAssertEqual(try tableCount("paper_text_chunks", in: database), 1)
        XCTAssertEqual(try tableCount("paper_text_embedding_indexes", in: database), 1)
        XCTAssertEqual(try tableCount("paper_text_embeddings", in: database), 1)

        try await attachmentRepository.delete(id: firstAttachment.id, paperID: firstPaper.id)
        XCTAssertEqual(try tableCount("paper_text_sections", in: database), 0)
        XCTAssertEqual(try tableCount("paper_text_chunks", in: database), 0)
        XCTAssertEqual(try tableCount("paper_text_embedding_indexes", in: database), 0)
        XCTAssertEqual(try tableCount("paper_text_embeddings", in: database), 0)

        let secondPaper = Paper(
            id: "paper-rag-cascade-paper",
            title: "Cascade Paper 2",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "attachment-rag-cascade-2",
            createdAt: now,
            updatedAt: now
        )
        let secondAttachment = Attachment(
            id: "attachment-rag-cascade-2",
            paperID: secondPaper.id,
            fileName: "cascade-2.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-rag-cascade-paper/paper/cascade-2.pdf",
            fileSize: 100,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(secondPaper)
        try await attachmentRepository.insert(secondAttachment)
        try await seedRAGRecords(
            paper: secondPaper,
            attachment: secondAttachment,
            indexRepository: indexRepository,
            now: now
        )

        try await paperRepository.delete(id: secondPaper.id)
        XCTAssertEqual(try tableCount("paper_text_sections", in: database), 0)
        XCTAssertEqual(try tableCount("paper_text_chunks", in: database), 0)
        XCTAssertEqual(try tableCount("paper_text_embedding_indexes", in: database), 0)
        XCTAssertEqual(try tableCount("paper_text_embeddings", in: database), 0)
    }

    func testRAGMovesWithPaperAndChapterQueryPrefersChapterBody() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let folderRepository = SQLiteFolderRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "paper-rag-move",
            title: "Chapter Body Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "attachment-rag-move",
            createdAt: now,
            updatedAt: now
        )
        let attachment = Attachment(
            id: "attachment-rag-move",
            paperID: paper.id,
            fileName: "chapter-body.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-rag-move/paper/chapter-body.pdf",
            fileSize: 100,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(paper)
        try await attachmentRepository.insert(attachment)
        let attachmentURL = try storage.resolve(relativePath: attachment.relativePath)
        try FileManager.default.createDirectory(at: attachmentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("pdf".utf8).write(to: attachmentURL)

        let pageTextExtraction = RecordingPDFPageTextExtractionService(pages: [
            PaperTextPage(pageIndex: 0, text: "1 Introduction\nRoadmap says Section 3 will develop remaining machinery."),
            PaperTextPage(pageIndex: 1, text: "2 Background\nBackground content only."),
            PaperTextPage(pageIndex: 2, text: "3 Method\nTrue chapter three body explains datamodeling linear instantiation for deep neural networks."),
            PaperTextPage(pageIndex: 3, text: "3.2 Experiments\nSection 3.2 adds concrete implementation evidence."),
            PaperTextPage(pageIndex: 4, text: "5 Target Page\nThe fifth page has exact page evidence about structural lookup.")
        ])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: RecordingPDFTextExtractionService(fullDocumentText: "", pageRangeText: ""),
            pageTextExtractionService: pageTextExtraction,
            indexRepository: indexRepository,
            chunker: PaperTextChunker(maxCharacters: 180, overlapCharacters: 0)
        )
        let embeddingProvider = RecordingEmbeddingProvider(version: "rag.v1")
        let rag = EnsurePaperRAGIndexUseCase(
            ensureTextIndexUseCase: ensure,
            indexRepository: indexRepository,
            embeddingProvider: embeddingProvider
        )
        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensure,
            ragIndexUseCase: rag,
            embeddingProvider: embeddingProvider,
            embeddingCache: InMemoryTextEmbeddingCache()
        )

        let beforeMove = try await retrieve.execute(paperIDs: [paper.id], query: "第三章讲了什么？", limit: 2)
        XCTAssertTrue(beforeMove.first?.chunk.text.contains("True chapter three body") == true)
        XCTAssertFalse(beforeMove.first?.chunk.text.contains("Roadmap") == true)
        XCTAssertEqual(beforeMove.first?.chunk.sectionKey, "3")
        XCTAssertNotNil(beforeMove.first?.chunk.sectionTitle)
        let fifthPageHits = try await retrieve.execute(paperIDs: [paper.id], query: "你能看到论文第五页吗", limit: 2)
        XCTAssertTrue((fifthPageHits.first?.chunk.pageStart ?? 999) <= 4)
        XCTAssertTrue((fifthPageHits.first?.chunk.pageEnd ?? -1) >= 4)
        XCTAssertTrue(fifthPageHits.first?.chunk.text.contains("fifth page has exact page evidence") == true)
        let explicitFifthPageHits = try await retrieve.execute(
            paperIDs: [paper.id],
            query: "page lookup",
            limit: 2,
            requestedPageIndex: 4
        )
        XCTAssertTrue((explicitFifthPageHits.first?.chunk.pageStart ?? 999) <= 4)
        XCTAssertTrue((explicitFifthPageHits.first?.chunk.pageEnd ?? -1) >= 4)

        let folderA = try await CreateFolderUseCase(folderRepository: folderRepository).execute(name: "A", parentFolderID: nil)
        let folderB = try await CreateFolderUseCase(folderRepository: folderRepository).execute(name: "B", parentFolderID: nil)
        try await MovePaperToFolderUseCase(folderRepository: folderRepository).execute(paperID: paper.id, folderID: folderA.id)
        try await RemovePaperFromFolderUseCase(folderRepository: folderRepository).execute(paperID: paper.id, folderID: folderA.id)
        try await MovePaperToFolderUseCase(folderRepository: folderRepository).execute(paperID: paper.id, folderID: folderB.id)

        let afterMove = try await retrieve.execute(paperIDs: [paper.id], query: "第三章讲了什么？", limit: 2)
        XCTAssertEqual(afterMove.first?.chunk.id, beforeMove.first?.chunk.id)
        XCTAssertTrue(afterMove.first?.chunk.text.contains("True chapter three body") == true)
    }

    func testEmbeddingVersionChangeRebuildsAndFailureFallsBackToFTS() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "paper-rag-version",
            title: "Versioned RAG Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "attachment-rag-version",
            createdAt: now,
            updatedAt: now
        )
        let attachment = Attachment(
            id: "attachment-rag-version",
            paperID: paper.id,
            fileName: "versioned.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-rag-version/paper/versioned.pdf",
            fileSize: 100,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(paper)
        try await attachmentRepository.insert(attachment)
        let attachmentURL = try storage.resolve(relativePath: attachment.relativePath)
        try FileManager.default.createDirectory(at: attachmentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("pdf".utf8).write(to: attachmentURL)

        let pageTextExtraction = RecordingPDFPageTextExtractionService(pages: [
            PaperTextPage(pageIndex: 0, text: "3 Method\nmethod evidence survives embedding fallback.")
        ])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: RecordingPDFTextExtractionService(fullDocumentText: "", pageRangeText: ""),
            pageTextExtractionService: pageTextExtraction,
            indexRepository: indexRepository,
            chunker: PaperTextChunker(maxCharacters: 180, overlapCharacters: 0)
        )

        let providerV1 = RecordingEmbeddingProvider(version: "rag.v1")
        let indexV1 = try await EnsurePaperRAGIndexUseCase(
            ensureTextIndexUseCase: ensure,
            indexRepository: indexRepository,
            embeddingProvider: providerV1
        ).execute(paper: paper)
        XCTAssertEqual(indexV1.first?.modelVersion, "rag.v1")
        XCTAssertGreaterThan(providerV1.callCount, 0)

        let providerV2 = RecordingEmbeddingProvider(version: "rag.v2")
        let indexV2 = try await EnsurePaperRAGIndexUseCase(
            ensureTextIndexUseCase: ensure,
            indexRepository: indexRepository,
            embeddingProvider: providerV2
        ).execute(paper: paper)
        XCTAssertEqual(indexV2.first?.modelVersion, "rag.v2")
        XCTAssertGreaterThan(providerV2.callCount, 0)
        let readyEmbeddingIndex = try await indexRepository.embeddingIndex(
            paperID: paper.id,
            attachmentID: attachment.id,
            providerID: providerV2.providerID,
            modelID: providerV2.modelID,
            modelVersion: providerV2.version
        )
        XCTAssertEqual(readyEmbeddingIndex?.state, .ready)

        let failingProvider = RecordingEmbeddingProvider(version: "rag.fail", fails: true)
        let failingRAG = EnsurePaperRAGIndexUseCase(
            ensureTextIndexUseCase: ensure,
            indexRepository: indexRepository,
            embeddingProvider: failingProvider
        )
        let retrieveWithFailingRAG = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensure,
            ragIndexUseCase: failingRAG,
            embeddingProvider: failingProvider,
            embeddingCache: InMemoryTextEmbeddingCache()
        )
        let fallbackHits = try await retrieveWithFailingRAG.execute(
            paperIDs: [paper.id],
            query: "method evidence",
            limit: 1
        )
        XCTAssertTrue(fallbackHits.first?.chunk.text.contains("method evidence") == true)
        let failedEmbeddingIndex = try await indexRepository.embeddingIndex(
            paperID: paper.id,
            attachmentID: attachment.id,
            providerID: failingProvider.providerID,
            modelID: failingProvider.modelID,
            modelVersion: failingProvider.version
        )
        XCTAssertEqual(failedEmbeddingIndex?.state, .failed)
    }

    func testPaperTextChunkerKeepsCrossPageRanges() {
        let chunks = PaperTextChunker(maxCharacters: 200, overlapCharacters: 0).chunks(
            pages: [
                PaperTextPage(pageIndex: 4, text: "Section starts on this page."),
                PaperTextPage(pageIndex: 5, text: "Section continues on the next page.")
            ],
            paperID: "paper-cross-page",
            attachmentID: "attachment-cross-page"
        )

        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks.first?.pageStart, 4)
        XCTAssertEqual(chunks.first?.pageEnd, 5)
        XCTAssertEqual(chunks.first?.documentCharStart, 0)
        XCTAssertGreaterThan(chunks.first?.documentCharEnd ?? 0, 0)
        XCTAssertGreaterThan(chunks.first?.tokenEstimate ?? 0, 0)
    }

    func testPaperTextIndexFallsBackToFullDocumentExtractionWithoutPageService() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "paper-index-fallback",
            title: "Indexed Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "attachment-index-fallback",
            createdAt: now,
            updatedAt: now
        )
        let attachment = Attachment(
            id: "attachment-index-fallback",
            paperID: paper.id,
            fileName: "indexed.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-index-fallback/paper/indexed.pdf",
            fileSize: 100,
            checksum: nil,
            createdAt: now
        )
        try await paperRepository.insert(paper)
        try await attachmentRepository.insert(attachment)

        let textExtraction = RecordingPDFTextExtractionService(
            fullDocumentText: [
                Array(repeating: "Chapter four explains project-level retrieval.", count: 3).joined(separator: " "),
                Array(repeating: "第四章介绍缓存检索。", count: 14).joined(),
                Array(repeating: "Appendix text about unrelated setup.", count: 4).joined(separator: " ")
            ].joined(separator: "\n\n"),
            pageRangeText: ""
        )
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            indexRepository: indexRepository,
            chunker: PaperTextChunker(maxCharacters: 200, overlapCharacters: 10)
        )
        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensure
        )

        let firstIndex = try await ensure.execute(paper: paper)
        let chunks = try await indexRepository.chunks(paperID: paper.id, attachmentID: attachment.id)
        let results = try await retrieve.execute(paperIDs: [paper.id], query: "project retrieval", limit: 2)
        let chineseResults = try await retrieve.execute(paperIDs: [paper.id], query: "请讲第四章", limit: 1)

        XCTAssertEqual(firstIndex?.chunkCount, chunks.count)
        XCTAssertGreaterThanOrEqual(chunks.count, 2)
        XCTAssertEqual(results.first?.paper.id, paper.id)
        XCTAssertTrue(results.first?.chunk.text.contains("project-level retrieval") == true)
        XCTAssertTrue(chineseResults.first?.chunk.text.contains("第四章") == true)
        XCTAssertEqual(chunks.first?.pageStart, 0)
        XCTAssertEqual(chunks.first?.pageEnd, 0)

        let replacement = PaperTextIndex(
            paperID: paper.id,
            attachmentID: attachment.id,
            sourceFileSize: attachment.fileSize,
            chunkCount: 1,
            createdAt: now,
            updatedAt: now.addingTimeInterval(1)
        )
        try await indexRepository.replaceIndex(replacement, chunks: [
            PaperTextChunk(
                id: "replacement",
                paperID: paper.id,
                attachmentID: attachment.id,
                chunkIndex: 0,
                text: "Only replacement chunk mentions search.",
                searchableText: PaperTextChunker.searchableText("Only replacement chunk mentions search."),
                createdAt: now,
                updatedAt: now
            )
        ])
        let replacedChunks = try await indexRepository.chunks(paperID: paper.id, attachmentID: attachment.id)
        XCTAssertEqual(replacedChunks.map(\.id), ["replacement"])
    }

    func testProjectSourceIndexIncludesSupplementaryPDFMarkdownAndUnsupportedAttachments() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let sourcePreferenceRepository = SQLiteProjectSourcePreferenceRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let indexRepository = SQLitePaperTextIndexRepository(database: database)
        let now = Date()
        let paper = Paper(
            id: "paper-multi-source",
            title: "Multi Source Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: "source-main",
            createdAt: now,
            updatedAt: now
        )
        let attachments = [
            Attachment(
                id: "source-main",
                paperID: paper.id,
                fileName: "main.pdf",
                fileType: .pdf,
                role: .paper,
                relativePath: "Library/papers/\(paper.id)/paper/main.pdf",
                fileSize: 10,
                checksum: nil,
                createdAt: now
            ),
            Attachment(
                id: "source-appendix",
                paperID: paper.id,
                fileName: "appendix.pdf",
                fileType: .pdf,
                role: .supplementary,
                relativePath: "Library/papers/\(paper.id)/attachments/appendix.pdf",
                fileSize: 11,
                checksum: nil,
                createdAt: now.addingTimeInterval(1)
            ),
            Attachment(
                id: "source-notes",
                paperID: paper.id,
                fileName: "notes.md",
                fileType: .other,
                role: .supplementary,
                relativePath: "Library/papers/\(paper.id)/attachments/notes.md",
                fileSize: 12,
                checksum: nil,
                createdAt: now.addingTimeInterval(2)
            ),
            Attachment(
                id: "source-data",
                paperID: paper.id,
                fileName: "data.bin",
                fileType: .other,
                role: .supplementary,
                relativePath: "Library/papers/\(paper.id)/attachments/data.bin",
                fileSize: 13,
                checksum: nil,
                createdAt: now.addingTimeInterval(3)
            )
        ]
        try await paperRepository.insert(paper)
        for attachment in attachments {
            try await attachmentRepository.insert(attachment)
            let fileURL = try storage.resolve(relativePath: attachment.relativePath)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("stored \(attachment.id)".utf8).write(to: fileURL)
        }
        try await projectRepository.insert(ResearchProject(
            id: "project-multi-source",
            name: "Multi Source Project",
            description: nil,
            mainPaperID: paper.id,
            createdAt: now,
            updatedAt: now
        ))
        try await projectRepository.addPaper(projectID: "project-multi-source", paperID: paper.id, role: .main, orderIndex: 0)

        let sourceExtraction = RecordingTextExtractionService(pagesByAttachmentID: [
            "source-main": [PaperTextPage(pageIndex: 0, text: "Main paper source covers baseline retrieval.")],
            "source-appendix": [PaperTextPage(pageIndex: 0, text: "Appendix theorem provides supplementary PDF evidence.")],
            "source-notes": [PaperTextPage(pageIndex: 0, text: "# Markdown protocol\n\nMarkdown note explains project source routing.")]
        ])
        let ensure = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: RecordingPDFTextExtractionService(fullDocumentText: "", pageRangeText: ""),
            sourceTextExtractionService: sourceExtraction,
            indexRepository: indexRepository,
            chunker: PaperTextChunker(maxCharacters: 90, overlapCharacters: 0)
        )
        let listStatuses = ListProjectSourceIndexStatusUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            indexRepository: indexRepository,
            sourcePreferenceRepository: sourcePreferenceRepository,
            sourceTextExtractionService: sourceExtraction
        )
        let warmProjectIndexes = WarmProjectTextIndexesUseCase(
            projectRepository: projectRepository,
            listStatusUseCase: listStatuses,
            warmIndexUseCase: WarmPaperTextIndexUseCase(
                paperRepository: paperRepository,
                ensureIndexUseCase: ensure
            )
        )
        let retrieve = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: indexRepository,
            ensureIndexUseCase: ensure,
            sourcePreferenceRepository: sourcePreferenceRepository
        )
        let setSourceExclusion = SetProjectSourceExclusionUseCase(
            projectRepository: projectRepository,
            sourcePreferenceRepository: sourcePreferenceRepository
        )

        let initialStatuses = try await listStatuses.execute(projectID: "project-multi-source")
        XCTAssertEqual(initialStatuses.map(\.sourceKind), [.paperPDF, .supplementaryPDF, .markdown, .unsupported])
        XCTAssertEqual(initialStatuses.map(\.state), [.notIndexed, .notIndexed, .notIndexed, .failed])
        XCTAssertEqual(initialStatuses.last?.isIndexable, false)
        XCTAssertTrue(initialStatuses.last?.errorMessage?.contains("不可索引") == true)

        let warmedStatuses = try await warmProjectIndexes.execute(projectID: "project-multi-source")
        XCTAssertEqual(warmedStatuses.map(\.sourceKind), [.paperPDF, .supplementaryPDF, .markdown, .unsupported])
        XCTAssertEqual(warmedStatuses.map(\.state), [.ready, .ready, .ready, .failed])
        XCTAssertEqual(sourceExtraction.callCounts["source-main"], 1)
        XCTAssertEqual(sourceExtraction.callCounts["source-appendix"], 1)
        XCTAssertEqual(sourceExtraction.callCounts["source-notes"], 1)
        XCTAssertNil(sourceExtraction.callCounts["source-data"])

        let appendixResults = try await retrieve.execute(paperIDs: [paper.id], query: "appendix theorem", limit: 1)
        XCTAssertEqual(appendixResults.first?.sourceKind, .supplementaryPDF)
        XCTAssertEqual(appendixResults.first?.sourceFileName, "appendix.pdf")
        XCTAssertTrue(appendixResults.first?.chunk.text.contains("supplementary PDF evidence") == true)

        let markdownResults = try await retrieve.execute(paperIDs: [paper.id], query: "markdown protocol", limit: 1)
        XCTAssertEqual(markdownResults.first?.sourceKind, .markdown)
        XCTAssertEqual(markdownResults.first?.sourceFileName, "notes.md")
        XCTAssertTrue(markdownResults.first?.chunk.text.contains("project source routing") == true)

        try await setSourceExclusion.execute(
            projectID: "project-multi-source",
            paperID: paper.id,
            attachmentID: "source-notes",
            sourceKind: .markdown,
            isExcluded: true
        )
        let excludedStatuses = try await listStatuses.execute(projectID: "project-multi-source")
        XCTAssertEqual(excludedStatuses.first(where: { $0.attachmentID == "source-notes" })?.isExcluded, true)
        let excludedMarkdownResults = try await retrieve.execute(
            paperIDs: [paper.id],
            query: "markdown protocol",
            limit: 1,
            projectID: "project-multi-source"
        )
        XCTAssertNotEqual(excludedMarkdownResults.first?.sourceKind, .markdown)
        let directMarkdownResults = try await retrieve.execute(paperIDs: [paper.id], query: "markdown protocol", limit: 1)
        XCTAssertEqual(directMarkdownResults.first?.sourceKind, .markdown)
        XCTAssertTrue(attachments.allSatisfy { !$0.relativePath.hasPrefix("/") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: baseURL.appendingPathComponent("Library/projects").path))
    }

    func testContextBuilderIncludesSelectionHistoryAndProjectRelatedPaper() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let sourcePreferenceRepository = SQLiteProjectSourcePreferenceRepository(database: database)
        let paperTextIndexRepository = SQLitePaperTextIndexRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let now = Date()

        let currentPaper = Paper(
            id: "paper-current",
            title: "Main Paper",
            authors: ["Ada"],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: "Main abstract",
            tags: [],
            mainAttachmentID: "attachment-current",
            createdAt: now,
            updatedAt: now
        )
        let relatedPaper = Paper(
            id: "paper-related",
            title: "Related Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: "Related abstract",
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepository.insert(currentPaper)
        try await paperRepository.insert(relatedPaper)
        try await attachmentRepository.insert(Attachment(
            id: "attachment-current",
            paperID: currentPaper.id,
            fileName: "main.pdf",
            fileType: .pdf,
            relativePath: "Library/papers/paper-current/attachments/main.pdf",
            fileSize: 3,
            checksum: nil,
            createdAt: now
        ))
        try await projectRepository.insert(ResearchProject(
            id: "project-1",
            name: "Project Context",
            description: nil,
            mainPaperID: currentPaper.id,
            createdAt: now,
            updatedAt: now
        ))
        try await projectRepository.addPaper(projectID: "project-1", paperID: currentPaper.id, role: .main, orderIndex: 0)
        try await projectRepository.addPaper(projectID: "project-1", paperID: relatedPaper.id, role: .related, orderIndex: 1)
        _ = try await SaveProjectNoteUseCase(
            projectRepository: projectRepository,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        ).execute(projectID: "project-1", content: "Project note for agent context.")

        let textExtraction = RecordingPDFTextExtractionService(
            fullDocumentText: "Full paper source with Chapter 4 details",
            pageRangeText: "Nearby page text"
        )
        let ensureIndex = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            indexRepository: paperTextIndexRepository
        )
        let retrieveText = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: paperTextIndexRepository,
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

        let builder = DefaultContextBuilder(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            buildProjectContextUseCase: projectContextUseCase,
            retrievePaperTextChunksUseCase: retrieveText
        )
        let session = ChatSession(
            id: "session-1",
            paperID: currentPaper.id,
            projectID: "project-1",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        let userMessage = ChatMessage(id: "message-user", sessionID: session.id, role: .user, content: "Explain Chapter 4", createdAt: now)
        let history = [
            ChatMessage(id: "history-user", sessionID: session.id, role: .user, content: "Earlier question", createdAt: now),
            ChatMessage(id: "history-assistant", sessionID: session.id, role: .assistant, content: "Earlier answer", createdAt: now),
            ChatMessage(id: "history-system", sessionID: session.id, role: .system, content: "Internal note", createdAt: now)
        ]
        let ref = ContextReference(
            paperID: currentPaper.id,
            attachmentID: "attachment-current",
            pageStart: 0,
            pageEnd: 0,
            quote: "Selected quote"
        )

        let context = try await builder.buildContext(request: ContextBuildRequest(
            session: session,
            userMessage: userMessage,
            recentMessages: history,
            contextRefs: [ref],
            currentPage: 1,
            projectID: "project-1",
            modelProfile: nil,
            automaticContextEnabled: true
        ))

        let system = context.messages.first?.content ?? ""
        XCTAssertNotNil(context.composition)
        XCTAssertTrue(system.contains("Main Paper"))
        XCTAssertTrue(system.contains("[上下文组成]"))
        XCTAssertTrue(system.contains("[检索片段]"))
        XCTAssertTrue(system.contains("Chapter 4 details"))
        XCTAssertTrue(context.messages.last?.content.contains("Selected quote") == true)
        XCTAssertFalse(system.contains("Selected quote"))
        XCTAssertTrue(system.contains("Nearby page text"))
        XCTAssertTrue(system.contains("Project note for agent context."))
        XCTAssertTrue(system.contains("Related Paper"))
        XCTAssertTrue(system.contains("Related abstract"))
        XCTAssertTrue(context.composition?.entries.contains { $0.sourceType == .currentSelection && $0.decision == .included } == true)
        XCTAssertTrue(context.composition?.entries.contains { $0.sourceType == .retrievedPaperChunk && $0.paperTitle == "Main Paper" } == true)
        XCTAssertTrue(textExtraction.calls.contains { $0.pageRange == nil && $0.maxCharacters == Int.max })
        XCTAssertTrue(textExtraction.calls.contains { $0.pageRange == 0...2 && $0.maxCharacters > 0 && $0.maxCharacters != 6_000 })
        XCTAssertEqual(context.messages.map(\.role), [.system, .user, .assistant, .user])
        XCTAssertEqual(context.messages[1], LLMMessage(role: .user, content: "Earlier question"))
        XCTAssertEqual(context.messages[2], LLMMessage(role: .assistant, content: "Earlier answer"))
        XCTAssertTrue(context.messages.last?.content.contains("Explain Chapter 4") == true)

        let manualOnlyContext = try await builder.buildContext(request: ContextBuildRequest(
            session: session,
            userMessage: userMessage,
            recentMessages: history,
            contextRefs: [ref],
            currentPage: 1,
            projectID: "project-1",
            modelProfile: nil,
            automaticContextEnabled: false
        ))
        let manualOnlySystem = manualOnlyContext.messages.first?.content ?? ""
        XCTAssertFalse(manualOnlySystem.contains("Main Paper"))
        XCTAssertFalse(manualOnlySystem.contains("Chapter 4 details"))
        XCTAssertFalse(manualOnlySystem.contains("Nearby page text"))
        XCTAssertFalse(manualOnlySystem.contains("Project note for agent context."))
        XCTAssertFalse(manualOnlySystem.contains("Selected quote"))
        XCTAssertTrue(manualOnlyContext.messages.last?.content.contains("Selected quote") == true)
        XCTAssertEqual(manualOnlyContext.messages.map(\.role), [.system, .user])

        try await SetProjectSourceExclusionUseCase(
            projectRepository: projectRepository,
            sourcePreferenceRepository: sourcePreferenceRepository
        ).execute(
            projectID: "project-1",
            paperID: currentPaper.id,
            attachmentID: "attachment-current",
            sourceKind: .paperPDF,
            isExcluded: true
        )
        let excludedProjectContextUseCase = BuildProjectContextUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage,
            sourcePreferenceRepository: sourcePreferenceRepository
        )
        let excludedRetrieveText = RetrievePaperTextChunksUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            indexRepository: paperTextIndexRepository,
            ensureIndexUseCase: ensureIndex,
            sourcePreferenceRepository: sourcePreferenceRepository
        )
        let excludedBuilder = DefaultContextBuilder(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            buildProjectContextUseCase: excludedProjectContextUseCase,
            retrievePaperTextChunksUseCase: excludedRetrieveText,
            sourcePreferenceRepository: sourcePreferenceRepository
        )
        let excludedContext = try await excludedBuilder.buildContext(request: ContextBuildRequest(
            session: session,
            userMessage: userMessage,
            recentMessages: history,
            contextRefs: [ref],
            currentPage: 1,
            projectID: "project-1",
            modelProfile: nil,
            automaticContextEnabled: true
        ))
        let excludedSystem = excludedContext.messages.first?.content ?? ""
        XCTAssertFalse(excludedSystem.contains("Main Paper"))
        XCTAssertFalse(excludedSystem.contains("Selected quote"))
        XCTAssertTrue(excludedContext.messages.last?.content.contains("Selected quote") == true)
        XCTAssertFalse(excludedSystem.contains("Nearby page text"))
        XCTAssertFalse(excludedSystem.contains("Chapter 4 details"))
        XCTAssertFalse(excludedSystem.contains("Project note for agent context."))
        XCTAssertFalse(excludedContext.messages.contains { $0.content == "Earlier question" })
        XCTAssertEqual(excludedContext.messages.map(\.role), [.system, .user])
        XCTAssertTrue(excludedContext.composition?.entries.contains { $0.sourceType == .currentSelection && $0.decision == .included } == true)
    }

    func testContextBuilderIncludesMemorySummariesWithoutRepeatingSummarizedHistory() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let chatMemoryRepository = SQLiteChatMemoryRepository(database: database)
        let sourcePreferenceRepository = SQLiteProjectSourcePreferenceRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let textExtraction = StubPDFTextExtractionService(text: "")
        let now = Date()
        let paper = Paper(
            id: "paper-memory",
            title: "Memory Paper",
            authors: [],
            year: nil,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            createdAt: now,
            updatedAt: now
        )
        try await paperRepository.insert(paper)
        try await attachmentRepository.insert(Attachment(
            id: "memory-source",
            paperID: paper.id,
            fileName: "memory-source.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/paper-memory/paper/memory-source.pdf",
            fileSize: 3,
            checksum: nil,
            createdAt: now
        ))
        try await projectRepository.insert(ResearchProject(
            id: "project-memory",
            name: "Memory Project",
            description: "Project description",
            mainPaperID: paper.id,
            createdAt: now,
            updatedAt: now
        ))
        try await projectRepository.addPaper(projectID: "project-memory", paperID: paper.id, role: .main, orderIndex: 0)

        let chatRepository = SQLiteChatRepository(database: database)
        let session = ChatSession(
            id: "session-memory",
            paperID: paper.id,
            projectID: "project-memory",
            title: "Chat",
            createdAt: now,
            updatedAt: now
        )
        try await chatRepository.createSession(session)

        try await chatMemoryRepository.upsertSessionSummary(ChatSessionSummary(
            id: "summary-memory",
            sessionID: session.id,
            summary: "会话摘要：早期目标是比较 CMP oracle 与项目检索计划。",
            summarizedMessageCount: 2,
            lastSummarizedMessageID: "old-assistant",
            createdAt: now,
            updatedAt: now
        ))
        try await chatMemoryRepository.upsertProjectSummary(ProjectContextSummary(
            id: "project-summary-memory",
            projectID: "project-memory",
            summary: "项目长期摘要：保留 CMP oracle 与项目级上下文构建的共同目标。",
            sourceSessionIDs: [session.id],
            createdAt: now,
            updatedAt: now
        ))

        let builder = DefaultContextBuilder(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            buildProjectContextUseCase: BuildProjectContextUseCase(
                projectRepository: projectRepository,
                attachmentRepository: attachmentRepository,
                fileStorageService: storage,
                textExtractionService: textExtraction,
                projectNoteRepository: projectNoteRepository,
                projectNoteStorage: noteStorage
            ),
            chatMemoryRepository: chatMemoryRepository
        )
        let history = [
            ChatMessage(id: "old-user", sessionID: session.id, role: .user, content: "old raw objective should be summarized", createdAt: now),
            ChatMessage(id: "old-assistant", sessionID: session.id, role: .assistant, content: "old raw answer should be summarized", createdAt: now),
            ChatMessage(id: "latest-user", sessionID: session.id, role: .user, content: "latest raw question should remain", createdAt: now)
        ]

        let context = try await builder.buildContext(request: ContextBuildRequest(
            session: session,
            userMessage: ChatMessage(id: "current-user", sessionID: session.id, role: .user, content: "Continue", createdAt: now),
            recentMessages: history,
            contextRefs: [],
            currentPage: 0,
            projectID: "project-memory",
            modelProfile: nil,
            automaticContextEnabled: true
        ))

        let system = context.messages.first?.content ?? ""
        XCTAssertTrue(system.contains("早期目标是比较 CMP oracle"))
        XCTAssertTrue(system.contains("项目长期摘要"))
        XCTAssertTrue(context.composition?.entries.contains { $0.sourceType == .conversationSummary && $0.decision == .included } == true)
        XCTAssertTrue(context.composition?.entries.contains { $0.sourceType == .projectSummary && $0.decision == .included } == true)
        XCTAssertFalse(context.messages.contains { $0.content == "old raw objective should be summarized" })
        XCTAssertTrue(context.messages.contains { $0.content == "latest raw question should remain" })

        try await sourcePreferenceRepository.setSourceExcluded(
            projectID: "project-memory",
            paperID: paper.id,
            attachmentID: "memory-source",
            sourceKind: .paperPDF,
            isExcluded: true
        )
        let excludedBuilder = DefaultContextBuilder(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: textExtraction,
            buildProjectContextUseCase: BuildProjectContextUseCase(
                projectRepository: projectRepository,
                attachmentRepository: attachmentRepository,
                fileStorageService: storage,
                textExtractionService: textExtraction,
                projectNoteRepository: projectNoteRepository,
                projectNoteStorage: noteStorage,
                sourcePreferenceRepository: sourcePreferenceRepository
            ),
            chatMemoryRepository: chatMemoryRepository,
            sourcePreferenceRepository: sourcePreferenceRepository
        )
        let excludedContext = try await excludedBuilder.buildContext(request: ContextBuildRequest(
            session: session,
            userMessage: ChatMessage(id: "current-user-2", sessionID: session.id, role: .user, content: "Continue", createdAt: now),
            recentMessages: history,
            contextRefs: [],
            currentPage: 0,
            projectID: "project-memory",
            modelProfile: nil,
            automaticContextEnabled: true
        ))
        let excludedSystem = excludedContext.messages.first?.content ?? ""
        XCTAssertFalse(excludedSystem.contains("早期目标是比较 CMP oracle"))
        XCTAssertFalse(excludedSystem.contains("项目长期摘要"))
        XCTAssertFalse(excludedContext.messages.contains { $0.content == "latest raw question should remain" })
        XCTAssertEqual(excludedContext.messages.map(\.role), [.system, .user])
    }

    func testBuildProjectContextReturnsDescriptionNoteAndOrderedPapers() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let projectRepository = SQLiteProjectRepository(database: database)
        let projectNoteRepository = SQLiteProjectNoteRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)
        let now = Date()
        let main = Paper(id: "main", title: "Main", authors: [], year: nil, venue: nil, doi: nil, abstract: "Main abstract", tags: [], mainAttachmentID: nil, createdAt: now, updatedAt: now)
        let related = Paper(id: "related", title: "Related", authors: [], year: nil, venue: nil, doi: nil, abstract: "Related abstract", tags: [], mainAttachmentID: "related-attachment", createdAt: now, updatedAt: now)
        try await paperRepository.insert(main)
        try await paperRepository.insert(related)
        try await attachmentRepository.insert(Attachment(
            id: "related-attachment",
            paperID: related.id,
            fileName: "related.pdf",
            fileType: .pdf,
            relativePath: "Library/papers/related/attachments/related.pdf",
            fileSize: 3,
            checksum: nil,
            createdAt: now
        ))
        let project = try await CreateProjectUseCase(projectRepository: projectRepository).execute(name: "Context", description: "Project description", mainPaperID: main.id)
        try await AddPapersToProjectUseCase(projectRepository: projectRepository).execute(projectID: project.id, paperIDs: [related.id, main.id])
        try await SetProjectMainPaperUseCase(projectRepository: projectRepository).execute(projectID: project.id, paperID: main.id)
        _ = try await SaveProjectNoteUseCase(
            projectRepository: projectRepository,
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        ).execute(projectID: project.id, content: "Markdown note")

        let snapshot = try await BuildProjectContextUseCase(
            projectRepository: projectRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            textExtractionService: RecordingPDFTextExtractionService(fullDocumentText: "unused", pageRangeText: "unused"),
            projectNoteRepository: projectNoteRepository,
            projectNoteStorage: noteStorage
        ).execute(projectID: project.id, currentPaperID: main.id)

        XCTAssertEqual(snapshot.project.description, "Project description")
        XCTAssertEqual(snapshot.noteContent, "Markdown note")
        XCTAssertEqual(snapshot.papers.map { $0.paper.id }, [main.id, related.id])
        XCTAssertEqual(snapshot.mainPaper?.paper.id, main.id)
        XCTAssertEqual(snapshot.relatedPapers.map { $0.paper.id }, [related.id])
        XCTAssertEqual(snapshot.relatedPapers.first?.snippet, "Related abstract")
    }

    private func migrationVersions(in database: SQLiteDatabase) throws -> [Int] {
        let rows = try database.query("SELECT version FROM schema_migrations ORDER BY version ASC;")
        return rows.compactMap { $0["version"]?.intValue.map(Int.init) }
    }

    private func columnNames(table: String, in database: SQLiteDatabase) throws -> [String] {
        let rows = try database.query("PRAGMA table_info(\(table));")
        return rows.compactMap { $0["name"]?.stringValue }
    }

    private func ftsTableExists(in database: SQLiteDatabase) throws -> Bool {
        let rows = try database.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'paper_text_chunks_fts';")
        return !rows.isEmpty
    }

    private func tableCount(_ table: String, in database: SQLiteDatabase) throws -> Int {
        let rows = try database.query("SELECT count(*) AS count FROM \(table);")
        return Int(rows.first?["count"]?.intValue ?? 0)
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func noteStorageURL(baseURL: URL, relativePath: String) -> URL {
        baseURL.appendingPathComponent(relativePath, isDirectory: false)
    }

    private func seedRAGRecords(
        paper: Paper,
        attachment: Attachment,
        indexRepository: PaperTextIndexRepository,
        now: Date
    ) async throws {
        let section = PaperTextSection(
            id: "\(attachment.id)-section",
            paperID: paper.id,
            attachmentID: attachment.id,
            sectionKey: "3",
            title: "Method",
            level: 1,
            pageStart: 0,
            pageEnd: 0,
            documentCharStart: 0,
            documentCharEnd: 64,
            chunkStartIndex: 0,
            chunkEndIndex: 0,
            createdAt: now,
            updatedAt: now
        )
        let chunk = PaperTextChunk(
            id: "\(attachment.id)-chunk",
            paperID: paper.id,
            attachmentID: attachment.id,
            chunkIndex: 0,
            text: "3 Method\nCascade chunk body.",
            searchableText: PaperTextChunker.searchableText("3 Method\nCascade chunk body."),
            sectionID: section.id,
            sectionKey: section.sectionKey,
            sectionTitle: section.title,
            headingPath: [section.title],
            createdAt: now,
            updatedAt: now
        )
        let index = PaperTextIndex(
            paperID: paper.id,
            attachmentID: attachment.id,
            sourceFileSize: attachment.fileSize,
            chunkCount: 1,
            createdAt: now,
            updatedAt: now
        )
        try await indexRepository.replaceIndex(index, chunks: [chunk], sections: [section])
        try await indexRepository.replaceEmbeddingIndex(PaperTextEmbeddingIndex(
            paperID: paper.id,
            attachmentID: attachment.id,
            providerID: "fixture",
            modelID: "embedding-default",
            modelVersion: "v1",
            dimensions: 3,
            chunkCount: 1,
            createdAt: now,
            updatedAt: now
        ), records: [
            PaperTextEmbeddingRecord(
                id: "\(attachment.id)-embedding",
                chunkID: chunk.id,
                paperID: paper.id,
                attachmentID: attachment.id,
                providerID: "fixture",
                modelID: "embedding-default",
                modelVersion: "v1",
                dimensions: 3,
                embedding: TextEmbedding(values: [1, 0, 0]),
                createdAt: now,
                updatedAt: now
            )
        ])
    }
}

private struct StubPDFTextExtractionService: PDFTextExtractionService {
    let stubText: String

    init(text: String) {
        self.stubText = text
    }

    func text(from url: URL, pageRange: ClosedRange<Int>?, maxCharacters: Int) async throws -> String {
        String(stubText.prefix(maxCharacters))
    }
}

private final class RecordingPDFTextExtractionService: PDFTextExtractionService, @unchecked Sendable {
    private let fullDocumentText: String
    private let pageRangeText: String
    private let lock = NSLock()
    private var recordedCalls: [(pageRange: ClosedRange<Int>?, maxCharacters: Int)] = []

    var calls: [(pageRange: ClosedRange<Int>?, maxCharacters: Int)] {
        lock.lock()
        defer { lock.unlock() }
        return recordedCalls
    }

    init(fullDocumentText: String, pageRangeText: String) {
        self.fullDocumentText = fullDocumentText
        self.pageRangeText = pageRangeText
    }

    func text(from url: URL, pageRange: ClosedRange<Int>?, maxCharacters: Int) async throws -> String {
        lock.withLock {
            recordedCalls.append((pageRange: pageRange, maxCharacters: maxCharacters))
        }

        let text = pageRange == nil ? fullDocumentText : pageRangeText
        return String(text.prefix(maxCharacters))
    }
}

private final class RecordingPDFPageTextExtractionService: PDFPageTextExtractionService, @unchecked Sendable {
    let extractorVersion = "test-page-extractor.v1"

    private let lock = NSLock()
    private var pagesToReturn: [PaperTextPage]
    private var recordedCallCount = 0

    var pages: [PaperTextPage] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return pagesToReturn
        }
        set {
            lock.lock()
            pagesToReturn = newValue
            lock.unlock()
        }
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return recordedCallCount
    }

    init(pages: [PaperTextPage]) {
        self.pagesToReturn = pages
    }

    func pages(from url: URL) async throws -> [PaperTextPage] {
        lock.withLock {
            recordedCallCount += 1
            return pagesToReturn
        }
    }
}

private struct FailingPDFPageTextExtractionService: PDFPageTextExtractionService {
    let extractorVersion = "test-page-extractor.v1"

    func pages(from url: URL) async throws -> [PaperTextPage] {
        throw AppError.validation("synthetic extraction failure")
    }
}

private final class RecordingEmbeddingProvider: TextEmbeddingProvider, @unchecked Sendable {
    let providerID = "fixture"
    let modelID = "embedding-default"
    let version: String
    private let fails: Bool
    private let lock = NSLock()
    private var recordedCallCount = 0

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return recordedCallCount
    }

    init(version: String, fails: Bool = false) {
        self.version = version
        self.fails = fails
    }

    func embeddings(for texts: [String]) async throws -> [TextEmbedding] {
        lock.withLock {
            recordedCallCount += 1
        }
        if fails {
            throw AppError.llm("synthetic embedding failure")
        }
        return texts.map { text in
            let normalized = text.lowercased()
            if normalized.contains("method") || normalized.contains("chapter three") || normalized.contains("第三章") {
                return TextEmbedding(values: [1, 0, 0])
            }
            if normalized.contains("experiment") || normalized.contains("3.2") {
                return TextEmbedding(values: [0, 1, 0])
            }
            return TextEmbedding(values: [0, 0, 1])
        }
    }
}

private final class RecordingTextExtractionService: TextExtractionService, @unchecked Sendable {
    private let pagesByAttachmentID: [String: [PaperTextPage]]
    private let lock = NSLock()
    private var recordedCallCounts: [String: Int] = [:]

    var callCounts: [String: Int] {
        lock.lock()
        defer { lock.unlock() }
        return recordedCallCounts
    }

    init(pagesByAttachmentID: [String: [PaperTextPage]]) {
        self.pagesByAttachmentID = pagesByAttachmentID
    }

    func descriptor(for attachment: Attachment) -> TextExtractionDescriptor {
        let sourceKind = PaperTextSourceKind.classify(attachment: attachment)
        guard sourceKind.isIndexable else {
            return TextExtractionDescriptor(
                sourceKind: sourceKind,
                extractorVersion: "test-unsupported.v1",
                isIndexable: false,
                unsupportedReason: "当前文件类型不可索引。"
            )
        }
        return TextExtractionDescriptor(
            sourceKind: sourceKind,
            extractorVersion: "test-source-extractor.v1",
            isIndexable: true
        )
    }

    func pages(from url: URL, attachment: Attachment) async throws -> [PaperTextPage] {
        lock.withLock {
            recordedCallCounts[attachment.id, default: 0] += 1
        }
        return pagesByAttachmentID[attachment.id] ?? []
    }
}
#endif
