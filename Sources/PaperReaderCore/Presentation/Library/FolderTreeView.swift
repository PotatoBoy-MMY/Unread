//
//  FolderTreeView.swift
//  PaperReaderCore
//
//  作用：侧边栏文件夹树视图，递归渲染 FolderTreeNodeView，支持展开/折叠、新建/删除/重命名文件夹，以及接收被拖入的论文。
//  运行：在 RootView 侧边栏中作为 ScrollView 的子视图被加载。
//  输入：FolderTreeViewModel 作为 ObservedObject 传入，主题 tokens 用于控制精美的主题外观。
//  输出：触发文件夹树节点渲染和拖拽落点处理，向用户提供响应式的操作反馈。
//  注意事项：同时支持 UTType.fileURL（从外部直接拖入 PDF 文件导入）与 UTType.text（内部拖拽论文 ID 归类），按 Option 键拖拽可保留在原文件夹。
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 文件夹树每一层的缩进步长。递归缩进 = depth * step + PaperSpacing.xs。
private let folderIndentPerDepth: CGFloat = 16

struct FolderTreeView: View {
    @ObservedObject var viewModel: FolderTreeViewModel
    let tokens: ThemeTokens
    @State private var newFolderParentID: String?
    @State private var isCreatingFolder = false
    @State private var newFolderName = ""
    @State private var isAllPapersDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            allPapersRow()

            ForEach(viewModel.rootFolders) { node in
                FolderTreeNodeView(
                    node: node,
                    viewModel: viewModel,
                    tokens: tokens,
                    depth: 0
                )
            }

