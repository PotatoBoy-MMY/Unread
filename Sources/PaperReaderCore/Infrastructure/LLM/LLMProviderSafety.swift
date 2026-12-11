import Foundation

enum LLMProviderSafety {
    static let maxErrorBodyBytes = 64 * 1024
    static let maxSSEEventBytes = 1 * 1024 * 1024
    static let maxSSEEventLines = 4_096
    static let maxAssistantOutputCharacters = 200_000
    static let maxProviderErrorCharacters = 240
    static let maxOutputTokens = 64_000

    static func validatedBaseURL(from rawValue: String) throws -> URL {
        guard let url = URL(string: rawValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw AppError.validation("LLM 服务基础 URL 无效。")
        }
        return try validatedBaseURL(url)
    }

    static func validatedBaseURL(_ url: URL) throws -> URL {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            throw AppError.validation("LLM 服务基础 URL 必须是包含主机的 HTTP(S) 地址。")
        }

        if scheme == "http", !isLocalhost(host) {
            throw AppError.validation("LLM 服务基础 URL 必须使用 HTTPS，除非指向本地地址。")
        }

        return url
    }

    static func normalizedTemperature(_ value: Double?) throws -> Double? {
        guard let value else {
            return nil
        }
        guard value >= 0, value <= 2 else {
            throw AppError.validation("LLM 温度参数必须在 0 到 2 之间。")
        }
        return value
    }

    static func normalizedMaxTokens(_ value: Int?) throws -> Int? {
        guard let value else {
            return nil
        }
        guard value > 0, value <= maxOutputTokens else {
            throw AppError.validation("LLM 最大输出 tokens 必须在 1 到 \(maxOutputTokens) 之间。")
        }
        return value
    }

    static func providerHTTPError(
        statusCode: Int,
        data: Data,
        decodedMessage: (Data) -> String?
    ) -> AppError {
        let rawMessage = decodedMessage(data) ?? String(data: data, encoding: .utf8)
        let suffix = sanitizeProviderMessage(rawMessage)
        if suffix.isEmpty {
            return .llm("Provider request failed with HTTP \(statusCode).")
        }
        return .llm("Provider request failed with HTTP \(statusCode): \(suffix)")
    }

    static func oversizedErrorBody(statusCode: Int) -> AppError {
        .llm("Provider request failed with HTTP \(statusCode); error body exceeded safety limit.")
    }

    static func unsupportedStreamEvent(providerName: String) -> AppError {
        .llm("\(providerName) stream returned an unsupported event format.")
    }

    static func isBenignStreamMetadataObject(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        let meaningfulKeys: Set<String> = ["choices", "error", "usage", "delta", "message"]
        return meaningfulKeys.isDisjoint(with: object.keys)
    }

    static func appendAssistantOutput(_ delta: String, to output: inout String) throws {
        guard output.count + delta.count <= maxAssistantOutputCharacters else {
            throw AppError.llm("Provider response exceeded the assistant output safety limit.")
        }
        output += delta
    }

    static func collectErrorData(from bytes: URLSession.AsyncBytes, statusCode: Int) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            if data.count >= maxErrorBodyBytes {
                throw oversizedErrorBody(statusCode: statusCode)
            }
            data.append(byte)
        }
        return data
    }

    static func sanitizedProviderMessage(_ message: String?) -> String {
        let sanitized = sanitizeProviderMessage(message)
        return sanitized.isEmpty ? "Provider returned an error." : sanitized
    }

    private static func isLocalhost(_ host: String) -> Bool {
        // 只允许精确匹配的 localhost 值，不允许 .localhost 通配（防止 DNS 重绑定攻击）
        host == "localhost" ||
            host == "127.0.0.1" ||
            host == "::1"
    }

    private static func sanitizeProviderMessage(_ message: String?) -> String {
        guard let message else {
            return ""
        }
        let scalars = message.unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar) ? " " : String(scalar)
        }
        var result = scalars
            .joined()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        // 过滤可能的 URL（防止泄露内部服务地址）
        result = result.replacingOccurrences(
            of: "https?://[^\\s]+",
            with: "[URL已移除]",
            options: .regularExpression
        )
        // 过滤可能的 API Key 模式（sk-..., xai-..., anthropic-..., key-..., pk-... 等前缀）
        result = result.replacingOccurrences(
            of: "(sk-|xai-|anthropic-|key-|pk-)[a-zA-Z0-9_-]{4,}",
            with: "[KEY已移除]",
            options: .regularExpression
        )
        guard result.count > maxProviderErrorCharacters else {
            return result
        }
        return String(result.prefix(maxProviderErrorCharacters)) + "..."
    }
}
