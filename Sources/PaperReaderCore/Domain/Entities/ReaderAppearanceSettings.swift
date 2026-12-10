//
//  ReaderAppearanceSettings.swift
//  PaperReaderCore
//
//  作用：定义论文阅读器的纸面背景预设、文字柔和度/纸面亮度/色温微调参数与聚焦阅读带设置及色彩解析规则。
//  运行：由 ThemeManager 持久化并供 ReaderView、DarkPDFJSReaderRepresentable 与设置页实时解析使用。
//  输入：用户选择的背景预设、微调滑块数值、聚焦带开关参数以及当前系统外观（浅色/深色）。
//  输出：解析后的纸面/文字/画布 RGB 配色、WCAG 对比度、扫描页滤镜字符串及 PDF.js 主题 JSON 载荷。
//  注意事项：本文件仅依赖 Foundation，保证纯领域逻辑可直接在单元测试与冒烟测试中无 UI 运行验证。
//

import Foundation

public struct ReaderRGBColor: Equatable, Codable, Sendable {
    public let red: Int
    public let green: Int
    public let blue: Int

    public init(red: Int, green: Int, blue: Int) {
        self.red = min(255, max(0, red))
        self.green = min(255, max(0, green))
        self.blue = min(255, max(0, blue))
    }

    public var hexString: String {
        String(format: "#%02x%02x%02x", red, green, blue)
    }

    public var rgbArray: [Int] {
        [red, green, blue]
    }

    public var relativeLuminance: Double {
        func linearize(_ channel: Int) -> Double {
            let value = Double(channel) / 255.0
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
    }

    public static func contrastRatio(between lhs: ReaderRGBColor, and rhs: ReaderRGBColor) -> Double {
        let l1 = lhs.relativeLuminance
        let l2 = rhs.relativeLuminance
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }
}

public enum ReaderPaperThemePreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case followAppearance
    case classicLight
    case warmPaper
    case classicDark
    case softWarmDark

    public static let concretePresets: [ReaderPaperThemePreset] = [
        .classicLight,
        .warmPaper,
        .classicDark,
        .softWarmDark
    ]

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .followAppearance:
            return "跟随外观"
        case .classicLight:
            return "原色浅纸"
        case .warmPaper:
            return "护眼暖纸"
        case .classicDark:
            return "深邃灰蓝"
        case .softWarmDark:
            return "柔光暖炭"
        }
    }

    public var subtitle: String {
        switch self {
        case .followAppearance:
            return "浅色使用原色浅纸，深色使用深邃灰蓝"
        case .classicLight:
            return "保留当前浅色白纸，原色清晰呈现"
        case .warmPaper:
            return "低亮度暖米纸底与深炭字，减少刺眼与条纹残像"
        case .classicDark:
            return "保留当前深色配色，高对比清晰阅读"
        case .softWarmDark:
            return "暖炭纸底与柔光暖灰字，压制夜间光晕与横纹"
        }
    }

    public func resolvedConcretePreset(forDarkAppearance isDarkAppearance: Bool) -> ReaderPaperThemePreset {
        switch self {
        case .followAppearance:
            return isDarkAppearance ? .classicDark : .classicLight
        case .classicLight, .warmPaper, .classicDark, .softWarmDark:
            return self
        }
    }

    fileprivate var baseSurfaceDefinition: (background: ReaderRGBColor, foreground: ReaderRGBColor, canvasBackground: ReaderRGBColor, isDarkSurface: Bool) {
        switch self {
        case .followAppearance, .classicLight:
            return (
                background: ReaderRGBColor(red: 255, green: 255, blue: 255),
                foreground: ReaderRGBColor(red: 20, green: 20, blue: 22),
                canvasBackground: ReaderRGBColor(red: 244, green: 244, blue: 246),
                isDarkSurface: false
            )
        case .warmPaper:
            return (
                background: ReaderRGBColor(red: 214, green: 207, blue: 194),
                foreground: ReaderRGBColor(red: 43, green: 41, blue: 38),
                canvasBackground: ReaderRGBColor(red: 196, green: 189, blue: 176),
                isDarkSurface: false
            )
        case .classicDark:
            return (
                background: ReaderRGBColor(red: 38, green: 42, blue: 51),
                foreground: ReaderRGBColor(red: 224, green: 228, blue: 236),
                canvasBackground: ReaderRGBColor(red: 28, green: 31, blue: 38),
                isDarkSurface: true
            )
        case .softWarmDark:
            return (
                background: ReaderRGBColor(red: 49, green: 47, blue: 44),
                foreground: ReaderRGBColor(red: 188, green: 181, blue: 168),
                canvasBackground: ReaderRGBColor(red: 38, green: 36, blue: 33),
                isDarkSurface: true
            )
        }
    }
}

