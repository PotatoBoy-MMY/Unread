//
//  ChatPreferences.swift
//  PaperReaderCore
//
//  作用：定义全局对话偏好领域实体，记录用户最近一次对话选用的模型档案 ID 与默认推理强度。
//  运行：由 ChatPreferencesRepository 持久化至本地配置，在新建会话、打开窗口及回退默认模型时读取。
//  输入：lastModelProfileID（可选模型 ID）与 lastThinkingEffort（默认 .medium）。
//  输出：可编解码、可比较的 ChatPreferences 值类型。
//  注意事项：不存储敏感密钥；若记录的模型已被删除，调用方需回退至当前可用模型列表首项。
//

import Foundation

public struct ChatPreferences: Codable, Equatable, Sendable {
    public var lastModelProfileID: String?
    public var lastThinkingEffort: LLMThinkingEffort

    public static let `default` = ChatPreferences(
        lastModelProfileID: nil,
        lastThinkingEffort: .defaultEffort
    )

    public init(
        lastModelProfileID: String? = nil,
        lastThinkingEffort: LLMThinkingEffort = .defaultEffort
    ) {
        self.lastModelProfileID = lastModelProfileID
        self.lastThinkingEffort = lastThinkingEffort
    }
}
