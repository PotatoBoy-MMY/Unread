//
//  Translation.swift
//  PaperReaderCore
//
//  作用：定义划词翻译与全文翻译配置、专业术语表条目及翻译请求/响应领域模型。
//  运行：由 TranslationSettingsRepository 持久化，并由各翻译 Provider、全文排版引擎与 UI 读取。
//  输入：翻译服务类型、目标语言、LLM 配置、术语表与扫描件 OCR 回退开关。
//  输出：可向后兼容反序列化的 TranslationSettings 及 TranslationRequest / TranslationResult。
//  注意事项：glossary 与 enableOCRFallback 在 init(from:) 中均采用 decodeIfPresent 回退，兼容历史 JSON。
//

import Foundation

public struct TranslationGlossaryEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var sourceTerm: String
    public var targetTerm: String

    public init(id: String = UUID().uuidString, sourceTerm: String, targetTerm: String) {
        self.id = id
        self.sourceTerm = sourceTerm
        self.targetTerm = targetTerm
    }
}

public enum TranslationServiceKind: String, Codable, CaseIterable, Sendable {
    case google
    case microsoft
    case llm

    public var displayName: String {
        switch self {
        case .google:
            return "谷歌翻译"
        case .microsoft:
            return "微软翻译"
        case .llm:
            return "LLM"
        }
    }

    public var alternate: TranslationServiceKind {
        switch self {
        case .google, .microsoft:
            return .llm
        case .llm:
            return .microsoft
        }
    }
}

public struct TranslationSettings: Equatable, Codable, Sendable {
    public var serviceKind: TranslationServiceKind
    public var targetLanguage: String
    public var microsoftEndpointURL: String?
    public var microsoftRegion: String?
    public var microsoftAPIKeyRef: String?
    public var llmProviderKind: LLMProviderKind
    public var llmAPIProtocol: LLMAPIProtocol
    public var llmBaseURL: String?
    public var llmModelName: String
    public var llmAPIKeyRef: String?
    public var llmTemperature: Double?
    public var llmMaxTokens: Int?
    public var glossary: [TranslationGlossaryEntry]
    public var enableOCRFallback: Bool

    public init(
        serviceKind: TranslationServiceKind = .google,
        targetLanguage: String = "zh-Hans",
        microsoftEndpointURL: String? = nil,
        microsoftRegion: String? = nil,
        microsoftAPIKeyRef: String? = nil,
        llmProviderKind: LLMProviderKind = .openAI,
        llmBaseURL: String? = nil,
        llmModelName: String = "",
        llmAPIKeyRef: String? = nil,
        llmTemperature: Double? = 0.2,
        llmMaxTokens: Int? = 1200,
        glossary: [TranslationGlossaryEntry] = [],
        enableOCRFallback: Bool = true,
        llmAPIProtocol: LLMAPIProtocol = .providerDefault
    ) {
        self.serviceKind = serviceKind
        self.targetLanguage = targetLanguage
        self.microsoftEndpointURL = microsoftEndpointURL
        self.microsoftRegion = microsoftRegion
        self.microsoftAPIKeyRef = microsoftAPIKeyRef
        self.llmProviderKind = llmProviderKind
        self.llmAPIProtocol = llmAPIProtocol
        self.llmBaseURL = llmBaseURL
        self.llmModelName = llmModelName
        self.llmAPIKeyRef = llmAPIKeyRef
        self.llmTemperature = llmTemperature
        self.llmMaxTokens = llmMaxTokens
        self.glossary = glossary
        self.enableOCRFallback = enableOCRFallback
    }

    public var resolvedLLMAPIProtocol: LLMAPIProtocol {
        if llmAPIProtocol == .providerDefault && llmProviderKind == .localOpenAI {
            return .openAIChatCompletions
        }
        return llmAPIProtocol
    }

    public static let `default` = TranslationSettings()
    public static let defaultMicrosoftEndpointURL = "https://api.cognitive.microsofttranslator.com"

