import Foundation

/// 只在下一次操作或离开时确认上一段时间，避免先写入再扣除整段空闲。
struct PaperReadingSession {
    private static let idleLimit: TimeInterval = 5 * 60
    let paperID: String
    private var lastActivity: TimeInterval
    private(set) var confirmed: TimeInterval = 0

    init(paperID: String, at now: TimeInterval) {
        self.paperID = paperID
        lastActivity = now
    }

    mutating func record(at now: TimeInterval) {
        guard now > lastActivity else { return }
        let gap = now - lastActivity
        if gap < Self.idleLimit { confirmed += gap }
        lastActivity = now
    }

    mutating func takeConfirmedTime() -> TimeInterval {
        defer { confirmed = 0 }
        return confirmed
    }
}
