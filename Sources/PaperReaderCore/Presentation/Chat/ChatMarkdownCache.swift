import Combine

/// 随消息视图释放。连续输出时定期解析最新文本，结束或切换消息时立即同步。
@MainActor
final class ChatMarkdownCache: ObservableObject {
    struct Input: Equatable {
        let id: String
        let content: String
        let rendersMarkdown: Bool
        let isStreaming: Bool
    }

    private(set) var rendered: Input
    @Published private(set) var blocks: [MarkdownMessageBlock]
    private var pending: Input?
    private var task: Task<Void, Never>?

    init(_ input: Input) {
        rendered = input
        blocks = input.rendersMarkdown ? MarkdownMessageParser.parse(input.content) : []
    }

    func update(_ input: Input) {
        if rendered.id == input.id, rendered.rendersMarkdown == input.rendersMarkdown,
           rendered.content == input.content {
            cancel()
            rendered = input
            return
        }
        guard input.isStreaming, input.rendersMarkdown, rendered.id == input.id, !blocks.isEmpty else {
            cancel()
            render(input)
            return
        }
        pending = input
        guard task == nil else { return }
        task = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 60_000_000)
            } catch { return }
            guard !Task.isCancelled, let self, let latest = self.pending else { return }
            self.pending = nil
            self.task = nil
            self.render(latest)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        pending = nil
    }

    private func render(_ input: Input) {
        rendered = input
        blocks = input.rendersMarkdown ? MarkdownMessageParser.parse(input.content) : []
    }
}
