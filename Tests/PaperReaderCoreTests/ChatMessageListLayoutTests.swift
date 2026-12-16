//
//  ChatMessageListLayoutTests.swift
//  PaperReaderCoreTests
//
//  作用：验证对话面板分区布局、消息滚动文档几何计算以及真实离屏窗口下长中文折行 Markdown 消息不被头部或输入框裁切遮挡。
//  运行：在完整 Xcode 环境下执行 `swift test --filter ChatMessageListLayoutTests` 运行。
//  输入：模拟对话消息、引用卡片与多种视口宽高配置。
//  输出：通过 XCTest 断言确认文档高度、子视图上下边界与滚动区域严格位于头部与底部输入区之间。
//  注意事项：若本机仅安装 Command Line Tools 而无完整 Xcode，本文件会因 `#if canImport(XCTest)` 跳过，同类验证同步覆盖于 `PaperReaderSmokeTests`。
//

#if canImport(XCTest)
import AppKit
import SwiftUI
import XCTest
@testable import PaperReaderCore

final class ChatMessageListLayoutTests: XCTestCase {
    func testDocumentGeometryHandlesZeroWidthShortContentAndWrappedOverflow() {
        XCTAssertNil(
            ChatMessageListLayoutGeometry.computeDocumentMetrics(
                viewportSize: CGSize(width: 0, height: 400),
                measuredContentHeight: 600
            )
        )

        let shortMetrics = ChatMessageListLayoutGeometry.computeDocumentMetrics(
            viewportSize: CGSize(width: 340, height: 480),
            measuredContentHeight: 120.2
        )
        XCTAssertEqual(shortMetrics?.hostingFrame, CGRect(x: 0, y: 0, width: 340, height: 121))
        XCTAssertEqual(shortMetrics?.documentSize, CGSize(width: 340, height: 480))

        let tallMetrics = ChatMessageListLayoutGeometry.computeDocumentMetrics(
            viewportSize: CGSize(width: 340, height: 480),
            measuredContentHeight: 912.4
        )
        XCTAssertEqual(tallMetrics?.hostingFrame, CGRect(x: 0, y: 0, width: 340, height: 913))
        XCTAssertEqual(tallMetrics?.documentSize, CGSize(width: 340, height: 913))

        XCTAssertEqual(
            ChatMessageListLayoutGeometry.clampedOriginY(currentOriginY: 900, documentHeight: 600, viewportHeight: 400),
            200
        )
        XCTAssertEqual(
            ChatMessageListLayoutGeometry.clampedOriginY(currentOriginY: -40, documentHeight: 600, viewportHeight: 400),
            0
        )
        XCTAssertNil(
            ChatMessageListLayoutGeometry.resolveViewportProposal(
                proposedWidth: 340,
                proposedHeight: .infinity,
                fallbackSize: CGSize(width: 340, height: 400)
            )
        )
        XCTAssertEqual(
            ChatMessageListLayoutGeometry.resolveViewportProposal(
                proposedWidth: 340,
                proposedHeight: 420,
                fallbackSize: .zero
            ),
            CGSize(width: 340, height: 420)
        )
    }

    @MainActor
    func testChatPanelRealWindowDoesNotClipWrappedMessagesUnderInputBar() throws {
        _ = NSApplication.shared

        let now = Date()
        let longMarkdown = """
        ### (a) 团队组织与协作
        - 名册随证据演化：可创建 / 合并 / 拆分 / 再平衡团队，但变更需受影响团队的背书 (endorsement) 才生效。

        ### (b) 长周期并行实验
        每队运行"提议—执行"循环，每个 agent 跑 heartbeat 循环（读 S -> 按角色行动 -> 写回 S），并有持久身份与 memory 文件。队内两种角色：
        - **Analyst (分析者)**：审计实验日志 L，找出从未测过的方向，向队列 Q_k 投提案；提案按 L 中观测到的效应量排序（欠探索方向优先、效应持续很小的方向降权）；champion 更新后要归因改善所对应的特征并提议其变体。
        - **Experiment (实验者)**：从 Q_k 认领实验，把代码改动打到 p* 上、训练、把结果记入 L 和 F；由于指标可能随机（如随机种子），落在噪声带内的提升必须换第二个种子复现才能升为 champion。
        - 死路登记表 D_k 记录失败实验以避免重复；"最近 10 次实验无提升"之类的条件触发回到讨论、重组团队。所有结果（含失败）跨队全员可见。

        ### (c) 共享状态 S
        包含：champion p*（含完整超参与复现说明）、实验日志 L、共享论坛 F（结构化帖子：辩论、结果公告、机理分析）、以及跨队可读的团队局部状态（Q_k、D_k、假设文档）。细节见附录 A。

        ### (d) 输出
        最终 champion p* + model card（图 2 是 hERG 任务产出的模型卡）+ 研究结论报告；另外保留研究过程的可追溯产物：死路登记（含方向、性能变化、否决理由）、失败与成功的完整链条，用来回答"假设如何演化、哪些方向被放弃、最终模型如何从思想和证据中浮现"。
        """

        let messages = [
            ChatMessage(
                id: "u-layout-1",
                sessionID: "layout-preview-session",
                role: .user,
                content: "请详细总结这篇论文的核心架构与输出产物",
                createdAt: now
            ),
            ChatMessage(
                id: "a-layout-1",
                sessionID: "layout-preview-session",
                role: .assistant,
                content: longMarkdown,
                createdAt: now.addingTimeInterval(1)
            )
        ]

        let pendingRefs = [
            ContextReference(
                type: .pdfSelection,
                paperID: "layout-preview-paper",
                attachmentID: nil,
                pageStart: 2,
                pageEnd: 2,
                quote: "测试引用卡片出现时底部输入区高度增加，仍不能遮挡对话滚动视口。"
            )
        ]

        let themeManager = ThemeManager()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 500),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        let rootView = ChatPanelView.makeLayoutPreview(
            messages: messages,
            pendingContextRefs: pendingRefs,
            sessionTitle: "Chat about AutoScientists"
        )
        .environmentObject(themeManager)
        let host = NSHostingView(rootView: rootView)
        window.contentView = host

