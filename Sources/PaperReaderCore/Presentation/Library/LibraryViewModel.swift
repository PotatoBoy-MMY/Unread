//
//  LibraryViewModel.swift
//  PaperReaderCore
//
//  作用：论文库主视图模型，负责论文及附件列表加载、文件夹过滤、条目选中状态、元数据与 FTS5 全文检索、阅读状态切换、题录编辑/补全及文献导出。
//  运行：由 RootView 创建并持有，传入 LibraryView 使用。
//  输入：用户导入 PDF/URL/arXiv/DOI 操作、搜索筛选条件、条目选中事件与题录编辑事件。
//  输出：过滤排序后的 PaperLibraryItem 展示列表、当前选中论文、检索命中片段与操作提示。
//  注意事项：在具体文件夹视图下导入/拖入 PDF 会直接归属该文件夹；重复 PDF 跨文件夹拖入时复用唯一物理文件；全库搜索可切换是否包含 FTS5 正文索引。
//

import Foundation

@MainActor
public final class LibraryViewModel: ObservableObject {
    @Published public private(set) var allItems: [PaperLibraryItem] = []
    @Published public private(set) var papers: [Paper] = []
    @Published public private(set) var items: [PaperLibraryItem] = []
    @Published public private(set) var fullTextSnippetsByPaperID: [String: String] = [:]
    @Published public var filterCriteria = LibraryFilterCriteria()
    @Published public private(set) var isLoading = false
    @Published public var isImportingIdentifier = false
    @Published public private(set) var isEnrichingPaperID: String?
    @Published public var editingMetadataItem: PaperLibraryItem?
    @Published public private(set) var availableProjects: [ResearchProject] = []
    @Published public private(set) var selectedPaperProjects: [ResearchProject] = []
    @Published public var statusNoticeMessage: String?
    @Published public var errorMessage: String?
    @Published public var selectedFolderID: String? = nil
    @Published public var selectedPaperID: String?

    private let listPapersUseCase: ListPapersUseCase
    private let listPaperItemsUseCase: ListPaperItemsUseCase
    private let listPapersInFolderUseCase: ListPapersInFolderUseCase
    private let importPaperUseCase: ImportPaperUseCase
    private let importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase
    private let renamePaperUseCase: RenamePaperUseCase
    private let deletePaperUseCase: DeletePaperUseCase
    private let deleteSupplementaryAttachmentUseCase: DeleteSupplementaryAttachmentUseCase
    private let updatePaperMetadataUseCase: UpdatePaperMetadataUseCase?
    private let updatePaperReadingStatusUseCase: UpdatePaperReadingStatusUseCase?
    private let enrichPaperMetadataUseCase: EnrichPaperMetadataUseCase?
    private let importPaperFromIdentifierUseCase: ImportPaperFromIdentifierUseCase?
    private let exportLibraryUseCase: ExportLibraryUseCase?
    private let searchLibraryUseCase: SearchLibraryUseCase?
    private let removePaperFromFolderUseCase: RemovePaperFromFolderUseCase?
    private let listProjectsUseCase: ListProjectsUseCase?
    private let addPapersToProjectUseCase: AddPapersToProjectUseCase?
    private let resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase?
    private var filterTask: Task<Void, Never>?
    private var selectedPaperProjectsToken = UUID()

