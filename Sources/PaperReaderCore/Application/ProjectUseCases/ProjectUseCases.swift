//
//  ProjectUseCases.swift
//  PaperReaderCore
//
//  作用：提供研究项目的增删改查、论文加入/排序/设为主论文/移除、项目笔记读写及项目上下文构建用例。
//  运行：由 ProjectsViewModel、ProjectDetailViewModel、DefaultContextBuilder 与 DefaultLLMToolExecutor 调用。
//  输入：项目 ID、名称/描述、论文 ID 列表与来源偏好设置。
//  输出：ResearchProject、ProjectDetail、ProjectNote 与 ProjectContextSnapshot。
//  注意事项：仅当论文的主 PDF 被排除时才在项目上下文层面排除该论文，并先过滤再按相关论文上限截断。
//

import Foundation

public struct CreateProjectUseCase: Sendable {
    private let projectRepository: ProjectRepository
    private let warmIndexUseCase: WarmPaperTextIndexUseCase?

    public init(projectRepository: ProjectRepository, warmIndexUseCase: WarmPaperTextIndexUseCase? = nil) {
        self.projectRepository = projectRepository
        self.warmIndexUseCase = warmIndexUseCase
    }

    public func execute(name: String, description: String?, mainPaperID: String) async throws -> ResearchProject {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw AppError.validation("项目名称不能为空。")
        }
        let trimmedMainPaperID = mainPaperID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMainPaperID.isEmpty else {
            throw AppError.validation("主论文 ID 不能为空。")
        }

        let now = Date()
        let project = ResearchProject(
            id: UUID().uuidString,
            name: trimmedName,
            description: description?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            mainPaperID: trimmedMainPaperID,
            createdAt: now,
            updatedAt: now
        )
        try await projectRepository.insert(project)
        try await projectRepository.addPaper(
            projectID: project.id,
            paperID: trimmedMainPaperID,
            role: .main,
            orderIndex: 0
        )
        try await warmIndexIfPossible(paperIDs: [trimmedMainPaperID])
        return project
    }

    private func warmIndexIfPossible(paperIDs: [String]) async throws {
        do {
            try await warmIndexUseCase?.executeBestEffort(paperIDs: paperIDs)
        } catch let error as CancellationError {
            throw error
        } catch {
        }
    }
}

public struct ListProjectsUseCase: Sendable {
    private let projectRepository: ProjectRepository

    public init(projectRepository: ProjectRepository) {
        self.projectRepository = projectRepository
    }

    public func execute() async throws -> [ResearchProject] {
        try await projectRepository.list()
    }
}

public struct UpdateProjectUseCase: Sendable {
    private let projectRepository: ProjectRepository

    public init(projectRepository: ProjectRepository) {
        self.projectRepository = projectRepository
    }

    public func execute(projectID: String, name: String, description: String?) async throws -> ResearchProject {
        guard var project = try await projectRepository.find(id: projectID) else {
            throw AppError.notFound("未找到指定项目。")
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw AppError.validation("项目名称不能为空。")
        }

        project.name = trimmedName
        project.description = description?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        project.updatedAt = Date()
        try await projectRepository.update(project)
        return project
    }
}

public struct DeleteProjectUseCase: Sendable {
    private let projectRepository: ProjectRepository
    private let projectNoteRepository: ProjectNoteRepository
    private let projectNoteStorage: ProjectNoteStorage

    public init(
        projectRepository: ProjectRepository,
        projectNoteRepository: ProjectNoteRepository,
        projectNoteStorage: ProjectNoteStorage
    ) {
        self.projectRepository = projectRepository
        self.projectNoteRepository = projectNoteRepository
        self.projectNoteStorage = projectNoteStorage
    }

    public func execute(projectID: String) async throws {
        guard try await projectRepository.find(id: projectID) != nil else {
            throw AppError.notFound("未找到指定项目。")
        }
        if let note = try await projectNoteRepository.find(projectID: projectID) {
            try projectNoteStorage.delete(relativePath: note.relativePath)
        }
        try await projectRepository.delete(id: projectID)
    }
}

public struct LoadProjectDetailUseCase: Sendable {
    private let projectRepository: ProjectRepository

    public init(projectRepository: ProjectRepository) {
        self.projectRepository = projectRepository
    }

