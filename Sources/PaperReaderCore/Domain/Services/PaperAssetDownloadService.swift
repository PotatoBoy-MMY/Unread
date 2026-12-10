import Foundation

public struct DownloadedPaperAsset: Equatable, Sendable {
    public let localURL: URL
    public let originalFileName: String

    public init(localURL: URL, originalFileName: String) {
        self.localURL = localURL
        self.originalFileName = originalFileName
    }
}

public protocol PaperAssetDownloadService: Sendable {
    func downloadPDF(from url: URL, suggestedFileName: String?) async throws -> DownloadedPaperAsset
    func removeTemporaryAsset(_ asset: DownloadedPaperAsset)
}
