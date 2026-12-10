//
//  PDFSelectionCommitGate.swift
//  PaperReaderCore
//
//  作用：管理 PDF 阅读器指针划词提交通道，确保鼠标按下拖拽选区过程中不提前提交选区或触发翻译，仅在松开鼠标后一次性提交最终选区，同时兼容键盘等非指针选区。
//  运行：由 PDFReaderRepresentable 与 DarkPDFJSReaderRepresentable 的 Coordinator 在主线程调用。
//  输入：指针按下/松开/取消事件、选区变更快照、鼠标主键实时状态与当前已发布的选区上下文。
//  输出：PDFSelectionGateAction（忽略、清空、提交新选区或仅更新锚点矩形）。
//  注意事项：依赖内容等价判定（忽略 id 与 createdAt），避免重复选区事件生成新 UUID 触发重复翻译请求。
//

import CoreGraphics
import Foundation

public struct PDFSelectionSnapshot: Equatable, Sendable {
    public let context: PDFSelectionContext
    public let anchorRect: CGRect?

    public init(context: PDFSelectionContext, anchorRect: CGRect?) {
        self.context = context
        self.anchorRect = anchorRect
    }

    public func hasSameSelectionContent(as other: PDFSelectionContext?) -> Bool {
        guard let other else {
            return false
        }
        return context.paperID == other.paperID
            && context.attachmentID == other.attachmentID
            && context.selectedText == other.selectedText
            && context.pageRange == other.pageRange
            && context.selectionRects == other.selectionRects
            && context.rendererKind == other.rendererKind
    }
}

public enum PDFSelectionGateAction: Equatable, Sendable {
    case ignore
    case clear
    case commit(PDFSelectionSnapshot)
    case updateAnchorOnly(CGRect?)
}

public struct PDFSelectionCommitGate: Equatable, Sendable {
    public private(set) var isPointerSelecting = false
    public private(set) var gestureToken: UInt64 = 0

    private var didObserveSelectionChangeDuringGesture = false
    private var initialSelectionAtPointerDown: PDFSelectionContext?

    public init() {}

    public mutating func beginPointerSelection(
        initialSelection: PDFSelectionContext? = nil,
        currentPublishedSelection: PDFSelectionContext?
    ) -> (token: UInt64, action: PDFSelectionGateAction) {
        gestureToken &+= 1
        isPointerSelecting = true
        didObserveSelectionChangeDuringGesture = false
        initialSelectionAtPointerDown = initialSelection
        let action: PDFSelectionGateAction = currentPublishedSelection != nil ? .clear : .ignore
        return (gestureToken, action)
    }

    public mutating func handleSelectionChanged(
        _ snapshot: PDFSelectionSnapshot?,
        isPrimaryMouseButtonDown: Bool,
        currentPublishedSelection: PDFSelectionContext?
    ) -> PDFSelectionGateAction {
        if isPointerSelecting || isPrimaryMouseButtonDown {
            didObserveSelectionChangeDuringGesture = true
            return currentPublishedSelection != nil ? .clear : .ignore
        }
        return evaluateFinalSnapshot(snapshot, currentPublishedSelection: currentPublishedSelection)
    }

    public mutating func finishPointerSelection(
        token: UInt64? = nil,
        finalSnapshot: PDFSelectionSnapshot?,
        isPrimaryMouseButtonDown: Bool = false,
        didChangeOverride: Bool? = nil,
        currentPublishedSelection: PDFSelectionContext?
    ) -> PDFSelectionGateAction {
        if let token, token != gestureToken {
            return .ignore
        }
        guard isPointerSelecting else {
            return .ignore
        }
        if isPrimaryMouseButtonDown {
            return .ignore
        }

        isPointerSelecting = false
        let observedChange = didObserveSelectionChangeDuringGesture
        let initialSelection = initialSelectionAtPointerDown
        didObserveSelectionChangeDuringGesture = false
        initialSelectionAtPointerDown = nil

        let didChange: Bool
        if let didChangeOverride {
            didChange = didChangeOverride
        } else {
            didChange = observedChange
                || (finalSnapshot.map { !$0.hasSameSelectionContent(as: initialSelection) } ?? false)
        }

        if !didChange {
            return currentPublishedSelection != nil ? .clear : .ignore
        }

        return evaluateFinalSnapshot(finalSnapshot, currentPublishedSelection: currentPublishedSelection)
    }

    public mutating func cancelPointerSelection(
        currentPublishedSelection: PDFSelectionContext?
    ) -> PDFSelectionGateAction {
        gestureToken &+= 1
        isPointerSelecting = false
        didObserveSelectionChangeDuringGesture = false
        initialSelectionAtPointerDown = nil
        return currentPublishedSelection != nil ? .clear : .ignore
    }

    private func evaluateFinalSnapshot(
        _ snapshot: PDFSelectionSnapshot?,
        currentPublishedSelection: PDFSelectionContext?
    ) -> PDFSelectionGateAction {
        if let snapshot {
            if snapshot.hasSameSelectionContent(as: currentPublishedSelection) {
                return .updateAnchorOnly(snapshot.anchorRect)
            }
            return .commit(snapshot)
        }
        return currentPublishedSelection != nil ? .clear : .ignore
    }
}