            newFolderButton()
        }
    }

    // MARK: - 全部论文行

    private func allPapersRow() -> some View {
        Button {
            viewModel.selectedFolderID = nil
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "tray.full")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 16)
                Text("全部论文")
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(viewModel.selectedFolderID == nil ? tokens.textPrimary : tokens.textSecondary)
            .padding(.leading, 12)
            .padding(.vertical, 5)
            .modifier(SidebarGlassRow(tokens: tokens, isSelected: viewModel.selectedFolderID == nil, isTargeted: isAllPapersDropTargeted))
            .overlay {
                if isAllPapersDropTargeted {
                    Capsule(style: .continuous)
                        .strokeBorder(tokens.accent, lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(.plain)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isAllPapersDropTargeted) { providers in
            let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
            guard !fileProviders.isEmpty else { return false }
            DroppedFileURLLoader.loadFileURLs(from: fileProviders) { urls in
                let pdfURLs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
                guard !pdfURLs.isEmpty else { return }
                viewModel.onPDFsDropped?(pdfURLs, nil)
            }
            return true
        }
        .accessibilityLabel("全部论文")
        .accessibilityAddTraits(viewModel.selectedFolderID == nil ? .isSelected : [])
    }

    // MARK: - 新建文件夹按钮

    private func newFolderButton() -> some View {
        Button {
            newFolderParentID = nil
            newFolderName = ""
            isCreatingFolder = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 16)
                Text("新建文件夹")
                    .font(.caption.weight(.medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(tokens.textSecondary)
            .padding(.leading, 12)
            .padding(.vertical, 4)
            .modifier(SidebarGlassRow(tokens: tokens))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("新建文件夹")
        .paperTextInputDialog(
            "新建文件夹",
            systemImage: "folder.badge.plus",
            placeholder: "文件夹名称",
            text: $newFolderName,
            isPresented: $isCreatingFolder,
            confirmTitle: "创建",
            cancelTitle: "取消"
        ) { name in
            Task {
                await viewModel.createFolder(name: name, parentID: newFolderParentID)
            }
        }
    }
}

// MARK: - 文件夹节点视图（递归）

struct FolderTreeNodeView: View {
    let node: FolderTreeNode
    @ObservedObject var viewModel: FolderTreeViewModel
    let tokens: ThemeTokens
    let depth: Int

    @State private var isRenaming = false
    @State private var renameText = ""
    @State private var isShowingDeleteConfirmation = false
    @State private var isCreatingSubfolder = false
    @State private var newSubfolderName = ""
    @State private var isTargeted = false
    @FocusState private var isRenameFieldFocused: Bool

    private var isExpanded: Bool {
        viewModel.expandedFolderIDs.contains(node.id)
    }

    private var isSelected: Bool {
        viewModel.selectedFolderID == node.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            folderRow()
            if isExpanded {
                ForEach(node.children) { child in
                    FolderTreeNodeView(
                        node: child,
                        viewModel: viewModel,
                        tokens: tokens,
                        depth: depth + 1
                    )
                }
            }
        }
    }

    private func folderRow() -> some View {
        HStack(spacing: 6) {
            // 展开/折叠箭头
            Button {
                viewModel.toggleExpanded(node.id)
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 14, height: 20)
            }
            .buttonStyle(.plain)
            .foregroundStyle(tokens.textSecondary)
            .opacity(viewModel.hasChildren(node.id) ? 1 : 0.3)
            .accessibilityLabel(isExpanded ? "收起文件夹" : "展开文件夹")

            // 文件夹图标 + 名称
            if isRenaming {
                TextField("文件夹名称", text: $renameText, onCommit: commitRename)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .frame(maxWidth: .infinity)
                    .focused($isRenameFieldFocused)
                    .onExitCommand { cancelRename() }
                    .onChange(of: isRenameFieldFocused) { isFocused in
                        if !isFocused && isRenaming {
                            commitRename()
                        }
                    }
            } else {
                Button {
                    viewModel.selectedFolderID = node.id
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 16)
                        Text(node.folder.name)
                            .font(.body.weight(isSelected ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(isSelected ? tokens.textPrimary : tokens.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("文件夹：\(node.folder.name)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.leading, CGFloat(depth) * folderIndentPerDepth + PaperSpacing.xs)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .modifier(SidebarGlassRow(tokens: tokens, isSelected: isSelected, isTargeted: isTargeted))
        .overlay {
            if isTargeted {
                Capsule(style: .continuous)
                    .strokeBorder(tokens.accent, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(
            of: [UTType.fileURL.identifier, UTType.text.identifier],
            isTargeted: $isTargeted
        ) { providers in
            let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
            if !fileProviders.isEmpty {
                DroppedFileURLLoader.loadFileURLs(from: fileProviders) { urls in
                    let pdfURLs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
                    guard !pdfURLs.isEmpty else { return }
                    viewModel.onPDFsDropped?(pdfURLs, node.id)
                }
                return true
            }

            guard let provider = providers.first else { return false }
            let sourceID = NSEvent.modifierFlags.contains(.option) ? nil : viewModel.selectedFolderID
            _ = provider.loadObject(ofClass: NSString.self) { nsString, _ in
                if let paperID = nsString as? String {
                    Task {
                        await viewModel.movePaper(
                            paperID: paperID,
                            fromFolderID: sourceID,
                            toFolderID: node.id
                        )
                    }
                }
            }
            return true
        }
        .contextMenu {
            Button("新建子文件夹") {
                newSubfolderName = ""
                isCreatingSubfolder = true
            }
            Button("重命名") {
                renameText = node.folder.name
                isRenaming = true
                DispatchQueue.main.async {
                    isRenameFieldFocused = true
                }
            }
            Divider()
            Button("删除", role: .destructive) {
                isShowingDeleteConfirmation = true
            }
        }
        .paperTextInputDialog(
            "新建子文件夹",
            systemImage: "folder.badge.plus",
            placeholder: "文件夹名称",
            text: $newSubfolderName,
            isPresented: $isCreatingSubfolder,
            confirmTitle: "创建",
            cancelTitle: "取消"
        ) { name in
            Task {
                await viewModel.createFolder(name: name, parentID: node.id)
            }
        }
        .destructiveConfirm(
            "确定要删除「\(node.folder.name)」吗？",
            message: "子文件夹和论文关联将被一并删除。",
            isPresented: $isShowingDeleteConfirmation
        ) {
            Task { await viewModel.deleteFolder(id: node.id) }
        }
    }

    private func commitRename() {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        isRenaming = false
        isRenameFieldFocused = false
        guard !trimmed.isEmpty, trimmed != node.folder.name else {
            return
        }
        Task {
            await viewModel.renameFolder(id: node.id, newName: trimmed)
        }
    }

    private func cancelRename() {
        renameText = node.folder.name
        isRenaming = false
        isRenameFieldFocused = false
    }
}
