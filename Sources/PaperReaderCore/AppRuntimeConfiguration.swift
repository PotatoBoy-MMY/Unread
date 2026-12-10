//
//  AppRuntimeConfiguration.swift
//  PaperReaderCore
//
//  作用：声明应用的运行时配置，记录模型档案、LLM 网关、翻译、Embedding 和 Skill 目录的来源。
//  运行：由 AppContainer 在启动时以 .localOpenSource 常量注入，供冒烟测试和诊断读取。
//  输入：无外部输入，全部为编译期常量。
//  输出：只读的 AppRuntimeConfiguration 值。
//  注意事项：本项目定位为本地优先的开源客户端，所有 AI 能力都由用户在本机配置 Provider 与 API Key，
//            不存在云端账户、云端模型下发或云端实时语音路径。新增运行时来源时必须保持这一前提。
//

import Foundation

public enum AppRuntimeMode: String, Equatable, Sendable {
    case localOpenSource
}

public enum ModelProfileRuntimeSource: String, Equatable, Sendable {
    case localSQLite
}

public enum AIRuntimeProvider: String, Equatable, Sendable {
    case localDirectProvider
}

public enum TextEmbeddingRuntimeProvider: String, Equatable, Sendable {
    case localHashing
}

public enum SkillCatalogRuntimeProvider: String, Equatable, Sendable {
    case localOnly
}

public struct AppRuntimeConfiguration: Equatable, Sendable {
    public let mode: AppRuntimeMode
    public let modelProfiles: ModelProfileRuntimeSource
    public let llmGateway: AIRuntimeProvider
    public let llmTranslation: AIRuntimeProvider
    public let textEmbedding: TextEmbeddingRuntimeProvider
    public let skillCatalog: SkillCatalogRuntimeProvider

    public init(
        mode: AppRuntimeMode,
        modelProfiles: ModelProfileRuntimeSource,
        llmGateway: AIRuntimeProvider,
        llmTranslation: AIRuntimeProvider,
        textEmbedding: TextEmbeddingRuntimeProvider,
        skillCatalog: SkillCatalogRuntimeProvider
    ) {
        self.mode = mode
        self.modelProfiles = modelProfiles
        self.llmGateway = llmGateway
        self.llmTranslation = llmTranslation
        self.textEmbedding = textEmbedding
        self.skillCatalog = skillCatalog
    }

    public static let localOpenSource = AppRuntimeConfiguration(
        mode: .localOpenSource,
        modelProfiles: .localSQLite,
        llmGateway: .localDirectProvider,
        llmTranslation: .localDirectProvider,
        textEmbedding: .localHashing,
        skillCatalog: .localOnly
    )
}
