/// 只记录最近访问的两个标签。标签本身和后台任务的生命周期仍由 RootView 管理。
struct ReaderTabRecency {
    private(set) var lastActiveID: String?
    private var previousID: String?

    mutating func activate(_ id: String) {
        guard id != lastActiveID else { return }
        previousID = lastActiveID
        lastActiveID = id
    }

    mutating func remove(_ id: String) {
        if lastActiveID == id {
            lastActiveID = previousID
            previousID = nil
        } else if previousID == id {
            previousID = nil
        }
    }

    func keepsRenderer(for id: String) -> Bool {
        id == lastActiveID || id == previousID
    }
}
