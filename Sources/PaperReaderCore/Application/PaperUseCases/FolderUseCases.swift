//
//  FolderUseCases.swift
//  PaperReaderCore
//
//  作用：提供论文分类文件夹的创建、重命名、删除、移动归档、单步归属切换（ReassignPaperFolderUseCase）及按文件夹层级聚合加载论文列表（含附件与阅读进度）用例。
//  运行：由 AppContainer 装配供左侧目录树、论文库及浏览器连接器使用。
//  输入：文件夹 ID、名称或论文 ID。
//  输出：Folder 实体或 [PaperLibraryItem] 列表。
//  注意事项：查询文件夹时自动递归汇总所有子文件夹论文并去重，同时复用 PaperLibraryItemLoader 加载主附件与阅读进度；移除支持按子树清理关联；切换归属会先校验目标文件夹存在后再解除旧关联。
//

import Foundation

// MARK: - 创建文件夹

public struct CreateFolderUseCase: Sendable {
    private let folderRepository: FolderRepository

    public init(folderRepository: FolderRepository) {
        self.folderRepository = folderRepository
    }

    public func execute(name: String, parentFolderID: String?) async throws -> Folder {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw AppError.validation("文件夹名称不能为空。")
        }

        let siblings = try await folderRepository.children(of: parentFolderID)
        let maxSort = siblings.map(\.sortOrder).max() ?? -1

        let now = Date()
        let folder = Folder(
            id: UUID().uuidString,
            name: trimmedName,
            parentFolderID: parentFolderID,
            sortOrder: maxSort + 1,
            createdAt: now,
            updatedAt: now
        )
        try await folderRepository.insert(folder)
        return folder
    }
}

// MARK: - 重命名文件夹

public struct RenameFolderUseCase: Sendable {
    private let folderRepository: FolderRepository

    public init(folderRepository: FolderRepository) {
        self.folderRepository = folderRepository
    }

    public func execute(folderID: String, newName: String) async throws -> Folder {
        guard var folder = try await folderRepository.find(id: folderID) else {
            throw AppError.notFound("未找到指定文件夹。")
        }
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw AppError.validation("文件夹名称不能为空。")
        }
        folder.name = trimmedName
        folder.updatedAt = Date()
        try await folderRepository.update(folder)
        return folder
    }
}

// MARK: - 删除文件夹

public struct DeleteFolderUseCase: Sendable {
    private let folderRepository: FolderRepository

    public init(folderRepository: FolderRepository) {
        self.folderRepository = folderRepository
    }

    public func execute(folderID: String) async throws {
        guard let _ = try await folderRepository.find(id: folderID) else {
            throw AppError.notFound("未找到指定文件夹。")
        }
        try await folderRepository.delete(id: folderID)
    }
}

// MARK: - 列出所有文件夹

public struct ListFoldersUseCase: Sendable {
    private let folderRepository: FolderRepository

    public init(folderRepository: FolderRepository) {
        self.folderRepository = folderRepository
    }

    public func execute() async throws -> [Folder] {
        try await folderRepository.list()
    }
}

// MARK: - 将论文加入文件夹

public struct MovePaperToFolderUseCase: Sendable {
    private let folderRepository: FolderRepository

    public init(folderRepository: FolderRepository) {
        self.folderRepository = folderRepository
    }

    public func execute(paperID: String, folderID: String, from source: String? = nil) async throws {
        guard let source, source != folderID else {
            try await folderRepository.addPaper(folderID: folderID, paperID: paperID)
            return
        }
        let folders = try await folderRepository.list()
        let branch = FolderHierarchy.subtreeIDs(rootID: source, in: folders)
        try Task.checkCancellation()
        try await folderRepository.reassignPaper(paperID, removingFrom: branch, addingTo: folderID)
    }
}

// MARK: - 从文件夹移除论文

public struct RemovePaperFromFolderUseCase: Sendable {
    private let folderRepository: FolderRepository

    public init(folderRepository: FolderRepository) {
        self.folderRepository = folderRepository
    }

    public func execute(paperID: String, folderID: String, includeSubfolders: Bool = false) async throws {
        guard includeSubfolders else {
            try await folderRepository.removePaper(folderID: folderID, paperID: paperID)
            return
        }
        let allFolders = try await folderRepository.list()
        let branch = FolderHierarchy.subtreeIDs(rootID: folderID, in: allFolders)
        try await folderRepository.reassignPaper(paperID, removingFrom: branch, addingTo: nil)
    }
}

// MARK: - 切换单篇论文的文件夹归属（用于浏览器抓取后即时改存目录）

public struct ReassignPaperFolderUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let folderRepository: FolderRepository

    public init(paperRepository: PaperRepository, folderRepository: FolderRepository) {
        self.paperRepository = paperRepository
        self.folderRepository = folderRepository
    }

    public func execute(paperID: String, previousFolderID: String?, targetFolderID: String?) async throws {
        guard try await paperRepository.find(id: paperID) != nil else {
            throw AppError.notFound("未找到指定论文。")
        }

        let previousID = normalizeFolderID(previousFolderID)
        let targetID = normalizeFolderID(targetFolderID)

        if let targetID, try await folderRepository.find(id: targetID) == nil {
            throw AppError.notFound("所选文件夹不存在，请重新选择。")
        }

        if previousID == targetID {
            return
        }

        try Task.checkCancellation()
        try await folderRepository.reassignPaper(paperID, removingFrom: [previousID].compactMap { $0 }, addingTo: targetID)
    }

    private func normalizeFolderID(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

// MARK: - 列出文件夹内的论文

public struct ListPapersInFolderUseCase: Sendable {
    private let paperRepository: PaperRepository
    private let attachmentRepository: AttachmentRepository
    private let folderRepository: FolderRepository
    private let readerStateRepository: ReaderStateRepository?

    public init(
        paperRepository: PaperRepository,
        attachmentRepository: AttachmentRepository,
        folderRepository: FolderRepository,
        readerStateRepository: ReaderStateRepository? = nil
    ) {
        self.paperRepository = paperRepository
        self.attachmentRepository = attachmentRepository
        self.folderRepository = folderRepository
        self.readerStateRepository = readerStateRepository
    }

    /// folderID 为 nil 时返回全部论文；非 nil 时聚合该文件夹及所有子孙文件夹内的去重论文列表
    public func execute(folderID: String?) async throws -> [PaperLibraryItem] {
        let papers: [Paper]
        if let folderID {
            let allFolders = try await folderRepository.list()
            let targetFolderIDs = FolderHierarchy.subtreeIDs(rootID: folderID, in: allFolders)
            var seenPaperIDs: Set<String> = []
            var collected: [Paper] = []
            for targetFolderID in targetFolderIDs {
                try Task.checkCancellation()
                let paperIDs = try await folderRepository.paperIDs(folderID: targetFolderID)
                for pid in paperIDs where seenPaperIDs.insert(pid).inserted {
                    try Task.checkCancellation()
                    if let paper = try await paperRepository.find(id: pid) {
                        collected.append(paper)
                    }
                }
            }
            papers = collected.sorted { lhs, rhs in
                if lhs.updatedAt == rhs.updatedAt {
                    return lhs.createdAt > rhs.createdAt
                }
                return lhs.updatedAt > rhs.updatedAt
            }
        } else {
            papers = try await paperRepository.list()
        }

        return try await PaperLibraryItemLoader.buildItems(
            for: papers,
            attachmentRepository: attachmentRepository,
            readerStateRepository: readerStateRepository
        )
    }
}
