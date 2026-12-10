//
//  GitHubReleaseUpdateService.swift
//  PaperReaderCore
//
//  作用：通过 GitHub Releases API 查询云端最新正式版本信息并解析安装包资产列表。
//  运行：由 CheckForAppUpdateUseCase 调用，默认连接 PotatoBoy-MMY/Unread 仓库接口。
//  输入：可选注入自定义 URLSession 与 API 地址（支持环境变量 PAPERREADER_UPDATE_FEED_URL 覆盖）。
//  输出：解析后的 AppReleaseInfo；当仓库尚未发布任何 Release（HTTP 404）时返回 nil。
//  注意事项：仅接受 HTTPS 链接的发布页与资产下载地址；草稿与预发布判定交由上层用例统一处理。
//

import Foundation

public final class GitHubReleaseUpdateService: AppUpdateFeedService, @unchecked Sendable {
    private struct GitHubAssetDTO: Decodable {
        let name: String
        let browserDownloadURL: String
        let size: Int64
        let contentType: String?

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case size
            case contentType = "content_type"
        }
    }

    private struct GitHubReleaseDTO: Decodable {
        let tagName: String
        let name: String?
        let body: String?
        let htmlURL: String
        let publishedAt: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [GitHubAssetDTO]?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case htmlURL = "html_url"
            case publishedAt = "published_at"
            case draft
            case prerelease
            case assets
        }
    }

    private let session: URLSession
    private let latestReleaseURL: URL

    public init(
        session: URLSession = .shared,
        latestReleaseURL: URL? = nil
    ) {
        self.session = session
        if let latestReleaseURL {
            self.latestReleaseURL = latestReleaseURL
        } else if let overrideRaw = ProcessInfo.processInfo.environment["PAPERREADER_UPDATE_FEED_URL"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
                  !overrideRaw.isEmpty,
                  let overrideURL = URL(string: overrideRaw),
                  Self.isAllowedFeedURL(overrideURL) {
            self.latestReleaseURL = overrideURL
        } else {
            self.latestReleaseURL = AppBranding.githubLatestReleaseAPIURL
        }
    }

    public func fetchLatestRelease() async throws -> AppReleaseInfo? {
        var request = URLRequest(url: latestReleaseURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AppUpdateError.network("检查更新失败：\(error.localizedDescription)")
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.network("检查更新失败：未收到有效的 HTTP 响应。")
        }

        if http.statusCode == 404 {
            return nil
        }

        if http.statusCode == 403 || http.statusCode == 429 {
            throw AppUpdateError.network("GitHub API 请求受限（HTTP \(http.statusCode)），请稍后再试。")
        }

        guard (200..<300).contains(http.statusCode) else {
            throw AppUpdateError.network("检查更新失败，服务器返回 HTTP \(http.statusCode)。")
        }

        return try Self.parseRelease(from: data)
    }

    public static func parseRelease(from data: Data) throws -> AppReleaseInfo {
        let dto: GitHubReleaseDTO
        do {
            dto = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
        } catch {
            throw AppUpdateError.invalidReleasePayload("无法解析云端版本元数据。")
        }

        guard let version = SemanticVersion(parsing: dto.tagName) else {
            throw AppUpdateError.invalidReleasePayload("云端版本号格式无效：\(dto.tagName)")
        }

        guard let htmlURL = URL(string: dto.htmlURL),
              htmlURL.scheme?.lowercased() == "https" else {
            throw AppUpdateError.invalidReleasePayload("云端发布页面地址无效。")
        }

        let assets: [AppReleaseAsset] = (dto.assets ?? []).compactMap { asset in
            guard let downloadURL = URL(string: asset.browserDownloadURL),
                  downloadURL.scheme?.lowercased() == "https" else {
                return nil
            }
            return AppReleaseAsset(
                name: asset.name,
                downloadURL: downloadURL,
                size: max(0, asset.size),
                contentType: asset.contentType
            )
        }

        let trimmedTitle = (dto.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty ? dto.tagName : trimmedTitle

        return AppReleaseInfo(
            tagName: dto.tagName,
            version: version,
            title: resolvedTitle,
            releaseNotes: dto.body ?? "",
            htmlURL: htmlURL,
            publishedAt: parseISO8601Date(dto.publishedAt),
            isDraft: dto.draft ?? false,
            isPrerelease: dto.prerelease ?? false,
            assets: assets
        )
    }

    private static func parseISO8601Date(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: trimmed) {
            return date
        }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: trimmed)
    }

    private static func isAllowedFeedURL(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        if scheme == "https" {
            return true
        }
        if scheme == "http", let host = url.host?.lowercased(), host == "127.0.0.1" || host == "localhost" {
            return true
        }
        return false
    }
}
