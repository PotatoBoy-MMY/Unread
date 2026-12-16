import Foundation

public enum PaperTextSourceKind: String, Codable, CaseIterable, Sendable {
    case paperPDF = "paper_pdf"
    case supplementaryPDF = "supplementary_pdf"
    case markdown = "markdown"
    case plainText = "plain_text"
    case ocr = "ocr"
    case unsupported = "unsupported"

    public var isIndexable: Bool {
        switch self {
        case .paperPDF, .supplementaryPDF, .markdown, .plainText, .ocr:
            return true
        case .unsupported:
            return false
        }
    }

    public static func classify(attachment: Attachment) -> PaperTextSourceKind {
        let extensionName = (attachment.fileName as NSString).pathExtension.lowercased()
        if attachment.fileType == .pdf || extensionName == "pdf" {
            return attachment.role == .paper ? .paperPDF : .supplementaryPDF
        }
        if attachment.previewKind == .image { return .ocr }
        switch extensionName {
        case "md", "markdown":
            return .markdown
        case "txt", "text":
            return .plainText
        default:
            return .unsupported
        }
    }

    public var displayName: String {
        switch self {
        case .paperPDF:
            return "论文区 PDF"
        case .supplementaryPDF:
            return "附属 PDF"
        case .markdown:
            return "Markdown"
        case .plainText:
            return "文本附件"
        case .ocr:
            return "OCR 结果"
        case .unsupported:
            return "不可索引"
        }
    }
}

public enum PaperTextIndexState: String, Codable, CaseIterable, Sendable {
    case notIndexed
    case indexing
    case ready
    case failed
    case stale
}