    public init(
        listPapersUseCase: ListPapersUseCase,
        listPaperItemsUseCase: ListPaperItemsUseCase,
        listPapersInFolderUseCase: ListPapersInFolderUseCase,
        importPaperUseCase: ImportPaperUseCase,
        importSupplementaryAttachmentUseCase: ImportSupplementaryAttachmentUseCase,
        renamePaperUseCase: RenamePaperUseCase,
        deletePaperUseCase: DeletePaperUseCase,
        deleteSupplementaryAttachmentUseCase: DeleteSupplementaryAttachmentUseCase,
        updatePaperMetadataUseCase: UpdatePaperMetadataUseCase? = nil,
        updatePaperReadingStatusUseCase: UpdatePaperReadingStatusUseCase? = nil,
        enrichPaperMetadataUseCase: EnrichPaperMetadataUseCase? = nil,
        importPaperFromIdentifierUseCase: ImportPaperFromIdentifierUseCase? = nil,
        exportLibraryUseCase: ExportLibraryUseCase? = nil,
        searchLibraryUseCase: SearchLibraryUseCase? = nil,
        removePaperFromFolderUseCase: RemovePaperFromFolderUseCase? = nil,
        listProjectsUseCase: ListProjectsUseCase? = nil,
        addPapersToProjectUseCase: AddPapersToProjectUseCase? = nil,
        resolveReaderProjectContextUseCase: ResolveReaderProjectContextUseCase? = nil
    ) {
        self.listPapersUseCase = listPapersUseCase
        self.listPaperItemsUseCase = listPaperItemsUseCase
        self.listPapersInFolderUseCase = listPapersInFolderUseCase
        self.importPaperUseCase = importPaperUseCase
        self.importSupplementaryAttachmentUseCase = importSupplementaryAttachmentUseCase
        self.renamePaperUseCase = renamePaperUseCase
        self.deletePaperUseCase = deletePaperUseCase
        self.deleteSupplementaryAttachmentUseCase = deleteSupplementaryAttachmentUseCase
        self.updatePaperMetadataUseCase = updatePaperMetadataUseCase
        self.updatePaperReadingStatusUseCase = updatePaperReadingStatusUseCase
        self.enrichPaperMetadataUseCase = enrichPaperMetadataUseCase
        self.importPaperFromIdentifierUseCase = importPaperFromIdentifierUseCase
        self.exportLibraryUseCase = exportLibraryUseCase
        self.searchLibraryUseCase = searchLibraryUseCase
        self.removePaperFromFolderUseCase = removePaperFromFolderUseCase
        self.listProjectsUseCase = listProjectsUseCase
        self.addPapersToProjectUseCase = addPapersToProjectUseCase
        self.resolveReaderProjectContextUseCase = resolveReaderProjectContextUseCase
    }

    var availableTags: [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for item in allItems {
            for tag in item.paper.tags {
                let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else {
                    continue
                }
                result.append(trimmed)
            }
        }
        return result.sorted()
    }

    var selectedItem: PaperLibraryItem? {
        guard let selectedPaperID else { return nil }
        return items.first { $0.paper.id == selectedPaperID }
    }

    func selectPaper(_ paperID: String?) {
        selectedPaperID = paperID
    }

    nonisolated static func resolveSelection(
        currentID: String?,
        in items: [PaperLibraryItem],
        preferredID: String? = nil
    ) -> String? {
        if let preferredID, items.contains(where: { $0.paper.id == preferredID }) {
            return preferredID
        }
        if let currentID, items.contains(where: { $0.paper.id == currentID }) {
            return currentID
        }
        return items.first?.paper.id
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }

