//
//  EmbeddingSettingsRepository.swift
//  PaperReaderCore
//
//  作用：定义语义向量（Embedding）配置的读取与保存仓储协议。
//  运行：由 SQLiteEmbeddingSettingsRepository 实现，并注入 EmbeddingSettingsUseCases 与 ConfigurableTextEmbeddingProvider。
//  输入：EmbeddingSettings 实体。
//  输出：当前持久化的 EmbeddingSettings。
//  注意事项：单条全局默认配置（id = "default"）。
//

import Foundation

public protocol EmbeddingSettingsRepository: Sendable {
    func load() async throws -> EmbeddingSettings
    func save(_ settings: EmbeddingSettings) async throws
}
