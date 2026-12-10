//
//  PDFReaderRepresentable.swift
//  PaperReaderCore
//
//  作用：基于 AppKit PDFKit 的浅色模式 PDF 阅读器视图桥接，负责页面跳转、手势缩放、选区提取、高亮同步与点击命中、目录提取、页内查找、沉浸模式悬浮滚动条与右键退出沉浸模式菜单控制。
//  运行：由 ReaderView 在非暗色主题下挂载，并支持对比分屏视图复用。
//  输入：documentURL、页码/缩放/选区/清除选区/沉浸模式绑定，以及高亮批注列表、查找词和回调闭包（含退出沉浸模式回调）。
//  输出：渲染原生 PDF 页面与清洗后的高亮注解，回传选区文本、归一化矩形、点击命中高亮、大纲结构与查找匹配计数；沉浸模式下按滑动方向呈现可拖拽悬浮滚动条，并在右键菜单顶部提供退出入口。
//  注意事项：Coordinator 内所有触发 SwiftUI 状态更新的回调均需通过 DispatchQueue.main.async 异步派发以避免视图更新重入警告。
//

import PDFKit
import SwiftUI

struct PDFReaderRepresentable: NSViewRepresentable {
    let paperID: String
    let attachmentID: String?
    let documentURL: URL
    @Binding var currentPage: Int
    @Binding var pageCount: Int
    @Binding var zoomScale: Double
    @Binding var selectedContext: PDFSelectionContext?
    @Binding var selectionAnchorRect: CGRect?
    var annotations: [PaperAnnotation] = []
    var selectionClearToken: Int = 0
    var searchQuery: String = ""
    var searchNavigationToken: Int = 0
    var searchDirection: Int = 1
    var isImmersiveMode: Bool = false
    var onOutlineLoaded: ([PDFOutlineItem]) -> Void = { _ in }
    var onSearchMatchStateChanged: (Int, Int) -> Void = { _, _ in }
    var onAnnotationClicked: (String, CGRect) -> Void = { _, _ in }
    var onAnnotationDismissed: () -> Void = {}
    var onBlankSpaceClicked: (CGPoint) -> Void = { _ in }
    var onViewportScrolled: () -> Void = {}
    var onExitImmersiveMode: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> PDFView {
        let pdfView = KeyboardWheelPDFView()
        pdfView.autoScales = false
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .textBackgroundColor
        pdfView.onZoomScaleChanged = { zoomScale in
            context.coordinator.zoomScaleChanged(zoomScale)
        }
        pdfView.onPointerSelectionBegan = { [weak coordinator = context.coordinator] in
            coordinator?.pointerSelectionBegan() ?? 0
        }
        pdfView.onPointerSelectionEnded = { [weak coordinator = context.coordinator] token, isPrimaryMouseButtonDown in
            coordinator?.pointerSelectionEnded(token: token, isPrimaryMouseButtonDown: isPrimaryMouseButtonDown)
        }
        pdfView.onPointerSelectionCancelled = { [weak coordinator = context.coordinator] in
            coordinator?.pointerSelectionCancelled()
        }
        pdfView.onAnnotationClicked = { [weak coordinator = context.coordinator] annotationID, anchorRect in
            DispatchQueue.main.async {
                coordinator?.parent.onAnnotationClicked(annotationID, anchorRect)
            }
        }
        pdfView.onAnnotationDismissed = { [weak coordinator = context.coordinator] in
            DispatchQueue.main.async {
                coordinator?.parent.onAnnotationDismissed()
            }
        }
        pdfView.onBlankSpaceClicked = { [weak coordinator = context.coordinator] point in
            DispatchQueue.main.async {
                coordinator?.parent.onBlankSpaceClicked(point)
            }
        }
        pdfView.onViewportScrolled = { [weak coordinator = context.coordinator] in
            DispatchQueue.main.async {
                coordinator?.parent.onViewportScrolled()
            }
        }
        pdfView.onExitImmersiveMode = { [weak coordinator = context.coordinator] in
            DispatchQueue.main.async {
                coordinator?.parent.onExitImmersiveMode()
            }
        }
        context.coordinator.pdfView = pdfView
        pdfView.setImmersiveMode(isImmersiveMode)

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.pageChanged(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.selectionChanged(_:)),
            name: .PDFViewSelectionChanged,
            object: pdfView
        )

