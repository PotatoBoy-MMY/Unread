//
//  PaperHorizontalResizeHandle.swift
//  PaperReaderCore
//
//  作用：提供统一的 macOS 原生水平分栏拉伸手柄（PaperHorizontalResizeHandle）及其纯状态机（PaneResizeHandleState）。
//  运行：挂载于主窗口侧边栏、论文库信息栏、论文阅读器右侧对话/笔记面板及项目详情右侧对话抽屉的分隔线处，底层通过 AppKit NSView 注册 cursorRect、NSTrackingArea 与原生鼠标拖拽事件以稳定显示左右拉伸指针（NSCursor.resizeLeftRight）。
//  输入：ThemeTokens、布局宽度 layoutWidth、命中宽度 hitWidth、启用开关 isEnabled、悬浮提示文案、无障碍标签，以及拖拽开始/变化/结束回调（横向位移以屏幕坐标 deltaX 传递）。
//  输出：带悬停与拖拽高亮反馈的垂直分隔线，以及在悬停与拖拽全过程均不闪烁、不残留卡死的左右拉伸指针交互。
//  注意事项：全程使用 NSCursor.set() 配合 resetCursorRects 与 cursorUpdate，不使用全局 NSCursor.push/pop 栈；当阅读标签页保活隐藏（isEnabled == false）或被弹窗遮挡时自动停用命中与光标接管。
//

import AppKit
import SwiftUI

/// 分栏拉伸手柄的纯状态机：统一管理悬停、拖拽与横向屏幕坐标位移，便于无窗口单元测试。
public struct PaneResizeHandleState: Equatable, Sendable {
    public private(set) var isHovering: Bool = false
    public private(set) var isDragging: Bool = false
    public private(set) var dragStartScreenX: CGFloat?

    public init() {}

    /// 当前是否应当显示左右拉伸指针。
    public var showsResizeCursor: Bool {
        isHovering || isDragging
    }

    /// 当前分隔线是否应当高亮加粗。
    public var isHighlighted: Bool {
        isHovering || isDragging
    }

    /// 更新悬停状态；若正在拖拽则保持活跃态不丢失高亮与拉伸指针。
    @discardableResult
    public mutating func setHovering(_ hovering: Bool) -> Bool {
        guard isHovering != hovering else { return false }
        isHovering = hovering
        return true
    }

    /// 记录按下时的屏幕横坐标并进入拖拽态。
    public mutating func beginDrag(atScreenX screenX: CGFloat) {
        isDragging = true
        isHovering = true
        dragStartScreenX = screenX
    }

    /// 计算当前拖拽相对起点的横向位移（向右为正、向左为负）。
    public func dragDelta(atScreenX screenX: CGFloat) -> CGFloat? {
        guard isDragging, let startX = dragStartScreenX else {
            return nil
        }
        return screenX - startX
    }

    /// 结束拖拽并根据松手时指针是否仍位于手柄区域更新悬停态；返回此前是否处于拖拽态。
    @discardableResult
    public mutating func endDrag(pointerStillInside: Bool) -> Bool {
        let wasDragging = isDragging
        isDragging = false
        dragStartScreenX = nil
        isHovering = pointerStillInside
        return wasDragging
    }

    /// 重置所有交互态（视图离屏、失活或停用时调用）；返回重置前是否处于拖拽态。
    @discardableResult
    public mutating func reset() -> Bool {
        let wasDragging = isDragging
        isDragging = false
        dragStartScreenX = nil
        isHovering = false
        return wasDragging
    }
}

/// 统一的水平分栏拉伸手柄：基于 AppKit NSView 稳定接管 `NSCursor.resizeLeftRight` 与拖拽手势。
public struct PaperHorizontalResizeHandle: View {
    private let tokens: ThemeTokens
    private let layoutWidth: CGFloat
    private let hitWidth: CGFloat
    private let isEnabled: Bool
    private let helpText: String?
    private let accessibilityLabelText: String
    private let onDragBegan: () -> Void
    private let onDragChanged: (CGFloat) -> Void
    private let onDragEnded: () -> Void

    @State private var isActive = false

