import Foundation

enum DateCoding {
    // 缓存主 formatter（不含小数秒，兼容数据库中已有日期字符串）
    // ISO8601DateFormatter 线程安全（Apple 文档），nonisolated(unsafe) 用于绕过 Sendable 检查
    private nonisolated(unsafe) static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        return f
    }()

    // 带 fractionalSeconds 的 formatter，用于编码时获得更高精度
    private nonisolated(unsafe) static let preciseFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func encode(_ date: Date) -> String {
        formatter.string(from: date)
    }

    static func decode(_ text: String) -> Date {
        // 优先用不带小数秒的 formatter 解析（兼容旧数据）
        if let date = formatter.date(from: text) {
            return date
        }
        // 回退尝试带小数秒的 formatter
        if let date = preciseFormatter.date(from: text) {
            return date
        }
        // 解析失败：使用当前时间而非 .distantPast，避免下游逻辑因远古时间产生意外行为
        #if DEBUG
        print("[DateCoding] 警告：无法解析日期字符串「\(text)」，使用当前时间作为 fallback")
        #endif
        return Date()
    }
}
