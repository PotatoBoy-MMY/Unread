//
//  PDFTranslationEngineUseCases.swift
//  PaperReaderCore
//
//  作用：提供 BabelDOC 高质量排版引擎状态查询与虚拟环境/模型安装准备两个应用层用例。
//  运行：由 TranslationSettingsViewModel 在设置页加载与安装按钮点击时调用。
//  输入：引擎依赖提供的状态与安装进度回调。
//  输出：PDFTranslationEngineStatus 状态实体与实时准备进度流。
//  注意事项：准备过程支持任务取消，状态检查完全在本地运行不触发网络请求。
//

import Foundation

/// 查询高质量排版引擎是否可用。只做本地检查，不触发安装。
public struct LoadPDFTranslationEngineStatusUseCase: Sendable {
    private let engine: PDFFullTextTranslationEngineProviding

    public init(engine: PDFFullTextTranslationEngineProviding) {
        self.engine = engine
    }

    public func execute() async -> PDFTranslationEngineStatus {
        await engine.status()
    }
}

/// 安装或修复高质量排版引擎运行时。
public struct PreparePDFTranslationEngineUseCase: Sendable {
    private let engine: PDFFullTextTranslationEngineProviding

    public init(engine: PDFFullTextTranslationEngineProviding) {
        self.engine = engine
    }

    public func execute(
        progress: @escaping @Sendable (Double, String) async -> Void = { _, _ in }
    ) async throws {
        try await engine.prepare(progress: progress)
    }
}
