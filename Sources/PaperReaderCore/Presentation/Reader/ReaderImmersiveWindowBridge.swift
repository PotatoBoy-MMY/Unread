//
//  ReaderImmersiveWindowBridge.swift
//  PaperReaderCore
//
//  作用：桥接 AppKit NSWindow 与 SwiftUI 阅读器，在沉浸模式下隐藏窗口系统按钮并安装本地 Esc 按键监听器。
//  运行：以零尺寸背景视图挂载在 ReaderView 上，随 isImmersiveMode 状态同步窗口按钮与按键监听生命周期。
//  输入：isImmersiveMode 布尔状态以及退出沉浸模式回调闭包 onExitImmersiveMode。
//  输出：隐藏或恢复宿主窗口左上角关闭/最小化/缩放按钮，并在捕获合法 Esc 按键时触发回调。
//  注意事项：退出沉浸模式、切换窗口或视图拆卸时必须恢复窗口系统按钮并移除事件监听；不可在 deinit 中访问 @MainActor 隔离属性。
//

import AppKit
import SwiftUI

struct ReaderImmersiveWindowBridge: NSViewRepresentable {
    let isImmersiveMode: Bool
    let onExitImmersiveMode: () -> Void

    func makeNSView(context: Context) -> ImmersiveWindowHostView {
        let view = ImmersiveWindowHostView()
        view.isImmersiveMode = isImmersiveMode
        view.onExitImmersiveMode = onExitImmersiveMode
        return view
    }

    func updateNSView(_ nsView: ImmersiveWindowHostView, context: Context) {
        nsView.onExitImmersiveMode = onExitImmersiveMode
        nsView.isImmersiveMode = isImmersiveMode
        nsView.syncState()
    }

    static func dismantleNSView(_ nsView: ImmersiveWindowHostView, coordinator: ()) {
        nsView.tearDown()
    }

    @MainActor
    final class ImmersiveWindowHostView: NSView {
        var isImmersiveMode = false
        var onExitImmersiveMode: (() -> Void)?

        private weak var lastModifiedWindow: NSWindow?
        private var keyDownMonitor: Any?
        private var fullScreenExitObserver: NSObjectProtocol?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow !== lastModifiedWindow {
                restoreSystemButtons(on: lastModifiedWindow)
                removeFullScreenObserver()
                if newWindow == nil {
                    removeKeyDownMonitor()
                }
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            syncState()
        }

        func syncState() {
            syncSystemButtons()
            syncFullScreenObserver()
            syncKeyDownMonitor()
        }

        func tearDown() {
            removeKeyDownMonitor()
            removeFullScreenObserver()
            restoreSystemButtons(on: lastModifiedWindow)
            restoreSystemButtons(on: window)
            lastModifiedWindow = nil
        }

        private func syncSystemButtons() {
            guard let currentWindow = window else {
                return
            }
            if let previous = lastModifiedWindow, previous !== currentWindow {
                restoreSystemButtons(on: previous)
            }
            lastModifiedWindow = currentWindow
            setSystemButtonsHidden(isImmersiveMode, on: currentWindow)
        }

        private func restoreSystemButtons(on targetWindow: NSWindow?) {
            guard let targetWindow else {
                return
            }
            setSystemButtonsHidden(false, on: targetWindow)
        }

        private func setSystemButtonsHidden(_ hidden: Bool, on targetWindow: NSWindow) {
            targetWindow.standardWindowButton(.closeButton)?.isHidden = hidden
            targetWindow.standardWindowButton(.miniaturizeButton)?.isHidden = hidden
            targetWindow.standardWindowButton(.zoomButton)?.isHidden = hidden
        }

        private func syncFullScreenObserver() {
            guard let currentWindow = window else {
                removeFullScreenObserver()
                return
            }
            if fullScreenExitObserver != nil && lastModifiedWindow === currentWindow {
                return
            }
            removeFullScreenObserver()
            fullScreenExitObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didExitFullScreenNotification,
                object: currentWindow,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncSystemButtons()
                }
            }
        }

        private func removeFullScreenObserver() {
            if let observer = fullScreenExitObserver {
                NotificationCenter.default.removeObserver(observer)
                fullScreenExitObserver = nil
            }
        }

        private func syncKeyDownMonitor() {
            if isImmersiveMode && window != nil {
                guard keyDownMonitor == nil else {
                    return
                }
                keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self else {
                        return event
                    }
                    return self.handleLocalKeyDown(event)
                }
            } else {
                removeKeyDownMonitor()
            }
        }

        private func removeKeyDownMonitor() {
            if let monitor = keyDownMonitor {
                NSEvent.removeMonitor(monitor)
                keyDownMonitor = nil
            }
        }

        private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
            guard let hostWindow = window else {
                return event
            }
            let matchesHostWindow = (event.window === hostWindow) || (event.window == nil && hostWindow.isKeyWindow)
            let hasAttachedSheet = hostWindow.attachedSheet != nil
            let hasMarkedText = (hostWindow.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
            let hasBlockingModifiers = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty

            guard ReaderImmersiveModePolicy.shouldExitOnKeyDown(
                isImmersiveMode: isImmersiveMode,
                keyCode: event.keyCode,
                hasBlockingModifiers: hasBlockingModifiers,
                isRepeat: event.isARepeat,
                matchesHostWindow: matchesHostWindow,
                hasAttachedSheet: hasAttachedSheet,
                hasMarkedText: hasMarkedText
            ) else {
                return event
            }

            DispatchQueue.main.async { [weak self] in
                self?.onExitImmersiveMode?()
            }
            return nil
        }
    }
}