    public func execute(projectID: String) async throws -> ProjectDetail {
        guard let project = try await projectRepository.find(id: projectID) else {
            throw AppError.notFound("未找到指定项目。")
        }
        let papers = try await projectRepository.papers(projectID: projectID)
        let refs = try await projectRepository.paperRefs(projectID: projectID)
        return ProjectDetail(project: project, papers: papers, paperRefs: refs)
    }
}

public struct AddPaperToProjectUseCase: Sendable {
    private let projectRepository: ProjectRepository
    private let warmIndexUseCase: WarmPaperTextIndexUseCase?

    public init(projectRepository: ProjectRepository, warmIndexUseCase: WarmPaperTextIndexUseCase? = nil) {
        self.projectRepository = projectRepository
        self.warmIndexUseCase = warmIndexUseCase
    }

    public func execute(projectID: String, paperID: String) async throws {
        try await AddPapersToProjectUseCase(projectRepository: projectRepository, warmIndexUseCase: warmIndexUseCase)
            .execute(projectID: projectID, paperIDs: [paperID])
    }
}

public struct AddPapersToProjectUseCase: Sendable {
    private let projectRepository: ProjectRepository
    private let warmIndexUseCase: WarmPaperTextIndexUseCase?

    public init(projectRepository: ProjectRepository, warmIndexUseCase: WarmPaperTextIndexUseCase? = nil) {
        self.projectRepository = projectRepository
        self.warmIndexUseCase = warmIndexUseCase
    }

    public func execute(projectID: String, paperIDs: [String]) async throws {
        guard try await projectRepository.find(id: projectID) != nil else {
            throw AppError.notFound("未找到指定项目。")
        }
        let uniquePaperIDs = Array(NSOrderedSet(array: paperIDs).compactMap { $0 as? String })
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !uniquePaperIDs.isEmpty else {
            return
        }

        let currentRefs = try await projectRepository.paperRefs(projectID: projectID)
        let existingIDs = Set(currentRefs.map(\.paperID))
        var nextIndex = (currentRefs.map(\.orderIndex).max() ?? -1) + 1
        var addedPaperIDs: [String] = []
        for paperID in uniquePaperIDs where !existingIDs.contains(paperID) {
            try await projectRepository.addPaper(
                projectID: projectID,
                paperID: paperID,
                role: .related,
                orderIndex: nextIndex
            )
            addedPaperIDs.append(paperID)
            nextIndex += 1
        }
        try await warmIndexIfPossible(paperIDs: addedPaperIDs)
    }

    private func warmIndexIfPossible(paperIDs: [String]) async throws {
        do {
            try await warmIndexUseCase?.executeBestEffort(paperIDs: paperIDs)
        } catch let error as CancellationError {
            throw error
        } catch {
        }
    }
}

public struct SetProjectMainPaperUseCase: Sendable {
    private let projectRepository: ProjectRepository
    private let warmIndexUseCase: WarmPaperTextIndexUseCase?

    public init(projectRepository: ProjectRepository, warmIndexUseCase: WarmPaperTextIndexUseCase? = nil) {
        self.projectRepository = projectRepository
        self.warmIndexUseCase = warmIndexUseCase
    }

    public func execute(projectID: String, paperID: String) async throws {
        guard var project = try await projectRepository.find(id: projectID) else {
            throw AppError.notFound("未找到指定项目。")
        }

        var refs = try await projectRepository.paperRefs(projectID: projectID)
        if !refs.contains(where: { $0.paperID == paperID }) {
            let now = Date()
            refs.append(ProjectPaperRef(
                projectID: projectID,
                paperID: paperID,
                role: .main,
                orderIndex: (refs.map(\.orderIndex).max() ?? -1) + 1,
                createdAt: now,
                updatedAt: now
            ))
        }

        let otherRefs = refs
            .filter { $0.paperID != paperID }
            .sorted { lhs, rhs in
                if lhs.orderIndex == rhs.orderIndex {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.orderIndex < rhs.orderIndex
            }

        try await projectRepository.addPaper(projectID: projectID, paperID: paperID, role: .main, orderIndex: 0)
        for (offset, ref) in otherRefs.enumerated() {
            try await projectRepository.addPaper(
                projectID: projectID,
                paperID: ref.paperID,
                role: .related,
                orderIndex: offset + 1
            )
        }

        project.mainPaperID = paperID
        project.updatedAt = Date()
        try await projectRepository.update(project)
        try await warmIndexIfPossible(paperIDs: [paperID])
    }

    private func warmIndexIfPossible(paperIDs: [String]) async throws {
        do {
            try await warmIndexUseCase?.executeBestEffort(paperIDs: paperIDs)
        } catch let error as CancellationError {
            throw error
        } catch {
        }
    }
}

public struct ReorderProjectPapersUseCase: Sendable {
    private let projectRepository: ProjectRepository

