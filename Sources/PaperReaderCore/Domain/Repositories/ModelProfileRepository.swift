import Foundation

public protocol ModelProfileRepository: Sendable {
    func list() async throws -> [ModelProfile]
    func find(id: String) async throws -> ModelProfile?
    func defaultProfile() async throws -> ModelProfile?
    func chatEnabledProfiles() async throws -> [ModelProfile]
    /// 保存默认档案时，在同一事务内取消其他档案的默认标记。
    func upsert(_ profile: ModelProfile) async throws
    func delete(id: String) async throws
}
