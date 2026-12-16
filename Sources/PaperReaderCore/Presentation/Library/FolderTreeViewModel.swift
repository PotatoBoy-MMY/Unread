//
//  FolderTreeViewModel.swift
//  PaperReaderCore
//
//  作用：维护侧边栏文件夹树的状态，包括加载文件夹列表、创建文件夹、重命名、删除、拖放外部 PDF 入库以及论文在文件夹间的层级移动。
//  运行：由 RootView 实例化为 StateObject，并绑定到 FolderTreeView。
//  输入：通过相关的 UseCase 接口（如 ListFoldersUseCase、MovePaperToFolderUseCase、RemovePaperFromFolderUseCase 等）读写数据。
//  输出：发布 folders、expandedFolderIDs、selectedFolderID 等状态及拖拽回调供 UI 渲染与联动。
//  注意事项：从父级拖入子孙文件夹时清理源分支（含父级与中间层）的直接关联并保留目标子级关联；跨分支或上移时彻底清理原目录子树关联。
//

import Foundation

public struct FolderTreeNode: Identifiable, Equatable, Sendable {
    public let folder: Folder
    public var children: [FolderTreeNode]
    public var id: String { folder.id }
}

@MainActor
public final class FolderTreeViewModel: ObservableObject {
    @Published public private(set) var folders: [Folder] = []
    @Published public var expandedFolderIDs: Set<String> = []
    @Published public var selectedFolderID: String? = nil
    @Published public var errorMessage: String?
    @Published public var isLoading = false
    
    public var onPaperMoved: (() -> Void)? = nil
    public var onPDFsDropped: (([URL], String?) -> Void)? = nil

    private let listFoldersUseCase: ListFoldersUseCase
    private let createFolderUseCase: CreateFolderUseCase
    private let renameFolderUseCase: RenameFolderUseCase
    private let deleteFolderUseCase: DeleteFolderUseCase
    private let movePaperToFolderUseCase: MovePaperToFolderUseCase
    private let removePaperFromFolderUseCase: RemovePaperFromFolderUseCase

    public init(
        listFoldersUseCase: ListFoldersUseCase,
        createFolderUseCase: CreateFolderUseCase,
        renameFolderUseCase: RenameFolderUseCase,
        deleteFolderUseCase: DeleteFolderUseCase,
        movePaperToFolderUseCase: MovePaperToFolderUseCase,
        removePaperFromFolderUseCase: RemovePaperFromFolderUseCase
    ) {
        self.listFoldersUseCase = listFoldersUseCase
        self.createFolderUseCase = createFolderUseCase
        self.renameFolderUseCase = renameFolderUseCase
        self.deleteFolderUseCase = deleteFolderUseCase
        self.movePaperToFolderUseCase = movePaperToFolderUseCase
        self.removePaperFromFolderUseCase = removePaperFromFolderUseCase
    }

    // MARK: - 树结构计算

    /// 从扁平数组构建根级别树节点
    public var rootFolders: [FolderTreeNode] {
        buildTree(from: folders, parentID: nil)
    }

    private func buildTree(from allFolders: [Folder], parentID: String?) -> [FolderTreeNode] {
        allFolders
            .filter { $0.parentFolderID == parentID }
            .sorted { $0.sortOrder < $1.sortOrder }
            .map { folder in
                FolderTreeNode(
                    folder: folder,
                    children: buildTree(from: allFolders, parentID: folder.id)
                )
            }
    }

    public func hasChildren(_ folderID: String) -> Bool {
        folders.contains { $0.parentFolderID == folderID }
    }

    // MARK: - 数据加载

    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            folders = try await listFoldersUseCase.execute()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 文件夹操作

    public func createFolder(name: String, parentID: String?) async {
        do {
            let folder = try await createFolderUseCase.execute(name: name, parentFolderID: parentID)
            folders.append(folder)
            // 自动展开父文件夹
            if let parentID {
                expandedFolderIDs.insert(parentID)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func renameFolder(id: String, newName: String) async {
        do {
            let updated = try await renameFolderUseCase.execute(folderID: id, newName: newName)
            if let index = folders.firstIndex(where: { $0.id == id }) {
                folders[index] = updated
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteFolder(id: String) async {
        do {
            try await deleteFolderUseCase.execute(folderID: id)
            // 递归移除被删文件夹及其所有子文件夹
            removeSubtree(id)
            if let selected = selectedFolderID, !folders.contains(where: { $0.id == selected }) {
                selectedFolderID = nil
            }
            expandedFolderIDs.remove(id)
            onPaperMoved?()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func toggleExpanded(_ folderID: String) {
        if expandedFolderIDs.contains(folderID) {
            expandedFolderIDs.remove(folderID)
        } else {
            expandedFolderIDs.insert(folderID)
        }
    }

    public func movePaper(paperID: String, toFolderID: String, keepInSource: Bool = false) async {
        do {
            try await movePaperToFolderUseCase.execute(paperID: paperID, folderID: toFolderID)
            if !keepInSource, let sourceFolderID = selectedFolderID, sourceFolderID != toFolderID {
                let sourceSubtree = FolderHierarchy.subtreeIDs(rootID: sourceFolderID, in: folders)
                if sourceSubtree.contains(toFolderID) {
                    // 从父级分支拖入子孙文件夹：清理原分支上除目标目录外（含源父目录与中间层）的关联。
                    for folderID in sourceSubtree where folderID != toFolderID {
                        try await removePaperFromFolderUseCase.execute(
                            paperID: paperID,
                            folderID: folderID,
                            includeSubfolders: false
                        )
                    }
                } else {
                    // 跨分支或上移：从原目录及其所有子孙目录彻底清理该论文关联。
                    try await removePaperFromFolderUseCase.execute(
                        paperID: paperID,
                        folderID: sourceFolderID,
                        includeSubfolders: true
                    )
                }
            }
            onPaperMoved?()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 私有辅助

    private func removeSubtree(_ rootID: String) {
        var idsToRemove = Set<String>([rootID])
        var queue = [rootID]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            let children = folders.filter { $0.parentFolderID == current }
            for child in children {
                idsToRemove.insert(child.id)
                queue.append(child.id)
            }
        }
        folders.removeAll { idsToRemove.contains($0.id) }
        expandedFolderIDs.subtract(idsToRemove)
    }
}
