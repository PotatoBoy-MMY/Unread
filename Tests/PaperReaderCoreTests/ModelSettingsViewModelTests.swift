//
//  ModelSettingsViewModelTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 ModelSettingsViewModel 加载档案、弹窗表单生命周期、按 ID 直接删除与默认顺位、无密钥本地端点与密钥状态显示的逻辑。
//  运行：安装完整 Xcode 后通过 `swift test --filter ModelSettingsViewModelTests` 运行。
//  输入：内存档案仓储与模拟 Keychain 服务。
//  输出：验证 ViewModel 状态绑定正确更新。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

@MainActor
final class ModelSettingsViewModelTests: XCTestCase {
    func testLoadShowsLocalProfilesAndKeyStatus() async throws {
        let now = Date()
        let keychain = SettingsModelKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.service, account: "model-profile-local-1")
        let repository = SettingsModelProfileRepository(profiles: [
            ModelProfile(
                id: "local-1",
                displayName: "DeepSeek · deepseek-chat",
                providerKind: .deepSeek,
                baseURL: nil,
                modelName: "deepseek-chat",
                apiKeyRef: "model-profile-local-1",
                temperature: 0.2,
                maxTokens: 1200,
                contextWindowTokens: 64_000,
                isDefault: true,
                allowsThinking: true,
                isEnabledInChat: true,
                createdAt: now,
                updatedAt: now
            )
        ])
        let viewModel = makeViewModel(repository: repository, keychain: keychain)

        await viewModel.load()

