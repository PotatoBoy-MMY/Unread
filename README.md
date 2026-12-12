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
4. **整篇保版面翻译（启动自动配置）**
   - 首次打开客户端时，应用会在后台自动静默配置 BabelDOC 高质量排版引擎（无需事先手动安装 Python 或 `uv`）；准备期间可先使用内置基础全文翻译，就绪后即可在阅读器一键生成「双语对照」与「纯译文」PDF（也可在「**设置 → 翻译**」查看实时安装进度或切换翻译通道）。

<a id="features"></a>
## 🎯 核心功能全景

### 1. 双引擎沉浸式 PDF 阅读器
- **PDFKit + 深色适配 PDF.js 双引擎**：兼顾 macOS 原生滚动流畅度与深色/暖色纸面下的低视觉疲劳渲染。
- **4 套护眼纸面预设与微调**：提供「原色浅纸」「护眼暖纸」「深邃灰蓝」「柔光暖炭」（以及跟随系统外观），支持文字柔和度、纸面亮度与色温滑块实时微调。
- **聚焦阅读带**：可开启跟随鼠标或固定高度的聚焦阅读遮罩与引导线，长篇精读不分神。
- **高效研读交互**：多标签页切换、左右分屏对照、全屏沉浸模式（支持右键菜单快捷退出）、页内查找（`⌘F`）、高亮/批注/书签，以及正文中引用图表的**交叉引用题注浮层预览**。

### 2. 划词即译 & 整篇保版面翻译
- **多通道划词翻译**：支持谷歌翻译、微软翻译（默认免密钥直连，也支持自配 Azure 密钥）与本地已配置的 LLM 翻译。
- **BabelDOC 整篇无损排版（启动后自动静默配置）**：首次启动自动在后台引导 `uv` 与独立 Python 3.12 环境并就绪 `BabelDOC（PDFMathTranslate-next 内核）`（支持国内镜像自动回退）；在保留双栏结构、数学公式、表格与图片的前提下，一次性生成「**双语对照**」与「**纯译文**」两份附属 PDF，支持自定义术语表与 Vision OCR 兜底，原始 PDF 始终保持只读不破坏（技术架构详见 [docs/pdf-translation-engine.md](docs/pdf-translation-engine.md)）。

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
<summary><strong>3. 下载软件后是否自带整篇保版面翻译功能？首次启动为什么会在后台下载依赖？</strong></summary>

软件自带完整的全文翻译功能与自动引导能力：安装后即可使用内置的基础全文翻译；同时，客户端在**首次启动时会自动在后台静默安装 BabelDOC 高质量排版引擎**（内置免装 Python / `uv` 的自动引导与国内镜像回退，通常联网 2–5 分钟即可就绪，进度可在「设置 → 翻译」查看）。把数百 MB 的模型与运行时改为首次启动后台落盘至 `Application Support/PaperReader/Engines/pdf2zh-venv`，既能让 `.dmg` 安装包保持轻量，也能严格遵守上游 AGPL-3.0 协议边界。详细原理与排障见 [docs/pdf-translation-engine.md](docs/pdf-translation-engine.md)。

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
- 全文保版面翻译功能对接的第三方上游引擎 **BabelDOC / PDFMathTranslate-next** 采用 **AGPL-3.0** 协议；本仓库与 `.dmg` 分发包仅包含协议适配脚本，不内置或直接分发上游源码与二进制，客户端会在首次启动时自动引导环境并在用户本机 `Application Support` 中拉取安装。

如果「不读论文」对你的日常科研读文献有所帮助，欢迎点一个 **Star** ⭐，也欢迎通过 **Issue** 反馈体验问题或提交 **Pull Request** 一起完善它！
