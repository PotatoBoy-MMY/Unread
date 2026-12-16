//
//  AppCommands.swift
//  PaperReaderCore
//
//  作用：定义 App 级菜单命令及其通知通道。macOS 菜单栏由 AppKit 侧构建（保证中文文案不依赖 bundle 本地化），
//        菜单项通过 NotificationCenter 把命令下发给 SwiftUI 视图层，避免菜单与视图直接耦合。
//  运行：PaperReader 可执行目标的菜单构建代码负责 post；RootView 及各页面负责订阅。
//  输入：无。
//  输出：AppMenuCommand 枚举、通知名常量、命令发送辅助方法。
//  注意事项：新增菜单命令时，同时在这里补枚举值，并在目标页面补订阅，避免出现「菜单项点了没反应」。
//

import Foundation

/// App 级菜单命令。
public enum AppMenuCommand: String, Sendable {
    /// 导入 PDF（跳转论文库并拉起导入面板）
    case importPDF
    /// 新建项目（跳转项目页并聚焦名称输入）
    case newProject
    /// 切换到论文库
    case showLibrary
    /// 切换到项目
    case showProjects
    /// 切换到设置
    case showSettings
    /// 折叠 / 展开阅读页右侧对话面板
    case toggleChatPanel
    /// 在当前 PDF 中查找文本（Cmd+F）
    case findInPDF
    /// 手动检查云端新版本
    case checkForUpdates
}

public extension Notification.Name {
    static let paperReaderConfigureModel = Notification.Name("PaperReader.ConfigureModel")
    static let paperReaderFocusLibrarySearch = Notification.Name("PaperReader.FocusLibrarySearch")

    /// 承载 `AppMenuCommand`，`userInfo["command"]` 为命令 rawValue。
    ///
    /// 只用于「壳层自己能处理」的命令（切换论文库 / 项目 / 设置）。
    /// 需要由具体页面执行的命令走 `AppCommandRelay`，不要在这里加新的通知名。
    static let paperReaderMenuCommand = Notification.Name("PaperReader.MenuCommand")

    /// 本地模型档案增删改后广播，通知保活中的对话面板刷新可用模型列表。
    static let paperReaderModelProfilesDidChange = Notification.Name("PaperReader.ModelProfilesDidChange")

    /// 研究项目增删改或成员论文变更后广播，通知项目页、论文库与保活阅读标签页同步状态。
    static let paperReaderProjectsDidChange = Notification.Name("PaperReader.ProjectsDidChange")

    /// 本地技能（Skill）增删改后广播，通知保活中的对话面板刷新可用技能列表。
    static let paperReaderSkillsDidChange = Notification.Name("PaperReader.SkillsDidChange")

    /// 外接 MCP 服务配置或连接状态变化后广播，通知保活中的对话面板刷新工具状态。
    static let paperReaderMCPServersDidChange = Notification.Name("PaperReader.MCPServersDidChange")

    /// 论文库内容或文件夹归属发生外部变更（如浏览器扩展入库或移动）后广播，通知论文库视图即时刷新。
    static let paperReaderLibraryDidChange = Notification.Name("PaperReader.LibraryDidChange")

    /// 论文标题或题录信息更新后广播，`userInfo["paperID"]` 为论文 ID、`userInfo["title"]` 为最新标题。
    static let paperReaderPaperMetadataDidChange = Notification.Name("PaperReader.PaperMetadataDidChange")

    /// 论文附件列表变更或附属文件被删除后广播，`userInfo["paperID"]` 为论文 ID，可选 `userInfo["deletedAttachmentID"]`。
    static let paperReaderAttachmentsDidChange = Notification.Name("PaperReader.AttachmentsDidChange")
}

/// 菜单命令发送入口。
@MainActor
public enum AppMenuCommandSender {
    public static func send(_ command: AppMenuCommand) {
        NotificationCenter.default.post(
            name: .paperReaderMenuCommand,
            object: nil,
            userInfo: ["command": command.rawValue]
        )
    }

    /// 从菜单通知中解析命令。
    public static func command(from notification: Notification) -> AppMenuCommand? {
        guard let raw = notification.userInfo?["command"] as? String else {
            return nil
        }
        return AppMenuCommand(rawValue: raw)
    }
}

/// 需要由具体页面（而不是壳层）执行的菜单命令的中转站。
///
/// 为什么需要它：壳层收到菜单命令后要先把路由切到目标页面，此时目标页面往往**还没挂载**，
/// 直接广播通知会在这个时间窗里丢掉（表现为"菜单项点了没反应"）。
/// 这里改用一个可持久读取的标志位：目标页面既能在挂载时（`.task`）补取，也能在已挂载时（`.onChange`）即时响应。
@MainActor
public final class AppCommandRelay: ObservableObject {
    public static let shared = AppCommandRelay()

    /// 论文库页待处理的「导入 PDF」请求。
    @Published public var pendingImportPDF = false
    /// 项目页待处理的「新建项目」请求。
    @Published public var pendingNewProject = false
    /// 阅读页待处理的「折叠 / 展开对话面板」请求。
    @Published public var pendingToggleChatPanel = false
    /// 阅读页待处理的「PDF 内查找」请求。
    @Published public var pendingFindInPDF = false

    private init() {}

    /// 记录一条需要由页面执行的命令。
    public func request(_ command: AppMenuCommand) {
        switch command {
        case .importPDF:
            pendingImportPDF = true
        case .newProject:
            pendingNewProject = true
        case .toggleChatPanel:
            pendingToggleChatPanel = true
        case .findInPDF:
            pendingFindInPDF = true
        case .showLibrary, .showProjects, .showSettings, .checkForUpdates:
            break
        }
    }

    /// 取出并清除「导入 PDF」请求。返回 true 表示本次应当执行。
    @discardableResult
    public func consumeImportPDF() -> Bool {
        guard pendingImportPDF else { return false }
        pendingImportPDF = false
        return true
    }

    /// 取出并清除「新建项目」请求。
    @discardableResult
    public func consumeNewProject() -> Bool {
        guard pendingNewProject else { return false }
        pendingNewProject = false
        return true
    }

    /// 取出并清除「折叠 / 展开对话面板」请求。
    @discardableResult
    public func consumeToggleChatPanel() -> Bool {
        guard pendingToggleChatPanel else { return false }
        pendingToggleChatPanel = false
        return true
    }

    /// 取出并清除「PDF 内查找」请求。
    @discardableResult
    public func consumeFindInPDF() -> Bool {
        guard pendingFindInPDF else { return false }
        pendingFindInPDF = false
        return true
    }
}
