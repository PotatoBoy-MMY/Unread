//
//  SQLiteChatPreferencesRepository.swift
//  PaperReaderCore
//
//  作用：实现 ChatPreferencesRepository，将用户最近一次对话选用的模型档案 ID 与推理强度持久化到本地 app_settings 表。
//  运行：由 AppContainer 初始化并注入对话偏好用例与 DefaultLLMGateway。
//  输入：ChatPreferences 实体。
//  输出：读取或更新后的全局对话偏好记录。
//  注意事项：复用 app_settings 键值表存储 JSON（key 为 "chat_preferences"），不依赖额外建表迁移。
//

import Foundation

public final class SQLiteChatPreferencesRepository: ChatPreferencesRepository, @unchecked Sendable {
    private static let settingsKey = "chat_preferences"
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func load() async throws -> ChatPreferences {
        let rows = try database.query(
            "SELECT value_json FROM app_settings WHERE key = ? LIMIT 1;",
            bindings: [.text(Self.settingsKey)]
        )
        guard let value = rows.first?.optionalText("value_json"),
              let preferences = JSONCoding.decode(ChatPreferences.self, from: value) else {
            return .default
        }
        return preferences
    }

    public func save(_ preferences: ChatPreferences) async throws {
        let now = DateCoding.encode(Date())
        try database.execute(
            """
            INSERT INTO app_settings (key, value_json, created_at, updated_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET
                value_json = excluded.value_json,
                updated_at = excluded.updated_at;
            """,
            bindings: [
                .text(Self.settingsKey),
                .text(JSONCoding.encode(preferences)),
                .text(now),
                .text(now)
            ]
        )
    }
}
