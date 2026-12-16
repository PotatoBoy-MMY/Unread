import AppKit
import SwiftUI

/// 以只读源文本展示 Markdown 和纯文本，支持原生选择、复制和查找。
struct TextAttachmentPreview: View {
    let file: Attachment
    let url: URL
    let loader: LoadPaperForReadingUseCase
    let findRequest: Int
    let tokens: ThemeTokens
    @State private var content: String?
    @State private var failure: String?

    var body: some View {
        Group {
            if let content, !content.isEmpty {
                ReadOnlyTextView(content: content, findRequest: findRequest, tokens: tokens)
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

    final class Coordinator {
        var lastRequest = 0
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
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        view.textColor = NSColor(tokens.textPrimary)
        view.backgroundColor = NSColor(tokens.backgroundPrimary)
        guard context.coordinator.lastRequest != findRequest else { return }
        context.coordinator.lastRequest = findRequest
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        view.performTextFinderAction(item)
    }
}
