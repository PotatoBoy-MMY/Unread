//
//  MicrosoftTranslationProvider.swift
//  PaperReaderCore
//
//  作用：提供微软翻译能力，同时支持「免密钥必应国内接口（cn.bing.com）」与「官方 Azure Translator API v3（可选密钥，VPN 内外通用）」。
//  运行：由 DefaultTranslationProvider、ProviderPerBlockDocumentTranslationEngine 或测试连接用例调用。
//  输入：TranslationRequest、可选 TranslationSettingsRepository 与 KeychainService。
//  输出：TranslationResult（归一化译文、检测到的源语言与元数据）。
//  注意事项：配置 Azure 密钥时直连官方 v3 API（支持国际与 Azure 中国区端点）；未配置密钥时走免密钥网页会话缓存接口。
//

import Foundation

public final class MicrosoftTranslationProvider: TranslationProvider, MicrosoftTranslationTestingService, @unchecked Sendable {
    private enum Policy {
        static let entryURLString = "https://cn.bing.com/translator"
        static let maxCharactersPerBingRequest = 900
        static let maxCharactersPerAzureRequest = 10_000
        static let requestTimeout: TimeInterval = 15
        static let defaultIID = "translator.5023"
        static let browserUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    }

    private let settingsRepository: TranslationSettingsRepository?
    private let keychainService: KeychainService?
    private let urlSession: URLSession
    private let sessionCache: BingSessionCache

    public init(
        settingsRepository: TranslationSettingsRepository? = nil,
        keychainService: KeychainService? = nil,
        urlSession: URLSession = .shared
    ) {
        self.settingsRepository = settingsRepository
        self.keychainService = keychainService
        self.urlSession = urlSession
        self.sessionCache = BingSessionCache(urlSession: urlSession)
    }

    public func translate(request: TranslationRequest) async throws -> TranslationResult {
        let settings = try? await settingsRepository?.load()
        let storedKey: String?
        if let settings,
           let keychainService,
           let apiKeyRef = settings.microsoftAPIKeyRef {
            storedKey = try keychainService.readSecret(
                service: KeychainConstants.translationService,
                account: apiKeyRef
            )?.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            storedKey = nil
        }

        return try await executeTranslation(
            request: request,
            endpointURL: settings?.microsoftEndpointURL,
            region: settings?.microsoftRegion,
            apiKey: storedKey
        )
    }

    public func testTranslation(
        text: String,
        targetLanguage: String,
        endpointURL: String?,
        region: String?,
        apiKey: String?
    ) async throws -> TranslationResult {
        try await executeTranslation(
            request: TranslationRequest(text: text, targetLanguage: targetLanguage),
            endpointURL: endpointURL,
            region: region,
            apiKey: apiKey
        )
    }

    private func executeTranslation(
        request: TranslationRequest,
        endpointURL: String?,
        region: String?,
        apiKey: String?
    ) async throws -> TranslationResult {
        let sourceText = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty else {
            throw AppError.validation("选中文本为空。")
        }

        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedKey.isEmpty {
            return try await translateWithAzureAPI(
                sourceText: sourceText,
                request: request,
                endpointURL: endpointURL,
                region: region,
                apiKey: trimmedKey
            )
        }

        return try await translateWithBingWeb(sourceText: sourceText, request: request)
    }

    // MARK: - Azure Translator v3 官方接口（配置密钥时启用，VPN 与直连均稳定）

