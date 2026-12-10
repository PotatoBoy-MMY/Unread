# AGENTS.md

本文件约束后续Agent修改本仓库的方式。所有后续代码和文档修改都应先阅读本文件。

## 项目目标

本项目是一个 **本地优先的开源 macOS 原生论文阅读器客户端**，目标是保持“可运行、可测试、可增量扩展”的最小闭环，并持续完善项目阅读、LLM 对话、上下文构建、Skill、翻译和笔记能力。


## 应用名称规则

- 用户可见的应用显示名固定为“不读论文”，包括窗口标题、macOS 应用菜单、侧边栏品牌、启动错误标题、README 当前项目标题和当前介绍文案。
- 内部工程标识固定保留 `PaperReader`，包括 SwiftPM package name、executable name、target name、module name、源码目录名、测试目标/命令、Application Support 目录名、Keychain service、SQLite queue label、本地资源 scheme 和网络 User-Agent。
- 后续修改不得把内部 `PaperReader` 标识批量替换成“不读论文”，也不得把用户可见显示名退回 `PaperReader` 或旧显示名。
- 新增用户可见文案需要引用应用名称时，必须使用 `AppBranding.displayName` 或明确写“不读论文”；新增内部存储、协议、测试或构建标识时继续使用 `PaperReader`。

## 架构约束

- 必须维持分层结构：`Presentation / Application / Domain / Infrastructure`。
- `Presentation` 只负责 UI、用户交互和 ViewModel 状态编排。
- `Application` 只放 UseCase，不直接依赖 SQLite、PDFKit、FileManager 或具体网络 Provider。
- `Domain` 只放实体、值对象、Repository 协议、Service 协议、Provider 协议和领域规则。
- `Infrastructure` 负责 SQLite、文件系统、PDFKit 封装、Keychain、网络请求和具体 Provider。
- SwiftUI View 不允许直接访问 SQLite、FileManager、Keychain 或网络请求。
- 新增 LLM 服务商时，只新增 `LLMProvider` 实现，不修改聊天主流程的核心逻辑。
- 项目功能必须通过 `project_papers` 关系表引用已有 `paper_id`，不允许复制 PDF 文件。

## 开发方式

- 每次修改尽量保持小步、可编译、可测试。
- 不要为了“看起来完整”写大量不可运行伪代码。
- 遇到复杂功能，先补协议、实体、迁移、Mock 和最小 UI，再接真实实现。
- 不要大规模重写已经可运行的代码，除非明确是重构任务。
- 不要把业务逻辑堆进巨大 View 或巨大 ViewModel。
- 所有可恢复错误应能在 UI 或调用端返回基本错误信息，不要只 `print`。
- 所有异步任务要考虑取消、页面关闭和状态切换。

## UI 文案精简规则

- 界面中禁止添加冗余的说明性小文字（如解释控件用途的副标题、段落提示、滑块两侧说明或底部注释），控件应通过清晰的标题、图标、数值和实时状态自解释。
- 仅保留必要的操作错误、实时状态反馈与核心数据展示，不在卡片或表单中堆砌解释性文案。

## 用户手动协助规则

- 当任务主要卡在自动化代理难以稳定完成、但用户手动执行一两个明确步骤即可解决的小事项时，应及时把该小事项交给用户处理。
- 交给用户前必须说明卡点是什么、为什么由用户手动做更快、需要执行的具体命令或界面操作、成功后的可观察结果，以及用户完成后应把什么输出或截图发回。
- 不要把需要复杂判断、可能破坏数据、涉及 Secret 明文泄露、或会绕过安全审计的操作简单转交给用户；这类事项必须先解释风险并等待用户明确确认。
- 用户完成手动步骤后，Agent应继续接回任务，完成验证、记录和后续修复，不要把剩余流程也默认交给用户。

## 多智能体协作规则

- 本项目默认禁止使用多个子智能体或代理并行推进。
- 只有当用户在当前任务中明确说“可以开启多智能体”“允许使用子智能体/子代理/并行代理”或等价授权时，Codex 才能启动多智能体协作；历史对话、旧规则或任务复杂度本身不构成授权。
- 获得明确授权后，分配给子智能体的任务必须边界清晰，避免多个智能体同时修改同一文件或同一模块职责。
- 获得明确授权后，子智能体可以做代码实现、只读分析、测试验证和方案审查；最终合并、取舍和结果说明由主智能体负责。
- 多智能体协作不能绕过本文件的架构、测试、README 记录和仓库修改约束。
- 多智能体协作不能绕过运行环境的沙箱、网络、文件系统和用户审批规则。
- 本规则只限制子智能体/子代理；不限制普通工具并行读取文件或运行彼此独立的本地命令。

## 数据和文件规则

- SQLite schema 必须通过版本化 migration 增量演进，不要直接修改旧 migration 语义。
- 所有 ID 使用 UUID 字符串。
- 新增业务表默认包含 `created_at` 和 `updated_at`，附件等纯文件记录可只保留 `created_at`。
- 附件表保存 `relative_path`，不保存绝对路径。
- 文件路径拼接、复制、删除、读取必须经由 `FileStorageService` 或其实现。
- `.build/`、`.swiftpm/`、DerivedData、用户本地缓存和 `.DS_Store` 不应提交。

## 测试要求

- 每个阶段结束至少运行：
  - `swift build`
  - `swift test`
  - `swift run PaperReaderSmokeTests`
- 如果本机工具链缺少 XCTest/Swift Testing，必须保留可执行 smoke test 来覆盖核心逻辑。
- 新增功能应优先覆盖 UseCase、Repository、Provider、Validator 和纯业务对象。

## 本地端打包触发规则

- 后续常规构建、测试、修复、验证和阶段收尾过程中，不要自动把本地端打包成应用程序，除非用户明确要求

## README 增量记录要求

每次修改文件后，必须在 `README.md` 的“修改记录”中追加一条记录，写清楚：

- 日期或迭代名。
- 修改了哪些文件或目录。
- 每个修改点做了什么。
- 运行了哪些验证命令，以及结果。
- 如果没有运行验证，必须说明原因。

不得覆盖旧记录；只能追加新记录。

## 本地配置与 Secret 规则

- 所有 Provider 的 Base URL、模型名和 API Key 都由使用者在应用内「设置 → 本地 API 与模型」中配置，API Key 默认保存在本机应用数据目录的受限凭据文件（`Credentials/secrets.json`，`0600` 权限，避免未签名/开发构建触发 macOS 钥匙串反复弹窗），不写入 SQLite。
- 不得把 API Key、Provider Key、数据库密码、支付密钥、验证码、个人敏感信息或任何可直接滥用的 Secret 值写入源码、README、测试、示例配置或 Git 历史。
- 不得在代码中硬编码任何自建服务端地址、云端 Base URL 或 Provider 密钥作为默认值。
- 如果某项能力必须依赖外部服务，必须让使用者自己配置端点与凭据，并提供清晰的失败提示，而不是内置一个私有后端。
