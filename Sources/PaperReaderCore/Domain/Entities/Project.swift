import Foundation

public struct ResearchProject: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var description: String?
    public var mainPaperID: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        name: String,
        description: String?,
        mainPaperID: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.mainPaperID = mainPaperID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum ProjectPaperRole: String, Codable, CaseIterable, Sendable {
    case main
    case related
}

public struct ProjectPaperRef: Equatable, Sendable {
    public let projectID: String
    public let paperID: String
    public var role: ProjectPaperRole
    public var orderIndex: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        projectID: String,
        paperID: String,
        role: ProjectPaperRole,
        orderIndex: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.projectID = projectID
        self.paperID = paperID
        self.role = role
        self.orderIndex = orderIndex
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ProjectDetail: Equatable, Sendable {
    public let project: ResearchProject
    public let papers: [Paper]
    public let paperRefs: [ProjectPaperRef]

    public init(project: ResearchProject, papers: [Paper], paperRefs: [ProjectPaperRef] = []) {
        self.project = project
        self.papers = papers
        self.paperRefs = paperRefs
    }
}

public struct ProjectNote: Identifiable, Equatable, Sendable {
    public let id: String
    public let projectID: String
    public var relativePath: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        projectID: String,
        relativePath: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.projectID = projectID
        self.relativePath = relativePath
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ProjectContextPaper: Equatable, Sendable {
    public let paper: Paper
    public let role: ProjectPaperRole
    public let orderIndex: Int
    public let snippet: String?

    public init(paper: Paper, role: ProjectPaperRole, orderIndex: Int, snippet: String?) {
        self.paper = paper
        self.role = role
        self.orderIndex = orderIndex
        self.snippet = snippet
    }
}

public struct ProjectContextSnapshot: Equatable, Sendable {
    public let project: ResearchProject
    public let papers: [ProjectContextPaper]
    public let note: ProjectNote?
    public let noteContent: String?

    public init(
        project: ResearchProject,
        papers: [ProjectContextPaper],
        note: ProjectNote?,
        noteContent: String?
    ) {
        self.project = project
        self.papers = papers
        self.note = note
        self.noteContent = noteContent
    }

    public var mainPaper: ProjectContextPaper? {
        papers.first { $0.role == .main || $0.paper.id == project.mainPaperID }
    }

    public var relatedPapers: [ProjectContextPaper] {
        papers.filter { item in
            item.paper.id != project.mainPaperID && item.role != .main
        }
    }
}

public struct ProjectSourceIndexStatus: Identifiable, Equatable, Sendable {
    public let paper: Paper
    public let ref: ProjectPaperRef
    public let attachmentID: String?
    public let attachmentFileName: String?
    public let sourceKind: PaperTextSourceKind
    public let sourceTitle: String
    public let isIndexable: Bool
    public let state: PaperTextIndexState
    public let chunkCount: Int
    public let errorMessage: String?
    public let updatedAt: Date?
    public let isExcluded: Bool

    public init(
        paper: Paper,
        ref: ProjectPaperRef,
        attachmentID: String?,
        attachmentFileName: String?,
        sourceKind: PaperTextSourceKind = .paperPDF,
        sourceTitle: String? = nil,
        isIndexable: Bool = true,
        state: PaperTextIndexState,
        chunkCount: Int = 0,
        errorMessage: String? = nil,
        updatedAt: Date? = nil,
        isExcluded: Bool = false
    ) {
        self.paper = paper
        self.ref = ref
        self.attachmentID = attachmentID
        self.attachmentFileName = attachmentFileName
        self.sourceKind = sourceKind
        self.sourceTitle = sourceTitle ?? attachmentFileName ?? sourceKind.displayName
        self.isIndexable = isIndexable
        self.state = state
        self.chunkCount = chunkCount
        self.errorMessage = errorMessage
        self.updatedAt = updatedAt
        self.isExcluded = isExcluded
    }

    public var id: String {
        attachmentID ?? "\(paper.id):\(sourceKind.rawValue)"
    }
}

public struct ProjectSourcePreference: Equatable, Sendable {
    public let projectID: String
    public let paperID: String
    public let attachmentID: String
    public let sourceKind: PaperTextSourceKind
    public var isExcluded: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        projectID: String,
        paperID: String,
        attachmentID: String,
        sourceKind: PaperTextSourceKind,
        isExcluded: Bool,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.projectID = projectID
        self.paperID = paperID
        self.attachmentID = attachmentID
        self.sourceKind = sourceKind
        self.isExcluded = isExcluded
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var searchScope: PaperTextSearchScope {
        PaperTextSearchScope(paperID: paperID, attachmentID: attachmentID)
    }
}