    private func translateWithAzureAPI(
        sourceText: String,
        request: TranslationRequest,
        endpointURL: String?,
        region: String?,
        apiKey: String
    ) async throws -> TranslationResult {
        let targetCode = Self.bingTargetLanguageCode(request.targetLanguage)
        let sourceCode = Self.bingSourceLanguageCode(request.sourceLanguage)
        let endpoint = try Self.makeAzureTranslateURL(
            baseEndpoint: endpointURL,
            fromLanguage: sourceCode == "auto-detect" ? nil : sourceCode,
            toLanguage: targetCode
        )
        let chunks = Self.splitTextChunks(sourceText, maxCharacters: Policy.maxCharactersPerAzureRequest)
        let trimmedRegion = region?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var translatedChunks: [String] = []
        translatedChunks.reserveCapacity(chunks.count)
        var detectedSourceLanguage: String?

        for chunk in chunks {
            try Task.checkCancellation()
            var urlRequest = URLRequest(url: endpoint)
            urlRequest.httpMethod = "POST"
            urlRequest.timeoutInterval = Policy.requestTimeout
            urlRequest.setValue(apiKey, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
            if !trimmedRegion.isEmpty {
                urlRequest.setValue(trimmedRegion, forHTTPHeaderField: "Ocp-Apim-Subscription-Region")
            }
            urlRequest.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            urlRequest.setValue(UUID().uuidString, forHTTPHeaderField: "X-ClientTraceId")
            urlRequest.httpBody = try JSONSerialization.data(withJSONObject: [["Text": chunk]])

            let (data, response) = try await urlSession.data(for: urlRequest)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw AppError.llm("Azure 微软翻译响应格式无效。")
            }
            if httpResponse.statusCode == 429 {
                throw AppError.llm("Azure 微软翻译请求过于频繁或额度已用尽（HTTP 429），请稍后重试。")
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                let azureError = Self.parseAzureErrorMessage(from: data)
                if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
                    let detail = azureError.map { "：\($0)" } ?? ""
                    throw AppError.credential("Azure 微软翻译鉴权失败（HTTP \(httpResponse.statusCode)）\(detail)。请检查密钥与区域（Region），或清除密钥切回免密钥模式。")
                }
                let detail = azureError ?? "HTTP \(httpResponse.statusCode)"
                throw AppError.llm("Azure 微软翻译接口错误：\(detail)")
            }

            let parsed = try Self.parseBingResponse(data)
            if detectedSourceLanguage == nil {
                detectedSourceLanguage = parsed.detectedSourceLanguage
            }
            translatedChunks.append(parsed.translatedText)
        }

