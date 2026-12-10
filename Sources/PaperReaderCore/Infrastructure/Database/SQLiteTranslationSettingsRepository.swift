import Foundation

public final class SQLiteTranslationSettingsRepository: TranslationSettingsRepository, @unchecked Sendable {
    private static let settingsKey = "translation"
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func load() async throws -> TranslationSettings {
        let rows = try database.query(
            "SELECT value_json FROM app_settings WHERE key = ? LIMIT 1;",
            bindings: [.text(Self.settingsKey)]
        )
        guard let value = rows.first?.optionalText("value_json"),
              let settings = JSONCoding.decode(TranslationSettings.self, from: value) else {
            return .default
        }
        return settings
    }

    public func save(_ settings: TranslationSettings) async throws {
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
                .text(JSONCoding.encode(settings)),
                .text(now),
                .text(now)
            ]
        )
    }
}
