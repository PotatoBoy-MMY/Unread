import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

/// 项目功能第一期测试 — 涵盖项目创建、论文引用保护、笔记 CRUD、迁移版本验证
final class ProjectFeatureTests: XCTestCase {

    // MARK: - 项目创建

    /// 创建项目必须指定主论文，且 project_papers 中应有 role = main 的记录
    func testCreateProjectRequiresMainPaper() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let projectRepo = SQLiteProjectRepository(database: database)
        let paperRepo = SQLitePaperRepository(database: database)

        // 插入一篇论文作为主论文
        let paperID = UUID().uuidString
        let paper = makePaper(id: paperID)
        try await paperRepo.insert(paper)

        // 创建项目，指定主论文
        let createUseCase = CreateProjectUseCase(projectRepository: projectRepo)
        let project = try await createUseCase.execute(
            name: "测试项目",
            description: "项目描述",
            mainPaperID: paperID
        )

        // 验证返回的 project.mainPaperID 正确
        XCTAssertEqual(project.mainPaperID, paperID)

        // 验证 project_papers 中有 role = main 的记录
        let refs = try await projectRepo.paperRefs(projectID: project.id)
        let mainRef = refs.first { $0.paperID == paperID }
        XCTAssertNotNil(mainRef, "project_papers 中应包含主论文记录")
        XCTAssertEqual(mainRef?.role, .main)
    }

    // MARK: - 主论文移除保护

    /// 不能移除项目的主论文
    func testCannotRemoveMainPaper() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let projectRepo = SQLiteProjectRepository(database: database)
        let paperRepo = SQLitePaperRepository(database: database)

        // 创建项目 + 主论文
        let paperID = UUID().uuidString
        try await paperRepo.insert(makePaper(id: paperID))
        let createUseCase = CreateProjectUseCase(projectRepository: projectRepo)
        let project = try await createUseCase.execute(
            name: "测试项目",
            description: nil,
            mainPaperID: paperID
        )

        // 尝试移除主论文，应抛出 validation 错误
        let removeUseCase = RemovePaperFromProjectUseCase(projectRepository: projectRepo)
        do {
            try await removeUseCase.execute(projectID: project.id, paperID: paperID)
            XCTFail("移除主论文应抛出错误")
        } catch let error as AppError {
            if case .validation = error {
                // 符合预期
            } else {
                XCTFail("期望 AppError.validation，实际得到 \(error)")
            }
        }
    }

    // MARK: - 论文删除保护

    /// 删除被项目引用的论文应失败
    func testCannotDeletePaperReferencedByProject() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let projectRepo = SQLiteProjectRepository(database: database)
        let paperRepo = SQLitePaperRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)

        // 创建项目 + 主论文
        let paperID = UUID().uuidString
        try await paperRepo.insert(makePaper(id: paperID))
        let createUseCase = CreateProjectUseCase(projectRepository: projectRepo)
        _ = try await createUseCase.execute(
            name: "引用测试项目",
            description: nil,
            mainPaperID: paperID
        )

        // 尝试删除被引用的论文
        let deleteUseCase = DeletePaperUseCase(
            paperRepository: paperRepo,
            projectRepository: projectRepo,
            fileStorageService: storage
        )
        do {
            try await deleteUseCase.execute(paperID: paperID)
            XCTFail("删除被项目引用的论文应抛出错误")
        } catch let error as AppError {
            if case .paperReferencedByProjects = error {
                // 符合预期
            } else {
                XCTFail("期望 AppError.paperReferencedByProjects，实际得到 \(error)")
            }
        }
    }

    /// 删除未被任何项目引用的论文应成功
    func testDeletePaperNotInProject() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let projectRepo = SQLiteProjectRepository(database: database)
        let paperRepo = SQLitePaperRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)

        // 插入两篇论文
        let paperInProject = UUID().uuidString
        let paperFree = UUID().uuidString
        try await paperRepo.insert(makePaper(id: paperInProject))
        try await paperRepo.insert(makePaper(id: paperFree))

        // 创建项目只用其中一篇
        let createUseCase = CreateProjectUseCase(projectRepository: projectRepo)
        _ = try await createUseCase.execute(
            name: "部分引用项目",
            description: nil,
            mainPaperID: paperInProject
        )

        // 删除未被引用的论文，应成功
        let deleteUseCase = DeletePaperUseCase(
            paperRepository: paperRepo,
            projectRepository: projectRepo,
            fileStorageService: storage
        )
        try await deleteUseCase.execute(paperID: paperFree)

        // 验证论文已删除
        let found = try await paperRepo.find(id: paperFree)
        XCTAssertNil(found, "未被引用的论文应已删除")
    }

    // MARK: - PaperNote CRUD

    /// 论文笔记的完整增删改查生命周期
    func testPaperNoteCRUD() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepo = SQLitePaperRepository(database: database)
        let noteRepo = SQLitePaperNoteRepository(database: database)
        let noteStorage = LocalPaperNoteStorage(baseURL: baseURL)

        // 插入一篇论文
        let paperID = UUID().uuidString
        try await paperRepo.insert(makePaper(id: paperID))

        // 创建笔记
        let createNoteUseCase = CreatePaperNoteUseCase(
            paperNoteRepository: noteRepo,
            paperNoteStorage: noteStorage,
            paperRepository: paperRepo
        )
        let note = try await createNoteUseCase.execute(paperID: paperID, title: "第一条笔记")

        // 列出笔记（验证 1 条）
        let listUseCase = ListPaperNotesUseCase(paperNoteRepository: noteRepo)
        var notes = try await listUseCase.execute(paperID: paperID)
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes.first?.title, "第一条笔记")

        // 更新笔记内容
        let updateUseCase = UpdatePaperNoteUseCase(
            paperNoteRepository: noteRepo,
            paperNoteStorage: noteStorage
        )
        let updated = try await updateUseCase.execute(
            noteID: note.id,
            title: "已更新标题",
            content: "笔记正文内容"
        )
        XCTAssertEqual(updated.title, "已更新标题")

        // 读取笔记内容（验证更新成功）
        let loadUseCase = LoadPaperNoteContentUseCase(
            paperNoteRepository: noteRepo,
            paperNoteStorage: noteStorage
        )
        let (loadedNote, content) = try await loadUseCase.execute(noteID: note.id)
        XCTAssertEqual(loadedNote.title, "已更新标题")
        XCTAssertEqual(content, "笔记正文内容")

        // 删除笔记
        let deleteUseCase = DeletePaperNoteUseCase(
            paperNoteRepository: noteRepo,
            paperNoteStorage: noteStorage
        )
        try await deleteUseCase.execute(noteID: note.id)

        // 列出笔记（验证 0 条）
        notes = try await listUseCase.execute(paperID: paperID)
        XCTAssertEqual(notes.count, 0, "删除后应没有笔记")
    }

    // MARK: - 迁移版本

    /// 验证迁移版本包含 V15，且 paper_notes 表存在
    func testMigrationIncludesV15() throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))

        let versions = try migrationVersions(in: database)
        XCTAssertTrue(versions.contains(15), "迁移版本应包含 15")

        // 验证 paper_notes 表存在
        let tables = try database.query(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'paper_notes';"
        )
        XCTAssertFalse(tables.isEmpty, "paper_notes 表应存在")
    }

    // MARK: - 项目功能修复回归测试

    func testRemovePaperClearsSourcePreferencesAndIgnoresLegacyOrphans() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let projectRepo = SQLiteProjectRepository(database: database)
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let prefRepo = SQLiteProjectSourcePreferenceRepository(database: database)

        let mainPaper = makePaper(id: UUID().uuidString)
        let relPaper = makePaper(id: UUID().uuidString)
        try await paperRepo.insert(mainPaper)
        try await paperRepo.insert(relPaper)
        let relAtt = Attachment(
            id: UUID().uuidString,
            paperID: relPaper.id,
            fileName: "rel.pdf",
            fileType: .pdf,
            role: .paper,
            relativePath: "Library/papers/\(relPaper.id)/main.pdf",
            fileSize: 12,
            checksum: "abc",
            createdAt: Date()
        )
        try await attachmentRepo.insert(relAtt)

        let project = try await CreateProjectUseCase(projectRepository: projectRepo)
            .execute(name: "排除清理测试", description: nil, mainPaperID: mainPaper.id)
        try await AddPapersToProjectUseCase(projectRepository: projectRepo)
            .execute(projectID: project.id, paperIDs: [relPaper.id])
        try await prefRepo.setSourceExcluded(
            projectID: project.id,
            paperID: relPaper.id,
            attachmentID: relAtt.id,
            sourceKind: .paperPDF,
            isExcluded: true
        )

        try await RemovePaperFromProjectUseCase(projectRepository: projectRepo)
            .execute(projectID: project.id, paperID: relPaper.id)
        let afterRemove = try await prefRepo.preferences(projectID: project.id)
        XCTAssertTrue(afterRemove.isEmpty)
    }

    func testCreateProjectAtomicAndReorderProtectsMainPaper() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let projectRepo = SQLiteProjectRepository(database: database)
        let paperRepo = SQLitePaperRepository(database: database)
        let create = CreateProjectUseCase(projectRepository: projectRepo)

        do {
            _ = try await create.execute(name: "孤儿", description: nil, mainPaperID: "non-existent")
            XCTFail("应拒绝不存在的主论文")
        } catch {}
        let projects = try await projectRepo.list()
        XCTAssertTrue(projects.isEmpty)

        let p1 = makePaper(id: UUID().uuidString)
        let p2 = makePaper(id: UUID().uuidString)
        try await paperRepo.insert(p1)
        try await paperRepo.insert(p2)
        let project = try await create.execute(name: "排序测试", description: nil, mainPaperID: p1.id)
        try await AddPapersToProjectUseCase(projectRepository: projectRepo)
            .execute(projectID: project.id, paperIDs: [p2.id])

        do {
            try await SetProjectMainPaperUseCase(projectRepository: projectRepo)
                .execute(projectID: project.id, paperID: "  ")
            XCTFail("应拒绝空白主论文 ID")
        } catch {}

        do {
            try await ReorderProjectPapersUseCase(projectRepository: projectRepo)
                .execute(projectID: project.id, orderedPaperIDs: [p2.id, p1.id])
            XCTFail("主论文不得移出首位")
        } catch {}
    }

    @MainActor
    func testProjectsAndDetailViewModelsSummaryFilterAndNoteSaving() async throws {
        let baseURL = temporaryDirectory()
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let projectRepo = SQLiteProjectRepository(database: database)
        let paperRepo = SQLitePaperRepository(database: database)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let folderRepo = SQLiteFolderRepository(database: database)
        let noteRepo = SQLiteProjectNoteRepository(database: database)
        let prefRepo = SQLiteProjectSourcePreferenceRepository(database: database)
        let indexRepo = SQLitePaperTextIndexRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let noteStorage = LocalProjectNoteStorage(baseURL: baseURL)

        let mainPaper = makePaper(id: UUID().uuidString)
        let relPaper = Paper(
            id: UUID().uuidString,
            title: "Attention Mechanism Survey",
            authors: ["Alice"],
            year: 2025,
            venue: "NeurIPS",
            doi: "10.1000/test",
            abstract: nil,
            tags: ["transformer"],
            mainAttachmentID: nil,
            createdAt: Date(),
            updatedAt: Date()
        )
        try await paperRepo.insert(mainPaper)
        try await paperRepo.insert(relPaper)
        let project = try await CreateProjectUseCase(projectRepository: projectRepo)
            .execute(name: "注意力调研", description: "核心梳理", mainPaperID: mainPaper.id)

        let loadDetail = LoadProjectDetailUseCase(projectRepository: projectRepo)
        let listVM = ProjectsViewModel(
            listProjectsUseCase: ListProjectsUseCase(projectRepository: projectRepo),
            createProjectUseCase: CreateProjectUseCase(projectRepository: projectRepo),
            updateProjectUseCase: UpdateProjectUseCase(projectRepository: projectRepo),
            deleteProjectUseCase: DeleteProjectUseCase(
                projectRepository: projectRepo,
                projectNoteRepository: noteRepo,
                projectNoteStorage: noteStorage
            ),
            listPapersUseCase: ListPapersUseCase(paperRepository: paperRepo),
            loadProjectDetailUseCase: loadDetail
        )
        await listVM.load()
        XCTAssertEqual(listVM.paperCountsByProjectID[project.id], 1)
        XCTAssertEqual(listVM.mainPaperTitlesByProjectID[project.id], mainPaper.title)
        listVM.searchText = "注意力"
        XCTAssertEqual(listVM.filteredProjects.map(\.id), [project.id])
        listVM.searchText = "不存在关键词"
        XCTAssertTrue(listVM.filteredProjects.isEmpty)

        struct DummyExtractor: PDFTextExtractionService {
            func text(from url: URL, pageRange: ClosedRange<Int>?, maxCharacters: Int) async throws -> String { "" }
        }
        let ensureText = EnsurePaperTextIndexUseCase(
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            textExtractionService: DummyExtractor(),
            indexRepository: indexRepo
        )
        let warmPaper = WarmPaperTextIndexUseCase(paperRepository: paperRepo, ensureIndexUseCase: ensureText)
        let listSourceStatus = ListProjectSourceIndexStatusUseCase(
            projectRepository: projectRepo,
            attachmentRepository: attachmentRepo,
            fileStorageService: storage,
            indexRepository: indexRepo,
            sourcePreferenceRepository: prefRepo
        )
        let detailVM = ProjectDetailViewModel(
            projectID: project.id,
            loadProjectDetailUseCase: loadDetail,
            updateProjectUseCase: UpdateProjectUseCase(projectRepository: projectRepo),
            deleteProjectUseCase: DeleteProjectUseCase(
                projectRepository: projectRepo,
                projectNoteRepository: noteRepo,
                projectNoteStorage: noteStorage
            ),
            listPapersUseCase: ListPapersUseCase(paperRepository: paperRepo),
            listFoldersUseCase: ListFoldersUseCase(folderRepository: folderRepo),
            listPapersInFolderUseCase: ListPapersInFolderUseCase(
                paperRepository: paperRepo,
                attachmentRepository: attachmentRepo,
                folderRepository: folderRepo
            ),
            addPaperToProjectUseCase: AddPaperToProjectUseCase(projectRepository: projectRepo),
            addPapersToProjectUseCase: AddPapersToProjectUseCase(projectRepository: projectRepo),
            setProjectMainPaperUseCase: SetProjectMainPaperUseCase(projectRepository: projectRepo),
            reorderProjectPapersUseCase: ReorderProjectPapersUseCase(projectRepository: projectRepo),
            removePaperFromProjectUseCase: RemovePaperFromProjectUseCase(projectRepository: projectRepo),
            loadProjectNoteUseCase: LoadProjectNoteUseCase(
                projectNoteRepository: noteRepo,
                projectNoteStorage: noteStorage
            ),
            saveProjectNoteUseCase: SaveProjectNoteUseCase(
                projectRepository: projectRepo,
                projectNoteRepository: noteRepo,
                projectNoteStorage: noteStorage
            ),
            listProjectSourceIndexStatusUseCase: listSourceStatus,
            setProjectSourceExclusionUseCase: SetProjectSourceExclusionUseCase(
                projectRepository: projectRepo,
                sourcePreferenceRepository: prefRepo
            ),
            warmProjectTextIndexesUseCase: WarmProjectTextIndexesUseCase(
                projectRepository: projectRepo,
                listStatusUseCase: listSourceStatus,
                warmIndexUseCase: warmPaper
            ),
            rebuildPaperTextIndexUseCase: RebuildPaperTextIndexUseCase(
                paperRepository: paperRepo,
                ensureIndexUseCase: ensureText
            )
        )
        await detailVM.load()
        XCTAssertFalse(detailVM.canMovePaperUp(mainPaper.id))
        XCTAssertFalse(detailVM.canMovePaperDown(mainPaper.id))

        await detailVM.prepareAddPaperPicker()
        detailVM.paperSearchText = "NeurIPS"
        XCTAssertEqual(detailVM.availablePapersToAdd.map(\.id), [relPaper.id])
        detailVM.toggleSelectAllAvailablePapers()
        XCTAssertTrue(detailVM.areAllAvailablePapersSelected)
        detailVM.resetAddPaperPickerState()
        XCTAssertTrue(detailVM.paperSearchText.isEmpty)
        XCTAssertTrue(detailVM.selectedPaperIDsToAdd.isEmpty)

        let saved = await detailVM.saveNote(overrideContent: "更新后的笔记")
        XCTAssertTrue(saved)
        XCTAssertEqual(detailVM.noteStatusMessage, "笔记已保存")
    }

    // MARK: - 辅助方法

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func migrationVersions(in database: SQLiteDatabase) throws -> [Int] {
        let rows = try database.query("SELECT version FROM schema_migrations ORDER BY version ASC;")
        return rows.compactMap { $0["version"]?.intValue.map(Int.init) }
    }

    /// 创建测试用的 Paper 实体
    private func makePaper(id: String) -> Paper {
        Paper(
            id: id,
            title: "测试论文 \(id.prefix(8))",
            authors: ["张三"],
            year: 2026,
            venue: "测试会议",
            doi: nil,
            abstract: "这是一篇用于测试的论文摘要。",
            tags: [],
            mainAttachmentID: nil,
            createdAt: Date(),
            updatedAt: Date()
        )
    }
}
#endif
