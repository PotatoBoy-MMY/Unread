//
//  ReaderImmersiveContextMenu.swift
//  PaperReaderCore
//
//  作用：为阅读器沉浸模式构建并管理右键上下文菜单中的「退出沉浸模式」选项，确保独立目标校验与幂等注入。
//  运行：由 KeyboardWheelPDFView（PDFKit）与 PaperReaderPDFJSWebView（WKWebView）在生成或打开右键菜单时调用。
//  输入：当前是否处于沉浸模式（isImmersiveMode）、退出回调（onExitImmersiveMode）以及基础 NSMenu 实例。
//  输出：仅在沉浸模式下于上下文菜单顶部注入启用状态的「退出沉浸模式」菜单项及分隔线，并在点击后触发退出回调。
//  注意事项：必须通过独立 NSObject 目标实现 NSMenuItemValidation，避免 PDFView/WKWebView 默认校验器将自定义 selector 置灰；不可把 Esc 设为 keyEquivalent。
//

import AppKit
import Foundation

/// 沉浸式阅读模式下右键上下文菜单控制器，统一处理 PDFKit 与 PDF.js 视图的退出菜单项注入与校验。
@MainActor
public final class ReaderImmersiveContextMenuController: NSObject, NSMenuItemValidation {
    /// 右键菜单顶部退出项标题。
    public static let exitMenuItemTitle = "退出沉浸模式"
    /// 右键菜单顶部退出项唯一标识，用于幂等注入校验。
    public static let exitMenuItemIdentifier = NSUserInterfaceItemIdentifier("paperReader.immersive.exit")
    /// 右键菜单退出项系统图标名。
    public static let exitMenuItemSymbolName = "arrow.down.right.and.arrow.up.left"

    /// 当前是否处于沉浸式阅读模式。
    public var isImmersiveMode: Bool
    /// 点击「退出沉浸模式」菜单项时触发的回调。
    public var onExitImmersiveMode: (() -> Void)?

    public init(isImmersiveMode: Bool = false, onExitImmersiveMode: (() -> Void)? = nil) {
        self.isImmersiveMode = isImmersiveMode
        self.onExitImmersiveMode = onExitImmersiveMode
        super.init()
    }

    /// 供 `NSView.menu(for:)` 路径使用：在沉浸模式下向已有（或新建）菜单顶部注入退出项；非沉浸模式原样返回。
    public func menuByApplyingExitItemIfNeeded(to baseMenu: NSMenu?) -> NSMenu? {
        guard isImmersiveMode else {
            return baseMenu
        }
        let resolvedMenu = baseMenu ?? NSMenu()
        applyExitItemIfNeeded(to: resolvedMenu)
        return resolvedMenu
    }

    /// 供 `WKWebView.willOpenMenu(_:with:)` 与统一注入路径使用：在沉浸模式下幂等插入「退出沉浸模式」菜单项。
    public func applyExitItemIfNeeded(to menu: NSMenu) {
        guard isImmersiveMode else {
            return
        }
        if menu.items.contains(where: { $0.identifier == Self.exitMenuItemIdentifier }) {
            return
        }

        let hadExistingItems = !menu.items.isEmpty
        let exitItem = NSMenuItem(
            title: Self.exitMenuItemTitle,
            action: #selector(handleExitImmersiveMode(_:)),
            keyEquivalent: ""
        )
        exitItem.target = self
        exitItem.identifier = Self.exitMenuItemIdentifier
        exitItem.isEnabled = true
        exitItem.image = NSImage(
            systemSymbolName: Self.exitMenuItemSymbolName,
            accessibilityDescription: Self.exitMenuItemTitle
        )

        menu.insertItem(exitItem, at: 0)
        if hadExistingItems {
            menu.insertItem(.separator(), at: 1)
        }
    }

    /// 响应右键菜单「退出沉浸模式」点击事件。
    @objc public func handleExitImmersiveMode(_ sender: Any?) {
        guard isImmersiveMode else {
            return
        }
        onExitImmersiveMode?()
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard menuItem.action == #selector(handleExitImmersiveMode(_:)) else {
            return false
        }
        return isImmersiveMode
    }
}
