//
//  ServerSentEventParser.swift
//  PaperReaderCore
//
//  作用：提供符合 SSE（Server-Sent Events）规范的按行流式事件解析器，严格保留空行边界。
//  运行：被各 LLM Provider 在 URLSession.AsyncBytes 流式响应消费时调用。
//  输入：逐行解码的 UTF-8 字节流。
//  输出：包含 event 与拼接 data 的 ServerSentEvent 异步回调流。
//  注意事项：URLSession.bytes.lines 会吞掉空行导致 SSE 分包粘连，因此统一经由 forEachEvent 按字节切分。
//

import Foundation

struct ServerSentEvent: Equatable, Sendable {
    let event: String?
    let data: String
}

struct ServerSentEventParser: Sendable {
    private var event: String?
    private var dataLines: [String] = []
    private var bufferedBytes = 0

    mutating func parseLine(_ rawLine: String) throws -> ServerSentEvent? {
        let line = rawLine.trimmingSuffix("\r")
        guard !line.isEmpty else {
            return flush()
        }

        guard !line.hasPrefix(":") else {
            return nil
        }

        let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let field = String(parts[0])
        var value = parts.count > 1 ? String(parts[1]) : ""
        if value.hasPrefix(" ") {
            value.removeFirst()
        }

        switch field {
        case "event":
            if !dataLines.isEmpty {
                let pending = flush()
                event = value
                return pending
            }
            event = value
        case "data":
            bufferedBytes += value.utf8.count
            guard bufferedBytes <= LLMProviderSafety.maxSSEEventBytes,
                  dataLines.count < LLMProviderSafety.maxSSEEventLines else {
                reset()
                throw AppError.llm("Provider 流式事件超出安全限制。")
            }
            dataLines.append(value)
        default:
            break
        }

        return nil
    }

    mutating func finish() -> ServerSentEvent? {
        flush()
    }

    static func forEachEvent<Bytes: AsyncSequence>(
        in bytes: Bytes,
        handle: (ServerSentEvent) throws -> Void
    ) async throws where Bytes.Element == UInt8 {
        var parser = ServerSentEventParser()
        var lineBuffer = Data()
        var bytesSinceCancelCheck = 0
        let maxLineBytes = LLMProviderSafety.maxSSEEventBytes + 64

        func emitLine(from data: Data) throws {
            var lineData = data
            if lineData.last == 0x0D {
                lineData.removeLast()
            }
            let line = String(decoding: lineData, as: UTF8.self)
            if let event = try parser.parseLine(line) {
                try handle(event)
            }
        }

        for try await byte in bytes {
            bytesSinceCancelCheck += 1
            if byte == 0x0A || bytesSinceCancelCheck >= 4_096 {
                try Task.checkCancellation()
                bytesSinceCancelCheck = 0
            }
            if byte == 0x0A {
                try emitLine(from: lineBuffer)
                lineBuffer.removeAll(keepingCapacity: true)
            } else {
                lineBuffer.append(byte)
                if lineBuffer.count > maxLineBytes {
                    lineBuffer.removeAll()
                    throw AppError.llm("Provider 流式事件超出安全限制。")
                }
            }
        }

        try Task.checkCancellation()
        if !lineBuffer.isEmpty {
            try emitLine(from: lineBuffer)
            lineBuffer.removeAll()
        }
        if let event = parser.finish() {
            try handle(event)
        }
    }

    private mutating func flush() -> ServerSentEvent? {
        guard event != nil || !dataLines.isEmpty else {
            return nil
        }

        let result = ServerSentEvent(event: event, data: dataLines.joined(separator: "\n"))
        reset()
        return result
    }

    private mutating func reset() {
        event = nil
        dataLines = []
        bufferedBytes = 0
    }
}

private extension String {
    func trimmingSuffix(_ suffix: Character) -> String {
        guard last == suffix else {
            return self
        }
        return String(dropLast())
    }
}
