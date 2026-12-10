//
//  LLMModelDiscoveryService.swift
//  PaperReaderCore
//
//  作用：定义本地/远程 LLM 服务连接测试与可用模型列表拉取的 Domain 协议。
//  运行：由 Settings 页面的模型测试和模型自动发现 UseCase 调用。
//  输入：服务商类型、接口协议、Base URL、模型名及可选 API Key。
//  输出：连接测试耗时/模型信息结果（LLMConnectionTestResult）或可用模型 ID 列表。
//  注意事项：仅直连用户本机配置的端点，不经过任何第三方中间代理。
//

import Foundation

public struct LLMConnectionTestResult: Equatable, Sendable {
    public let modelName: String
    public let latencyMilliseconds: Int
    public let previewText: String

    public init(modelName: String, latencyMilliseconds: Int, previewText: String) {
        self.modelName = modelName
        self.latencyMilliseconds = latencyMilliseconds
        self.previewText = previewText
    }
}

public protocol LLMModelDiscoveryService: Sendable {
    func testConnection(
        providerKind: LLMProviderKind,
        apiProtocol: LLMAPIProtocol,
        baseURL: String,
        modelName: String,
        apiKey: String
    ) async throws -> LLMConnectionTestResult

    func listModels(
        providerKind: LLMProviderKind,
        baseURL: String,
        apiKey: String
    ) async throws -> [String]
}