        let combined = TranslationTextNormalizer.normalize(translatedChunks.joined(separator: " "))
        guard !combined.isEmpty else {
            throw AppError.llm("Azure 微软翻译返回了空译文。")
        }
        return TranslationResult(
            sourceText: sourceText,
            sourceLanguage: detectedSourceLanguage ?? request.sourceLanguage,
            targetLanguage: request.targetLanguage,
            translatedText: combined,
            glossary: [],
            pageRange: request.pageRange,
            rawModel: "microsoft-azure-translator"
        )
    }

    public static func makeAzureTranslateURL(
        baseEndpoint: String?,
        fromLanguage: String?,
        toLanguage: String
    ) throws -> URL {
        let rawBase = baseEndpoint?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBase = (rawBase?.isEmpty == false) ? rawBase! : TranslationSettings.defaultMicrosoftEndpointURL
        let validatedBase = try LLMProviderSafety.validatedBaseURL(from: effectiveBase)

        var components = URLComponents(url: validatedBase, resolvingAgainstBaseURL: false)
        var path = (components?.path ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.isEmpty {
            path = "/translate"
        } else if path.lowercased() == "translate" || path.lowercased().hasSuffix("/translate") {
            path = "/" + path
        } else {
            path = "/" + path + "/translate"
        }
        components?.path = path

        var queryItems = (components?.queryItems ?? []).filter { item in
            let name = item.name.lowercased()
            return name != "api-version" && name != "to" && name != "from"
        }
        queryItems.append(URLQueryItem(name: "api-version", value: "3.0"))
        if let fromLanguage, !fromLanguage.isEmpty {
            queryItems.append(URLQueryItem(name: "from", value: fromLanguage))
        }
        queryItems.append(URLQueryItem(name: "to", value: toLanguage))
        components?.queryItems = queryItems

        guard let finalURL = components?.url else {
            throw AppError.validation("无效的 Azure 微软翻译接口地址。")
        }
        return finalURL
    }

    private static func parseAzureErrorMessage(from data: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let error = object["error"] as? [String: Any],
              let message = error["message"] as? String else {
            return nil
        }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - 免密钥必应网页接口（cn.bing.com，大陆直连可用）

    private func translateWithBingWeb(sourceText: String, request: TranslationRequest) async throws -> TranslationResult {
        let fromLanguage = Self.bingSourceLanguageCode(request.sourceLanguage)
        let toLanguage = Self.bingTargetLanguageCode(request.targetLanguage)
        let chunks = Self.splitTextChunks(sourceText, maxCharacters: Policy.maxCharactersPerBingRequest)

        var translatedChunks: [String] = []
        translatedChunks.reserveCapacity(chunks.count)
        var detectedSourceLanguage: String?

        for chunk in chunks {
            try Task.checkCancellation()
            let translated = try await translateChunk(
                chunk,
                fromLanguage: fromLanguage,
                toLanguage: toLanguage
            )
            if detectedSourceLanguage == nil {
                detectedSourceLanguage = translated.detectedSourceLanguage
            }
            translatedChunks.append(translated.translatedText)
        }

        let combined = TranslationTextNormalizer.normalize(translatedChunks.joined(separator: " "))
        guard !combined.isEmpty else {
            throw AppError.llm("微软翻译返回了空译文。")
        }

        return TranslationResult(
            sourceText: sourceText,
            sourceLanguage: detectedSourceLanguage ?? request.sourceLanguage,
            targetLanguage: request.targetLanguage,
            translatedText: combined,
            glossary: [],
            pageRange: request.pageRange,
            rawModel: "microsoft-translate"
        )
    }

    private func translateChunk(
        _ chunk: String,
        fromLanguage: String,
        toLanguage: String
    ) async throws -> BingChunkPayload {
        for attempt in 0..<2 {
            try Task.checkCancellation()
            let (session, requestIndex) = try await sessionCache.leaseSession(forceRefresh: attempt > 0)
            do {
                return try await performTranslateRequest(
                    text: chunk,
                    fromLanguage: fromLanguage,
                    toLanguage: toLanguage,
                    session: session,
                    requestIndex: requestIndex
                )
            } catch BingTranslationError.tokenExpired where attempt == 0 {
                await sessionCache.invalidate(token: session.token)
                continue
            } catch BingTranslationError.httpStatus(let code, _) where (code == 401 || code == 403) && attempt == 0 {
                await sessionCache.invalidate(token: session.token)
                continue
            } catch let error as BingTranslationError {
                await sessionCache.invalidate(token: session.token)
                throw error.asAppError
            }
        }
        throw AppError.llm("微软翻译会话已失效，请稍后重试。")
    }

    private func performTranslateRequest(
        text: String,
        fromLanguage: String,
        toLanguage: String,
        session: BingTranslatorSession,
        requestIndex: Int
    ) async throws -> BingChunkPayload {
        var components = URLComponents()
        components.scheme = "https"
        components.host = session.host
        components.path = "/ttranslatev3"
        components.queryItems = [
            URLQueryItem(name: "isVertical", value: "1"),
            URLQueryItem(name: "IG", value: session.ig),
            URLQueryItem(name: "IID", value: session.iid),
            URLQueryItem(name: "SFX", value: String(requestIndex))
        ]

        guard let url = components.url else {
            throw AppError.validation("无效的微软翻译请求地址。")
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = Policy.requestTimeout
        urlRequest.setValue(Policy.browserUserAgent, forHTTPHeaderField: "User-Agent")
        urlRequest.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue(session.refererURL, forHTTPHeaderField: "Referer")
        urlRequest.setValue("https://\(session.host)", forHTTPHeaderField: "Origin")
        urlRequest.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        if urlSession.configuration.httpCookieStorage == nil, let cookieHeader = session.cookieHeader {
            urlRequest.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        urlRequest.httpBody = TranslationTextNormalizer.formURLEncodedData([
            ("fromLang", fromLanguage),
            ("to", toLanguage),
            ("text", text),
            ("tryFetchingGenderDebiasedTranslations", "true"),
            ("token", session.token),
            ("key", session.key)
        ])

        let (data, response) = try await urlSession.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.llm("微软翻译响应格式无效。")
        }
        if httpResponse.statusCode == 429 {
            throw BingTranslationError.rateLimited
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            if let errorObject = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let showCaptcha = errorObject["ShowCaptcha"] as? Bool,
               showCaptcha {
                throw BingTranslationError.captchaRequired
            }
            throw BingTranslationError.httpStatus(httpResponse.statusCode, host: session.host)
        }

        return try Self.parseBingResponse(data)
    }

    // MARK: - 解析与切片（静态纯函数，便于测试）

    static func parseSessionHTML(
        _ html: String,
        resolvedHost: String?,
        refererURL: String? = nil,
        cookieHeader: String?
    ) throws -> BingTranslatorSession {
        let ig = firstRegexCapture(in: html, pattern: #"IG\s*:\s*"([A-Za-z0-9_-]+)""#)
        guard let ig, !ig.isEmpty else {
            if html.localizedCaseInsensitiveContains("captcha") || html.localizedCaseInsensitiveContains("challenge") {
                throw AppError.llm("微软翻译页面触发了人机验证，请稍后重试或改用 LLM 翻译。")
            }
            throw AppError.llm("微软翻译页面未返回有效的会话标识（IG），请检查网络连接。")
        }

        let iid = firstRegexCapture(in: html, pattern: #"data-iid="([^"]+)""#)
            ?? firstRegexCapture(in: html, pattern: #"(translator\.\d+)"#)
            ?? Policy.defaultIID

        let helperMatch = firstRegexCaptures(
            in: html,
            pattern: #"params_(?:AbusePreventionHelper|RichTranslateHelper)\s*=\s*\[\s*(\d+)\s*,\s*["']([^"']+)["']\s*,\s*(\d+)\s*\]"#
        )
        guard let helperMatch, helperMatch.count >= 3 else {
            if html.localizedCaseInsensitiveContains("captcha") {
                throw AppError.llm("微软翻译页面触发了人机验证，请稍后重试或改用 LLM 翻译。")
            }
            throw AppError.llm("微软翻译页面未返回有效的防滥用令牌（token/key）。")
        }

        let key = helperMatch[0]
        let token = helperMatch[1]
        let ttlMilliseconds = Double(helperMatch[2]) ?? 3_600_000
        let safeLifetime = max(60, (ttlMilliseconds / 1_000) - 120)
        let host = (resolvedHost?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? resolvedHost!
            : "cn.bing.com"
        let resolvedReferer = (refererURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? refererURL!
            : "https://\(host)/translator"

        return BingTranslatorSession(
            host: host,
            refererURL: resolvedReferer,
            ig: ig,
            iid: iid,
            key: key,
            token: token,
            cookieHeader: cookieHeader,
            expiresAt: Date().addingTimeInterval(safeLifetime),
            requestCounter: 0
        )
    }

    static func parseBingResponse(_ data: Data) throws -> BingChunkPayload {
        let json = try JSONSerialization.jsonObject(with: data)
        if let rootArray = json as? [[String: Any]],
           let first = rootArray.first {
            if let translations = first["translations"] as? [[String: Any]],
               let firstTranslation = translations.first,
               let text = firstTranslation["text"] as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw BingTranslationError.emptyTranslation
                }
                let detectedLanguage = (first["detectedLanguage"] as? [String: Any])?["language"] as? String
                return BingChunkPayload(
                    translatedText: trimmed,
                    detectedSourceLanguage: detectedLanguage
                )
            }
        }

        if let errorObject = json as? [String: Any] {
            if let showCaptcha = errorObject["ShowCaptcha"] as? Bool, showCaptcha {
                throw BingTranslationError.captchaRequired
            }
            if let statusCode = errorObject["statusCode"] as? Int {
                if statusCode == 400 || statusCode == 401 || statusCode == 205 {
                    throw BingTranslationError.tokenExpired
                }
                if statusCode == 429 {
                    throw BingTranslationError.rateLimited
                }
                let message = errorObject["errorMessage"] as? String ?? "状态码 \(statusCode)"
                throw BingTranslationError.serviceMessage(message)
            }
            if let errorMessage = errorObject["errorMessage"] as? String, !errorMessage.isEmpty {
                throw BingTranslationError.serviceMessage(errorMessage)
            }
        }

        throw BingTranslationError.invalidResponse
    }

    public static func splitTextChunks(_ text: String, maxCharacters: Int = 900) -> [String] {
        let limit = max(100, maxCharacters)
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            return []
        }
        if normalized.count <= limit {
            return [normalized]
        }

        var chunks: [String] = []
        var current = ""

        func flushCurrent() {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                chunks.append(trimmed)
            }
            current = ""
        }

        func appendSegment(_ segment: String) {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }

            if trimmed.count > limit {
                flushCurrent()
                for part in splitOversizedSegment(trimmed, limit: limit) {
                    chunks.append(part)
                }
                return
            }

            if current.isEmpty {
                current = trimmed
            } else if current.count + 1 + trimmed.count <= limit {
                current += " " + trimmed
            } else {
                flushCurrent()
                current = trimmed
            }
        }

        for paragraph in normalized.components(separatedBy: "\n") {
            let trimmedParagraph = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedParagraph.isEmpty else { continue }
            if trimmedParagraph.count <= limit {
                appendSegment(trimmedParagraph)
            } else {
                for sentence in splitIntoSentences(trimmedParagraph) {
                    appendSegment(sentence)
                }
            }
        }
        flushCurrent()
        return chunks
    }

    static func bingSourceLanguageCode(_ language: String?) -> String {
        guard let language else {
            return "auto-detect"
        }
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "", "auto", "auto-detect":
            return "auto-detect"
        default:
            return bingTargetLanguageCode(trimmed)
        }
    }

    static func bingTargetLanguageCode(_ language: String) -> String {
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "zh-hans", "zh_cn", "zh-cn", "zh", "chinese", "中文", "简体中文":
            return "zh-Hans"
        case "zh-hant", "zh_tw", "zh-tw", "zh-hk", "繁體中文", "繁体中文":
            return "zh-Hant"
        case "en", "en-us", "en-gb", "english", "英文":
            return "en"
        case "ja", "jp", "japanese", "日文", "日语":
            return "ja"
        case "ko", "korean", "韩文", "韩语":
            return "ko"
        default:
            return trimmed
        }
    }

    private static func splitIntoSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        var start = text.startIndex
        let terminators: Set<Character> = [".", "!", "?", "。", "！", "？", ";", "；"]
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            let next = text.index(after: index)
            if terminators.contains(char) {
                let isSentenceBoundary = next == text.endIndex || text[next].isWhitespace || char == "。" || char == "！" || char == "？" || char == "；"
                if isSentenceBoundary {
                    let slice = String(text[start..<next]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !slice.isEmpty {
                        sentences.append(slice)
                    }
                    start = next
                }
            }
            index = next
        }
        if start < text.endIndex {
            let tail = String(text[start..<text.endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                sentences.append(tail)
            }
        }
        return sentences
    }

    private static func splitOversizedSegment(_ text: String, limit: Int) -> [String] {
        var parts: [String] = []
        var remaining = Substring(text)
        while remaining.count > limit {
            let maxEnd = remaining.index(remaining.startIndex, offsetBy: limit)
            let window = remaining[..<maxEnd]
            let splitIndex = window.lastIndex(where: { $0.isWhitespace }) ?? maxEnd
            let piece = String(remaining[..<splitIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty {
                parts.append(piece)
                remaining = remaining[splitIndex...].drop(while: { $0.isWhitespace })
            } else {
                let hardPiece = String(remaining[..<maxEnd])
                parts.append(hardPiece)
                remaining = remaining[maxEnd...]
            }
        }
        let tail = String(remaining).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            parts.append(tail)
        }
        return parts
    }

    private static func firstRegexCapture(in text: String, pattern: String) -> String? {
        firstRegexCaptures(in: text, pattern: pattern)?.first
    }

    private static func firstRegexCaptures(in text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1 else {
            return nil
        }
        var results: [String] = []
        for idx in 1..<match.numberOfRanges {
            let captureRange = match.range(at: idx)
            guard captureRange.location != NSNotFound,
                  let swiftRange = Range(captureRange, in: text) else {
                return nil
            }
            results.append(String(text[swiftRange]))
        }
        return results
    }

    // MARK: - 会话缓存 Actor

    private actor BingSessionCache {
        private let urlSession: URLSession
        private var cachedSession: BingTranslatorSession?
        private var refreshTask: Task<BingTranslatorSession, Error>?

        init(urlSession: URLSession) {
            self.urlSession = urlSession
        }

        func leaseSession(forceRefresh: Bool) async throws -> (session: BingTranslatorSession, requestIndex: Int) {
            if !forceRefresh, let cachedSession, Date() < cachedSession.expiresAt {
                var updated = cachedSession
                updated.requestCounter += 1
                self.cachedSession = updated
                return (updated, updated.requestCounter)
            }

            if forceRefresh {
                cachedSession = nil
            }

            let session: BingTranslatorSession
            if let existingTask = refreshTask {
                session = try await existingTask.value
            } else {
                let task = Task { try await self.fetchSession() }
                refreshTask = task
                do {
                    session = try await task.value
                    refreshTask = nil
                } catch {
                    refreshTask = nil
                    throw error
                }
            }

            if cachedSession == nil || cachedSession?.token != session.token {
                cachedSession = session
            }
            var updated = cachedSession ?? session
            updated.requestCounter += 1
            cachedSession = updated
            return (updated, updated.requestCounter)
        }

        func invalidate(token: String) {
            if cachedSession?.token == token {
                cachedSession = nil
            }
        }

        private func fetchSession() async throws -> BingTranslatorSession {
            guard let entryURL = URL(string: Policy.entryURLString) else {
                throw AppError.validation("无效的微软翻译入口地址。")
            }
            var request = URLRequest(url: entryURL)
            request.httpMethod = "GET"
            request.timeoutInterval = Policy.requestTimeout
            request.setValue(Policy.browserUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

            let (data, response) = try await urlSession.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw AppError.llm("微软翻译页面响应无效。")
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                throw AppError.llm("微软翻译页面返回 HTTP \(httpResponse.statusCode)。")
            }

            let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            var cookieHeader: String?
            if let finalURL = httpResponse.url,
               let headerFields = httpResponse.allHeaderFields as? [String: String] {
                let cookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: finalURL)
                if !cookies.isEmpty {
                    cookieHeader = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                }
            }
            return try MicrosoftTranslationProvider.parseSessionHTML(
                html,
                resolvedHost: httpResponse.url?.host,
                refererURL: httpResponse.url?.absoluteString,
                cookieHeader: cookieHeader
            )
        }
    }
}