        XCTAssertEqual(viewModel.profiles.map(\.id), ["local-1"])
        XCTAssertEqual(viewModel.configuredProfileCountText, "已配置 1 个本地模型")
        XCTAssertEqual(viewModel.keyStatusText(for: repository.profiles[0]), "API 密钥已保存")
        XCTAssertEqual(viewModel.providerKind, .openAI)
        XCTAssertEqual(viewModel.baseURL, LLMProviderKind.openAI.defaultBaseURL)
        XCTAssertFalse(viewModel.isEditorPresented)
    }

    func testStartNewProfileModalValidationAndSaveClosesEditor() async throws {
        let repository = SettingsModelProfileRepository()
        let keychain = SettingsModelKeychainService()
        let viewModel = makeViewModel(repository: repository, keychain: keychain)
        await viewModel.load()
        XCTAssertFalse(viewModel.isEditorPresented)

        viewModel.startNewProfile()
        XCTAssertTrue(viewModel.isEditorPresented)
        XCTAssertFalse(viewModel.isEditingExistingProfile)

        await viewModel.save()
        XCTAssertNotNil(viewModel.errorMessage)
        XCTAssertTrue(viewModel.isEditorPresented)

        viewModel.providerKind = .openAI
        viewModel.modelName = "gpt-4.1-mini"
        viewModel.apiKey = "sk-modal-test"
        await viewModel.save()

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertFalse(viewModel.isEditorPresented)
        XCTAssertEqual(repository.profiles.count, 1)
    }

    func testDeleteProfileDirectlyByIDPromotesRemainingProfileToDefault() async throws {
        let now = Date()
        let repository = SettingsModelProfileRepository(profiles: [
            ModelProfile(
                id: "default-1",
                displayName: "DeepSeek · deepseek-v4-flash",
                providerKind: .deepSeek,
                baseURL: nil,
                modelName: "deepseek-v4-flash",
                apiKeyRef: "model-profile-default-1",
                temperature: 0.2,
                maxTokens: nil,
                isDefault: true,
                isEnabledInChat: true,
                createdAt: now,
                updatedAt: now
            ),
            ModelProfile(
                id: "backup-2",
                displayName: "DeepSeek · deepseek-v4-pro",
                providerKind: .deepSeek,
                baseURL: nil,
                modelName: "deepseek-v4-pro",
                apiKeyRef: "model-profile-backup-2",
                temperature: 0.2,
                maxTokens: nil,
                isDefault: false,
                isEnabledInChat: true,
                createdAt: now,
                updatedAt: now
            )
        ])
        let keychain = SettingsModelKeychainService()
        try keychain.saveSecret("secret-1", service: KeychainConstants.service, account: "model-profile-default-1")
        try keychain.saveSecret("secret-2", service: KeychainConstants.service, account: "model-profile-backup-2")

        let viewModel = makeViewModel(repository: repository, keychain: keychain)
        await viewModel.load()
        XCTAssertFalse(viewModel.isEditorPresented)

        await viewModel.deleteProfile(id: "default-1")

        XCTAssertEqual(repository.profiles.map(\.id), ["backup-2"])
        XCTAssertEqual(repository.profiles.first?.isDefault, true)
        XCTAssertNil(try keychain.readSecret(service: KeychainConstants.service, account: "model-profile-default-1"))
        XCTAssertEqual(viewModel.profiles.map(\.id), ["backup-2"])
        XCTAssertEqual(viewModel.profiles.first?.isDefault, true)
        XCTAssertEqual(viewModel.statusMessage, "本地模型配置已删除。")
        XCTAssertFalse(viewModel.isEditorPresented)
    }

    func testSaveNewLocalProfilePersistsAPIKeyAndReloadsProfiles() async throws {
        let repository = SettingsModelProfileRepository()
        let keychain = SettingsModelKeychainService()
        let viewModel = makeViewModel(repository: repository, keychain: keychain)
        await viewModel.load()

        viewModel.providerKind = .qwen
        viewModel.baseURL = " https://dashscope.aliyuncs.com/compatible-mode/v1 "
        viewModel.modelName = " qwen-plus "
        viewModel.apiKey = " sk-local "
        viewModel.contextWindowTokensText = "64000"

        await viewModel.save()

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(viewModel.statusMessage, "本地模型配置已保存。")
        XCTAssertEqual(repository.profiles.count, 1)
        let saved = try XCTUnwrap(repository.profiles.first)
        XCTAssertEqual(saved.providerKind, .qwen)
        XCTAssertEqual(saved.baseURL, "https://dashscope.aliyuncs.com/compatible-mode/v1")
        XCTAssertEqual(saved.modelName, "qwen-plus")
        XCTAssertEqual(saved.contextWindowTokens, 64_000)
        XCTAssertEqual(saved.temperature, 0.2)
        XCTAssertNil(saved.maxTokens)
        XCTAssertTrue(saved.allowsThinking)
        XCTAssertTrue(saved.isEnabledInChat)
        XCTAssertEqual(saved.access, .granted)
        XCTAssertEqual(try keychain.readSecret(service: KeychainConstants.service, account: "model-profile-\(saved.id)"), "sk-local")
        XCTAssertEqual(viewModel.profiles.map(\.id), [saved.id])
        XCTAssertTrue(viewModel.apiKey.isEmpty)
    }

    func testEditingProfileKeepsExistingAPIKeyWhenFieldIsBlank() async throws {
        let now = Date()
        let repository = SettingsModelProfileRepository(profiles: [
            ModelProfile(
                id: "profile-1",
                displayName: "OpenAI · gpt-4.1-mini",
                providerKind: .openAI,
                baseURL: nil,
                modelName: "gpt-4.1-mini",
                apiKeyRef: "model-profile-profile-1",
                temperature: 0.2,
                maxTokens: 1200,
                contextWindowTokens: 32_000,
                isDefault: true,
                createdAt: now,
                updatedAt: now
            )
        ])
        let keychain = SettingsModelKeychainService()
        try keychain.saveSecret("old-secret", service: KeychainConstants.service, account: "model-profile-profile-1")
        let viewModel = makeViewModel(repository: repository, keychain: keychain)
        await viewModel.load()

        viewModel.edit(profileID: "profile-1")
        viewModel.modelName = "gpt-4.1"
        viewModel.apiKey = ""
        viewModel.contextWindowTokensText = "128000"

        await viewModel.save()

        let saved = try XCTUnwrap(repository.profiles.first)
        XCTAssertEqual(saved.id, "profile-1")
        XCTAssertEqual(saved.modelName, "gpt-4.1")
        XCTAssertEqual(saved.contextWindowTokens, 128_000)
        XCTAssertEqual(saved.apiKeyRef, "model-profile-profile-1")
        XCTAssertEqual(try keychain.readSecret(service: KeychainConstants.service, account: "model-profile-profile-1"), "old-secret")
    }

    func testDeleteSelectedProfileRemovesProfileAndStoredAPIKey() async throws {
        let now = Date()
        let repository = SettingsModelProfileRepository(profiles: [
            ModelProfile(
                id: "profile-1",
                displayName: "OpenAI · gpt-4.1-mini",
                providerKind: .openAI,
                baseURL: nil,
                modelName: "gpt-4.1-mini",
                apiKeyRef: "model-profile-profile-1",
                temperature: 0.2,
                maxTokens: 1200,
                isDefault: true,
                createdAt: now,
                updatedAt: now
            )
        ])
        let keychain = SettingsModelKeychainService()
        try keychain.saveSecret("secret", service: KeychainConstants.service, account: "model-profile-profile-1")
        let viewModel = makeViewModel(repository: repository, keychain: keychain)
        await viewModel.load()

        viewModel.edit(profileID: "profile-1")
        await viewModel.deleteSelectedProfile()

        XCTAssertTrue(repository.profiles.isEmpty)
        XCTAssertNil(try keychain.readSecret(service: KeychainConstants.service, account: "model-profile-profile-1"))
        XCTAssertNil(viewModel.selectedProfileID)
        XCTAssertEqual(viewModel.statusMessage, "本地模型配置已删除。")
    }

    func testAPIKeyPasteSanitizerAndApplyPastedAPIKey() async throws {
        XCTAssertEqual(APIKeyPasteSanitizer.sanitizePastedText("  sk-proj-abc\r\ndef  \n"), "sk-proj-abcdef")
        XCTAssertNil(APIKeyPasteSanitizer.sanitizePastedText("   \n\t\r "))
        XCTAssertEqual(APIKeyPasteSanitizer.sanitizeInline("sk-123\r\n456\n789"), "sk-123456789")

        let repository = SettingsModelProfileRepository()
        let keychain = SettingsModelKeychainService()
        let viewModel = makeViewModel(repository: repository, keychain: keychain)
        await viewModel.load()

        viewModel.startNewProfile()
        viewModel.errorMessage = "请先填写 API 密钥后再拉取模型列表。"

        XCTAssertTrue(viewModel.applyPastedAPIKey("  sk-test-key\n123  "))
        XCTAssertEqual(viewModel.apiKey, "sk-test-key123")
        XCTAssertNil(viewModel.errorMessage)

        XCTAssertFalse(viewModel.applyPastedAPIKey("  \n\t "))
        XCTAssertEqual(viewModel.apiKey, "sk-test-key123")
    }

    func testSavingTwoModelsSequentiallyDisplaysAndStoresBoth() async throws {
        let repository = SettingsModelProfileRepository()
        let keychain = SettingsModelKeychainService()
        let viewModel = makeViewModel(repository: repository, keychain: keychain)
        await viewModel.load()

        viewModel.startNewProfile()
        viewModel.providerKind = .openAI
        viewModel.modelName = "gpt-5.4"
        viewModel.apiKey = "sk-first"
        await viewModel.save()

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNil(viewModel.selectedProfileID)
        XCTAssertEqual(viewModel.profiles.count, 1)

        viewModel.providerKind = .anthropic
        viewModel.modelName = "claude-sonnet-4-6"
        viewModel.apiKey = "sk-second"
        await viewModel.save()

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(repository.profiles.count, 2)
        XCTAssertEqual(viewModel.profiles.count, 2)
        XCTAssertEqual(Set(viewModel.profiles.map(\.modelName)), ["gpt-5.4", "claude-sonnet-4-6"])
        XCTAssertTrue(viewModel.profiles.allSatisfy { $0.temperature == 0.2 && $0.maxTokens == nil && $0.allowsThinking && $0.isEnabledInChat })
    }

    private func makeViewModel(
        repository: SettingsModelProfileRepository,
        keychain: SettingsModelKeychainService
    ) -> ModelSettingsViewModel {
        ModelSettingsViewModel(
            loadModelProfilesUseCase: LoadModelProfilesUseCase(repository: repository, keychainService: keychain),
            saveModelProfileUseCase: SaveModelProfileUseCase(repository: repository, keychainService: keychain),
            deleteModelProfileUseCase: DeleteModelProfileUseCase(repository: repository, keychainService: keychain)
        )
    }
}

