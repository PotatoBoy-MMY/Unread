//
//  AppUpdateUseCases.swift
//  PaperReaderCore
//
//  作用：编排应用版本检查、安装包下载校验及重启替换的业务用例。
//  运行：由 AppUpdateViewModel 在应用启动静默检查及用户点击更新/菜单检查时调用。
//  输入：更新源服务、安装服务、当前版本提供器与目标架构。
//  输出：是否存在可更新版本（AppUpdateCheckResult）与可执行安装计划（AppUpdateInstallPlan）。
//  注意事项：草稿或预发布版本不纳入常规自动更新提醒；仅当云端语义版本号严格高于本地版本时提示更新。
//

import Foundation

public struct CheckForAppUpdateUseCase: Sendable {
    private let feedService: AppUpdateFeedService
    private let currentVersionProvider: @Sendable () -> String

    public init(
        feedService: AppUpdateFeedService,
        currentVersionProvider: @escaping @Sendable () -> String = { AppBranding.currentVersion() }
    ) {
        self.feedService = feedService
        self.currentVersionProvider = currentVersionProvider
    }

    public func execute() async throws -> AppUpdateCheckResult {
        let currentVersion = currentVersionProvider()
        guard let latestRelease = try await feedService.fetchLatestRelease() else {
            return .upToDate(currentVersion: currentVersion)
        }
        guard !latestRelease.isDraft, !latestRelease.isPrerelease else {
            return .upToDate(currentVersion: currentVersion)
        }
        guard let currentSemVer = SemanticVersion(parsing: currentVersion) else {
            return .upToDate(currentVersion: currentVersion)
        }
        guard latestRelease.version > currentSemVer else {
            return .upToDate(currentVersion: currentVersion)
        }
        return .updateAvailable(currentVersion: currentVersion, release: latestRelease)
    }
}

public struct PerformAppUpdateUseCase: Sendable {
    private let installService: AppUpdateInstallService
    private let architecture: AppArchitecture

    public init(
        installService: AppUpdateInstallService,
        architecture: AppArchitecture = .current
    ) {
        self.installService = installService
        self.architecture = architecture
    }

    public func downloadAndPrepare(
        release: AppReleaseInfo,
        onProgress: @escaping @Sendable (AppUpdateDownloadProgress) -> Void
    ) async throws -> AppUpdateInstallPlan {
        try await installService.downloadAndPrepareUpdate(
            release: release,
            architecture: architecture,
            onProgress: onProgress
        )
    }

    public func apply(_ plan: AppUpdateInstallPlan) throws {
        try installService.applyPreparedUpdate(plan)
    }

    public func openReleasePage(_ url: URL) {
        installService.openReleasePage(url)
    }

    public func cleanupStagedFiles() {
        installService.cleanupStagedFiles()
    }
}
