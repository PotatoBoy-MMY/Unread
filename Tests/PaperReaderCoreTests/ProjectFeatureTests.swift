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