struct BingTranslatorSession: Sendable {
    let host: String
    let refererURL: String
    let ig: String
    let iid: String
    let key: String
    let token: String
    let cookieHeader: String?
    let expiresAt: Date
    var requestCounter: Int
}

struct BingChunkPayload: Equatable, Sendable {
    let translatedText: String
    let detectedSourceLanguage: String?
}

private enum BingTranslationError: Error {
    case tokenExpired
    case captchaRequired
    case rateLimited
    case emptyTranslation
    case invalidResponse
    case httpStatus(Int, host: String)
    case serviceMessage(String)

    var asAppError: AppError {
        switch self {
        case .tokenExpired:
            return .llm("微软翻译会话令牌已过期，请稍后重试。")
        case .captchaRequired:
            return .llm("微软翻译触发了人机验证（Captcha），请稍后重试或改用 LLM 翻译。")
        case .rateLimited:
            return .llm("微软翻译请求过于频繁（429），请稍后重试或改用 LLM 翻译。")
        case .emptyTranslation:
            return .llm("微软翻译返回了空译文。")
        case .invalidResponse:
            return .llm("微软翻译响应格式异常，请稍后重试。")
        case .httpStatus(let code, let host):
            if (code == 401 || code == 403), host.lowercased() != "cn.bing.com" {
                return .llm("微软免费网页接口在当前 VPN/代理出口（\(host)）被风控拦截（HTTP \(code)）。可在代理软件将 cn.bing.com 设为直连（DIRECT），或在「设置 → 翻译 → 微软翻译」选填免费 Azure Translator 密钥（F0 每月 200 万字符免费）以在 VPN 下稳定使用。")
            }
            return .llm("微软翻译接口返回 HTTP \(code)。")
        case .serviceMessage(let message):
            return .llm("微软翻译接口返回错误：\(message)")
        }
    }
}
