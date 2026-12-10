//
//  AppUpdateService.swift
//  PaperReaderCore
//
//  作用：定义检查云端最新版本与下载、校验、安装应用更新的领域服务协议。
//  运行：由 Application 层更新用例调用，具体实现在 Infrastructure 层完成。
//  输入：目标架构与进度回调。
//  输出：最新 Release 元数据与准备就绪的更新安装计划。
//  注意事项：所有实现必须严格支持任务取消与 HTTPS 校验，并在失败时清理临时文件。
//

import Foundation

public protocol AppUpdateFeedService: Sendable {
    func fetchLatestRelease() async throws -> AppReleaseInfo?
}

public protocol AppUpdateInstallService: Sendable {
    func downloadAndPrepareUpdate(
        release: AppReleaseInfo,
        architecture: AppArchitecture,
        onProgress: @escaping @Sendable (AppUpdateDownloadProgress) -> Void
    ) async throws -> AppUpdateInstallPlan

    func applyPreparedUpdate(_ plan: AppUpdateInstallPlan) throws
    func openReleasePage(_ url: URL)
    func cleanupStagedFiles()
}
