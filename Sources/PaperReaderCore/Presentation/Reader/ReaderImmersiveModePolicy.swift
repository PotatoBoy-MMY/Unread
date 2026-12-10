//
//  ReaderImmersiveModePolicy.swift
//  PaperReaderCore
//
//  作用：定义阅读器沉浸模式的纯策略规则，判定 Esc 键退出条件以及沉浸模式下全局菜单命令的放行策略。
//  运行：由 ReaderImmersiveWindowBridge 与 RootView 在主线程调用，并由单元测试与冒烟测试直接覆盖。
//  输入：当前是否处于沉浸模式、按键码/修饰键/窗口与输入法组合态，或 AppMenuCommand。
//  输出：是否应触发退出沉浸模式，以及是否允许执行对应菜单命令。
//  注意事项：kept pure without AppKit/SwiftUI view dependencies so unit and smoke tests can exercise all branches deterministically.
//

import Foundation

/// 阅读器沉浸模式交互与命令拦截策略。
public enum ReaderImmersiveModePolicy {
    /// macOS 键盘 Esc 键虚拟键码。
    public static let escapeKeyCode: UInt16 = 53

    /// 判断一次按键事件是否应当退出沉浸模式。
    ///
    /// 只有当处于沉浸模式、按下不带修饰键的非重复 Esc 键、事件属于宿主主窗口（非弹窗/Popover），
    /// 且当前没有附着 Sheet 或正在进行输入法组字（marked text）时，才允许退出沉浸模式。
    public static func shouldExitOnKeyDown(
        isImmersiveMode: Bool,
        keyCode: UInt16,
        hasBlockingModifiers: Bool,
        isRepeat: Bool,
        matchesHostWindow: Bool,
        hasAttachedSheet: Bool,
        hasMarkedText: Bool
    ) -> Bool {
        isImmersiveMode
            && keyCode == escapeKeyCode
            && !hasBlockingModifiers
            && !isRepeat
            && matchesHostWindow
            && !hasAttachedSheet
            && !hasMarkedText
    }

    /// 判断沉浸模式下是否放行全局菜单命令。
    ///
    /// 沉浸模式仅支持通过 Esc 与阅读区右键菜单退出，并隐藏一切面板与导航入口，
    /// 因此在 `isImmersiveMode` 为 true 时统一拦截所有切换路由、弹出面板或打开查找栏的菜单命令。
    public static func shouldAllowMenuCommand(
        _ command: AppMenuCommand,
        isImmersiveMode: Bool
    ) -> Bool {
        guard isImmersiveMode else {
            return true
        }
        switch command {
        case .importPDF,
             .newProject,
             .showLibrary,
             .showProjects,
             .showSettings,
             .toggleChatPanel,
             .findInPDF,
             .checkForUpdates:
            return false
        }
    }
}
