import Foundation

/// 手动保存、自动保存和退出前保存共用队列。防抖任务取消时，已开始的写入仍需完成。
@MainActor
final class NoteSaveQueue {
    private var tail: Task<Bool, Never>?
    private var revision = 0

    func perform(_ save: @escaping @MainActor () async -> Bool) async -> Bool {
        revision &+= 1
        let current = revision
        let previous = tail
        let task = Task {
            _ = await previous?.value
            return await save()
        }
        tail = task
        let result = await task.value
        if revision == current { tail = nil }
        return result
    }
}
