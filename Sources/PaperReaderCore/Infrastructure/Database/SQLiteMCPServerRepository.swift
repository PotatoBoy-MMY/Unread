//
//  SQLiteMCPServerRepository.swift
//  PaperReaderCore
//
//  作用：实现 MCP 服务端配置的 SQLite 数据库存储。
//  运行：注入 AppContainer，被 AgentSettings 模块和 MCPService 模块调用。
//  输入：方法接受配置 ID 或 MCPServer 实体。
//  输出：返回 MCPServer 配置实例或配置数组。
//  注意事项：所有布尔值（isEnabled）与 SQLite 中的 INTEGER (0/1) 相互转换。
//

import Foundation

public final class SQLiteMCPServerRepository: MCPServerRepository, @unchecked Sendable {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func list() async throws -> [MCPServer] {
        let rows = try database.query(
            "SELECT * FROM mcp_servers ORDER BY name ASC, created_at ASC;"
        )
        return try rows.map(MCPServer.fromRow)
    }

    public func find(id: String) async throws -> MCPServer? {
        let rows = try database.query(
            "SELECT * FROM mcp_servers WHERE id = ? LIMIT 1;",
            bindings: [.text(id)]
        )
        return try rows.first.map(MCPServer.fromRow)
    }

    public func save(_ server: MCPServer) async throws {
        let exists = try await find(id: server.id) != nil
        let isEnabledInt: Int64 = server.isEnabled ? 1 : 0
        if exists {
            try database.execute(
                """
                UPDATE mcp_servers
                SET name = ?, transport_type = ?, capability = ?, command = ?, arguments = ?, url = ?, preferred_tool_name = ?, environment_secret_refs_json = ?, is_enabled = ?, updated_at = ?
                WHERE id = ?;
                """,
                bindings: [
                    .text(server.name),
                    .text(server.transportType.rawValue),
                    .text(server.capability.rawValue),
                    server.command.map { .text($0) } ?? .null,
                    server.arguments.map { .text($0) } ?? .null,
                    server.url.map { .text($0) } ?? .null,
                    server.preferredToolName.map { .text($0) } ?? .null,
                    .text(JSONCoding.encode(server.environmentSecretRefs, fallback: "{}")),
                    .int(isEnabledInt),
                    .text(DateCoding.encode(server.updatedAt)),
                    .text(server.id)
                ]
            )
        } else {
            try database.execute(
                """
                INSERT INTO mcp_servers (id, name, transport_type, capability, command, arguments, url, preferred_tool_name, environment_secret_refs_json, is_enabled, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                bindings: [
                    .text(server.id),
                    .text(server.name),
                    .text(server.transportType.rawValue),
                    .text(server.capability.rawValue),
                    server.command.map { .text($0) } ?? .null,
                    server.arguments.map { .text($0) } ?? .null,
                    server.url.map { .text($0) } ?? .null,
                    server.preferredToolName.map { .text($0) } ?? .null,
                    .text(JSONCoding.encode(server.environmentSecretRefs, fallback: "{}")),
                    .int(isEnabledInt),
                    .text(DateCoding.encode(server.createdAt)),
                    .text(DateCoding.encode(server.updatedAt))
                ]
            )
        }
    }

    public func delete(id: String) async throws {
        try database.execute(
            "DELETE FROM mcp_servers WHERE id = ?;",
            bindings: [.text(id)]
        )
    }
}

private extension MCPServer {
    static func fromRow(_ row: [String: SQLiteValue]) throws -> MCPServer {
        let isEnabledInt = row.optionalInt("is_enabled") ?? 1
        let typeRaw = try row.requiredText("transport_type")
        let transportType = MCPTransportType(rawValue: typeRaw) ?? .stdio
        let capabilityRaw = row.optionalText("capability") ?? MCPServerCapability.generic.rawValue
        let capability = MCPServerCapability(rawValue: capabilityRaw) ?? .generic
        let secretRefs = JSONCoding.decode([String: String].self, from: row.optionalText("environment_secret_refs_json")) ?? [:]

        return MCPServer(
            id: try row.requiredText("id"),
            name: try row.requiredText("name"),
            transportType: transportType,
            capability: capability,
            command: row.optionalText("command"),
            arguments: row.optionalText("arguments"),
            url: row.optionalText("url"),
            preferredToolName: row.optionalText("preferred_tool_name"),
            environmentSecretRefs: secretRefs,
            isEnabled: isEnabledInt == 1,
            createdAt: DateCoding.decode(try row.requiredText("created_at")),
            updatedAt: DateCoding.decode(try row.requiredText("updated_at"))
        )
    }
}
