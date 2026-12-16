//
//  PaperReadingStatusSlider.swift
//  PaperReaderCore
//
//  作用：提供「未读 / 阅读中 / 已读」三选项滑动状态切换器及其纯几何与三色浅色板解析模型。
//  运行：挂载于 LibraryView 论文列表行尾及 PaperInspectorView 阅读状态区，由 SwiftUI 渲染并响应点击与水平拖拽。
//  输入：当前 PaperReadingStatus、ThemeTokens 及状态切换回调 onSelect。
//  输出：用户点击选项或滑动滑块后回调目标 PaperReadingStatus，并实时呈现浅红、浅绿或浅蓝状态胶囊。
//  注意事项：滑块交互独立于所在列表行双击与拖拽手势；深色模式下先铺底托色以保证浅色胶囊在选中行上清晰可辨。
//

import SwiftUI

public enum PaperReadingStatusHue: Equatable, Sendable {
    case lightRed
    case lightGreen
    case lightBlue
}

public struct PaperReadingStatusPalette: Equatable, Sendable {
    public let hue: PaperReadingStatusHue
    public let trackFill: Color
    public let trackBorder: Color
    public let thumbFill: Color
    public let thumbBorder: Color
    public let activeText: Color

    public init(
        hue: PaperReadingStatusHue,
        trackFill: Color,
        trackBorder: Color,
        thumbFill: Color,
        thumbBorder: Color,
        activeText: Color
    ) {
        self.hue = hue
        self.trackFill = trackFill
        self.trackBorder = trackBorder
        self.thumbFill = thumbFill
        self.thumbBorder = thumbBorder
        self.activeText = activeText
    }

    public static func resolve(
        for status: PaperReadingStatus,
        colorScheme: ColorScheme
    ) -> PaperReadingStatusPalette {
        switch (status, colorScheme) {
        case (.unread, .dark):
            return PaperReadingStatusPalette(
                hue: .lightRed,
                trackFill: Color(red: 0.96, green: 0.52, blue: 0.55).opacity(0.14),
                trackBorder: Color(red: 0.98, green: 0.62, blue: 0.64).opacity(0.28),
                thumbFill: Color(red: 0.98, green: 0.60, blue: 0.62).opacity(0.32),
                thumbBorder: Color(red: 1.00, green: 0.74, blue: 0.76).opacity(0.55),
                activeText: Color(red: 1.00, green: 0.85, blue: 0.86)
            )
        case (.unread, _):
            return PaperReadingStatusPalette(
                hue: .lightRed,
                trackFill: Color(red: 0.98, green: 0.92, blue: 0.92),
                trackBorder: Color(red: 0.91, green: 0.56, blue: 0.58).opacity(0.45),
                thumbFill: Color(red: 0.99, green: 0.80, blue: 0.81),
                thumbBorder: Color(red: 0.90, green: 0.48, blue: 0.51).opacity(0.60),
                activeText: Color(red: 0.66, green: 0.16, blue: 0.20)
            )
        case (.reading, .dark):
            return PaperReadingStatusPalette(
                hue: .lightGreen,
                trackFill: Color(red: 0.44, green: 0.86, blue: 0.60).opacity(0.14),
                trackBorder: Color(red: 0.52, green: 0.88, blue: 0.66).opacity(0.28),
                thumbFill: Color(red: 0.46, green: 0.88, blue: 0.62).opacity(0.30),
                thumbBorder: Color(red: 0.68, green: 0.95, blue: 0.78).opacity(0.52),
                activeText: Color(red: 0.82, green: 0.98, blue: 0.87)
            )
        case (.reading, _):
            return PaperReadingStatusPalette(
                hue: .lightGreen,
                trackFill: Color(red: 0.91, green: 0.97, blue: 0.93),
                trackBorder: Color(red: 0.42, green: 0.78, blue: 0.55).opacity(0.45),
                thumbFill: Color(red: 0.79, green: 0.95, blue: 0.84),
                thumbBorder: Color(red: 0.34, green: 0.74, blue: 0.48).opacity(0.60),
                activeText: Color(red: 0.11, green: 0.44, blue: 0.24)
            )
        case (.finished, .dark):
            return PaperReadingStatusPalette(
                hue: .lightBlue,
                trackFill: Color(red: 0.48, green: 0.74, blue: 1.00).opacity(0.14),
                trackBorder: Color(red: 0.56, green: 0.78, blue: 1.00).opacity(0.28),
                thumbFill: Color(red: 0.50, green: 0.76, blue: 1.00).opacity(0.32),
                thumbBorder: Color(red: 0.72, green: 0.87, blue: 1.00).opacity(0.55),
                activeText: Color(red: 0.84, green: 0.93, blue: 1.00)
            )
        case (.finished, _):
            return PaperReadingStatusPalette(
                hue: .lightBlue,
                trackFill: Color(red: 0.91, green: 0.95, blue: 0.99),
                trackBorder: Color(red: 0.46, green: 0.70, blue: 0.96).opacity(0.45),
                thumbFill: Color(red: 0.80, green: 0.90, blue: 0.99),
                thumbBorder: Color(red: 0.38, green: 0.66, blue: 0.95).opacity(0.60),
                activeText: Color(red: 0.12, green: 0.37, blue: 0.67)
            )
        }
    }
}

