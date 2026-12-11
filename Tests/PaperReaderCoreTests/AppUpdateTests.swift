//
//  AppUpdateTests.swift
//  PaperReaderCoreTests
//
//  作用：测试应用自动更新的语义版本号比较、GitHub Release 解析、架构资产选择、SHA-256 与 Bundle 校验及视图模型状态流转。
//  运行：在安装完整 Xcode 后通过 `swift test --filter AppUpdateTests` 运行。
//  输入：构造的 GitHub Release JSON、临时 Bundle/DMG/SHA256SUMS 文件与 Mock 更新服务。
//  输出：断言更新检查、按钮显隐条件、安全校验与进度状态转换均符合预期。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过，对应链路同步由 PaperReaderSmokeTests 覆盖。
//

import AppKit
import CryptoKit
import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class AppUpdateTests: XCTestCase {
    func testSemanticVersionParsingAndComparison() {
        XCTAssertEqual(SemanticVersion(parsing: "v0.2.0"), SemanticVersion(major: 0, minor: 2, patch: 0))
        XCTAssertEqual(SemanticVersion(parsing: "1.4"), SemanticVersion(major: 1, minor: 4, patch: 0))
        XCTAssertEqual(
            SemanticVersion(parsing: "V1.2.3-beta.2+build.9"),
            SemanticVersion(major: 1, minor: 2, patch: 3, prerelease: "beta.2")
        )

        XCTAssertNil(SemanticVersion(parsing: ""))
        XCTAssertNil(SemanticVersion(parsing: "v"))
        XCTAssertNil(SemanticVersion(parsing: "1"))
        XCTAssertNil(SemanticVersion(parsing: "1.2.3.4"))
        XCTAssertNil(SemanticVersion(parsing: "1.0.0-"))
        XCTAssertNil(SemanticVersion(parsing: "1.0.a"))

        let v010 = SemanticVersion(parsing: "0.1.0")!
        let v020Alpha = SemanticVersion(parsing: "0.2.0-alpha")!
        let v020Alpha1 = SemanticVersion(parsing: "0.2.0-alpha.1")!
        let v020Num = SemanticVersion(parsing: "0.2.0-1")!
        let v020 = SemanticVersion(parsing: "0.2.0")!
        let v100 = SemanticVersion(parsing: "1.0.0")!

        XCTAssertLessThan(v010, v020)
        XCTAssertLessThan(v020Num, v020Alpha)
        XCTAssertLessThan(v020Alpha, v020Alpha1)
        XCTAssertLessThan(v020Alpha1, v020)
        XCTAssertLessThan(v020, v100)
    }

    func testGitHubReleaseParsingAndAssetFiltering() throws {
        let json = #"""
        {
          "tag_name": "v0.3.0",
          "name": " ",
          "body": "新增无感自动更新",
          "html_url": "https://github.com/PotatoBoy-MMY/Unread/releases/tag/v0.3.0",
          "published_at": "2026-12-10T12:00:00Z",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "PaperReader-macos-0.3.0-x86_64.dmg",
              "browser_download_url": "https://github.com/PotatoBoy-MMY/Unread/releases/download/v0.3.0/PaperReader-macos-0.3.0-x86_64.dmg",
              "size": 100
            },
            {
              "name": "PaperReader-macos-0.3.0-arm64.dmg",
              "browser_download_url": "https://github.com/PotatoBoy-MMY/Unread/releases/download/v0.3.0/PaperReader-macos-0.3.0-arm64.dmg",
              "size": 200
            },
            {
              "name": "PaperReader-macos-0.3.0-universal.dmg",
              "browser_download_url": "https://github.com/PotatoBoy-MMY/Unread/releases/download/v0.3.0/PaperReader-macos-0.3.0-universal.dmg",
              "size": 300
            },
            {
              "name": "insecure.dmg",
              "browser_download_url": "http://example.com/insecure.dmg",
              "size": 50
            },
            {
              "name": "SHA256SUMS.txt",
              "browser_download_url": "https://github.com/PotatoBoy-MMY/Unread/releases/download/v0.3.0/SHA256SUMS.txt",
              "size": 90
            }
          ]
        }
        """#

        let release = try GitHubReleaseUpdateService.parseRelease(from: Data(json.utf8))
        XCTAssertEqual(release.tagName, "v0.3.0")
        XCTAssertEqual(release.title, "v0.3.0")
        XCTAssertEqual(release.version, SemanticVersion(major: 0, minor: 3, patch: 0))
        XCTAssertNotNil(release.publishedAt)
        XCTAssertEqual(release.assets.count, 4)
        XCTAssertFalse(release.assets.contains { $0.name == "insecure.dmg" })
        XCTAssertEqual(release.preferredAsset(for: .arm64)?.name, "PaperReader-macos-0.3.0-arm64.dmg")
        XCTAssertEqual(release.preferredAsset(for: .x86_64)?.name, "PaperReader-macos-0.3.0-x86_64.dmg")
        XCTAssertEqual(release.checksumManifestAsset?.name, "SHA256SUMS.txt")
    }

    func testCheckForAppUpdateUseCaseRules() async throws {
        let newerRelease = AppReleaseInfo(
            tagName: "v0.2.0",
            version: SemanticVersion(major: 0, minor: 2, patch: 0),
            title: "v0.2.0",
            releaseNotes: "",
            htmlURL: AppBranding.githubReleasesPageURL
        )

        let updateUseCase = CheckForAppUpdateUseCase(
            feedService: StubAppUpdateFeedService(result: .success(newerRelease)),
            currentVersionProvider: { "0.1.0" }
        )
        let available = try await updateUseCase.execute()
        XCTAssertEqual(available, .updateAvailable(currentVersion: "0.1.0", release: newerRelease))

        let sameVersionUseCase = CheckForAppUpdateUseCase(
            feedService: StubAppUpdateFeedService(result: .success(newerRelease)),
            currentVersionProvider: { "0.2.0" }
        )
        let sameVersionResult = try await sameVersionUseCase.execute()
        XCTAssertEqual(sameVersionResult, .upToDate(currentVersion: "0.2.0"))

        let prerelease = AppReleaseInfo(
            tagName: "v0.3.0-beta.1",
            version: SemanticVersion(major: 0, minor: 3, patch: 0, prerelease: "beta.1"),
            title: "beta",
            releaseNotes: "",
            htmlURL: AppBranding.githubReleasesPageURL,
            isPrerelease: true
        )
        let prereleaseUseCase = CheckForAppUpdateUseCase(
            feedService: StubAppUpdateFeedService(result: .success(prerelease)),
            currentVersionProvider: { "0.1.0" }
        )
        let prereleaseResult = try await prereleaseUseCase.execute()
        XCTAssertEqual(prereleaseResult, .upToDate(currentVersion: "0.1.0"))

        let noReleaseUseCase = CheckForAppUpdateUseCase(
            feedService: StubAppUpdateFeedService(result: .success(nil)),
            currentVersionProvider: { "0.1.0" }
        )
        let noReleaseResult = try await noReleaseUseCase.execute()
        XCTAssertEqual(noReleaseResult, .upToDate(currentVersion: "0.1.0"))
    }

    func testChecksumParsingTargetResolutionAndBundleValidation() throws {
        let sampleHash = String(repeating: "a", count: 64)
        let manifest = """
        # SHA-256 Checksums
        \(sampleHash)  ./PaperReader-macos-0.2.0-arm64.dmg
        """
        XCTAssertEqual(
            MacOSAppUpdateInstallService.parseSHA256Checksum(from: manifest, forAssetName: "PaperReader-macos-0.2.0-arm64.dmg"),
            sampleHash
        )
        XCTAssertNil(
            MacOSAppUpdateInstallService.parseSHA256Checksum(from: manifest, forAssetName: "other.dmg")
        )

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppUpdateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let appURL = tempRoot.appendingPathComponent("不读论文.app", isDirectory: true)
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleIdentifier": AppBranding.bundleIdentifier,
            "CFBundleExecutable": AppBranding.executableName,
            "CFBundleShortVersionString": "0.2.0"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: appURL.appendingPathComponent("Contents/Info.plist"))

        let execURL = macOSDir.appendingPathComponent(AppBranding.executableName)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: execURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        XCTAssertNoThrow(try MacOSAppUpdateInstallService.validateExtractedAppBundle(at: appURL))
        XCTAssertEqual(MacOSAppUpdateInstallService.resolveSeamlessTargetAppURL(bundleURL: appURL), appURL.standardizedFileURL)
        XCTAssertNil(MacOSAppUpdateInstallService.resolveSeamlessTargetAppURL(bundleURL: URL(fileURLWithPath: "/usr/local/bin/PaperReader")))
        XCTAssertNil(MacOSAppUpdateInstallService.resolveSeamlessTargetAppURL(bundleURL: URL(fileURLWithPath: "/Volumes/Disk/不读论文.app")))
        XCTAssertNil(MacOSAppUpdateInstallService.resolveSeamlessTargetAppURL(bundleURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/abc/d/不读论文.app")))

        let badPlist: [String: Any] = [
            "CFBundleIdentifier": "com.other.app",
            "CFBundleExecutable": AppBranding.executableName
        ]
        let badData = try PropertyListSerialization.data(fromPropertyList: badPlist, format: .xml, options: 0)
        try badData.write(to: appURL.appendingPathComponent("Contents/Info.plist"))
        XCTAssertThrowsError(try MacOSAppUpdateInstallService.validateExtractedAppBundle(at: appURL))
    }

    func testDownloadVerificationRejectsTamperedChecksumAndCopiesForManualOpen() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppUpdateServiceTests-\(UUID().uuidString)", isDirectory: true)
        let downloadsDir = tempRoot.appendingPathComponent("Downloads", isDirectory: true)
        let stagingDir = tempRoot.appendingPathComponent("Staging", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let payload = Data("fake-dmg-bytes".utf8)
        let digestHex = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let dmgURL = URL(string: "https://github.com/PotatoBoy-MMY/Unread/releases/download/v0.2.0/PaperReader-macos-0.2.0-arm64.dmg")!
        let sumURL = URL(string: "https://github.com/PotatoBoy-MMY/Unread/releases/download/v0.2.0/SHA256SUMS.txt")!

        let release = AppReleaseInfo(
            tagName: "v0.2.0",
            version: SemanticVersion(major: 0, minor: 2, patch: 0),
            title: "v0.2.0",
            releaseNotes: "",
            htmlURL: AppBranding.githubReleasesPageURL,
            assets: [
                AppReleaseAsset(name: "PaperReader-macos-0.2.0-arm64.dmg", downloadURL: dmgURL, size: Int64(payload.count)),
                AppReleaseAsset(name: "SHA256SUMS.txt", downloadURL: sumURL, size: 128)
            ]
        )

        let badService = MacOSAppUpdateInstallService(
            currentBundleURLProvider: { URL(fileURLWithPath: "/tmp/PaperReader") },
            stagingRootURL: stagingDir,
            downloadsDirectoryProvider: { downloadsDir },
            fileDownloader: { _, dest, _ in
                try payload.write(to: dest)
            },
            textDataFetcher: { _ in
                Data("\(String(repeating: "0", count: 64))  PaperReader-macos-0.2.0-arm64.dmg\n".utf8)
            }
        )

        do {
            _ = try await badService.downloadAndPrepareUpdate(release: release, architecture: .arm64) { _ in }
            XCTFail("Expected checksum mismatch error")
        } catch let error as AppUpdateError {
            if case .checksumMismatch = error {
                // 预期分支
            } else {
                XCTFail("Unexpected AppUpdateError: \(error)")
            }
        }

        let goodService = MacOSAppUpdateInstallService(
            currentBundleURLProvider: { URL(fileURLWithPath: "/tmp/PaperReader") },
            stagingRootURL: stagingDir,
            downloadsDirectoryProvider: { downloadsDir },
            fileDownloader: { _, dest, onProgress in
                onProgress(AppUpdateDownloadProgress(receivedBytes: Int64(payload.count), totalBytes: Int64(payload.count)))
                try payload.write(to: dest)
            },
            textDataFetcher: { _ in
                Data("\(digestHex)  PaperReader-macos-0.2.0-arm64.dmg\n".utf8)
            }
        )

        let plan = try await goodService.downloadAndPrepareUpdate(release: release, architecture: .arm64) { _ in }
        guard case .downloadedForManualOpen(_, let savedFileURL) = plan else {
            return XCTFail("Expected downloadedForManualOpen when running outside .app")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedFileURL.path))
        XCTAssertEqual(try Data(contentsOf: savedFileURL), payload)
    }

    @MainActor
    func testAppUpdateViewModelButtonVisibilityAndStateTransitions() async {
        let release = AppReleaseInfo(
            tagName: "v0.2.0",
            version: SemanticVersion(major: 0, minor: 2, patch: 0),
            title: "v0.2.0",
            releaseNotes: "自动更新",
            htmlURL: AppBranding.githubReleasesPageURL,
            assets: [
                AppReleaseAsset(
                    name: "PaperReader-macos-0.2.0-arm64.dmg",
                    downloadURL: URL(string: "https://github.com/PotatoBoy-MMY/Unread/releases/download/v0.2.0/PaperReader-macos-0.2.0-arm64.dmg")!,
                    size: 100
                )
            ]
        )

        // 1. 静默检查失败或无新版本时按钮保持隐藏
        let failingVM = AppUpdateViewModel(
            checkUseCase: CheckForAppUpdateUseCase(
                feedService: StubAppUpdateFeedService(result: .failure(AppUpdateError.network("offline"))),
                currentVersionProvider: { "0.1.0" }
            ),
            performUseCase: PerformAppUpdateUseCase(installService: StubAppUpdateInstallService())
        )
        XCTAssertFalse(failingVM.shouldShowUpdateButton)
        await failingVM.checkForUpdates(userInitiated: false)
        XCTAssertFalse(failingVM.shouldShowUpdateButton)
        XCTAssertNil(failingVM.errorPrompt)

        // 2. 发现新版本后显示「下载更新」，点击下载完成进入重启就绪态
        let installStub = StubAppUpdateInstallService()
        let vm = AppUpdateViewModel(
            checkUseCase: CheckForAppUpdateUseCase(
                feedService: StubAppUpdateFeedService(result: .success(release)),
                currentVersionProvider: { "0.1.0" }
            ),
            performUseCase: PerformAppUpdateUseCase(installService: installStub, architecture: .arm64)
        )

        await vm.checkForUpdates(userInitiated: false)
        XCTAssertTrue(vm.shouldShowUpdateButton)
        XCTAssertEqual(vm.capsuleButtonTitle, "下载更新")
        XCTAssertNil(vm.manualAvailableReleasePrompt)

        vm.handleUpdateButtonTap()
        try? await Task.sleep(nanoseconds: 120_000_000)

        XCTAssertTrue(vm.shouldShowUpdateButton)
        XCTAssertEqual(vm.capsuleButtonTitle, "重启更新")
        XCTAssertEqual(vm.restartPromptRelease, release)
    }

    @MainActor
    func testAppBrandIconLoadsSourceAndDockImages() throws {
        let source = try XCTUnwrap(AppBrandIcon.loadNSImage())
        XCTAssertGreaterThan(source.size.width, 0)
        XCTAssertGreaterThan(source.size.height, 0)

        let sourceRep = try XCTUnwrap(
            (source.representations.first as? NSBitmapImageRep)
                ?? source.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }
        )
        XCTAssertEqual(sourceRep.pixelsWide, 1024)
        XCTAssertEqual(sourceRep.pixelsHigh, 1024)
        XCTAssertTrue(sourceRep.hasAlpha)
        for (x, y) in [(0, 0), (1023, 0), (0, 1023), (1023, 1023)] {
            XCTAssertEqual(sourceRep.colorAt(x: x, y: y)?.alphaComponent, 0)
        }
        XCTAssertGreaterThan(sourceRep.colorAt(x: 512, y: 512)?.alphaComponent ?? 0, 0.99)

        let dock = try XCTUnwrap(AppBrandIcon.loadDockNSImage(pixelSize: 256))
        XCTAssertEqual(dock.size.width, 256)
        XCTAssertEqual(dock.size.height, 256)
        let rep = try XCTUnwrap(dock.representations.first as? NSBitmapImageRep)
        XCTAssertEqual(rep.pixelsWide, 256)
        XCTAssertEqual(rep.pixelsHigh, 256)
    }
}

private struct StubAppUpdateFeedService: AppUpdateFeedService {
    let result: Result<AppReleaseInfo?, Error>

    func fetchLatestRelease() async throws -> AppReleaseInfo? {
        try result.get()
    }
}

private final class StubAppUpdateInstallService: AppUpdateInstallService, @unchecked Sendable {
    func downloadAndPrepareUpdate(
        release: AppReleaseInfo,
        architecture: AppArchitecture,
        onProgress: @escaping @Sendable (AppUpdateDownloadProgress) -> Void
    ) async throws -> AppUpdateInstallPlan {
        onProgress(AppUpdateDownloadProgress(receivedBytes: 50, totalBytes: 100))
        return .readyForSeamlessRelaunch(
            release: release,
            stagedAppURL: URL(fileURLWithPath: "/tmp/Staged/不读论文.app"),
            targetAppURL: URL(fileURLWithPath: "/Applications/不读论文.app")
        )
    }

    func applyPreparedUpdate(_ plan: AppUpdateInstallPlan) throws {}
    func openReleasePage(_ url: URL) {}
    func cleanupStagedFiles() {}
}
#endif
