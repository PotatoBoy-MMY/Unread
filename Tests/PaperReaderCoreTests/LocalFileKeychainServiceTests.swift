//
//  LocalFileKeychainServiceTests.swift
//  PaperReaderCoreTests
//
//  作用：验证 LocalFileKeychainService 的缺失态处理、多命名空间持久化读写、覆盖更新、幂等删除、POSIX 权限限制及损坏文件容错。
//  运行：在安装完整 Xcode 后通过 `swift test --filter LocalFileKeychainServiceTests` 运行。
//  输入：临时目录中的凭据文件 URL 与 LocalFileStorageService 实例。
//  输出：断言所有读写行为、权限位（目录 0700 / 文件 0600）与错误分支符合契约。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过，对应逻辑亦同步由 PaperReaderSmokeTests 覆盖。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class LocalFileKeychainServiceTests: XCTestCase {
    func testMissingFileReturnsNilAndFalseWithoutCreatingFile() throws {
        let baseURL = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let fileURL = baseURL.appendingPathComponent("Credentials/secrets.json")
        let service = LocalFileKeychainService(fileURL: fileURL)

        XCTAssertNil(try service.readSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key"))
        XCTAssertFalse(try service.secretExists(service: KeychainConstants.translationService, account: "translation-llm-api-key"))
        XCTAssertNoThrow(try service.deleteSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testSaveReadExistsUpdateDeleteAcrossInstances() throws {
        let baseURL = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let fileURL = baseURL.appendingPathComponent("Credentials/secrets.json")
        let writer = LocalFileKeychainService(fileURL: fileURL)

        try writer.saveSecret("trans-secret-1", service: KeychainConstants.translationService, account: "translation-llm-api-key")
        try writer.saveSecret("model-secret-1", service: KeychainConstants.service, account: "model-profile-1")

        let reader = LocalFileKeychainService(fileURL: fileURL)
        XCTAssertEqual(try reader.readSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key"), "trans-secret-1")
        XCTAssertTrue(try reader.secretExists(service: KeychainConstants.translationService, account: "translation-llm-api-key"))
        XCTAssertEqual(try reader.readSecret(service: KeychainConstants.service, account: "model-profile-1"), "model-secret-1")
        XCTAssertTrue(try reader.secretExists(service: KeychainConstants.service, account: "model-profile-1"))

        try writer.saveSecret("trans-secret-updated", service: KeychainConstants.translationService, account: "translation-llm-api-key")
        XCTAssertEqual(try reader.readSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key"), "trans-secret-updated")

        try writer.deleteSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key")
        XCTAssertNil(try reader.readSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key"))
        XCTAssertFalse(try reader.secretExists(service: KeychainConstants.translationService, account: "translation-llm-api-key"))
        XCTAssertEqual(try reader.readSecret(service: KeychainConstants.service, account: "model-profile-1"), "model-secret-1")

        let rawData = try Data(contentsOf: fileURL)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: rawData) as? [String: Any])
        let secretsDict = try XCTUnwrap(json["secrets"] as? [String: Any])
        XCTAssertNil(secretsDict[KeychainConstants.translationService])
        XCTAssertNotNil(secretsDict[KeychainConstants.service])

        XCTAssertNoThrow(try writer.deleteSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key"))
    }

    func testFileAndDirectoryPermissionsAreUserOnly() throws {
        let baseURL = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let fileURL = baseURL.appendingPathComponent("Credentials/secrets.json")
        let service = LocalFileKeychainService(fileURL: fileURL)
        try service.saveSecret("secret-perm", service: KeychainConstants.translationService, account: "acc-perm")

        let dirAttributes = try FileManager.default.attributesOfItem(atPath: fileURL.deletingLastPathComponent().path)
        let dirPermissions = (dirAttributes[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(dirPermissions.map { $0 & 0o777 }, 0o700)

        let fileAttributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let filePermissions = (fileAttributes[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(filePermissions.map { $0 & 0o777 }, 0o600)
    }

    func testCorruptedFileThrowsCredentialError() throws {
        let baseURL = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let dirURL = baseURL.appendingPathComponent("Credentials", isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let fileURL = dirURL.appendingPathComponent("secrets.json")
        try Data("{not-valid-json".utf8).write(to: fileURL)

        let service = LocalFileKeychainService(fileURL: fileURL)
        do {
            _ = try service.readSecret(service: KeychainConstants.translationService, account: "translation-llm-api-key")
            XCTFail("Expected AppError.credential")
        } catch AppError.credential {
        } catch {
            XCTFail("Expected AppError.credential, got \(error)")
        }
    }

    func testInitWithFileStorageServiceResolvesUnderBaseDirectory() throws {
        let baseURL = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: baseURL) }

        let storage = LocalFileStorageService(baseURL: baseURL)
        let service = try LocalFileKeychainService(fileStorageService: storage)
        try service.saveSecret("stored-via-storage", service: KeychainConstants.service, account: "model-1")

        let expectedURL = baseURL.appendingPathComponent("Credentials/secrets.json").standardizedFileURL
        XCTAssertEqual(service.fileURL, expectedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedURL.path))
        XCTAssertEqual(try service.readSecret(service: KeychainConstants.service, account: "model-1"), "stored-via-storage")
    }

    private func makeTemporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("paperreader-secrets-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
#endif
