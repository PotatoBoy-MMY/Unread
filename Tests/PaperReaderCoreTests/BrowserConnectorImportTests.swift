import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class BrowserConnectorImportTests: XCTestCase {
    func testBrowserConnectorImportDownloadsAndPersistsCapturedMetadata() async throws {
        let baseURL = temporaryDirectory()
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
            downloadService: StubPaperAssetDownloadService(assetURL: downloadedURL),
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
        let database = try SQLiteDatabase(url: baseURL.appendingPathComponent("paperreader.sqlite"))
        let importPaperUseCase = ImportPaperUseCase(
            paperRepository: SQLitePaperRepository(database: database),
            attachmentRepository: SQLiteAttachmentRepository(database: database),
            fileStorageService: LocalFileStorageService(baseURL: baseURL)
        )
        let useCase = ImportPaperFromBrowserConnectorUseCase(
            downloadService: StubPaperAssetDownloadService(assetURL: baseURL.appendingPathComponent("paper.pdf")),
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

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private struct StubPaperAssetDownloadService: PaperAssetDownloadService {
    let assetURL: URL

    func downloadPDF(from url: URL, suggestedFileName: String?) async throws -> DownloadedPaperAsset {
        DownloadedPaperAsset(localURL: assetURL, originalFileName: assetURL.lastPathComponent)
    }

    func removeTemporaryAsset(_ asset: DownloadedPaperAsset) {}
}
#endif