    public init(projectRepository: ProjectRepository) {
        self.projectRepository = projectRepository
    }

    public func execute(projectID: String, orderedPaperIDs: [String]) async throws {
        guard let project = try await projectRepository.find(id: projectID) else {
            throw AppError.notFound("未找到指定项目。")
        }
        let refs = try await projectRepository.paperRefs(projectID: projectID)
        let existingIDs = Set(refs.map(\.paperID))
        guard Set(orderedPaperIDs) == existingIDs, orderedPaperIDs.count == refs.count else {
            throw AppError.validation("论文排序与当前项目论文不匹配。")
        }

        for (offset, paperID) in orderedPaperIDs.enumerated() {
            let role: ProjectPaperRole = paperID == project.mainPaperID ? .main : .related
            try await projectRepository.addPaper(
                projectID: projectID,
                paperID: paperID,
                role: role,
                orderIndex: offset
            )
        }
    }
}

public struct RemovePaperFromProjectUseCase: Sendable {
    private let projectRepository: ProjectRepository

    public init(projectRepository: ProjectRepository) {
        self.projectRepository = projectRepository
    }

    public func execute(projectID: String, paperID: String) async throws {
        try await projectRepository.removePaper(projectID: projectID, paperID: paperID)
        let refs = try await projectRepository.paperRefs(projectID: projectID)
        for (offset, ref) in refs.enumerated() {
            try await projectRepository.addPaper(
                projectID: projectID,
                paperID: ref.paperID,
                role: ref.role,
                orderIndex: offset
            )
        }
    }
}

public struct LoadedProjectNote: Equatable, Sendable {
    public let note: ProjectNote?
    public let content: String

    public init(note: ProjectNote?, content: String) {
        self.note = note
        self.content = content
    }
}

public struct LoadProjectNoteUseCase: Sendable {
    private let projectNoteRepository: ProjectNoteRepository
    private let projectNoteStorage: ProjectNoteStorage

    public init(projectNoteRepository: ProjectNoteRepository, projectNoteStorage: ProjectNoteStorage) {
        self.projectNoteRepository = projectNoteRepository
        self.projectNoteStorage = projectNoteStorage
    }

    public func execute(projectID: String) async throws -> LoadedProjectNote {
        guard let note = try await projectNoteRepository.find(projectID: projectID) else {
            return LoadedProjectNote(note: nil, content: "")
        }
        let content = (try? projectNoteStorage.read(relativePath: note.relativePath)) ?? ""
        return LoadedProjectNote(note: note, content: content)
    }
}

public struct SaveProjectNoteUseCase: Sendable {
    private let projectRepository: ProjectRepository
    private let projectNoteRepository: ProjectNoteRepository
    private let projectNoteStorage: ProjectNoteStorage

    public init(
        projectRepository: ProjectRepository,
        projectNoteRepository: ProjectNoteRepository,
        projectNoteStorage: ProjectNoteStorage
    ) {
        self.projectRepository = projectRepository
        self.projectNoteRepository = projectNoteRepository
        self.projectNoteStorage = projectNoteStorage
    }

    public func execute(projectID: String, content: String) async throws -> ProjectNote {
        guard try await projectRepository.find(id: projectID) != nil else {
            throw AppError.notFound("未找到指定项目。")
        }

        let now = Date()
        let existing = try await projectNoteRepository.find(projectID: projectID)
        let note = ProjectNote(
            id: existing?.id ?? UUID().uuidString,
            projectID: projectID,
            relativePath: existing?.relativePath ?? projectNoteStorage.defaultRelativePath(projectID: projectID),
            createdAt: existing?.createdAt ?? now,
            updatedAt: now
        )
        try projectNoteStorage.save(content: content, relativePath: note.relativePath)
        try await projectNoteRepository.upsert(note)
        return note
    }
}

public struct BuildProjectContextUseCase: Sendable {
    private let projectRepository: ProjectRepository
    private let attachmentRepository: AttachmentRepository
    private let fileStorageService: FileStorageService
    private let textExtractionService: PDFTextExtractionService
    private let projectNoteRepository: ProjectNoteRepository
    private let projectNoteStorage: ProjectNoteStorage
    private let sourcePreferenceRepository: ProjectSourcePreferenceRepository?

