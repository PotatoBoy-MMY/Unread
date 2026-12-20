import Foundation
import CryptoKit

/// 存量凭据只在相同服务地址下可复用。保留路径大小写、非默认端口及查询参数。
enum ServiceEndpoint {
    static func normalized(_ value: String?, fallback: String? = nil) -> String? {
        let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let address = raw.isEmpty ? (fallback ?? "") : raw
        guard var url = URLComponents(string: address),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        url.scheme = scheme
        url.host = host
        if url.port == (scheme == "https" ? 443 : 80) { url.port = nil }
        while url.percentEncodedPath.hasSuffix("/") { url.percentEncodedPath.removeLast() }
        url.fragment = nil
        return url.string
    }

    static func matches(_ lhs: String?, _ rhs: String?, fallback: String? = nil) -> Bool {
        if fallback == nil, (lhs ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           (rhs ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard let first = normalized(lhs, fallback: fallback) else { return false }
        return first == normalized(rhs, fallback: fallback)
    }

    /// 使用地址的摘要作本地凭据与索引的区分标识，不把地址本身带入引用名。
    static func identifier(_ value: String?, fallback: String?) -> String? {
        guard let address = normalized(value, fallback: fallback) else { return nil }
        return SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

extension ModelProfile {
    func matchesEndpoint(provider: LLMProviderKind, address: String?) -> Bool {
        providerKind == provider && ServiceEndpoint.matches(baseURL, address, fallback: provider.defaultBaseURL)
    }
}

extension TranslationSettings {
    func matchesLLMEndpoint(provider: LLMProviderKind, address: String?) -> Bool {
        llmProviderKind == provider && ServiceEndpoint.matches(llmBaseURL, address, fallback: provider.defaultBaseURL)
    }
}
