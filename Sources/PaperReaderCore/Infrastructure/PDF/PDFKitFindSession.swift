import PDFKit

/// 在显示文档所在的主运行循环使用 PDFKit 的异步查找。一次会话只接收一条查询的结果。
@MainActor
final class PDFKitFindSession: NSObject {
    private weak var document: PDFDocument?
    private var delay: Task<Void, Never>?
    private var matches: [PDFSelection] = []
    private var completion: (([PDFSelection]) -> Void)?

    init(document: PDFDocument, query: String, completion: @escaping ([PDFSelection]) -> Void) {
        self.document = document
        self.completion = completion
        super.init()
        delay = Task { [weak self, weak document] in
            do {
                try await Task.sleep(nanoseconds: 180_000_000)
            } catch { return }
            guard !Task.isCancelled, let self, let document, self.completion != nil else { return }
            self.delay = nil
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(self.found(_:)), name: .PDFDocumentDidFindMatch, object: document)
            center.addObserver(self, selector: #selector(self.finished(_:)), name: .PDFDocumentDidEndFind, object: document)
            document.beginFindString(query, withOptions: [.caseInsensitive])
        }
    }

    func cancel() {
        guard completion != nil else { return }
        completion = nil
        NotificationCenter.default.removeObserver(self)
        if let delay {
            delay.cancel()
            self.delay = nil
        } else if let document, document.isFinding {
            document.cancelFindString()
        }
        matches = []
    }

    @objc private func found(_ notification: Notification) {
        guard completion != nil,
              let match = notification.userInfo?["PDFDocumentFoundSelection"] as? PDFSelection else { return }
        matches.append(match)
    }

    @objc private func finished(_ notification: Notification) {
        guard let completion else { return }
        self.completion = nil
        NotificationCenter.default.removeObserver(self)
        completion(matches)
        matches = []
    }
}
