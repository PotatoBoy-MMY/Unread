import Foundation

struct DecodedTranslationPayload: Equatable {
    let sourceLanguage: String?
    let targetLanguage: String
    let translatedText: String
    let glossary: [TranslationGlossaryItem]
}

enum TranslationPayloadDecoder {
    private static let schemaVersion = "paper-reader.translation.v1"
    private static let task = "translate_selection"

    static func decode(content: String, fallbackTargetLanguage: String) throws -> DecodedTranslationPayload {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AppError.llm("Translation response was empty.")
        }

        if let jsonText = extractJSONObject(from: trimmed) {
            do {
                return try decodeJSONPayload(jsonText, fallbackTargetLanguage: fallbackTargetLanguage)
            } catch {
                if isJSONObjectOnly(trimmed) {
                    throw error
                }
            }
        }

        let translatedText = cleanPlainTextFallback(trimmed)
        guard !translatedText.isEmpty else {
            throw AppError.llm("Translation response was empty.")
        }
        return DecodedTranslationPayload(
            sourceLanguage: nil,
            targetLanguage: fallbackTargetLanguage,
            translatedText: translatedText,
            glossary: []
        )
    }

    private static func decodeJSONPayload(
        _ jsonText: String,
        fallbackTargetLanguage: String
    ) throws -> DecodedTranslationPayload {
        guard let data = jsonText.data(using: .utf8) else {
            throw AppError.llm("Translation response is not UTF-8.")
        }

        do {
            let payload = try JSONDecoder().decode(LooseTranslationPayload.self, from: data)
            if let payloadSchemaVersion = payload.schemaVersion, payloadSchemaVersion != schemaVersion {
                throw AppError.llm("Unexpected translation schema version.")
            }
            if let payloadTask = payload.task, payloadTask != task {
                throw AppError.llm("Unexpected translation task.")
            }

            let translatedText = payload.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !translatedText.isEmpty else {
                throw AppError.llm("Translation response was empty.")
            }
            return DecodedTranslationPayload(
                sourceLanguage: payload.sourceLanguage?.emptyAsNil,
                targetLanguage: payload.targetLanguage.emptyAsNil ?? fallbackTargetLanguage,
                translatedText: translatedText,
                glossary: payload.glossary
            )
        } catch let error as AppError {
            throw error
        } catch {
            throw AppError.llm("Translation response did not match the required JSON contract.")
        }
    }

    private static func extractJSONObject(from text: String) -> String? {
        if let codeBlockRange = text.range(of: "```json\\s*\\n", options: .regularExpression) {
            let afterBlock = text[codeBlockRange.upperBound...]
            if let endRange = afterBlock.range(of: "\n```") {
                return String(afterBlock[..<endRange.lowerBound])
            }
        }
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start <= end else {
            return nil
        }
        return String(text[start...end])
    }

    private static func isJSONObjectOnly(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("{") && trimmed.hasSuffix("}")
    }

    private static func cleanPlainTextFallback(_ text: String) -> String {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            cleaned = cleaned
                .replacingOccurrences(of: "^```(?:text|plain)?\\s*", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\s*```$", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let labels = ["译文：", "翻译：", "Translation:", "Translated text:"]
        for label in labels where cleaned.localizedCaseInsensitiveContains(label) {
            if let range = cleaned.range(of: label, options: [.caseInsensitive, .anchored]) {
                cleaned = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return cleaned
    }
}

private struct LooseTranslationPayload: Decodable {
    let schemaVersion: String?
    let task: String?
    let sourceLanguage: String?
    let targetLanguage: String
    let translation: String
    let glossary: [TranslationGlossaryItem]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case task
        case sourceLanguage
        case targetLanguage
        case translation
        case translatedText
        case text
        case result
        case glossary
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(String.self, forKey: .schemaVersion)
        task = try container.decodeIfPresent(String.self, forKey: .task)
        sourceLanguage = try container.decodeIfPresent(String.self, forKey: .sourceLanguage)
        targetLanguage = try container.decodeIfPresent(String.self, forKey: .targetLanguage) ?? ""
        translation = try Self.firstString(in: container, keys: [.translation, .translatedText, .text, .result]) ?? ""
        glossary = (try? container.decodeIfPresent([TranslationGlossaryItem].self, forKey: .glossary)) ?? []
    }

    private static func firstString(
        in container: KeyedDecodingContainer<CodingKeys>,
        keys: [CodingKeys]
    ) throws -> String? {
        for key in keys {
            if let value = try container.decodeIfPresent(String.self, forKey: key) {
                return value
            }
        }
        return nil
    }
}

private extension String {
    var emptyAsNil: String? {
        isEmpty ? nil : self
    }
}
