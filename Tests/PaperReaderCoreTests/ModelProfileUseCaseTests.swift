//
//  ModelProfileUseCaseTests.swift
//  PaperReaderCoreTests
//
//  作用：验证模型档案增删查改、默认选中与本地多协议支持用例的正确性。
//  运行：安装完整 Xcode 后通过 `swift test --filter ModelProfileUseCaseTests` 运行。
//  输入：内存 Stub 仓储与 Keychain 服务。
//  输出：断言多服务商扩展及参数校验行为符合预期。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ModelProfileUseCaseTests: XCTestCase {
    func testMiMoIsLocallyConfigurable() {
        XCTAssertTrue(LLMProviderKind.allCases.contains(.mimo))
        XCTAssertTrue(LLMProviderKind.localAPIConfigurableCases.contains(.mimo))
    }

    func testSaveModelProfileAllowsMultipleChatModelsAndForcesFixedDefaults() async throws {
        let now = Date()
        let profiles = (1...4).map { index in
            ModelProfile(
                id: "profile-\(index)",
                displayName: "OpenAI · model-\(index)",
                providerKind: .openAI,
                baseURL: nil,
                modelName: "model-\(index)",
                apiKeyRef: "key-\(index)",
                temperature: 0.2,
                maxTokens: nil,
                isDefault: index == 1,
                allowsThinking: true,
                isEnabledInChat: true,
                createdAt: now,
                updatedAt: now
            )
        }
        let repository = UseCaseModelProfileRepository(profiles: profiles)
        let keychain = UseCaseModelKeychainService()
        let useCase = SaveModelProfileUseCase(repository: repository, keychainService: keychain)

        let added = try await useCase.execute(
            existingID: nil,
            providerKind: .anthropic,
            baseURL: nil,
            modelName: "claude-test",
            apiKey: "secret",
            allowsThinking: false,
            isEnabledInChat: false,
            temperature: 1.4,
            maxTokens: 2048
        )

        XCTAssertEqual(added.temperature, 0.2)
        XCTAssertNil(added.maxTokens)
        XCTAssertTrue(added.allowsThinking)
        XCTAssertTrue(added.isEnabledInChat)
        let allChatProfiles = try await repository.chatEnabledProfiles()
        XCTAssertEqual(allChatProfiles.count, 5)
    }

    func testSaveModelProfileDerivesDisplayNameAndStoresAPIKey() async throws {
        let repository = UseCaseModelProfileRepository(profiles: [])
        let keychain = UseCaseModelKeychainService()
        let useCase = SaveModelProfileUseCase(repository: repository, keychainService: keychain)

        let profile = try await useCase.execute(
            existingID: nil,
            providerKind: .deepSeek,
            baseURL: "",
            modelName: "deepseek-chat",
            apiKey: "secret",
            contextWindowTokens: 48_000,
            allowsThinking: true,
            isEnabledInChat: true
        )

        XCTAssertEqual(profile.displayName, "DeepSeek · deepseek-chat")
        XCTAssertEqual(profile.effectiveBaseURL, "https://api.deepseek.com")
        XCTAssertEqual(profile.contextWindowTokens, 48_000)
        XCTAssertEqual(profile.effectiveContextWindowTokens, 48_000)
        XCTAssertTrue(profile.allowsThinking)
        XCTAssertTrue(profile.isEnabledInChat)
        XCTAssertEqual(try keychain.readSecret(service: KeychainConstants.service, account: "model-profile-\(profile.id)"), "secret")
    }

    func testSaveModelProfileRejectsContextWindowBelowMinimum() async throws {
        let repository = UseCaseModelProfileRepository(profiles: [])
        let keychain = UseCaseModelKeychainService()
        let useCase = SaveModelProfileUseCase(repository: repository, keychainService: keychain)

        do {
            _ = try await useCase.execute(
                existingID: nil,
                providerKind: .openAI,
                baseURL: nil,
                modelName: "gpt-5",
                apiKey: "secret",
                contextWindowTokens: ModelProfile.minimumContextWindowTokens - 1,
                allowsThinking: false,
                isEnabledInChat: true
            )
            XCTFail("Expected minimum context-window validation.")
        } catch AppError.validation(let message) {
            XCTAssertTrue(message.contains("不能小于"))
        }
    }

    func testSaveModelProfileRejectsContextWindowAboveProviderMaximum() async throws {
        let repository = UseCaseModelProfileRepository(profiles: [])
        let keychain = UseCaseModelKeychainService()
        let useCase = SaveModelProfileUseCase(repository: repository, keychainService: keychain)
        let maximum = LLMProviderKind.deepSeek.maximumContextWindowTokens(modelName: "deepseek-chat")

        do {
            _ = try await useCase.execute(
                existingID: nil,
                providerKind: .deepSeek,
                baseURL: nil,
                modelName: "deepseek-chat",
                apiKey: "secret",
                contextWindowTokens: maximum + 1,
                allowsThinking: false,
                isEnabledInChat: true
            )
            XCTFail("Expected maximum context-window validation.")
        } catch AppError.validation(let message) {
            XCTAssertTrue(message.contains("不能大于 \(maximum)"))
        }
    }

    func testEffectiveContextWindowClampsOversizedStoredValue() {
        let profile = ModelProfile(
            id: "profile",
            displayName: "DeepSeek · deepseek-chat",
            providerKind: .deepSeek,
            baseURL: nil,
            modelName: "deepseek-chat",
            apiKeyRef: "key",
            temperature: 0.2,
            maxTokens: 1200,
            contextWindowTokens: Int.max,
            isDefault: true,
            allowsThinking: false,
            isEnabledInChat: true,
            createdAt: Date(),
            updatedAt: Date()
        )

        XCTAssertEqual(profile.effectiveContextWindowTokens, 256_000)
    }

    func testContextBudgetDefaultClampsOversizedStoredContextWindow() {
        let profile = ModelProfile(
            id: "profile",
            displayName: "Gemini · test",
            providerKind: .gemini,
            baseURL: nil,
            modelName: "gemini-test",
            apiKeyRef: "key",
            temperature: 0.2,
            maxTokens: 1200,
            contextWindowTokens: Int.max,
            isDefault: true,
            allowsThinking: false,
            isEnabledInChat: true,
            createdAt: Date(),
            updatedAt: Date()
        )

        let budget = ContextBudget.default(modelProfile: profile, userMessage: "hello")

        XCTAssertEqual(budget.contextWindowTokens, ModelProfile.maximumContextWindowTokens)
        XCTAssertLessThanOrEqual(budget.inputTokenBudget, ModelProfile.maximumContextWindowTokens)
        XCTAssertLessThanOrEqual(
            budget.tokenLimit(for: .retrievedPaperChunk),
            ModelProfile.maximumContextWindowTokens
        )
    }

    func testContextBudgetFavorsToolResultsOverAutomaticRetrievalPrefetch() {
        let budget = ContextBudget.default(modelProfile: nil, userMessage: "Explain the method.")

        XCTAssertLessThanOrEqual(budget.tokenLimit(for: .retrievedPaperChunk), 1_200)
        XCTAssertGreaterThan(budget.tokenLimit(for: .toolResult), budget.tokenLimit(for: .retrievedPaperChunk))
        XCTAssertGreaterThanOrEqual(budget.tokenLimit(for: .currentSelection), 256)
        XCTAssertGreaterThanOrEqual(budget.tokenLimit(for: .currentPageNearbyText), 128)
    }

    func testContextBudgetDoesNotUseModelMaxTokensAsChatOutputCap() {
        let profile = ModelProfile(
            id: "profile",
            displayName: "OpenAI · gpt-test",
            providerKind: .openAI,
            baseURL: nil,
            modelName: "gpt-test",
            apiKeyRef: "stored-key",
            temperature: 0.2,
            maxTokens: 512,
            contextWindowTokens: 32_000,
            isDefault: true,
            allowsThinking: false,
            isEnabledInChat: true,
            createdAt: Date(),
            updatedAt: Date()
        )

        let budget = ContextBudget.default(modelProfile: profile, userMessage: "Explain the method.")

        XCTAssertEqual(budget.reservedResponseTokens, 2_048)
    }

    func testAPIKeyExistsChecksKeychainItemWithoutReadingSecretData() throws {
        let profile = ModelProfile(
            id: "profile",
            displayName: "OpenAI · gpt-test",
            providerKind: .openAI,
            baseURL: nil,
            modelName: "gpt-test",
            apiKeyRef: "stored-key",
            temperature: 0.2,
            maxTokens: 1200,
            isDefault: true,
            allowsThinking: false,
            isEnabledInChat: true,
            createdAt: Date(),
            updatedAt: Date()
        )
        let repository = UseCaseModelProfileRepository(profiles: [profile])
        let keychain = UseCaseModelKeychainService()
        let useCase = LoadModelProfilesUseCase(repository: repository, keychainService: keychain)

        try keychain.saveSecret("secret", service: KeychainConstants.service, account: "stored-key")

        XCTAssertTrue(useCase.apiKeyExists(for: profile))
        XCTAssertEqual(keychain.secretExistsCallCount, 1)
        XCTAssertEqual(keychain.readSecretCallCount, 0)
    }
}

private final class UseCaseModelProfileRepository: ModelProfileRepository, @unchecked Sendable {
    var profiles: [ModelProfile]

    init(profiles: [ModelProfile]) {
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
        profiles.append(profile)
    }

    func delete(id: String) async throws {
        profiles.removeAll { $0.id == id }
    }
}

private final class UseCaseModelKeychainService: KeychainService, @unchecked Sendable {
    private var secrets: [String: String] = [:]
    private(set) var readSecretCallCount = 0
    private(set) var secretExistsCallCount = 0

    func saveSecret(_ secret: String, service: String, account: String) throws {
        secrets["\(service):\(account)"] = secret
    }

    func secretExists(service: String, account: String) throws -> Bool {
        secretExistsCallCount += 1
        return secrets.keys.contains("\(service):\(account)")
    }

    func readSecret(service: String, account: String) throws -> String? {
        readSecretCallCount += 1
        return secrets["\(service):\(account)"]
    }

    func deleteSecret(service: String, account: String) throws {
        secrets.removeValue(forKey: "\(service):\(account)")
    }
}
#endif
