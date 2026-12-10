//
//  ReaderFocusBandOverlay.swift
//  PaperReaderCore
//
//  作用：实现阅读器「聚焦阅读带（方向 4）」非侵入式遮罩叠层与指针位置追踪。
//  运行：由 ReaderView 覆盖于 PDFKit / PDF.js 阅读区域上方，并供设置页实时预览复用。
//  输入：ReaderFocusBandSettings 参数（开关、跟随/固定、高度、压暗强度、羽化过渡、固定比例、底部引导线）及纸面明暗极性。
//  输出：柔和压暗上下非阅读区、保留清晰阅读带的无交互阻塞叠层。
//  注意事项：AppKit 鼠标追踪视图重写 hitTest 返回 nil，SwiftUI 叠层禁用 hit-testing，确保不拦截划词、滚动与链接点击。
//

import AppKit
import SwiftUI

struct ReaderFocusBandOverlay: View {
    let settings: ReaderFocusBandSettings
    let isDarkSurface: Bool

    @State private var cursorY: CGFloat?

    var body: some View {
        GeometryReader { geometry in
            let height = max(0, geometry.size.height)
            let fallbackY: CGFloat = height * CGFloat(settings.fixedVerticalRatio)
            let centerY: CGFloat = settings.followCursor ? (cursorY ?? fallbackY) : fallbackY

            ZStack(alignment: .top) {
                FocusBandCursorTrackerView(
                    isActive: settings.isEnabled && settings.followCursor
                ) { nextY in
                    cursorY = nextY
                }
                .allowsHitTesting(false)

                ReaderFocusBandVisualLayer(
                    centerY: centerY,
                    viewportHeight: height,
                    settings: settings,
                    isDarkSurface: isDarkSurface
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct ReaderFocusBandVisualLayer: View {
    let centerY: CGFloat
    let viewportHeight: CGFloat
    let settings: ReaderFocusBandSettings
    let isDarkSurface: Bool

    var body: some View {
        let height = max(0, viewportHeight)
        let bandHeight = CGFloat(settings.bandHeight)
        let feather = CGFloat(settings.edgeFeather)
        let dimOpacity = settings.dimOpacity

        let clampedCenter = min(max(0, centerY), height)
        let clearTop = max(0, clampedCenter - bandHeight * 0.5)
        let clearBottom = min(height, clampedCenter + bandHeight * 0.5)
        let topSolidEnd = max(0, clearTop - feather)
        let bottomSolidStart = min(height, clearBottom + feather)

        let topFeatherHeight = max(0, clearTop - topSolidEnd)
        let clearHeight = max(0, clearBottom - clearTop)
        let bottomFeatherHeight = max(0, bottomSolidStart - clearBottom)
        let bottomSolidHeight = max(0, height - bottomSolidStart)

        let topEdgeProgress = feather > 0 ? min(1, clearTop / feather) : 1
        let bottomEdgeProgress = feather > 0 ? min(1, (height - clearBottom) / feather) : 1

        let fullVeil = veilColor(opacity: dimOpacity)
        let topFeatherStartColor = veilColor(opacity: dimOpacity * topEdgeProgress)
        let bottomFeatherEndColor = veilColor(opacity: dimOpacity * bottomEdgeProgress)
        let guideColor = isDarkSurface
            ? Color.white.opacity(0.22)
            : Color(red: 0.25, green: 0.22, blue: 0.18).opacity(0.24)

        VStack(spacing: 0) {
            if topSolidEnd > 0 {
                Rectangle()
                    .fill(fullVeil)
                    .frame(height: topSolidEnd)
            }

            if topFeatherHeight > 0 {
                LinearGradient(
                    colors: [topFeatherStartColor, .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: topFeatherHeight)
            }

            Rectangle()
                .fill(Color.clear)
                .frame(height: clearHeight)
                .overlay(alignment: .bottom) {
                    if settings.showsGuideLine, clearBottom < height {
                        Rectangle()
                            .fill(guideColor)
                            .frame(height: 1)
                    }
                }

            if bottomFeatherHeight > 0 {
                LinearGradient(
                    colors: [.clear, bottomFeatherEndColor],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: bottomFeatherHeight)
            }

            if bottomSolidHeight > 0 {
                Rectangle()
                    .fill(fullVeil)
                    .frame(height: bottomSolidHeight)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .top)
        .allowsHitTesting(false)
    }

    private func veilColor(opacity: Double) -> Color {
        if isDarkSurface {
            return Color.black.opacity(opacity)
        }
        return Color(red: 0.14, green: 0.13, blue: 0.11).opacity(opacity)
    }
}

private struct FocusBandCursorTrackerView: NSViewRepresentable {
    let isActive: Bool
    let onCursorYChanged: (CGFloat?) -> Void

    func makeNSView(context: Context) -> FocusBandPassthroughNSView {
        let view = FocusBandPassthroughNSView(frame: .zero)
        view.onCursorYChanged = onCursorYChanged
        view.isTrackingActive = isActive
        return view
    }

    func updateNSView(_ nsView: FocusBandPassthroughNSView, context: Context) {
        nsView.onCursorYChanged = onCursorYChanged
        nsView.isTrackingActive = isActive
    }

    static func dismantleNSView(_ nsView: FocusBandPassthroughNSView, coordinator: ()) {
        nsView.stopTracking()
    }
}

private final class FocusBandPassthroughNSView: NSView {
    var onCursorYChanged: ((CGFloat?) -> Void)?
    var isTrackingActive = false {
        didSet {
            if isTrackingActive != oldValue {
                syncMonitor()
            }
        }
    }

    private var eventMonitor: Any?
    private var lastReportedY: CGFloat?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncMonitor()
    }

    func stopTracking() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        lastReportedY = nil
    }

    private func syncMonitor() {
        guard isTrackingActive, let window else {
            stopTracking()
            return
        }

        window.acceptsMouseMovedEvents = true
        guard eventMonitor == nil else {
            return
        }

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.handleMouseEvent(event)
            return event
        }
    }

    private func handleMouseEvent(_ event: NSEvent) {
        guard isTrackingActive,
              let window,
              event.window === window else {
            return
        }

        let localPoint = convert(event.locationInWindow, from: nil)
        guard bounds.contains(localPoint) else {
            return
        }

        if let lastReportedY, abs(lastReportedY - localPoint.y) < 1.5 {
            return
        }
        lastReportedY = localPoint.y
        DispatchQueue.main.async { [weak self] in
            self?.onCursorYChanged?(localPoint.y)
        }
    }
}
