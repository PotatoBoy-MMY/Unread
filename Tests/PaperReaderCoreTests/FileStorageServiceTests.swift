import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class FileStorageServiceTests: XCTestCase {
    func testImportResolveAndDeleteAttachment() throws {
        let baseURL = temporaryDirectory()
        let sourceURL = baseURL.appendingPathComponent("source.pdf")
        try Data("pdf-data".utf8).write(to: sourceURL)

        let service = LocalFileStorageService(baseURL: baseURL)
        let stored = try service.importAttachment(
            sourceURL: sourceURL,
            paperID: "paper-1",
            attachmentID: "attachment-1",
            role: .paper
        )

        XCTAssertFalse(stored.relativePath.hasPrefix("/"))
        XCTAssertEqual(stored.relativePath, "Library/papers/paper-1/paper/attachment-1_source.pdf")
        XCTAssertEqual(stored.fileSize, 8)

        let resolvedURL = try service.resolve(relativePath: stored.relativePath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: resolvedURL.path))

        try service.delete(relativePath: stored.relativePath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: resolvedURL.path))
    }

    func testSupplementaryAttachmentsUseAttachmentZone() throws {
        let baseURL = temporaryDirectory()
        let sourceURL = baseURL.appendingPathComponent("notes.md")
        try Data("notes".utf8).write(to: sourceURL)

        let service = LocalFileStorageService(baseURL: baseURL)
        let stored = try service.importAttachment(
            sourceURL: sourceURL,
            paperID: "paper-1",
            attachmentID: "attachment-2",
            role: .supplementary
        )

        XCTAssertEqual(stored.relativePath, "Library/papers/paper-1/attachments/attachment-2_notes.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try service.resolve(relativePath: stored.relativePath).path))
    }

    func testResolveAttachmentFileUseCaseUsesStorageResolver() throws {
        let baseURL = temporaryDirectory()
        let sourceURL = baseURL.appendingPathComponent("notes.md")
        try Data("notes".utf8).write(to: sourceURL)

        let service = LocalFileStorageService(baseURL: baseURL)
        let stored = try service.importAttachment(
            sourceURL: sourceURL,
            paperID: "paper-1",
            attachmentID: "attachment-2",
            role: .supplementary
        )
        let attachment = Attachment(
            id: "attachment-2",
            paperID: "paper-1",
            fileName: "notes.md",
            fileType: .other,
            role: .supplementary,
            relativePath: stored.relativePath,
            fileSize: stored.fileSize,
            checksum: nil,
            createdAt: Date()
        )

        let resolvedURL = try ResolveAttachmentFileUseCase(fileStorageService: service).execute(attachment: attachment)

        XCTAssertEqual(resolvedURL, try service.resolve(relativePath: stored.relativePath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: resolvedURL.path))
    }

    func testResolveRejectsUnsafeRelativePaths() throws {
        let service = LocalFileStorageService(baseURL: temporaryDirectory())
        let unsafePaths = [
            "",
            ".",
            "../outside.pdf",
            "/tmp/outside.pdf",
            "Library//papers/file.pdf",
            "Library/projects/project-1/../../outside.md"
        ]

        for path in unsafePaths {
            XCTAssertThrowsFileStorageError(try service.resolve(relativePath: path))
        }
    }

    func testDeleteRejectsTraversalAndDoesNotDeleteOutsideFile() throws {
        let baseURL = temporaryDirectory()
        let outsideURL = baseURL.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString).pdf")
        try Data("outside".utf8).write(to: outsideURL)

        let service = LocalFileStorageService(baseURL: baseURL)

        XCTAssertThrowsFileStorageError(try service.delete(relativePath: "../\(outsideURL.lastPathComponent)"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideURL.path))
    }

    func testResolveRejectsSymlinkEscape() throws {
        let baseURL = temporaryDirectory()
        let outsideURL = temporaryDirectory()
        let linkURL = baseURL.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: outsideURL)

        let service = LocalFileStorageService(baseURL: baseURL)

        XCTAssertThrowsFileStorageError(try service.resolve(relativePath: "Library/outside.pdf"))
    }

    func testProjectNoteStorageRejectsUnsafePaths() throws {
        let baseURL = temporaryDirectory()
        let storage = LocalProjectNoteStorage(baseURL: baseURL)
        let validPath = storage.defaultRelativePath(projectID: "project-1")
        try storage.save(content: "# Notes", relativePath: validPath)
        XCTAssertEqual(try storage.read(relativePath: validPath), "# Notes")

        let outsideURL = baseURL.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString).md")
        try Data("keep".utf8).write(to: outsideURL)

        XCTAssertThrowsFileStorageError(try storage.save(content: "bad", relativePath: "Library/projects/project-1/../../outside.md"))
        XCTAssertThrowsFileStorageError(try storage.read(relativePath: "/tmp/outside.md"))
        XCTAssertThrowsFileStorageError(try storage.delete(relativePath: "../\(outsideURL.lastPathComponent)"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideURL.path))
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func XCTAssertThrowsFileStorageError<T>(
        _ expression: @autoclosure () throws -> T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        do {
            _ = try expression()
            XCTFail("Expected file storage error.", file: file, line: line)
        } catch AppError.fileStorage {
        } catch {
            XCTFail("Expected file storage error, got \(error).", file: file, line: line)
        }
    }
}
#endif
