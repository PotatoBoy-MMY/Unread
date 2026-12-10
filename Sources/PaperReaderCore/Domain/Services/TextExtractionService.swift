import Foundation

public struct TextExtractionDescriptor: Equatable, Sendable {
    public let sourceKind: PaperTextSourceKind
    public let extractorVersion: String
    public let isIndexable: Bool
    public let unsupportedReason: String?

    public init(
        sourceKind: PaperTextSourceKind,
        extractorVersion: String,
        isIndexable: Bool,
        unsupportedReason: String? = nil
    ) {
        self.sourceKind = sourceKind
        self.extractorVersion = extractorVersion
        self.isIndexable = isIndexable
        self.unsupportedReason = unsupportedReason
    }
}

public protocol TextExtractionService: Sendable {
    func descriptor(for attachment: Attachment) -> TextExtractionDescriptor
    func pages(from url: URL, attachment: Attachment) async throws -> [PaperTextPage]
}
