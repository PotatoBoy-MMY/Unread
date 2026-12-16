//
//  PaperDialogPolicyTests.swift
//  PaperReaderCoreTests
//
//  作用：测试统一弹窗系统 PaperDialogLayoutPolicy、PaperDialogActionRole 及 ThemeTokens 危险按钮颜色令牌的纯逻辑规则。
//  运行：安装完整 Xcode 后通过 `swift test --filter PaperDialogPolicyTests` 运行。
//  输入：不同按钮数量、语义角色、标题文案及含空白字符的输入文本。
//  输出：断言弹窗宽度分级、图标解析、按钮排列、快捷键安全约束与主题色令牌均符合预期。
//  注意事项：缺失 XCTest 环境下通过 `#if canImport(XCTest)` 条件编译跳过，同名校验同步包含于 PaperReaderSmokeTests。
//

import CoreGraphics
import Foundation
import SwiftUI
@testable import PaperReaderCore

#if canImport(XCTest)
import XCTest

final class PaperDialogPolicyTests: XCTestCase {
    func testPreferredWidthScalesWithActionCount() {
        XCTAssertEqual(PaperDialogLayoutPolicy.preferredWidth(actionCount: 1), PaperDialogLayoutPolicy.standardWidth)
        XCTAssertEqual(PaperDialogLayoutPolicy.preferredWidth(actionCount: 2), PaperDialogLayoutPolicy.standardWidth)
        XCTAssertEqual(PaperDialogLayoutPolicy.preferredWidth(actionCount: 3), PaperDialogLayoutPolicy.wideActionWidth)
        XCTAssertEqual(PaperDialogLayoutPolicy.preferredWidth(actionCount: 4), PaperDialogLayoutPolicy.wideActionWidth)
    }

    func testResolvedSystemImageSemanticsAndOverride() {
        XCTAssertEqual(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .destructive,
                title: "删除对话",
                primaryActionTitle: "删除",
                explicitImage: nil
            ),
            "trash"
        )
        XCTAssertEqual(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .destructive,
                title: "停止生成并切换对话？",
                primaryActionTitle: "停止并切换",
                explicitImage: nil
            ),
            "exclamationmark.triangle"
        )
        XCTAssertEqual(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .destructive,
                title: "删除对话",
                primaryActionTitle: "删除",
                explicitImage: "  bolt.slash  "
            ),
            "bolt.slash"
        )
        XCTAssertEqual(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .error,
                title: "操作失败",
                primaryActionTitle: "确定",
                explicitImage: nil
            ),
            "exclamationmark.triangle"
        )
        XCTAssertEqual(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .warning,
                title: "注意",
                primaryActionTitle: "确定",
                explicitImage: nil
            ),
            "exclamationmark.triangle"
        )
        XCTAssertEqual(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .success,
                title: "版本检查",
                primaryActionTitle: "好",
                explicitImage: nil
            ),
            "checkmark.circle"
        )
        XCTAssertEqual(
            PaperDialogLayoutPolicy.resolvedSystemImage(
                tone: .info,
                title: "提示",
                primaryActionTitle: "确定",
                explicitImage: "   "
            ),
            "info.circle"
        )
    }

    func testOrderedActionIndicesForOneTwoAndThreeButtons() {
        let single = PaperDialogLayoutPolicy.orderedActionIndices(roles: [.primary])
        XCTAssertEqual(single.leading, [])
        XCTAssertEqual(single.trailing, [0])

        let destructiveForward = PaperDialogLayoutPolicy.orderedActionIndices(roles: [.cancel, .destructive])
        XCTAssertEqual(destructiveForward.leading, [])
        XCTAssertEqual(destructiveForward.trailing, [0, 1])

        let destructiveReversed = PaperDialogLayoutPolicy.orderedActionIndices(roles: [.destructive, .cancel])
        XCTAssertEqual(destructiveReversed.leading, [])
        XCTAssertEqual(destructiveReversed.trailing, [1, 0])

        let primaryReversed = PaperDialogLayoutPolicy.orderedActionIndices(roles: [.primary, .cancel])
        XCTAssertEqual(primaryReversed.leading, [])
        XCTAssertEqual(primaryReversed.trailing, [1, 0])

        let threeActions = PaperDialogLayoutPolicy.orderedActionIndices(roles: [.primary, .secondary, .cancel])
        XCTAssertEqual(threeActions.leading, [2])
        XCTAssertEqual(threeActions.trailing, [1, 0])
    }

    func testActionRoleProminenceAndShortcutSafety() {
        XCTAssertEqual(PaperDialogActionRole.primary.buttonProminence(actionCount: 2), .primary)
        XCTAssertEqual(PaperDialogActionRole.destructive.buttonProminence(actionCount: 2), .destructive)
        XCTAssertEqual(PaperDialogActionRole.secondary.buttonProminence(actionCount: 2), .secondary)
        XCTAssertEqual(PaperDialogActionRole.cancel.buttonProminence(actionCount: 2), .secondary)
        XCTAssertEqual(PaperDialogActionRole.cancel.buttonProminence(actionCount: 3), .ghost)

        XCTAssertTrue(PaperDialogActionRole.primary.isDefaultShortcutCandidate)
        XCTAssertFalse(PaperDialogActionRole.destructive.isDefaultShortcutCandidate)
        XCTAssertFalse(PaperDialogActionRole.secondary.isDefaultShortcutCandidate)
        XCTAssertFalse(PaperDialogActionRole.cancel.isDefaultShortcutCandidate)

        XCTAssertTrue(PaperDialogActionRole.cancel.isCancelShortcutCandidate)
        XCTAssertFalse(PaperDialogActionRole.primary.isCancelShortcutCandidate)
    }

    func testNormalizedTextInputTrimsAndRejectsBlankStrings() {
        XCTAssertNil(PaperDialogLayoutPolicy.normalizedTextInput(""))
        XCTAssertNil(PaperDialogLayoutPolicy.normalizedTextInput("   \n\t  "))
        XCTAssertEqual(PaperDialogLayoutPolicy.normalizedTextInput("  文献综述  "), "文献综述")
    }

    func testDangerButtonTokensForLightAndDarkThemes() {
        let light = ThemeTokens.forColorScheme(.light)
        let dark = ThemeTokens.forColorScheme(.dark)

        XCTAssertEqual(light.dangerFill, Color(red: 0.760, green: 0.220, blue: 0.220))
        XCTAssertEqual(light.dangerForeground, Color.white)
        XCTAssertEqual(dark.dangerFill, Color(red: 0.780, green: 0.240, blue: 0.245))
        XCTAssertEqual(dark.dangerForeground, Color.white)
    }
}
#endif
