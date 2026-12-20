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
- **输入框引用**。在论文或项目对话中输入 `$` 选择技能，输入 `@` 选择内置工具或 MCP 工具。继续输入可筛选列表，用 ↑ ↓ 移动，按 Tab 或回车插入，按 Esc 收起。引用只作用于当前消息。例如 `$方法与公式推导 @read_paper_pages 解释第 3 页的公式`。
- **真正读过全文的回答**：基于本地章节解析与混合检索（FTS5 全文关键词 + 向量语义检索 + 邻域分块扩展），附带可追溯的上下文引用来源。
- **看得懂图表与公式**：支持直接框选 PDF 区域截图提问；回复中内置 **LaTeX 数学公式渲染**，并支持将推理模型的**思考链（Reasoning）分离折叠展示**。
- **Prompt Skill 一键生成精读笔记**：结合全篇结构化章节、核心分段与你的个人高亮批注，按自定义 Skill 模板流式生成结构化 Markdown 精读笔记。
- **MCP（Model Context Protocol）工具链**：支持在设置中挂载本地 `stdio` 子进程或远程 Streamable HTTP MCP 服务，扩展文献助手的外部工具能力。

### 4. 跨文档调研工作台

从「项目」打开课题，点项目名设置研究目标。左侧按标题或附件名查找材料，中间阅读原文，右侧保留项目对话。项目通过 `project_papers` 关联文库中的已有论文，不复制原文件。单篇聊天和项目聊天分别保存。

1. 在一篇论文里选中文字，点「引用这段」。切到另一篇论文、附属 PDF 或文本附件，继续加入选段。也可以从输入框的「＋」加入图片或框选截图。
2. 在「全项目」下，AI 优先参考选段，还可以检索项目中允许使用的文件。切到「仅选段」时，本轮只带上手动加入的材料和问题，跳过自动检索、历史、摘要和工具。图片直读需要启用支持视觉的模型。
3. 点击回答中的来源编号回到原文，悬停来源标签查看摘录。右键选择「与当前文档对照」可并排阅读。能定位原文时会临时高亮，无法确认文字位置时保留页码或文件跳转。「参考材料」列出模型收到的上下文，和正文明确引用的来源分开展示。
4. 点击回答下方的书签，把结论和来源链接存进项目笔记。在笔记中点击链接可以返回对应文件。移除材料后，原有消息保留在历史列表中，无法访问的来源不会被当作另一篇同页论文打开。

「管理文献」保留主论文设置、排序、来源开关和索引预热。排除部分来源后，后续请求不携带多轮历史和项目笔记，以免混入已排除的材料。

### 5. 本地文献库、大纲笔记与思维导图
- **智能入库与自动元数据校准**：内置 SHA-256 去重（同一份 PDF 拖入不同文件夹只建立关联不重复占空间），自动通过 CrossRef / OpenAlex / arXiv 补全标题、作者、年份、期刊会议、DOI 与摘要。
- **单篇与项目笔记**都支持大纲、思维导图和原有 Markdown 编辑器。新建笔记默认打开大纲，已有正文的旧笔记首次保留原编辑方式。每条笔记在本机记住上次选择的视图。
- **大纲**按标题和列表分层。点圆点聚焦，点三角折叠，拖动圆点移动整个分支。将分支拖到另一行中间可设为子主题，拖到行的上沿或下沿可调整同级顺序。选中文字可设置格式。
- **思维导图**默认使用从左向右展开的逻辑图。子主题都有边框，窄栏也保持水平方向。点「结构」可切换双侧导图、向左展开或组织结构图。双侧导图会按可见分支的大小平衡两侧。
- 双击修改主题或备注，拖动节点移动整个分支。编辑主题时按 `Return` 确认，选中主题时按 `Return` 新增同级、`Tab` 新增子主题。点折叠数字可重新展开分支。
- 拖动画布平移，点百分比调节缩放，点四角图标查看全图，点定位图标回到根主题。配色默认跟随阅读器，也可选择纯白、彩色分支、暖纸或夜蓝。每条笔记分别记住结构和配色。
- 正文仍保存在本地 `.md` 文件，支持公式、表格、图片与来源回跳。切换视图、折叠、聚焦和缩放不会改写原文。调整层级后，无法用原标题结构表达的内容会保存为嵌套列表，备注使用缩进引用。
- **学术引用与 Obsidian 工作流**：原生离线生成 **BibTeX**、**APA 第 7 版**与 **GB/T 7714-2015** 引用文本，支持批量导出 `.bib` 文献库以及带完整 YAML Frontmatter 与个人笔记的 **Obsidian Markdown 目录**。

| 常用笔记操作 | Mac 快捷键 |
| --- | --- |
| 新建主题、缩进、提升一级 | `Return`、`Tab`、`⇧Tab` |
| 进出备注、添加或移除待办、切换完成 | `⇧Return`、`⌘⇧L`、`⌘⇧K` |
| 上下移动整个分支、折叠或展开 | `⌘⇧↑ / ↓`、`⌘.` |
| 聚焦当前主题、返回上一级 | `⌘]`、`⌘[` |
| 切换大纲与导图、查看快捷键 | `⌘⌥⇧M`、`⌘/` |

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
| `⌘ F` | 在当前 PDF 或文本附件中查找 |
| `⌘ [` / `⌘ ]` | 在项目中返回上一处或前往下一处 |
| `Return` / `Shift Return` | 在对话输入框发送或换行 |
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

