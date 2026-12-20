import AppKit
import SwiftUI

/// 以只读源文本展示 Markdown 和纯文本，支持原生选择、复制和查找。
struct TextAttachmentPreview: View {
    let file: Attachment
    let url: URL
    let loader: LoadPaperForReadingUseCase
    let findRequest: Int
    let tokens: ThemeTokens
    var onQuote: ((PDFSelectionContext) -> Void)?
    var highlightRequest: ProjectHighlightRequest?
    @State private var content: String?
    @State private var failure: String?
    @State private var selectedText = ""
    @State private var clearToken = 0

    var body: some View {
        Group {
            if let content, !content.isEmpty {
                ReadOnlyTextView(
                    content: content, findRequest: findRequest, tokens: tokens,
                    selectedText: onQuote == nil ? nil : $selectedText,
                    clearToken: clearToken, highlightRequest: highlightRequest
                )
                .overlay(alignment: .bottomTrailing) {
                    if let onQuote, !selectedText.isEmpty {
                        Button {
                            onQuote(PDFSelectionContext(
                                paperID: file.paperID, attachmentID: file.id, selectedText: selectedText,
                                pageRange: nil, rendererKind: .text
                            ))
                            selectedText = ""
                            clearToken &+= 1
                        } label: {
                            Label("引用这段", systemImage: "quote.opening")
                        }
                        .buttonStyle(PaperGlassButtonStyle(.primary, compact: true))
                        .padding(12)
                    }
                }
            } else if let failure {
                VStack(spacing: 12) {
                    Text(failure).foregroundStyle(tokens.textSecondary)
                    Button("用系统默认方式打开") { NSWorkspace.shared.open(url) }
                        .buttonStyle(PaperGlassButtonStyle(.secondary, compact: true))
                }
            } else if content != nil {
                Text("文件为空").foregroundStyle(tokens.textSecondary)
            } else {
                ProgressView()
            }
        }
        .task(id: file.id) {
            guard content == nil else { return }
            do {
                content = try await loader.previewText(for: file)
            } catch is CancellationError {
                return
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private struct ReadOnlyTextView: NSViewRepresentable {
    let content: String
    let findRequest: Int
    let tokens: ThemeTokens
    let selectedText: Binding<String>?
    let clearToken: Int
    let highlightRequest: ProjectHighlightRequest?

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var lastRequest = 0
        var lastClearToken = 0
        var selection: Binding<String>?
        var lastHighlight: ProjectHighlightRequest?
        var highlightTask: Task<Void, Never>?

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let selection, let view = notification.object as? NSTextView else { return }
            let range = view.selectedRange()
            let text = range.location == NSNotFound || range.length == 0
                ? "" : (view.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            if selection.wrappedValue != text { selection.wrappedValue = text }
        }

        func showHighlight(_ request: ProjectHighlightRequest?, in view: NSTextView) {
            guard request != lastHighlight else { return }
            lastHighlight = request
            highlightTask?.cancel()
            guard let request else { return }
            let text = view.string
            highlightTask = Task { [weak view] in
                let range = await Self.match(request.highlight.excerpt, in: text)
                guard let view, let range, !Task.isCancelled else { return }
                view.scrollRangeToVisible(range)
                view.showFindIndicator(for: range)
            }
        }

        nonisolated private static func match(_ excerpt: String, in text: String) async -> NSRange? {
            guard !Task.isCancelled else { return nil }
            return SourceExcerptMatch.uniqueRange(of: excerpt, in: text)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.usesFindBar = true
        view.isRichText = false
        view.textContainerInset = NSSize(width: 24, height: 20)
        view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        view.string = content
        context.coordinator.lastRequest = findRequest
        context.coordinator.lastClearToken = clearToken
        context.coordinator.selection = selectedText
        if selectedText != nil { view.delegate = context.coordinator }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        view.textColor = NSColor(tokens.textPrimary)
        view.backgroundColor = NSColor(tokens.backgroundPrimary)
        context.coordinator.selection = selectedText
        if context.coordinator.lastClearToken != clearToken {
            context.coordinator.lastClearToken = clearToken
            view.setSelectedRange(NSRange(location: 0, length: 0))
        }
        context.coordinator.showHighlight(highlightRequest, in: view)
        guard context.coordinator.lastRequest != findRequest else { return }
        context.coordinator.lastRequest = findRequest
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        view.performTextFinderAction(item)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.highlightTask?.cancel()
        (scroll.documentView as? NSTextView)?.delegate = nil
    }
}
