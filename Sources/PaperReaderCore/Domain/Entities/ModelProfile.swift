//
//  ModelProfile.swift
//  PaperReaderCore
//
//  作用：定义本地 LLM 服务商枚举、API 协议选择、模型配置档案实体与上下文窗口策略。
//  运行：被设置页、模型用例、上下文预算及 LLMGateway/Provider 工厂共同依赖。
//  输入：由 SQLiteModelProfileRepository 解码或由用户在设置界面输入构造。
//  输出：提供模型连接参数、上下文容量上限及是否需要 API Key 等领域规则判断。
//  注意事项：LLMProviderKind 的 Codable 解码必须拒绝未知字符串；本地地址或 localOpenAI 允许空密钥。
//

import Foundation

public enum LLMProviderKind: String, CaseIterable, Sendable {
    case openAI
    case anthropic
    case deepSeek
    case gemini
    case qwen
    case glm
    case kimi
    case mimo
    case miniMax
    case localOpenAI

    public var displayName: String {
        switch self {
        case .openAI:
            return "OpenAI"
        case .anthropic:
            return "Anthropic"
        case .deepSeek:
            return "DeepSeek"
        case .gemini:
            return "Gemini"
        case .qwen:
            return "Qwen"
        case .glm:
            return "GLM"
        case .kimi:
            return "Kimi"
        case .mimo:
            return "MiMo"
        case .miniMax:
            return "MiniMax"
        case .localOpenAI:
            return "本地 / OpenAI 兼容"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAI:
            return "https://api.openai.com/v1"
        case .anthropic:
            return "https://api.anthropic.com"
        case .deepSeek:
            return "https://api.deepseek.com"
        case .gemini:
            return "https://generativelanguage.googleapis.com/v1beta"
        case .qwen:
            return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .glm:
            return "https://open.bigmodel.cn/api/paas/v4"
        case .kimi:
            return "https://api.moonshot.cn/v1"
        case .mimo:
            return "https://api.xiaomimimo.com/v1"
        case .miniMax:
            return "https://api.minimaxi.com/v1"
        case .localOpenAI:
            return "http://127.0.0.1:11434/v1"
        }
    }

    public var modelPlaceholder: String {
        switch self {
        case .openAI:
            return "例如：gpt-4.1-mini"
        case .anthropic:
            return "例如：claude-3-5-sonnet-latest"
        case .deepSeek:
            return "例如：deepseek-chat 或 deepseek-reasoner"
        case .gemini:
            return "例如：gemini-3-flash-preview 或 gemini-2.5-flash"
        case .qwen:
            return "例如：qwen-plus 或 qwen3.6-plus"
        case .glm:
            return "例如：glm-5.1 或 glm-4.6"
        case .kimi:
            return "例如：kimi-k2-0711-preview"
        case .mimo:
            return "例如：mimo-v2.5 或 mimo-v2.5-pro"
        case .miniMax:
            return "例如：MiniMax-M2.7"
        case .localOpenAI:
            return "例如：qwen2.5:14b 或 llama3.3"
        }
    }

    public static var localAPIConfigurableCases: [LLMProviderKind] {
        allCases
    }

    public var supportsCustomAPIProtocol: Bool {
        self == .openAI || self == .localOpenAI
    }

    public static func isLocalHostURL(_ rawURL: String?) -> Bool {
        guard let trimmed = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let host = url.host?.lowercased() else {
            return false
        }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }
}

public enum LLMAPIProtocol: String, Codable, CaseIterable, Sendable {
    case providerDefault
    case openAIChatCompletions
    case openAIResponses

    public var displayName: String {
        switch self {
        case .providerDefault:
            return "服务商默认"
        case .openAIChatCompletions:
            return "Chat Completions (/chat/completions)"
        case .openAIResponses:
            return "OpenAI Responses (/responses)"
        }
    }
}

public enum ModelAccessStatus: String, Codable, Equatable, Sendable {
    case available
    case notInPlan
    case disabled
    case subscriptionInactive

    public var displayTitle: String {
        switch self {
        case .available:
            return "可用"
        case .notInPlan:
            return "未开通"
        case .disabled:
            return "停用"
        case .subscriptionInactive:
            return "套餐停用"
        }
    }
}

public struct ModelAccess: Codable, Equatable, Sendable {
    public let available: Bool
    public let status: ModelAccessStatus
    public let reason: String?