# 笔记交互专项测试，分别使用 macOS WebKit 和 Node.js
swift run PaperReaderSmokeTests --note-editor
node --test Tests/BlockEditorTests/*.test.cjs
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

---

<details>
<summary>🛠️ 更新记录：Agent 子系统全面修复与体验升级（点击展开）</summary>

### 改动概览

本次针对「不读论文」的 Agent 子系统进行了全链路修复与交互升级，重点解决了 MCP 接入不稳定、流式工具调用易失败、内置学术检索工具能力单一、Skill 缺乏预设模板与批量导入导出、以及对话中工具执行过程黑盒等问题。

### 修改与新增文件清单

#### Domain 层
- `Sources/PaperReaderCore/Domain/Entities/LLMTool.swift`：新增 `LLMToolSchemaNormalizer`，规范化工具 `object` Schema、自动判定 OpenAI `strict` 兼容性、清理 Gemini 不支持的 Schema 关键字，并提供 LLM 兼容工具名校验与清洗。
- `Sources/PaperReaderCore/Domain/Entities/ChatContextTrace.swift`：新增 `AgentToolStepStatus` 与 `AgentToolStep` 轨迹模型，`ChatContextTrace` 增加向后兼容的 `toolSteps` 字段。
- `Sources/PaperReaderCore/Domain/Entities/MCPServer.swift`：新增 `MCPDiscoveredToolSummary`、`discoveredTools` 与 `AgentToolsSummary` 聚合状态实体。
- `Sources/PaperReaderCore/Domain/Services/MCPService.swift`：扩展单服务重连、草稿连接测试与退出同步进程清理接口及默认实现。
- `Sources/PaperReaderCore/Domain/Services/LLMToolExecutor.swift`：新增上下文感知工具清单接口 `getTools(for:)`。
- `Sources/PaperReaderCore/Domain/Services/MCPServerSecurityPolicy.swift`：拆分握手/工具调用超时（30s/60s）；放开 `node`、`npx`、`uv`、`uvx`、`bun`、`bunx`、`deno`、`docker` 等受信任运行时及用户工具目录 `PATH`；新增引号与转义感知的参数解析 `parseArguments`；允许工具名含 `.` / `:`；开放 Legacy `.sse` 传输配置校验。
- `Sources/PaperReaderCore/Domain/Services/ContextBuilder.swift`：上调 `.toolResult` 预算比例以减少多轮检索内容过度截断。

#### Infrastructure 层
- `Sources/PaperReaderCore/Infrastructure/MCP/MCPClient.swift`：屏蔽 `SIGPIPE` 防止管道崩溃；采用强类型连接状态与 stderr 尾行采集（自动脱敏密钥）；补齐 Streamable HTTP `MCP-Protocol-Version` 与 `404` 会话重建；完整实现 Legacy HTTP+SSE（`endpoint` 事件发现、双通道 JSON-RPC 收发）；支持 `tools/list` 游标分页与非文本内容抽取。
- `Sources/PaperReaderCore/Infrastructure/MCP/DefaultMCPService.swift`：实现多服务器并行连接、子进程生命周期跟踪与退出强杀、单服务重连、未保存草稿测试，以及内置工具同名/多服同名时的确定性命名空间路由。
- `Sources/PaperReaderCore/Infrastructure/LLM/OpenAICompatibleLLMProvider.swift`：Responses API 自动对不兼容严格的 MCP Schema 降级为 `strict: false`，完善流式 `function_call` 参数拼接。
- `Sources/PaperReaderCore/Infrastructure/LLM/ChatCompletionsLLMProvider.swift`、`DeepSeekLLMProvider.swift`、`MiniMaxLLMProvider.swift`、`AnthropicLLMProvider.swift`、`GeminiLLMProvider.swift`：统一工具 Schema 规范化/清洗，空 `.tool` 返回统一兜底为 `"(empty)"`，修复流式 `tool_calls` delta 在缺失 `index`、空 `id` 或同槽位 `id` 冲突时的分槽拼接问题。

#### Application & Container 层
- `Sources/PaperReaderCore/Application/ChatUseCases/DefaultLLMToolExecutor.swift`：新增 `get_paper_outline`、`read_paper_pages`、`get_paper_notes_and_annotations`、`search_library_papers` 工具，按上下文动态暴露 `get_project_outline`；修复 `search_paper_text` 指定精确 `page` 时低文本分被误过滤的问题；视觉 MCP 改为按目标工具 Schema 自适应参数映射。
- `Sources/PaperReaderCore/Application/ChatUseCases/DefaultContextBuilder.swift`：更新系统提示词中的可用工具指引。
- `Sources/PaperReaderCore/Application/ChatUseCases/SendChatMessageUseCase.swift`：新增 `.toolStepUpdated(AgentToolStep)` 流式事件；将默认工具循环上限提升至 `6` 轮；工具执行异常做密钥脱敏处理；持久化完整 `toolSteps` 至 `ChatContextTrace`。
- `Sources/PaperReaderCore/Application/PaperUseCases/GeneratePaperNoteWithSkillUseCase.swift`：拦截未配置模型的 `missing_api_configuration` 假成功响应，明确抛出校验错误。
- `Sources/PaperReaderCore/Application/AgentUseCases/SkillUseCases.swift`：新增 5 个内置学术 Skill 预设模板、JSON 批量/Markdown (`SKILL.md`) 导入与 JSON 导出、空 Prompt 校验。
- `Sources/PaperReaderCore/Application/AgentUseCases/MCPServerUseCases.swift`：修复新建 MCP 时覆盖 `isEnabled` 开关的问题；支持保留未修改密钥 `preservedSecretKeys`；新增重连、草稿测试、`LoadAgentToolsStatusUseCase` 及 `mcpServers` JSON 批量导入。
- `Sources/PaperReaderCore/AppContainer.swift`：注入新增仓储与工具依赖，退出时触发 `terminateAllProcessesSync()` 清理遗留子进程。

#### Presentation 层
- `Sources/PaperReaderCore/Presentation/Shell/AppCommands.swift`：新增 `.paperReaderSkillsDidChange` 与 `.paperReaderMCPServersDidChange` 通知。
- `Sources/PaperReaderCore/Presentation/Settings/AgentSettingsViewModel.swift`、`AgentSettingsView.swift`：新增 Skill 预设模板菜单、批量 JSON/Markdown 导入与导出、复制配置、MCP 键值对密钥编辑、草稿连接测试、展开式发现工具列表、单服重连与 `mcpServers` JSON 导入弹窗。
- `Sources/PaperReaderCore/Presentation/Reader/ReaderViewModel.swift`、`ReaderView.swift`、`ProjectDetailViewModel.swift`、`ProjectDetailView.swift`：绑定 `activeToolSteps`、`agentToolsSummary`、`allowToolCalls` 开关与设置变更实时刷新通知。
- `ChatPanelView.swift` 和 `ChatMentionMenu.swift` 在光标处插入技能和工具引用。工具开关位于 `@` 列表中。开启工具后，点名工具会限制本轮可用的工具范围，未点名时由模型自动选择。流式和历史消息均可展开工具执行记录。

#### Tests & Docs
- `Tests/PaperReaderCoreTests/SendChatMessageUseCaseTests.swift`：适配 6 轮上限、`.toolStepUpdated` 事件与错误脱敏断言。
- `Tests/PaperReaderCoreTests/AgentSystemTests.swift`（新增）：覆盖 Schema 规范化、LLM 流式工具调用、MCP 安全策略与双传输协议、多服路由、内置阅读工具及 Agent 用例单元测试。
- `Sources/PaperReaderSmokeTests/main.swift`：新增 `testAgentSystemEndToEndRegressions()` 端到端冒烟用例（支持 `PAPERREADER_SMOKE_ONLY=agent`）。
- `README.md`：补充本更新记录与已知限制说明。

### 仍存在的问题与使用注意事项

1. **本地外部运行时依赖**：本地 `stdio` 类型的 MCP 服务依赖用户本机已安装对应运行时（如 `node`/`npx`、`uv`/`uvx`、`bun`、`deno`、`docker`），应用不会静默预装第三方 Node/Python 运行时。
2. **远程 Legacy SSE 鉴权头约定**：连接需自定义请求头的远程 `SSE` / `Streamable HTTP` 服务时，目前通过 `AUTHORIZATION`、`BEARER_TOKEN`、`API_KEY`/`MCP_API_KEY` 或 `HEADER_<NAME>` 环境变量映射注入，暂无独立 HTTP Header 表单。
3. **MCP 工具返回图片的后续利用**：外部通用 MCP 工具若在 `content` 中返回 `image` 数据，目前在 `extractToolResultText` 中折叠为 `[Image attachment (mimeType)]` 文本摘要，暂不直接转为多模态图片附件回传给推理模型。
4. **命令行工具链测试说明**：若本机仅安装 Apple Command Line Tools 而未安装完整 Xcode，`Tests/PaperReaderCoreTests` 内的 `#if canImport(XCTest)` 用例不会在 `swift test` 中实际执行；核心运行时校验以 `swift run PaperReaderSmokeTests`（及完整 Xcode 下的 `swift test`）为准。

</details>

<details>
<summary>🛠️ 更新记录：论文列表尾部三选项阅读状态滑动按钮（点击展开）</summary>

### 改动概览

在「论文库」列表每条论文的尾部新增「未读 / 阅读中 / 已读」三选项滑动切换按钮，支持点击任意档位或水平拖动滑块平滑切换阅读状态，并按状态实时呈浅红（未读）、浅绿（阅读中）、浅蓝（已读）柔和浅色胶囊质感；同时在列表表头补充「阅读状态」列标题，将右侧信息栏阅读状态控件统一为同一滑动按钮，并优化 `LibraryViewModel` 的状态更新逻辑以避免默认排序下切换状态导致条目跳动。

### 修改与新增文件清单

#### Presentation 层
- `Sources/PaperReaderCore/Presentation/Library/PaperReadingStatusSlider.swift`（新增）：实现三选项滑动组件 `PaperReadingStatusSlider`、纯几何吸附与边界计算 `PaperReadingStatusSliderGeometry` 以及浅红/浅绿/浅蓝深浅外观调色板 `PaperReadingStatusPalette`；支持点击切档、滑块跟手拖拽、减弱动态效果适配与 VoiceOver 可调节动作。
- `Sources/PaperReaderCore/Presentation/Library/LibraryViewModel.swift`：新增 `readingStatusUpdateTokens` 竞态校验与 `applyReadingStatusLocally` / `applyPaperLocally` 辅助方法，将 `setReadingStatus(paperID:status:)` 设为 `public` 并改为乐观原地更新；仅在激活阅读状态筛选时重刷列表以遵循筛选条件，持久化解算失败时自动回滚旧状态并提示错误。
- `Sources/PaperReaderCore/Presentation/Library/LibraryView.swift`：更新 `paperList(tokens:)` 表头以对齐右侧「阅读状态」列；在 `PaperRowView` 行尾（`titleTarget` 同级外侧）挂载 `PaperReadingStatusSlider`，确保点击或拖拽滑块不触发整行双击打开或拖入文件夹手势，并保留右键菜单状态子菜单作为辅助入口。
- `Sources/PaperReaderCore/Presentation/Library/PaperInspectorView.swift`：将右侧信息栏「阅读状态与进度」区原下拉菜单替换为 `PaperReadingStatusSlider`，保持列表与详情栏视觉与交互一致。

#### Tests & Docs
- `Tests/PaperReaderCoreTests/ReadingStatusSliderTests.swift`（新增）：覆盖滑块几何吸附、点击区域映射、起拖位置判定、深浅外观三色解析，以及 `LibraryViewModel.setReadingStatus` 原地更新、幂等跳过、状态筛选同步与失败回滚单元测试。
- `Sources/PaperReaderSmokeTests/main.swift`：新增 `testReadingStatusSliderGeometryPaletteAndViewModel()` 冒烟测试并接入主测试流程（支持 `PAPERREADER_SMOKE_ONLY=reading-status-slider` 单独运行）。
- `README.md`：追加本次功能改动记录与注意事项。

### 仍存在的问题与使用注意事项

1. **窄窗口下的标题展示空间**：行尾固定占用 `148pt` 宽度的滑动开关；当主窗口收至极窄且同时展开侧边栏与右侧信息栏时，较长的论文标题会更早发生尾部省略（可通过悬浮 Tooltip 查看完整标题，或折叠左右侧栏获得更宽阅读列表）。
2. **默认排序与列表位置稳定性**：为防止用户滑动切换阅读状态时当前行在「最近更新」默认排序下突然跳至列表顶部，列表采用原地更新策略而不即时重排；如需按最新修改时间重排列表，可重新切换排序方式或刷新文件夹视图。
3. **工具链与测试运行边界**：若本机未安装完整 Xcode，`Tests/PaperReaderCoreTests` 内的 XCTest 用例在 `swift test` 中会通过 `#if canImport(XCTest)` 条件编译跳过，需通过 `swift run PaperReaderSmokeTests` 验证完整运行时逻辑。

</details>

<details>
<summary>🛠️ 更新记录：浏览器扩展支持 Zotero 风格快速选目录与上次保存目录记忆（点击展开）</summary>

### 改动概览

本次升级了 `不读论文 Connector` Chrome 扩展与本地回环连接器服务端：弹窗内新增可搜索的层级文件夹选择器，默认自动选中上一次保存使用的文件夹（根目录为「全部论文」，若上次目录被删除则自动安全回退），并支持在保存后未关闭弹窗时直接切换目录即时移动论文，同时触发客户端论文库列表实时刷新。

### 修改文件清单

#### Domain & Application 层
- `Sources/PaperReaderCore/Domain/Entities/BrowserConnectorCapture.swift`：新增可选 `targetFolderID` 字段及标准文件头注释。
- `Sources/PaperReaderCore/Domain/Entities/Folder.swift`：新增 `FlattenedFolder` 与 `FolderHierarchy.flattenedTree(from:)`，支持先序扁平化文件夹树、深度与面包屑路径计算，以及孤儿节点与环路防护。
- `Sources/PaperReaderCore/Application/PaperUseCases/ImportPaperFromBrowserConnectorUseCase.swift`：支持注入 `FolderRepository`，下载 PDF 前先校验目标文件夹是否存在，并将 `targetFolderID` 透传至 `ImportPaperUseCase`。
- `Sources/PaperReaderCore/Application/PaperUseCases/FolderUseCases.swift`：新增 `ReassignPaperFolderUseCase`，支持安全校验目标文件夹后再将论文从原目录切换至新目录（或移回「全部论文」根目录）。

#### Infrastructure & Presentation 层
- `Sources/PaperReaderCore/Infrastructure/Connector/LocalBrowserConnectorHTTPServer.swift`：新增 `GET /connector/folders` 与 `POST /connector/assignFolder` 端点，将 `apiVersion` 升级为 `2`；在 `UserDefaults`（`PaperReader.browserConnectorLastFolderID`）持久化并校验 `lastFolderID`；支持显式传入 `"folderID": null` 重置默认保存目录，并新增测试辅助入口 `handleHTTPRequestData(_:)`。
- `Sources/PaperReaderCore/Presentation/Shell/AppCommands.swift`：新增 `.paperReaderLibraryDidChange` 通知。
- `Sources/PaperReaderCore/AppContainer.swift`：将 `folderRepository`、`listFoldersUseCase`、`reassignPaperFolderUseCase` 接入本地连接器，在浏览器入库或改存文件夹后广播 `.paperReaderLibraryDidChange`。
- `Sources/PaperReaderCore/Presentation/Library/LibraryView.swift`：订阅 `.paperReaderLibraryDidChange`，在浏览器扩展入库或移动文件夹后即时刷新论文库视图。

#### Chrome 扩展（`ChromeExtension/PaperReaderConnector/`）
- `manifest.json`：版本号升级为 `0.2.0`。
- `popup.html`、`popup.css`、`popup.js`：新增可搜索、支持层级缩进与键盘导航（↑/↓/Enter/Esc）的「保存到」文件夹选择器；连接时自动拉取目录树并默认选中 `lastFolderID`；支持保存后即时切换文件夹并调用 `/connector/assignFolder` 移动论文。
- `README.md`：更新扩展功能说明、接口文档与刷新加载提示。

#### Tests & Docs
- `Tests/PaperReaderCoreTests/BrowserConnectorImportTests.swift`：补充文件夹树扁平化、目标文件夹校验、保存后改存归属及连接器 HTTP 协议单元测试。
- `Sources/PaperReaderSmokeTests/main.swift`：新增 `testBrowserConnectorFolderSelectionAndLastFolderPersistence()` 端到端冒烟用例（支持 `PAPERREADER_SMOKE_ONLY=connector-folders`）。
- `README.md`：追加本次修改记录与遗留注意事项。

### 仍存在的问题与使用注意事项

1. **已安装的未打包扩展需手动刷新**：若此前已在 Chrome 中通过「加载已解压的扩展程序」安装旧版，请打开 `chrome://extensions/` 点击「不读论文 Connector」卡片右下角刷新按钮（↻）使新版弹窗生效。
2. **默认端口限制**：Chrome 扩展弹窗当前固定连接 `http://127.0.0.1:23192`；若在桌面端「设置 → 浏览器抓取」修改了监听端口，需同步更新扩展配置或恢复默认端口。
3. **保存后移动仅作用于上一次选定目录**：在弹窗保存后立即改存目录时，客户端会将论文从本次保存的目录移除并加入新目标目录，不支持在浏览器弹窗内一次性勾选多个目录。

</details>

<details>
<summary>🛠️ 更新记录：阅读器顶部标签栏升级为浏览器式自适应缩宽布局（点击展开）</summary>

### 改动概览

本次将阅读器顶部标签栏改造为类浏览器的自适应布局逻辑：标签栏总可用宽度受窗口宽度约束，打开较少标签时保持上限宽度（`224pt`）左对齐；随着打开标签数量增多，在固定总宽度内等比缩小每个标签页的宽度并渐进精简内部元素（低于 `104pt` 隐藏文档图标，低于 `84pt` 默认隐藏非当前标签的关闭按钮以留出更多标题空间，悬停或选中时立即显示）；当标签数量极多触及最小可读宽度（`56pt`）后，锁定最小宽度并自动切换为横向滚动，同时在切换或新增标签时自动定位当前激活标签。

### 新增与修改文件清单

- `Sources/PaperReaderCore/Presentation/Shell/ReaderTabBarLayout.swift`（新增）：提供纯几何布局计算器 `ReaderTabBarLayout` 与 `ReaderTabBarMetrics`，计算单标签宽度、是否启用横向滚动及图标/关闭按钮自适应显示阈值。
- `Sources/PaperReaderCore/Presentation/Shell/RootView.swift`：更新 `readerTabBar(tokens:)` 与 `ReaderTabPill`，接入 `GeometryReader` 读取可用容器宽度，按 `ReaderTabBarMetrics` 固定单标签宽度并在触底溢出时包裹 `ScrollViewReader` + 横向 `ScrollView` 自动滚至当前激活标签；为窄标签补充整标题悬停提示（`.help(title)`）与无障碍选中态。
- `Tests/PaperReaderCoreTests/ReaderTabBarLayoutTests.swift`（新增）：覆盖空态/异常容器宽度回退、上限锁定、单调等比缩宽不溢出、紧凑态图标与关闭按钮显隐阈值、触底滚动及窗口缩放放宽等单元测试。
- `Sources/PaperReaderSmokeTests/main.swift`：新增 `testReaderTabBarLayoutBrowserSizing()` 冒烟用例及 `PAPERREADER_SMOKE_ONLY=reader-tabs` 快速入口。
- `README.md`：追加本次改动记录与已知问题说明。

### 仍存在的问题与使用注意事项

1. **极多标签时的横向滚动与标题查看**：当打开标签过多且单个标签缩小至最小可读宽度 `56pt` 后，标签栏会保持 `56pt` 并开启横向滚动（默认不显示横向滚动条，可通过触摸板左右滑动或滚轮横向滚动，切换标签会自动居中定位）；较窄标签中被截断的完整论文标题可通过鼠标悬停在标签上查看提示。
2. **命令行工具链测试限制**：若本机仅安装 Apple Command Line Tools 而未安装完整 Xcode，`Tests/PaperReaderCoreTests/ReaderTabBarLayoutTests.swift` 内的 `#if canImport(XCTest)` 用例不会在 `swift test` 中执行，对应逻辑通过 `swift run PaperReaderSmokeTests` 与 `PAPERREADER_SMOKE_ONLY=reader-tabs` 验证。

</details>

<details>
<summary>🛠️ 更新记录：全局替换原生系统弹窗为统一单色液态玻璃弹窗系统（点击展开）</summary>

### 改动概览

本次全面排查并替换了客户端内所有会触发系统原生 `NSAlert` / `confirmationDialog` 风格的弹窗（例如删除对话/文件夹/项目/论文/模型时的系统蓝色文件夹图标弹窗、报错提示弹窗、更新提示弹窗及新建文件夹输入弹窗），统一收口为匹配「不读论文」单色极简 + 液态玻璃主题的 `PaperDialog` 弹窗体系；同时对散落各处的表单 `.sheet`（如链接导入、题录编辑、项目编辑与整篇翻译范围确认）统一了表面背景、圆角输入框容器、胶囊选择器、玻璃按钮与键盘快捷键交互。

### 新增与修改文件清单

#### Presentation 层
- `Sources/PaperReaderCore/Presentation/Common/ThemeManager.swift`：新增 `ThemeTokens.dangerFill` 与 `ThemeTokens.dangerForeground` 危险操作令牌，并为 `PaperButtonProminence` 与 `PaperGlassButton` 增加 `.destructive` 胶囊按钮样式。
- `Sources/PaperReaderCore/Presentation/Common/PaperAPIKeyField.swift`：为 `PaperPasteableTextField` 增加可选 `autoFocus`（打开弹窗自动聚焦并定位光标）与 `onSubmit`（保护中文输入法组字态的回车提交）支持。
- `Sources/PaperReaderCore/Presentation/Common/PaperDialog.swift`（新增）：实现统一弹窗模型与布局策略（`PaperDialogTone`、`PaperDialogActionRole`、`PaperDialogLayoutPolicy`）、共用输入框外壳 `PaperTextFieldSurface`，以及 `.paperDialog`、`.paperErrorAlert`、`.paperTextInputDialog` 修饰器（支持长正文自动滚动、防闪烁退出快照缓存与破坏性按钮免回车误触约束）。
- `Sources/PaperReaderCore/Presentation/Common/DesignSystem.swift`：补齐 `PaperIconButton` 与 `PaperMenuButton` 对 `.destructive` 样式的支持；将 `DestructiveConfirmModifier`（`.destructiveConfirm(...)`）底层从系统 `.confirmationDialog` 切换至 `PaperDialog`，使所有删除与停止生成类二次确认（含对话面板、论文库、项目与设置页）自动切换为统一弹窗风格。
- `Sources/PaperReaderCore/Presentation/Shell/RootView.swift`：将 4 个应用更新相关的系统 `.alert` 合并为状态驱动的统一 `.paperDialog(presentation: activeUpdateDialog)`。
- `Sources/PaperReaderCore/Presentation/Library/FolderTreeView.swift`：将新建文件夹与新建子文件夹的系统 `.alert` 文本输入弹窗替换为 `.paperTextInputDialog`。
- `Sources/PaperReaderCore/Presentation/Library/LibraryView.swift`：将操作失败 `.alert` 替换为 `.paperErrorAlert`，并按统一玻璃风格重构「从链接 / arXiv / DOI 导入论文」弹窗。
- `Sources/PaperReaderCore/Presentation/Library/PaperMetadataEditorSheet.swift`：去除默认系统 `Form` 与原生 `Picker` 外观，改用 `PaperCard` + `PaperSettingsRow` + `PaperReadingStatusSlider` 与统一样式输入框和背景。
- `Sources/PaperReaderCore/Presentation/Projects/ProjectsView.swift`、`Sources/PaperReaderCore/Presentation/Projects/ProjectDetailView.swift`：将操作失败 `.alert` 替换为 `.paperErrorAlert`，修复编辑项目弹窗中未套用主题按钮样式的取消按钮并统一表单表面背景。
- `Sources/PaperReaderCore/Presentation/Reader/ReaderView.swift`：将「翻译失败」「操作失败」`.alert` 替换为 `.paperErrorAlert`；「翻译整篇论文」弹窗改用 `SettingsCapsulePicker` 与 `PaperTextFieldSurface`；补齐 `ReaderToolbarIconButtonBody` 对 `.destructive` 分支的枚举适配。
- `Sources/PaperReaderCore/Presentation/Settings/ModelSettingsView.swift`、`Sources/PaperReaderCore/Presentation/Settings/TranslationSettingsView.swift`、`Sources/PaperReaderCore/Presentation/Settings/AgentSettingsView.swift`：将操作失败 `.alert` 统一替换为 `.paperErrorAlert`。

#### Tests & Docs
- `Tests/PaperReaderCoreTests/PaperDialogPolicyTests.swift`（新增）：覆盖弹窗宽度分级、语义图标解析、多按钮排列顺序、破坏性动作默认快捷键禁用、输入空白校验与主题危险按钮令牌的单元测试。
- `Sources/PaperReaderSmokeTests/main.swift`：新增 `testPaperDialogPolicyAndThemeTokens()` 冒烟用例并接入主测试流程（支持 `PAPERREADER_SMOKE_ONLY=paper-dialog` 单独运行）。
- `README.md`：追加本次弹窗系统重构与样式统一更新记录及注意事项。

### 仍存在的问题与使用注意事项

1. **刻意保留的系统文件与关于面板**：文件/文件夹选择对话框（`NSOpenPanel` / `NSSavePanel`，用于导入 PDF、附属文件与导出 BibTeX/Obsidian/Markdown）及菜单栏「关于不读论文」（`orderFrontStandardAboutPanel`）属于 macOS 系统权限与规范面板，未改写为自定义弹窗。
2. **命令行工具链测试限制**：若本机仅安装 Apple Command Line Tools 而未安装完整 Xcode，`Tests/PaperReaderCoreTests/PaperDialogPolicyTests.swift` 内的 `#if canImport(XCTest)` 用例不会在 `swift test` 中实际执行，对应策略与令牌逻辑通过 `swift run PaperReaderSmokeTests`（及 `PAPERREADER_SMOKE_ONLY=paper-dialog`）完成验证。

</details>

<details>
<summary>🛠️ 更新记录：修复阅读器对话面板及各分栏拉伸手柄指针显示异常（点击展开）</summary>

### 改动概览

本次修复了论文阅读器右侧对话/笔记面板拉伸分隔线悬停与拖拽时指针无法正常显示为左右拉伸光标（`NSCursor.resizeLeftRight`）的问题，并将全应用 4 处水平分栏拉伸手柄统一重构为原生 AppKit `NSView` 驱动组件 `PaperHorizontalResizeHandle`：通过 `resetCursorRects`、`NSTrackingArea`（`.cursorUpdate` + `.mouseMoved` + `.mouseEnteredAndExited`）与原生 `mouseDown` / `mouseDragged` / `mouseUp` 稳定接管光标与拖拽，彻底解决未设置光标、邻接 `WKWebView` / `PDFView` 异步覆盖指针、拖拽移出手柄后指针闪烁回退、项目页拉伸热区被裁为 `1pt` 以及全局 `NSCursor.push/pop` 栈残留卡死等隐患。

### 新增与修改文件清单

#### Presentation 层
- `Sources/PaperReaderCore/Presentation/Common/PaperHorizontalResizeHandle.swift`（新增）：实现纯状态机 `PaneResizeHandleState`、统一 SwiftUI 组件 `PaperHorizontalResizeHandle` 与底层 AppKit 视图 `HorizontalResizeHandleNSView`；支持按窗口命中检测避让上层弹窗遮挡、后台保活标签停用（`isEnabled: false` 时隐藏视图并清理追踪区与提示）、失焦/离屏安全复位及悬停/拖拽分隔线高亮。
- `Sources/PaperReaderCore/Presentation/Reader/ReaderView.swift`：将 `chatResizeHandle(tokens:availableWidth:)` 接入 `PaperHorizontalResizeHandle`（绑定 `isEnabled: isActiveTab`），补齐阅读器对话面板分隔线的左右拉伸指针与拖拽反馈。
- `Sources/PaperReaderCore/Presentation/Projects/ProjectDetailView.swift`：将 `chatDrawerResizeHandle(tokens:)` 切换至 `PaperHorizontalResizeHandle`，修复此前 `.frame(width: 1)` 裁切 `.onHover` 热区至 1px 及缺失离屏光标清理的问题。
- `Sources/PaperReaderCore/Presentation/Shell/RootView.swift`：将 `sidebarResizeHandle(tokens:)` 切换至 `PaperHorizontalResizeHandle`，并为侧边栏补充 `.zIndex(1)` 以避免右侧内容区遮挡覆盖热区。
- `Sources/PaperReaderCore/Presentation/Library/LibraryView.swift`：将 `inspectorResizeHandle(tokens:)` 切换至 `PaperHorizontalResizeHandle`，移除旧版 `NSCursor.push/pop` 状态逻辑。

#### Tests & Docs
- `Tests/PaperReaderCoreTests/PaneResizeHandleTests.swift`（新增）：覆盖 `PaneResizeHandleState` 悬停、拖拽移出手柄保活指针、手柄内外松手恢复与重置逻辑单元测试。
- `Sources/PaperReaderSmokeTests/main.swift`：新增 `testHorizontalResizeHandleStateAndAppKitCursorContract()` 端到端冒烟用例（支持 `PAPERREADER_SMOKE_ONLY=resize-handle` 单独运行），在真实 `NSWindow` + `NSHostingView` 中校验 `10pt` 叠加命中宽度、追踪区选项、命中解析及后台保活停用态隔离。
- `README.md`：追加本次分栏拉伸手柄光标修复记录与注意事项。

### 仍存在的问题与使用注意事项

1. **非活跃窗口与弹窗遮挡保护**：为防止鼠标在非激活窗口或 `PaperDialog` 等上层模态浮层上方误显示分栏拉伸指针，`HorizontalResizeHandleNSView` 仅在窗口为 key window 且当前坐标命中自身视图时接管悬停光标；窗口处于后台时需先点击窗口激活（支持首击直接拖拽）。
2. **命令行工具链测试限制**：若本机仅安装 Apple Command Line Tools 而未安装完整 Xcode，`Tests/PaperReaderCoreTests/PaneResizeHandleTests.swift` 内的 `#if canImport(XCTest)` 用例不会在 `swift test` 中实际执行，完整状态机与 AppKit 挂载校验通过 `swift run PaperReaderSmokeTests`（及 `PAPERREADER_SMOKE_ONLY=resize-handle`）验证。

</details>

<details>
<summary>🛠️ 更新记录：修复对话消息折行裁切与内容压入底部输入框下方问题（点击展开）</summary>

### 改动概览

本次定位并修复了单篇阅读与项目对话面板中消息文字显示不全、首尾行被上下裁切且底部文字被压在输入框下方无法继续滚动的问题：

1. **修复消息滚动文档测高失真**：原 `MessageListAppKitScrollView` 使用 `NSHostingView.fittingSize.height` 测算文档高度，而 AppKit 的 `fittingSize` 会按 `intrinsicContentSize`（未折行单行宽度）返回远小于真实折行高度的数值，导致 SwiftUI 将超高折行内容在过矮的宿主视图中上下溢出（顶部被裁、底部压入输入框区域且滚动条误判已到底部）。现改为使用单个 `ScrollForwardingHostingController`（`NSHostingController`，`sizingOptions = []`）按当前可视宽度调用 `sizeThatFits(in:)` 精确计算折行高度，并同步监听视口尺寸变化及内部状态异步变化（如 Markdown 60ms 防抖解析、展开/折叠思考链与工具记录）自动更新文档尺寸与滚动边界。
2. **重构对话面板外层分区布局**：将 `ChatPanelView` 原先基于 `ZStack` + `.overlay(alignment: .bottom)` + `PreferenceKey` 延迟回填 `padding` 的叠加布局改为标准 `VStack(spacing: 0)` 分区（顶部栏 / 独立裁剪的消息滚动区 / 底部输入区），从结构上彻底杜绝底部输入框、引用卡片或多行输入增高时覆盖对话内容。

### 新增与修改文件清单

- `Sources/PaperReaderCore/Presentation/Chat/ChatPanelView.swift`：新增纯几何计算器 `ChatMessageListLayoutGeometry` 与同包测试预览入口 `ChatPanelView.makeLayoutPreview`；将主面板重构为 `VStack(spacing: 0)` 分区布局（移除 `messageListInsets` 手动避让）；将 `MessageListAppKitScrollView` 切换为单个 `ScrollForwardingHostingController` + `sizeThatFits(in:)` 精确测高、视口尺寸监听、`MessageListHostedRoot` 异步高度变化联动及文档缩小时的滚动偏移钳制。
- `Tests/PaperReaderCoreTests/ChatMessageListLayoutTests.swift`（新增）：覆盖 `ChatMessageListLayoutGeometry` 边界计算以及离屏 `NSWindow` 下真实 `ChatPanelView` 渲染长中文 Markdown 与引用卡片时的视口不重叠、不裁切和滚动到底部完整可见性单元测试。
- `Sources/PaperReaderSmokeTests/main.swift`：新增 `testChatPanelMessageListLayoutAndScrollBounds()` 冒烟回归用例并接入主流程（支持 `PAPERREADER_SMOKE_ONLY=chat-layout` 单独执行）。
- `README.md`：追加本次对话布局与滚动测高修复记录及注意事项。

### 仍存在的问题与使用注意事项

1. **极矮窗口下的视口空间**：当主窗口被手动压缩至极低高度且同时挂载引用卡片、多行输入与图片预览时，顶部栏与底部输入区按固有高度优先保留，消息滚动区域会平滑压缩至剩余空间且保持严格裁剪，不会与输入框重叠；拉高窗口即可恢复常规阅读高度。
2. **命令行工具链测试限制**：若本机仅安装 Apple Command Line Tools 而未安装完整 Xcode，`Tests/PaperReaderCoreTests/ChatMessageListLayoutTests.swift` 内的 `#if canImport(XCTest)` 用例不会在 `swift test` 中实际执行，对应真实窗口渲染与布局断言通过 `swift run PaperReaderSmokeTests`（及 `PAPERREADER_SMOKE_ONLY=chat-layout`）完成验证。

</details>

<details>
<summary>🛠️ 更新记录：全面升级对话 Markdown 与 LaTeX 数学公式渲染引擎（点击展开）</summary>

### 改动概览

本次定位并全面修复了对话面板中文字与数学公式渲染异常的多类问题：

1. **升级行内公式为真正的富文本数学排版（告别纯文本 Unicode 降级乱码）**：此前行内 `$...$` / `\(...\)` 通过 `LatexInlineConverter` 扁平替换为 Unicode 上下标字符，导致非标准上下标（如 `D_{\text{train}}`、`\ell_{\text{eval}}`、`h_t^{(l)}`、`\mathbb{R}^{n \times d_k}`、`\arg\max_{p \in \mathcal{P}}`）退化为原始 `_`、`^` 或泄露 `\mathbb`、`\arg` 等未解析命令。现改为统一经由完整 LaTeX AST 解析器生成带 `STIXTwoText` 学术衬线字体（自动回退系统衬线）与真实 `baselineOffset` 上下标偏移的 `AttributedString`，并随正文/标题/表格单元格字号自适应缩放，同时增加适当行距防止上下标拥挤。
2. **升级块级公式渲染与复杂 LaTeX 语法支持**：`LatexParser` 与 `MarkdownMathBlockView` 新增对顶层多行 `\\`、`\begin{align/align*/aligned/cases/gather/equation}` 对齐网格、`\left...\right` 与矩阵/分段函数的矢量自适应伸缩括号（`MathDelimiterShape`）、自适应高度根号（`MathRadicalShape`）、`\underbrace`/`\overbrace` 水平大括号、`\arg\max`/`\arg\min`/`\operatorname*{...}`/`\limits`、`\mathbb`/`\mathcal`/`\mathfrak`、`\binom`、`\overset`/`\underset`、`\boxed`、`\tag` 及 `\label`/`\displaystyle` 静默消费的支持；`MarkdownMessageParser` 同步支持段中嵌入式 `$$...$$` 与 `\[...\]` 自动拆分为独立公式块。
3. **修复中文标点邻接加粗、行内代码样式与反引号误包裹公式问题**：新建独立行内 Markdown 解析器 `ChatInlineMarkdownParser` 与 `ChatInlineMarkdownRenderer`，解决 Apple `AttributedString(markdown:)` 在中文引号/括号（如 `**"越大越好"**`）旁加粗失效的问题，保护 `snake_case` 与货币金额（`$100`）；为普通行内代码补充柔和背景区分样式，同时安全识别并恢复模型误用反引号包裹的数学公式（如 `` `D_train` ``、`` `ℓ_eval` ``、`` `p* = argmax_p ℓ_eval(p; D)` ``、`` `p₀` ``），不影响真实工具名与路径代码；并在 `DefaultContextBuilder` 系统提示词中明确要求模型使用标准 LaTeX `$...$` / `$$...$$` 输出数学公式。

### 新增与修改文件清单

#### Presentation & Application 层
- `Sources/PaperReaderCore/Presentation/Chat/MathFormulaRenderer.swift`：重写并扩展 `LatexParser`、`LatexNode`、`LatexSymbols`、`MathTypography`、`MarkdownMathBlockView`（新增矢量伸缩括号、矢量根号、水平大括号与 `align` 网格对齐）及新增 `LatexInlineAttributedRenderer`；保持 `LatexInlineConverter` 向后兼容并修复 `\mathbb`/`\mathcal`/`\operatorname`/`\arg`/`\{`/`\}` 等转换缺陷。
- `Sources/PaperReaderCore/Presentation/Chat/ChatInlineMarkdownRenderer.swift`（新增）：实现支持中文标点邻接加粗、下划线词内保护、货币金额保护、安全链接校验、行内代码底色样式及反引号误包裹数学公式恢复的统一行内 Markdown/LaTeX 解析与 `AttributedString` 渲染器。
- `Sources/PaperReaderCore/Presentation/Chat/ChatPanelView.swift`：`MarkdownInlineContent` 改为缓存结构化 `[InlineMarkdownNode]` 并按正文/标题/表格实际字号与主题色实时生成 `AttributedString`；为对话文本块增加合理行距；`MarkdownMessageParser` 新增行内嵌入式 `$$...$$` / `\[...\]` 自动拆块与更多数学环境识别。
- `Sources/PaperReaderCore/Application/ChatUseCases/DefaultContextBuilder.swift`：在基础系统提示词中增加标准 LaTeX 输出规范，避免模型将数学公式包裹在反引号中。

#### Tests & Docs
- `Tests/PaperReaderCoreTests/ChatMarkdownMathRenderingTests.swift`（新增）：覆盖 `\arg\max`、`\mathcal`/`\mathbb`、`\limits`、多行 `\\`、`align*`、反引号误包裹公式恢复、中文标点加粗、代码标识符/货币/`snake_case` 保护及嵌入式块级公式切分单元测试。
- `Sources/PaperReaderSmokeTests/main.swift`：新增 `testChatMarkdownAndMathRendering()` 冒烟测试并接入主测试流程（支持 `PAPERREADER_SMOKE_ONLY=chat-math` 单独执行）。
- `README.md`：追加本次对话 Markdown 与 LaTeX 数学公式渲染升级记录及注意事项。

### 仍存在的问题与使用注意事项

1. **极复杂宏定义与自定义 LaTeX 宏包**：纯 Swift 离线解析器已覆盖论文阅读中绝大多数标准 AMS-LaTeX 语法（分式、根号、上下标、大型算符、矩阵、`cases`、`align`、矢量括号与常见符号），但仍不支持自定义 `\newcommand`、`\def` 或 TikZ / 化学方程式宏包，遇到未收录命令时会优雅降级显示文本而非崩溃或乱码。
2. **行内 2D 复杂分式表现**：为保证对话正文的原生文字选中、自然折行与零 WebView 性能开销，行内简单分式采用上下偏移分数斜线排版，复杂多步推导公式建议（且系统提示词已引导模型）使用独立 `$$...$$` 公式块获得完整二维堆叠分式与矩阵排版。
3. **命令行工具链测试限制**：若本机仅安装 Apple Command Line Tools 而未安装完整 Xcode，`Tests/PaperReaderCoreTests/ChatMarkdownMathRenderingTests.swift` 内的 `#if canImport(XCTest)` 用例不会在 `swift test` 中实际执行，对应解析与渲染逻辑通过 `swift run PaperReaderSmokeTests`（及 `PAPERREADER_SMOKE_ONLY=chat-math`）完成验证。

