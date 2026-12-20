//
//  DarkPDFJSReaderRepresentable.swift
//  PaperReaderCore
//
//  作用：基于 WKWebView 与 PDF.js 的动态配色 PDF 阅读器桥接视图，支持页面跳转、缩放、选区提取、高亮叠层、高亮点击回调、目录提取、查找、沉浸模式悬浮滚动条与右键退出沉浸模式菜单控制。
//  运行：由 ReaderView 在需要动态纸面配色或深色模式下挂载，通过 paperReader ScriptMessage 与 viewer.js 双向通信。
//  输入：documentURL、paperPalette 动态配色载荷、页码/缩放/选区/清除选区/沉浸模式绑定，以及高亮批注列表、查找关键词与回调闭包（含退出沉浸模式回调）。
//  输出：渲染护眼配色 PDF 视图，回传选区文本、清洗后归一化矩形、点击命中高亮、大纲结构与查找匹配计数；沉浸模式下按滑动方向呈现可拖拽悬浮滚动条，并在右键菜单顶部提供退出入口。
//  注意事项：Coordinator 持弱引用 WKWebView 以在 viewerReady 首帧即刻下发主题与持久化高亮批注；拆卸时移除 ScriptMessageHandler。
//

import AppKit
import SwiftUI
import WebKit

@MainActor
final class PaperReaderPDFJSWebView: WKWebView {
    private let immersiveContextMenuController = ReaderImmersiveContextMenuController()

    var isImmersiveMode: Bool {
        get { immersiveContextMenuController.isImmersiveMode }
        set { immersiveContextMenuController.isImmersiveMode = newValue }
    }

    var onExitImmersiveMode: (() -> Void)? {
        get { immersiveContextMenuController.onExitImmersiveMode }
        set { immersiveContextMenuController.onExitImmersiveMode = newValue }
    }

    override func mouseDown(with event: NSEvent) {
        if !event.modifierFlags.contains(.control), window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        super.mouseDown(with: event)
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        immersiveContextMenuController.applyExitItemIfNeeded(to: menu)
    }
}

struct DarkPDFJSReaderRepresentable: NSViewRepresentable {
    let paperID: String
    let attachmentID: String?
    let documentURL: URL
    @Binding var currentPage: Int
    @Binding var pageCount: Int
    @Binding var zoomScale: Double
    @Binding var selectedContext: PDFSelectionContext?
    @Binding var selectionAnchorRect: CGRect?
    var isActiveTab = true
    var annotations: [PaperAnnotation] = []
    var citationHighlightID: String?
    var selectionClearToken: Int = 0
    var searchQuery: String = ""
    var searchNavigationToken: Int = 0
    var searchDirection: Int = 1
    var isImmersiveMode: Bool = false
    var snapshotScopeID: String? = nil
    var paperPalette: ReaderResolvedPaperPalette = ReaderAppearanceSettings.default.resolvedPalette(forDarkAppearance: true)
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

    func makeNSView(context: Context) -> PaperReaderPDFJSWebView {
        let userContentController = WKUserContentController()
        userContentController.add(context.coordinator, name: "paperReader")

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContentController
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.setURLSchemeHandler(
            context.coordinator.schemeHandler,
            forURLScheme: PDFJSRuntimeService.scheme
        )

        let webView = PaperReaderPDFJSWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsMagnification = false
        webView.setValue(false, forKey: "drawsBackground")
        webView.isImmersiveMode = isImmersiveMode
        webView.onExitImmersiveMode = { [weak coordinator = context.coordinator] in
            DispatchQueue.main.async {
                coordinator?.parent.onExitImmersiveMode()
            }
        }
        context.coordinator.webView = webView
        if let snapshotScopeID {
            webView.setAccessibilityIdentifier(snapshotScopeID)
        }

        context.coordinator.installMagnificationGestureRecognizers(in: webView)
        context.coordinator.installPointerSelectionMonitoringIfNeeded(for: webView)
        DispatchQueue.main.async { [weak webView, weak coordinator = context.coordinator] in
            guard let webView, coordinator?.webView === webView else {
                return
            }
            coordinator?.installMagnificationGestureRecognizers(in: webView)
            coordinator?.installPointerSelectionMonitoringIfNeeded(for: webView)
        }

        return webView
    }

