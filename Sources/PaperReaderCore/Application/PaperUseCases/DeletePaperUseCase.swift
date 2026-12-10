import Foundation

/// 删除论文用例 — 检查项目引用保护
public struct DeletePaperUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let projectRepository: ProjectRepository
    private let fileStorageService: FileStorageService

    public init(
        paperRepository: PaperRepository,
        projectRepository: ProjectRepository,
        fileStorageService: FileStorageService
    ) {
        self.paperRepository = paperRepository
        self.projectRepository = projectRepository
        self.fileStorageService = fileStorageService
    }

    /// 删除指定论文。如果论文被任何项目引用，则抛出 `AppError.paperReferencedByProjects`。
    public func execute(paperID: String) async throws {
        let didDelete = try await paperRepository.deleteIfUnreferenced(id: paperID)
        guard didDelete else {
            let referencingProjects = try await projectRepository.projects(containing: paperID)
            guard !referencingProjects.isEmpty else {
                let didDeleteAfterRetry = try await paperRepository.deleteIfUnreferenced(id: paperID)
                guard didDeleteAfterRetry else {
                    throw AppError.validation("论文删除状态已变化，请刷新后重试。")
                }
                try? fileStorageService.removeDirectory(relativePath: "Library/papers/\(paperID)")
                return
            }
            let names = referencingProjects.map(\.name)
            throw AppError.paperReferencedByProjects(projectNames: names)
        }

        // 清理论文目录（忽略错误，文件不存在不影响删除结果）
        try? fileStorageService.removeDirectory(relativePath: "Library/papers/\(paperID)")
    }
}

public struct DeleteSupplementaryAttachmentUseCase: Sendable {
    private let attachmentRepository: AttachmentRepository
    private let fileStorageService: FileStorageService

    public init(
        attachmentRepository: AttachmentRepository,
        fileStorageService: FileStorageService
    ) {
        self.attachmentRepository = attachmentRepository
        self.fileStorageService = fileStorageService
    }

    public func execute(paperID: String, attachmentID: String) async throws {
        guard let attachment = try await attachmentRepository.find(id: attachmentID, paperID: paperID) else {
            throw AppError.notFound("未找到指定附件。")
        }

        guard attachment.role == .supplementary else {
            throw AppError.validation("论文区文件不能作为附属文件删除。")
        }

        try await attachmentRepository.delete(id: attachment.id, paperID: paperID)
        try fileStorageService.delete(relativePath: attachment.relativePath)
    }
}