    public static let granted = ModelAccess(available: true, status: .available, reason: nil)

    public init(available: Bool, status: ModelAccessStatus, reason: String? = nil) {
        self.available = available
        self.status = status
        self.reason = reason
    }
}

extension LLMProviderKind: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        switch rawValue {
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
        case "localOpenAI", "local_openai", "ollama", "local":
            self = .localOpenAI
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown LLM provider kind: \(rawValue)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct ModelProfile: Identifiable, Equatable, Sendable {
    public static let maxChatEnabledProfiles = 20
    public static let minimumContextWindowTokens = 4_096
    public static let maximumContextWindowTokens = 1_000_000
    public static let defaultTemperature: Double = 0.2

    public let id: String
    public var displayName: String
    public var providerKind: LLMProviderKind
    public var baseURL: String?
    public var modelName: String
    public var apiKeyRef: String?
    public var temperature: Double?
    public var maxTokens: Int?
    public var contextWindowTokens: Int?
    public var isDefault: Bool
    public var allowsThinking: Bool
    public var isEnabledInChat: Bool
    public var supportsVision: Bool
    public var apiProtocol: LLMAPIProtocol
    public var access: ModelAccess
    public var createdAt: Date
    public var updatedAt: Date

    public var effectiveDisplayName: String {
        let trimmedModelName = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModelName.isEmpty else {
            return providerKind.displayName
        }
        return "\(providerKind.displayName) · \(trimmedModelName)"
    }

    public var effectiveBaseURL: String {
        baseURL?.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil ?? providerKind.defaultBaseURL
    }

    public var effectiveAPIProtocol: LLMAPIProtocol {
        if apiProtocol == .providerDefault {
            return providerKind == .localOpenAI ? .openAIChatCompletions : .providerDefault
        }
        return apiProtocol
    }

    public var requiresAPIKey: Bool {
        if providerKind == .localOpenAI {
            return false
        }
        return !LLMProviderKind.isLocalHostURL(effectiveBaseURL)
    }

    public var effectiveContextWindowTokens: Int {
        if let contextWindowTokens, contextWindowTokens >= Self.minimumContextWindowTokens {
            return min(contextWindowTokens, maximumAllowedContextWindowTokens)
        }
        return min(
            providerKind.conservativeContextWindowTokens(modelName: modelName),
            maximumAllowedContextWindowTokens
        )
    }

    public var maximumAllowedContextWindowTokens: Int {
        min(
            Self.maximumContextWindowTokens,
            providerKind.maximumContextWindowTokens(modelName: modelName)
        )
    }

    public init(
        id: String,
        displayName: String,
        providerKind: LLMProviderKind,
        baseURL: String?,
        modelName: String,
        apiKeyRef: String?,
        temperature: Double?,
        maxTokens: Int?,
        contextWindowTokens: Int? = nil,
        isDefault: Bool,
        allowsThinking: Bool = true,
        isEnabledInChat: Bool = true,
        supportsVision: Bool = false,
        apiProtocol: LLMAPIProtocol = .providerDefault,
        access: ModelAccess = .granted,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.displayName = displayName
        self.providerKind = providerKind
        self.baseURL = baseURL
        self.modelName = modelName
        self.apiKeyRef = apiKeyRef
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.contextWindowTokens = contextWindowTokens
        self.isDefault = isDefault
        self.allowsThinking = allowsThinking
        self.isEnabledInChat = isEnabledInChat
        self.supportsVision = supportsVision
        self.apiProtocol = apiProtocol
        self.access = access
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public extension LLMProviderKind {
    func conservativeContextWindowTokens(modelName: String) -> Int {
        let normalized = modelName.lowercased()
        switch self {
        case .anthropic, .gemini:
            return 64_000
        case .openAI:
            if normalized.contains("gpt-5") || normalized.contains("gpt-4.1") {
                return 64_000
            }
            return 32_000
        case .deepSeek, .qwen, .glm, .kimi, .mimo, .miniMax, .localOpenAI:
            return 32_000
        }
    }

    func maximumContextWindowTokens(modelName: String) -> Int {
        switch self {
        case .gemini, .openAI:
            return 1_000_000
        case .anthropic:
            return 200_000
        case .deepSeek, .qwen, .glm, .kimi, .mimo, .miniMax, .localOpenAI:
            return 256_000
        }
    }
}

private extension String {
    var emptyAsNil: String? {
        isEmpty ? nil : self
    }
}