    public init(
        tokens: ThemeTokens,
        layoutWidth: CGFloat = 1,
        hitWidth: CGFloat = 10,
        isEnabled: Bool = true,
        helpText: String? = nil,
        accessibilityLabel: String,
        onDragBegan: @escaping () -> Void = {},
        onDragChanged: @escaping (CGFloat) -> Void,
        onDragEnded: @escaping () -> Void = {}
    ) {
        self.tokens = tokens
        self.layoutWidth = max(1, layoutWidth)
        self.hitWidth = max(max(1, layoutWidth), hitWidth)
        self.isEnabled = isEnabled
        self.helpText = helpText
        self.accessibilityLabelText = accessibilityLabel
        self.onDragBegan = onDragBegan
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
    }

    public var body: some View {
        PaperDivider(
            tokens: tokens,
            strength: isActive ? .strong : .standard,
            isVertical: true
        )
        .allowsHitTesting(false)
        .frame(width: layoutWidth)
        .frame(maxHeight: .infinity)
        .overlay {
            HorizontalResizeHandleRepresentable(
                isEnabled: isEnabled,
                helpText: helpText,
                accessibilityLabelText: accessibilityLabelText,
                onActiveStateChanged: { active in
                    if isActive != active {
                        isActive = active
                    }
                },
                onDragBegan: onDragBegan,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded
            )
            .frame(width: hitWidth)
            .frame(maxHeight: .infinity)
        }
        .zIndex(10)
    }
}

private struct HorizontalResizeHandleRepresentable: NSViewRepresentable {
    let isEnabled: Bool
    let helpText: String?
    let accessibilityLabelText: String
    let onActiveStateChanged: (Bool) -> Void
    let onDragBegan: () -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void

    func makeNSView(context: Context) -> HorizontalResizeHandleNSView {
        let view = HorizontalResizeHandleNSView()
        applyConfiguration(to: view)
        return view
    }

    func updateNSView(_ nsView: HorizontalResizeHandleNSView, context: Context) {
        applyConfiguration(to: nsView)
    }

    static func dismantleNSView(_ nsView: HorizontalResizeHandleNSView, coordinator: ()) {
        nsView.cleanupInteractionState()
    }

    private func applyConfiguration(to view: HorizontalResizeHandleNSView) {
        view.onActiveStateChanged = onActiveStateChanged
        view.onDragBegan = onDragBegan
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        view.configuredToolTip = helpText
        view.setAccessibilityRole(.splitter)
        view.setAccessibilityLabel(accessibilityLabelText)
        view.isInteractionEnabled = isEnabled
    }
}