    enum CodingKeys: String, CodingKey {
        case serviceKind
        case targetLanguage
        case microsoftEndpointURL
        case microsoftRegion
        case microsoftAPIKeyRef
        case llmProviderKind
        case llmAPIProtocol
        case llmBaseURL
        case llmModelName
        case llmAPIKeyRef
        case llmTemperature
        case llmMaxTokens
        case glossary
        case enableOCRFallback
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serviceKind = try container.decodeIfPresent(TranslationServiceKind.self, forKey: .serviceKind) ?? .google
        targetLanguage = try container.decodeIfPresent(String.self, forKey: .targetLanguage) ?? "zh-Hans"
        microsoftEndpointURL = try container.decodeIfPresent(String.self, forKey: .microsoftEndpointURL)
        microsoftRegion = try container.decodeIfPresent(String.self, forKey: .microsoftRegion)
        microsoftAPIKeyRef = try container.decodeIfPresent(String.self, forKey: .microsoftAPIKeyRef)
        do {
            llmProviderKind = try container.decodeIfPresent(LLMProviderKind.self, forKey: .llmProviderKind) ?? .openAI
        } catch {
            llmProviderKind = .openAI
        }
        do {
            llmAPIProtocol = try container.decodeIfPresent(LLMAPIProtocol.self, forKey: .llmAPIProtocol) ?? .providerDefault
        } catch {
            llmAPIProtocol = .providerDefault
        }
        llmBaseURL = try container.decodeIfPresent(String.self, forKey: .llmBaseURL)
        llmModelName = try container.decodeIfPresent(String.self, forKey: .llmModelName) ?? ""
        llmAPIKeyRef = try container.decodeIfPresent(String.self, forKey: .llmAPIKeyRef)
        llmTemperature = try container.decodeIfPresent(Double.self, forKey: .llmTemperature) ?? 0.2
        llmMaxTokens = try container.decodeIfPresent(Int.self, forKey: .llmMaxTokens) ?? 1200
        glossary = try container.decodeIfPresent([TranslationGlossaryEntry].self, forKey: .glossary) ?? []
        enableOCRFallback = try container.decodeIfPresent(Bool.self, forKey: .enableOCRFallback) ?? true
    }
}

public enum TranslationTextPolicy {
    public static let maxSourceWords = 1_000
    public static let overLimitMessage = "超出文字上限，重新选中"

    public static func sourceWordCount(in text: String) -> Int {
        text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .count
    }

    public static func isWithinSourceLimit(_ text: String) -> Bool {
        sourceWordCount(in: text) <= maxSourceWords
    }
}

public struct TranslationRequest: Equatable, Sendable {
    public let text: String
    public let sourceLanguage: String?
    public let targetLanguage: String
    public let serviceKindOverride: TranslationServiceKind?
    public let paperID: String?
    public let attachmentID: String?
    public let pageRange: ClosedRange<Int>?

    public init(
        text: String,
        sourceLanguage: String? = nil,
        targetLanguage: String,
        serviceKindOverride: TranslationServiceKind? = nil,
        paperID: String? = nil,
        attachmentID: String? = nil,
        pageRange: ClosedRange<Int>? = nil
    ) {
        self.text = text
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.serviceKindOverride = serviceKindOverride
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.pageRange = pageRange
    }
}

public struct TranslationGlossaryItem: Equatable, Codable, Sendable {
    public let source: String
    public let target: String
    public let note: String?

    public init(source: String, target: String, note: String? = nil) {
        self.source = source
        self.target = target
        self.note = note
    }
}

public struct TranslationResult: Equatable, Sendable {
    public let sourceText: String
    public let sourceLanguage: String?
    public let targetLanguage: String
    public let translatedText: String
    public let glossary: [TranslationGlossaryItem]
    public let pageRange: ClosedRange<Int>?
    public let rawModel: String?

    public init(
        sourceText: String,
        sourceLanguage: String?,
        targetLanguage: String,
        translatedText: String,
        glossary: [TranslationGlossaryItem] = [],
        pageRange: ClosedRange<Int>? = nil,
        rawModel: String? = nil
    ) {
        self.sourceText = sourceText
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.translatedText = translatedText
        self.glossary = glossary
        self.pageRange = pageRange
        self.rawModel = rawModel
    }
}
