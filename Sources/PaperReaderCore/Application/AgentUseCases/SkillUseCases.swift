//
//  SkillUseCases.swift
//  PaperReaderCore
//
//  作用：实现技能（Skill）的列表、保存、删除、导入（JSON/Markdown）、导出以及本地内置预设模板库。
//  运行：被 Settings/Agent 相关的 Presentation 层模型调用，用以管理智能体的 Prompt 技能库。
//  输入：方法接收 Skill 数据、JSON 或 Markdown/SKILL.md 文本内容。
//  输出：返回相应的 Skill 实体、导出文本或预设模板列表。
//  注意事项：所有预设模板均为本地内置常量，不访问网络，维持 .localOnly 运行策略；导入兼容单对象/数组 JSON 与 Markdown frontmatter。
//

import Foundation

public struct BuiltInSkillTemplate: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public let systemPrompt: String

    public init(id: String, name: String, description: String, systemPrompt: String) {
        self.id = id
        self.name = name
        self.description = description
        self.systemPrompt = systemPrompt
    }
}

public enum BuiltInSkillTemplates {
    public static let all: [BuiltInSkillTemplate] = [
        BuiltInSkillTemplate(
            id: "builtin-deep-reading-note",
            name: "精读结构化笔记",
            description: "按背景、核心洞察、方法拆解、实验结论与局限生成系统化中文研读笔记",
            systemPrompt: """
            请以资深科研导师的身份深度解析这篇论文，严格依据已读取的论文内容、目录和用户批注输出结构化中文笔记：
            1. 一句话核心贡献（研究问题 + 关键突破 + 量化提升）
            2. 研究动机与现有方法瓶颈
            3. 核心方法与架构设计（若涉及公式或算法步骤请说明每个关键模块的作用）
            4. 实验设置、基线对比与消融发现（注明数据集、指标与页码来源）
            5. 关键局限、隐含假设与值得追问的问题
            6. 下一步阅读或复现建议
            证据不足处必须明确标出“待核对原文页码”，严禁编造数据。
            """
        ),
        BuiltInSkillTemplate(
            id: "builtin-peer-reviewer",
            name: "审稿人批判评估",
            description: "以顶会审稿人视角挑出方法漏洞、实验缺口、假设边界与可改进建议",
            systemPrompt: """
            请扮演该领域顶会（如 NeurIPS / ICML / ACL / Nature 子刊）的严格审稿人，围绕当前论文进行批判性评估：
            - Strengths（3-5 条具体优势，引用论文具体章节或页码）
            - Weaknesses & Methodological Concerns（指出理论推导漏洞、对比实验缺失、消融不充分、消偏/统计检验不足或泛化边界问题）
            - Questions for Authors（列出 3-5 个需要作者正面回应的关键质询）
            - Verdict & Confidence（给出客观接收倾向建议及改进路线）
            所有批评必须落到原文证据，没有看到原文支撑的部分请主动调用工具查证或明确说明未查到。
            """
        ),
        BuiltInSkillTemplate(
            id: "builtin-method-math-xray",
            name: "方法与公式推导",
            description: "逐项拆解符号定义、目标函数、数学推导直觉与伪代码流程",
            systemPrompt: """
            请聚焦论文的方法与数学建模部分，帮我彻底读懂技术细节：
            1. 符号表：列出核心符号、维度/物理含义
            2. 核心公式逐行拆解：使用 LaTeX 准确写出关键公式，并用通俗直觉解释每一项为什么要这样设计（正则项、损失函数、约束条件等）
            3. 前向/训练与推理完整流程步骤
            4. 与前人经典方法的数学形式差异对比
            5. 复现时最容易踩坑的超参数与数值细节
            如有模糊之处，先调用 `read_paper_pages` 或 `search_paper_text` 确认原文公式再解释。
            """
        ),
        BuiltInSkillTemplate(
            id: "builtin-experiment-ablation",
            name: "实验与消融拆解",
            description: "梳理数据集、评价指标、SOTA 对比结论、消融归因与计算开销",
            systemPrompt: """
            请聚焦论文的实验与评估部分，输出清晰可核验的实验分析报告：
            1. 实验配置：数据集规模、划分方式、评价指标、硬件与基线模型
            2. 主实验结论：相对最强 baseline 的绝对与相对提升幅度（附对应页码或表格编号）
            3. 消融实验归因：哪个组件贡献最大，是否存在看似有效实则边际收益很小的模块
            4. 失败案例（Failure Cases）、计算复杂度与内存开销分析
            5. 实验结论是否真正支撑作者在引言中的宣称（是否存在 Overclaiming）
            """
        ),
        BuiltInSkillTemplate(
            id: "builtin-cross-paper-survey",
            name: "跨论文文献综述",
            description: "横向对比当前项目或文库中多篇论文的路线演进、优劣与研究空白",
            systemPrompt: """
            请面向科研综述或 Related Work 撰写，对相关论文进行横向对比与综合归纳：
            - 如处于项目会话中，请先调用 `get_project_outline` 获取所有成员论文，再结合 `search_paper_text` 检索各篇核心设计
            - 按技术路线/问题维度归纳分类，输出对比维度（核心思想、假设前提、代表性结果、适用场景、主要局限）
            - 指出当前这组文献共同尚未解决的 Research Gap，并提出 2-3 个可行的切入方向
            所有引用必须明确标明论文标题与页码来源。
            """
        )
    ]
}

