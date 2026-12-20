import Foundation

/// 一个附件对应一个阅读标签。正文入口、附件入口和同一文件的引用共享同一份阅读状态。
package struct ProjectWorkspaceFile: Identifiable, Equatable, Sendable {
    package let id: String
    package let paperID: String
    package let title: String
    let paperTitle: String
    let kind: PaperTextSourceKind
    let isPrimary: Bool
    let isMain: Bool
    let isExcluded: Bool
    let isIndexable: Bool

    package init?(_ status: ProjectSourceIndexStatus) {
        guard let id = status.attachmentID else { return nil }
        self.id = id
        paperID = status.paper.id
        paperTitle = status.paper.title
        isPrimary = status.paper.mainAttachmentID == id || status.sourceKind == .paperPDF
        title = isPrimary ? status.paper.title : status.attachmentFileName ?? status.sourceTitle
        kind = status.sourceKind
        isMain = status.ref.role == .main && isPrimary
        isExcluded = status.isExcluded
        isIndexable = status.isIndexable
    }

    var isPDF: Bool { kind == .paperPDF || kind == .supplementaryPDF }
    var canUseInChat: Bool { isIndexable && !isExcluded }

    func location(page: Int? = nil) -> ProjectReadingLocation {
        ProjectReadingLocation(paperID: paperID, attachmentID: id, pageIndex: isPDF ? page : nil)
    }
}