public enum PaperReadingStatusSliderGeometry {
    public static let statuses: [PaperReadingStatus] = [.unread, .reading, .finished]
    public static let segmentWidth: CGFloat = 48
    public static let horizontalInset: CGFloat = 2
    public static let trackHeight: CGFloat = 22
    public static let thumbHeight: CGFloat = 18
    public static let trackWidth: CGFloat = segmentWidth * 3 + horizontalInset * 2
    public static let maxThumbOffset: CGFloat = segmentWidth * 2
    public static let dragActivationThreshold: CGFloat = 3

    public static func index(for status: PaperReadingStatus) -> Int {
        statuses.firstIndex(of: status) ?? 0
    }

    public static func status(forIndex index: Int) -> PaperReadingStatus {
        let clamped = min(max(index, 0), statuses.count - 1)
        return statuses[clamped]
    }

    public static func thumbOffset(for status: PaperReadingStatus) -> CGFloat {
        CGFloat(index(for: status)) * segmentWidth
    }

    public static func clampedThumbOffset(_ rawOffset: CGFloat) -> CGFloat {
        min(max(rawOffset, 0), maxThumbOffset)
    }

    public static func dragStartOffset(currentStatus: PaperReadingStatus, startLocationX: CGFloat) -> CGFloat {
        let currentOffset = thumbOffset(for: currentStatus)
        let thumbMinX = currentOffset + horizontalInset
        let thumbMaxX = thumbMinX + segmentWidth
        if startLocationX >= thumbMinX && startLocationX <= thumbMaxX {
            return currentOffset
        }
        return clampedThumbOffset(startLocationX - horizontalInset - segmentWidth / 2)
    }

    public static func nearestStatus(forThumbOffset offset: CGFloat) -> PaperReadingStatus {
        let clamped = clampedThumbOffset(offset)
        let nearestIndex = Int((clamped / segmentWidth).rounded())
        return status(forIndex: nearestIndex)
    }

    public static func status(forTapLocationX x: CGFloat) -> PaperReadingStatus {
        let localX = x - horizontalInset
        let rawIndex = Int(floor(localX / segmentWidth))
        return status(forIndex: rawIndex)
    }

    public static func adjacentStatus(from status: PaperReadingStatus, delta: Int) -> PaperReadingStatus {
        Self.status(forIndex: index(for: status) + delta)
    }
}

public struct PaperReadingStatusSlider: View {
    private let status: PaperReadingStatus
    private let tokens: ThemeTokens
    private let onSelect: (PaperReadingStatus) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragStartOffset: CGFloat?
    @State private var liveDragOffset: CGFloat?
    @State private var isDragging = false
    @State private var isHovering = false

    public init(
        status: PaperReadingStatus,
        tokens: ThemeTokens,
        onSelect: @escaping (PaperReadingStatus) -> Void
    ) {
        self.status = status
        self.tokens = tokens
        self.onSelect = onSelect
    }

    private var activeThumbOffset: CGFloat {
        liveDragOffset ?? PaperReadingStatusSliderGeometry.thumbOffset(for: status)
    }

