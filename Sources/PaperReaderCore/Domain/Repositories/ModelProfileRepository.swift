import Foundation

public protocol ModelProfileRepository: Sendable {
    func list() async throws -> [ModelProfile]
    func find(id: String) async throws -> ModelProfile?
    func defaultProfile() async throws -> ModelProfile?
    func chatEnabledProfiles() async throws -> [ModelProfile]
    func upsert(_ profile: ModelProfile) async throws
    func delete(id: String) async throws
}
