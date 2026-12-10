import Foundation

public struct PaperTextPage: Equatable, Sendable {
    public let pageIndex: Int
    public let text: String
    public let characterCount: Int

    public init(pageIndex: Int, text: String, characterCount: Int? = nil) {
        self.pageIndex = pageIndex
        self.text = text
        self.characterCount = characterCount ?? text.count
    }
}

public protocol PDFTextExtractionService: Sendable {
    func text(from url: URL, pageRange: ClosedRange<Int>?, maxCharacters: Int) async throws -> String
}

public protocol PDFPageTextExtractionService: Sendable {
    var extractorVersion: String { get }

    func pages(from url: URL) async throws -> [PaperTextPage]
}