        func pumpLayout(_ duration: TimeInterval = 0.12) {
            let deadline = Date().addingTimeInterval(duration)
            while Date() < deadline {
                window.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            window.layoutIfNeeded()
        }

        func findMessageScrollView(in view: NSView) -> NSScrollView? {
            if let sv = view as? NSScrollView,
               sv.hasVerticalScroller,
               let doc = sv.documentView,
               doc.isFlipped {
                return sv
            }
            for subview in view.subviews {
                if let found = findMessageScrollView(in: subview) {
                    return found
                }
            }
            return nil
        }

        for size in [NSSize(width: 620, height: 500), NSSize(width: 340, height: 500), NSSize(width: 280, height: 420)] {
            window.setContentSize(size)
            pumpLayout()

            let scrollView = try XCTUnwrap(findMessageScrollView(in: host))
            let documentView = try XCTUnwrap(scrollView.documentView)
            let hostingView = try XCTUnwrap(documentView.subviews.first)

            let svWindowRect = scrollView.convert(scrollView.bounds, to: nil)
            // 底部输入区含引用卡片高度必然超过 140pt，顶部标题栏高度超过 30pt，滚动视口必须严格夹在两者之间
            XCTAssertGreaterThan(svWindowRect.minY, 140, "Message scroll view must stay strictly above footer at \(size)")
            XCTAssertLessThan(svWindowRect.maxY, size.height - 30, "Message scroll view must stay strictly below header at \(size)")
            XCTAssertEqual(documentView.frame.width, scrollView.contentView.bounds.width, accuracy: 1.0)
            XCTAssertGreaterThanOrEqual(documentView.frame.height, hostingView.frame.height - 0.5)
            XCTAssertGreaterThanOrEqual(documentView.frame.height, scrollView.contentView.bounds.height - 0.5)
            XCTAssertGreaterThan(hostingView.frame.height, 420, "Wrapped Chinese markdown should measure taller than single-line height at \(size)")

            var minSubY = CGFloat.greatestFiniteMagnitude
            var maxSubY: CGFloat = 0
            func scan(_ v: NSView) {
                let rect = v.convert(v.bounds, to: documentView)
                if rect.height > 0.5 {
                    minSubY = min(minSubY, rect.minY)
                    maxSubY = max(maxSubY, rect.maxY)
                }
                for s in v.subviews { scan(s) }
            }
            for sub in hostingView.subviews { scan(sub) }

            XCTAssertGreaterThanOrEqual(minSubY, -0.5, "Top of rendered chat content must never overflow above y=0 at \(size)")
            XCTAssertLessThanOrEqual(maxSubY, documentView.frame.height + 0.5, "Bottom of rendered chat content must never overflow past documentView at \(size)")

            // 滚动到底部后，最末行内容必须完整落在可见 clipView 范围内
            let maxOriginY = max(0, documentView.frame.height - scrollView.contentView.bounds.height)
            scrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: maxOriginY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            XCTAssertLessThanOrEqual(maxSubY, scrollView.contentView.bounds.maxY + 0.5, "Last rendered line must be completely visible when scrolled to bottom at \(size)")
        }
    }
}
#endif