    func updateNSView(_ webView: PaperReaderPDFJSWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.webView = webView
        if let snapshotScopeID {
            if webView.accessibilityIdentifier() != snapshotScopeID {
                webView.setAccessibilityIdentifier(snapshotScopeID)
            }
        } else if !webView.accessibilityIdentifier().isEmpty {
            webView.setAccessibilityIdentifier(nil)
        }
        webView.isImmersiveMode = isImmersiveMode
        context.coordinator.scheduleGestureInstallIfNeeded(in: webView)
        context.coordinator.installPointerSelectionMonitoringIfNeeded(for: webView)

        do {
            if context.coordinator.needsLoad(for: documentURL) {
                let controller = webView.configuration.userContentController
                controller.removeAllUserScripts()
                controller.addUserScript(
                    WKUserScript(
                        source: "window.__paperReaderInitialTheme = \(paperPalette.jsPayloadJSON());",
                        injectionTime: .atDocumentStart,
                        forMainFrameOnly: true
                    )
                )
                let viewerURL = try context.coordinator.prepareViewer(for: documentURL)
                webView.load(URLRequest(url: viewerURL))
            } else {
                context.coordinator.syncStateToWebView(webView)
            }
        } catch {
            webView.loadHTMLString(
                """
                <html><body style="margin:0;display:grid;place-items:center;height:100vh;background:\(paperPalette.canvasBackground.hexString);color:\(paperPalette.foreground.hexString);font:14px -apple-system;">
                文件加载失败，请重试
                </body></html>
                """,
                baseURL: nil
            )
        }
    }

