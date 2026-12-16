//
//  BrowserConnectorImportTests.swift
//  PaperReaderCoreTests
//
//  作用：验证浏览器抓取连接器的目录树扁平化、目标文件夹导入校验、保存后改存归属、本地 HTTP 端点以及最近保存文件夹持久化。
//  运行：在完整 Xcode 环境下通过 `swift test --filter BrowserConnectorImportTests` 执行。
//  输入：临时 SQLite 数据库、隔离的 UserDefaults suite 及模拟下载服务。
//  输出：XCTest 断言结果。
//  注意事项：测试结束自动清理临时目录与临时 UserDefaults 域，不污染宿主机配置。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class BrowserConnectorImportTests: XCTestCase {
    func testBrowserConnectorImportDownloadsAndPersistsCapturedMetadata() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)
        let downloadedURL = baseURL.appendingPathComponent("Downloaded From Browser.pdf")
        try Data("%PDF-1.7".utf8).write(to: downloadedURL)

        let importPaperUseCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage
        )
        let useCase = ImportPaperFromBrowserConnectorUseCase(
            downloadService: StubPaperAssetDownloadService(assetURLs: ["https://example.org/paper.pdf": downloadedURL]),
            importPaperUseCase: importPaperUseCase
        )

        let paper = try await useCase.execute(capture: BrowserConnectorCapture(
            pageURL: URL(string: "https://example.org/paper"),
            pdfURL: URL(string: "https://example.org/paper.pdf")!,
            metadata: PaperMetadata(
                title: "Connector Paper",
                authors: ["Alice", "Bob"],
                year: 2026,
                venue: "ExampleConf",
                doi: "10.0000/example",
                abstract: "A paper captured from Chrome.",
                tags: ["browser"]
            ),
            suggestedFileName: "Connector Paper.pdf"
        ))

        let stored = try await paperRepository.find(id: paper.id)
        let attachments = try await attachmentRepository.attachments(for: paper.id)

        XCTAssertEqual(stored?.title, "Connector Paper")
        XCTAssertEqual(stored?.authors, ["Alice", "Bob"])
        XCTAssertEqual(stored?.year, 2026)
        XCTAssertEqual(stored?.venue, "ExampleConf")
        XCTAssertEqual(stored?.doi, "10.0000/example")
        XCTAssertEqual(stored?.tags, ["browser"])
        XCTAssertEqual(attachments.count, 1)
        XCTAssertEqual(stored?.mainAttachmentID, attachments.first?.id)
        XCTAssertEqual(attachments.first?.fileName, "Downloaded From Browser.pdf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try storage.resolve(relativePath: attachments[0].relativePath).path))
    }

    func testBrowserConnectorImportRejectsNonHTTPPDFURL() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let importPaperUseCase = ImportPaperUseCase(
            paperRepository: SQLitePaperRepository(database: database),
            attachmentRepository: SQLiteAttachmentRepository(database: database),
            fileStorageService: LocalFileStorageService(baseURL: baseURL)
        )
        let useCase = ImportPaperFromBrowserConnectorUseCase(
            downloadService: StubPaperAssetDownloadService(fallbackURL: baseURL.appendingPathComponent("paper.pdf")),
            importPaperUseCase: importPaperUseCase
        )

        do {
            _ = try await useCase.execute(capture: BrowserConnectorCapture(
                pageURL: nil,
                pdfURL: URL(fileURLWithPath: "/tmp/paper.pdf"),
                metadata: .empty
            ))
            XCTFail("Expected non-http PDF URLs to be rejected.")
        } catch AppError.validation(let message) {
            XCTAssertEqual(message, "浏览器抓取只支持 http 或 https PDF 地址。")
        }
    }

    func testFolderHierarchyFlattenedTreeOrdersNestingAndHandlesOrphansAndCycles() {
        let baseDate = Date(timeIntervalSince1970: 1000)
        let rootA = Folder(id: "f-a", name: "LLM", parentFolderID: nil, sortOrder: 0, createdAt: baseDate, updatedAt: baseDate)
        let childA1 = Folder(id: "f-a1", name: "Agents", parentFolderID: "f-a", sortOrder: 0, createdAt: baseDate, updatedAt: baseDate)
        let childA1Sub = Folder(id: "f-a1-sub", name: "Memory", parentFolderID: "f-a1", sortOrder: 0, createdAt: baseDate, updatedAt: baseDate)
        let rootB = Folder(id: "f-b", name: "Systems", parentFolderID: nil, sortOrder: 1, createdAt: baseDate, updatedAt: baseDate)
        let orphan = Folder(id: "f-orphan", name: "Orphan", parentFolderID: "missing-parent", sortOrder: 2, createdAt: baseDate, updatedAt: baseDate)
        let cyc1 = Folder(id: "f-c1", name: "Cycle1", parentFolderID: "f-c2", sortOrder: 3, createdAt: baseDate, updatedAt: baseDate)
        let cyc2 = Folder(id: "f-c2", name: "Cycle2", parentFolderID: "f-c1", sortOrder: 4, createdAt: baseDate, updatedAt: baseDate)

        let flattened = FolderHierarchy.flattenedTree(from: [childA1Sub, rootB, orphan, cyc2, childA1, rootA, cyc1])

        XCTAssertEqual(flattened.map(\.id), ["f-a", "f-a1", "f-a1-sub", "f-b", "f-orphan", "f-c1", "f-c2"])
        XCTAssertEqual(flattened.map(\.depth), [0, 1, 2, 0, 0, 0, 1])
        XCTAssertEqual(flattened[0].path, "LLM")
        XCTAssertEqual(flattened[1].path, "LLM / Agents")
        XCTAssertEqual(flattened[2].path, "LLM / Agents / Memory")
        XCTAssertEqual(flattened[4].path, "Orphan")
    }

    func testBrowserConnectorImportAssignsTargetFolderAndRejectsMissingFolder() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let folderRepository = SQLiteFolderRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)

        let downloadedURL = baseURL.appendingPathComponent("TargetFolderPaper.pdf")
        try Data("%PDF-1.7-target-folder".utf8).write(to: downloadedURL)

        let now = Date()
        let folder = Folder(id: "folder-ai", name: "AI", parentFolderID: nil, sortOrder: 0, createdAt: now, updatedAt: now)
        try await folderRepository.insert(folder)

        let importPaperUseCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            folderRepository: folderRepository
        )
        let useCase = ImportPaperFromBrowserConnectorUseCase(
            downloadService: StubPaperAssetDownloadService(fallbackURL: downloadedURL),
            importPaperUseCase: importPaperUseCase,
            folderRepository: folderRepository
        )

        let paper = try await useCase.execute(capture: BrowserConnectorCapture(
            pageURL: URL(string: "https://example.org/p1"),
            pdfURL: URL(string: "https://example.org/p1.pdf")!,
            metadata: PaperMetadata(title: "Folder Assigned Paper"),
            targetFolderID: folder.id
        ))

        let folderPaperIDs = try await folderRepository.paperIDs(folderID: folder.id)
        XCTAssertEqual(folderPaperIDs, [paper.id])

        do {
            _ = try await useCase.execute(capture: BrowserConnectorCapture(
                pageURL: nil,
                pdfURL: URL(string: "https://example.org/p2.pdf")!,
                metadata: .empty,
                targetFolderID: "missing-folder"
            ))
            XCTFail("Expected missing target folder to throw AppError.notFound")
        } catch AppError.notFound(let message) {
            XCTAssertEqual(message, "所选文件夹不存在，请重新选择。")
        }
    }

    func testReassignPaperFolderUseCaseMovesAndClearsFolderSafely() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let folderRepository = SQLiteFolderRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)

        let pdfURL = baseURL.appendingPathComponent("Move.pdf")
        try Data("%PDF-1.7-move".utf8).write(to: pdfURL)

        let now = Date()
        let folderA = Folder(id: "folder-a", name: "Folder A", parentFolderID: nil, sortOrder: 0, createdAt: now, updatedAt: now)
        let folderB = Folder(id: "folder-b", name: "Folder B", parentFolderID: nil, sortOrder: 1, createdAt: now, updatedAt: now)
        try await folderRepository.insert(folderA)
        try await folderRepository.insert(folderB)

        let importPaperUseCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            folderRepository: folderRepository
        )
        let paper = try await importPaperUseCase.execute(sourceURL: pdfURL, skipOnlineLookup: true, targetFolderID: folderA.id)

        let reassignUseCase = ReassignPaperFolderUseCase(
            paperRepository: paperRepository,
            folderRepository: folderRepository
        )

        do {
            try await reassignUseCase.execute(paperID: paper.id, previousFolderID: folderA.id, targetFolderID: "deleted-folder")
            XCTFail("Expected missing target folder to fail before removing previous association")
        } catch AppError.notFound {
        }
        let initialFolderAIDs = try await folderRepository.paperIDs(folderID: folderA.id)
        XCTAssertEqual(initialFolderAIDs, [paper.id])

        try await reassignUseCase.execute(paperID: paper.id, previousFolderID: folderA.id, targetFolderID: folderB.id)
        let remainingFolderAIDs = try await folderRepository.paperIDs(folderID: folderA.id)
        XCTAssertEqual(remainingFolderAIDs, [])
        let movedFolderBIDs = try await folderRepository.paperIDs(folderID: folderB.id)
        XCTAssertEqual(movedFolderBIDs, [paper.id])

        try await reassignUseCase.execute(paperID: paper.id, previousFolderID: folderB.id, targetFolderID: nil)
        let remainingFolderBIDs = try await folderRepository.paperIDs(folderID: folderB.id)
        XCTAssertEqual(remainingFolderBIDs, [])
    }

    func testLocalBrowserConnectorHTTPServerFoldersSaveAssignAndLastFolderFallback() async throws {
        let baseURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }
        let suiteName = "BrowserConnectorHTTPTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let paperRepository = SQLitePaperRepository(database: database)
        let attachmentRepository = SQLiteAttachmentRepository(database: database)
        let folderRepository = SQLiteFolderRepository(database: database)
        let storage = LocalFileStorageService(baseURL: baseURL)

        let now = Date()
        let rootFolder = Folder(id: "root-f", name: "ML", parentFolderID: nil, sortOrder: 0, createdAt: now, updatedAt: now)
        let childFolder = Folder(id: "child-f", name: "Agents", parentFolderID: "root-f", sortOrder: 0, createdAt: now, updatedAt: now)
        let otherFolder = Folder(id: "other-f", name: "Systems", parentFolderID: nil, sortOrder: 1, createdAt: now, updatedAt: now)
        try await folderRepository.insert(rootFolder)
        try await folderRepository.insert(childFolder)
        try await folderRepository.insert(otherFolder)

        let pdf1 = baseURL.appendingPathComponent("p1.pdf")
        let pdf2 = baseURL.appendingPathComponent("p2.pdf")
        try Data("%PDF-1.7-paper-1".utf8).write(to: pdf1)
        try Data("%PDF-1.7-paper-2".utf8).write(to: pdf2)

        let importPaperUseCase = ImportPaperUseCase(
            paperRepository: paperRepository,
            attachmentRepository: attachmentRepository,
            fileStorageService: storage,
            folderRepository: folderRepository
        )
        let connectorImport = ImportPaperFromBrowserConnectorUseCase(
            downloadService: StubPaperAssetDownloadService(assetURLs: [
                "https://example.org/p1.pdf": pdf1,
                "https://example.org/p2.pdf": pdf2
            ]),
            importPaperUseCase: importPaperUseCase,
            folderRepository: folderRepository
        )
        let listFolders = ListFoldersUseCase(folderRepository: folderRepository)
        let reassignFolder = ReassignPaperFolderUseCase(paperRepository: paperRepository, folderRepository: folderRepository)

        let server = LocalBrowserConnectorHTTPServer(
            userDefaults: defaults,
            listFoldersHandler: { try await listFolders.execute() },
            assignFolderHandler: { paperID, prev, target in
                try await reassignFolder.execute(paperID: paperID, previousFolderID: prev, targetFolderID: target)
            },
            importHandler: { capture in
                try await connectorImport.execute(capture: capture)
            }
        )

        let list1 = try parseHTTPResponse(await server.handleHTTPRequestData(makeHTTPRequest(method: "GET", path: "/connector/folders")))
        XCTAssertEqual(list1.status, 200)
        XCTAssertTrue(list1.json["lastFolderID"] is NSNull)
        let foldersArray = try XCTUnwrap(list1.json["folders"] as? [[String: Any]])
        XCTAssertEqual(foldersArray.count, 3)
        XCTAssertEqual(foldersArray[1]["path"] as? String, "ML / Agents")
        XCTAssertEqual(foldersArray[1]["depth"] as? Int, 1)

        let saveResp = try parseHTTPResponse(await server.handleHTTPRequestData(makeHTTPRequest(
            method: "POST",
            path: "/connector/savePaper",
            jsonObject: [
                "pdfURL": "https://example.org/p1.pdf",
                "title": "Agent Paper",
                "folderID": childFolder.id
            ]
        )))
        XCTAssertEqual(saveResp.status, 201)
        let savedPaperID = try XCTUnwrap(saveResp.json["paperID"] as? String)
        XCTAssertEqual(saveResp.json["folderID"] as? String, childFolder.id)
        let initialChildIDs = try await folderRepository.paperIDs(folderID: childFolder.id)
        XCTAssertEqual(initialChildIDs, [savedPaperID])

        let list2 = try parseHTTPResponse(await server.handleHTTPRequestData(makeHTTPRequest(method: "GET", path: "/connector/folders")))
        XCTAssertEqual(list2.json["lastFolderID"] as? String, childFolder.id)

        let assignResp = try parseHTTPResponse(await server.handleHTTPRequestData(makeHTTPRequest(
            method: "POST",
            path: "/connector/assignFolder",
            jsonObject: [
                "paperID": savedPaperID,
                "previousFolderID": childFolder.id,
                "targetFolderID": otherFolder.id
            ]
        )))
        XCTAssertEqual(assignResp.status, 200)
        XCTAssertEqual(assignResp.json["folderID"] as? String, otherFolder.id)
        let remainingChildIDs = try await folderRepository.paperIDs(folderID: childFolder.id)
        XCTAssertEqual(remainingChildIDs, [])
        let otherFolderIDs = try await folderRepository.paperIDs(folderID: otherFolder.id)
        XCTAssertEqual(otherFolderIDs, [savedPaperID])

        let list3 = try parseHTTPResponse(await server.handleHTTPRequestData(makeHTTPRequest(method: "GET", path: "/connector/folders")))
        XCTAssertEqual(list3.json["lastFolderID"] as? String, otherFolder.id)

        // 删除 otherFolder 后再次请求应安全回退为 null
        try await folderRepository.delete(id: otherFolder.id)
        let list4 = try parseHTTPResponse(await server.handleHTTPRequestData(makeHTTPRequest(method: "GET", path: "/connector/folders")))
        XCTAssertTrue(list4.json["lastFolderID"] is NSNull)

        // 先保存至 childFolder 再显式以 folderID: null 保存第二篇，验证重置 lastFolderID 为 nil
        let saveChild = try parseHTTPResponse(await server.handleHTTPRequestData(makeHTTPRequest(
            method: "POST",
            path: "/connector/savePaper",
            jsonObject: [
                "pdfURL": "https://example.org/p1.pdf",
                "title": "Agent Paper",
                "folderID": childFolder.id
            ]
        )))
        XCTAssertEqual(saveChild.status, 201)
        XCTAssertEqual(LocalBrowserConnectorHTTPServer.loadLastSavedFolderID(userDefaults: defaults), childFolder.id)

        let saveRoot = try parseHTTPResponse(await server.handleHTTPRequestData(makeHTTPRequest(
            method: "POST",
            path: "/connector/savePaper",
            jsonObject: [
                "pdfURL": "https://example.org/p2.pdf",
                "title": "Root Paper",
                "folderID": NSNull()
            ]
        )))
        XCTAssertEqual(saveRoot.status, 201)
        XCTAssertTrue(saveRoot.json["folderID"] is NSNull)
        XCTAssertNil(LocalBrowserConnectorHTTPServer.loadLastSavedFolderID(userDefaults: defaults))
    }

    private func makeHTTPRequest(method: String, path: String, jsonObject: Any? = nil) throws -> Data {
        var headers = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nOrigin: chrome-extension://test-id\r\n"
        let body: Data
        if let jsonObject {
            body = try JSONSerialization.data(withJSONObject: jsonObject)
            headers += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n"
        } else {
            body = Data()
        }
        headers += "\r\n"
        var data = Data(headers.utf8)
        data.append(body)
        return data
    }

    private func parseHTTPResponse(_ data: Data) throws -> (status: Int, json: [String: Any]) {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: separator),
              let headerText = String(data: data[..<range.lowerBound], encoding: .utf8),
              let statusLine = headerText.components(separatedBy: "\r\n").first,
              let statusCode = statusLine.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else {
            throw AppError.validation("Invalid HTTP response fixture")
        }
        let bodyData = data[range.upperBound...]
        let object = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any] ?? [:]
        return (statusCode, object)
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private struct StubPaperAssetDownloadService: PaperAssetDownloadService {
    let assetURLs: [String: URL]
    let fallbackURL: URL?

    init(assetURLs: [String: URL] = [:], fallbackURL: URL? = nil) {
        self.assetURLs = assetURLs
        self.fallbackURL = fallbackURL
    }

    func downloadPDF(from url: URL, suggestedFileName: String?) async throws -> DownloadedPaperAsset {
        guard let targetURL = assetURLs[url.absoluteString] ?? fallbackURL else {
            throw AppError.notFound("Missing stub asset URL for \(url.absoluteString)")
        }
        return DownloadedPaperAsset(localURL: targetURL, originalFileName: targetURL.lastPathComponent)
    }

    func removeTemporaryAsset(_ asset: DownloadedPaperAsset) {}
}
#endif