</details>

<details>
<summary>🛠️ 更新记录：历史对话标题自动总结与旧版会话标题回填（点击展开）</summary>

### 改动概览

本次解决了「历史对话」列表中同一篇论文（或同一个研究项目）下所有对话都重复显示冗长默认标题（如 `Chat about <论文全名>`、`项目对话：<项目名>`）而无法区分的问题：

1. **新会话默认标题收敛为「新对话」**：新建空白论文/项目会话不再拼接冗长论文全名或英文前缀，统一使用简洁占位标题 `新对话`。
2. **首轮对话完成自动提炼极简短标题**：在单篇阅读页与项目页首轮问答完成后，后台自动调用当前已配置 LLM（显式关闭思考模式 `thinkingEnabled: false` 以降低延迟与消耗），结合首轮问答内容提炼 6–14 个汉字（或 3–6 个英文词）的极简主题短标题并实时刷新对话栏标题与历史列表；模型未配置、离线或调用失败时自动降级为本地规则提取（自动清理 `$技能`/`@工具` 引用、客套前缀与多余标点，截图问答支持自动从回答首句或「论文截图问答」兜底）。
3. **旧版历史会话自动回填与并发保护**：加载历史会话列表时，后台自动为遗留的 `Chat about ...` / `项目对话：...` 有消息旧会话补全简洁总结标题，并将空白旧会话归一为 `新对话`；持久化采用 SQLite 事务内原子条件更新（仅在标题仍为预期默认标题时写入，且不改动 `updated_at`），确保绝不覆盖用户手动重命名，也不打乱原有时间排序。

