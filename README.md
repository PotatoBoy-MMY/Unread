<div align="center">

<img src="Sources/PaperReaderCore/Resources/branding/AppIcon.png" width="112" height="112" alt="不读论文 Logo" />

<h1>不读论文</h1>

<p><strong>本地优先的开源 macOS 原生论文阅读与 AI 研读工作台</strong></p>

<p>
将本地文献库、双引擎沉浸式 PDF 阅读器、无损保版面双语翻译、LaTeX 块级笔记、<br/>
本地混合 RAG 与自带密钥直连的多模型 AI 对话，统一装进一个轻量原生的 macOS 客户端。
</p>

<p>
  <a href="https://github.com/PotatoBoy-MMY/Unread/releases/latest">
    <img src="https://img.shields.io/github/v/release/PotatoBoy-MMY/Unread?style=flat-square&label=Release&color=2F6FEB" alt="Latest Release" />
  </a>
  <img src="https://img.shields.io/badge/macOS-13.0%2B-111827?style=flat-square&logo=apple&logoColor=white" alt="macOS 13.0+" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.0" />
  <a href="https://github.com/PotatoBoy-MMY/Unread/actions/workflows/ci.yml">
    <img src="https://img.shields.io/github/actions/workflow/status/PotatoBoy-MMY/Unread/ci.yml?branch=main&style=flat-square&label=CI" alt="CI Status" />
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-GPL--3.0-22C55E?style=flat-square" alt="GPL-3.0 License" />
  </a>
</p>

<p>
  <a href="#download">立即下载</a> ·
  <a href="#why-unread">为什么选择不读论文</a> ·
  <a href="#features">核心功能</a> ·
  <a href="#engines-models">支持模型与引擎</a> ·
  <a href="#quickstart">3 分钟上手</a> ·
  <a href="#privacy">隐私与安全</a> ·
  <a href="#faq">常见问题</a> ·
  <a href="#development">开发者指南</a>
</p>

</div>

---

> **不读论文**（内部工程标识 `PaperReader`）专为科研人员、研究生与重度文献阅读者打造：**零云端账号绑定、零订阅抽成、不上传你的文献库**，一切 PDF、笔记、检索索引与 API 密钥均完全掌握在你的 Mac 本地。

<a id="why-unread"></a>
## ✨ 为什么选择「不读论文」

读一篇论文，往往要在 **文献管理器 + PDF 阅读器 + 翻译工具 + AI 网页 + 笔记软件** 之间来回切换。**不读论文**把它们收敛成一套流畅的原生工作流：

| 对比维度 | 传统多软件拼装 / 云端 AI PDF 工具 | 不读论文（Local-First macOS 原生） |
| --- | --- | --- |
| **运行体验** | Electron 跨平台套壳，内存占用高、切窗割裂 | **纯 Swift 6 + SwiftUI / AppKit 原生构建**，菜单栏与深浅外观丝滑联动 |
| **数据主权** | 需登录云端账号，PDF 必须上传对方服务器 | **彻底本地优先**：PDF、SQLite 题录与笔记全部留在本地，无账号墙 |
| **整篇翻译** | 网页复制粘贴或覆盖式翻译，公式与双栏经常错位 | 适配 **BabelDOC（PDFMathTranslate-next 内核）**，输出保版面「双语对照」与「纯译文」PDF |
| **护眼深色阅读** | 粗暴反色导致图表发灰、夜间文字刺眼 | **PDFKit + 深色适配 PDF.js 双引擎**，4 套护眼纸面预设 + 跟随光标聚焦阅读带 |
| **AI 模型与费用** | 绑定单一模型与平台积分，切换成本高 | **自带 API Key 直连 10 类主流模型与本地 Ollama / LM Studio**，无任何中间加价 |
| **多论文科研项目** | 不同课题复制多份 PDF，笔记分散难整理 | 通过关系表引用已有论文 **零重复占用磁盘**，支持跨论文混合 RAG 与项目级笔记 |

<a id="download"></a>
## ⬇️ 下载与安装

### 系统要求

