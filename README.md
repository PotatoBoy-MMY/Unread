# 不读论文

**不读论文**是一款**本地优先（Local-First）的开源 macOS 原生论文阅读器**，将本地文献库、双引擎多标签 PDF 阅读器、划词与整篇保版面翻译、LaTeX 公式/块级笔记、本地混合 RAG 检索与本机直连 AI 对话工作台整合进同一个原生客户端。

- 对外显示名：`不读论文`
- 内部工程标识：`PaperReader`（SwiftPM Package / Target / Application Support / SQLite）
- 开源仓库：[PotatoBoy-MMY/Unread](https://github.com/PotatoBoy-MMY/Unread)

## 核心特性

- **本地论文库与元数据校准**：支持多选/拖拽/URL/DOI/arXiv 导入与 SHA-256 去重；自动补全 CrossRef / OpenAlex / arXiv 元数据；支持 FTS5 全文检索、文件夹整理、BibTeX / APA / GB/T 7714 引用导出及 Obsidian Markdown 导出。
- **双引擎沉浸式 PDF 阅读器**：同时支持原生 PDFKit 与深色适配 PDF.js 渲染、多标签与左右分屏对照阅读、高亮/批注/书签、页内查找（`⌘F`）、交叉引用题注浮层预览与全屏沉浸模式。
- **划词与整篇保版面翻译**：支持谷歌、微软（国内免密钥或自配 Azure 密钥）与本地 LLM 划词翻译；支持内嵌 BabelDOC（PDFMathTranslate-next 内核）生成保留公式与双栏排版的「双语对照」与「纯译文」PDF，并支持自定义术语表与 Vision OCR 兜底（详见 [docs/pdf-translation-engine.md](docs/pdf-translation-engine.md)）。
- **多模型 AI 对话与混合 RAG**：在应用内直连用户自己配置的 OpenAI、Anthropic、DeepSeek、Gemini、Qwen、GLM、Kimi、MiMo、MiniMax 或 Ollama / LM Studio 等本地兼容接口；支持框选截图提问、思考链分离渲染、LaTeX 公式渲染、Prompt Skill 精读笔记生成、本地 MCP 工具链与项目跨论文对话。
- **应用内自动更新**：自动检查 GitHub Releases 最新正式版本；仅当云端存在更高版本时，在侧边栏底部显示「下载更新」胶囊按钮，支持应用内下载 `.dmg`、SHA-256 与签名校验并提示一键重启替换。

## 下载与安装

### 方式一：下载 GitHub Releases `.dmg`（推荐）

1. 前往 [Releases 页面](https://github.com/PotatoBoy-MMY/Unread/releases) 下载最新 `PaperReader-macos-<version>-<arch>.dmg`。
2. 打开 `.dmg`，将 **不读论文.app** 拖入 **Applications** 目录即可使用。
3. 当后续 GitHub Releases 发布新版本时，侧边栏底部外观切换按钮旁会自动出现「**下载更新**」胶囊按钮，点击即可自动下载、校验并重启更新；也可通过菜单栏「**不读论文 → 检查更新…**」手动触发。

### 方式二：从源码运行与测试

环境要求：macOS 13.0+、Swift 6.0+（Command Line Tools 或 Xcode）。

```bash
# 运行客户端
swift run PaperReader

# 编译检查
swift build

# 运行单元测试（需完整 Xcode）与独立冒烟测试
swift test
swift run PaperReaderSmokeTests
```

打包说明与 GitHub Actions 自动发版流程见 [Distribution/macOS.md](Distribution/macOS.md)。

## 本地 API 与凭据安全

所有 AI 能力均由使用者在本机「设置 → 本地 API 与模型」中配置，客户端直连对应服务商，不依赖任何自建云端服务端：

- **模型档案与阅读数据**：保存在本机 SQLite（`~/Library/Application Support/PaperReader/paperreader.sqlite`）。
- **API 密钥**：保存在本机受限凭据文件（`~/Library/Application Support/PaperReader/Credentials/secrets.json`，目录权限 `0700`、文件权限 `0600`），不写入 SQLite，也不会进入源码或 Git 仓库。

## 项目结构

```text
├── Package.swift                             # Swift Package 工程定义
├── Sources/
│   ├── PaperReader/                          # macOS SwiftUI 应用入口与菜单栏
│   ├── PaperReaderCore/
│   │   ├── Domain/                           # 实体、值对象、协议与领域规则
│   │   ├── Application/                      # UseCase 业务编排
│   │   ├── Infrastructure/                   # SQLite、文件存储、PDF、LLM、翻译、MCP、自动更新
│   │   ├── Presentation/                     # SwiftUI / AppKit 视图与 ViewModel
│   │   └── Resources/                        # PDF.js、块编辑器、BabelDOC 适配脚本
│   └── PaperReaderSmokeTests/                # 端到端冒烟测试可执行目标
├── Tests/PaperReaderCoreTests/               # XCTest 单元测试套件
├── ChromeExtension/PaperReaderConnector/     # 可选：Chrome 论文抓取扩展
├── scripts/package_macos_app.sh              # macOS .app / .dmg 打包脚本
├── Distribution/macOS.md                     # 发布与公证说明
├── docs/pdf-translation-engine.md            # 全文翻译引擎架构说明
└── .github/workflows/                        # CI 构建验证与 Tag 自动 Release 工作流
```

核心依赖方向保持：`Presentation -> Application -> Domain <- Infrastructure`。

## 自动发版流程

推送语义化版本标签（例如 `git tag v0.2.0 && git push origin v0.2.0`）将触发 `.github/workflows/release.yml`：自动执行冒烟测试门禁、编译并打包签名 `.dmg`、验证包内版本与可执行文件、生成 `SHA256SUMS.txt` 并发布至 GitHub Releases。

## 修改记录

### 2026-12-10：开源代码库整理、GitHub Actions 发版与客户端无感自动更新

修改的目录与文件：

- 自动更新模块：新增 `Sources/PaperReaderCore/Domain/Entities/AppUpdate.swift`、`Domain/Services/AppUpdateService.swift`、`Application/UpdateUseCases/AppUpdateUseCases.swift`、`Infrastructure/Update/GitHubReleaseUpdateService.swift`、`Infrastructure/Update/MacOSAppUpdateInstallService.swift` 与 `Presentation/Shell/AppUpdateViewModel.swift`。
- 入口与侧边栏集成：更新 `Sources/PaperReaderCore/AppBranding.swift`、`AppContainer.swift`、`Presentation/Shell/AppCommands.swift`、`Presentation/Reader/ReaderImmersiveModePolicy.swift`、`Sources/PaperReader/PaperReaderApp.swift` 与 `Presentation/Shell/RootView.swift`；在侧边栏底部外观按钮旁新增仅在云端存在新版本时显示的「下载更新」胶囊按钮，并在应用菜单新增「检查更新…」。
- 打包与自动化流水线：修复 `scripts/package_macos_app.sh` 中 `.dmg` 根目录封装与 `Applications` 快捷方式、移除废弃语音 SDK 残留；更新 `Distribution/macOS.md`；新增 `.github/workflows/ci.yml` 与 `.github/workflows/release.yml`。
- 开源仓库整理：清理过时过程文档、旧归档与本地工具缓存目录；强化 `.gitignore`；精简重写 `README.md`。
- 测试补充：新增 `Tests/PaperReaderCoreTests/AppUpdateTests.swift`、同步 `Tests/PaperReaderCoreTests/ReaderImmersiveModeTests.swift`，并在 `Sources/PaperReaderSmokeTests/main.swift` 增加自动更新冒烟测试；顺手修复了既有 `main.swift` 的 `SmokeError` 标识符笔误及无头环境下 `NSApplication.shared` 未初始化导致右键菜单冒烟测试静默失败的问题。

验证命令和结果：

```bash
swift build                       # 通过（Build complete!）
swift test                        # 编译通过（本机仅 Command Line Tools，无 XCTest 模块，执行 0 用例）
swift run PaperReaderSmokeTests   # 全量通过：PaperReader smoke tests passed.（含自动更新检查、校验与界面状态冒烟检查；PAPERREADER_MICROSOFT_LIVE 与 PAPERREADER_ENGINE_E2E 默认跳过）
bash -n scripts/package_macos_app.sh  # 打包脚本语法校验通过
```

### 2026-12-10（沉浸模式右键退出）：沉浸式阅读模式右键菜单支持退出沉浸模式

#### 改动内容

- 新增 `Sources/PaperReaderCore/Presentation/Reader/ReaderImmersiveContextMenu.swift`：新增 `@MainActor` 的 `ReaderImmersiveContextMenuController`（`NSObject` + `NSMenuItemValidation`），在 `isImmersiveMode == true` 时于右键上下文菜单索引 `0` 幂等注入「退出沉浸模式」菜单项（已有菜单项时在索引 `1` 插入分隔线），独立校验菜单项可用性并在点击后触发退出回调；非沉浸模式保持原菜单不变。
- 修改 `Sources/PaperReaderCore/Presentation/Reader/PDFReaderRepresentable.swift`：增加 `onExitImmersiveMode` 回调并在 `KeyboardWheelPDFView` 中重写 `menu(for:)` 注入退出项、在 `setImmersiveMode(_:)` 中同步状态、在 `dismantleNSView` 清理回调，并在 `mouseDown(with:)` 与本地 `.leftMouseDown` 监听器中放行 Control+左键，保证空白区域也能正常触发上下文菜单。
- 修改 `Sources/PaperReaderCore/Presentation/Reader/DarkPDFJSReaderRepresentable.swift` 与 `Sources/PaperReaderCore/Resources/pdfjs/viewer.js`：新增 `PaperReaderPDFJSWebView` 子类重写 `willOpenMenu(_:with:)` 注入退出项，在 `makeNSView` / `updateNSView` / `dismantleNSView` 中同步与清理 `isImmersiveMode` 及 `onExitImmersiveMode`；并在 `viewer.js` 滚动条与阅读容器的 `pointerdown` 处理中跳过 `event.ctrlKey`，避免阻断 Control+左键上下文菜单。
- 修改 `Sources/PaperReaderCore/Presentation/Reader/ReaderView.swift` 与 `Sources/PaperReaderCore/Presentation/Reader/ReaderImmersiveModePolicy.swift`：在 `pdfContent` 中将 `viewModel.exitImmersiveMode()` 传入两条渲染路径的 `onExitImmersiveMode` 回调，并更新 `ReaderImmersiveModePolicy` 注释说明。
- 修改 `Tests/PaperReaderCoreTests/ReaderImmersiveModeTests.swift` 与 `Sources/PaperReaderSmokeTests/main.swift`：补充 `testImmersiveContextMenuControllerInjectsAndExecutesExitItemOnlyInImmersiveMode`、`testPaperReaderPDFJSWebViewWillOpenMenuInjectsExitItemInImmersiveMode` 与 `PAPERREADER_SMOKE_ONLY=immersive-menu`（并接入全量冒烟测试序列）。

#### 已知问题与阻塞说明

- **外部并发编译阻塞**：同工作区并发自动更新改动中的 `Sources/PaperReaderCore/Infrastructure/Update/MacOSAppUpdateInstallService.swift` 第 644 行存在未修复的编译错误（`generic parameter 'T' could not be inferred`），导致后续全量 `swift build`、`swift test` 与 `PaperReaderSmokeTests` 无法完成链接与运行（早先 `task-108` 构建中 `PDFReaderRepresentable.swift`、`DarkPDFJSReaderRepresentable.swift`、`ReaderView.swift` 已通过前端编译；随后 `ReaderImmersiveContextMenu.swift` 将 `validateMenuItem` 非退出 action 分支调整为返回 `false` 尚未重新编译）。
- **测试工具链与交互边界**：本机无完整 Xcode（`swift test` 仅可编译链接而无 XCTest 运行时），且当前未启动桌面 GUI 进行鼠标右键点击目视验证；遵循 `AGENTS.md` 未运行 `scripts/package_macos_app.sh`。

#### 验证命令和结果

```bash
CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift build --disable-sandbox --cache-path .build/spm-cache --config-path .build/spm-config --security-path .build/spm-security
# 失败（exit code 1）：受同工作区并发自动更新任务中 MacOSAppUpdateInstallService.swift:644 编译错误（generic parameter 'T' could not be inferred）以及并发修改 ReaderImmersiveModePolicy.swift 阻塞；未能完成链接，swift test 与 PaperReaderSmokeTests 亦因此未运行。

git diff --check -- Sources/PaperReaderCore/Presentation/Reader/PDFReaderRepresentable.swift Sources/PaperReaderCore/Presentation/Reader/DarkPDFJSReaderRepresentable.swift Sources/PaperReaderCore/Presentation/Reader/ReaderView.swift Sources/PaperReaderCore/Presentation/Reader/ReaderImmersiveModePolicy.swift Sources/PaperReaderCore/Resources/pdfjs/viewer.js Tests/PaperReaderCoreTests/ReaderImmersiveModeTests.swift Sources/PaperReaderSmokeTests/main.swift
# 通过（exit code 0，无输出）
```

### 2026-12-10（Swift 6.0 CI 兼容性修复）：移除 `BlockEditorRepresentable` 的 `nonisolated deinit`

修改的文件：

- `Sources/PaperReaderCore/Presentation/Common/BlockEditor/BlockEditorRepresentable.swift`：将 `Coordinator.webView` 标记为 `nonisolated(unsafe) weak var webView: WKWebView?`，并将 `nonisolated deinit` 改为标准 `deinit`，兼容 GitHub Actions `macos-15` 默认 Swift 6.0 工具链（避免 `IsolatedDeinit` 实验特性报错），同时保留 Swift 6.2 下严格并发检查通过。

验证命令和结果：

```bash
swift build                             # 通过（Build complete! (42.13s)）
swift test                              # 编译通过（Build complete! (5.32s)，本机仅 Command Line Tools，无 XCTest 运行时）
swift run --skip-build PaperReaderSmokeTests  # 全量通过：PaperReader smoke tests passed.（跳过默认未启用的在线测试 PAPERREADER_MICROSOFT_LIVE 与 PAPERREADER_ENGINE_E2E）
```

### 2026-12-10（XCTest 全量修复）：修复 14 个单元测试文件的 Swift 6 严格并发与接口漂移报错

修改的文件：

- `Tests/PaperReaderCoreTests/AnthropicLLMProviderTests.swift`、`DeepSeekLLMProviderTests.swift`、`GeminiLLMProviderTests.swift`、`OpenAICompatibleLLMProviderTests.swift`、`QwenGLMLLMProviderTests.swift`：将 `LLMRequest` 构造中的过时参数 `thinkingEnabled: true` 更新为 `thinkingMode: .enabled`。
- `Tests/PaperReaderCoreTests/ModelProfileUseCaseTests.swift`：调整 `SaveModelProfileUseCase.execute` 实参顺序，使 `allowsThinking` / `isEnabledInChat` 位于 `temperature` / `maxTokens` 之前。
- `Tests/PaperReaderCoreTests/AppUpdateTests.swift`、`ChatMemoryUseCaseTests.swift`、`PaperRecognitionTests.swift`、`RepositoryTests.swift`、`V02FeatureTests.swift`：将处于 `XCTAssert*` / `XCTUnwrap` 自动闭包中的 `try await` 表达式提前绑定为局部变量；改写 `ChatMemoryUseCaseTests` 中导致类型检查超时的长 `flatMap` 为显式循环；修正 `RepositoryTests` 中 `ResearchProject.mainPaperID` 为非空论文 ID；修正 `V02FeatureTests` 中 `EnsurePaperRAGIndexUseCase.execute` 返回数组后的 `.first?.modelVersion` 取值、可选 `score` 解包，以及 `async` 方法中的 `NSLock` 改用 `lock.withLock { ... }`。
- `Tests/PaperReaderCoreTests/ProjectFeatureTests.swift`、`V02FeatureTests.swift`：改为 `@testable import PaperReaderCore`，使测试可访问 `SQLiteValue.intValue` / `stringValue`。
- `Tests/PaperReaderCoreTests/ReaderFullTextTranslationStateTests.swift`、`ReaderImmersiveModeTests.swift`：同步 `StubLayoutExtractionService` 至现行 `PDFTranslationPageLayout` / `PDFLayoutBlock` / `PDFLayoutRect` 字段，以及 `ContextReference.quote` 属性。

验证命令和结果：

```bash
swiftc -typecheck -swift-version 6 ... Tests/PaperReaderCoreTests/*.swift  # 临时 /tmp XCTest 桩合并类型检查：37/37 文件 0 错误（已清理临时桩）
swift build                                                                # 通过（Build complete! (1.25s)）
swift test                                                                 # 编译通过（Build complete! (10.84s)，本机仅 Command Line Tools，无 XCTest 运行时）
swift run --skip-build PaperReaderSmokeTests                             # 全量通过：PaperReader smoke tests passed.（默认跳过在线测试 PAPERREADER_MICROSOFT_LIVE 与 PAPERREADER_ENGINE_E2E）
```

### 2026-12-10（更换品牌 Logo）：应用图标与侧边栏品牌标志全面替换为新版橙底「不读论文」Logo

修改的文件：

- `Sources/PaperReaderCore/Resources/branding/AppIcon.png` & `Package.swift`：导入 1024×1024 透明圆角橙底白字「不读论文」图标资源，并在 `PaperReaderCore` 的 `resources` 中注册 `.copy("Resources/branding")`。
- `Sources/PaperReaderCore/Presentation/Common/AppBrandIcon.swift`：新增主线程缓存的资源加载与 macOS HIG 安全边距（`824 / 1024` 居中留白 + 轻投影）Dock 图标渲染工具。
- `Sources/PaperReaderCore/Presentation/Shell/RootView.swift` & `Sources/PaperReader/PaperReaderApp.swift`：更新侧边栏展开/折叠态 `brandMark` 优先显示新版 PNG Logo；在非 `.app` 运行态启动时通过 `NSApp.applicationIconImage` 设置 Dock 与关于面板图标。
- `scripts/package_macos_app.sh`：更新 `generate_icon()` 从 `Sources/PaperReaderCore/Resources/branding/AppIcon.png` 按 macOS HIG 比例生成全部 10 档 `AppIcon.iconset` 并合成 `AppIcon.icns`（继续支持 `APP_ICON_PATH` 与 `APP_ICON_PNG_PATH` 覆盖）。
- `Tests/PaperReaderCoreTests/AppUpdateTests.swift` & `Sources/PaperReaderSmokeTests/main.swift`：补充 `AppBrandIcon` 原图加载与 Dock 256×256 位图生成测试用例。

验证命令和结果：

```bash
bash -n scripts/package_macos_app.sh                                     # 通过
swift build                                                                # 通过（Build complete! (57.27s)）
swift test                                                                 # 编译通过（Build complete! (1.07s)，本机仅 Command Line Tools，无 XCTest 运行时）
swiftc -typecheck -swift-version 6 ... Tests/PaperReaderCoreTests/*.swift  # 临时 /tmp XCTest 桩合并类型检查：37/37 文件 0 错误（已清理临时桩）
swift run --skip-build PaperReaderSmokeTests                             # 全量通过：PaperReader smoke tests passed.（含品牌 Logo 资源加载与 Dock 图标生成检查；默认跳过在线测试）
```

### 2026-12-10（XCTest SIL 编译修复）：补齐 `ModelProfileUseCaseTests` 缺失的 `return`

修改的文件：

- `Tests/PaperReaderCoreTests/ModelProfileUseCaseTests.swift`：第 295 行多语句方法 `readSecret(service:account:)` 补充显式 `return`，消除 Swift 6.0 CI 下 `missing return in instance method expected to return 'String?'` 编译报错（并通过 `swiftc -c` 目标码级编译确认全部 37 个 XCTest 文件 0 报错）。

验证命令和结果：

```bash
swiftc -c -swift-version 6 ... ModelProfileUseCaseTests.swift               # 临时 /tmp XCTest 桩目标码级编译通过（37/37 文件全部 0 错误）
swift build                                                                # 通过（Build complete! (7.71s)）
swift test                                                                 # 编译通过（Build complete! (13.86s)，本机仅 Command Line Tools，无 XCTest 运行时）
swift run --skip-build PaperReaderSmokeTests                             # 全量通过：PaperReader smoke tests passed.（默认跳过在线测试）
```

### 2026-12-11（全量 XCTest 修复）：修复 6 处核心缺陷并同步 10 个 XCTest 测试集

修改的文件：

- `Sources/PaperReaderCore/Infrastructure/FileStorage/SafeStoragePathResolver.swift`：新增 `resolvingSymlinksIncludingNonexistentTail(for:)`，通过 `lstat` 与祖先逐级解析软链接（含尚不存在的叶路径与悬空链接防环保护），阻止经由软链接目录向存储目录外逃逸，并补充文件头注释。
- `Sources/PaperReaderCore/Infrastructure/Translation/DocumentTranslationEngines.swift`：修复 `LooseBatchTranslationItem.init(from:)` 在字符串 `id` 解码后继续尝试 `Int` 解码导致抛错并被上层 `try?` 吞没的问题（同时在 `firstString` 使用 `try?` 安全回退）。
- `Sources/PaperReaderCore/Infrastructure/Translation/TranslationTextNormalizer.swift`：在 `shouldKeepSpace(between:and:)` 中为 ASCII 运算符（`&+-*/=<>|^~`）前侧保留必要的 ASCII 空格，修复 `C & D` 与 `d_SR(G, G) = 0` 等公式空格被误删的问题。
- `Sources/PaperReaderCore/Application/PaperUseCases/PaperSectionParser.swift`：收紧 `chineseHeading(from:chunk:)` 长度上限（`<= 60`）、句末标点排除及分隔符要求，避免中文长正文句（如 `"第四章讲..."`）被误判为章节标题，并补充文件头注释。
- `Sources/PaperReaderCore/Infrastructure/Database/SQLitePaperTextIndexRepository.swift`：在 `searchChunks` 中对包含 CJK 的查询优先走 `searchWithInMemoryScore`，避免 SQLite FTS5 `unicode61` 因整句分词无法子串匹配中文而被双语同义词直接短路。
- `Sources/PaperReaderCore/Application/PaperUseCases/PaperTextIndexUseCases.swift`：`PaperTextChunker.chunkEnd` 优先在 `"\n\n"` 段落边界断开避免孤立切分章节标题；`RetrievePaperTextChunksUseCase` 将纯邻域扩展分块从 RRF 排名中隔离并按种子分块 `0.55` 倍衰减得分，同时校准 `lexicalBoost` 弱偏置至 RRF 量纲，避免主 PDF 后排块或非命中邻域挤掉直接命中来源。
- `Tests/PaperReaderCoreTests/OpenAICompatibleLLMProviderTests.swift`：改用 `openAIRequestBodyData(from:)` 读取 `httpBodyStream` 请求体。
- `Tests/PaperReaderCoreTests/DeepSeekLLMProviderTests.swift` & `Tests/PaperReaderCoreTests/QwenGLMLLMProviderTests.swift`：更新流式断言以包含 `.reasoningDelta("hidden")` 与 `reasoningContent`。
- `Tests/PaperReaderCoreTests/TranslationTests.swift`：对齐 `OpenAILLMProvider` 当前使用的 OpenAI Responses API（`/v1/responses`）请求体与响应 JSON 契约。
- `Tests/PaperReaderCoreTests/RepositoryTests.swift`：兼容 `DateCoding` 秒级 ISO8601 精度对时间戳断言的影响。
- `Tests/PaperReaderCoreTests/ReaderViewModelProgressTests.swift`：同步 `.readingContext` 进度文案为 `"正在构建论文知识库"` 并补充文件头注释。
- `Tests/PaperReaderCoreTests/ReaderFullTextTranslationStateTests.swift`：Stub 翻译引擎异常类型更新为 `AppError.llm(...)`，匹配首批配置/模型错误立即失败策略。
- `Tests/PaperReaderCoreTests/ReaderImmersiveModeTests.swift`：对齐幂等进入沉浸模式保留已有非进入提示、退出沉浸模式仅清理进入提示的行为。
- `Tests/PaperReaderCoreTests/ContextEvaluationTests.swift`：调整第 0 页测试文本长度使第 0–4 页分块边界一对一稳定，并补充文件头注释。
- `Tests/PaperReaderCoreTests/V02FeatureTests.swift`：升级迁移断言至 V1–V24 并校验新增表；对齐 `DefaultTextExtractionService` 1,024 字节下限与 `PaperTextChunker` 200 字分块下限；在 `testContextBuilderIncludesMemorySummariesWithoutRepeatingSummarizedHistory` 中预置 `chat_sessions` 与 `attachments` 行满足外键约束。

验证命令和结果：

```bash
swift build                                                                # 通过（Build complete! (0.50s)）
swift test                                                                 # 编译通过（Build complete! (1.30s)，本机仅 Command Line Tools，无 XCTest 运行时）
python3 /tmp/pr-xctest runner (37 classes, 264 methods)                    # 本地临时 XCTest 桩全量执行通过：passed=263, skipped=1, failed=0, total=264
swift run --skip-build PaperReaderSmokeTests                             # 全量通过：PaperReader smoke tests passed.（默认跳过在线测试 PAPERREADER_MICROSOFT_LIVE 与 PAPERREADER_ENGINE_E2E）
```

### 2026-12-11（发布 v0.1.1）：版本号升级至 `0.1.1` 并触发 GitHub Release 发版

修改的文件：

- `Sources/PaperReaderCore/AppBranding.swift`：将 `fallbackVersion` 由 `"0.1.0"` 更新为 `"0.1.1"`。
- `scripts/package_macos_app.sh`：将默认打包版本号 `VERSION` 由 `"0.1.0"` 更新为 `"0.1.1"`。

验证命令和结果：

```bash
bash -n scripts/package_macos_app.sh                                     # 通过
swift build                                                                # 通过（Build complete! (15.52s)）
swift test                                                                 # 编译通过（Build complete! (2.08s)，本机仅 Command Line Tools，无 XCTest 运行时）
swift run --skip-build PaperReaderSmokeTests                             # 全量通过：PaperReader smoke tests passed.（默认跳过在线测试 PAPERREADER_MICROSOFT_LIVE 与 PAPERREADER_ENGINE_E2E）
```

### 2026-12-11（发版流水线加固）：为 DMG 制作与挂载增加退避重试，修复 macOS Runner 偶发资源锁冲突

修改的文件：

- `.github/workflows/release.yml`：在 `Verify packaged DMG contents` 步骤 `hdiutil attach` 前增加 2 秒静默等待并加入最多 5 次的退避重试循环（每次失败先清理 `detach -force` 再等待递增时长）。
- `scripts/package_macos_app.sh`：为 `hdiutil create` 增加最多 5 次的退避重试循环，降低 `macos-15` Runner 偶发 `Resource temporarily unavailable` 概率。
- `Sources/PaperReaderCore/Infrastructure/Update/MacOSAppUpdateInstallService.swift`：抽取 `attachDMG(at:mountPoint:)` 方法，为客户端自动更新挂载 `.dmg` 增加最多 4 次异步退避重试与取消检查。

验证命令和结果：

```bash
bash -n scripts/package_macos_app.sh                                     # 通过
swift build                                                                # 通过（Build complete! (12.39s)）
swift test                                                                 # 编译通过（Build complete! (1.84s)，本机仅 Command Line Tools，无 XCTest 运行时）
swift run --skip-build PaperReaderSmokeTests                             # 全量通过：PaperReader smoke tests passed.（默认跳过在线测试 PAPERREADER_MICROSOFT_LIVE 与 PAPERREADER_ENGINE_E2E）
```

### 2026-12-11（项目功能缺陷修复与闭环完善）：加固数据一致性、消除重建索引重复抽取、补齐项目与文库/阅读器联动

修改的文件：

- `Sources/PaperReaderCore/Domain/Services/ProjectNoteStorage.swift`：新增 `validatePath(relativePath:)` 协议方法（附向后兼容默认空实现）。
- `Sources/PaperReaderCore/Infrastructure/FileStorage/LocalProjectNoteStorage.swift`：通过 `pathResolver.resolve(relativePath:)` 实现删除前路径校验，并在删除笔记文件后向上清理 `Library/projects/` 内的空目录。
- `Sources/PaperReaderCore/Infrastructure/Database/SQLiteProjectRepository.swift`：`update(_:)` 兼容空 `mainPaperID` 绑定为 `NULL`；`delete(id:)` 在事务内删除 `project` 作用域会话并将非 `project` 会话的 `project_id` 置空；新增事务辅助方法 `createWithMainPaper(_:)` 与 `replacePaperRolesAndOrder(projectID:orderedEntries:updatedMainPaperID:)`；`removePaper(projectID:paperID:)` 同步清理对应的 `project_source_preferences`。
- `Sources/PaperReaderCore/Infrastructure/Database/SQLiteProjectSourcePreferenceRepository.swift`：查询偏好时通过 `INNER JOIN project_papers` 过滤已移除论文的遗留孤儿排除记录。
- `Sources/PaperReaderCore/Application/ProjectUseCases/ProjectUseCases.swift`：项目创建、设为主论文、重排（禁止将主论文移出首位）与移除论文均改为原子事务更新（通用仓储保留创建失败回滚）；`SetProjectMainPaperUseCase` 拒绝空白 ID；`DeleteProjectUseCase` 改为先校验笔记路径、再删库、最后删文件；`LoadProjectNoteUseCase` 仅在文件缺失时返回空串，其余读取/路径错误直接抛出；`BuildProjectContextUseCase` 在 `maxRelatedPapers` 受限时固定保留主论文并与有效成员求排除交集；`ResolveReaderProjectContextUseCase` 缺失指定项目时抛出 `AppError.notFound`，存在时返回指定项目置顶并附带其余所属项目。
- `Sources/PaperReaderCore/Application/PaperUseCases/PaperTextIndexUseCases.swift`：为 `EnsurePaperRAGIndexUseCase.execute` 增加默认参数 `rebuildTextIndex: Bool = true`，`RebuildPaperTextIndexUseCase` 调用时传入 `false`，避免重建索引重复执行完整 PDF 文本抽取。
- `Sources/PaperReaderCore/Presentation/Shell/AppCommands.swift`：新增 `.paperReaderProjectsDidChange` 通知用于跨视图同步项目变更。
- `Sources/PaperReaderCore/Presentation/Common/BlockEditor/BlockEditorController.swift`：新增 `getContentIfReady()`，避免将用户清空后的空字符串笔记误回退为旧内容。
- `Sources/PaperReaderCore/Presentation/Projects/ProjectsViewModel.swift`、`Sources/PaperReaderCore/Presentation/Projects/ProjectsView.swift`：补充项目论文数与主论文标题展示、项目搜索筛选、`load()` 请求令牌防竞态、创建/编辑防重复提交、空论文库禁用选择并隐藏新建入口，以及 `.paperReaderProjectsDidChange` 广播与订阅。
- `Sources/PaperReaderCore/Presentation/Projects/ProjectDetailViewModel.swift`、`Sources/PaperReaderCore/Presentation/Projects/ProjectDetailView.swift`：固定不可变 `projectID`；补齐详情页编辑项目与删除项目确认流程；新增可拖拽调宽的项目对话抽屉（持久化宽度并响应切换对话面板快捷键）；修复主论文排序边界判断、添加论文弹窗并发竞态/防重复提交/状态重置、多字段搜索与全选切换；改进索引预热并发令牌、完成提示、不可索引/无附件来源徽章展示与错误上报；完善笔记未保存/保存成功/失败状态同步及聊天内容写入实时笔记；修复项目对话取消流式占位、创建新会话并发互斥、切会话配置同步、重命名去除首尾空白与错误提示。
- `Sources/PaperReaderCore/Presentation/Reader/ReaderViewModel.swift`、`Sources/PaperReaderCore/Presentation/Reader/ReaderView.swift`：当 `initialProjectID` 已被删除时降级为无指定项目继续打开 PDF；监听 `projectID`、标签激活与 `.paperReaderProjectsDidChange` 实时刷新或清空已失效的项目上下文。
- `Sources/PaperReaderCore/Presentation/Library/LibraryViewModel.swift`、`Sources/PaperReaderCore/Presentation/Library/LibraryView.swift`、`Sources/PaperReaderCore/Presentation/Library/PaperInspectorView.swift`：论文列表右键菜单新增「添加到项目」（含重复加入提示），右侧信息栏新增「所属项目」标签展示、点击直达项目与「+ 加入」菜单，删除论文后同步广播项目变更。
- `Sources/PaperReaderCore/Presentation/Shell/RootView.swift`：注入新增项目用例依赖，允许项目详情页响应对话面板快捷键，展开/收起侧边栏在项目详情页保持高亮，为 `ProjectDetailView` 绑定 `.id(projectID)`，并在删除项目后清理已打开阅读标签的 `projectID` 且退出当前详情页。
- `Tests/PaperReaderCoreTests/ProjectFeatureTests.swift`、`Sources/PaperReaderSmokeTests/main.swift`：补充项目原子创建、主论文排序保护、移除论文清理排除偏好、孤儿偏好过滤、上下文主论文置顶、跨项目上下文解析、索引单次抽取重建、删除路径校验与会话/空目录清理，以及 `ProjectsViewModel`、`ProjectDetailViewModel`、`LibraryViewModel` 回归测试（含 `PAPERREADER_SMOKE_ONLY=project-fixes`）。

验证命令和结果：

```bash
swift build --disable-sandbox --disable-index-store ...                    # 通过（Build complete! (20.47s)）
swift test --disable-sandbox --disable-index-store ...                     # 编译通过（Build complete! (3.60s)，本机仅 Command Line Tools，无 XCTest 运行时）
PAPERREADER_SMOKE_ONLY=project-fixes .build/debug/PaperReaderSmokeTests    # 通过：PaperReader project-fixes smoke test passed.
.build/debug/PaperReaderSmokeTests                                         # 受当前执行沙箱限制，访问 ~/Library/Application Support/PaperReader 报 NSCocoaErrorDomain Code=512
CFFIXED_USER_HOME=/tmp/pr-smoke-home HOME=/tmp/pr-smoke-home .build/debug/PaperReaderSmokeTests
# 已通过前置全部用例至 testWave6ProjectChatTranslationMCPAndConnector()，在 testFullAuditBugFixRegressions() 第 3906 行因工作区既有未提交改动 MiniMaxLLMProvider.swift 的无关断言失败中断（未改动该文件）
```

### 2026-12-11（MiniMax 流式去重修复）：修复重复增量分片被误判为累积快照并跑通全量冒烟测试

修改的文件：

- `Sources/PaperReaderCore/Infrastructure/LLM/MiniMaxLLMProvider.swift`：`MiniMaxStreamState` 新增 `contentChunkCount` 与 `usesCumulativeSnapshots`，并将 `choice.finishReason != nil` 传入 `appendProviderContent(_:isTerminalChunk:)`；仅在已确认处于累积快照流，或终止分片（`finish_reason != nil`）且已累计超过 1 个分片时才忽略与当前 `content` 等长的重复内容，避免首字连续重复增量（如 `"*"` + `"*"`）被吞掉。

验证命令和结果：

```bash
swift build --disable-sandbox --disable-index-store ...                    # 通过（Build complete! (6.30s)）
swift test --disable-sandbox --disable-index-store ...                     # 编译通过（Build complete! (2.27s)，本机仅 Command Line Tools，无 XCTest 运行时）
CFFIXED_USER_HOME=/tmp/pr-smoke-home HOME=/tmp/pr-smoke-home .build/debug/PaperReaderSmokeTests
# 全量通过：PaperReader smoke tests passed.（默认跳过在线测试 PAPERREADER_MICROSOFT_LIVE 与 PAPERREADER_ENGINE_E2E）
```

### 2026-12-11（更新最新品牌 Logo）：替换为深灰圆角矩形「不读论文」图标并补充透明角与尺寸校验

修改的文件：

- `Sources/PaperReaderCore/Resources/branding/AppIcon.png`：将用户上传的新版 1024×1024 深灰圆角矩形「不读论文」JPEG 图像按既有超椭圆圆角轮廓与抗锯齿边缘执行去黑边（un-premultiply）及角落杂点清理，生成 sRGB 1024×1024 RGBA 透明圆角 PNG，覆盖项目唯一品牌 Logo 与应用图标源资源（侧边栏 `RootView.brandMark`、开发态 Dock 图标 `AppBrandIcon.loadDockNSImage()` 与发版脚本 `scripts/package_macos_app.sh` 共用）。
- `Sources/PaperReaderSmokeTests/main.swift`：在 `testAppBrandIconResourceLoading()` 中补充 `AppIcon.png` 的 `1024×1024` 位图尺寸、`hasAlpha`、四角透明（`(0, 0)`、`(1023, 0)`、`(0, 1023)`、`(1023, 1023)` `alpha == 0`）与中心不透明（`(512, 512)` `alpha > 0.99`）断言。
- `Tests/PaperReaderCoreTests/AppUpdateTests.swift`：在 `testAppBrandIconLoadsSourceAndDockImages()` 中同步补充上述 `1024×1024`、`hasAlpha`、四角透明与中心不透明断言。

已知限制与未执行项：

- 本机仅安装 Command Line Tools，缺少 XCTest 运行时，`swift test` 仅可验证编译链接通过而未执行 `AppUpdateTests` 用例；对应 `AppBrandIcon` 校验逻辑已由 `PaperReaderSmokeTests` 实际执行覆盖。
- 遵循 `AGENTS.md` 本地端打包规则，未执行 `scripts/package_macos_app.sh` 打包 `.app`/`.dmg`；且受当前执行沙箱限制，直接运行 `swift build` / `PaperReaderSmokeTests` 会因模块缓存及写入 `~/Library/Application Support/PaperReader` 权限被拒而失败，已使用沙箱缓存目录与临时 `HOME` 完成等价验证。

验证命令和结果：

```bash
sips -g all Sources/PaperReaderCore/Resources/branding/AppIcon.png
# 通过：1024×1024 PNG，samplesPerPixel: 4，hasAlpha: yes，profile: sRGB IEC61966-2.1；且浅/深背景合成预览确认边缘平滑无黑边

CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift build --disable-sandbox --disable-index-store --cache-path .build/spm-cache --config-path .build/spm-config --security-path .build/spm-security
# 通过（Build complete! (16.06s)）

CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift test --disable-sandbox --disable-index-store --cache-path .build/spm-cache --config-path .build/spm-config --security-path .build/spm-security
# 编译通过（Build complete! (0.78s)，本机仅 Command Line Tools，无 XCTest 运行时）

CFFIXED_USER_HOME=/tmp/pr-smoke-home HOME=/tmp/pr-smoke-home .build/debug/PaperReaderSmokeTests
# 全量通过：PaperReader smoke tests passed.（含「· 品牌 Logo 资源加载与 Dock 图标生成冒烟检查通过」；默认跳过在线测试 PAPERREADER_MICROSOFT_LIVE 与 PAPERREADER_ENGINE_E2E）
```

### 2026-12-11（发布 v0.1.2）：版本号升级至 0.1.2、修复 XCTest 回归用例编译漂移并触发 GitHub Release 发版

修改的文件：

- `Sources/PaperReaderCore/AppBranding.swift`：将 `fallbackVersion` 由 `"0.1.1"` 更新为 `"0.1.2"`。
- `scripts/package_macos_app.sh`：将默认打包版本号 `VERSION` 由 `"0.1.1"` 更新为 `"0.1.2"`。
- `Tests/PaperReaderCoreTests/ProjectFeatureTests.swift`：修复工作区新增回归测试中的接口漂移，包括更新 `Attachment(...)` 初始化参数名（`fileName`/`role: .paper`/`fileSize`/`checksum`）、补全 `LoadProjectDetailUseCase` / `ListProjectSourceIndexStatusUseCase` / `SetProjectSourceExclusionUseCase` / `WarmProjectTextIndexesUseCase` 参数列表、修正 `paperRepo` / `attachmentRepo` 变量名，以及同步 `ProjectDetailViewModel` 的 `paperSearchText` / `availablePapersToAdd` / `selectedPaperIDsToAdd` 属性名。

已知限制与未执行项：

- 本机仅安装 Command Line Tools（无 XCTest 运行时），无法直接执行 `swift test` 中的 XCTest 用例；已通过临时构造 macOS 13.0 极简 `XCTest` 桩模块对全部 37 个 `Tests/PaperReaderCoreTests/*.swift` 文件执行 Swift 6 严格类型检查确认零报错，并运行全量 `PaperReaderSmokeTests` 覆盖核心回归路径。
- 遵循 `AGENTS.md` 本地端打包规则，未在本地执行 `scripts/package_macos_app.sh` 打包 `.app`/`.dmg`；发版打包与 `SHA256SUMS.txt` 生成交由推送 `v0.1.2` 标签触发的 `.github/workflows/release.yml` 在 `macos-15` Runner 上完成。

验证命令和结果：

```bash
bash -n scripts/package_macos_app.sh
# 通过（exit code 0）

CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swiftc -typecheck -swift-version 6 -target arm64-apple-macosx13.0 -enable-testing -I .build/arm64-apple-macosx/debug/Modules -I /tmp/pr-xctest-typecheck Tests/PaperReaderCoreTests/*.swift
# 通过：XCTest typecheck passed for all files.（全部 37 个测试文件在 Swift 6 / macOS 13.0 下零编译错误）

CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift build --disable-sandbox --disable-index-store --cache-path .build/spm-cache --config-path .build/spm-config --security-path .build/spm-security
# 通过（Build complete! (0.40s)）

CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift test --disable-sandbox --disable-index-store --cache-path .build/spm-cache --config-path .build/spm-config --security-path .build/spm-security
# 编译通过（Build complete! (0.90s)，本机无 XCTest 运行时）

CFFIXED_USER_HOME=/tmp/pr-smoke-home HOME=/tmp/pr-smoke-home .build/debug/PaperReaderSmokeTests
# 全量通过：PaperReader smoke tests passed.（默认跳过在线测试 PAPERREADER_MICROSOFT_LIVE 与 PAPERREADER_ENGINE_E2E）
```