### 新增与修改文件清单

#### Domain & Infrastructure 层
- `Sources/PaperReaderCore/Domain/Services/ChatSessionTitlePolicy.swift`（新增）：定义默认/旧版默认标题识别规则、LLM 输出清洗规范（剔除 `<think>` 块、前缀、引号、Markdown 符号与尾部标点，并按中英文视觉宽度截断）以及本地离线兜底标题提取逻辑。
- `Sources/PaperReaderCore/Domain/Repositories/ChatRepository.swift`：新增原子条件更新协议方法 `updateAutoGeneratedTitle(sessionID:title:expectedCurrentTitle:)` 及默认扩展实现以兼容既有 Mock。
- `Sources/PaperReaderCore/Infrastructure/Database/SQLiteChatRepository.swift`：在事务中实现 `updateAutoGeneratedTitle`，仅当数据库标题仍匹配预期值时更新 `title` 且保持 `updated_at` 不变。

#### Application & Container 层
- `Sources/PaperReaderCore/Application/ChatUseCases/LoadChatUseCase.swift`：将新建论文与项目会话的默认标题统一更新为 `ChatSessionTitlePolicy.defaultTitle`（`新对话`）。
- `Sources/PaperReaderCore/Application/ChatUseCases/GenerateChatSessionTitleUseCase.swift`（新增）：定义 `ChatSessionTitleGenerating` 协议与 `GenerateChatSessionTitleUseCase`，实现首轮自动标题总结、失败本地降级与历史默认标题批量回填（支持逐条回调实时刷新 UI）。
- `Sources/PaperReaderCore/AppContainer.swift`：初始化 `generateChatSessionTitleUseCase` 并注入阅读页与项目页视图层。

