//
//  MCPService.swift
//  PaperReaderCore
//
//  作用：定义外部 MCP（Model Context Protocol）工具集连接与管理的服务协议。
//  运行：由 Application 层 UseCase（如 LLM 对话中工具链的构建与调用）依赖，具体由 Infrastructure 实现。
//  输入：输入工具名称、运行参数字典等。
//  输出：返回 LLMTool 列表或执行结果。
//  注意事项：所有方法为异步执行以匹配网络/跨进程通信时间延迟。
//

import Foundation

public protocol MCPService: Sendable {
    /// 获取当前所有已激活并连接的 MCP 服务器中声明的工具列表。
    func activeTools(capability: MCPServerCapability?) async -> [LLMTool]

    /// 判断指定能力的 MCP 服务是否已连接可用。
    func hasActiveServer(capability: MCPServerCapability) async -> Bool

    /// 读取指定能力服务的首选工具名。
    func preferredToolName(capability: MCPServerCapability) async -> String?

    /// 执行指定的 MCP 工具调用。
    /// - Parameters:
    ///   - name: 工具名称
    ///   - arguments: 工具调用参数
    /// - Returns: 执行后的工具结果实体
    func executeTool(name: String, arguments: [String: LLMJSONValue], capability: MCPServerCapability?) async throws -> LLMToolResult

    /// 从数据库重新加载 MCP 服务器配置，对发生改变的服务器重新建立连接。
    func reloadServers() async throws

    /// 单独重连指定 ID 的 MCP 服务器，不影响其他已连接服务。
    func reconnectServer(id: String) async throws

    /// 获取所有已配置 MCP 服务器的实时连接状态、错误信息与已发现工具名。
    func serverStatuses() async -> [MCPServerRuntimeStatus]

    /// 使用临时独立会话测试指定 MCP 服务的握手及工具列表发现，并在返回前清理会话。
    func testConnection(server: MCPServer) async throws -> [LLMTool]

    /// 使用临时独立会话及未保存表单密钥覆盖项测试指定 MCP 服务连接。
    func testConnection(server: MCPServer, environmentOverrides: [String: String]?) async throws -> [LLMTool]

    /// 安全关闭所有已连接的 MCP 服务器进程，释放系统资源。
    func shutdown() async

    /// 在应用退出时同步终止所有活跃的 MCP 子进程，避免残留僵尸进程。
    func terminateAllProcessesSync()
}

public extension MCPService {
    func activeTools() async -> [LLMTool] {
        await activeTools(capability: nil)
    }

    func executeTool(name: String, arguments: [String: LLMJSONValue]) async throws -> LLMToolResult {
        try await executeTool(name: name, arguments: arguments, capability: nil)
    }

    func reconnectServer(id: String) async throws {
        try await reloadServers()
    }

    func serverStatuses() async -> [MCPServerRuntimeStatus] {
        []
    }

    func testConnection(server: MCPServer) async throws -> [LLMTool] {
        throw AppError.validation("当前 MCP 服务实现不支持独立连接测试。")
    }

    func testConnection(server: MCPServer, environmentOverrides: [String: String]?) async throws -> [LLMTool] {
        try await testConnection(server: server)
    }

    func terminateAllProcessesSync() {}
}