/// 底层 AppKit 拉伸手柄视图：直接参与 NSWindow cursorRects、cursorUpdate 与原生鼠标拖拽，避免邻接 WKWebView / PDFView 覆盖指针。
final class HorizontalResizeHandleNSView: NSView {
    var onActiveStateChanged: ((Bool) -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragChanged: ((CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?

    private(set) var state = PaneResizeHandleState()
    private var trackingArea: NSTrackingArea?
    private var didApplyResizeCursor = false

    var configuredToolTip: String? {
        didSet {
            toolTip = isInteractionEnabled ? configuredToolTip : nil
        }
    }

    var isInteractionEnabled: Bool = true {
        didSet {
            guard isInteractionEnabled != oldValue else { return }
            isHidden = !isInteractionEnabled
            toolTip = isInteractionEnabled ? configuredToolTip : nil
            if !isInteractionEnabled {
                cleanupInteractionState()
                removeExistingTrackingArea()
            } else {
                updateTrackingAreas()
            }
            window?.invalidateCursorRects(for: self)
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        isInteractionEnabled
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isInteractionEnabled, !isHidden else {
            return nil
        }
        return super.hitTest(point)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let oldWindow = window {
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.didResignKeyNotification,
                object: oldWindow
            )
        }
        if newWindow == nil {
            cleanupInteractionState()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleWindowDidResignKey(_:)),
                name: NSWindow.didResignKeyNotification,
                object: window
            )
            updateTrackingAreas()
            window.invalidateCursorRects(for: self)
        }
    }

    @objc
    private func handleWindowDidResignKey(_ notification: Notification) {
        cleanupInteractionState()
    }

    override func resetCursorRects() {
        discardCursorRects()
        guard isInteractionEnabled, !isHidden, !bounds.isEmpty else {
            return
        }
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        removeExistingTrackingArea()
        guard isInteractionEnabled, !isHidden else {
            return
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [
                .mouseEnteredAndExited,
                .mouseMoved,
                .cursorUpdate,
                .activeInKeyWindow,
                .inVisibleRect
            ],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        guard isInteractionEnabled else {
            super.cursorUpdate(with: event)
            return
        }
        if state.isDragging || isPointerActivelyOverSelf() {
            applyResizeCursor()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard isInteractionEnabled else { return }
        guard state.isDragging || isPointerActivelyOverSelf() else { return }
        applyHoverState(true)
        applyResizeCursor()
    }

    override func mouseMoved(with event: NSEvent) {
        guard isInteractionEnabled else { return }
        if state.isDragging || isPointerActivelyOverSelf() {
            applyHoverState(true)
            // 邻接的 WKWebView / PDFView 可能会在移出后异步回写箭头或工字指针，这里持续保底为左右拉伸指针。
            applyResizeCursor()
        } else if !state.isDragging, state.isHovering {
            applyHoverState(false)
            restoreArrowCursorIfHoldingResizeCursor()
        }
    }

    override func mouseExited(with event: NSEvent) {
        guard !state.isDragging else {
            applyResizeCursor()
            return
        }
        applyHoverState(false)
        restoreArrowCursorIfHoldingResizeCursor()
    }

    override func mouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        guard isInteractionEnabled, !isHidden, bounds.contains(localPoint) else {
            super.mouseDown(with: event)
            return
        }
        let wasHighlighted = state.isHighlighted
        state.beginDrag(atScreenX: NSEvent.mouseLocation.x)
        applyResizeCursor()
        if wasHighlighted != state.isHighlighted {
            onActiveStateChanged?(state.isHighlighted)
        }
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard state.isDragging, let deltaX = state.dragDelta(atScreenX: NSEvent.mouseLocation.x) else {
            return
        }
        applyResizeCursor()
        onDragChanged?(deltaX)
    }

    override func mouseUp(with event: NSEvent) {
        guard state.isDragging else {
            super.mouseUp(with: event)
            return
        }
        let wasHighlighted = state.isHighlighted
        let stillInside = isInteractionEnabled && isPointerActivelyOverSelf()
        state.endDrag(pointerStillInside: stillInside)
        if wasHighlighted != state.isHighlighted {
            onActiveStateChanged?(state.isHighlighted)
        }
        onDragEnded?()
        if state.showsResizeCursor {
            applyResizeCursor()
        } else {
            restoreArrowCursorIfHoldingResizeCursor()
            window?.invalidateCursorRects(for: self)
        }
    }

    func cleanupInteractionState() {
        let wasHighlighted = state.isHighlighted
        let wasDragging = state.reset()
        if wasHighlighted {
            onActiveStateChanged?(false)
        }
        if wasDragging {
            onDragEnded?()
        }
        restoreArrowCursorIfHoldingResizeCursor()
    }

    private func applyHoverState(_ hovering: Bool) {
        let wasHighlighted = state.isHighlighted
        state.setHovering(hovering)
        if wasHighlighted != state.isHighlighted {
            onActiveStateChanged?(state.isHighlighted)
        }
    }

    private func applyResizeCursor() {
        didApplyResizeCursor = true
        NSCursor.resizeLeftRight.set()
    }

    private func isPointerActivelyOverSelf() -> Bool {
        guard isInteractionEnabled, let window, window.isKeyWindow, !isHiddenOrHasHiddenAncestor else {
            return false
        }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let localPoint = convert(windowPoint, from: nil)
        guard bounds.contains(localPoint) else {
            return false
        }
        guard let contentView = window.contentView else {
            return true
        }
        let contentPoint = contentView.convert(windowPoint, from: nil)
        guard let hitView = contentView.hitTest(contentPoint) else {
            return false
        }
        return hitView === self || hitView.isDescendant(of: self)
    }

    private func restoreArrowCursorIfHoldingResizeCursor() {
        guard didApplyResizeCursor else { return }
        didApplyResizeCursor = false
        if NSCursor.current == NSCursor.resizeLeftRight {
            NSCursor.arrow.set()
        }
    }

    private func removeExistingTrackingArea() {
        if let trackingArea {
            removeTrackingArea(trackingArea)
            self.trackingArea = nil
        }
    }
}
