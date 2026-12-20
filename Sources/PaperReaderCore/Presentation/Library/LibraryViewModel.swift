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
    @Published public private(set) var searchMatches: [String: LibraryTextMatch] = [:]
    public var fullTextSnippetsByPaperID: [String: String] { searchMatches.mapValues(\.snippet) }
    @Published public var filterCriteria = LibraryFilterCriteria()
    @Published public private(set) var isLoading = false
    @Published private(set) var listLoadFailed = false
    @Published public var isImportingIdentifier = false
    @Published private(set) var importProgress: String?
    @Published private(set) var enrichingPaperIDs: Set<String> = []
    public var isEnrichingPaperID: String? { enrichingPaperIDs.first }
    @Published public var editingMetadataItem: PaperLibraryItem?
    @Published public private(set) var availableProjects: [ResearchProject] = []
    @Published public private(set) var selectedPaperProjects: [ResearchProject] = []
    @Published public var statusNoticeMessage: String?
    @Published public var errorMessage: String?
    @Published public var selectedFolderID: String? = nil
    @Published public var selectedPaperID: String? {
        didSet {
            if oldValue != selectedPaperID {
                selectedPaperProjectsToken = UUID()
                selectedPaperProjects = []
            }
        }
    }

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
    private var refreshRequestToken = UUID()
    private var filterRequestToken = UUID()
    private var loadingCount = 0
    private var noticeTask: Task<Void, Never>?
    private var selectedPaperProjectsToken = UUID()
    private var readingStatusUpdateTokens: [String: UUID] = [:]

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

    var showsTagFilter: Bool { filterCriteria.selectedTag != nil || !availableTags.isEmpty }

    func clearFilters() {
        filterCriteria = LibraryFilterCriteria(
            includeFullTextSearch: filterCriteria.includeFullTextSearch, sortOrder: filterCriteria.sortOrder
        )
    }

    private func beginLoading() {
        loadingCount += 1
        isLoading = true
    }

    private func endLoading() {
        loadingCount -= 1
        isLoading = loadingCount > 0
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
        beginLoading()
        defer { endLoading() }

        do {
            try await refreshItems()
            await refreshProjects()
            await refreshSelectedPaperProjects()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func importPDF(from url: URL) async {
        await importPDF(from: url, targetFolderID: selectedFolderID)
    }

    public func importPDF(from url: URL, targetFolderID: String?) async {
        beginLoading()
        defer { endLoading() }

        do {
            let paper = try await importPaperUseCase.execute(sourceURL: url, targetFolderID: targetFolderID)
            try await refreshItems(preferredSelectionID: paper.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 批量导入 PDF。逐个导入，全部完成后统一刷新列表；
    /// 若有文件失败，把失败文件名汇总成一条中文提示写入 errorMessage。
    public func importPDFs(from urls: [URL]) async {
        await importPDFs(from: urls, targetFolderID: selectedFolderID)
    }

    /// 显式传入 nil 代表用户拖到了「全部论文」，与“没有指定目标”区分开。
    public func importPDFs(from urls: [URL], targetFolderID: String?) async {
        guard !urls.isEmpty else {
            return
        }

        beginLoading()
        defer { endLoading() }

        var failures: [(fileName: String, message: String)] = []
        var lastImportedPaperID: String?
        defer { importProgress = nil }
        for (index, url) in urls.enumerated() {
            guard !Task.isCancelled else { break }
            importProgress = "导入中 \(index + 1)/\(urls.count)"
            do {
                let paper = try await importPaperUseCase.execute(sourceURL: url, targetFolderID: targetFolderID)
                lastImportedPaperID = paper.id
            } catch is CancellationError {
                break
            } catch {
                failures.append((url.lastPathComponent, error.localizedDescription))
            }
        }

        do {
            try await refreshItems(preferredSelectionID: lastImportedPaperID)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        guard !Task.isCancelled else { return }
        if failures.count == 1, let single = failures.first {
            errorMessage = single.message
        } else if !failures.isEmpty {
            let fileNames = failures.map(\.fileName).joined(separator: "、")
            errorMessage = "\(failures.count) 个文件未导入（可能已存在或无效）：\(fileNames)"
        } else {
            showStatusNotice("已导入 \(urls.count) 篇论文")
        }
    }

    public func importFromIdentifier(_ identifier: String) async -> Bool {
        await importFromIdentifier(identifier, targetFolderID: selectedFolderID)
    }

    public func importFromIdentifier(_ identifier: String, targetFolderID: String?) async -> Bool {
        guard !isImportingIdentifier, let importPaperFromIdentifierUseCase else { return false }
        isImportingIdentifier = true
        defer { isImportingIdentifier = false }

        do {
            let paper = try await importPaperFromIdentifierUseCase.execute(
                input: identifier,
                targetFolderID: targetFolderID
            )
            if Task.isCancelled {
                // 已完成入库的文件仍需刷新，不让迟到的回调关闭下一张导入表单。
                Task { [weak self] in await self?.load() }
                return true
            }
            try await refreshItems(preferredSelectionID: paper.id)
            showStatusNotice("已导入「\(paper.title)」")
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard !Task.isCancelled else { return false }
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

        beginLoading()
        defer { endLoading() }

        var failures: [String] = []
        var imported = 0
        defer { importProgress = nil }
        for (index, url) in urls.enumerated() {
            guard !Task.isCancelled else { break }
            importProgress = "添加附件 \(index + 1)/\(urls.count)"
            do {
                _ = try await importSupplementaryAttachmentUseCase.execute(paperID: paperID, sourceURL: url)
                imported += 1
            } catch {
                failures.append("\(url.lastPathComponent) · \(error.localizedDescription)")
            }
        }
        if imported > 0 {
            NotificationCenter.default.post(
                name: .paperReaderAttachmentsDidChange,
                object: nil,
                userInfo: ["paperID": paperID]
            )
            do { try await refreshItems() } catch { failures.append(error.localizedDescription) }
        }
        if !failures.isEmpty {
            errorMessage = failures.joined(separator: "\n")
        } else if imported > 0 {
            showStatusNotice("已添加 \(imported) 个附件")
        }
    }

    func renamePaper(_ paperID: String, newTitle: String) async {
        do {
            let updated = try await renamePaperUseCase.execute(paperID: paperID, newTitle: newTitle)
            NotificationCenter.default.post(
                name: .paperReaderPaperMetadataDidChange,
                object: nil,
                userInfo: ["paperID": updated.id, "title": updated.title]
            )
            try await refreshItems()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 删除论文。如果被项目引用会显示引用信息，其他错误也会提示用户。
    @discardableResult
    func deletePaper(_ paperID: String) async -> Bool {
        filterTask?.cancel()
        filterTask = nil
        do {
            try await deletePaperUseCase.execute(paperID: paperID)
            let wasSelected = selectedPaperID == paperID
            let deletedIndex = items.firstIndex { $0.paper.id == paperID }
            filterRequestToken = UUID()
            searchMatches.removeValue(forKey: paperID)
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
            scheduleFilterRefresh()
            NotificationCenter.default.post(name: .paperReaderProjectsDidChange, object: nil)
            await refreshProjects()
            await refreshSelectedPaperProjects()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func setReadingStatus(paperID: String, status: PaperReadingStatus) async {
        guard let updatePaperReadingStatusUseCase else { return }
        let existingItem = allItems.first(where: { $0.paper.id == paperID })
            ?? items.first(where: { $0.paper.id == paperID })
        let previousPaper = existingItem?.paper
        if previousPaper?.readingStatus == status {
            return
        }

        let token = UUID()
        readingStatusUpdateTokens[paperID] = token
        applyReadingStatusLocally(paperID: paperID, status: status)

        do {
            let updatedPaper = try await updatePaperReadingStatusUseCase.execute(paperID: paperID, status: status)
            guard readingStatusUpdateTokens[paperID] == token else { return }
            readingStatusUpdateTokens.removeValue(forKey: paperID)
            applyPaperLocally(updatedPaper)
            if filterCriteria.readingStatusFilter != nil {
                do { try await applyFilters() }
                catch is CancellationError { return }
                catch { errorMessage = error.localizedDescription }
            }
        } catch {
            guard readingStatusUpdateTokens[paperID] == token else { return }
            readingStatusUpdateTokens.removeValue(forKey: paperID)

            if let previousPaper {
                applyPaperLocally(previousPaper)
            } else {
                try? await refreshItems()
            }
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
            let updated = try await updatePaperMetadataUseCase.execute(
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
            NotificationCenter.default.post(
                name: .paperReaderPaperMetadataDidChange,
                object: nil,
                userInfo: ["paperID": updated.id, "title": updated.title]
            )
            try await refreshItems()
            showStatusNotice("题录信息已更新")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func previewMetadata(_ draft: Paper, query: String?) async throws -> Paper {
        guard let enrichPaperMetadataUseCase else { throw AppError.validation("题录补全服务不可用。") }
        return try await enrichPaperMetadataUseCase.preview(draft: draft, queryOverride: query)
    }

    func enrichMetadata(paperID: String, queryOverride: String? = nil) async -> Paper? {
        guard let enrichPaperMetadataUseCase, enrichingPaperIDs.insert(paperID).inserted else { return nil }
        defer { enrichingPaperIDs.remove(paperID) }
        do {
            let result = try await enrichPaperMetadataUseCase.execute(
                paperID: paperID,
                queryOverride: queryOverride,
                overwriteExisting: queryOverride != nil
            )
            NotificationCenter.default.post(
                name: .paperReaderPaperMetadataDidChange,
                object: nil,
                userInfo: ["paperID": result.paper.id, "title": result.paper.title]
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
        filterTask = Task { [weak self] in
            do {
                if self?.filterCriteria.searchQuery.isEmpty == false {
                    try await Task.sleep(for: .milliseconds(140))
                }
                try Task.checkCancellation()
                try await self?.applyFilters()
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self?.errorMessage = error.localizedDescription }
            }
        }
    }

    func submittedSearchItem() async -> PaperLibraryItem? {
        guard !listLoadFailed else { return nil }
        let criteria = filterCriteria
        let token = refreshRequestToken
        filterTask?.cancel()
        do {
            guard try await applyFilters() else { return nil }
            guard criteria == filterCriteria, token == refreshRequestToken else { return nil }
            return selectedItem
        } catch is CancellationError {
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    private func applyFilters(preferredSelectionID: String? = nil) async throws -> Bool {
        let token = refreshRequestToken
        let request = UUID()
        filterRequestToken = request
        let criteria = filterCriteria
        let source = allItems
        let result = try await searchLibraryUseCase?.execute(items: source, criteria: criteria)
            ?? LibrarySearchResult(items: source)
        try Task.checkCancellation()
        guard request == filterRequestToken, token == refreshRequestToken, criteria == filterCriteria else { return false }
        items = result.items
        papers = items.map(\.paper)
        searchMatches = result.matches
        selectedPaperID = Self.resolveSelection(currentID: selectedPaperID, in: items, preferredID: preferredSelectionID)
        return true
    }

    @discardableResult
    func deleteSupplementaryAttachment(_ attachment: Attachment) async -> Bool {
        filterTask?.cancel()
        filterTask = nil
        do {
            try await deleteSupplementaryAttachmentUseCase.execute(
                paperID: attachment.paperID,
                attachmentID: attachment.id
            )
            NotificationCenter.default.post(
                name: .paperReaderAttachmentsDidChange,
                object: nil,
                userInfo: [
                    "paperID": attachment.paperID,
                    "deletedAttachmentID": attachment.id
                ]
            )
            try await refreshItems()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func selectFolder(_ folderID: String?) async {
        guard !Task.isCancelled else { return }
        filterTask?.cancel()
        filterTask = nil
        let previousSelection = selectedPaperID
        if selectedFolderID != folderID {
            selectedFolderID = folderID
            selectedPaperID = nil
            searchMatches = [:]
            items = []
            allItems = []
            papers = []
        }
        beginLoading()
        defer { endLoading() }
        do {
            try await refreshItems(preferredSelectionID: previousSelection)
        } catch is CancellationError {
            return
        } catch {
            if selectedFolderID == folderID {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func applyReadingStatusLocally(paperID: String, status: PaperReadingStatus) {
        allItems = Self.updatingPaper(in: allItems, paperID: paperID) { paper in
            var copy = paper
            copy.readingStatus = status
            return copy
        }
        items = Self.updatingPaper(in: items, paperID: paperID) { paper in
            var copy = paper
            copy.readingStatus = status
            return copy
        }
        papers = items.map(\.paper)
    }

    private func applyPaperLocally(_ paper: Paper) {
        allItems = Self.updatingPaper(in: allItems, paperID: paper.id) { _ in paper }
        items = Self.updatingPaper(in: items, paperID: paper.id) { _ in paper }
        papers = items.map(\.paper)
    }

    private nonisolated static func updatingPaper(
        in source: [PaperLibraryItem],
        paperID: String,
        transform: (Paper) -> Paper
    ) -> [PaperLibraryItem] {
        source.map { item in
            guard item.paper.id == paperID else { return item }
            return PaperLibraryItem(
                paper: transform(item.paper),
                paperAttachment: item.paperAttachment,
                supplementaryAttachments: item.supplementaryAttachments,
                readerState: item.readerState
            )
        }
    }

    private func refreshItems(preferredSelectionID: String? = nil) async throws {
        filterTask?.cancel()
        filterTask = nil
        let token = UUID()
        refreshRequestToken = token
        let targetFolderID = selectedFolderID
        let loadedItems: [PaperLibraryItem]
        do {
            loadedItems = try await listPapersInFolderUseCase.execute(folderID: targetFolderID)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard !Task.isCancelled, refreshRequestToken == token, selectedFolderID == targetFolderID else { return }
            listLoadFailed = allItems.isEmpty
            throw error
        }
        try Task.checkCancellation()
        guard refreshRequestToken == token, selectedFolderID == targetFolderID else { return }
        // 文件夹加载期间也可能继续输入，丢弃基于旧列表排队的过滤任务。
        filterTask?.cancel()
        refreshRequestToken = UUID()
        listLoadFailed = false
        allItems = loadedItems
        try await applyFilters(preferredSelectionID: preferredSelectionID)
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
        guard selectedPaperProjectsToken == token, selectedPaperID == paperID else {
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
        noticeTask?.cancel()
        statusNoticeMessage = text
        noticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled, self?.statusNoticeMessage == text {
                self?.statusNoticeMessage = nil
            }
        }
    }
}