public struct ReaderFocusBandSettings: Equatable, Codable, Sendable {
    public static let bandHeightRange: ClosedRange<Double> = 60...260
    public static let dimOpacityRange: ClosedRange<Double> = 0.0...1.0
    public static let edgeFeatherRange: ClosedRange<Double> = 12...80
    public static let fixedVerticalRatioRange: ClosedRange<Double> = 0.20...0.80

    public var isEnabled: Bool
    public var followCursor: Bool
    public var bandHeight: Double
    public var dimOpacity: Double
    public var edgeFeather: Double
    public var fixedVerticalRatio: Double
    public var showsGuideLine: Bool

    public static let `default` = ReaderFocusBandSettings()

    public init(
        isEnabled: Bool = false,
        followCursor: Bool = true,
        bandHeight: Double = 130,
        dimOpacity: Double = 0.22,
        edgeFeather: Double = 36,
        fixedVerticalRatio: Double = 0.45,
        showsGuideLine: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.followCursor = followCursor
        self.bandHeight = bandHeight
        self.dimOpacity = dimOpacity
        self.edgeFeather = edgeFeather
        self.fixedVerticalRatio = fixedVerticalRatio
        self.showsGuideLine = showsGuideLine
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        let followCursor = try container.decodeIfPresent(Bool.self, forKey: .followCursor) ?? true
        let bandHeight = try container.decodeIfPresent(Double.self, forKey: .bandHeight) ?? 130
        let dimOpacity = try container.decodeIfPresent(Double.self, forKey: .dimOpacity) ?? 0.22
        let edgeFeather = try container.decodeIfPresent(Double.self, forKey: .edgeFeather) ?? 36
        let fixedVerticalRatio = try container.decodeIfPresent(Double.self, forKey: .fixedVerticalRatio) ?? 0.45
        let showsGuideLine = try container.decodeIfPresent(Bool.self, forKey: .showsGuideLine) ?? false
        self = ReaderFocusBandSettings(
            isEnabled: isEnabled,
            followCursor: followCursor,
            bandHeight: bandHeight,
            dimOpacity: dimOpacity,
            edgeFeather: edgeFeather,
            fixedVerticalRatio: fixedVerticalRatio,
            showsGuideLine: showsGuideLine
        ).sanitized()
    }

    public func sanitized() -> ReaderFocusBandSettings {
        ReaderFocusBandSettings(
            isEnabled: isEnabled,
            followCursor: followCursor,
            bandHeight: clampFinite(bandHeight, fallback: 130, to: Self.bandHeightRange),
            dimOpacity: clampFinite(dimOpacity, fallback: 0.22, to: Self.dimOpacityRange),
            edgeFeather: clampFinite(edgeFeather, fallback: 36, to: Self.edgeFeatherRange),
            fixedVerticalRatio: clampFinite(fixedVerticalRatio, fallback: 0.45, to: Self.fixedVerticalRatioRange),
            showsGuideLine: showsGuideLine
        )
    }
}

public struct ReaderAppearanceSettings: Equatable, Codable, Sendable {
    public static let textContrastRange: ClosedRange<Double> = 0.65...1.15
    public static let paperBrightnessRange: ClosedRange<Double> = 0.82...1.12
    public static let warmthRange: ClosedRange<Double> = -0.15...0.35