package struct ProjectWorkspaceNavigation {
    struct Tab: Identifiable {
        let id: String
        var position: ProjectReadingLocation
        var requestedPage: Int?
        var navigationToken = UUID()
        var captureToken = UUID()
        var excerpt = ""
        var rects: [NormalizedPDFRect] = []
        var closeRequested = false
    }

    /// 快照只在显式切换、跨文件跳转时生成。连续滚动不会淹没后退历史。
    private struct Visit: Equatable {
        let left: ProjectReadingLocation?
        let right: ProjectReadingLocation?
        let focusRight: Bool

        var focused: ProjectReadingLocation? { focusRight ? right : left }

        func contains(_ id: String) -> Bool {
            left?.attachmentID == id || right?.attachmentID == id
        }
    }

    package private(set) var files: [ProjectWorkspaceFile] = []
    private(set) var tabs: [Tab] = []
    private(set) var leftID: String?
    private(set) var rightID: String?
    private var focusRight = false
    private var back: [Visit] = []
    private var forward: [Visit] = []
    private var recency = ReaderTabRecency()
    private var initialized = false

    package init() {}

    package var focusedID: String? { focusRight ? rightID : leftID }
    package var isComparing: Bool { rightID != nil }
    package var showingNotes: Bool { initialized && leftID == nil }
    package var canGoBack: Bool { !back.isEmpty }
    package var canGoForward: Bool { !forward.isEmpty }
    package var openIDs: [String] { tabs.map(\.id) }
    var focusedFile: ProjectWorkspaceFile? { file(focusedID) }
    var canCompare: Bool { focusedFile != nil && files.count > 1 }
    var resumeKey: String { initialized ? focusedID ?? "notes" : "" }
    package var current: ProjectReadingLocation? { position(focusedID) }
    package var comparison: ProjectReadingLocation? { position(focusRight ? leftID : rightID) }

    private var visit: Visit { Visit(left: position(leftID), right: position(rightID), focusRight: focusRight) }

    func file(_ id: String?) -> ProjectWorkspaceFile? {
        files.first { $0.id == id }
    }

    func file(at location: ProjectReadingLocation) -> ProjectWorkspaceFile? {
        if let id = location.attachmentID {
            return files.first { $0.id == id && $0.paperID == location.paperID }
        }
        return files.first { $0.paperID == location.paperID && $0.isPrimary }
    }

    private func position(_ id: String?) -> ProjectReadingLocation? {
        tabs.first { $0.id == id }?.position
    }

    func keepLoaded(_ id: String) -> Bool {
        id == leftID || id == rightID || (!isComparing && recency.keepsRenderer(for: id))
    }

    package mutating func updateFiles(_ next: [ProjectWorkspaceFile], resume: String? = nil) {
        files = next
        let ids = Set(next.map(\.id))
        for id in openIDs where !ids.contains(id) { discard(id) }
        if !initialized {
            guard !next.isEmpty else { return }
            initialized = true
            if resume != "notes", let initial = file(resume) ?? next.first(where: \.isMain) ?? next.first {
                leftID = ensureTab(initial, page: nil)
                recency.activate(initial.id)
            }
        }
    }

    /// 只将未排除的材料写入请求。显式引用仍会在用例层二次校验。
    package func turn(scope: ProjectQuestionScope) -> ProjectTurnContext {
        func allowed(_ position: ProjectReadingLocation?) -> ProjectReadingLocation? {
            guard let position, file(at: position)?.canUseInChat == true else { return nil }
            return position
        }
        let previous = back.reversed().compactMap(\.focused).first { position in
            position.attachmentID != current?.attachmentID && position.attachmentID != comparison?.attachmentID
        }
        return ProjectTurnContext(scope: scope, current: allowed(current), comparison: allowed(comparison), previous: allowed(previous))
    }

    package mutating func recordPosition(_ position: ProjectReadingLocation, in id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }), position.attachmentID == id,
              position.paperID == tabs[index].position.paperID, position != tabs[index].position else { return }
        tabs[index].position = position
        if !tabs[index].rects.isEmpty || !tabs[index].excerpt.isEmpty {
            tabs[index].rects = []
            tabs[index].excerpt = ""
        }
    }

    package mutating func focus(_ id: String) {
        guard id == leftID || id == rightID else { return }
        focusRight = id == rightID
        recency.activate(id)
    }

    @discardableResult
    package mutating func open(
        _ location: ProjectReadingLocation, alongside: Bool = false, excerpt: String = "", rects: [NormalizedPDFRect] = []
    ) -> Bool {
        guard let target = file(at: location) else { return false }
        let before = visit
        let id = ensureTab(target, page: location.pageIndex, excerpt: excerpt, rects: rects)
        if alongside, let anchor = focusedID, anchor != id {
            leftID = anchor
            rightID = id
            focusRight = false
        } else if id == rightID || id == leftID {
            focus(id)
        } else if focusRight {
            rightID = id
        } else {
            leftID = id
        }
        if let focusedID { recency.activate(focusedID) }
        remember(before)
        return true
    }

    package mutating func showNotes() {
        guard !showingNotes else { return }
        initialized = true
        let before = visit
        leftID = nil
        rightID = nil
        focusRight = false
        remember(before)
    }

    package mutating func toggleComparison() {
        guard let current = focusedID else { return }
        if isComparing {
            let before = visit
            leftID = current
            rightID = nil
            focusRight = false
            remember(before)
        } else if let other = back.reversed().compactMap(\.focused).first(where: { $0.attachmentID != current })
            .flatMap({ file(at: $0) }) ?? files.first(where: { $0.id != current && $0.isPrimary })
            ?? files.first(where: { $0.id != current }) {
            open(other.location(), alongside: true)
        }
    }

    package mutating func navigateBack() {
        guard let target = back.popLast() else { return }
        forward.append(visit)
        restore(target)
    }

    package mutating func navigateForward() {
        guard let target = forward.popLast() else { return }
        back.append(visit)
        restore(target)
    }

    mutating func requestCapture() {
        guard let index = tabs.firstIndex(where: { $0.id == focusedID }) else { return }
        tabs[index].captureToken = UUID()
    }

    mutating func requestClose(_ id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].closeRequested = true
    }

    package mutating func finishClosing(_ id: String, saved: Bool) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if saved {
            discard(id)
        } else {
            tabs[index].closeRequested = false
            open(tabs[index].position)
        }
    }

    private mutating func discard(_ id: String) {
        recency.remove(id)
        tabs.removeAll { $0.id == id }
        back.removeAll { $0.contains(id) }
        forward.removeAll { $0.contains(id) }
        if leftID == id {
            leftID = rightID ?? recency.lastActiveID ?? tabs.last?.id
            rightID = nil
            focusRight = false
        } else if rightID == id {
            rightID = nil
            focusRight = false
        }
        if let focusedID { recency.activate(focusedID) }
    }

    private mutating func remember(_ before: Visit) {
        guard before != visit else { return }
        back.append(before)
        if back.count > 100 { back.removeFirst() }
        forward.removeAll()
    }

    private mutating func restore(_ target: Visit) {
        leftID = target.left?.attachmentID
        rightID = target.right?.attachmentID
        focusRight = target.focusRight
        for location in [target.left, target.right].compactMap({ $0 }) {
            if let file = file(at: location) { _ = ensureTab(file, page: location.pageIndex) }
        }
        if let focusedID { recency.activate(focusedID) }
    }

    private mutating func ensureTab(
        _ file: ProjectWorkspaceFile, page: Int?, excerpt: String = "", rects: [NormalizedPDFRect] = []
    ) -> String {
        if let index = tabs.firstIndex(where: { $0.id == file.id }) {
            if page != nil || !excerpt.isEmpty || !rects.isEmpty {
                tabs[index].position = file.location(page: page ?? tabs[index].position.pageIndex)
                tabs[index].requestedPage = tabs[index].position.pageIndex
                tabs[index].navigationToken = UUID()
                tabs[index].excerpt = excerpt
                tabs[index].rects = rects
            }
        } else {
            tabs.append(Tab(id: file.id, position: file.location(page: page), requestedPage: page, excerpt: excerpt, rects: rects))
        }
        return file.id
    }
}
