//
//  ReaderAppearanceSettingsTests.swift
//  PaperReaderCoreTests
//
//  作用：针对阅读器纸面背景预设、文字柔和度/纸面亮度/色温微调参数、聚焦阅读带边界校验及 ThemeManager 持久化的单元测试。
//  运行：在安装完整 Xcode 后通过 `swift test --filter ReaderAppearanceSettingsTests` 运行。
//  输入：预设枚举、滑块边界值与极端非有限数值、聚焦带配置及隔离的 UserDefaults suite。
//  输出：断言各预设的明暗极性、对比度区间、滤镜开关、滑块单调性与持久化一致性均符合设计预期。
//  注意事项：缺失 XCTest 的环境下经 `#if canImport(XCTest)` 条件编译跳过，对应逻辑亦同步由 PaperReaderSmokeTests 覆盖。
//

import Foundation
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class ReaderAppearanceSettingsTests: XCTestCase {
    func testFollowAppearanceResolvesClassicPresetsBySystemColorScheme() {
        let settings = ReaderAppearanceSettings.default
        let lightPalette = settings.resolvedPalette(forDarkAppearance: false)
        let darkPalette = settings.resolvedPalette(forDarkAppearance: true)

        XCTAssertEqual(lightPalette.concretePreset, .classicLight)
        XCTAssertFalse(lightPalette.isDarkSurface)
        XCTAssertFalse(lightPalette.usesPDFJSThemedRenderer)

        XCTAssertEqual(darkPalette.concretePreset, .classicDark)
        XCTAssertTrue(darkPalette.isDarkSurface)
        XCTAssertTrue(darkPalette.usesPDFJSThemedRenderer)
        XCTAssertEqual(darkPalette.background.hexString, "#262a33")
        XCTAssertEqual(darkPalette.foreground.hexString, "#e0e4ec")
        XCTAssertNil(darkPalette.scannedDarkCSSFilter)
    }

    func testClassicLightSwitchesToThemedRendererWhenTuned() {
        var tuned = ReaderAppearanceSettings(preset: .classicLight)
        XCTAssertFalse(tuned.resolvedPalette(forDarkAppearance: false).usesPDFJSThemedRenderer)

        tuned.paperBrightness = 0.90
        let palette = tuned.resolvedPalette(forDarkAppearance: false)
        XCTAssertTrue(palette.usesPDFJSThemedRenderer)
        XCTAssertLessThan(palette.background.relativeLuminance, 1.0)
    }

    func testSoftWarmDarkAndWarmPaperMeetAntiStripeTargets() {
        let softDark = ReaderAppearanceSettings(preset: .softWarmDark)
            .resolvedPalette(forDarkAppearance: true)
        let classicDark = ReaderAppearanceSettings(preset: .classicDark)
            .resolvedPalette(forDarkAppearance: true)

        XCTAssertTrue(softDark.isDarkSurface)
        XCTAssertTrue(softDark.usesPDFJSThemedRenderer)
        XCTAssertTrue((5.5...7.2).contains(softDark.contrastRatio))
        XCTAssertLessThan(softDark.foreground.relativeLuminance, classicDark.foreground.relativeLuminance)
        XCTAssertGreaterThan(
            softDark.foreground.red - softDark.foreground.blue,
            classicDark.foreground.red - classicDark.foreground.blue
        )
        XCTAssertNotNil(softDark.scannedDarkCSSFilter)

        let warmPaper = ReaderAppearanceSettings(preset: .warmPaper)
            .resolvedPalette(forDarkAppearance: true)
        XCTAssertFalse(warmPaper.isDarkSurface)
        XCTAssertTrue(warmPaper.usesPDFJSThemedRenderer)
        XCTAssertLessThan(warmPaper.background.relativeLuminance, 0.72)
        XCTAssertGreaterThanOrEqual(warmPaper.contrastRatio, 7.0)
        XCTAssertNil(warmPaper.scannedDarkCSSFilter)
    }

    func testSlidersAdjustContrastAndWarmthMonotonicallyAndClampOutOfRangeValues() {
        let high = ReaderAppearanceSettings(preset: .softWarmDark, textContrast: 1.15)
            .resolvedPalette(forDarkAppearance: true)
        let normal = ReaderAppearanceSettings(preset: .softWarmDark, textContrast: 1.0)
            .resolvedPalette(forDarkAppearance: true)
        let low = ReaderAppearanceSettings(preset: .softWarmDark, textContrast: 0.65)
            .resolvedPalette(forDarkAppearance: true)

        XCTAssertGreaterThan(high.contrastRatio, normal.contrastRatio)
        XCTAssertGreaterThan(normal.contrastRatio, low.contrastRatio)

        let cool = ReaderAppearanceSettings(preset: .warmPaper, warmth: -0.15)
            .resolvedPalette(forDarkAppearance: false)
        let warm = ReaderAppearanceSettings(preset: .warmPaper, warmth: 0.35)
            .resolvedPalette(forDarkAppearance: false)
        XCTAssertGreaterThan(
            warm.background.red - warm.background.blue,
            cool.background.red - cool.background.blue
        )

        let dirty = ReaderAppearanceSettings(
            preset: .softWarmDark,
            textContrast: .nan,
            paperBrightness: 9.0,
            warmth: -4.0,
            focusBand: ReaderFocusBandSettings(
                isEnabled: true,
                followCursor: false,
                bandHeight: 999,
                dimOpacity: -1,
                edgeFeather: .infinity,
                fixedVerticalRatio: 2.0,
                showsGuideLine: true
            )
        ).sanitized()

        XCTAssertEqual(ReaderFocusBandSettings.dimOpacityRange, 0.0...1.0)
        XCTAssertEqual(dirty.textContrast, 1.0)
        XCTAssertEqual(dirty.paperBrightness, ReaderAppearanceSettings.paperBrightnessRange.upperBound)
        XCTAssertEqual(dirty.warmth, ReaderAppearanceSettings.warmthRange.lowerBound)
        XCTAssertEqual(dirty.focusBand.bandHeight, ReaderFocusBandSettings.bandHeightRange.upperBound)
        XCTAssertEqual(dirty.focusBand.dimOpacity, 0.0)
        XCTAssertEqual(dirty.focusBand.edgeFeather, 36)
        XCTAssertEqual(dirty.focusBand.fixedVerticalRatio, ReaderFocusBandSettings.fixedVerticalRatioRange.upperBound)

        let upperDim = ReaderFocusBandSettings(dimOpacity: 1.5).sanitized()
        XCTAssertEqual(upperDim.dimOpacity, 1.0)
        XCTAssertEqual(ReaderFocusBandSettings(dimOpacity: 0.0).sanitized().dimOpacity, 0.0)
        XCTAssertEqual(ReaderFocusBandSettings(dimOpacity: 1.0).sanitized().dimOpacity, 1.0)
    }

    @MainActor
    func testThemeManagerPersistsReaderAppearanceSettings() throws {
        let suiteName = "ReaderAppearanceSettingsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = ThemeManager(userDefaults: defaults)
        let expected = ReaderAppearanceSettings(
            preset: .softWarmDark,
            textContrast: 0.85,
            paperBrightness: 0.96,
            warmth: 0.15,
            focusBand: ReaderFocusBandSettings(
                isEnabled: true,
                followCursor: false,
                bandHeight: 165,
                dimOpacity: 0.30,
                edgeFeather: 48,
                fixedVerticalRatio: 0.55,
                showsGuideLine: true
            )
        )
        manager.readerAppearance = expected

        let reloaded = ThemeManager(userDefaults: defaults)
        XCTAssertEqual(reloaded.readerAppearance, expected)
    }

    func testFocusBandQuickToggleStateTransitions() {
        var state = ReaderFocusBandQuickToggleState()
        XCTAssertFalse(state.isQuickToggleVisible)
        XCTAssertTrue(state.isOverlayVisible(modeEnabled: true, isRegionCropMode: false))
        XCTAssertFalse(state.isOverlayVisible(modeEnabled: false, isRegionCropMode: false))

        // Disabled mode or blocking overlay should ignore blank click
        state.handleBlankSpaceClick(x: 120, y: 200, modeEnabled: false, hasBlockingOverlay: false)
        XCTAssertFalse(state.isQuickToggleVisible)
        state.handleBlankSpaceClick(x: 120, y: 200, modeEnabled: true, hasBlockingOverlay: true)
        XCTAssertFalse(state.isQuickToggleVisible)

        // First blank click displays "关闭专注框"
        state.handleBlankSpaceClick(x: 120, y: 200, modeEnabled: true, hasBlockingOverlay: false)
        XCTAssertTrue(state.isQuickToggleVisible)
        XCTAssertEqual(state.buttonTitle, "关闭专注框")
        XCTAssertEqual(state.buttonSystemImage, "eye.slash")

        // Clicking toggle pauses focus band and hides pill
        state.toggleFocusBand()
        XCTAssertTrue(state.isTemporarilyPaused)
        XCTAssertFalse(state.isQuickToggleVisible)
        XCTAssertFalse(state.isOverlayVisible(modeEnabled: true, isRegionCropMode: false))

        // Next blank click displays "打开专注框"
        state.handleBlankSpaceClick(x: 180, y: 260, modeEnabled: true, hasBlockingOverlay: false)
        XCTAssertTrue(state.isQuickToggleVisible)
        XCTAssertEqual(state.buttonTitle, "打开专注框")
        XCTAssertEqual(state.buttonSystemImage, "eye")

        // Second blank click while open dismisses without toggling
        state.handleBlankSpaceClick(x: 200, y: 300, modeEnabled: true, hasBlockingOverlay: false)
        XCTAssertFalse(state.isQuickToggleVisible)
        XCTAssertTrue(state.isTemporarilyPaused)

        // Open again and resume
        state.handleBlankSpaceClick(x: 180, y: 260, modeEnabled: true, hasBlockingOverlay: false)
        state.toggleFocusBand()
        XCTAssertFalse(state.isTemporarilyPaused)
        XCTAssertTrue(state.isOverlayVisible(modeEnabled: true, isRegionCropMode: false))

        // Master switch sync resets temporary pause
        state.handleBlankSpaceClick(x: 180, y: 260, modeEnabled: true, hasBlockingOverlay: false)
        state.toggleFocusBand()
        state.syncMasterSwitch(enabled: false)
        XCTAssertFalse(state.isTemporarilyPaused)
        XCTAssertFalse(state.isQuickToggleVisible)
    }
}
#endif