    public var preset: ReaderPaperThemePreset
    public var textContrast: Double
    public var paperBrightness: Double
    public var warmth: Double
    public var focusBand: ReaderFocusBandSettings

    public static let `default` = ReaderAppearanceSettings()

    public init(
        preset: ReaderPaperThemePreset = .followAppearance,
        textContrast: Double = 1.0,
        paperBrightness: Double = 1.0,
        warmth: Double = 0.0,
        focusBand: ReaderFocusBandSettings = .default
    ) {
        self.preset = preset
        self.textContrast = textContrast
        self.paperBrightness = paperBrightness
        self.warmth = warmth
        self.focusBand = focusBand
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let preset = try container.decodeIfPresent(ReaderPaperThemePreset.self, forKey: .preset) ?? .followAppearance
        let textContrast = try container.decodeIfPresent(Double.self, forKey: .textContrast) ?? 1.0
        let paperBrightness = try container.decodeIfPresent(Double.self, forKey: .paperBrightness) ?? 1.0
        let warmth = try container.decodeIfPresent(Double.self, forKey: .warmth) ?? 0.0
        let focusBand = try container.decodeIfPresent(ReaderFocusBandSettings.self, forKey: .focusBand) ?? .default
        self = ReaderAppearanceSettings(
            preset: preset,
            textContrast: textContrast,
            paperBrightness: paperBrightness,
            warmth: warmth,
            focusBand: focusBand
        ).sanitized()
    }

    public var isNeutralTuning: Bool {
        let clean = sanitized()
        return abs(clean.textContrast - 1.0) < 0.001
            && abs(clean.paperBrightness - 1.0) < 0.001
            && abs(clean.warmth) < 0.001
    }

    public func sanitized() -> ReaderAppearanceSettings {
        ReaderAppearanceSettings(
            preset: preset,
            textContrast: clampFinite(textContrast, fallback: 1.0, to: Self.textContrastRange),
            paperBrightness: clampFinite(paperBrightness, fallback: 1.0, to: Self.paperBrightnessRange),
            warmth: clampFinite(warmth, fallback: 0.0, to: Self.warmthRange),
            focusBand: focusBand.sanitized()
        )
    }

    public mutating func resetTuningToDefaults() {
        textContrast = 1.0
        paperBrightness = 1.0
        warmth = 0.0
    }

    public func resolvedPalette(forDarkAppearance isDarkAppearance: Bool) -> ReaderResolvedPaperPalette {
        let clean = sanitized()
        let concrete = clean.preset.resolvedConcretePreset(forDarkAppearance: isDarkAppearance)
        let base = concrete.baseSurfaceDefinition
        let isNeutral = clean.isNeutralTuning

        let brightenedBackground = applyBrightness(
            to: base.background,
            brightness: clean.paperBrightness,
            isDarkSurface: base.isDarkSurface
        )
        let brightenedCanvas = applyBrightness(
            to: base.canvasBackground,
            brightness: clean.paperBrightness,
            isDarkSurface: base.isDarkSurface
        )

        let warmedBackground = applyWarmth(to: brightenedBackground, warmth: clean.warmth)
        let warmedForeground = applyWarmth(to: base.foreground, warmth: clean.warmth)
        let warmedCanvas = applyWarmth(to: brightenedCanvas, warmth: clean.warmth)

        let finalForeground = applyContrast(
            to: warmedForeground,
            relativeTo: warmedBackground,
            contrast: clean.textContrast
        )

        let usesPDFJSThemedRenderer = !(concrete == .classicLight && isNeutral)

        let scannedDarkCSSFilter: String?
        if !base.isDarkSurface || (concrete == .classicDark && isNeutral) {
            scannedDarkCSSFilter = nil
        } else {
            let baseInvert = concrete == .softWarmDark ? 0.90 : 0.96
            let invertAmount = clampFinite(
                baseInvert + (clean.paperBrightness - 1.0) * 0.15,
                fallback: baseInvert,
                to: 0.80...1.00
            )
            let sepiaBase = concrete == .softWarmDark ? 0.16 : 0.0
            let sepiaAmount = clampFinite(
                sepiaBase + max(0.0, clean.warmth) * 0.45,
                fallback: sepiaBase,
                to: 0.0...0.40
            )
            let contrastBase = concrete == .softWarmDark ? 0.84 : 0.92
            let contrastAmount = clampFinite(
                contrastBase * clean.textContrast,
                fallback: contrastBase,
                to: 0.62...1.05
            )
            let brightnessBase = concrete == .softWarmDark ? 0.92 : 1.0
            let brightnessAmount = clampFinite(
                brightnessBase * clean.paperBrightness,
                fallback: brightnessBase,
                to: 0.72...1.15
            )
            scannedDarkCSSFilter = String(
                format: "invert(%.2f) hue-rotate(180deg) sepia(%.2f) saturate(0.85) brightness(%.2f) contrast(%.2f)",
                locale: Locale(identifier: "en_US_POSIX"),
                invertAmount,
                sepiaAmount,
                brightnessAmount,
                contrastAmount
            )
        }

        return ReaderResolvedPaperPalette(
            concretePreset: concrete,
            isDarkSurface: base.isDarkSurface,
            usesPDFJSThemedRenderer: usesPDFJSThemedRenderer,
            background: warmedBackground,
            foreground: finalForeground,
            canvasBackground: warmedCanvas,
            textContrast: clean.textContrast,
            paperBrightness: clean.paperBrightness,
            warmth: clean.warmth,
            scannedDarkCSSFilter: scannedDarkCSSFilter
        )
    }