- **操作系统**：macOS 13.0（Ventura）及以上
- **预编译发布包**：GitHub Releases 由 `macos-15` Runner 自动构建打包（如需在其他架构或本地自定义签名构建，可参考下方 [开发者指南](#development)）

### 方式一：下载 GitHub Releases `.dmg` 安装包（推荐）

👉 **[前往 GitHub Releases 下载最新版本](https://github.com/PotatoBoy-MMY/Unread/releases/latest)**（或浏览 [全部历史版本](https://github.com/PotatoBoy-MMY/Unread/releases)）

1. 在 Release 资产列表中下载 `PaperReader-macos-<version>-<arch>.dmg`（页面同时提供 `SHA256SUMS.txt` 用于完整性校验）。
2. 双击打开 `.dmg`，将 **不读论文.app** 拖入 **Applications（应用程序）** 文件夹即可启动。
3. **无感自动更新**：应用启动后会自动检查 GitHub Releases 最新正式版本；当云端存在更高版本时，侧边栏底部外观按钮旁会自动浮现「**下载更新**」胶囊按钮，点击即可在应用内完成 `.dmg` 下载、SHA-256 与签名校验并提示一键重启替换（也可在菜单栏「**不读论文 → 检查更新…**」随时手动检查）。

> [!TIP]
> **首次打开提示「无法验证开发者」或「已损坏，无法打开」怎么办？**
> 开源自动发版当前使用 ad-hoc 签名（暂未经过 Apple 公证），macOS Gatekeeper 会对首次下载的应用进行拦截。将应用拖入「应用程序」后，在终端执行下面一行命令移除隔离属性即可正常打开：
> ```bash
> xattr -dr com.apple.quarantine "/Applications/不读论文.app"
> ```
> 也可以在「**系统设置 → 隐私与安全性**」中点击「**仍要打开**」。

### 方式二：通过源码运行

适合开发者或需要自行编译体验最新 `main` 分支的用户（需 macOS 13.0+ 与 Swift 6.0+）：

```bash
git clone https://github.com/PotatoBoy-MMY/Unread.git
cd Unread
swift run PaperReader
```

<a id="quickstart"></a>
## 🚀 3 分钟快速上手

1. **导入第一篇论文**
   - 直接将本地 PDF 拖入窗口，或按 `⌘O` 批量导入；也支持粘贴 **PDF URL / DOI / arXiv ID** 自动下载并补全题录，或安装可选的 [Chrome 浏览器抓取扩展](ChromeExtension/PaperReaderConnector/README.md) 在网页端一键入库。
2. **开始沉浸阅读与划词翻译**
   - 选中段落即可呼出翻译（默认内置免密钥微软/谷歌划词通道），右侧可随时开启块级笔记、高亮批注与双栏对照。
3. **配置你自己的 AI 模型（可选）**
   - 按 `⌘,` 打开「**设置 → 本地 API 与模型**」，选择你常用的云端模型并填入 API Key，或填写本机 `Ollama / LM Studio` 地址，即可启用正文问答、框选图表提问与 Skill 一键精读笔记。
4. **开启整篇保版面翻译（可选）**
   - 前往「**设置 → 翻译**」，选择默认翻译方式并点击安装高质量排版引擎，即可对整篇英文论文一键生成「双语对照」与「纯译文」PDF。

<a id="features"></a>
## 🎯 核心功能全景

### 1. 双引擎沉浸式 PDF 阅读器
- **PDFKit + 深色适配 PDF.js 双引擎**：兼顾 macOS 原生滚动流畅度与深色/暖色纸面下的低视觉疲劳渲染。
- **4 套护眼纸面预设与微调**：提供「原色浅纸」「护眼暖纸」「深邃灰蓝」「柔光暖炭」（以及跟随系统外观），支持文字柔和度、纸面亮度与色温滑块实时微调。
- **聚焦阅读带**：可开启跟随鼠标或固定高度的聚焦阅读遮罩与引导线，长篇精读不分神。
- **高效研读交互**：多标签页切换、左右分屏对照、全屏沉浸模式（支持右键菜单快捷退出）、页内查找（`⌘F`）、高亮/批注/书签，以及正文中引用图表的**交叉引用题注浮层预览**。

### 2. 划词即译 & 整篇保版面翻译
- **多通道划词翻译**：支持谷歌翻译、微软翻译（默认免密钥直连，也支持自配 Azure 密钥）与本地已配置的 LLM 翻译。
- **BabelDOC 整篇无损排版**：通过独立子进程协议适配器对接 `BabelDOC（PDFMathTranslate-next 内核）`，在保留双栏结构、数学公式、表格与图片的前提下，一次性生成「**双语对照**」与「**纯译文**」两份附属 PDF；支持自定义术语表与 Vision OCR 兜底，原始 PDF 始终保持只读不破坏（技术架构详见 [docs/pdf-translation-engine.md](docs/pdf-translation-engine.md)）。

### 3. 多模型 AI 对话、混合 RAG 与 Agent 扩展
- **真正读过全文的回答**：基于本地章节解析与混合检索（FTS5 全文关键词 + 向量语义检索 + 邻域分块扩展），附带可追溯的上下文引用来源。
- **看得懂图表与公式**：支持直接框选 PDF 区域截图提问；回复中内置 **LaTeX 数学公式渲染**，并支持将推理模型的**思考链（Reasoning）分离折叠展示**。
- **Prompt Skill 一键生成精读笔记**：结合全篇结构化章节、核心分段与你的个人高亮批注，按自定义 Skill 模板流式生成结构化 Markdown 精读笔记。
- **MCP（Model Context Protocol）工具链**：支持在设置中挂载本地 `stdio` 子进程或远程 Streamable HTTP MCP 服务，扩展文献助手的外部工具能力。

### 4. 研究项目与多论文协同工作台
- **零文件冗余**：项目通过 `project_papers` 关系表关联文库中的已有论文，**绝不复制物理 PDF**。
- **跨论文深度对比**：支持指定主论文、调整成员顺序、精细控制单篇来源开关与批量索引预热，并在可拖拽调宽的项目对话抽屉中完成跨论文综合问答与项目级笔记撰写。

### 5. 本地文献库、块级笔记与无缝导出
- **智能入库与自动元数据校准**：内置 SHA-256 去重（同一份 PDF 拖入不同文件夹只建立关联不重复占空间），自动通过 CrossRef / OpenAlex / arXiv 补全标题、作者、年份、期刊会议、DOI 与摘要。
- **块级 Markdown + LaTeX 笔记编辑器**：同时支持单篇论文笔记与项目笔记，支持本地图片压缩内嵌、页码锚点一键跳转回 PDF 对应页，以及独立导出 `.md` 文件。
- **学术引用与 Obsidian 工作流**：原生离线生成 **BibTeX**、**APA 第 7 版**与 **GB/T 7714-2015** 引用文本，支持批量导出 `.bib` 文献库以及带完整 YAML Frontmatter 与个人笔记的 **Obsidian Markdown 目录**。

<a id="engines-models"></a>
## 🔌 支持的模型与引擎

### AI 对话与笔记模型（自带密钥直连，不经第三方中转）

| 类型 | 支持服务商 | 说明 |
| --- | --- | --- |
| **海外主流模型** | **OpenAI** · **Anthropic (Claude)** · **Google Gemini** | OpenAI 支持 Chat Completions 与 Responses API (`/responses`) 协议切换 |
| **国产主流模型** | **DeepSeek** · **通义千问 (Qwen)** · **智谱 (GLM)** · **Kimi** · **小米 MiMo** · **MiniMax** | 原生适配各家端点、思考链分离展示与流式传输 |
| **本机私有模型** | **本地 / OpenAI 兼容**（Ollama、LM Studio 等） | 默认指向 `127.0.0.1:11434/v1`，本地回环地址允许免 API Key 离线运行 |

### RAG 语义向量与翻译通道

- **RAG 语义向量**：`离线哈希向量（开箱免配置）` · `OpenAI 兼容 /embeddings` · `Google Gemini Embedding`
- **划词 & 整篇翻译**：`微软翻译（免密钥直连 / 可选 Azure 密钥）` · `谷歌翻译` · `已配置 LLM + BabelDOC 保版面引擎`

<details>
<summary>⌨️ 常用快捷键速查（点击展开）</summary>

| 快捷键 | 功能 |
| --- | --- |
| `⌘ O` | 导入 PDF 论文 |
| `⌘ N` | 新建研究项目 |
| `⌘ 1` | 切换到「论文库」 |
| `⌘ 2` | 切换到「项目」 |
| `⌘ J` | 折叠或展开右侧 AI 对话面板 |
| `⌘ F` | 在当前 PDF 中查找文本 |
| `⌘ ,` | 打开应用设置 |
| `⌘ W` | 关闭当前窗口 |
| `⌘ Q` | 退出不读论文 |

</details>

<a id="privacy"></a>
## 🔐 隐私与凭据安全

所有 AI 与元数据服务均由客户端直连对应官方或用户指定的地址，本开源项目**没有任何云端账号体系或遥测上报服务**：

- **文献库、模型档案、批注与阅读状态**：全部存储在本地 SQLite 数据库：
  `~/Library/Application Support/PaperReader/paperreader.sqlite`
- **API 密钥**：隔离保存在本机受限凭据文件：
  `~/Library/Application Support/PaperReader/Credentials/secrets.json`（目录权限 `0700`、文件权限 `0600`），**不写入 SQLite**，避免开发态或未签名构建反复弹出 macOS 钥匙串授权窗口，也绝不会进入源码或 Git 历史。
- **全文排版引擎运行时**：仅在用户手动触发安装后落盘至：
  `~/Library/Application Support/PaperReader/Engines/pdf2zh-venv`

<a id="faq"></a>
## ❓ 常见问题（FAQ）

<details>
<summary><strong>1. 不配置任何 LLM API Key 也能正常使用吗？</strong></summary>

可以。本地文献管理、元数据校准、FTS5 全文搜索、双引擎 PDF 阅读与护眼主题、高亮批注、Markdown + LaTeX 笔记、离线哈希 RAG 索引，以及内置的免费划词翻译（微软/谷歌通道）**全部无需 API Key 即可开箱使用**。仅当需要 AI 对话、Skill 生成笔记或使用 LLM 翻译时才需配置自己的模型接口（也支持本机免费运行的 Ollama）。

</details>

<details>
<summary><strong>2. 首次打开 `.dmg` 里的应用被 macOS 拦截怎么办？</strong></summary>

目前仓库自动发布的 `.dmg` 使用 ad-hoc 签名，尚未加入 Apple Developer ID 公证，因此 macOS Gatekeeper 会拦截来自网络的首次运行。将其拖入「应用程序」后，在终端运行一次：
```bash
xattr -dr com.apple.quarantine "/Applications/不读论文.app"
```
或打开「系统设置 → 隐私与安全性」，点击底部提示中的「仍要打开」即可。

</details>

<details>
<summary><strong>3. 整篇保版面翻译引擎如何工作？会不会让安装包变得很大？</strong></summary>

不会。为了保持客户端轻量化并遵守上游协议边界，安装包本身**不内置** Python 运行时或 BabelDOC 代码；当你确实需要整篇保版面翻译时，可在「设置 → 翻译」内按需一键初始化独立的本地虚拟环境（优先使用 `uv` 或 `python3.12` 安装至 `Application Support/PaperReader/Engines/pdf2zh-venv`）。详细原理与排障见 [docs/pdf-translation-engine.md](docs/pdf-translation-engine.md)。

</details>

<details>
<summary><strong>4. 为什么对外名称叫「不读论文」，仓库叫 `Unread`，内部代码叫 `PaperReader`？</strong></summary>

`不读论文` 是面向用户的中文应用显示名称，GitHub 仓库使用英文短名 `Unread`；而底层的 SwiftPM 包名、目标名、Bundle 标识与本机 `Application Support/PaperReader` 目录沿用稳定的内部工程标识 `PaperReader`，以确保老用户升级与数据库/配置目录的长期平滑兼容。

</details>

<a id="development"></a>
## 🛠️ 开发者指南

### 环境要求

- macOS 13.0+
- Swift 6.0+（Command Line Tools 或完整 Xcode）

### 本地构建、测试与打包

```bash
# 运行应用
swift run PaperReader

# 编译检查
swift build

# 运行单元测试（需完整 Xcode）与独立端到端冒烟测试
swift test
swift run PaperReaderSmokeTests
```

- 浏览器抓取插件原型说明：[ChromeExtension/PaperReaderConnector/README.md](ChromeExtension/PaperReaderConnector/README.md)
- 全文翻译引擎架构说明：[docs/pdf-translation-engine.md](docs/pdf-translation-engine.md)
- 本地手动打包 `.dmg`、Apple 公证与 GitHub Actions 发版流程：[Distribution/macOS.md](Distribution/macOS.md)

<details>
<summary>📐 项目分层架构与源码结构（点击展开）</summary>

核心依赖方向严格维持清晰的单向分层：`Presentation -> Application -> Domain <- Infrastructure`。

```text
├── Package.swift                             # Swift Package 工程定义（Swift 6.0 / macOS 13.0+）
├── Sources/
│   ├── PaperReader/                          # macOS SwiftUI 应用入口与 AppKit 菜单栏命令
│   ├── PaperReaderCore/
│   │   ├── Domain/                           # 实体、值对象、Repository/Service/Provider 协议与领域规则
│   │   ├── Application/                      # UseCase 业务编排（文库、项目、阅读、对话、翻译、Agent、更新）
│   │   ├── Infrastructure/                   # SQLite、安全路径存储、PDFKit/PDF.js/Vision、LLM、BabelDOC 适配、MCP、更新器
│   │   ├── Presentation/                     # SwiftUI / AppKit 视图、块编辑器与 ViewModel
│   │   └── Resources/                        # 品牌图标、PDF.js、块编辑器、BabelDOC 协议适配脚本
│   └── PaperReaderSmokeTests/                # 无依赖端到端冒烟测试可执行目标
├── Tests/PaperReaderCoreTests/               # XCTest 单元测试套件
├── ChromeExtension/PaperReaderConnector/     # 可选：Chrome 论文网页一键抓取扩展
├── scripts/package_macos_app.sh              # macOS .app / .dmg 构建与签名打包脚本
├── Distribution/macOS.md                     # 发布与 Apple 公证指南
├── docs/pdf-translation-engine.md            # 全文保版面翻译引擎架构与排障说明
└── .github/workflows/                        # CI 构建测试（ci.yml）与 Tag 自动 Release（release.yml）
```

推送语义化版本标签（例如 `git tag v0.2.0 && git push origin v0.2.0`）将触发 `.github/workflows/release.yml`：自动执行冒烟测试门禁、构建打包 `.dmg`、挂载校验包内版本与可执行文件、生成 `SHA256SUMS.txt` 并发布至 GitHub Releases。

</details>

## 📄 开源协议与贡献

- 本项目源码采用 **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)** 开源协议发布。
- 全文保版面翻译功能对接的第三方上游引擎 **BabelDOC / PDFMathTranslate-next** 采用 **AGPL-3.0** 协议；本仓库与分发包仅包含协议适配脚本，不内置或直接分发上游源码与二进制，由用户在本地按需安装至 `Application Support`。

如果「不读论文」对你的日常科研读文献有所帮助，欢迎点一个 **Star** ⭐，也欢迎通过 **Issue** 反馈体验问题或提交 **Pull Request** 一起完善它！

## 修改记录

<details>
<summary>点击展开完整修改记录（共 11 条，按时间顺序追加）</summary>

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

### 2026-12-11（README 升级为项目宣传页）：重构 README 展示项目优势、功能全景与快捷下载上手指南

修改的文件：

- `README.md`：将原有偏文档说明的首页全面改写为面向开源用户的 macOS 原生产品宣传页，补充顶部居中品牌 Logo 与状态 Badges、快捷导航栏、核心差异化优势对比表、突出置前的 GitHub Releases `.dmg` 一键下载与 Gatekeeper 首次打开指引、3 分钟快速上手路径、5 大场景化核心功能全景、10 类 AI 模型与翻译/向量引擎速查表、快捷键速查、隐私与本地存储安全说明、折叠 FAQ 及折叠项目分层架构说明；同时完整保留全部 10 条历史修改记录并在末尾追加本条记录。

已知限制与未执行项：

- 本次仅修改文档文件 `README.md`，未改动 Swift 源码；遵循 `AGENTS.md` 本地端打包规则，未执行 `scripts/package_macos_app.sh` 打包 `.app`/`.dmg`。
- 本机仅安装 Command Line Tools，缺少 XCTest 运行时，`swift test` 仅可验证编译链接通过；且受当前执行沙箱限制，直接运行 `swift build` 会因默认模块缓存目录权限被拒而失败，已使用 `/tmp/clang-module-cache` 与 `.build/spm-*` 缓存目录完成 `swift build` / `swift test` 验证，并用临时 `HOME` 运行全量 `PaperReaderSmokeTests`。

验证命令和结果：

```bash
swift build
# 失败（exit code 1）：受当前执行沙箱限制，无法写入系统默认 clang/swiftpm 缓存目录

CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift build --disable-sandbox --disable-index-store --cache-path .build/spm-cache --config-path .build/spm-config --security-path .build/spm-security
# 通过（Build complete! (0.45s)）

CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache swift test --disable-sandbox --disable-index-store --cache-path .build/spm-cache --config-path .build/spm-config --security-path .build/spm-security
# 编译通过（Build complete! (0.37s)，本机仅 Command Line Tools，无 XCTest 运行时）

CFFIXED_USER_HOME=/tmp/pr-smoke-home HOME=/tmp/pr-smoke-home .build/debug/PaperReaderSmokeTests
# 全量通过：PaperReader smoke tests passed.（默认跳过在线测试 PAPERREADER_MICROSOFT_LIVE 与 PAPERREADER_ENGINE_E2E）

git diff --check README.md
# 通过（在回填本条记录后再次执行校验）
```

</details>