        return pdfView
    }

    func updateNSView(_ pdfView: PDFView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.pdfView = pdfView

        if context.coordinator.currentURL != documentURL {
            let document = PDFDocument(url: documentURL)
            pdfView.document = document
            context.coordinator.currentURL = documentURL
            context.coordinator.lastSyncedAnnotations = []
            context.coordinator.lastSelectionClearToken = selectionClearToken
            context.coordinator.lastSearchQuery = ""
            context.coordinator.searchMatches = []
            context.coordinator.currentMatchIndex = 0
            context.coordinator.resetPointerSelectionState()
            let nextPageCount = document?.pageCount ?? 0
            if pageCount != nextPageCount {
                DispatchQueue.main.async {
                    self.pageCount = nextPageCount
                }
            }

            let outline = document.map(Self.extractOutline(from:)) ?? []
            DispatchQueue.main.async {
                self.onOutlineLoaded(outline)
            }

            if let page = document?.page(at: currentPage) {
                pdfView.go(to: page)
            }
            context.coordinator.lastSyncedPage = currentPage
            context.coordinator.pendingReportedPage = nil
        }

        if let document = pdfView.document,
           currentPage >= 0,
           currentPage < document.pageCount,
           context.coordinator.lastSyncedPage != currentPage,
           let targetPage = document.page(at: currentPage) {
            // 仅在外部状态显式改页时跳转，避免滚动或页内查找期间异步回写尚未落地时把视图弹回旧页
            context.coordinator.lastSyncedPage = currentPage
            if pdfView.currentPage !== targetPage {
                pdfView.go(to: targetPage)
            }
        }

        if context.coordinator.lastSelectionClearToken != selectionClearToken {
            context.coordinator.lastSelectionClearToken = selectionClearToken
            context.coordinator.resetPointerSelectionState()
            pdfView.clearSelection()
        }

        if let document = pdfView.document {
            context.coordinator.syncAnnotationsIfNeeded(
                annotations,
                in: document,
                attachmentID: attachmentID,
                pdfView: pdfView
            )
            context.coordinator.syncSearchIfNeeded(
                query: searchQuery,
                navigationToken: searchNavigationToken,
                direction: searchDirection,
                in: pdfView,
                document: document
            )
        }

        if let pdfView = pdfView as? KeyboardWheelPDFView {
            pdfView.applyRelativeZoomScale(CGFloat(zoomScale))
        } else if zoomScale > 0, abs(pdfView.scaleFactor - zoomScale) > 0.01 {
            pdfView.autoScales = false
            pdfView.scaleFactor = zoomScale
        }

        pdfView.backgroundColor = .textBackgroundColor
        if let pdfView = pdfView as? KeyboardWheelPDFView {
            pdfView.setImmersiveMode(isImmersiveMode)
        }
    }

    private static func extractOutline(from document: PDFDocument) -> [PDFOutlineItem] {
        guard let root = document.outlineRoot else {
            return []
        }
        return extractOutlineChildren(from: root, document: document, level: 0)
    }

    private static func extractOutlineChildren(
        from node: PDFOutline,
        document: PDFDocument,
        level: Int
    ) -> [PDFOutlineItem] {
        guard level <= 5 else {
            return []
        }
        var result: [PDFOutlineItem] = []
        for idx in 0..<node.numberOfChildren {
            guard let child = node.child(at: idx) else {
                continue
            }
            let rawTitle = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let page = child.destination?.page ?? (child.action as? PDFActionGoTo)?.destination.page
            let pageIdx: Int
            if let page {
                let rawIndex = document.index(for: page)
                pageIdx = rawIndex == NSNotFound ? 0 : rawIndex
            } else {
                pageIdx = 0
            }
            let children = extractOutlineChildren(from: child, document: document, level: level + 1)
            if !rawTitle.isEmpty {
                result.append(PDFOutlineItem(
                    id: "\(level)-\(pageIdx)-\(idx)-\(rawTitle.prefix(24))",
                    title: rawTitle,
                    pageIndex: pageIdx,
                    level: level,
                    children: children
                ))
            }
        }
        return result
    }

    static func dismantleNSView(_ pdfView: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.resetPointerSelectionState()
        coordinator.pdfView = nil
        if let pdfView = pdfView as? KeyboardWheelPDFView {
            pdfView.tearDownGestureHandling()
            pdfView.onZoomScaleChanged = nil
            pdfView.onPointerSelectionBegan = nil
            pdfView.onPointerSelectionEnded = nil
            pdfView.onPointerSelectionCancelled = nil
            pdfView.onAnnotationClicked = nil
            pdfView.onAnnotationDismissed = nil
            pdfView.onExitImmersiveMode = nil
        }
        pdfView.document = nil
    }

    final class Coordinator: NSObject {
        var parent: PDFReaderRepresentable
        weak var pdfView: PDFView?
        var currentURL: URL?
        var lastSyncedPage: Int?
        var pendingReportedPage: Int?
        var lastSyncedAnnotations: [PaperAnnotation] = []
        var lastSelectionClearToken = 0
        var lastSearchQuery = ""
        var lastSearchNavigationToken = 0
        var searchMatches: [PDFSelection] = []
        var currentMatchIndex = 0
        var isApplyingSearchSelection = false
        private var selectionCommitGate = PDFSelectionCommitGate()
        private var selectionPublishGeneration: UInt64 = 0

        var isPointerSelecting: Bool {
            selectionCommitGate.isPointerSelecting
        }

        init(parent: PDFReaderRepresentable) {
            self.parent = parent
        }

        @MainActor
        func syncAnnotationsIfNeeded(
            _ annotations: [PaperAnnotation],
            in document: PDFDocument,
            attachmentID: String?,
            pdfView: PDFView
        ) {
            let filtered = annotations.compactMap { item -> PaperAnnotation? in
                guard attachmentID == nil || item.attachmentID == attachmentID else {
                    return nil
                }
                let sanitizedRects = NormalizedPDFRect.sanitizedHighlightRects(item.rects)
                guard !sanitizedRects.isEmpty else {
                    return nil
                }
                var copy = item
                copy.rects = sanitizedRects
                return copy
            }
            guard filtered != lastSyncedAnnotations else {
                return
            }
            lastSyncedAnnotations = filtered

            for pageIndex in 0..<document.pageCount {
                guard let page = document.page(at: pageIndex) else {
                    continue
                }
                for existing in page.annotations where existing.userName?.hasPrefix("paperreader:") == true {
                    page.removeAnnotation(existing)
                }
            }

            for item in filtered {
                guard item.pageIndex >= 0,
                      item.pageIndex < document.pageCount,
                      let page = document.page(at: item.pageIndex) else {
                    continue
                }
                let pageBounds = page.bounds(for: .mediaBox)
                guard pageBounds.width > 0, pageBounds.height > 0 else {
                    continue
                }
                let rgb = item.color.rgbComponents
                let highlightColor = NSColor(
                    calibratedRed: rgb.red,
                    green: rgb.green,
                    blue: rgb.blue,
                    alpha: 0.42
                )
                for rect in item.rects where !rect.isEmpty {
                    let bounds = CGRect(
                        x: pageBounds.minX + rect.x * pageBounds.width,
                        y: pageBounds.minY + rect.y * pageBounds.height,
                        width: rect.width * pageBounds.width,
                        height: rect.height * pageBounds.height
                    )
                    let pdfAnnotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
                    pdfAnnotation.color = highlightColor
                    pdfAnnotation.userName = "paperreader:\(item.id)"
                    page.addAnnotation(pdfAnnotation)
                }
            }

            if let wheelView = pdfView as? KeyboardWheelPDFView, filtered.isEmpty {
                wheelView.hasOpenAnnotationPopover = false
            }

            pdfView.setNeedsDisplay(pdfView.bounds)
            pdfView.needsDisplay = true
            if let documentView = pdfView.documentView {
                documentView.setNeedsDisplay(documentView.bounds)
                documentView.needsDisplay = true
                for subview in documentView.subviews {
                    subview.needsDisplay = true
                }
            }
        }

        @MainActor
        func syncSearchIfNeeded(
            query: String,
            navigationToken: Int,
            direction: Int,
            in pdfView: PDFView,
            document: PDFDocument
        ) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != lastSearchQuery {
                lastSearchQuery = trimmed
                lastSearchNavigationToken = navigationToken
                if trimmed.isEmpty {
                    searchMatches = []
                    currentMatchIndex = 0
                    pdfView.highlightedSelections = nil
                    let callback = parent.onSearchMatchStateChanged
                    DispatchQueue.main.async {
                        callback(0, 0)
                    }
                    return
                }
                let matches = document.findString(trimmed, withOptions: [.caseInsensitive])
                searchMatches = matches
                currentMatchIndex = 0
                pdfView.highlightedSelections = matches
                if let first = matches.first {
                    isApplyingSearchSelection = true
                    pdfView.setCurrentSelection(first, animate: true)
                    pdfView.go(to: first)
                    DispatchQueue.main.async { [weak self] in
                        self?.isApplyingSearchSelection = false
                    }
                }
                let count = matches.count
                let callback = parent.onSearchMatchStateChanged
                DispatchQueue.main.async {
                    callback(0, count)
                }
                return
            }

            if navigationToken != lastSearchNavigationToken {
                lastSearchNavigationToken = navigationToken
                guard !searchMatches.isEmpty else {
                    return
                }
                let delta = direction >= 0 ? 1 : -1
                currentMatchIndex = (currentMatchIndex + delta + searchMatches.count) % searchMatches.count
                let match = searchMatches[currentMatchIndex]
                isApplyingSearchSelection = true
                pdfView.setCurrentSelection(match, animate: true)
                pdfView.go(to: match)
                DispatchQueue.main.async { [weak self] in
                    self?.isApplyingSearchSelection = false
                }
                let indexSnapshot = currentMatchIndex
                let totalSnapshot = searchMatches.count
                let callback = parent.onSearchMatchStateChanged
                DispatchQueue.main.async {
                    callback(indexSnapshot, totalSnapshot)
                }
            }
        }

        @MainActor @objc func pageChanged(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView,
                  let document = pdfView.document,
                  let page = pdfView.currentPage else {
                return
            }
            let nextPage = document.index(for: page)
            let nextPageCount = document.pageCount
            guard nextPage != NSNotFound else {
                return
            }
            pendingReportedPage = nextPage
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                if self.pendingReportedPage == nextPage {
                    self.lastSyncedPage = nextPage
                    self.pendingReportedPage = nil
                    if self.parent.currentPage != nextPage {
                        self.parent.currentPage = nextPage
                    }
                }
                if self.parent.pageCount != nextPageCount {
                    self.parent.pageCount = nextPageCount
                }
            }
        }

        @MainActor
        func pointerSelectionBegan() -> UInt64 {
            let initialSelection = pdfView.flatMap { makeSelectionSnapshot(from: $0)?.context }
            let result = selectionCommitGate.beginPointerSelection(
                initialSelection: initialSelection,
                currentPublishedSelection: parent.selectedContext
            )
            applySelectionGateAction(result.action)
            return result.token
        }

        @MainActor
        func pointerSelectionEnded(token: UInt64, isPrimaryMouseButtonDown: Bool) {
            let finalSnapshot = pdfView.flatMap { makeSelectionSnapshot(from: $0) }
            let action = selectionCommitGate.finishPointerSelection(
                token: token,
                finalSnapshot: finalSnapshot,
                isPrimaryMouseButtonDown: isPrimaryMouseButtonDown,
                currentPublishedSelection: parent.selectedContext
            )
            applySelectionGateAction(action)
        }

        @MainActor
        func pointerSelectionCancelled() {
            let action = selectionCommitGate.cancelPointerSelection(
                currentPublishedSelection: parent.selectedContext
            )
            applySelectionGateAction(action)
        }

        @MainActor
        func resetPointerSelectionState() {
            selectionCommitGate = PDFSelectionCommitGate()
            selectionPublishGeneration &+= 1
        }

        @MainActor @objc func selectionChanged(_ notification: Notification) {
            guard !isApplyingSearchSelection else {
                return
            }
            guard let pdfView = notification.object as? PDFView else {
                return
            }
            let snapshot = makeSelectionSnapshot(from: pdfView)
            let action = selectionCommitGate.handleSelectionChanged(
                snapshot,
                isPrimaryMouseButtonDown: Self.isPrimaryMouseButtonDown(),
                currentPublishedSelection: parent.selectedContext
            )
            applySelectionGateAction(action)
        }

        @MainActor
        private func applySelectionGateAction(_ action: PDFSelectionGateAction) {
            switch action {
            case .ignore:
                return
            case .clear:
                selectionPublishGeneration &+= 1
                let generation = selectionPublishGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.selectionPublishGeneration == generation else {
                        return
                    }
                    self.parent.selectedContext = nil
                    self.parent.selectionAnchorRect = nil
                }
            case .commit(let snapshot):
                selectionPublishGeneration &+= 1
                let generation = selectionPublishGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.selectionPublishGeneration == generation else {
                        return
                    }
                    self.parent.selectedContext = snapshot.context
                    self.parent.selectionAnchorRect = snapshot.anchorRect
                }
            case .updateAnchorOnly(let anchorRect):
                selectionPublishGeneration &+= 1
                let generation = selectionPublishGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.selectionPublishGeneration == generation else {
                        return
                    }
                    if self.parent.selectionAnchorRect != anchorRect {
                        self.parent.selectionAnchorRect = anchorRect
                    }
                }
            }
        }

        @MainActor
        private func makeSelectionSnapshot(from pdfView: PDFView) -> PDFSelectionSnapshot? {
            guard let selection = pdfView.currentSelection,
                  let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else {
                return nil
            }

            let indexes = selection.pages
                .compactMap { page -> Int? in
                    guard let document = pdfView.document else {
                        return nil
                    }
                    let index = document.index(for: page)
                    return index == NSNotFound ? nil : index
                }
            let pageRange: ClosedRange<Int>
            let primaryPage: PDFPage?
            if let minIndex = indexes.min(), let maxIndex = indexes.max() {
                pageRange = minIndex...maxIndex
                primaryPage = pdfView.document?.page(at: minIndex) ?? selection.pages.first
            } else {
                pageRange = parent.currentPage...parent.currentPage
                primaryPage = selection.pages.first
            }

            let rects = normalizedSelectionRects(for: selection, primaryPage: primaryPage)
            let context = PDFSelectionContext(
                paperID: parent.paperID,
                attachmentID: parent.attachmentID,
                selectedText: text,
                pageRange: pageRange,
                selectionRects: rects,
                rendererKind: .pdfKit
            )
            let anchor = anchorRect(for: selection, primaryPage: primaryPage, in: pdfView)
            return PDFSelectionSnapshot(context: context, anchorRect: anchor)
        }

        private static func isPrimaryMouseButtonDown() -> Bool {
            (NSEvent.pressedMouseButtons & 1) != 0
        }

        private func normalizedSelectionRects(
            for selection: PDFSelection,
            primaryPage: PDFPage?
        ) -> [NormalizedPDFRect] {
            guard let page = primaryPage ?? selection.pages.first else {
                return []
            }
            let pageBounds = page.bounds(for: .mediaBox)
            guard pageBounds.width > 0, pageBounds.height > 0 else {
                return []
            }

            func makeNormalizedRect(from bounds: CGRect) -> NormalizedPDFRect? {
                let minX = max(0, min(1, (bounds.minX - pageBounds.minX) / pageBounds.width))
                let maxX = max(0, min(1, (bounds.maxX - pageBounds.minX) / pageBounds.width))
                let minY = max(0, min(1, (bounds.minY - pageBounds.minY) / pageBounds.height))
                let maxY = max(0, min(1, (bounds.maxY - pageBounds.minY) / pageBounds.height))
                let rect = NormalizedPDFRect(
                    x: minX,
                    y: minY,
                    width: maxX - minX,
                    height: maxY - minY
                )
                return rect.isEmpty ? nil : rect
            }

            var normalized: [NormalizedPDFRect] = []
            for lineSelection in selection.selectionsByLine() where lineSelection.pages.contains(page) {
                if let rect = makeNormalizedRect(from: lineSelection.bounds(for: page)) {
                    normalized.append(rect)
                }
            }

            if normalized.isEmpty,
               let fallback = makeNormalizedRect(from: selection.bounds(for: page)),
               !fallback.isOversizedForTextHighlight {
                normalized.append(fallback)
            }
            return NormalizedPDFRect.sanitizedHighlightRects(normalized)
        }

        @MainActor func zoomScaleChanged(_ zoomScale: Double) {
            DispatchQueue.main.async { [weak self] in
                guard let self, abs(self.parent.zoomScale - zoomScale) > 0.001 else {
                    return
                }
                self.parent.zoomScale = zoomScale
            }
        }

        @MainActor
        private func anchorRect(
            for selection: PDFSelection,
            primaryPage: PDFPage?,
            in pdfView: PDFView
        ) -> CGRect? {
            guard let page = primaryPage ?? selection.pages.first else {
                return nil
            }
            let pageRect = selection.bounds(for: page)
            guard !pageRect.isEmpty else {
                return nil
            }

            let viewRect = pdfView.convert(pageRect, from: page)
            return CGRect(
                x: viewRect.minX,
                y: pdfView.bounds.height - viewRect.maxY,
                width: viewRect.width,
                height: viewRect.height
            )
        }
    }
}

