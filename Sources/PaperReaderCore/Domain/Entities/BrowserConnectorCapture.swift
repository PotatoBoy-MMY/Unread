import Foundation

public struct BrowserConnectorCapture: Equatable, Sendable {
    public let pageURL: URL?
    public let pdfURL: URL
    public let metadata: PaperMetadata
    public let suggestedFileName: String?
    public let capturedAt: Date

    public init(
        pageURL: URL?,
        pdfURL: URL,
        metadata: PaperMetadata,
        suggestedFileName: String? = nil,
        capturedAt: Date = Date()
    ) {
        self.pageURL = pageURL
        self.pdfURL = pdfURL
        self.metadata = metadata
        self.suggestedFileName = suggestedFileName
        self.capturedAt = capturedAt
    }
}