public struct ListSkillsUseCase: Sendable {
    private let repository: SkillRepository

    public init(repository: SkillRepository) {
        self.repository = repository
    }

    public func execute() async throws -> [Skill] {
        try await repository.list()
    }

    /// 聊天可直接使用预设，不向用户的已保存技能列表写入副本。
    package static func chatTemplates(saved: [Skill]) -> [BuiltInSkillTemplate] {
        let names = Dictionary(grouping: saved, by: \.name)
        let custom = saved.map { skill in
            let duplicate = (names[skill.name]?.count ?? 0) > 1
            return BuiltInSkillTemplate(
                id: skill.id,
                name: duplicate ? "\(skill.name)-\(skill.id.prefix(8))" : skill.name,
                description: skill.description,
                systemPrompt: skill.systemPrompt
            )
        }
        return custom + BuiltInSkillTemplates.all.filter { names[$0.name] == nil }
    }
}

public struct SaveSkillUseCase: Sendable {
    private let repository: SkillRepository

    public init(repository: SkillRepository) {
        self.repository = repository
    }

    public func execute(
        id: String?,
        name: String,
        description: String,
        systemPrompt: String
    ) async throws -> Skill {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedName.isEmpty else {
            throw AppError.database("技能名称不能为空")
        }
        guard !trimmedPrompt.isEmpty else {
            throw AppError.validation("技能 System Prompt 不能为空")
        }

        let skillId = id ?? UUID().uuidString
        let now = Date()

        let existing = try await repository.find(id: skillId)
        let createdAt = existing?.createdAt ?? now

        let skill = Skill(
            id: skillId,
            name: trimmedName,
            description: trimmedDesc,
            systemPrompt: trimmedPrompt,
            createdAt: createdAt,
            updatedAt: now
        )

        try await repository.save(skill)
        return skill
    }
}

public struct DeleteSkillUseCase: Sendable {
    private let repository: SkillRepository

    public init(repository: SkillRepository) {
        self.repository = repository
    }

    public func execute(id: String) async throws {
        try await repository.delete(id: id)
    }
}

public struct ImportSkillUseCase: Sendable {
    private let saveSkillUseCase: SaveSkillUseCase

    public init(saveSkillUseCase: SaveSkillUseCase) {
        self.saveSkillUseCase = saveSkillUseCase
    }

    private struct ImportPayload: Codable {
        let name: String
        let description: String?
        let systemPrompt: String?
        let system_prompt: String?
        let prompt: String?

        var resolvedPrompt: String {
            [systemPrompt, system_prompt, prompt]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? ""
        }
    }

    private struct ImportBatchWrapper: Codable {
        let skills: [ImportPayload]
    }

    public func execute(jsonString: String) async throws -> Skill {
        let imported = try await executeBatch(content: jsonString, fileExtension: "json")
        guard let first = imported.first else {
            throw AppError.database("技能 JSON 未包含有效技能定义")
        }
        return first
    }

