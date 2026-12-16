//
//  PaperReaderApp.swift
//  PaperReader
//
//  作用：应用主入口，负责初始化 AppContainer、配置「不读论文」菜单栏快捷键及应用退出清理。
//  运行：由 macOS 启动主程序时实例化。
//  输入：本地磁盘数据库与 Keychain 环境。
//  输出：呈现主窗口工作台及启动错误回退页面。
//  注意事项：内部标识保留 PaperReader，外部可见显示名统一使用 AppBranding.displayName。
//

import PaperReaderCore
import AppKit
import SwiftUI

@main
struct PaperReaderApp: App {
    @NSApplicationDelegateAdaptor(PaperReaderAppDelegate.self) private var appDelegate
    @StateObject private var bootstrap = AppBootstrap()

    var body: some Scene {
        WindowGroup(AppBranding.displayName) {
            if let container = bootstrap.container {
                PaperReaderWindowContent(container: container)
                    .onAppear {
                        appDelegate.container = container
                    }
            } else {
                BootstrapErrorView(message: bootstrap.errorMessage ?? "启动时发生未知错误，请重试或查看日志。")
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 700)
    }
}

private struct PaperReaderWindowContent: View {
    let container: AppContainer
    @ObservedObject private var themeManager: ThemeManager

    init(container: AppContainer) {
        self.container = container
        _themeManager = ObservedObject(wrappedValue: container.themeManager)
    }

    var body: some View {
        RootView(container: container)
            .background {
                WindowAppearanceView(colorScheme: themeManager.preferredColorScheme)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .preferredColorScheme(themeManager.preferredColorScheme)
    }
}

private struct WindowAppearanceView: NSViewRepresentable {
    let colorScheme: ColorScheme?

    func makeNSView(context: Context) -> AppearanceView {
        let view = AppearanceView()
        view.colorScheme = colorScheme
        return view
    }

    func updateNSView(_ view: AppearanceView, context: Context) {
        view.colorScheme = colorScheme
    }

    final class AppearanceView: NSView {
        var colorScheme: ColorScheme? {
            didSet { applyAppearance() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyAppearance()
        }

        private func applyAppearance() {
            guard let window else { return }
            // nil 让 AppKit 恢复继承系统外观，包括以后发生的系统切换。
            let appearance = colorScheme.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
            if NSApp.appearance?.name != appearance?.name {
                NSApp.appearance = appearance
            }
            if window.appearance?.name != appearance?.name {
                window.appearance = appearance
            }
        }
    }
}

/// 菜单命令的 AppKit 接收端。菜单项统一走这里，再经 NotificationCenter 转发给 SwiftUI 视图层。
@MainActor
private final class AppMenuCommandTarget: NSObject {
    @objc func handleImportPDF(_ sender: Any?) {
        AppMenuCommandSender.send(.importPDF)
    }

    @objc func handleNewProject(_ sender: Any?) {
        AppMenuCommandSender.send(.newProject)
    }

    @objc func handleShowLibrary(_ sender: Any?) {
        AppMenuCommandSender.send(.showLibrary)
    }

    @objc func handleShowProjects(_ sender: Any?) {
        AppMenuCommandSender.send(.showProjects)
    }

    @objc func handleShowSettings(_ sender: Any?) {
        AppMenuCommandSender.send(.showSettings)
    }

    @objc func handleToggleChatPanel(_ sender: Any?) {
        AppMenuCommandSender.send(.toggleChatPanel)
    }

    @objc func handleFindInPDF(_ sender: Any?) {
        AppMenuCommandSender.send(.findInPDF)
    }

    @objc func handleCheckForUpdates(_ sender: Any?) {
        AppMenuCommandSender.send(.checkForUpdates)
    }
}

@MainActor
final class PaperReaderAppDelegate: NSObject, NSApplicationDelegate {
    /// 最近一次安装的菜单，用于判断 SwiftUI 是否在之后覆盖了它。
    private var installedMainMenu: NSMenu?
    private let commandTarget = AppMenuCommandTarget()
    private var isTerminatingAfterFlush = false
    weak var container: AppContainer?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if Bundle.main.bundleURL.pathExtension.lowercased() != "app",
           let dockIcon = AppBrandIcon.loadDockNSImage() {
            NSApp.applicationIconImage = dockIcon
        }
        installMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // SwiftUI 可能在 willFinishLaunching 之后重新安装自己的菜单，这里确认一次。
            if NSApp.mainMenu !== self.installedMainMenu {
                self.installMainMenu()
            }
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first?.makeKeyAndOrderFront(nil)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminatingAfterFlush, let container else {
            return .terminateNow
        }
        isTerminatingAfterFlush = true
        Task { @MainActor in
            await container.flushPendingStateBeforeTerminate()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        container?.shutdown()
    }

    private func installMainMenu() {
        let menu = makeMainMenu()
        installedMainMenu = menu
        NSApp.mainMenu = menu
    }

    // MARK: - 菜单构建

    private func makeMainMenu() -> NSMenu {
        let appName = AppBranding.displayName
        let mainMenu = NSMenu()

        // 应用菜单
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: appName)
        appMenu.addItem(NSMenuItem(
            title: "关于\(appName)",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        ))
        appMenu.addItem(commandItem(
            title: "检查更新…",
            action: #selector(AppMenuCommandTarget.handleCheckForUpdates(_:)),
            keyEquivalent: ""
        ))
        appMenu.addItem(.separator())
        appMenu.addItem(commandItem(
            title: "设置…",
            action: #selector(AppMenuCommandTarget.handleShowSettings(_:)),
            keyEquivalent: ","
        ))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(
            title: "隐藏\(appName)",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        ))
        let hideOthersItem = NSMenuItem(
            title: "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)
        appMenu.addItem(NSMenuItem(
            title: "全部显示",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        ))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(
            title: "退出\(appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 文件菜单
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(commandItem(
            title: "导入 PDF…",
            action: #selector(AppMenuCommandTarget.handleImportPDF(_:)),
            keyEquivalent: "o"
        ))
        fileMenu.addItem(commandItem(
            title: "新建项目",
            action: #selector(AppMenuCommandTarget.handleNewProject(_:)),
            keyEquivalent: "n"
        ))
        fileMenu.addItem(.separator())
        fileMenu.addItem(NSMenuItem(
            title: "关闭窗口",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        ))
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 编辑菜单
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenu.addItem(.separator())
        editMenu.addItem(commandItem(
            title: "查找…",
            action: #selector(AppMenuCommandTarget.handleFindInPDF(_:)),
            keyEquivalent: "f"
        ))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 视图菜单
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "视图")
        viewMenu.addItem(commandItem(
            title: "论文库",
            action: #selector(AppMenuCommandTarget.handleShowLibrary(_:)),
            keyEquivalent: "1"
        ))
        viewMenu.addItem(commandItem(
            title: "项目",
            action: #selector(AppMenuCommandTarget.handleShowProjects(_:)),
            keyEquivalent: "2"
        ))
        viewMenu.addItem(.separator())
        viewMenu.addItem(commandItem(
            title: "折叠或展开对话面板",
            action: #selector(AppMenuCommandTarget.handleToggleChatPanel(_:)),
            keyEquivalent: "j"
        ))
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // 窗口菜单
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(
            title: "最小化",
            action: #selector(NSWindow.miniaturize(_:)),
            keyEquivalent: "m"
        ))
        windowMenu.addItem(NSMenuItem(
            title: "缩放",
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        ))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        return mainMenu
    }

    private func commandItem(title: String, action: Selector, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = commandTarget
        return item
    }
}
