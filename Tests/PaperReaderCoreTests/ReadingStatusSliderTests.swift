//
//  ReadingStatusSliderTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 PaperReadingStatusSlider 的纯几何计算、三色浅色板映射以及 LibraryViewModel 的阅读状态原地更新与回滚逻辑。
//  运行：安装完整 Xcode 后通过 `swift test --filter ReadingStatusSliderTests` 运行。
//  输入：滑块偏移/坐标、深浅色模式、临时 SQLite 仓储及可控失败/计数的 PaperRepository 替身。
//  输出：验证三态吸附、浅红/浅绿/浅蓝配色、无跳动原地更新、幂等跳过、筛选过滤与错误回滚。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
import SwiftUI
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ReadingStatusSliderTests: XCTestCase {
    func testGeometryThumbOffsetsAndIndices() {
        XCTAssertEqual(PaperReadingStatusSliderGeometry.index(for: .unread), 0)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.index(for: .reading), 1)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.index(for: .finished), 2)

        XCTAssertEqual(PaperReadingStatusSliderGeometry.thumbOffset(for: .unread), 0)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.thumbOffset(for: .reading), 48)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.thumbOffset(for: .finished), 96)

        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forIndex: -3), .unread)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forIndex: 0), .unread)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forIndex: 1), .reading)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forIndex: 2), .finished)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forIndex: 9), .finished)
    }

    func testGeometryNearestStatusClampingAndMidpoints() {
        XCTAssertEqual(PaperReadingStatusSliderGeometry.clampedThumbOffset(-10), 0)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.clampedThumbOffset(50), 50)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.clampedThumbOffset(140), 96)

        XCTAssertEqual(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: -20), .unread)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 0), .unread)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 23.9), .unread)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 24.0), .reading)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 48.0), .reading)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 71.9), .reading)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 72.0), .finished)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 96.0), .finished)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: 150.0), .finished)
    }

    func testGeometryTapLocationXMapping() {
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: -5), .unread)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: 0), .unread)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: 2), .unread)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: 49.9), .unread)

        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: 50), .reading)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: 74), .reading)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: 97.9), .reading)

        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: 98), .finished)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: 122), .finished)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: 148), .finished)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.status(forTapLocationX: 200), .finished)
    }

    func testGeometryDragStartOffsetInAndOutOfThumb() {
        // 起拖点落在当前滑块区间内时，保持当前偏移
        XCTAssertEqual(
            PaperReadingStatusSliderGeometry.dragStartOffset(currentStatus: .unread, startLocationX: 10),
            0
        )
        XCTAssertEqual(
            PaperReadingStatusSliderGeometry.dragStartOffset(currentStatus: .reading, startLocationX: 70),
            48
        )
        XCTAssertEqual(
            PaperReadingStatusSliderGeometry.dragStartOffset(currentStatus: .finished, startLocationX: 130),
            96
        )

        // 起拖点落在滑块外时，以点击位置为中心吸附并限制在合法范围
        XCTAssertEqual(
            PaperReadingStatusSliderGeometry.dragStartOffset(currentStatus: .unread, startLocationX: 74),
            48
        )
        XCTAssertEqual(
            PaperReadingStatusSliderGeometry.dragStartOffset(currentStatus: .unread, startLocationX: 122),
            96
        )
        XCTAssertEqual(
            PaperReadingStatusSliderGeometry.dragStartOffset(currentStatus: .finished, startLocationX: 1),
            0
        )
    }

    func testGeometryAdjacentStatusClamping() {
        XCTAssertEqual(PaperReadingStatusSliderGeometry.adjacentStatus(from: .unread, delta: -1), .unread)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.adjacentStatus(from: .unread, delta: 1), .reading)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.adjacentStatus(from: .reading, delta: 1), .finished)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.adjacentStatus(from: .reading, delta: -1), .unread)
        XCTAssertEqual(PaperReadingStatusSliderGeometry.adjacentStatus(from: .finished, delta: 1), .finished)
    }

    func testPaletteResolvesLightRedLightGreenLightBlueForLightAndDark() {
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            XCTAssertEqual(PaperReadingStatusPalette.resolve(for: .unread, colorScheme: scheme).hue, .lightRed)
            XCTAssertEqual(PaperReadingStatusPalette.resolve(for: .reading, colorScheme: scheme).hue, .lightGreen)
            XCTAssertEqual(PaperReadingStatusPalette.resolve(for: .finished, colorScheme: scheme).hue, .lightBlue)
        }
    }

    @MainActor
    func testLibraryViewModelSetReadingStatusUpdatesInPlaceWithoutReordering() async throws {
        let context = try await makeTestContext()
        defer { try? FileManager.default.removeItem(at: context.baseURL) }

        let now = Date()
        let p1 = makePaper(id: "p1", title: "Newer Paper", status: .unread, updatedAt: now)
        let p2 = makePaper(id: "p2", title: "Older Paper", status: .unread, updatedAt: now.addingTimeInterval(-3600))
        try await context.paperRepository.insert(p1)
        try await context.paperRepository.insert(p2)

        await context.viewModel.load()
        XCTAssertEqual(context.viewModel.items.map(\.id), ["p1", "p2"])

        await context.viewModel.setReadingStatus(paperID: "p2", status: .reading)

        XCTAssertNil(context.viewModel.errorMessage)
        XCTAssertEqual(context.viewModel.items.map(\.id), ["p1", "p2"])
        XCTAssertEqual(context.viewModel.items[1].paper.readingStatus, .reading)
        XCTAssertEqual(context.viewModel.allItems[1].paper.readingStatus, .reading)
        XCTAssertEqual(context.viewModel.papers[1].readingStatus, .reading)
        let persisted = try await context.paperRepository.find(id: "p2")
        XCTAssertEqual(persisted?.readingStatus, .reading)
    }

    @MainActor
    func testLibraryViewModelSetReadingStatusSameStatusIsNoOp() async throws {
        let context = try await makeTestContext()
        defer { try? FileManager.default.removeItem(at: context.baseURL) }

        let p1 = makePaper(id: "p1", title: "Same Status Paper", status: .reading, updatedAt: Date())
        try await context.paperRepository.insert(p1)

        await context.viewModel.load()
        let baselineUpdates = context.spyPaperRepository.updateCallCount
        await context.viewModel.setReadingStatus(paperID: "p1", status: .reading)

        XCTAssertEqual(context.spyPaperRepository.updateCallCount, baselineUpdates)
        XCTAssertNil(context.viewModel.errorMessage)
    }

    @MainActor
    func testLibraryViewModelSetReadingStatusRespectsStatusFilter() async throws {
        let context = try await makeTestContext()
        defer { try? FileManager.default.removeItem(at: context.baseURL) }

        let now = Date()
        let p1 = makePaper(id: "p1", title: "Paper One", status: .unread, updatedAt: now)
        let p2 = makePaper(id: "p2", title: "Paper Two", status: .unread, updatedAt: now.addingTimeInterval(-60))
        try await context.paperRepository.insert(p1)
        try await context.paperRepository.insert(p2)

        context.viewModel.filterCriteria = LibraryFilterCriteria(readingStatusFilter: .unread)
        await context.viewModel.load()
        XCTAssertEqual(context.viewModel.items.map(\.id), ["p1", "p2"])

        await context.viewModel.setReadingStatus(paperID: "p2", status: .finished)

        XCTAssertEqual(context.viewModel.items.map(\.id), ["p1"])
        let persisted = try await context.paperRepository.find(id: "p2")
        XCTAssertEqual(persisted?.readingStatus, .finished)
    }

    @MainActor
    func testLibraryViewModelSetReadingStatusRollsBackOnFailure() async throws {
        let context = try await makeTestContext()
        defer { try? FileManager.default.removeItem(at: context.baseURL) }

        let p1 = makePaper(id: "p1", title: "Rollback Paper", status: .unread, updatedAt: Date())
        try await context.paperRepository.insert(p1)

        await context.viewModel.load()
        context.spyPaperRepository.updateError = AppError.database("simulated failure")

        await context.viewModel.setReadingStatus(paperID: "p1", status: .finished)

        XCTAssertEqual(context.viewModel.items.first?.paper.readingStatus, .unread)
        XCTAssertEqual(context.viewModel.allItems.first?.paper.readingStatus, .unread)
        XCTAssertNotNil(context.viewModel.errorMessage)
    }

    // MARK: - Helpers

    private struct TestContext {
        let baseURL: URL
        let paperRepository: PaperRepository
        let spyPaperRepository: SpyPaperRepository
        let viewModel: LibraryViewModel
    }

    @MainActor
    private func makeTestContext() async throws -> TestContext {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PaperReaderSliderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)

        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let sqlitePaperRepo = SQLitePaperRepository(database: database)
        let spyPaperRepo = SpyPaperRepository(base: sqlitePaperRepo)
        let attachmentRepo = SQLiteAttachmentRepository(database: database)
        let folderRepo = SQLiteFolderRepository(database: database)
        let projectRepo = SQLiteProjectRepository(database: database)
        let textIndexRepo = SQLitePaperTextIndexRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)

        let viewModel = LibraryViewModel(
            listPapersUseCase: ListPapersUseCase(paperRepository: spyPaperRepo),
            listPaperItemsUseCase: ListPaperItemsUseCase(paperRepository: spyPaperRepo, attachmentRepository: attachmentRepo),
            listPapersInFolderUseCase: ListPapersInFolderUseCase(
                paperRepository: spyPaperRepo,
                attachmentRepository: attachmentRepo,
                folderRepository: folderRepo
            ),
            importPaperUseCase: ImportPaperUseCase(
                paperRepository: spyPaperRepo,
                attachmentRepository: attachmentRepo,
                fileStorageService: storage
            ),
            importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase(
                paperRepository: spyPaperRepo,
                attachmentRepository: attachmentRepo,
                fileStorageService: storage
            ),
            renamePaperUseCase: RenamePaperUseCase(paperRepository: spyPaperRepo),
            deletePaperUseCase: DeletePaperUseCase(
                paperRepository: spyPaperRepo,
                projectRepository: projectRepo,
                fileStorageService: storage
            ),
            deleteSupplementaryAttachmentUseCase: DeleteSupplementaryAttachmentUseCase(
                attachmentRepository: attachmentRepo,
                fileStorageService: storage
            ),
            updatePaperReadingStatusUseCase: UpdatePaperReadingStatusUseCase(paperRepository: spyPaperRepo),
            searchLibraryUseCase: SearchLibraryUseCase(textIndexRepository: textIndexRepo)
        )

        return TestContext(
            baseURL: baseURL,
            paperRepository: spyPaperRepo,
            spyPaperRepository: spyPaperRepo,
            viewModel: viewModel
        )
    }

    private func makePaper(
        id: String,
        title: String,
        status: PaperReadingStatus,
        updatedAt: Date
    ) -> Paper {
        Paper(
            id: id,
            title: title,
            authors: ["Tester"],
            year: 2026,
            venue: nil,
            doi: nil,
            abstract: nil,
            tags: [],
            mainAttachmentID: nil,
            readingStatus: status,
            lastOpenedAt: nil,
            createdAt: updatedAt,
            updatedAt: updatedAt
        )
    }
}

private final class SpyPaperRepository: PaperRepository, @unchecked Sendable {
    private let base: PaperRepository
    private let lock = NSLock()
    private var _updateCallCount = 0
    var updateError: Error?

    init(base: PaperRepository) {
        self.base = base
    }

    var updateCallCount: Int {
        lock.withLock { _updateCallCount }
    }

    func insert(_ paper: Paper) async throws {
        try await base.insert(paper)
    }

    func update(_ paper: Paper) async throws {
        let errorToThrow = lock.withLock { () -> Error? in
            _updateCallCount += 1
            return updateError
        }
        if let errorToThrow {
            throw errorToThrow
        }
        try await base.update(paper)
    }

    func list() async throws -> [Paper] {
        try await base.list()
    }

    func find(id: String) async throws -> Paper? {
        try await base.find(id: id)
    }

    func delete(id: String) async throws {
        try await base.delete(id: id)
    }

    func deleteIfUnreferenced(id: String) async throws -> Bool {
        try await base.deleteIfUnreferenced(id: id)
    }
}
#endif