    public func executeBatch(content: String, fileExtension: String? = nil) async throws -> [Skill] {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AppError.validation("导入文件内容为空")
        }

        let ext = fileExtension?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ext == "md" || ext == "markdown" || (!trimmed.hasPrefix("{") && !trimmed.hasPrefix("[")) {
            let parsed = try parseMarkdownSkill(trimmed)
            let saved = try await saveSkillUseCase.execute(
                id: nil,
                name: parsed.name,
                description: parsed.description,
                systemPrompt: parsed.prompt
            )
            return [saved]
        }

        guard let data = trimmed.data(using: .utf8) else {
            throw AppError.database("无效的文本编码")
        }

        let decoder = JSONDecoder()
        let payloads: [ImportPayload]
        if let single = try? decoder.decode(ImportPayload.self, from: data) {
            payloads = [single]
        } else if let array = try? decoder.decode([ImportPayload].self, from: data) {
            payloads = array
        } else if let wrapper = try? decoder.decode(ImportBatchWrapper.self, from: data) {
            payloads = wrapper.skills
        } else {
            do {
                _ = try decoder.decode(ImportPayload.self, from: data)
                payloads = []
            } catch {
                throw AppError.database("技能 JSON 解析失败: \(error.localizedDescription)")
            }
        }

        guard !payloads.isEmpty else {
            throw AppError.validation("技能 JSON 中没有找到可导入的技能。")
        }

        var savedSkills: [Skill] = []
        savedSkills.reserveCapacity(payloads.count)
        for payload in payloads {
            let prompt = payload.resolvedPrompt
            guard !prompt.isEmpty else {
                throw AppError.validation("技能「\(payload.name)」缺少 systemPrompt 字段。")
            }
            let saved = try await saveSkillUseCase.execute(
                id: nil,
                name: payload.name,
                description: payload.description ?? "",
                systemPrompt: prompt
            )
            savedSkills.append(saved)
        }
        return savedSkills
    }

    private func parseMarkdownSkill(_ rawMarkdown: String) throws -> (name: String, description: String, prompt: String) {
        let normalized = rawMarkdown.replacingOccurrences(of: "\r\n", with: "\n")
        var name = ""
        var description = ""
        var body = normalized

        if normalized.hasPrefix("---\n"),
           let endRange = normalized.range(of: "\n---\n", range: normalized.index(normalized.startIndex, offsetBy: 4)..<normalized.endIndex) {
            let frontmatter = String(normalized[normalized.index(normalized.startIndex, offsetBy: 4)..<endRange.lowerBound])
            body = String(normalized[endRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

            for line in frontmatter.components(separatedBy: "\n") {
                let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2 else { continue }
                let key = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                var value = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                    value = String(value.dropFirst().dropLast())
                }
                if key == "name" && !value.isEmpty {
                    name = value
                } else if key == "description" && !value.isEmpty {
                    description = value
                }
            }
        }

        if name.isEmpty {
            for line in body.components(separatedBy: "\n") {
                var trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedLine.hasPrefix("#") {
                    while trimmedLine.hasPrefix("#") {
                        trimmedLine.removeFirst()
                    }
                    let heading = trimmedLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !heading.isEmpty {
                        name = heading
                        break
                    }
                }
            }
        }
        if name.isEmpty {
            name = "导入技能"
        }

        let finalPrompt = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalPrompt.isEmpty else {
            throw AppError.validation("Markdown 技能正文不能为空。")
        }
        return (name, description, finalPrompt)
    }
}

public struct ExportSkillsUseCase: Sendable {
    public init() {}

    private struct ExportSkillPayload: Encodable {
        let name: String
        let description: String
        let systemPrompt: String
    }

    public func execute(skills: [Skill]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let payload = skills.map {
            ExportSkillPayload(name: $0.name, description: $0.description, systemPrompt: $0.systemPrompt)
        }
        let data: Data
        if payload.count == 1, let single = payload.first {
            data = try encoder.encode(single)
        } else {
            data = try encoder.encode(payload)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw AppError.validation("无法编码技能 JSON。")
        }
        return text
    }
}
