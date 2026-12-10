//
//  PDFSelectionCommitGateTests.swift
//  PaperReaderCoreTests
//
//  作用：针对 PDFSelectionCommitGate 状态机的单元测试，验证鼠标未松开时拦截中间选区、松开后一次性提交、防重复翻译、快速连击 token 隔离与非指针选区放行。
//  运行：在安装 Xcode 工具链后通过 `swift test --filter PDFSelectionCommitGateTests` 运行。
//  输入：构造的 PDFSelectionSnapshot、指针生命周期事件与内存翻译桩。
//  输出：断言各状态转移与 TranslateSelectionUseCase 调用次数符合预期。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过，等效核心用例亦在 PaperReaderSmokeTests 中执行。
//

import CoreGraphics
import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class PDFSelectionCommitGateTests: XCTestCase {
    func testDraggingDefersCommitUntilPointerReleaseAndAvoidsDuplicateRelease() async throws {
        var gate = PDFSelectionCommitGate()
        var published: PDFSelectionContext?
        let provider = CountingTranslationProvider()
        let translateUseCase = TranslateSelectionUseCase(translationProvider: provider)

        let (token, beginAction) = gate.beginPointerSelection(currentPublishedSelection: published)
        XCTAssertEqual(beginAction, .ignore)
        XCTAssertTrue(gate.isPointerSelecting)

        for partial in ["A", "Att", "Attention", "Attention is all"] {
            let snapshot = makeSnapshot(text: partial)
            let dragAction = gate.handleSelectionChanged(
                snapshot,
                isPrimaryMouseButtonDown: true,
                currentPublishedSelection: published
            )
            XCTAssertEqual(dragAction, .ignore)
        }
        XCTAssertEqual(provider.receivedTexts.count, 0)

        let finalText = "Attention is all you need."
        let finalSnapshot = makeSnapshot(text: finalText)
        let endAction = gate.finishPointerSelection(
            token: token,
            finalSnapshot: finalSnapshot,
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: published
        )
        guard case .commit(let committed) = endAction else {
            return XCTFail("Expected .commit on mouse release, got \(endAction)")
        }
        XCTAssertEqual(committed.context.selectedText, finalText)
        published = committed.context
        _ = try await translateUseCase.execute(selection: committed.context, serviceKindOverride: .llm)
        XCTAssertEqual(provider.receivedTexts, [finalText])

        // 重复的 mouseUp / 监听回调必须幂等忽略
        let duplicateEnd = gate.finishPointerSelection(
            token: token,
            finalSnapshot: finalSnapshot,
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: published
        )
        XCTAssertEqual(duplicateEnd, .ignore)

        // 释放后到达的等价通知只能更新锚点，不能重新生成选区并触发二次翻译
        let trailingSnapshot = makeSnapshot(text: finalText, anchorRect: CGRect(x: 20, y: 30, width: 120, height: 18))
        let trailingAction = gate.handleSelectionChanged(
            trailingSnapshot,
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: published
        )
        XCTAssertEqual(trailingAction, .updateAnchorOnly(CGRect(x: 20, y: 30, width: 120, height: 18)))
        XCTAssertEqual(provider.receivedTexts, [finalText])
    }

    func testNewDragClearsExistingPublishedSelectionImmediately() {
        var gate = PDFSelectionCommitGate()
        let existing = makeSnapshot(text: "Old selection").context

        let (token, beginAction) = gate.beginPointerSelection(
            initialSelection: existing,
            currentPublishedSelection: existing
        )
        XCTAssertEqual(beginAction, .clear)

        let published: PDFSelectionContext? = nil
        let dragAction = gate.handleSelectionChanged(
            makeSnapshot(text: "New"),
            isPrimaryMouseButtonDown: true,
            currentPublishedSelection: published
        )
        XCTAssertEqual(dragAction, .ignore)

        let endAction = gate.finishPointerSelection(
            token: token,
            finalSnapshot: makeSnapshot(text: "New selection"),
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: published
        )
        guard case .commit(let committed) = endAction else {
            return XCTFail("Expected .commit for new selection, got \(endAction)")
        }
        XCTAssertEqual(committed.context.selectedText, "New selection")
    }

    func testStaleTokenFromRapidClickIsIgnoredWhenNewerGestureStarts() {
        var gate = PDFSelectionCommitGate()
        let (firstToken, _) = gate.beginPointerSelection(currentPublishedSelection: nil)
        let (secondToken, _) = gate.beginPointerSelection(currentPublishedSelection: nil)
        XCTAssertNotEqual(firstToken, secondToken)

        let staleEnd = gate.finishPointerSelection(
            token: firstToken,
            finalSnapshot: makeSnapshot(text: "Word"),
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: nil
        )
        XCTAssertEqual(staleEnd, .ignore)
        XCTAssertTrue(gate.isPointerSelecting)

        let currentEnd = gate.finishPointerSelection(
            token: secondToken,
            finalSnapshot: makeSnapshot(text: "Whole paragraph."),
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: nil
        )
        guard case .commit(let committed) = currentEnd else {
            return XCTFail("Expected .commit for second token, got \(currentEnd)")
        }
        XCTAssertEqual(committed.context.selectedText, "Whole paragraph.")
    }

    func testModalTrackingCheckWaitsUntilPrimaryMouseButtonReleased() {
        var gate = PDFSelectionCommitGate()
        let (token, _) = gate.beginPointerSelection(currentPublishedSelection: nil)

        let stillDownAction = gate.finishPointerSelection(
            token: token,
            finalSnapshot: makeSnapshot(text: "Partial"),
            isPrimaryMouseButtonDown: true,
            currentPublishedSelection: nil
        )
        XCTAssertEqual(stillDownAction, .ignore)
        XCTAssertTrue(gate.isPointerSelecting)

        let releasedAction = gate.finishPointerSelection(
            token: token,
            finalSnapshot: makeSnapshot(text: "Complete"),
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: nil
        )
        guard case .commit(let committed) = releasedAction else {
            return XCTFail("Expected .commit once mouse button released, got \(releasedAction)")
        }
        XCTAssertEqual(committed.context.selectedText, "Complete")
    }

    func testUnchangedSelectionClickDoesNotResurrectDismissedCard() {
        var gate = PDFSelectionCommitGate()
        let lingeringSelection = makeSnapshot(text: "Previously selected").context

        let (token, beginAction) = gate.beginPointerSelection(
            initialSelection: lingeringSelection,
            currentPublishedSelection: nil
        )
        XCTAssertEqual(beginAction, .ignore)

        let endAction = gate.finishPointerSelection(
            token: token,
            finalSnapshot: makeSnapshot(text: "Previously selected"),
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: nil
        )
        XCTAssertEqual(endAction, .ignore)
    }

    func testKeyboardSelectionWithoutPointerCommitsImmediately() {
        var gate = PDFSelectionCommitGate()
        let snapshot = makeSnapshot(text: "Select all via Cmd+A")
        let action = gate.handleSelectionChanged(
            snapshot,
            isPrimaryMouseButtonDown: false,
            currentPublishedSelection: nil
        )
        guard case .commit(let committed) = action else {
            return XCTFail("Expected immediate commit for non-pointer selection, got \(action)")
        }
        XCTAssertEqual(committed.context.selectedText, "Select all via Cmd+A")
    }

    func testCancelPointerSelectionResetsStateAndClearsPublishedCard() {
        var gate = PDFSelectionCommitGate()
        let existing = makeSnapshot(text: "Existing").context
        _ = gate.beginPointerSelection(initialSelection: existing, currentPublishedSelection: existing)
        let cancelAction = gate.cancelPointerSelection(currentPublishedSelection: existing)
        XCTAssertEqual(cancelAction, .clear)
        XCTAssertFalse(gate.isPointerSelecting)
    }

    private func makeSnapshot(
        text: String,
        anchorRect: CGRect = CGRect(x: 10, y: 20, width: 100, height: 16)
    ) -> PDFSelectionSnapshot {
        let context = PDFSelectionContext(
            paperID: "paper-1",
            attachmentID: "att-1",
            selectedText: text,
            pageRange: 0...0,
            selectionRects: [NormalizedPDFRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04)],
            rendererKind: .pdfKit
        )
        return PDFSelectionSnapshot(context: context, anchorRect: anchorRect)
    }
}

private final class CountingTranslationProvider: TranslationProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [String] = []

    var receivedTexts: [String] {
        lock.lock()
        defer { lock.unlock() }
        return texts
    }

    func translate(request: TranslationRequest) async throws -> TranslationResult {
        lock.withLock {
            texts.append(request.text)
        }
        return TranslationResult(
            sourceText: request.text,
            sourceLanguage: "en",
            targetLanguage: request.targetLanguage,
            translatedText: "译文: \(request.text)",
            pageRange: request.pageRange
        )
    }
}
#endif
