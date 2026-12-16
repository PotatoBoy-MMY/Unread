//
//  MCPServerSecurityPolicy.swift
//  PaperReaderCore
//
//  作用：对 MCP 服务的命令路径、参数、环境变量与远程 Streamable HTTP / SSE 端点执行安全白名单与边界校验。
//  运行：在保存、启用和启动 MCP 服务前由 UseCase 与 MCPClient 调用。
//  输入：MCPServer 配置实体及已解密环境变量。
//  输出：合法的 LaunchConfiguration、引号感知参数数组或经过协议/控制字符校验的端点 URL。
//  注意事项：禁止 shell 控制字符与高危解释器直调；支持 node/npx/uv/uvx/bun/bunx/deno/docker 及用户常见工具目录 PATH。
//

import Foundation

public enum MCPServerSecurityPolicy {
    public static let maxArgumentsCharacters = 2_000
    public static let maxArgumentCount = 128
    public static let maxSingleArgumentCharacters = 512
    public static let maxToolArgumentBytes = 64 * 1024
    public static let maxEnvironmentVariableCount = 16
    public static let maxEnvironmentVariableNameCharacters = 64
    public static let maxPreferredToolNameCharacters = 128
    public static let requestTimeoutNanoseconds: UInt64 = 30 * 1_000_000_000
    public static let handshakeTimeoutNanoseconds: UInt64 = 60 * 1_000_000_000
    public static let toolCallTimeoutNanoseconds: UInt64 = 60 * 1_000_000_000