#### Presentation 层
- `Sources/PaperReaderCore/Presentation/Reader/ReaderViewModel.swift`、`ReaderView.swift`：接入 `generateChatSessionTitleUseCase`，首轮流式回复完成后后台自动总结标题并实时同步更新 `chatSession` 与 `chatSessions`；加载历史会话时触发旧版默认标题自动回填（自动跳过正在流式生成的当前会话）；手动重命名、删除或销毁时自动取消在途标题任务。
- `Sources/PaperReaderCore/Presentation/Projects/ProjectDetailViewModel.swift`、`ProjectDetailView.swift`：为项目级对话同步接入首轮自动总结、历史回填与任务取消清理逻辑。
- `Sources/PaperReaderCore/Presentation/Chat/ChatPanelView.swift`：为对话栏顶部当前会话标题补充完整标题悬停提示（`.help(currentSessionTitle)`）。

#### Tests & Docs
- `Tests/PaperReaderCoreTests/ChatUseCaseTests.swift`：更新新建会话默认标题断言为 `ChatSessionTitlePolicy.defaultTitle`。
- `Tests/PaperReaderCoreTests/ChatSessionAutoTitleTests.swift`（新增）：覆盖默认/旧版标题判定、标题清洗、本地兜底提取、LLM 关思考生成且保留 `updated_at`、离线降级、并发手动重命名防覆盖及旧版历史回填单元测试。
- `Sources/PaperReaderSmokeTests/main.swift`：新增 `testChatSessionAutoTitleAndLegacyBackfill()` 端到端冒烟用例并接入主测试流程（支持 `PAPERREADER_SMOKE_ONLY=chat-title` 单独执行）。
- `README.md`：追加本次历史对话标题自动总结与旧版回填更新记录及注意事项。