private final class KeyboardWheelPDFView: PDFView, NSGestureRecognizerDelegate {
    static let minimumRelativeZoomScale: CGFloat = 0.4
    static let maximumRelativeZoomScale: CGFloat = 4.0

    var onZoomScaleChanged: ((Double) -> Void)?
    var onPointerSelectionBegan: (() -> UInt64)?
    var onPointerSelectionEnded: ((UInt64, Bool) -> Void)?
    var onPointerSelectionCancelled: (() -> Void)?
    var onAnnotationClicked: ((String, CGRect) -> Void)?
    var onAnnotationDismissed: (() -> Void)?
    var onBlankSpaceClicked: ((CGPoint) -> Void)?
    var onViewportScrolled: (() -> Void)?
    var onExitImmersiveMode: (() -> Void)? {
        get { immersiveContextMenuController.onExitImmersiveMode }
        set { immersiveContextMenuController.onExitImmersiveMode = newValue }
    }
    var hasOpenAnnotationPopover = false
    private let immersiveContextMenuController = ReaderImmersiveContextMenuController()
    private var gestureMonitor: Any?
    private var resignObservers: [NSObjectProtocol] = []
    private var magnificationRecognizers: [ObjectIdentifier: NSMagnificationGestureRecognizer] = [:]
    private weak var activeMagnificationRecognizer: NSMagnificationGestureRecognizer?
    private var relativeZoomScale: CGFloat = 1.0
    private var lastFitWidthScaleFactor: CGFloat?
    private var isApplyingZoomScale = false
    private var suppressSelectionGesture = false
    private var activePointerEventNumber: Int?
    private var activePointerGestureToken: UInt64?
    private var pendingClickDownPoint: NSPoint?
    private var pendingBlankClickDown = false
    private var shouldNotifyViewportScroll = false
    private lazy var immersiveScrollbarController = ImmersivePDFScrollbarController(hostView: self)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        installMagnificationGestureRecognizer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        installMagnificationGestureRecognizer()
    }

    override func layout() {
        super.layout()
        refreshMagnificationGestureRecognizers()
        immersiveScrollbarController.enforceImmersiveScrollViewStyleIfNeeded(internalScrollView)
        immersiveScrollbarController.layoutIndicators()

        guard !isApplyingZoomScale else {
            return
        }

        applyCurrentRelativeZoomScaleIfNeeded(anchorViewPoint: visibleCenterPoint)
    }

    func setImmersiveMode(_ enabled: Bool) {
        immersiveContextMenuController.isImmersiveMode = enabled
        immersiveScrollbarController.setImmersiveMode(enabled, scrollView: internalScrollView)
        immersiveScrollbarController.layoutIndicators()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let baseMenu = super.menu(for: event)
        return immersiveContextMenuController.menuByApplyingExitItemIfNeeded(to: baseMenu)
    }

    private var internalScrollView: NSScrollView? {
        if let scrollView = documentView?.enclosingScrollView {
            return scrollView
        }
        return findDescendantScrollView(in: self)
    }

    private func findDescendantScrollView(in root: NSView) -> NSScrollView? {
        for subview in root.subviews where !ImmersivePDFScrollbarController.isOverlayScrollbarView(subview) {
            if let scrollView = subview as? NSScrollView {
                return scrollView
            }
            if let found = findDescendantScrollView(in: subview) {
                return found
            }
        }
        return nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        removeGestureMonitor()

        guard let window else {
            return
        }

        refreshMagnificationGestureRecognizers()

        gestureMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.scrollWheel, .leftMouseDown, .leftMouseUp]
        ) { [weak self] event in
            guard let self else {
                return event
            }

            return self.handleLocalEvent(event)
        }

        let windowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWindowOrAppResign()
            }
        }
        let appObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWindowOrAppResign()
            }
        }
        resignObservers = [windowObserver, appObserver]
    }

    override func scrollWheel(with event: NSEvent) {
        if handleModifiedScrollWheel(event) {
            return
        }
        if hasOpenAnnotationPopover {
            hasOpenAnnotationPopover = false
            onAnnotationDismissed?()
        }
        if shouldNotifyViewportScroll {
            shouldNotifyViewportScroll = false
            onViewportScrolled?()
        }
        immersiveScrollbarController.noteScrollWheelInput(
            deltaX: scrollDeltaX(for: event),
            deltaY: scrollDeltaY(for: event),
            isShiftPressed: event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.shift)
        )

        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.control) {
            pendingClickDownPoint = nil
            pendingBlankClickDown = false
            suppressSelectionGesture = false
            if activePointerGestureToken != nil {
                clearActivePointerState()
                onPointerSelectionCancelled?()
            }
            super.mouseDown(with: event)
            return
        }

        let hadActiveSelection = !(currentSelection?.string?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ?? true)
        pendingClickDownPoint = event.clickCount <= 1 ? convert(event.locationInWindow, from: nil) : nil
        suppressSelectionGesture = shouldSuppressSelectionGesture(for: event)
        pendingBlankClickDown = (event.clickCount <= 1) && suppressSelectionGesture && !hadActiveSelection && !hasOpenAnnotationPopover
        guard !suppressSelectionGesture else {
            currentSelection = nil
            clearActivePointerState()
            onPointerSelectionCancelled?()
            return
        }

        let token = beginPointerSelectionIfNeeded(for: event)
        super.mouseDown(with: event)
        if (NSEvent.pressedMouseButtons & 1) == 0 {
            let releaseWindowPoint = NSApp.currentEvent?.locationInWindow ?? event.locationInWindow
            handlePrimaryMouseClickIfNeeded(at: convert(releaseWindowPoint, from: nil))
        }
        if let token, (NSEvent.pressedMouseButtons & 1) == 0 {
            Task { @MainActor [weak self] in
                self?.finishPointerSelectionIfNeeded(token: token, forceRelease: false)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !suppressSelectionGesture else {
            return
        }

        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            suppressSelectionGesture = false
        }

        let upPoint = convert(event.locationInWindow, from: nil)

        guard !suppressSelectionGesture else {
            handlePrimaryMouseClickIfNeeded(at: upPoint)
            return
        }

        super.mouseUp(with: event)
        handlePrimaryMouseClickIfNeeded(at: upPoint)
        if let token = activePointerGestureToken {
            Task { @MainActor [weak self] in
                self?.finishPointerSelectionIfNeeded(token: token, forceRelease: false)
            }
        }
    }

    private func handlePrimaryMouseClickIfNeeded(at upViewPoint: NSPoint) {
        guard let downPoint = pendingClickDownPoint else {
            return
        }
        pendingClickDownPoint = nil
        let distance = hypot(upViewPoint.x - downPoint.x, upViewPoint.y - downPoint.y)
        guard distance <= 5 else {
            pendingBlankClickDown = false
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.evaluateAnnotationClick(at: upViewPoint)
        }
    }

    private func evaluateAnnotationClick(at viewPoint: NSPoint) {
        let wasBlankClick = pendingBlankClickDown
        pendingBlankClickDown = false

        let hasActiveSelection = !(currentSelection?.string?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ?? true)
        guard !hasActiveSelection else {
            return
        }

        guard let page = page(for: viewPoint, nearest: false) else {
            if hasOpenAnnotationPopover {
                hasOpenAnnotationPopover = false
                onAnnotationDismissed?()
            } else if wasBlankClick {
                notifyBlankSpaceClick(at: viewPoint)
            }
            return
        }

        let pagePoint = convert(viewPoint, to: page)
        let matches = page.annotations.filter { annotation in
            guard let userName = annotation.userName,
                  userName.hasPrefix("paperreader:") else {
                return false
            }
            return annotation.bounds.insetBy(dx: -3, dy: -3).contains(pagePoint)
        }

        guard let bestAnnotation = matches.min(by: { lhs, rhs in
            (lhs.bounds.width * lhs.bounds.height) < (rhs.bounds.width * rhs.bounds.height)
        }),
        let userName = bestAnnotation.userName else {
            if hasOpenAnnotationPopover {
                hasOpenAnnotationPopover = false
                onAnnotationDismissed?()
            } else if wasBlankClick {
                notifyBlankSpaceClick(at: viewPoint)
            }
            return
        }

        let annotationID = String(userName.dropFirst("paperreader:".count))
        let groupAnnotations = page.annotations.filter { $0.userName == userName }
        let unionPageRect = groupAnnotations.reduce(bestAnnotation.bounds) { partial, next in
            partial.union(next.bounds)
        }
        let viewRect = convert(unionPageRect, from: page)
        let anchorRect = CGRect(
            x: viewRect.minX,
            y: bounds.height - viewRect.maxY,
            width: max(1, viewRect.width),
            height: max(1, viewRect.height)
        )
        hasOpenAnnotationPopover = true
        onAnnotationClicked?(annotationID, anchorRect)
    }

    private func notifyBlankSpaceClick(at viewPoint: NSPoint) {
        shouldNotifyViewportScroll = true
        let topLeftPoint = CGPoint(
            x: viewPoint.x,
            y: bounds.height - viewPoint.y
        )
        onBlankSpaceClicked?(topLeftPoint)
    }

    override func magnify(with event: NSEvent) {
        if handleMagnify(event) {
            return
        }

        super.magnify(with: event)
    }

    @objc private func handleMagnificationGesture(_ recognizer: NSMagnificationGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard activeMagnificationRecognizer == nil || activeMagnificationRecognizer === recognizer else {
                recognizer.magnification = 0
                return
            }
            activeMagnificationRecognizer = recognizer
        case .changed:
            guard activeMagnificationRecognizer == nil || activeMagnificationRecognizer === recognizer else {
                recognizer.magnification = 0
                return
            }
        default:
            if activeMagnificationRecognizer === recognizer {
                activeMagnificationRecognizer = nil
            }
            recognizer.magnification = 0
            return
        }

        let magnification = recognizer.magnification
        recognizer.magnification = 0
        _ = applyMagnification(magnification, at: recognizer.location(in: self))
    }

    func gestureRecognizer(
        _ gestureRecognizer: NSGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: NSGestureRecognizer
    ) -> Bool {
        true
    }

    func applyRelativeZoomScale(_ zoomScale: CGFloat) {
        refreshMagnificationGestureRecognizers()
        let nextRelativeZoomScale = clampedRelativeZoomScale(zoomScale)
        let didChangeZoomScale = abs(nextRelativeZoomScale - relativeZoomScale) > 0.0001
        relativeZoomScale = nextRelativeZoomScale
        applyCurrentRelativeZoomScaleIfNeeded(anchorViewPoint: visibleCenterPoint, force: didChangeZoomScale)
    }

    private func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .scrollWheel:
            guard isEventInsideView(event) else {
                return event
            }
            return handleGestureEvent(event)
        case .leftMouseDown:
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.control) {
                if activePointerGestureToken != nil {
                    clearActivePointerState()
                    onPointerSelectionCancelled?()
                }
                return event
            }
            if isPrimarySelectionTarget(for: event) {
                if shouldSuppressSelectionGesture(for: event) {
                    clearActivePointerState()
                    onPointerSelectionCancelled?()
                } else {
                    _ = beginPointerSelectionIfNeeded(for: event)
                }
            } else if activePointerGestureToken != nil {
                clearActivePointerState()
                onPointerSelectionCancelled?()
            }
            return event
        case .leftMouseUp:
            if let token = activePointerGestureToken {
                Task { @MainActor [weak self] in
                    self?.finishPointerSelectionIfNeeded(token: token, forceRelease: false)
                }
            }
            return event
        default:
            return event
        }
    }

    private func beginPointerSelectionIfNeeded(for event: NSEvent) -> UInt64? {
        if activePointerEventNumber == event.eventNumber {
            return activePointerGestureToken
        }
        activePointerEventNumber = event.eventNumber
        guard let token = onPointerSelectionBegan?() else {
            activePointerGestureToken = nil
            return nil
        }
        activePointerGestureToken = token
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.activePointerGestureToken == token else {
                    return
                }
                let stillDown = (NSEvent.pressedMouseButtons & 1) != 0
                if !stillDown {
                    self.finishPointerSelectionIfNeeded(token: token, forceRelease: false)
                }
            }
        }
        return token
    }

    private func finishPointerSelectionIfNeeded(token: UInt64, forceRelease: Bool) {
        guard activePointerGestureToken == token else {
            return
        }
        let stillDown = !forceRelease && ((NSEvent.pressedMouseButtons & 1) != 0)
        if !stillDown {
            activePointerGestureToken = nil
            activePointerEventNumber = nil
        }
        onPointerSelectionEnded?(token, stillDown)
    }

    private func handleWindowOrAppResign() {
        if let token = activePointerGestureToken {
            finishPointerSelectionIfNeeded(token: token, forceRelease: true)
        }
    }

    private func clearActivePointerState() {
        activePointerGestureToken = nil
        activePointerEventNumber = nil
    }

    private func isPrimarySelectionTarget(for event: NSEvent) -> Bool {
        guard event.window === window,
              let contentView = window?.contentView else {
            return false
        }
        let hitPoint = contentView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        var candidate = contentView.hitTest(hitPoint)
        while let current = candidate {
            if current is NSScroller || ImmersivePDFScrollbarController.isOverlayScrollbarView(current) {
                return false
            }
            if current === self {
                return true
            }
            candidate = current.superview
        }
        return false
    }

    private func isScrollTargetInsidePDF(for event: NSEvent) -> Bool {
        guard event.window === window,
              let contentView = window?.contentView else {
            return false
        }
        let hitPoint = contentView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        var candidate = contentView.hitTest(hitPoint)
        while let current = candidate {
            if current === self {
                return true
            }
            candidate = current.superview
        }
        return false
    }

    private func handleGestureEvent(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .scrollWheel:
            if handleModifiedScrollWheel(event) {
                return nil
            }
            if isScrollTargetInsidePDF(for: event) {
                if shouldNotifyViewportScroll {
                    shouldNotifyViewportScroll = false
                    onViewportScrolled?()
                }
                immersiveScrollbarController.noteScrollWheelInput(
                    deltaX: scrollDeltaX(for: event),
                    deltaY: scrollDeltaY(for: event),
                    isShiftPressed: event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.shift)
                )
            }
            return event
        case .magnify:
            return handleMagnify(event) ? nil : event
        default:
            return event
        }
    }

    private func handleModifiedScrollWheel(_ event: NSEvent) -> Bool {
        let modifierFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if modifierFlags.contains(.command) {
            return zoom(with: event)
        }

        if modifierFlags.contains(.shift), panHorizontally(with: event) {
            return true
        }

        return false
    }

    private func handleMagnify(_ event: NSEvent) -> Bool {
        applyMagnification(event.magnification, at: convert(event.locationInWindow, from: nil))
    }

    private func applyMagnification(_ magnification: CGFloat, at eventLocation: NSPoint) -> Bool {
        guard document != nil else {
            return false
        }

        let magnification = max(-0.8, min(0.8, magnification))
        guard abs(magnification) > .ulpOfOne else {
            return false
        }

        let anchorPage = page(for: eventLocation, nearest: true)
        let anchorPagePoint = anchorPage.map { convert(eventLocation, to: $0) }
        let nextRelativeZoomScale = clampedRelativeZoomScale(relativeZoomScale * exp(magnification))

        guard abs(nextRelativeZoomScale - relativeZoomScale) > 0.0001 else {
            return true
        }

        relativeZoomScale = nextRelativeZoomScale
        let wasSuppressingFlash = immersiveScrollbarController.isSuppressingFlash
        immersiveScrollbarController.isSuppressingFlash = true
        defer {
            immersiveScrollbarController.sync(allowFlash: false)
            immersiveScrollbarController.isSuppressingFlash = wasSuppressingFlash
        }

        applyCurrentRelativeZoomScaleIfNeeded(anchorViewPoint: nil, force: true)

        if let anchorPage, let anchorPagePoint {
            keepAnchor(anchorPagePoint, on: anchorPage, at: eventLocation)
        }

        onZoomScaleChanged?(Double(nextRelativeZoomScale))
        return true
    }

    private func installMagnificationGestureRecognizer() {
        installMagnificationGestureRecognizer(on: self)
    }

    private func refreshMagnificationGestureRecognizers() {
        var hostViews: [NSView] = [self]

        if let documentView {
            hostViews.append(documentView)
            hostViews.append(contentsOf: descendantViews(of: documentView))
        }

        if let scrollView = documentView?.enclosingScrollView {
            scrollView.allowsMagnification = false
            hostViews.append(scrollView)
            hostViews.append(scrollView.contentView)
            hostViews.append(contentsOf: descendantViews(of: scrollView))
        }

        hostViews = uniqueViews(hostViews.filter { !ImmersivePDFScrollbarController.isOverlayScrollbarView($0) })
        let activeKeys = Set(hostViews.map { ObjectIdentifier($0) })
        removeStaleMagnificationGestureRecognizers(keeping: activeKeys)
        hostViews.forEach { installMagnificationGestureRecognizer(on: $0) }
    }

    private func installMagnificationGestureRecognizer(on view: NSView) {
        let key = ObjectIdentifier(view)
        guard magnificationRecognizers[key] == nil else {
            return
        }

        let recognizer = NSMagnificationGestureRecognizer(
            target: self,
            action: #selector(handleMagnificationGesture(_:))
        )
        recognizer.delegate = self
        view.addGestureRecognizer(recognizer)
        magnificationRecognizers[key] = recognizer
    }

    private func removeStaleMagnificationGestureRecognizers(keeping activeKeys: Set<ObjectIdentifier>) {
        let staleKeys = magnificationRecognizers.keys.filter { !activeKeys.contains($0) }
        for key in staleKeys {
            guard let recognizer = magnificationRecognizers[key] else {
                continue
            }
            recognizer.view?.removeGestureRecognizer(recognizer)
            magnificationRecognizers.removeValue(forKey: key)
        }
    }

    private func removeMagnificationGestureRecognizers() {
        for recognizer in magnificationRecognizers.values {
            recognizer.view?.removeGestureRecognizer(recognizer)
        }
        magnificationRecognizers.removeAll()
    }

    private func uniqueViews(_ views: [NSView]) -> [NSView] {
        var seen: Set<ObjectIdentifier> = []
        return views.filter { view in
            seen.insert(ObjectIdentifier(view)).inserted
        }
    }

    private func descendantViews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendantViews(of: $0) }
    }

    private func zoom(with event: NSEvent) -> Bool {
        guard document != nil else {
            return false
        }

        let delta = scrollDeltaY(for: event)
        guard abs(delta) > .ulpOfOne else {
            return false
        }

        let eventLocation = convert(event.locationInWindow, from: nil)
        let anchorPage = page(for: eventLocation, nearest: true)
        let anchorPagePoint = anchorPage.map { convert(eventLocation, to: $0) }
        let boundedDelta = max(-60.0, min(60.0, delta))
        let nextRelativeZoomScale = clampedRelativeZoomScale(relativeZoomScale * pow(1.01, boundedDelta))

        guard abs(nextRelativeZoomScale - relativeZoomScale) > 0.0001 else {
            return true
        }

        relativeZoomScale = nextRelativeZoomScale
        let wasSuppressingFlash = immersiveScrollbarController.isSuppressingFlash
        immersiveScrollbarController.isSuppressingFlash = true
        defer {
            immersiveScrollbarController.sync(allowFlash: false)
            immersiveScrollbarController.isSuppressingFlash = wasSuppressingFlash
        }

        applyCurrentRelativeZoomScaleIfNeeded(anchorViewPoint: nil, force: true)

        if let anchorPage, let anchorPagePoint {
            keepAnchor(anchorPagePoint, on: anchorPage, at: eventLocation)
        }

        onZoomScaleChanged?(Double(nextRelativeZoomScale))
        return true
    }

    private func isEventInsideView(_ event: NSEvent) -> Bool {
        guard event.window === window else {
            return false
        }

        return bounds.contains(convert(event.locationInWindow, from: nil))
    }

    func removeGestureMonitor() {
        if let gestureMonitor {
            NSEvent.removeMonitor(gestureMonitor)
            self.gestureMonitor = nil
        }
        for observer in resignObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        resignObservers.removeAll()
    }

    func tearDownGestureHandling() {
        immersiveScrollbarController.tearDown()
        removeGestureMonitor()
        removeMagnificationGestureRecognizers()
        clearActivePointerState()
    }

    private func shouldSuppressSelectionGesture(for event: NSEvent) -> Bool {
        let viewPoint = convert(event.locationInWindow, from: nil)
        if isPointOnLinkAnnotation(viewPoint) {
            return false
        }
        return !isPointOnSelectableText(viewPoint)
    }

    private func isPointOnLinkAnnotation(_ viewPoint: NSPoint) -> Bool {
        guard let page = page(for: viewPoint, nearest: false) else {
            return false
        }
        let pagePoint = convert(viewPoint, to: page)
        if let annotation = page.annotation(at: pagePoint),
           isInteractiveLinkAnnotation(annotation) {
            return true
        }
        return page.annotations.contains { annotation in
            isInteractiveLinkAnnotation(annotation)
                && annotation.bounds.insetBy(dx: -3, dy: -3).contains(pagePoint)
        }
    }

    private func isInteractiveLinkAnnotation(_ annotation: PDFAnnotation) -> Bool {
        annotation.type == PDFAnnotationSubtype.link.rawValue
            || annotation.type == "Link"
            || annotation.url != nil
            || annotation.destination != nil
            || annotation.action != nil
    }

    private func isPointOnSelectableText(_ viewPoint: NSPoint) -> Bool {
        guard let page = page(for: viewPoint, nearest: false) else {
            return false
        }

        let pagePoint = convert(viewPoint, to: page)
        // 行内空白、词间距及行首/行尾附近均允许起手划词
        if page.selectionForLine(at: pagePoint) != nil {
            return true
        }
        let characterIndex = page.characterIndex(at: pagePoint)
        guard characterIndex != NSNotFound else {
            return false
        }

        let characterBounds = page.characterBounds(at: characterIndex)
        guard !characterBounds.isEmpty else {
            return false
        }

        return characterBounds.insetBy(dx: -18, dy: -12).contains(pagePoint)
    }

    private func applyCurrentRelativeZoomScaleIfNeeded(anchorViewPoint: NSPoint?, force: Bool = false) {
        guard document != nil,
              let fitWidthScaleFactor,
              fitWidthScaleFactor.isFinite,
              fitWidthScaleFactor > 0 else {
            return
        }

        let nextScaleFactor = fitWidthScaleFactor * relativeZoomScale
        let shouldApplyScale = force || abs(scaleFactor - nextScaleFactor) > 0.01
        let shouldRefreshBounds = abs((lastFitWidthScaleFactor ?? 0) - fitWidthScaleFactor) > 0.001

        guard shouldApplyScale || shouldRefreshBounds else {
            return
        }

        let anchor: (page: PDFPage, pagePoint: NSPoint, viewPoint: NSPoint)?
        if let anchorViewPoint {
            anchor = self.anchor(for: anchorViewPoint)
        } else {
            anchor = nil
        }

        let wasSuppressingFlash = immersiveScrollbarController.isSuppressingFlash
        immersiveScrollbarController.isSuppressingFlash = true
        defer {
            immersiveScrollbarController.sync(allowFlash: false)
            immersiveScrollbarController.isSuppressingFlash = wasSuppressingFlash
        }

        isApplyingZoomScale = true
        autoScales = false
        minScaleFactor = fitWidthScaleFactor * Self.minimumRelativeZoomScale
        maxScaleFactor = fitWidthScaleFactor * Self.maximumRelativeZoomScale
        scaleFactor = nextScaleFactor
        lastFitWidthScaleFactor = fitWidthScaleFactor
        isApplyingZoomScale = false

        if let anchor {
            keepAnchor(anchor.pagePoint, on: anchor.page, at: anchor.viewPoint)
        }
    }

    private var fitWidthScaleFactor: CGFloat? {
        guard let page = currentPage ?? document?.page(at: 0) else {
            return nil
        }

        let pageBounds = page.bounds(for: displayBox)
        guard pageBounds.width > 0 else {
            return nil
        }

        let visibleWidth = visibleContentWidth
        guard visibleWidth > 0 else {
            return nil
        }

        return visibleWidth / pageBounds.width
    }

    private var visibleContentWidth: CGFloat {
        guard let scrollView = documentView?.enclosingScrollView else {
            return bounds.width
        }

        let contentInsets = scrollView.contentInsets
        return max(0, scrollView.contentView.frame.width - contentInsets.left - contentInsets.right)
    }

    private var visibleCenterPoint: NSPoint {
        NSPoint(x: bounds.midX, y: bounds.midY)
    }

    private func anchor(for viewPoint: NSPoint) -> (page: PDFPage, pagePoint: NSPoint, viewPoint: NSPoint)? {
        guard let page = page(for: viewPoint, nearest: true) else {
            return nil
        }

        return (page, convert(viewPoint, to: page), viewPoint)
    }

    private func panHorizontally(with event: NSEvent) -> Bool {
        guard let scrollView = documentView?.enclosingScrollView else {
            return false
        }

        let horizontalDelta = scrollDeltaX(for: event)
        let verticalDelta = scrollDeltaY(for: event)
        let deltaX = abs(horizontalDelta) > abs(verticalDelta) ? horizontalDelta : -verticalDelta

        guard abs(deltaX) > .ulpOfOne else {
            return false
        }

        scroll(scrollView, by: NSSize(width: deltaX, height: 0))
        immersiveScrollbarController.noteScrollWheelInput(
            deltaX: deltaX,
            deltaY: 0,
            isShiftPressed: false
        )
        return true
    }

    private func keepAnchor(_ pagePoint: NSPoint, on page: PDFPage, at viewPoint: NSPoint) {
        guard let scrollView = documentView?.enclosingScrollView else {
            return
        }

        let scaledViewPoint = convert(pagePoint, from: page)
        scroll(
            scrollView,
            by: NSSize(
                width: scaledViewPoint.x - viewPoint.x,
                height: scaledViewPoint.y - viewPoint.y
            )
        )
    }

    private func scroll(_ scrollView: NSScrollView, by delta: NSSize) {
        let clipView = scrollView.contentView
        var proposedBounds = clipView.bounds
        proposedBounds.origin.x += delta.width
        proposedBounds.origin.y += delta.height

        let constrainedBounds = clipView.constrainBoundsRect(proposedBounds)
        clipView.scroll(to: constrainedBounds.origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    private func scrollDeltaX(for event: NSEvent) -> CGFloat {
        if event.hasPreciseScrollingDeltas {
            return event.scrollingDeltaX
        }
        return event.scrollingDeltaX * 10.0
    }

    private func scrollDeltaY(for event: NSEvent) -> CGFloat {
        if event.hasPreciseScrollingDeltas {
            return event.scrollingDeltaY
        }
        return event.scrollingDeltaY * 10.0
    }

    private func clampedRelativeZoomScale(_ zoomScale: CGFloat) -> CGFloat {
        min(Self.maximumRelativeZoomScale, max(Self.minimumRelativeZoomScale, zoomScale))
    }
}
