//
//  SQLiteModelProfileRepository.swift
//  PaperReaderCore
//
//  作用：实现 ModelProfileRepository，负责本地模型配置档案在 SQLite 中的增删查改与字段编解码。
//  运行：由 AppContainer 注入，在模型设置与 LLMGateway 解析当前启用模型时调用。
//  输入：ModelProfile 领域实体与查询条件。
//  输出：持久化后的 ModelProfile 列表或单个配置实体。
//  注意事项：新增 supports_vision 与 api_protocol 列；支持读取 localOpenAI 类型。
//

import Foundation

public final class SQLiteModelProfileRepository: ModelProfileRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func list() async throws -> [ModelProfile] {
        let rows = try database.query("SELECT * FROM model_profiles ORDER BY updated_at DESC, created_at DESC;")
        return try rows.map(ModelProfile.fromRow)
    }

    public func find(id: String) async throws -> ModelProfile? {
        let rows = try database.query("SELECT * FROM model_profiles WHERE id = ? LIMIT 1;", bindings: [.text(id)])
        return try rows.first.map(ModelProfile.fromRow)
    }

    public func defaultProfile() async throws -> ModelProfile? {
        let rows = try database.query("SELECT * FROM model_profiles WHERE is_default = 1 ORDER BY updated_at DESC LIMIT 1;")
        if let profile = try rows.first.map(ModelProfile.fromRow) {
            return profile
        }
        return try await list().first
    }

    public func chatEnabledProfiles() async throws -> [ModelProfile] {
        try await list()
    }

    public func upsert(_ profile: ModelProfile) async throws {
        let upsertSQL = """
        INSERT INTO model_profiles (
            id, display_name, provider_kind, base_url, model_name, api_key_ref,
            temperature, max_tokens, context_window_tokens, is_default, allows_thinking, is_enabled_in_chat,
            supports_vision, api_protocol, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            display_name = excluded.display_name,
            provider_kind = excluded.provider_kind,
            base_url = excluded.base_url,
            model_name = excluded.model_name,
            api_key_ref = excluded.api_key_ref,
            temperature = excluded.temperature,
            max_tokens = excluded.max_tokens,
            context_window_tokens = excluded.context_window_tokens,
            is_default = excluded.is_default,
            allows_thinking = excluded.allows_thinking,
            is_enabled_in_chat = excluded.is_enabled_in_chat,
            supports_vision = excluded.supports_vision,
            api_protocol = excluded.api_protocol,
            updated_at = excluded.updated_at;
        """
        if profile.isDefault {
            try database.executeTransaction([
                (
                    sql: "UPDATE model_profiles SET is_default = 0 WHERE id != ?;",
                    bindings: [.text(profile.id)]
                ),
                (
                    sql: upsertSQL,
                    bindings: profile.bindings
                )
            ])
            return
        }
        try database.execute(upsertSQL, bindings: profile.bindings)
    }

    public func delete(id: String) async throws {
        try database.execute("DELETE FROM model_profiles WHERE id = ?;", bindings: [.text(id)])
    }
}

private extension ModelProfile {
    var bindings: [SQLiteBinding] {
        [
            .text(id),
            .text(displayName),
            .text(providerKind.rawValue),
            baseURL.map { .text($0) } ?? .null,
            .text(modelName),
            apiKeyRef.map { .text($0) } ?? .null,
            temperature.map { .double($0) } ?? .null,
            maxTokens.map { .int(Int64($0)) } ?? .null,
            contextWindowTokens.map { .int(Int64($0)) } ?? .null,
            .int(isDefault ? 1 : 0),
            .int(allowsThinking ? 1 : 0),
            .int(isEnabledInChat ? 1 : 0),
            .int(supportsVision ? 1 : 0),
            .text(apiProtocol.rawValue),
            .text(DateCoding.encode(createdAt)),
            .text(DateCoding.encode(updatedAt))
        ]
    }

    static func fromRow(_ row: [String: SQLiteValue]) throws -> ModelProfile {
        let protocolRaw = row.optionalText("api_protocol") ?? LLMAPIProtocol.providerDefault.rawValue
        return ModelProfile(
            id: try row.requiredText("id"),
            displayName: try row.requiredText("display_name"),
            providerKind: try LLMProviderKind(databaseRawValue: try row.requiredText("provider_kind")),
            baseURL: row.optionalText("base_url"),
            modelName: try row.requiredText("model_name"),
            apiKeyRef: row.optionalText("api_key_ref"),
            temperature: row["temperature"]?.doubleValue,
            maxTokens: row.optionalInt("max_tokens"),
            contextWindowTokens: row.optionalInt("context_window_tokens"),
            isDefault: (row["is_default"]?.intValue ?? 0) != 0,
            allowsThinking: (row["allows_thinking"]?.intValue ?? 0) != 0,
            isEnabledInChat: (row["is_enabled_in_chat"]?.intValue ?? 1) != 0,
            supportsVision: (row["supports_vision"]?.intValue ?? 0) != 0,
            apiProtocol: LLMAPIProtocol(rawValue: protocolRaw) ?? .providerDefault,
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}

private extension LLMProviderKind {
    init(databaseRawValue: String) throws {
        switch databaseRawValue {
        case "openAICompatible", "openai", "openAI":
            self = .openAI
        case "anthropic":
            self = .anthropic
        case "deepSeek", "deepseek":
            self = .deepSeek
        case "gemini":
            self = .gemini
        case "qwen":
            self = .qwen
        case "glm":
            self = .glm
        case "kimi":
            self = .kimi
        case "mimo":
            self = .mimo
        case "miniMax", "minimax":
            self = .miniMax
        case "localOpenAI", "localopenai", "local_openai", "ollama", "local":
            self = .localOpenAI
        default:
            throw AppError.validation("未知的模型服务商类型：\(databaseRawValue)")
        }
    }
}
