import Foundation

public final class URLSessionPaperAssetDownloadService: PaperAssetDownloadService, @unchecked Sendable {
    private let session: URLSession
    private let fileManager: FileManager
    private let temporaryRoot: URL
    private let maxBytes: Int

    public init(
        session: URLSession = .shared,
        fileManager: FileManager = .default,
        temporaryRoot: URL = FileManager.default.temporaryDirectory,
        maxBytes: Int = 120 * 1024 * 1024
    ) {
        self.session = session
        self.fileManager = fileManager
        self.temporaryRoot = temporaryRoot
        self.maxBytes = maxBytes
    }

    public func downloadPDF(from url: URL, suggestedFileName: String?) async throws -> DownloadedPaperAsset {
        var request = URLRequest(url: url)
        request.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30

        let (data, response) = try await session.data(for: request)

        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw AppError.validation("PDF 下载失败，服务器返回 \(httpResponse.statusCode)。")
        }

        guard data.count <= maxBytes else {
            throw AppError.validation("PDF 文件过大，已停止导入。")
        }

        guard looksLikePDF(data: data, response: response, sourceURL: url) else {
            throw AppError.invalidPDF
        }

        let directory = temporaryRoot
            .appendingPathComponent("PaperReaderBrowserConnector", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let fileName = sanitizedPDFFileName(suggestedFileName ?? url.lastPathComponent)
        let localURL = directory.appendingPathComponent(fileName, isDirectory: false)
        try data.write(to: localURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: localURL.path)

        return DownloadedPaperAsset(localURL: localURL, originalFileName: fileName)
    }

    public func removeTemporaryAsset(_ asset: DownloadedPaperAsset) {
        let directory = asset.localURL.deletingLastPathComponent()
        try? fileManager.removeItem(at: directory)
    }

    private func looksLikePDF(data: Data, response: URLResponse, sourceURL: URL) -> Bool {
        if data.starts(with: Data("%PDF".utf8)) {
            return true
        }

        let contentType = (response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Type")?
            .lowercased() ?? ""
        if contentType.contains("application/pdf") {
            return true
        }

        return sourceURL.pathExtension.lowercased() == "pdf"
    }

    private func sanitizedPDFFileName(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "paper.pdf" : trimmed
        let invalid = CharacterSet(charactersIn: "/:\\")
        var sanitized = ""

        for scalar in base.unicodeScalars {
            if invalid.contains(scalar) || CharacterSet.controlCharacters.contains(scalar) {
                sanitized.append("_")
            } else {
                sanitized.unicodeScalars.append(scalar)
            }
        }

        let collapsed = sanitized
            .split(separator: "_", omittingEmptySubsequences: true)
            .joined(separator: "_")
        let withName = collapsed.isEmpty ? "paper.pdf" : collapsed
        return withName.lowercased().hasSuffix(".pdf") ? withName : withName + ".pdf"
    }
}