        do {
            try await refreshItems()
            await refreshProjects()
            await refreshSelectedPaperProjects()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func importPDF(from url: URL, targetFolderID: String? = nil) async {
        let destinationFolderID = targetFolderID ?? selectedFolderID
        isLoading = true
        defer { isLoading = false }

        do {
            let paper = try await importPaperUseCase.execute(sourceURL: url, targetFolderID: destinationFolderID)
            try await refreshItems(preferredSelectionID: paper.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 批量导入 PDF。逐个导入，全部完成后统一刷新列表；
    /// 若有文件失败，把失败文件名汇总成一条中文提示写入 errorMessage。
    public func importPDFs(from urls: [URL], targetFolderID: String? = nil) async {
        guard !urls.isEmpty else {
            return
        }

        let destinationFolderID = targetFolderID ?? selectedFolderID
        isLoading = true
        defer { isLoading = false }

        var failures: [(fileName: String, message: String)] = []
        var lastImportedPaperID: String?
        for url in urls {
            do {
                let paper = try await importPaperUseCase.execute(sourceURL: url, targetFolderID: destinationFolderID)
                lastImportedPaperID = paper.id
            } catch {
                failures.append((url.lastPathComponent, error.localizedDescription))
            }
        }

        do {
            try await refreshItems(preferredSelectionID: lastImportedPaperID)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        if failures.count == 1, let single = failures.first {
            errorMessage = single.message
        } else if !failures.isEmpty {
            let fileNames = failures.map(\.fileName).joined(separator: "、")
            errorMessage = "\(failures.count) 个文件未导入（可能已存在或无效）：\(fileNames)"
        } else {
            showStatusNotice("已导入 \(urls.count) 篇论文")
        }
    }

    public func importFromIdentifier(_ identifier: String, targetFolderID: String? = nil) async -> Bool {
        guard let importPaperFromIdentifierUseCase else { return false }
        let destinationFolderID = targetFolderID ?? selectedFolderID
        isImportingIdentifier = true
        defer { isImportingIdentifier = false }

        do {
            let paper = try await importPaperFromIdentifierUseCase.execute(
                input: identifier,
                targetFolderID: destinationFolderID
            )
            try await refreshItems(preferredSelectionID: paper.id)
            showStatusNotice("已导入「\(paper.title)」")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func removePaperFromCurrentFolder(_ paperID: String) async {
        guard let folderID = selectedFolderID,
              let removePaperFromFolderUseCase else {
            return
        }
        do {
            try await removePaperFromFolderUseCase.execute(
                paperID: paperID,
                folderID: folderID,
                includeSubfolders: true
            )
            try await refreshItems()
            showStatusNotice("已从当前文件夹移除（文件仍保留在全部论文中）")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importSupplementaryAttachments(for paperID: String, urls: [URL]) async {
        guard !urls.isEmpty else {
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            for url in urls {
                _ = try await importSupplementaryAttachmentUseCase.execute(paperID: paperID, sourceURL: url)
            }
            try await refreshItems()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renamePaper(_ paperID: String, newTitle: String) async {
        do {
            _ = try await renamePaperUseCase.execute(paperID: paperID, newTitle: newTitle)
            try await refreshItems()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 删除论文。如果被项目引用会显示引用信息，其他错误也会提示用户。
    @discardableResult
    func deletePaper(_ paperID: String) async -> Bool {
        let wasSelected = selectedPaperID == paperID
        let deletedIndex = items.firstIndex { $0.paper.id == paperID }
        do {
            try await deletePaperUseCase.execute(paperID: paperID)
            allItems.removeAll { $0.paper.id == paperID }
            items.removeAll { $0.paper.id == paperID }
            papers.removeAll { $0.id == paperID }
            var fallbackID: String?
            if wasSelected, let deletedIndex, !items.isEmpty {
                fallbackID = deletedIndex < items.count ? items[deletedIndex].paper.id : items.last?.paper.id
            }
            selectedPaperID = Self.resolveSelection(
                currentID: selectedPaperID,
                in: items,
                preferredID: fallbackID
            )
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
            await refreshProjects()
            await refreshSelectedPaperProjects()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func setReadingStatus(paperID: String, status: PaperReadingStatus) async {
        guard let updatePaperReadingStatusUseCase else { return }
        do {
            _ = try await updatePaperReadingStatusUseCase.execute(paperID: paperID, status: status)
            try await refreshItems()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateMetadata(
        paperID: String,
        title: String,
        authors: [String],
        year: Int?,
        venue: String?,
        doi: String?,
        abstract: String?,
        tags: [String],
        readingStatus: PaperReadingStatus
    ) async -> Bool {
        guard let updatePaperMetadataUseCase else { return false }
        do {
            _ = try await updatePaperMetadataUseCase.execute(
                paperID: paperID,
                title: title,
                authors: authors,
                year: year,
                venue: venue,
                doi: doi,
                abstract: abstract,
                tags: tags,
                readingStatus: readingStatus
            )
            try await refreshItems()
            showStatusNotice("题录信息已更新")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func enrichMetadata(paperID: String, queryOverride: String? = nil) async -> Paper? {
        guard let enrichPaperMetadataUseCase else { return nil }
        isEnrichingPaperID = paperID
        defer { isEnrichingPaperID = nil }
        do {
            let result = try await enrichPaperMetadataUseCase.execute(
                paperID: paperID,
                queryOverride: queryOverride,
                overwriteExisting: queryOverride != nil
            )
            try await refreshItems()
            showStatusNotice("已通过 \(result.sourceName) 补全题录")
            return result.paper
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func exportBibTeX(to destinationURL: URL) {
        guard let exportLibraryUseCase else { return }
        do {
            let targetPapers = items.map(\.paper)
            try exportLibraryUseCase.exportBibTeX(papers: targetPapers, to: destinationURL)
            showStatusNotice("已导出 \(targetPapers.count) 条 BibTeX 文献")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func exportObsidianVault(to directoryURL: URL) async {
        guard let exportLibraryUseCase else { return }
        do {
            let targetPapers = items.map(\.paper)
            let count = try await exportLibraryUseCase.exportObsidianVault(papers: targetPapers, to: directoryURL)
            showStatusNotice("已导出 \(count) 篇 Obsidian Markdown 笔记")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func scheduleFilterRefresh() {
        filterTask?.cancel()
        let criteriaSnapshot = filterCriteria
        let sourceSnapshot = allItems
        filterTask = Task { [weak self, searchLibraryUseCase] in
            if !criteriaSnapshot.searchQuery.isEmpty {
                try? await Task.sleep(nanoseconds: 140_000_000)
            }
            guard !Task.isCancelled else { return }
            if let searchLibraryUseCase {
                do {
                    let result = try await searchLibraryUseCase.execute(items: sourceSnapshot, criteria: criteriaSnapshot)
                    guard !Task.isCancelled else { return }
                    self?.items = result.items
                    self?.papers = result.items.map(\.paper)
                    self?.fullTextSnippetsByPaperID = result.fullTextSnippetsByPaperID
                    self?.selectedPaperID = Self.resolveSelection(
                        currentID: self?.selectedPaperID,
                        in: result.items
                    )
                } catch {
                    self?.errorMessage = error.localizedDescription
                }
            } else {
                self?.items = sourceSnapshot
                self?.papers = sourceSnapshot.map(\.paper)
                self?.fullTextSnippetsByPaperID = [:]
                self?.selectedPaperID = Self.resolveSelection(
                    currentID: self?.selectedPaperID,
                    in: sourceSnapshot
                )
            }
        }
    }

    func deleteSupplementaryAttachment(_ attachment: Attachment) async {
        do {
            try await deleteSupplementaryAttachmentUseCase.execute(
                paperID: attachment.paperID,
                attachmentID: attachment.id
            )
            try await refreshItems()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func selectFolder(_ folderID: String?) async {
        selectedFolderID = folderID
        isLoading = true
        defer { isLoading = false }
        do {
            try await refreshItems()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshItems(preferredSelectionID: String? = nil) async throws {
        let loadedItems = try await listPapersInFolderUseCase.execute(folderID: selectedFolderID)
        allItems = loadedItems
        if let searchLibraryUseCase {
            let result = try await searchLibraryUseCase.execute(items: loadedItems, criteria: filterCriteria)
            items = result.items
            papers = result.items.map(\.paper)
            fullTextSnippetsByPaperID = result.fullTextSnippetsByPaperID
        } else {
            items = loadedItems
            papers = loadedItems.map(\.paper)
            fullTextSnippetsByPaperID = [:]
        }
        selectedPaperID = Self.resolveSelection(
            currentID: selectedPaperID,
            in: items,
            preferredID: preferredSelectionID
        )
    }

    public func refreshProjects() async {
        guard let listProjectsUseCase else { return }
        if let loaded = try? await listProjectsUseCase.execute() {
            availableProjects = loaded
        }
    }

    public func refreshSelectedPaperProjects() async {
        let token = UUID()
        selectedPaperProjectsToken = token
        guard let resolveReaderProjectContextUseCase, let paperID = selectedPaperID else {
            selectedPaperProjects = []
            return
        }
        let loaded = (try? await resolveReaderProjectContextUseCase.execute(
            paperID: paperID,
            requestedProjectID: nil
        )) ?? []
        guard selectedPaperProjectsToken == token else {
            return
        }
        selectedPaperProjects = loaded
    }

    public func addPaper(_ paperID: String, toProject project: ResearchProject) async {
        guard let addPapersToProjectUseCase else { return }
        do {
            if let resolveReaderProjectContextUseCase {
                let currentProjects = try await resolveReaderProjectContextUseCase.execute(
                    paperID: paperID,
                    requestedProjectID: nil
                )
                if currentProjects.contains(where: { $0.id == project.id }) {
                    showStatusNotice("已在「\(project.name)」中")
                    return
                }
            }
            try await addPapersToProjectUseCase.execute(projectID: project.id, paperIDs: [paperID])
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
            await refreshProjects()
            if selectedPaperID == paperID {
                await refreshSelectedPaperProjects()
            }
            showStatusNotice("已添加到「\(project.name)」")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func showStatusNotice(_ text: String) {
        statusNoticeMessage = text
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self?.statusNoticeMessage == text {
                self?.statusNoticeMessage = nil
            }
        }
    }
}
