//
//  SSEParserTests.swift
//  PaperReaderCoreTests
//
//  作用：测试 ServerSentEventParser 多行 data 拼接、注释行跳过及异步字节流空行边界保留。
//  运行：安装完整 Xcode 后通过 `swift test --filter SSEParserTests` 运行。
//  输入：模拟 SSE 行输入与字节序列。
//  输出：断言解析出的 ServerSentEvent 事件切分精确。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class SSEParserTests: XCTestCase {
    func testParserCombinesMultilineDataAndIgnoresComments() throws {
        var parser = ServerSentEventParser()

        XCTAssertNil(try parser.parseLine(": keep-alive"))
        XCTAssertNil(try parser.parseLine("event: message"))
        XCTAssertNil(try parser.parseLine("data: first"))
        XCTAssertNil(try parser.parseLine("data: second"))
        let event = try parser.parseLine("")

        XCTAssertEqual(event, ServerSentEvent(event: "message", data: "first\nsecond"))
    }

    func testParserFlushesDoneEventAndTrailingEvent() throws {
        var parser = ServerSentEventParser()

        XCTAssertNil(try parser.parseLine("data: [DONE]"))
        XCTAssertEqual(try parser.parseLine(""), ServerSentEvent(event: nil, data: "[DONE]"))

        XCTAssertNil(try parser.parseLine("event: error"))
        XCTAssertNil(try parser.parseLine("data: {\"message\":\"failed\"}"))
        XCTAssertEqual(parser.finish(), ServerSentEvent(event: "error", data: "{\"message\":\"failed\"}"))
        XCTAssertNil(parser.finish())
    }

    func testParserAcceptsLargeButBoundedDataEvent() throws {
        var parser = ServerSentEventParser()
        let payload = String(repeating: "x", count: 128 * 1024)

        XCTAssertNil(try parser.parseLine("data: \(payload)"))
        let event = try XCTUnwrap(try parser.parseLine(""))

        XCTAssertEqual(event, ServerSentEvent(event: nil, data: payload))
    }

    func testParserRejectsOversizedDataEvent() throws {
        var parser = ServerSentEventParser()
        let oversizedLine = "data: " + String(repeating: "x", count: LLMProviderSafety.maxSSEEventBytes + 1)

        XCTAssertThrowsError(try parser.parseLine(oversizedLine)) { error in
            XCTAssertFalse(error.localizedDescription.contains(String(repeating: "x", count: 32)))
        }
        XCTAssertNil(parser.finish())
    }

    func testParserRejectsTooManyDataLines() throws {
        var parser = ServerSentEventParser()

        for _ in 0..<LLMProviderSafety.maxSSEEventLines {
            XCTAssertNil(try parser.parseLine("data: x"))
        }

        XCTAssertThrowsError(try parser.parseLine("data: x")) { error in
            XCTAssertFalse(error.localizedDescription.contains(String(repeating: "x", count: 32)))
        }
        XCTAssertNil(parser.finish())
    }

    func testForEachEventPreservesEmptyLinesFromRawByteStream() async throws {
        let rawSSE = "data: {\"chunk\":1}\n\ndata: {\"chunk\":2}\n\n"
        let byteStream = AsyncStream<UInt8> { continuation in
            for byte in Data(rawSSE.utf8) {
                continuation.yield(byte)
            }
            continuation.finish()
        }

        var events: [ServerSentEvent] = []
        try await ServerSentEventParser.forEachEvent(in: byteStream) { event in
            events.append(event)
        }

        XCTAssertEqual(events, [
            ServerSentEvent(event: nil, data: "{\"chunk\":1}"),
            ServerSentEvent(event: nil, data: "{\"chunk\":2}")
        ])
    }
}
#endif