public struct PaperTextIndex: Equatable, Sendable {
    public let paperID: String
    public let attachmentID: String
    public let sourceKind: PaperTextSourceKind
    public let sourceFileSize: Int64
    public let sourceSignature: String
    public let extractorVersion: String
    public let chunkerVersion: String
    public let chunkCount: Int
    public let state: PaperTextIndexState
    public let errorMessage: String?
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        paperID: String,
        attachmentID: String,
        sourceKind: PaperTextSourceKind = .paperPDF,
        sourceFileSize: Int64,
        sourceSignature: String = "",
        extractorVersion: String = "legacy",
        chunkerVersion: String = "legacy",
        chunkCount: Int,
        state: PaperTextIndexState = .ready,
        errorMessage: String? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.sourceKind = sourceKind
        self.sourceFileSize = sourceFileSize
        self.sourceSignature = sourceSignature
        self.extractorVersion = extractorVersion
        self.chunkerVersion = chunkerVersion
        self.chunkCount = chunkCount
        self.state = state
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct PaperTextIndexFailure: Equatable, Sendable {
    public let paperID: String
    public let attachmentID: String
    public let sourceKind: PaperTextSourceKind
    public let sourceFileSize: Int64
    public let sourceSignature: String
    public let extractorVersion: String
    public let chunkerVersion: String
    public let errorMessage: String
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        paperID: String,
        attachmentID: String,
        sourceKind: PaperTextSourceKind = .paperPDF,
        sourceFileSize: Int64,
        sourceSignature: String,
        extractorVersion: String,
        chunkerVersion: String,
        errorMessage: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.sourceKind = sourceKind
        self.sourceFileSize = sourceFileSize
        self.sourceSignature = sourceSignature
        self.extractorVersion = extractorVersion
        self.chunkerVersion = chunkerVersion
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct PaperTextChunk: Identifiable, Equatable, Sendable {
    public let id: String
    public let paperID: String
    public let attachmentID: String
    public let sourceKind: PaperTextSourceKind
    public let chunkIndex: Int
    public let text: String
    public let searchableText: String
    public let pageStart: Int
    public let pageEnd: Int
    public let documentCharStart: Int
    public let documentCharEnd: Int
    public let tokenEstimate: Int
    public let sectionID: String?
    public let sectionKey: String?
    public let sectionTitle: String?
    public let headingPath: [String]
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: String,
        paperID: String,
        attachmentID: String,
        sourceKind: PaperTextSourceKind = .paperPDF,
        chunkIndex: Int,
        text: String,
        searchableText: String,
        pageStart: Int = 0,
        pageEnd: Int = 0,
        documentCharStart: Int = 0,
        documentCharEnd: Int = 0,
        tokenEstimate: Int = 0,
        sectionID: String? = nil,
        sectionKey: String? = nil,
        sectionTitle: String? = nil,
        headingPath: [String] = [],
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.sourceKind = sourceKind
        self.chunkIndex = chunkIndex
        self.text = text
        self.searchableText = searchableText
        self.pageStart = pageStart
        self.pageEnd = pageEnd
        self.documentCharStart = documentCharStart
        self.documentCharEnd = documentCharEnd
        self.tokenEstimate = tokenEstimate
        self.sectionID = sectionID
        self.sectionKey = sectionKey
        self.sectionTitle = sectionTitle
        self.headingPath = headingPath
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public func withSection(_ section: PaperTextSection?, headingPath: [String]) -> PaperTextChunk {
        PaperTextChunk(
            id: id,
            paperID: paperID,
            attachmentID: attachmentID,
            sourceKind: sourceKind,
            chunkIndex: chunkIndex,
            text: text,
            searchableText: searchableText,
            pageStart: pageStart,
            pageEnd: pageEnd,
            documentCharStart: documentCharStart,
            documentCharEnd: documentCharEnd,
            tokenEstimate: tokenEstimate,
            sectionID: section?.id,
            sectionKey: section?.sectionKey,
            sectionTitle: section?.title,
            headingPath: headingPath,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

public struct PaperTextSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let paperID: String
    public let attachmentID: String
    public let sourceKind: PaperTextSourceKind
    public let sectionKey: String
    public let title: String
    public let level: Int
    public let pageStart: Int
    public let pageEnd: Int
    public let documentCharStart: Int
    public let documentCharEnd: Int
    public let chunkStartIndex: Int
    public let chunkEndIndex: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: String,
        paperID: String,
        attachmentID: String,
        sourceKind: PaperTextSourceKind = .paperPDF,
        sectionKey: String,
        title: String,
        level: Int,
        pageStart: Int,
        pageEnd: Int,
        documentCharStart: Int,
        documentCharEnd: Int,
        chunkStartIndex: Int,
        chunkEndIndex: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.sourceKind = sourceKind
        self.sectionKey = sectionKey
        self.title = title
        self.level = level
        self.pageStart = pageStart
        self.pageEnd = pageEnd
        self.documentCharStart = documentCharStart
        self.documentCharEnd = documentCharEnd
        self.chunkStartIndex = chunkStartIndex
        self.chunkEndIndex = chunkEndIndex
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct PaperTextEmbeddingIndex: Equatable, Sendable {
    public let paperID: String
    public let attachmentID: String
    public let providerID: String
    public let modelID: String
    public let modelVersion: String
    public let dimensions: Int
    public let chunkCount: Int
    public let state: PaperTextIndexState
    public let errorMessage: String?
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        paperID: String,
        attachmentID: String,
        providerID: String,
        modelID: String,
        modelVersion: String,
        dimensions: Int,
        chunkCount: Int,
        state: PaperTextIndexState = .ready,
        errorMessage: String? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.providerID = providerID
        self.modelID = modelID
        self.modelVersion = modelVersion
        self.dimensions = dimensions
        self.chunkCount = chunkCount
        self.state = state
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct PaperTextEmbeddingRecord: Identifiable, Equatable, Sendable {
    public let id: String
    public let chunkID: String
    public let paperID: String
    public let attachmentID: String
    public let providerID: String
    public let modelID: String
    public let modelVersion: String
    public let dimensions: Int
    public let embedding: TextEmbedding
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: String,
        chunkID: String,
        paperID: String,
        attachmentID: String,
        providerID: String,
        modelID: String,
        modelVersion: String,
        dimensions: Int,
        embedding: TextEmbedding,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.chunkID = chunkID
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.providerID = providerID
        self.modelID = modelID
        self.modelVersion = modelVersion
        self.dimensions = dimensions
        self.embedding = embedding
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct RetrievedPaperTextChunk: Equatable, Sendable {
    public let paper: Paper
    public let chunk: PaperTextChunk
    public let sourceKind: PaperTextSourceKind
    public let sourceFileName: String?
    public let score: Double

    public init(
        paper: Paper,
        chunk: PaperTextChunk,
        sourceKind: PaperTextSourceKind = .paperPDF,
        sourceFileName: String? = nil,
        score: Double
    ) {
        self.paper = paper
        self.chunk = chunk
        self.sourceKind = sourceKind
        self.sourceFileName = sourceFileName
        self.score = score
    }
}

public struct PaperTextSearchScope: Equatable, Hashable, Sendable {
    public let paperID: String
    public let attachmentID: String

    public init(paperID: String, attachmentID: String) {
        self.paperID = paperID
        self.attachmentID = attachmentID
    }
}

public struct PaperTextChunkSearchHit: Equatable, Sendable {
    public let chunk: PaperTextChunk
    public let score: Double

    public init(chunk: PaperTextChunk, score: Double) {
        self.chunk = chunk
        self.score = score
    }
}