    static func dismantleNSView(_ webView: PaperReaderPDFJSWebView, coordinator: Coordinator) {
        coordinator.webView = nil
        webView.navigationDelegate = nil
        webView.onExitImmersiveMode = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "paperReader")
        webView.stopLoading()
        coordinator.removeMagnificationGestureRecognizers()
        coordinator.tearDownPointerSelectionMonitoring()
        coordinator.cleanupRuntimeFiles()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, NSGestureRecognizerDelegate {
        var parent: DarkPDFJSReaderRepresentable
        private let runtimeService: PDFJSRuntimeService
        let schemeHandler: PDFJSURLSchemeHandler
        weak var webView: WKWebView?
        private var loadedDocumentURL: URL?
        private var viewerReady = false
        private var lastSentPage: Int?
        private var lastSentZoomScale: Double?
        private var highlights = PDFHighlightIndex()
        private var lastCitationID: String?
        private var lastSentSearchQuery = ""
        private var lastSentSearchNavigationToken = 0
        private var lastSelectionClearToken = 0
        private var lastSentImmersiveMode: Bool?
        private var lastSentPalette: ReaderResolvedPaperPalette?
        private var magnificationRecognizers: [ObjectIdentifier: NSMagnificationGestureRecognizer] = [:]
        private weak var activeMagnificationRecognizer: NSMagnificationGestureRecognizer?
        private var needsGestureInstall = true
        private var selectionCommitGate = PDFSelectionCommitGate()
        private var selectionEventMonitor: Any?
        private var resignObservers: [NSObjectProtocol] = []
        private weak var monitoredWindow: NSWindow?

        init(parent: DarkPDFJSReaderRepresentable) {
            self.parent = parent
            let runtimeService = PDFJSRuntimeService()
            self.runtimeService = runtimeService
            self.schemeHandler = PDFJSURLSchemeHandler(runtimeService: runtimeService)
        }

        func needsLoad(for documentURL: URL) -> Bool {
            loadedDocumentURL != documentURL
        }

        func prepareViewer(for documentURL: URL) throws -> URL {
            let viewerURL = try runtimeService.prepareViewer(
                documentURL: documentURL,
                currentPage: parent.currentPage,
                zoomScale: parent.zoomScale,
                isImmersiveMode: parent.isImmersiveMode
            )
            loadedDocumentURL = documentURL
            viewerReady = false
            lastSentPage = parent.currentPage
            lastSentZoomScale = parent.zoomScale
            highlights = PDFHighlightIndex()
            lastCitationID = nil
            lastSentSearchQuery = ""
            lastSentSearchNavigationToken = 0
            lastSelectionClearToken = parent.selectionClearToken
            lastSentImmersiveMode = nil
            // 文档启动脚本已经注入本次配色，重复下发会让 PDF.js 再次刷新整份文档。
            lastSentPalette = parent.paperPalette
            needsGestureInstall = true
            selectionCommitGate = PDFSelectionCommitGate()
            return viewerURL
        }

        func syncImmersiveModeIfNeeded(_ webView: WKWebView) {
            let flag = parent.isImmersiveMode ? "true" : "false"
            guard lastSentImmersiveMode != parent.isImmersiveMode else {
                return
            }
            lastSentImmersiveMode = parent.isImmersiveMode
            webView.evaluateJavaScript("window.paperReaderSetImmersiveMode?.(\(flag));")
        }

        func syncPaperThemeIfNeeded(_ webView: WKWebView) {
            guard lastSentPalette != parent.paperPalette else { return }
            lastSentPalette = parent.paperPalette
            let json = parent.paperPalette.jsPayloadJSON()
            webView.evaluateJavaScript("window.paperReaderApplyTheme?.(\(json));")
        }

        func syncStateToWebView(_ webView: WKWebView) {
            guard viewerReady else {
                return
            }

            syncImmersiveModeIfNeeded(webView)
            syncPaperThemeIfNeeded(webView)

            if lastSentPage != parent.currentPage {
                lastSentPage = parent.currentPage
                webView.evaluateJavaScript("window.paperReaderGoToPage?.(\(parent.currentPage));")
            }

            if parent.zoomScale > 0,
               abs((lastSentZoomScale ?? -1) - parent.zoomScale) > 0.001 {
                lastSentZoomScale = parent.zoomScale
                webView.evaluateJavaScript("window.paperReaderSetScale?.(\(parent.zoomScale));")
            }

            if parent.selectionClearToken != lastSelectionClearToken {
                lastSelectionClearToken = parent.selectionClearToken
                selectionCommitGate = PDFSelectionCommitGate()
                webView.evaluateJavaScript("window.paperReaderClearSelection?.();")
            }

            let changedPages = highlights.update(parent.annotations, attachmentID: parent.attachmentID)
            if !changedPages.isEmpty {
                struct JSAnnotationPayload: Encodable {
                    let id: String
                    let cssColor: String
                    let rects: [NormalizedPDFRect]
                }
                var payloads: [Int: [JSAnnotationPayload]] = [:]
                for page in changedPages {
                    payloads[page] = highlights[page].map {
                        JSAnnotationPayload(id: $0.id, cssColor: $0.color.cssRGBA, rects: $0.rects)
                    }
                }
                if let data = try? JSONEncoder().encode(payloads),
                   let json = String(data: data, encoding: .utf8) {
                    webView.evaluateJavaScript("window.paperReaderSetAnnotations?.(\(json));")
                }
            }

            if lastCitationID != parent.citationHighlightID {
                lastCitationID = parent.citationHighlightID
                if let id = lastCitationID,
                   let first = highlights[parent.currentPage].first(where: { $0.id == id })?.rects.first {
                    // 高亮与滚动目标使用同一组归一化坐标，不依赖页面文字层是否已渲染。
                    webView.evaluateJavaScript("""
                    (() => {
                      const viewer = window.paperReaderPDFViewer;
                      const container = viewer?.container;
                      const page = viewer?.getPageView(\(parent.currentPage))?.div;
                      if (!container || !page) return;
                      const frame = page.getBoundingClientRect();
                      const viewport = container.getBoundingClientRect();
                      const y = frame.top - viewport.top + frame.height * \(1 - first.y - first.height);
                      const x = frame.left - viewport.left + frame.width * \(first.x);
                      if (y < 0 || y > viewport.height - 55) container.scrollTop += y - viewport.height * 0.3;
                      if (x < 0 || x > viewport.width - 24) container.scrollLeft += x - 16;
                    })()
                    """)
                }
            }

            let trimmedQuery = parent.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedQuery != lastSentSearchQuery {
                lastSentSearchQuery = trimmedQuery
                lastSentSearchNavigationToken = parent.searchNavigationToken
                let encodedQuery = jsonEncodedString(trimmedQuery)
                webView.evaluateJavaScript("window.paperReaderFind?.(\(encodedQuery), false, false);")
            } else if parent.searchNavigationToken != lastSentSearchNavigationToken {
                lastSentSearchNavigationToken = parent.searchNavigationToken
                let encodedQuery = jsonEncodedString(trimmedQuery)
                let backward = parent.searchDirection < 0 ? "true" : "false"
                webView.evaluateJavaScript("window.paperReaderFind?.(\(encodedQuery), \(backward), true);")
            }
        }

        private func jsonEncodedString(_ text: String) -> String {
            guard let data = try? JSONEncoder().encode(text),
                  let str = String(data: data, encoding: .utf8) else {
                return "\"\""
            }
            return str
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            needsGestureInstall = true
            scheduleGestureInstallIfNeeded(in: webView)
            installPointerSelectionMonitoringIfNeeded(for: webView)
            syncImmersiveModeIfNeeded(webView)
            syncPaperThemeIfNeeded(webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else {
                return
            }
            showNavigationError(error, in: webView)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else {
                return
            }
            showNavigationError(error, in: webView)
        }

        @objc func handleMagnificationGesture(_ recognizer: NSMagnificationGestureRecognizer) {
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

            guard viewerReady,
                  let webView = enclosingWebView(for: recognizer.view) else {
                recognizer.magnification = 0
                return
            }

            let magnification = max(-0.8, min(0.8, recognizer.magnification))
            recognizer.magnification = 0

            guard abs(magnification) > .ulpOfOne else {
                return
            }

            let nextZoomScale = min(4.0, max(0.4, parent.zoomScale * Double(exp(magnification))))
            let location = recognizer.location(in: webView)
            let clientX = min(max(location.x, 0), webView.bounds.width)
            let clientY = min(max(webView.bounds.height - location.y, 0), webView.bounds.height)

            parent.zoomScale = nextZoomScale
            lastSentZoomScale = nextZoomScale
            webView.evaluateJavaScript(
                "window.paperReaderSetScaleAtPoint?.(\(nextZoomScale), \(clientX), \(clientY));"
            )
        }

        func gestureRecognizer(
            _ gestureRecognizer: NSGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: NSGestureRecognizer
        ) -> Bool {
            true
        }

        func scheduleGestureInstallIfNeeded(in webView: WKWebView) {
            guard needsGestureInstall else {
                return
            }
            needsGestureInstall = false
            installMagnificationGestureRecognizers(in: webView)
            DispatchQueue.main.async { [weak self, weak webView] in
                guard let self, let webView, self.webView === webView else {
                    return
                }
                self.installMagnificationGestureRecognizers(in: webView)
            }
        }

        func installMagnificationGestureRecognizers(in webView: WKWebView) {
            let hostViews = uniqueViews([webView] + descendantViews(of: webView))
            let activeKeys = Set(hostViews.map { ObjectIdentifier($0) })
            removeStaleMagnificationGestureRecognizers(keeping: activeKeys)
            hostViews.forEach { installMagnificationGestureRecognizer(on: $0) }
        }

        func removeMagnificationGestureRecognizers() {
            for recognizer in magnificationRecognizers.values {
                recognizer.view?.removeGestureRecognizer(recognizer)
            }
            magnificationRecognizers.removeAll()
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

        private func descendantViews(of view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap { descendantViews(of: $0) }
        }

        private func uniqueViews(_ views: [NSView]) -> [NSView] {
            var seen: Set<ObjectIdentifier> = []
            return views.filter { view in
                seen.insert(ObjectIdentifier(view)).inserted
            }
        }

        private func enclosingWebView(for view: NSView?) -> WKWebView? {
            var current = view
            while let candidate = current {
                if let webView = candidate as? WKWebView {
                    return webView
                }
                current = candidate.superview
            }
            return nil
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let name = body["name"] as? String else {
                return
            }

            Task { @MainActor [weak self] in
                guard let self, self.webView != nil else { return }
                self.handleScriptMessage(name: name, body: body)
            }
        }

        func cleanupRuntimeFiles() {
            runtimeService.cleanupRuntimeFiles()
        }

        @MainActor
        func installPointerSelectionMonitoringIfNeeded(for webView: WKWebView) {
            if selectionEventMonitor == nil {
                selectionEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .keyDown]) { [weak self] event in
                    if event.type == .keyDown {
                        guard let self, self.parent.isActiveTab, let web = self.webView else { return event }
                        return PDFSelectionCopy.handle(event, in: web) ? nil : event
                    }
                    Task { @MainActor [weak self] in
                        guard let self, self.selectionCommitGate.isPointerSelecting else {
                            return
                        }
                        self.requestJSFinishPointerSelection()
                    }
                    return event
                }
            }

            let targetWindow = webView.window
            if monitoredWindow !== targetWindow || resignObservers.isEmpty {
                for observer in resignObservers {
                    NotificationCenter.default.removeObserver(observer)
                }
                resignObservers.removeAll()
                monitoredWindow = targetWindow

                if let targetWindow {
                    let windowObserver = NotificationCenter.default.addObserver(
                        forName: NSWindow.didResignKeyNotification,
                        object: targetWindow,
                        queue: .main
                    ) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            guard let self, self.selectionCommitGate.isPointerSelecting else {
                                return
                            }
                            self.requestJSFinishPointerSelection()
                        }
                    }
                    resignObservers.append(windowObserver)
                }

                let appObserver = NotificationCenter.default.addObserver(
                    forName: NSApplication.didResignActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.selectionCommitGate.isPointerSelecting else {
                            return
                        }
                        self.requestJSFinishPointerSelection()
                    }
                }
                resignObservers.append(appObserver)
            }
        }

        @MainActor
        func tearDownPointerSelectionMonitoring() {
            if let selectionEventMonitor {
                NSEvent.removeMonitor(selectionEventMonitor)
                self.selectionEventMonitor = nil
            }
            for observer in resignObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            resignObservers.removeAll()
            monitoredWindow = nil
            selectionCommitGate = PDFSelectionCommitGate()
        }

        @MainActor
        private func requestJSFinishPointerSelection() {
            guard selectionCommitGate.isPointerSelecting else {
                return
            }
            guard let webView else {
                let action = selectionCommitGate.cancelPointerSelection(
                    currentPublishedSelection: parent.selectedContext
                )
                applySelectionGateAction(action)
                return
            }
            webView.evaluateJavaScript("window.paperReaderFinishPointerSelection?.();") { [weak self] _, error in
                guard error != nil else {
                    return
                }
                Task { @MainActor [weak self] in
                    guard let self, self.selectionCommitGate.isPointerSelecting else {
                        return
                    }
                    let action = self.selectionCommitGate.cancelPointerSelection(
                        currentPublishedSelection: self.parent.selectedContext
                    )
                    self.applySelectionGateAction(action)
                }
            }
        }

        private func showNavigationError(_ error: Error, in webView: WKWebView) {
            viewerReady = false
            // 使用通用错误消息，避免泄露文件路径等内部信息
            webView.loadHTMLString(
                """
                <html><body style="margin:0;display:grid;place-items:center;height:100vh;background:\(parent.paperPalette.canvasBackground.hexString);color:\(parent.paperPalette.foreground.hexString);font:14px -apple-system;">
                文件加载失败，请重试
                </body></html>
                """,
                baseURL: nil
            )
        }

        @MainActor
        private func handleScriptMessage(name: String, body: [String: Any]) {
            switch name {
            case "state":
                // 加载期间可能收到新的引用跳页或缩放指令，不能被初始位置覆盖。
                if viewerReady || lastSentPage == parent.currentPage {
                    updatePageState(from: body)
                } else if let count = body["pageCount"] as? Int, parent.pageCount != count {
                    parent.pageCount = count
                }
                if viewerReady || lastSentZoomScale == parent.zoomScale {
                    updateZoomState(from: body)
                }
                viewerReady = true
                if let webView { syncStateToWebView(webView) }
            case "pageChanged":
                guard viewerReady else { return }
                updatePageState(from: body)
            case "scaleChanged":
                guard viewerReady else { return }
                updateZoomState(from: body)
            case "selectionGestureBegan":
                let (_, action) = selectionCommitGate.beginPointerSelection(
                    currentPublishedSelection: parent.selectedContext
                )
                applySelectionGateAction(action)
            case "selectionGestureEnded":
                let snapshot = makeSelectionSnapshot(from: body)
                let didChange = (body["didChange"] as? Bool) ?? (snapshot != nil)
                let action = selectionCommitGate.finishPointerSelection(
                    finalSnapshot: snapshot,
                    isPrimaryMouseButtonDown: false,
                    didChangeOverride: didChange,
                    currentPublishedSelection: parent.selectedContext
                )
                applySelectionGateAction(action)
            case "selectionChanged":
                let snapshot = makeSelectionSnapshot(from: body)
                let isPrimaryMouseButtonDown = (NSEvent.pressedMouseButtons & 1) != 0
                let action = selectionCommitGate.handleSelectionChanged(
                    snapshot,
                    isPrimaryMouseButtonDown: isPrimaryMouseButtonDown,
                    currentPublishedSelection: parent.selectedContext
                )
                applySelectionGateAction(action)
            case "findState":
                let current = body["current"] as? Int ?? 0
                let total = body["total"] as? Int ?? 0
                parent.onSearchMatchStateChanged(current, total)
            case "annotationClicked":
                if let annotationID = body["annotationID"] as? String,
                   let rect = anchorRect(from: body) {
                    parent.onAnnotationClicked(annotationID, rect)
                }
            case "annotationDismissed":
                parent.onAnnotationDismissed()
            case "blankSpaceClicked":
                if let x = body["x"] as? Double,
                   let y = body["y"] as? Double {
                    parent.onBlankSpaceClicked(CGPoint(x: x, y: y))
                }
            case "viewportScrolled":
                parent.onViewportScrolled()
            case "outline":
                let rawItems = body["items"] as? [[String: Any]] ?? []
                let items = parseOutlineItems(rawItems)
                parent.onOutlineLoaded(items)
            case "error":
                break
            default:
                break
            }
        }

        private func parseOutlineItems(_ rawItems: [[String: Any]]) -> [PDFOutlineItem] {
            rawItems.compactMap { dict in
                guard let title = dict["title"] as? String, !title.isEmpty else {
                    return nil
                }
                let id = (dict["id"] as? String) ?? UUID().uuidString
                let pageIndex = dict["pageIndex"] as? Int ?? 0
                let level = dict["level"] as? Int ?? 0
                let rawChildren = dict["children"] as? [[String: Any]] ?? []
                return PDFOutlineItem(
                    id: id,
                    title: title,
                    pageIndex: pageIndex,
                    level: level,
                    children: parseOutlineItems(rawChildren)
                )
            }
        }

        @MainActor
        private func updatePageState(from body: [String: Any]) {
            if let currentPage = body["currentPage"] as? Int {
                if parent.currentPage != currentPage { parent.currentPage = currentPage }
                lastSentPage = currentPage
            }

            if let pageCount = body["pageCount"] as? Int, parent.pageCount != pageCount {
                parent.pageCount = pageCount
            }
        }

        @MainActor
        private func updateZoomState(from body: [String: Any]) {
            if let zoomScale = body["zoomScale"] as? Double {
                if abs(parent.zoomScale - zoomScale) > 0.001 { parent.zoomScale = zoomScale }
                lastSentZoomScale = zoomScale
            }
        }

        @MainActor
        private func applySelectionGateAction(_ action: PDFSelectionGateAction) {
            switch action {
            case .ignore:
                return
            case .clear:
                parent.selectedContext = nil
                parent.selectionAnchorRect = nil
            case .commit(let snapshot):
                parent.selectedContext = snapshot.context
                parent.selectionAnchorRect = snapshot.anchorRect
            case .updateAnchorOnly(let anchorRect):
                if parent.selectionAnchorRect != anchorRect {
                    parent.selectionAnchorRect = anchorRect
                }
            }
        }

        @MainActor
        private func makeSelectionSnapshot(from body: [String: Any]) -> PDFSelectionSnapshot? {
            let text = (body["selectedText"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                return nil
            }

            let pageStart = body["pageStart"] as? Int
            let pageEnd = body["pageEnd"] as? Int
            let pageRange: ClosedRange<Int>
            if let pageStart, let pageEnd {
                pageRange = min(pageStart, pageEnd)...max(pageStart, pageEnd)
            } else {
                pageRange = parent.currentPage...parent.currentPage
            }

            let rawRects = body["selectionRects"] as? [[String: Any]] ?? []
            let rawParsedRects = rawRects.compactMap { dict -> NormalizedPDFRect? in
                guard let x = dict["x"] as? Double,
                      let y = dict["y"] as? Double,
                      let width = dict["width"] as? Double,
                      let height = dict["height"] as? Double else {
                    return nil
                }
                let rect = NormalizedPDFRect(x: x, y: y, width: width, height: height)
                return rect.isEmpty ? nil : rect
            }
            let selectionRects = NormalizedPDFRect.sanitizedHighlightRects(rawParsedRects)

            let context = PDFSelectionContext(
                paperID: parent.paperID,
                attachmentID: parent.attachmentID,
                selectedText: text,
                pageRange: pageRange,
                selectionRects: selectionRects,
                rendererKind: .pdfJS
            )
            return PDFSelectionSnapshot(context: context, anchorRect: anchorRect(from: body))
        }

        private func anchorRect(from body: [String: Any]) -> CGRect? {
            guard let x = body["anchorX"] as? Double,
                  let y = body["anchorY"] as? Double,
                  let width = body["anchorWidth"] as? Double,
                  let height = body["anchorHeight"] as? Double else {
                return nil
            }
            return CGRect(x: x, y: y, width: width, height: height)
        }
    }
}

final class PDFJSURLSchemeHandler: NSObject, WKURLSchemeHandler {
    private let runtimeService: PDFJSRuntimeService

    init(runtimeService: PDFJSRuntimeService) {
        self.runtimeService = runtimeService
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard urlSchemeTask.request.httpMethod == nil || urlSchemeTask.request.httpMethod == "GET" else {
            urlSchemeTask.didFailWithError(CocoaError(.fileReadNoPermission))
            return
        }

        guard let requestURL = urlSchemeTask.request.url,
              requestURL.host == "reader" else {
            urlSchemeTask.didFailWithError(CocoaError(.fileNoSuchFile))
            return
        }

        do {
            let resource = try runtimeService.resourceResponse(for: requestURL)
            let response = URLResponse(
                url: requestURL,
                mimeType: resource.mimeType,
                expectedContentLength: resource.data.count,
                textEncodingName: nil
            )
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(resource.data)
            urlSchemeTask.didFinish()
        } catch {
            urlSchemeTask.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
