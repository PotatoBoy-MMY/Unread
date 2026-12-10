//
//  GoogleTranslationProvider.swift
//  PaperReaderCore
//
//  作用：通过谷歌翻译公开接口执行免密钥的轻量划词与分块翻译。
//  运行：由 DefaultTranslationProvider 或 GooglePerBlockDocumentTranslationEngine 调用。
//  输入：TranslationRequest（源文本、可选源语言及目标语言）。
//  输出：TranslationResult（归一化译文及检测到的源语言）。
//  注意事项：国内网络直连可能受限或触发 429 限流，此时建议切换至微软翻译或 LLM。
//

import Foundation

public final class GoogleTranslationProvider: TranslationProvider, @unchecked Sendable {
    private let urlSession: URLSession

    public init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
    }

    public func translate(request: TranslationRequest) async throws -> TranslationResult {
        let sourceText = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty else {
            throw AppError.validation("选中文本为空。")
        }

        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: googleLanguageCode(request.sourceLanguage ?? "auto")),
            URLQueryItem(name: "tl", value: googleLanguageCode(request.targetLanguage)),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: String(sourceText.prefix(5_000)))
        ]

        guard let url = components?.url else {
            throw AppError.validation("无效的 Google 翻译请求。")
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await urlSession.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.llm("Invalid Google Translate response.")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw AppError.llm("Google Translate returned HTTP \(httpResponse.statusCode).")
        }

        let parsed = try parseGoogleResponse(data)
        return TranslationResult(
            sourceText: sourceText,
            sourceLanguage: parsed.sourceLanguage,
            targetLanguage: request.targetLanguage,
            translatedText: parsed.translatedText,
            glossary: [],
            pageRange: request.pageRange,
            rawModel: "google-translate"
        )
    }

    private func parseGoogleResponse(_ data: Data) throws -> GoogleTranslationPayload {
        let json = try JSONSerialization.jsonObject(with: data)
        guard let root = json as? [Any],
              let sentenceGroups = root.first as? [Any] else {
            throw AppError.llm("Google Translate response format changed.")
        }

        let translatedSegments = sentenceGroups.compactMap { item -> String? in
            guard let segment = item as? [Any], let text = segment.first as? String else {
                return nil
            }
            return text
        }
        let sourceLanguage = root.count > 2 ? root[2] as? String : nil
        let trimmed = TranslationTextNormalizer.normalize(translatedSegments.joined(separator: " "))
        guard !trimmed.isEmpty else {
            throw AppError.llm("Google Translate returned an empty translation.")
        }

        return GoogleTranslationPayload(
            translatedText: trimmed,
            sourceLanguage: sourceLanguage
        )
    }

    private func googleLanguageCode(_ language: String) -> String {
        switch language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "zh-hans", "zh_cn", "zh-cn", "chinese", "中文", "简体中文":
            return "zh-CN"
        case "zh-hant", "zh_tw", "zh-tw", "繁體中文", "繁体中文":
            return "zh-TW"
        case "en", "english", "英文":
            return "en"
        case "ja", "jp", "japanese", "日文", "日语":
            return "ja"
        case "ko", "korean", "韩文", "韩语":
            return "ko"
        case "auto", "":
            return "auto"
        default:
            return language
        }
    }
}

private struct GoogleTranslationPayload {
    let translatedText: String
    let sourceLanguage: String?
}
