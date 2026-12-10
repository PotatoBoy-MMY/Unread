//
//  AppUpdateViewModel.swift
//  PaperReaderCore
//
//  作用：管理应用自动更新的状态流转、启动静默检查、菜单手动检查、下载进度跟踪及重启应用触发。
//  运行：由 RootView 通过 @StateObject 持有，在窗口出现时触发静默版本检查，并驱动侧边栏「下载更新」胶囊按钮。
//  输入：CheckForAppUpdateUseCase 与 PerformAppUpdateUseCase。
//  输出：控制按钮显隐的 shouldShowUpdateButton、胶囊文案及确认/错误/提示弹窗状态。
//  注意事项：仅在云端存在更新版本时暴露按钮；静默检查遇网络异常不打扰用户，手动检查时反馈明确结果。
//

import Foundation

@MainActor
public final class AppUpdateViewModel: ObservableObject {
    public enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(AppReleaseInfo)
        case downloading(release: AppReleaseInfo, progress: AppUpdateDownloadProgress)
        case preparing(release: AppReleaseInfo)
        case readyToRestart(plan: AppUpdateInstallPlan, release: AppReleaseInfo)
        case applying(release: AppReleaseInfo)
        case failed(release: AppReleaseInfo?, message: String)
    }

    public struct ErrorPrompt: Identifiable, Equatable {
        public let id = UUID()
        public let title: String
        public let message: String
        public let release: AppReleaseInfo?

        public init(title: String, message: String, release: AppReleaseInfo?) {
            self.title = title
            self.message = message
            self.release = release
        }
    }

    @Published public private(set) var state: State = .idle
    @Published public var restartPromptRelease: AppReleaseInfo?
    @Published public var manualAvailableReleasePrompt: AppReleaseInfo?
    @Published public var errorPrompt: ErrorPrompt?
    @Published public var manualCheckNoticeMessage: String?

    private let checkUseCase: CheckForAppUpdateUseCase
    private let performUseCase: PerformAppUpdateUseCase

    private var checkTask: Task<Void, Never>?
    private var downloadTask: Task<Void, Never>?
    private var downloadToken: UUID?

    public init(
        checkUseCase: CheckForAppUpdateUseCase,
        performUseCase: PerformAppUpdateUseCase
    ) {
        self.checkUseCase = checkUseCase
        self.performUseCase = performUseCase
    }

    deinit {
        checkTask?.cancel()
        downloadTask?.cancel()
    }

    /// 仅在云端检测到严格高于本地的正式版时显示「下载更新」胶囊按钮。
    public var shouldShowUpdateButton: Bool {
        switch state {
        case .available, .downloading, .preparing, .readyToRestart, .applying:
            return true
        case .failed(let release, _):
            return release != nil
        case .idle, .checking, .upToDate:
            return false
        }
    }

    public var availableRelease: AppReleaseInfo? {
        switch state {
        case .available(let release),
             .downloading(let release, _),
             .preparing(let release),
             .readyToRestart(_, let release),
             .applying(let release):
            return release
        case .failed(let release, _):
            return release
        case .idle, .checking, .upToDate:
            return nil
        }
    }

    public var capsuleButtonTitle: String {
        switch state {
        case .downloading(_, let progress):
            if let percent = progress.percentInt {
                return "下载中 \(percent)%"
            }
            return "下载中…"
        case .preparing:
            return "准备更新…"
        case .readyToRestart:
            return "重启更新"
        case .applying:
            return "正在重启…"
        case .idle, .checking, .upToDate, .available, .failed:
            return "下载更新"
        }
    }

    public var isBusy: Bool {
        switch state {
        case .downloading, .preparing, .applying:
            return true
        case .idle, .checking, .upToDate, .available, .readyToRestart, .failed:
            return false
        }
    }

    public func checkForUpdates(userInitiated: Bool = false) async {
        guard !isBusy else { return }
        if case .readyToRestart(_, let release) = state {
            if userInitiated {
                restartPromptRelease = release
            }
            return
        }

        checkTask?.cancel()
        let previousAvailable = availableRelease
        if previousAvailable == nil {
            state = .checking
        }

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.checkUseCase.execute()
                try Task.checkCancellation()
                switch result {
                case .upToDate(let currentVersion):
                    self.state = .upToDate
                    if userInitiated {
                        self.manualCheckNoticeMessage = "当前已是最新版本（v\(currentVersion)）。"
                    }
                case .updateAvailable(_, let release):
                    self.state = .available(release)
                    if userInitiated {
                        self.manualAvailableReleasePrompt = release
                    }
                }
            } catch is CancellationError {
                if let previousAvailable {
                    self.state = .available(previousAvailable)
                } else {
                    self.state = .idle
                }
            } catch {
                if let previousAvailable {
                    self.state = .available(previousAvailable)
                } else {
                    self.state = .idle
                }
                if userInitiated {
                    self.errorPrompt = ErrorPrompt(
                        title: "检查更新失败",
                        message: error.localizedDescription,
                        release: previousAvailable
                    )
                }
            }
            self.checkTask = nil
        }
        checkTask = task
        await task.value
    }

    public func handleUpdateButtonTap() {
        switch state {
        case .available(let release):
            startDownload(release: release)
        case .failed(let release, _):
            if let release {
                startDownload(release: release)
            }
        case .readyToRestart(_, let release):
            restartPromptRelease = release
        case .idle, .checking, .upToDate, .downloading, .preparing, .applying:
            break
        }
    }

    public func startDownload(release: AppReleaseInfo) {
        guard !isBusy else { return }

        downloadTask?.cancel()
        let token = UUID()
        downloadToken = token
        state = .downloading(
            release: release,
            progress: AppUpdateDownloadProgress(receivedBytes: 0, totalBytes: nil)
        )

        downloadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let plan = try await self.performUseCase.downloadAndPrepare(release: release) { progress in
                    Task { @MainActor [weak self] in
                        guard let self, self.downloadToken == token else { return }
                        if let total = progress.totalBytes, total > 0, progress.receivedBytes >= total {
                            self.state = .preparing(release: release)
                        } else if case .downloading = self.state {
                            self.state = .downloading(release: release, progress: progress)
                        }
                    }
                }

                guard !Task.isCancelled, self.downloadToken == token else { return }

                switch plan {
                case .readyForSeamlessRelaunch:
                    self.state = .readyToRestart(plan: plan, release: release)
                    self.restartPromptRelease = release
                case .downloadedForManualOpen(_, let fileURL):
                    try self.performUseCase.apply(plan)
                    self.state = .available(release)
                    self.manualCheckNoticeMessage = "已下载更新包并打开：\(fileURL.lastPathComponent)"
                case .openReleasePage:
                    try self.performUseCase.apply(plan)
                    self.state = .available(release)
                }
            } catch is CancellationError {
                guard self.downloadToken == token else { return }
                self.state = .available(release)
            } catch {
                guard self.downloadToken == token else { return }
                self.state = .failed(release: release, message: error.localizedDescription)
                self.errorPrompt = ErrorPrompt(
                    title: "更新下载失败",
                    message: error.localizedDescription,
                    release: release
                )
            }
        }
    }

    public func confirmRestartAndApply() {
        guard case .readyToRestart(let plan, let release) = state else {
            return
        }
        restartPromptRelease = nil
        state = .applying(release: release)
        do {
            try performUseCase.apply(plan)
        } catch {
            state = .failed(release: release, message: error.localizedDescription)
            errorPrompt = ErrorPrompt(
                title: "安装更新失败",
                message: error.localizedDescription,
                release: release
            )
        }
    }

    public func openReleasePage(for release: AppReleaseInfo? = nil) {
        let targetURL = release?.htmlURL ?? availableRelease?.htmlURL ?? AppBranding.githubReleasesPageURL
        performUseCase.openReleasePage(targetURL)
    }

    public func cancelTasks() {
        checkTask?.cancel()
        checkTask = nil
        downloadTask?.cancel()
        downloadTask = nil
        downloadToken = nil
    }
}
