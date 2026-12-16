//
//  Folder.swift
//  PaperReaderCore
//
//  作用：定义论文库分类文件夹实体及文件夹树层级纯领域计算规则（子树遍历与去重）。
//  运行：由仓储、文件夹用例及侧边栏视图模型在构建目录关系与筛选论文时调用。
//  输入：Folder 列表与目标根文件夹 ID。
//  输出：Folder 实例或包含自身及所有后代子文件夹的 ID 集合列表。
//  注意事项：子树遍历内置环路保护，保证异常父级引用下不会无限循环。
//

import Foundation

public struct Folder: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var parentFolderID: String?
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        name: String,
        parentFolderID: String?,
        sortOrder: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.name = name
        self.parentFolderID = parentFolderID
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct FlattenedFolder: Identifiable, Equatable, Sendable {
    public let folder: Folder
    public let depth: Int
    public let path: String
    public var id: String { folder.id }

    public init(folder: Folder, depth: Int, path: String) {
        self.folder = folder
        self.depth = depth
        self.path = path
    }
}

public enum FolderHierarchy {
    /// 返回扁平化先序遍历的文件夹树列表，保留深度与面包屑路径（内置孤儿节点提升与环路防护）。
    public static func flattenedTree(from folders: [Folder]) -> [FlattenedFolder] {
        let folderIDs = Set(folders.map(\.id))
        var roots: [Folder] = []
        var childrenByParent: [String: [Folder]] = [:]

        for folder in folders {
            if let parentID = folder.parentFolderID, folderIDs.contains(parentID) {
                childrenByParent[parentID, default: []].append(folder)
            } else {
                roots.append(folder)
            }
        }

        let sortFolders: (Folder, Folder) -> Bool = { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt < rhs.createdAt
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        roots.sort(by: sortFolders)
        for parentID in childrenByParent.keys {
            childrenByParent[parentID]?.sort(by: sortFolders)
        }

        var result: [FlattenedFolder] = []
        var visited: Set<String> = []

        func visit(_ folder: Folder, depth: Int, ancestors: [String]) {
            guard visited.insert(folder.id).inserted else {
                return
            }
            let currentPath = ancestors + [folder.name]
            result.append(FlattenedFolder(
                folder: folder,
                depth: depth,
                path: currentPath.joined(separator: " / ")
            ))
            for child in childrenByParent[folder.id] ?? [] {
                visit(child, depth: depth + 1, ancestors: currentPath)
            }
        }

        for root in roots {
            visit(root, depth: 0, ancestors: [])
        }

        // 防护极端的纯环状孤儿集合，避免节点因无根入口被遗漏
        if visited.count < folders.count {
            let remaining = folders.filter { !visited.contains($0.id) }.sorted(by: sortFolders)
            for folder in remaining {
                visit(folder, depth: 0, ancestors: [])
            }
        }

        return result
    }

    /// 返回 rootID 本身及其所有子孙文件夹的 ID 列表（广度优先遍历，内置环路防护与排序稳定性）。
    public static func subtreeIDs(rootID: String, in folders: [Folder]) -> [String] {
        var childrenByParent: [String: [Folder]] = [:]
        for folder in folders {
            if let parentID = folder.parentFolderID {
                childrenByParent[parentID, default: []].append(folder)
            }
        }
        for parentID in childrenByParent.keys {
            childrenByParent[parentID]?.sort { lhs, rhs in
                if lhs.sortOrder == rhs.sortOrder {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.sortOrder < rhs.sortOrder
            }
        }

        var result: [String] = [rootID]
        var visited: Set<String> = [rootID]
        var queue: [String] = [rootID]
        var cursor = 0

        while cursor < queue.count {
            let current = queue[cursor]
            cursor += 1
            for child in childrenByParent[current] ?? [] {
                if visited.insert(child.id).inserted {
                    result.append(child.id)
                    queue.append(child.id)
                }
            }
        }

        return result
    }
}