    public init(
        projectRepository: ProjectRepository,
        attachmentRepository: AttachmentRepository,
        fileStorageService: FileStorageService,
        textExtractionService: PDFTextExtractionService,
        projectNoteRepository: ProjectNoteRepository,
        projectNoteStorage: ProjectNoteStorage,
        sourcePreferenceRepository: ProjectSourcePreferenceRepository? = nil
    ) {
        self.projectRepository = projectRepository
        self.attachmentRepository = attachmentRepository
        self.fileStorageService = fileStorageService
        self.textExtractionService = textExtractionService
        self.projectNoteRepository = projectNoteRepository
        self.projectNoteStorage = projectNoteStorage
        self.sourcePreferenceRepository = sourcePreferenceRepository
    }

    public func execute(
        projectID: String,
        currentPaperID: String?,
        maxRelatedPapers: Int? = nil,
        maxSnippetCharacters: Int = 1_500,
        maxNoteCharacters: Int = 4_000
    ) async throws -> ProjectContextSnapshot {
        guard let project = try await projectRepository.find(id: projectID) else {
            throw AppError.notFound("未找到指定项目。")
        }

        let refs = (try await projectRepository.paperRefs(projectID: projectID))
            .sorted { lhs, rhs in
                if lhs.orderIndex == rhs.orderIndex {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.orderIndex < rhs.orderIndex
            }
        let papersByID = Dictionary(uniqueKeysWithValues: (try await projectRepository.papers(projectID: projectID)).map { ($0.id, $0) })
        let excludedPaperIDs = try await excludedPaperIDs(projectID: projectID)

        var contextPapers: [ProjectContextPaper] = []
        let activeRefs = refs.filter { !excludedPaperIDs.contains($0.paperID) }
        let limitedRefs: ArraySlice<ProjectPaperRef>
        if let maxRelatedPapers {
            limitedRefs = activeRefs.prefix(maxRelatedPapers + 1)
        } else {
            limitedRefs = activeRefs[...]
        }
        for ref in limitedRefs {
            guard let paper = papersByID[ref.paperID] else {
                continue
            }
            let snippet = try await snippet(
                for: paper,
                currentPaperID: currentPaperID,
                maxCharacters: maxSnippetCharacters
            )
            contextPapers.append(ProjectContextPaper(
                paper: paper,
                role: ref.role,
                orderIndex: ref.orderIndex,
                snippet: snippet
            ))
        }

        let note = try await projectNoteRepository.find(projectID: projectID)
        let noteContent = note.flatMap { note in
            try? projectNoteStorage.read(relativePath: note.relativePath)
        }
        let trimmedNote = noteContent?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(maxNoteCharacters)
            .description
            .nilIfEmpty

        return ProjectContextSnapshot(
            project: project,
            papers: contextPapers,
            note: note,
            noteContent: trimmedNote
        )
    }

    private func snippet(for paper: Paper, currentPaperID: String?, maxCharacters: Int) async throws -> String? {
        if let abstract = paper.abstract?.trimmingCharacters(in: .whitespacesAndNewlines), !abstract.isEmpty {
            return String(abstract.prefix(maxCharacters))
        }
        return nil
    }

    private func excludedPaperIDs(projectID: String) async throws -> Set<String> {
        guard let sourcePreferenceRepository else {
            return []
        }
        return Set(
            try await sourcePreferenceRepository
                .preferences(projectID: projectID)
                .filter { $0.isExcluded && $0.sourceKind == .paperPDF }
                .map(\.paperID)
        )
    }
}

public struct ResolveReaderProjectContextUseCase: Sendable {
    private let projectRepository: ProjectRepository

    public init(projectRepository: ProjectRepository) {
        self.projectRepository = projectRepository
    }

    public func execute(paperID: String, requestedProjectID: String?) async throws -> [ResearchProject] {
        if let requestedProjectID {
            guard let project = try await projectRepository.find(id: requestedProjectID) else {
                throw AppError.notFound("未找到指定项目。")
            }
            return [project]
        }
        let containingProjects = try await projectRepository.projects(containing: paperID)
        return containingProjects.sorted { lhs, rhs in
            switch (lhs.mainPaperID == paperID, rhs.mainPaperID == paperID) {
            case (true, false):
                return true
            case (false, true):
                return false
            default:
                return lhs.updatedAt > rhs.updatedAt
            }
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