### 仍存在的问题与使用注意事项

1. **回填批量上限**：为避免单篇论文存在极多历史默认标题会话时一次性发起过多模型请求，单次打开历史列表的后台自动回填上限默认设为 `8` 条；若遗留会话超过 `8` 条，下次刷新或重新打开历史列表时会继续分批补全。
2. **仅首轮定题与手动修改优先**：会话一旦生成非默认标题或被用户手动重命名后，后续多轮追问不会自动覆盖已有标题，如需微调可随时点击历史条目右侧编辑图标（✎）手动重命名。
3. **命令行工具链测试限制**：若本机仅安装 Apple Command Line Tools 而未安装完整 Xcode，`Tests/PaperReaderCoreTests/ChatSessionAutoTitleTests.swift` 内的 `#if canImport(XCTest)` 用例不会在 `swift test` 中实际执行，完整端到端逻辑通过 `swift run PaperReaderSmokeTests`（及 `PAPERREADER_SMOKE_ONLY=chat-title`）完成验证。

</details>

<details>
<summary>🛠️ 更新记录：全系统 Bug 排查与用户体验逻辑全量修复（点击展开）</summary>

### 改动概览

本次对应用全链路进行了系统级缺陷与交互逻辑排查并完成分阶段修复，覆盖 MCP 生命周期、检索与上下文隔离、阅读器标签与笔记、文献库搜索与文件夹、翻译流程、浏览器连接器及运行时稳定性：

