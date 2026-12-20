import Foundation
@testable import PaperReaderCore

#if canImport(Testing)
import Testing

struct PaperReadingTimePersistenceTests {
    @Test func legacyPaperKeepsAccumulatedTimeAcrossMetadataEditsAndReopening() async throws {
        let scratch = LocalFileStorageService(baseURL: FileManager.default.temporaryDirectory)
        let folder = UUID().uuidString
        defer { try? scratch.removeDirectory(relativePath: folder) }
        let url = try scratch.resolve(relativePath: "\(folder)/paperreader.sqlite")
        let paper = Paper(id: UUID().uuidString, title: "Study", authors: [], year: nil, venue: nil,
                          doi: nil, abstract: nil, tags: [], mainAttachmentID: nil, readingStatus: .finished,
                          createdAt: Date(), updatedAt: Date())
        let project: ResearchProject
        do {
            let db = try SQLiteDatabase(url: url)
            try await SQLitePaperRepository(database: db).insert(paper)
            project = try await CreateProjectUseCase(projectRepository: SQLiteProjectRepository(database: db))
                .execute(name: "Reading", description: nil, mainPaperID: paper.id)

            // 只在临时库中还原 V25，保留已有论文和项目关联。
            try db.execute("ALTER TABLE papers DROP COLUMN reading_seconds;")
            try db.execute("DELETE FROM schema_migrations WHERE version = 26;")
            try db.execute("PRAGMA user_version = 25;")
        }

        do {
            let db = try SQLiteDatabase(url: url)
            let papers = SQLitePaperRepository(database: db)
            let migrated = try await papers.find(id: paper.id)
            var draft = try #require(migrated)
            #expect(draft.readingTime == 0)
            #expect(draft.readingStatus == .finished)

            let record = RecordReadingTimeUseCase(repository: papers)
            async let first = record.execute(paperID: paper.id, seconds: 12.25)
            async let second = record.execute(paperID: paper.id, seconds: 12.25)
            let totals = try await [first, second]
            #expect(totals.compactMap { $0 }.sorted() == [12.25, 24.5])

            draft.title = "Revised"
            try await papers.update(draft)
        }

        let reopened = try SQLiteDatabase(url: url)
        let library = try await SQLitePaperRepository(database: reopened).list()
        let linked = try await SQLiteProjectRepository(database: reopened).papers(projectID: project.id)
        #expect(library.first?.title == "Revised")
        #expect(library.first?.readingTime == 24.5)
        #expect(linked.first?.readingTime == 24.5)
    }
}
#endif