    private func applyBrightness(
        to color: ReaderRGBColor,
        brightness: Double,
        isDarkSurface: Bool
    ) -> ReaderRGBColor {
        if abs(brightness - 1.0) < 0.0001 {
            return color
        }
        if isDarkSurface {
            let delta = (brightness - 1.0) * 140.0
            return ReaderRGBColor(
                red: Int((Double(color.red) + delta).rounded()),
                green: Int((Double(color.green) + delta).rounded()),
                blue: Int((Double(color.blue) + delta).rounded())
            )
        }
        return ReaderRGBColor(
            red: Int((Double(color.red) * brightness).rounded()),
            green: Int((Double(color.green) * brightness).rounded()),
            blue: Int((Double(color.blue) * brightness).rounded())
        )
    }

    private func applyWarmth(to color: ReaderRGBColor, warmth: Double) -> ReaderRGBColor {
        if abs(warmth) < 0.0001 {
            return color
        }
        let redScale = 1.0 + 0.12 * warmth
        let greenScale = 1.0 + 0.02 * warmth
        let blueScale = 1.0 - 0.24 * warmth
        return ReaderRGBColor(
            red: Int((Double(color.red) * redScale).rounded()),
            green: Int((Double(color.green) * greenScale).rounded()),
            blue: Int((Double(color.blue) * blueScale).rounded())
        )
    }

    private func applyContrast(
        to foreground: ReaderRGBColor,
        relativeTo background: ReaderRGBColor,
        contrast: Double
    ) -> ReaderRGBColor {
        if abs(contrast - 1.0) < 0.0001 {
            return foreground
        }
        let red = Double(background.red) + (Double(foreground.red) - Double(background.red)) * contrast
        let green = Double(background.green) + (Double(foreground.green) - Double(background.green)) * contrast
        let blue = Double(background.blue) + (Double(foreground.blue) - Double(background.blue)) * contrast
        return ReaderRGBColor(
            red: Int(red.rounded()),
            green: Int(green.rounded()),
            blue: Int(blue.rounded())
        )
    }
}

public struct ReaderResolvedPaperPalette: Equatable, Codable, Sendable {
    public let concretePreset: ReaderPaperThemePreset
    public let isDarkSurface: Bool
    public let usesPDFJSThemedRenderer: Bool
    public let background: ReaderRGBColor
    public let foreground: ReaderRGBColor
    public let canvasBackground: ReaderRGBColor
    public let textContrast: Double
    public let paperBrightness: Double
    public let warmth: Double
    public let scannedDarkCSSFilter: String?

