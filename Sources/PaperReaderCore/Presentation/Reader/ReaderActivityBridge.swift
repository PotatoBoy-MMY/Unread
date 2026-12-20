import AppKit
import SwiftUI

/// 仅挂载在当前阅读器。监听窗口内的操作，涵盖同页滚动、批注、笔记和对话。
struct ReaderActivityBridge: NSViewRepresentable {
    let tracker: ReadingTimeTracker
    let primary: ProjectReadingLocation
    let comparison: ProjectReadingLocation?
    let comparisonFrame: CGRect

    func makeNSView(context: Context) -> ActivityView {
        ActivityView(reader: self)
    }

    func updateNSView(_ view: ActivityView, context: Context) {
        view.update(self)
    }

    static func dismantleNSView(_ view: ActivityView, coordinator: ()) {
        view.detach()
    }

    final class ActivityView: NSView {
        private let owner = UUID()
        private var reader: ReaderActivityBridge
        private var focusedOnComparison = false
        private var monitor: Any?

        private var location: ProjectReadingLocation {
            if focusedOnComparison, let comparison = reader.comparison { return comparison }
            return reader.primary
        }

        init(reader: ReaderActivityBridge) {
            self.reader = reader
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        func update(_ reader: ReaderActivityBridge) {
            let previous = location
            self.reader = reader
            if reader.comparison == nil { focusedOnComparison = false }
            // 翻页或切换附件也算操作。流式回复、重绘和另一侧的加载不续时。
            if monitor != nil, previous != location { reader.tracker.activity(owner: owner, paperID: location.paperID) }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            detach()
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(resume), name: NSWindow.didBecomeKeyNotification, object: window)
            center.addObserver(self, selector: #selector(pause), name: NSWindow.didResignKeyNotification, object: window)
            center.addObserver(self, selector: #selector(pause), name: NSWindow.willCloseNotification, object: window)
            center.addObserver(self, selector: #selector(resume), name: NSApplication.didBecomeActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(pause), name: NSApplication.didResignActiveNotification, object: nil)
            let workspace = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
                workspace.addObserver(self, selector: #selector(pause), name: name, object: nil)
            }
            for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
                workspace.addObserver(self, selector: #selector(resume), name: name, object: nil)
            }
            resume()
        }

        func detach() {
            pause()
            NotificationCenter.default.removeObserver(self)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
        }

        @objc private func resume(_ notification: Notification? = nil) {
            guard monitor == nil, window?.isKeyWindow == true, NSApp.isActive else { return }
            reader.tracker.start(owner: owner, paperID: location.paperID)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [
                .scrollWheel, .magnify, .smartMagnify, .swipe, .keyDown,
                .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .leftMouseUp
            ]) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.isKeyWindow, NSApp.isActive else { return event }
                // 普通阅读器的内嵌分屏没有独立标签，按最后操作的区域决定归属。
                if event.type != .keyDown, reader.comparison != nil {
                    focusedOnComparison = reader.comparisonFrame.contains(convert(event.locationInWindow, from: nil))
                }
                reader.tracker.activity(owner: owner, paperID: location.paperID)
                return event
            }
        }

        @objc private func pause(_ notification: Notification? = nil) {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            reader.tracker.stop(owner: owner)
        }
    }
}
