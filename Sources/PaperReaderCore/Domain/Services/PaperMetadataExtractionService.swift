import Foundation

public protocol PaperMetadataExtractionService: Sendable {
    func metadata(from url: URL) async throws -> PaperMetadata
}