    public init(
        concretePreset: ReaderPaperThemePreset,
        isDarkSurface: Bool,
        usesPDFJSThemedRenderer: Bool,
        background: ReaderRGBColor,
        foreground: ReaderRGBColor,
        canvasBackground: ReaderRGBColor,
        textContrast: Double,
        paperBrightness: Double,
        warmth: Double,
        scannedDarkCSSFilter: String?
    ) {
        self.concretePreset = concretePreset
        self.isDarkSurface = isDarkSurface
        self.usesPDFJSThemedRenderer = usesPDFJSThemedRenderer
        self.background = background
        self.foreground = foreground
        self.canvasBackground = canvasBackground
        self.textContrast = textContrast
        self.paperBrightness = paperBrightness
        self.warmth = warmth
        self.scannedDarkCSSFilter = scannedDarkCSSFilter
    }

    public var contrastRatio: Double {
        ReaderRGBColor.contrastRatio(between: background, and: foreground)
    }

    public func jsPayloadJSON() -> String {
        struct JSPayload: Encodable {
            let preset: String
            let isDark: Bool
            let background: [Int]
            let foreground: [Int]
            let canvasBackground: [Int]
            let backgroundHex: String
            let foregroundHex: String
            let canvasBackgroundHex: String
            let scannedDarkFilter: String?
        }

        let payload = JSPayload(
            preset: concretePreset.rawValue,
            isDark: isDarkSurface,
            background: background.rgbArray,
            foreground: foreground.rgbArray,
            canvasBackground: canvasBackground.rgbArray,
            backgroundHex: background.hexString,
            foregroundHex: foreground.hexString,
            canvasBackgroundHex: canvasBackground.hexString,
            scannedDarkFilter: scannedDarkCSSFilter
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload),
              let json = String(data: data, encoding: .utf8) else {
            return ##"{"preset":"classicDark","isDark":true,"background":[38,42,51],"foreground":[224,228,236],"canvasBackground":[28,31,38],"backgroundHex":"#262a33","foregroundHex":"#e0e4ec","canvasBackgroundHex":"#1c1f26"}"##
        }
        return json
    }
}

public struct ReaderFocusBandQuickToggleState: Equatable, Sendable {
    public var isTemporarilyPaused: Bool
    public var anchorX: Double?
    public var anchorY: Double?

    public init(
        isTemporarilyPaused: Bool = false,
        anchorX: Double? = nil,
        anchorY: Double? = nil
    ) {
        self.isTemporarilyPaused = isTemporarilyPaused
        self.anchorX = anchorX
        self.anchorY = anchorY
    }

    public var isQuickToggleVisible: Bool {
        anchorX != nil && anchorY != nil
    }

    public var buttonTitle: String {
        isTemporarilyPaused ? "打开专注框" : "关闭专注框"
    }

    public var buttonSystemImage: String {
        isTemporarilyPaused ? "eye" : "eye.slash"
    }

    public func isOverlayVisible(modeEnabled: Bool, isRegionCropMode: Bool) -> Bool {
        modeEnabled && !isTemporarilyPaused && !isRegionCropMode
    }

    public mutating func handleBlankSpaceClick(
        x: Double,
        y: Double,
        modeEnabled: Bool,
        hasBlockingOverlay: Bool
    ) {
        guard modeEnabled, !hasBlockingOverlay, x.isFinite, y.isFinite else {
            dismissQuickToggle()
            return
        }

        if isQuickToggleVisible {
            dismissQuickToggle()
        } else {
            anchorX = x
            anchorY = y
        }
    }

    public mutating func toggleFocusBand() {
        isTemporarilyPaused.toggle()
        dismissQuickToggle()
    }

    public mutating func dismissQuickToggle() {
        anchorX = nil
        anchorY = nil
    }

    public mutating func syncMasterSwitch(enabled: Bool) {
        isTemporarilyPaused = false
        dismissQuickToggle()
    }
}

private func clampFinite(_ value: Double, fallback: Double, to range: ClosedRange<Double>) -> Double {
    guard value.isFinite else {
        return fallback
    }
    return min(range.upperBound, max(range.lowerBound, value))
}