private final class SettingsModelProfileRepository: ModelProfileRepository, @unchecked Sendable {
    var profiles: [ModelProfile]

    init(profiles: [ModelProfile] = []) {
        self.profiles = profiles
    }

    func list() async throws -> [ModelProfile] {
        profiles
    }

    func find(id: String) async throws -> ModelProfile? {
        profiles.first { $0.id == id }
    }

    func defaultProfile() async throws -> ModelProfile? {
        profiles.first(where: \.isDefault) ?? profiles.first
    }

    func chatEnabledProfiles() async throws -> [ModelProfile] {
        profiles
    }

    func upsert(_ profile: ModelProfile) async throws {
        profiles.removeAll { $0.id == profile.id }
        if profile.isDefault {
            profiles = profiles.map { existing in
                var updated = existing
                updated.isDefault = false
                return updated
            }
        }
        profiles.append(profile)
    }

    func delete(id: String) async throws {
        profiles.removeAll { $0.id == id }
    }
}

private final class SettingsModelKeychainService: KeychainService, @unchecked Sendable {
    private var secrets: [String: String] = [:]

    func saveSecret(_ secret: String, service: String, account: String) throws {
        secrets[key(service: service, account: account)] = secret
    }

    func readSecret(service: String, account: String) throws -> String? {
        secrets[key(service: service, account: account)]
    }

    func deleteSecret(service: String, account: String) throws {
        secrets.removeValue(forKey: key(service: service, account: account))
    }

    private func key(service: String, account: String) -> String {
        "\(service):\(account)"
    }
}

#endif