1. **MCP 生命周期与取消响应**：`MCPClient` 与 `DefaultMCPService` 为 stdio/SSE/HTTP 等待流程接入任务取消传播与子进程终止清理，并对 `reloadServers()`、`reconnectServer(id:)`、`shutdown()` 加锁串行化，消除重载与断连重连竞态。
2. **上下文排除、混合检索 RRF 与 Embedding 凭据隔离**：`DefaultContextBuilder` 与 `DefaultLLMToolExecutor` 严格尊重项目来源排除配置（包含项目笔记与文献工具调用）；`RetrievePaperTextChunksUseCase` 修复纯向量命中被词法邻近/权重双倍放大的 RRF 排序偏差，`EnsurePaperRAGIndexUseCase` 对任务取消直接向上抛出而非静默回退哈希向量；`LoadEmbeddingSettingsUseCase`、`SaveEmbeddingSettingsUseCase`、`ConfigurableTextEmbeddingProvider` 与 `EmbeddingSettingsView` 按服务商槽位隔离钥匙串 API Key 并支持显式清除。
3. **阅读器标签、框选截图、内置 Skill 笔记与瞬态提示**：
   - 修复 `RegionSnapshotBridgeView` 在多标签页或阅读页+项目页同屏场景下的截图作用域混淆，通过 `snapshotScopeID`、`accessibilityIdentifier`、窗口与可见性校验精确定位当前区域；
   - 支持内置 `$技能` 模板在阅读器笔记侧栏展示与 `resolveSkill(id:)` 兜底，`notesPanel` 流式 Skill 横幅置顶显示，生成前先落盘当前笔记编辑，退出时正确刷写草稿；
   - 修复书签/批注提示横幅不自动消失的问题，改为统一 `showTransientNotice`，`saveMessageToCurrentNote` / `onSaveToNote` 改为真实返回 `Bool` 的异步保存，后台标签页异常弹窗增加 `isActiveTab` 门控；
   - `ReaderTab` 与 `AppRoute.reader(tabID:)` 使用稳定 `tab.id` 与 `isPrimaryAttachment` 区分同论文主 PDF 与附件，修复 `pageCount == 0` 时外部页码预跳转丢失、同论文跨附件引用跳转、`syncRequestedProjectContext(nil)` 清空残留上下文及论文元数据/附件跨视图同步问题。