    private var displayedStatus: PaperReadingStatus {
        liveDragOffset.map(PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset:)) ?? status
    }

    public var body: some View {
        let palette = PaperReadingStatusPalette.resolve(for: displayedStatus, colorScheme: colorScheme)
        let trackShape = Capsule(style: .continuous)

        ZStack(alignment: .leading) {
            Group {
                if colorScheme == .dark {
                    trackShape
                        .fill(tokens.backgroundPrimary.opacity(0.60))
                        .overlay {
                            trackShape.fill(palette.trackFill)
                        }
                } else {
                    trackShape.fill(palette.trackFill)
                }
            }
            .overlay {
                trackShape
                    .strokeBorder(palette.trackBorder, lineWidth: 1)
            }
            .overlay {
                if isHovering {
                    trackShape
                        .strokeBorder(palette.activeText.opacity(colorScheme == .dark ? 0.24 : 0.18), lineWidth: 1)
                }
            }

            Capsule(style: .continuous)
                .fill(palette.thumbFill)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(palette.thumbBorder, lineWidth: 0.5)
                }
                .shadow(
                    color: tokens.shadow.opacity(colorScheme == .dark ? 0.45 : 0.25),
                    radius: 1.5,
                    x: 0,
                    y: 0.5
                )
                .frame(
                    width: PaperReadingStatusSliderGeometry.segmentWidth,
                    height: PaperReadingStatusSliderGeometry.thumbHeight
                )
                .offset(x: PaperReadingStatusSliderGeometry.horizontalInset + activeThumbOffset)
                .animation((isDragging || reduceMotion) ? nil : PaperMotion.quick, value: activeThumbOffset)

            HStack(spacing: 0) {
                ForEach(PaperReadingStatusSliderGeometry.statuses, id: \.self) { option in
                    let isSelectedOption = option == displayedStatus
                    Text(option.displayName)
                        .font(.system(size: 10.5, weight: isSelectedOption ? .semibold : .regular))
                        .foregroundStyle(
                            isSelectedOption
                                ? palette.activeText
                                : tokens.textSecondary.opacity(colorScheme == .dark ? 0.74 : 0.80)
                        )
                        .frame(
                            width: PaperReadingStatusSliderGeometry.segmentWidth,
                            height: PaperReadingStatusSliderGeometry.trackHeight
                        )
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, PaperReadingStatusSliderGeometry.horizontalInset)
            .allowsHitTesting(false)
        }
        .frame(
            width: PaperReadingStatusSliderGeometry.trackWidth,
            height: PaperReadingStatusSliderGeometry.trackHeight
        )
        .paperAnimation(PaperMotion.quick, value: displayedStatus)
        .paperAnimation(PaperMotion.quick, value: isHovering)
        .contentShape(trackShape)
        .onHover { isHovering = $0 }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    let startOffset = dragStartOffset ?? PaperReadingStatusSliderGeometry.dragStartOffset(
                        currentStatus: status,
                        startLocationX: value.startLocation.x
                    )
                    if dragStartOffset == nil {
                        dragStartOffset = startOffset
                    }
                    if isDragging || abs(value.translation.width) > PaperReadingStatusSliderGeometry.dragActivationThreshold {
                        isDragging = true
                        liveDragOffset = PaperReadingStatusSliderGeometry.clampedThumbOffset(
                            startOffset + value.translation.width
                        )
                    }
                }
                .onEnded { value in
                    let targetStatus: PaperReadingStatus
                    if isDragging {
                        let finalOffset = liveDragOffset ?? PaperReadingStatusSliderGeometry.thumbOffset(for: status)
                        targetStatus = PaperReadingStatusSliderGeometry.nearestStatus(forThumbOffset: finalOffset)
                    } else {
                        targetStatus = PaperReadingStatusSliderGeometry.status(forTapLocationX: value.location.x)
                    }
                    dragStartOffset = nil
                    liveDragOffset = nil
                    isDragging = false
                    if targetStatus != status {
                        onSelect(targetStatus)
                    }
                }
        )
        .help("点击或滑动切换阅读状态")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("阅读状态")
        .accessibilityValue(displayedStatus.displayName)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                let next = PaperReadingStatusSliderGeometry.adjacentStatus(from: status, delta: 1)
                if next != status {
                    onSelect(next)
                }
            case .decrement:
                let previous = PaperReadingStatusSliderGeometry.adjacentStatus(from: status, delta: -1)
                if previous != status {
                    onSelect(previous)
                }
            @unknown default:
                break
            }
        }
    }
}