    private static let allowedCommandNames: Set<String> = [
        "node",
        "npx",
        "uv",
        "uvx",
        "bun",
        "bunx",
        "deno",
        "docker"
    ]
    private static let blockedCommandNames: Set<String> = [
        "bash",
        "sh",
        "zsh",
        "fish",
        "curl",
        "wget",
        "osascript",
        "open",
        "rm",
        "python",
        "python3"
    ]
    private static let staticAllowedExecutableDirectories = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin"
    ]
    private static let unquotedShellControlCharacters = CharacterSet(charactersIn: "\n\r\0;&|><`")
    private static let quotedShellControlCharacters = CharacterSet(charactersIn: "\n\r\0`")
    private static let urlControlCharacters = CharacterSet(charactersIn: "\n\r\0;&|><`")
    private static let toolNameCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.:")
    private static let environmentNameCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")

    public struct LaunchConfiguration: Sendable {
        public let executableURL: URL
        public let arguments: [String]
        public let environment: [String: String]
    }

    public static func validateForSave(_ server: MCPServer) throws {
        try validateCapabilityFields(server)
        switch server.transportType {
        case .stdio:
            _ = try parseArguments(server.arguments)
            if server.isEnabled {
                _ = try launchConfiguration(for: server)
            }
        case .streamableHTTP, .sse:
            _ = try validatedEndpointURL(for: server)
        }
    }

    public static func validateForEnable(_ server: MCPServer) throws {
        guard server.isEnabled else {
            return
        }
        try validateCapabilityFields(server)
        switch server.transportType {
        case .stdio:
            _ = try launchConfiguration(for: server)
        case .streamableHTTP, .sse:
            _ = try validatedEndpointURL(for: server)
        }
    }

    public static func validatedEndpointURL(for server: MCPServer) throws -> URL {
        guard server.transportType == .streamableHTTP || server.transportType == .sse else {
            throw AppError.validation("仅 Streamable HTTP 或 SSE 类型支持端点 URL 连接。")
        }
        guard let rawURL = server.url?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty else {
            throw AppError.validation("远程 MCP 端点 URL 不能为空。")
        }
        return try validatedHTTPURL(from: rawURL)
    }

    public static func validatedHTTPURL(from rawURL: String) throws -> URL {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AppError.validation("远程 MCP 端点 URL 不能为空。")
        }
        guard trimmed.rangeOfCharacter(from: urlControlCharacters) == nil else {
            throw AppError.validation("远程 MCP URL 包含不安全控制字符。")
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty,
              let url = components.url else {
            throw AppError.validation("远程 MCP 端点 URL 必须是合法的 http:// 或 https:// 地址。")
        }
        return url
    }

    public static func launchConfiguration(for server: MCPServer, environment: [String: String] = [:]) throws -> LaunchConfiguration {
        guard server.transportType == .stdio else {
            throw AppError.validation("仅本地 StdIO 类型支持命令启动。")
        }
        try validateEnvironment(environment)
        guard let rawCommand = server.command?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawCommand.isEmpty else {
            throw AppError.validation("MCP 服务器命令不能为空。")
        }
        guard rawCommand.rangeOfCharacter(from: unquotedShellControlCharacters) == nil else {
            throw AppError.validation("MCP 服务器命令包含不安全字符。")
        }

        let arguments = try parseArguments(server.arguments)
        let mergedEnv = minimalEnvironment().merging(environment) { _, new in new }
        if rawCommand.contains("/") {
            let url = URL(fileURLWithPath: rawCommand).standardizedFileURL
            let commandName = url.lastPathComponent
            try validateCommandName(commandName)
            let parentDir = url.deletingLastPathComponent().path
            guard isAllowedExecutableDirectory(parentDir) else {
                throw AppError.validation("MCP 命令必须位于受信任的工具目录。")
            }
            guard FileManager.default.isExecutableFile(atPath: url.path) else {
                throw AppError.validation("MCP 命令不可执行或不存在。")
            }
            return LaunchConfiguration(
                executableURL: url,
                arguments: arguments,
                environment: mergedEnv
            )
        }

        try validateCommandName(rawCommand)
        if let resolvedURL = resolveExecutableURL(for: rawCommand, environment: mergedEnv) {
            return LaunchConfiguration(
                executableURL: resolvedURL,
                arguments: arguments,
                environment: mergedEnv
            )
        }
        return LaunchConfiguration(
            executableURL: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: [rawCommand] + arguments,
            environment: mergedEnv
        )
    }

    public static func encodedArgumentSize(_ arguments: [String: LLMJSONValue]) throws -> Int {
        let data = try JSONEncoder().encode(LLMJSONValue.object(arguments))
        return data.count
    }

    public static func parseArguments(_ rawArguments: String?) throws -> [String] {
        let trimmed = rawArguments?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            return []
        }
        guard trimmed.count <= maxArgumentsCharacters else {
            throw AppError.validation("MCP 参数过长。")
        }

        var arguments: [String] = []
        var current = ""
        var hasCurrentToken = false
        var quoteChar: Character? = nil
        var isEscaping = false

        for char in trimmed {
            if isEscaping {
                if char == "\n" || char == "\r" || char == "\0" {
                    throw AppError.validation("MCP 参数包含不安全字符。")
                }
                current.append(char)
                hasCurrentToken = true
                isEscaping = false
                continue
            }

            if let activeQuote = quoteChar {
                if activeQuote == "\"" && char == "\\" {
                    isEscaping = true
                    continue
                }
                if char == activeQuote {
                    quoteChar = nil
                    hasCurrentToken = true
                    continue
                }
                if String(char).rangeOfCharacter(from: quotedShellControlCharacters) != nil {
                    throw AppError.validation("MCP 参数包含不安全字符。")
                }
                current.append(char)
                hasCurrentToken = true
                continue
            }

            if char == "\"" || char == "'" {
                quoteChar = char
                hasCurrentToken = true
                continue
            }

            if char.isWhitespace {
                if hasCurrentToken {
                    arguments.append(current)
                    current = ""
                    hasCurrentToken = false
                }
                continue
            }

            if String(char).rangeOfCharacter(from: unquotedShellControlCharacters) != nil {
                throw AppError.validation("MCP 参数包含不安全字符。")
            }
            current.append(char)
            hasCurrentToken = true
        }

        if isEscaping || quoteChar != nil {
            throw AppError.validation("MCP 参数存在未闭合的引号或转义符。")
        }
        if hasCurrentToken {
            arguments.append(current)
        }

        guard arguments.count <= maxArgumentCount,
              arguments.allSatisfy({ $0.count <= maxSingleArgumentCharacters }) else {
            throw AppError.validation("MCP 参数数量或长度超出限制。")
        }
        return arguments
    }

    private static func validateCommandName(_ commandName: String) throws {
        let normalized = commandName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !blockedCommandNames.contains(normalized),
              allowedCommandNames.contains(normalized) else {
            throw AppError.validation("MCP 命令不在允许列表中。")
        }
    }

    private static func validateCapabilityFields(_ server: MCPServer) throws {
        if server.capability == .vision {
            let toolName = server.preferredToolName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !toolName.isEmpty else {
                throw AppError.validation("视觉 MCP 需要填写工具名。")
            }
            try validateToolName(toolName)
        } else if let toolName = server.preferredToolName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !toolName.isEmpty {
            try validateToolName(toolName)
        }
        try validateEnvironmentSecretRefs(server.environmentSecretRefs)
    }

    private static func validateToolName(_ toolName: String) throws {
        guard toolName.count <= maxPreferredToolNameCharacters,
              toolName.rangeOfCharacter(from: toolNameCharacters.inverted) == nil else {
            throw AppError.validation("MCP 工具名只能包含字母、数字、下划线、连字符、点或冒号。")
        }
    }

    private static func validateEnvironmentSecretRefs(_ refs: [String: String]) throws {
        guard refs.count <= maxEnvironmentVariableCount else {
            throw AppError.validation("MCP 环境变量数量超出限制。")
        }
        for (name, account) in refs {
            try validateEnvironmentName(name)
            guard !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  account.rangeOfCharacter(from: unquotedShellControlCharacters) == nil else {
                throw AppError.validation("MCP 环境变量 Secret 引用不合法。")
            }
        }
    }

    private static func validateEnvironment(_ environment: [String: String]) throws {
        guard environment.count <= maxEnvironmentVariableCount else {
            throw AppError.validation("MCP 环境变量数量超出限制。")
        }
        for (name, value) in environment {
            try validateEnvironmentName(name)
            guard !value.contains("\0") else {
                throw AppError.validation("MCP 环境变量包含不安全字符。")
            }
        }
    }

    private static func validateEnvironmentName(_ name: String) throws {
        guard !name.isEmpty,
              name.count <= maxEnvironmentVariableNameCharacters,
              name.rangeOfCharacter(from: environmentNameCharacters.inverted) == nil,
              name.first.map({ $0.isLetter || $0 == "_" }) == true else {
            throw AppError.validation("MCP 环境变量名不合法。")
        }
    }

    private static func isAllowedExecutableDirectory(_ directoryPath: String) -> Bool {
        let standardized = URL(fileURLWithPath: directoryPath).standardizedFileURL.path
        if staticAllowedExecutableDirectories.contains(standardized) {
            return true
        }
        return userToolDirectories().contains(standardized)
    }

    private static func userToolDirectories() -> [String] {
        guard let home = ProcessInfo.processInfo.environment["HOME"], !home.isEmpty else {
            return []
        }
        let homeURL = URL(fileURLWithPath: home, isDirectory: true)
        var dirs = [
            homeURL.appendingPathComponent(".local/bin").path,
            homeURL.appendingPathComponent(".cargo/bin").path,
            homeURL.appendingPathComponent(".volta/bin").path,
            homeURL.appendingPathComponent(".bun/bin").path,
            homeURL.appendingPathComponent(".deno/bin").path,
            homeURL.appendingPathComponent(".asdf/shims").path,
            homeURL.appendingPathComponent(".local/share/mise/shims").path,
            homeURL.appendingPathComponent(".fnm/aliases/default/bin").path
        ]
        let nvmDir = homeURL.appendingPathComponent(".nvm/versions/node", isDirectory: true)
        if let versions = try? FileManager.default.contentsOfDirectory(
            at: nvmDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            let sortedBins = versions
                .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
                .map { $0.appendingPathComponent("bin").path }
            dirs.append(contentsOf: sortedBins)
        }
        return dirs
    }

    private static func resolveExecutableURL(for command: String, environment: [String: String]) -> URL? {
        guard let pathValue = environment["PATH"] else {
            return nil
        }
        for directory in pathValue.split(separator: ":").map(String.init) where !directory.isEmpty {
            let candidate = URL(fileURLWithPath: directory, isDirectory: true)
                .appendingPathComponent(command, isDirectory: false)
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private static func minimalEnvironment() -> [String: String] {
        var pathParts: [String] = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        for dir in userToolDirectories() {
            if FileManager.default.fileExists(atPath: dir), !pathParts.contains(dir) {
                pathParts.append(dir)
            }
        }
        if let processPath = ProcessInfo.processInfo.environment["PATH"] {
            for component in processPath.split(separator: ":").map(String.init) {
                guard component.hasPrefix("/"),
                      component.rangeOfCharacter(from: unquotedShellControlCharacters) == nil,
                      !pathParts.contains(component) else {
                    continue
                }
                pathParts.append(component)
            }
        }

        var environment = [
            "PATH": pathParts.joined(separator: ":"),
            "NO_COLOR": "1"
        ]
        if let home = ProcessInfo.processInfo.environment["HOME"], !home.isEmpty {
            environment["HOME"] = home
        }
        return environment
    }
}
