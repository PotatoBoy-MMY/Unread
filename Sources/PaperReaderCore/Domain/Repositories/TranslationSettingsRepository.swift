import Foundation

public protocol TranslationSettingsRepository: Sendable {
    func load() async throws -> TranslationSettings
    func save(_ settings: TranslationSettings) async throws
}
