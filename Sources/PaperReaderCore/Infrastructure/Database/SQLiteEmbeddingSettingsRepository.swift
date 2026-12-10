//
//  SQLiteEmbeddingSettingsRepository.swift
//  PaperReaderCore
//
//  作用：基于 SQLiteDatabase 的 EmbeddingSettingsRepository 实现，管理 V23 embedding_settings 表。
//  运行：由 AppContainer 初始化并注入到向量提供方与设置页用例中。
//  输入：EmbeddingSettings 配置实体。
//  输出：读取或保存的单例配置记录（缺省时返回 .default 离线哈希方案）。
//  注意事项：表内仅存储 api_key_ref，绝不存储 API Key 明文。
//

import Foundation

public struct SQLiteEmbeddingSettingsRepository: EmbeddingSettingsRepository {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func load() async throws -> EmbeddingSettings {
        let rows = try database.query(
            """
            SELECT id, provider_kind, base_url, model_name, api_key_ref, dimensions, updated_at
            FROM embedding_settings
            WHERE id = 'default'
            LIMIT 1;
            """
        )
        guard let row = rows.first else {
            return .default
        }
        let kindRaw = row.optionalText("provider_kind") ?? EmbeddingProviderKind.localHashing.rawValue
        let kind = EmbeddingProviderKind(rawValue: kindRaw) ?? .localHashing
        let modelName = row.optionalText("model_name") ?? kind.defaultModelName
        return EmbeddingSettings(
            id: try row.requiredText("id"),
            providerKind: kind,
            baseURL: row.optionalText("base_url"),
            modelName: modelName.isEmpty ? kind.defaultModelName : modelName,
            apiKeyRef: row.optionalText("api_key_ref"),
            dimensions: row.optionalInt("dimensions"),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }

    public func save(_ settings: EmbeddingSettings) async throws {
        let normalizedBaseURL = settings.baseURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        try database.execute(
            """
            INSERT INTO embedding_settings (
                id, provider_kind, base_url, model_name, api_key_ref, dimensions, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                provider_kind = excluded.provider_kind,
                base_url = excluded.base_url,
                model_name = excluded.model_name,
                api_key_ref = excluded.api_key_ref,
                dimensions = excluded.dimensions,
                updated_at = excluded.updated_at;
            """,
            bindings: [
                .text(settings.id),
                .text(settings.providerKind.rawValue),
                normalizedBaseURL.map(SQLiteBinding.text) ?? .null,
                .text(settings.modelName),
                settings.apiKeyRef.map(SQLiteBinding.text) ?? .null,
                settings.dimensions.map { .int(Int64($0)) } ?? .null,
                .text(DateCoding.encode(settings.updatedAt))
            ]
        )
    }
}
