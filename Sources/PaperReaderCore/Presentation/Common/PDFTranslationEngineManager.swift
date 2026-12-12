//
//  PDFTranslationEngineManager.swift
//  PaperReaderCore
//
//  作用：全局单飞管理 BabelDOC 高质量全文翻译引擎的首次启动后台静默安装、手动安装、进度订阅、取消与退出清理。
//  运行：由 AppContainer 持有唯一实例；RootView 启动时触发后台自动安装，TranslationSettingsViewModel 订阅展示实时状态。
//  输入：LoadPDFTranslationEngineStatusUseCase、PreparePDFTranslationEngineUseCase 与是否启用自动安装开关。
//  输出：通过 @Published 状态对外发布引擎就绪状态、安装进度、阶段文案与错误摘要。
//  注意事项：全程采用单飞任务令牌防并发重复安装；后台自动安装失败仅记录状态而不弹窗打扰用户。
//

import Foundation

@MainActor
public final class PDFTranslationEngineManager: ObservableObject {
    @Published public private(set) var status: PDFTranslationEngineStatus?
    @Published public private(set) var isPreparing = false
    @Published public private(set) var preparationProgress: Double = 0
    @Published public private(set) var preparationMessage: String?
    @Published public private(set) var lastErrorMessage: String?
    @Published public private(set) var isAutomaticPreparation = false

    public static var defaultAutoInstallEnabled: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["PAPERREADER_DISABLE_AUTO_ENGINE_INSTALL"] == "1" {
            return false
        }
        if let xctest = env["XCTestConfigurationFilePath"],
           !xctest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        return true
    }

    private let loadStatusUseCase: LoadPDFTranslationEngineStatusUseCase
    private let prepareUseCase: PreparePDFTranslationEngineUseCase
    private let autoInstallEnabled: Bool

    private var hasAttemptedAutoInstall = false
    private var prepareTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var activeToken: UUID?

    public init(
        loadStatusUseCase: LoadPDFTranslationEngineStatusUseCase,
        prepareUseCase: PreparePDFTranslationEngineUseCase,
        autoInstallEnabled: Bool = PDFTranslationEngineManager.defaultAutoInstallEnabled
    ) {
        self.loadStatusUseCase = loadStatusUseCase
        self.prepareUseCase = prepareUseCase
        self.autoInstallEnabled = autoInstallEnabled
    }

    deinit {
        prepareTask?.cancel()
        refreshTask?.cancel()
    }

    public func refreshStatus() async {
        status = await loadStatusUseCase.execute()
    }

    /// 首次启动时检查引擎状态：若未就绪且未尝试过自动安装，则在后台静默安装，不阻塞主界面也不弹窗。
    public func ensureInstalledOnLaunchIfNeeded() async {
        await refreshStatus()
        guard autoInstallEnabled, !hasAttemptedAutoInstall, !isPreparing else {
            return
        }
        hasAttemptedAutoInstall = true
        guard status?.isReady != true else {
            return
        }
        startPreparation(userInitiated: false)
    }

    /// 发起引擎安装或修复；若已有安装任务在执行，则直接复用同一任务并避免重复并发安装。
    public func startPreparation(userInitiated: Bool) {
        if isPreparing {
            if userInitiated {
                isAutomaticPreparation = false
            }
            return
        }

        let token = UUID()
        activeToken = token
        isPreparing = true
        isAutomaticPreparation = !userInitiated
        preparationProgress = 0
        preparationMessage = "准备中…"
        lastErrorMessage = nil

        prepareTask = Task { [weak self, prepareUseCase, loadStatusUseCase] in
            do {
                try await prepareUseCase.execute { [weak self] fraction, message in
                    await MainActor.run {
                        guard let self, self.activeToken == token else { return }
                        self.preparationProgress = fraction
                        self.preparationMessage = message
                    }
                }
                try Task.checkCancellation()
                let updatedStatus = await loadStatusUseCase.execute()
                await MainActor.run {
                    guard let self, self.activeToken == token else { return }
                    self.activeToken = nil
                    self.prepareTask = nil
                    self.isPreparing = false
                    self.preparationProgress = 1.0
                    self.preparationMessage = nil
                    self.lastErrorMessage = nil
                    self.status = updatedStatus
                }
            } catch is CancellationError {
                let updatedStatus = await loadStatusUseCase.execute()
                await MainActor.run {
                    guard let self, self.activeToken == token else { return }
                    self.activeToken = nil
                    self.prepareTask = nil
                    self.isPreparing = false
                    self.preparationMessage = nil
                    self.status = updatedStatus
                }
            } catch {
                let updatedStatus = await loadStatusUseCase.execute()
                await MainActor.run {
                    guard let self, self.activeToken == token else { return }
                    self.activeToken = nil
                    self.prepareTask = nil
                    self.isPreparing = false
                    self.preparationMessage = nil
                    self.lastErrorMessage = error.localizedDescription
                    self.status = updatedStatus
                }
            }
        }
    }

    public func cancelPreparation() {
        activeToken = nil
        prepareTask?.cancel()
        prepareTask = nil
        isPreparing = false
        preparationMessage = nil
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            await self?.refreshStatus()
        }
    }

    public func shutdown() {
        activeToken = nil
        prepareTask?.cancel()
        prepareTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        isPreparing = false
        preparationMessage = nil
    }

    /// 等待当前后台安装与状态刷新任务结束（主要供测试与确定性调度使用）。
    public func waitForCurrentPreparation() async {
        await prepareTask?.value
        await refreshTask?.value
    }
}
