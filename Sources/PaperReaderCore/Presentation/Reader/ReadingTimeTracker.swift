import Combine
import Foundation

/// 所有阅读器共用一个前台会话。切换时旧视图可能稍后才拆卸，用 owner 隔离迟到的事件。
@MainActor
package final class ReadingTimeTracker: ObservableObject {
    @Published package private(set) var totals: [String: TimeInterval] = [:]
    let saveErrors = PassthroughSubject<String, Never>()
    private let recorder: RecordReadingTimeUseCase
    private var owner: UUID?
    private var session: PaperReadingSession?
    private var pending: [String: TimeInterval] = [:]
    private var writer: Task<Void, Never>?

    package init(recorder: RecordReadingTimeUseCase) {
        self.recorder = recorder
    }

    package func start(owner: UUID, paperID: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard self.owner != owner || session?.paperID != paperID else { return }
        if let previous = self.owner { stop(owner: previous, at: now) }
        self.owner = owner
        session = PaperReadingSession(paperID: paperID, at: now)
    }

    package func activity(owner: UUID, paperID: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard self.owner == owner else { return }
        if session?.paperID != paperID {
            start(owner: owner, paperID: paperID, at: now)
            return
        }
        session?.record(at: now)
        if let session, session.confirmed >= 30 { save() }
    }

    package func stop(owner: UUID, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard self.owner == owner else { return }
        session?.record(at: now)
        save()
        session = nil
        self.owner = nil
    }

    package func finish(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) async {
        if let owner { stop(owner: owner, at: now) }
        await writer?.value
        if !pending.isEmpty {
            save()
            await writer?.value
        }
    }

    private func save() {
        if let id = session?.paperID, let seconds = session?.takeConfirmedTime(), seconds > 0 {
            pending[id, default: 0] += seconds
        }
        guard writer == nil, !pending.isEmpty else { return }
        writer = Task {
            defer { writer = nil }
            while let (id, seconds) = pending.first {
                pending[id] = nil
                do {
                    // 论文库可能在写入完成前就已重新加载，用返回的累计值同步可见行。
                    totals[id] = try await recorder.execute(paperID: id, seconds: seconds)
                } catch {
                    pending[id, default: 0] += seconds
                    saveErrors.send("阅读时长保存失败：\(error.localizedDescription)")
                    return
                }
            }
        }
    }
}