4. **文献库并发刷新、文件夹子树与排序**：`LibraryViewModel` 新增 `refreshRequestToken` 与 `filterTask` 取消及陈旧响应丢弃；`FolderTreeViewModel.movePaper` 与重命名增加中间子树关联清理、Focus/Esc/失焦提交及错误绑定展示（`FolderTreeView`、`RootView`）；`SearchLibraryUseCase` 修复 `.lastOpenedDesc` 使近期打开过的论文始终排在从未打开过的论文之前。
5. **翻译协议透传、回退配置与子进程异步退出**：`TranslationSettings`、`SaveTranslationSettingsUseCase`、`ImportTranslationLLMConfigUseCase`、`TranslationSettingsViewModel`、`TranslationSettingsView`、`LLMTranslationProvider` 完整保留 `llmAPIProtocol`（支持 OpenAI Responses API）；`LLMBatchDocumentTranslationEngine` 与 `BabelDOCPDFTranslationEngine` 在专用配置模型名为空时自动回退默认聊天 `ModelProfile`；`BabelDOCPDFTranslationEngine` 剥离存储路径前置 UUID 前缀并用 `NaturalLanguage` 识别德语/日语等非英文源语言（保持中文->简体中文回退兼容性）；`waitForTermination(on:)` 改用 `terminationHandler` 异步收割子进程避免阻塞 Swift 并发协作线程池。
6. **浏览器连接器端口冲突检测与 Chrome 插件端口选择**：`LocalBrowserConnectorHTTPServer` 禁用 `allowLocalEndpointReuse`（避免 `SO_REUSEPORT` 允许端口重复绑定），重构 `restartAndVerify(port:)` 在候选端口绑定 `.ready` 之前保留旧端口监听、统一 `stateUpdateHandler` 时序并将 `.waiting(.posix(.EADDRINUSE/.EACCES/.EADDRNOTAVAIL))` 立即判为失败以零停机回滚；`BrowserConnectorSettingsView` 订阅 `.paperReaderBrowserConnectorDidChange` 实时刷新并修正状态徽标色调；`ChromeExtension/PaperReaderConnector` 增加 `"storage"` 权限与弹窗端口选择保存能力。
7. **应用终止刷写、PDF.js 大文件与解析器/流式细节**：`AppContainer` 新增 `registerBeforeTerminateFlush` / `flushPendingStateBeforeTerminate`，在 `PaperReaderApp` 终止前异步限时刷写 `ReaderView` 与 `ProjectDetailView` 未落盘状态；`PDFJSRuntimeService` 将 `/current.pdf` 读取上限提升至 512 MB（`UInt64`）；`LatexParser.parseSequence` 修复遇到顶层孤立 `}` 提前截断公式的问题；`MiniMaxLLMProvider` 的 `MiniMaxStreamState` 改为累加各分片 `reasoning_details`；`MacOSAppUpdateInstallService.runProcess` 改为并发排空标准输出/错误管道并支持任务取消终止进程。
8. **专项回归测试与头部注释规范**：补充 `SystemBugfixRegressionTests` 与 `PaperReaderSmokeTests`（`testSystemBugfixRegressions`），并为本轮新增与改动源码统一核验/补齐文件头说明注释。

### 本轮新增与修改文件清单

#### App 与 Container
- `Sources/PaperReader/PaperReaderApp.swift`
- `Sources/PaperReaderCore/AppContainer.swift`

#### Domain & Application
- `Sources/PaperReaderCore/Domain/Entities/Translation.swift`
- `Sources/PaperReaderCore/Application/PaperUseCases/PaperTextIndexUseCases.swift`
- `Sources/PaperReaderCore/Application/PaperUseCases/GeneratePaperNoteWithSkillUseCase.swift`
- `Sources/PaperReaderCore/Application/PaperUseCases/SearchLibraryUseCase.swift`
- `Sources/PaperReaderCore/Application/ChatUseCases/DefaultContextBuilder.swift`
- `Sources/PaperReaderCore/Application/ChatUseCases/DefaultLLMToolExecutor.swift`
- `Sources/PaperReaderCore/Application/SettingsUseCases/EmbeddingSettingsUseCases.swift`
- `Sources/PaperReaderCore/Application/SettingsUseCases/TranslationSettingsUseCases.swift`
- `Sources/PaperReaderCore/Application/TranslationUseCases/ImportTranslationLLMConfigUseCase.swift`

#### Infrastructure
- `Sources/PaperReaderCore/Infrastructure/MCP/MCPClient.swift`
- `Sources/PaperReaderCore/Infrastructure/MCP/DefaultMCPService.swift`
- `Sources/PaperReaderCore/Infrastructure/Embedding/ConfigurableTextEmbeddingProvider.swift`
- `Sources/PaperReaderCore/Infrastructure/LLM/LLMTranslationProvider.swift`
- `Sources/PaperReaderCore/Infrastructure/LLM/MiniMaxLLMProvider.swift`
- `Sources/PaperReaderCore/Infrastructure/Translation/DocumentTranslationEngines.swift`
- `Sources/PaperReaderCore/Infrastructure/Translation/BabelDOCPDFTranslationEngine.swift`
- `Sources/PaperReaderCore/Infrastructure/Connector/LocalBrowserConnectorHTTPServer.swift`
- `Sources/PaperReaderCore/Infrastructure/PDF/PDFJSRuntimeService.swift`
- `Sources/PaperReaderCore/Infrastructure/Update/MacOSAppUpdateInstallService.swift`

#### Presentation
- `Sources/PaperReaderCore/Presentation/Shell/AppCommands.swift`
- `Sources/PaperReaderCore/Presentation/Shell/RootView.swift`
- `Sources/PaperReaderCore/Presentation/Reader/ReaderViewModel.swift`
- `Sources/PaperReaderCore/Presentation/Reader/ReaderView.swift`
- `Sources/PaperReaderCore/Presentation/Reader/PDFReaderRepresentable.swift`
- `Sources/PaperReaderCore/Presentation/Reader/DarkPDFJSReaderRepresentable.swift`
- `Sources/PaperReaderCore/Presentation/Library/LibraryView.swift`
- `Sources/PaperReaderCore/Presentation/Library/LibraryViewModel.swift`
- `Sources/PaperReaderCore/Presentation/Library/FolderTreeViewModel.swift`
- `Sources/PaperReaderCore/Presentation/Library/FolderTreeView.swift`
- `Sources/PaperReaderCore/Presentation/Projects/ProjectDetailView.swift`
- `Sources/PaperReaderCore/Presentation/Chat/ChatPanelView.swift`
- `Sources/PaperReaderCore/Presentation/Chat/MathFormulaRenderer.swift`
- `Sources/PaperReaderCore/Presentation/Settings/EmbeddingSettingsView.swift`
- `Sources/PaperReaderCore/Presentation/Settings/TranslationSettingsViewModel.swift`
- `Sources/PaperReaderCore/Presentation/Settings/TranslationSettingsView.swift`
- `Sources/PaperReaderCore/Presentation/Settings/BrowserConnectorSettingsView.swift`

#### Chrome 浏览器扩展
- `ChromeExtension/PaperReaderConnector/manifest.json`
- `ChromeExtension/PaperReaderConnector/popup.html`
- `ChromeExtension/PaperReaderConnector/popup.css`
- `ChromeExtension/PaperReaderConnector/popup.js`

#### Tests & Docs
- `Tests/PaperReaderCoreTests/SystemBugfixRegressionTests.swift`（新增）
- `Sources/PaperReaderSmokeTests/main.swift`（新增 `testSystemBugfixRegressions()` 与 `PAPERREADER_SMOKE_ONLY=bugfix-regressions`）
- `README.md`

### 验证结果

- `swift build`：编译通过（退出码 `0`，耗时 `3.24s`）。
- `swift test`：`PaperReaderCoreTests` 与 `PaperReaderPackageTests` 编译链接通过（退出码 `0`，耗时 `2.60s`）。由于本机仅安装 Apple Command Line Tools 而未安装完整 Xcode，`#if canImport(XCTest)` 块未由 `swift test` 直接执行，全部对应断言已同步纳入 `PaperReaderSmokeTests` 运行验证。
- `swift run PaperReaderSmokeTests`：全量冒烟测试通过（退出码 `0`，输出 `· 系统级 Bug 与逻辑修复专项回归冒烟检查通过` 与 `PaperReader smoke tests passed.`；其中微软翻译线上连通性与真实引擎端到端测试因未设置 `PAPERREADER_MICROSOFT_LIVE=1` / `PAPERREADER_ENGINE_E2E=1` 按预期跳过）。

### 仍存在的问题与使用注意事项

1. **Chrome 扩展需手动重新加载**：由于 `ChromeExtension/PaperReaderConnector/manifest.json` 新增了 `"storage"` 权限且弹窗新增了本地端口设置界面，已以「已解压的扩展程序」加载插件的用户需在 Chrome 地址栏打开 `chrome://extensions` 并点击该扩展的刷新（Reload）按钮后，新权限与端口配置界面才会生效。
2. **完整 XCTest 运行环境**：在未安装完整 Xcode、仅安装 Apple Command Line Tools 的环境下，`Tests/PaperReaderCoreTests/SystemBugfixRegressionTests.swift` 中的 `XCTestCase` 用例仅进行编译验证，运行时逻辑以 `swift run PaperReaderSmokeTests`（或 `PAPERREADER_SMOKE_ONLY=bugfix-regressions swift run PaperReaderSmokeTests`）为准；在完整 Xcode 环境下可执行 `swift test --filter SystemBugfixRegressionTests`。

</details>
