# 全文翻译引擎（BabelDOC / PDFMathTranslate-next 内核）

## 1. 目标与取舍

旧实现是「PDFKit 抽文本块 → 逐块调用翻译 → 用译文覆盖原文坐标」。它能跑通，但版面还原能力有上限：
段落无法重排、公式与图表位置会被覆盖、跨栏段落被拆碎、字体与行距无法匹配。

本轮改为**直接复用上游内核**，不自研排版算法：

| 方案 | 结论 | 原因 |
| --- | --- | --- |
| 用 Swift 重写版面分析 + 段落重排 | 否决 | 等价于重写 BabelDOC，工作量与质量都不现实 |
| 把 Python 运行时链接进 App | 否决 | 进程内嵌解释器会带来体积、签名、崩溃隔离问题 |
| **独立子进程托管上游引擎** | 采用 | 质量与上游一致；崩溃不影响主进程；可独立升级 |

## 2. 架构

```
ReaderView / Settings
        │
TranslatePaperFullTextUseCase        （Application：选择引擎、导入附件）
        │
PDFFullTextTranslationEngineProviding （Domain：协议）
        │
BabelDOCPDFTranslationEngine          （Infrastructure：进程托管）
        │  JSON Lines over stdout
pdf_translate_sidecar.py              （Resources：协议适配层）
        │
babeldoc.format.pdf.high_level.async_translate
        │
DocLayout-YOLO 版面分析 + 段落重排 + 字体嵌入
```

关键点：

- 上游 `BabelDOC` 的 API 被官方标记为 internal，因此 sidecar 只依赖 `pdf2zh_next.high_level.create_babeldoc_config`
  与 `babeldoc...async_translate` 两个入口，并在 `requirements.txt` 中锁死版本（`pdf2zh-next==2.8.2`）。
- sidecar 不走 `pdf2zh_next` 的调试分支，避免生成 `*.decompressed.pdf`（单篇可达数百 MB）。
- 引擎不可用时自动回退到旧的基础排版路径，功能不会整体不可用。

## 3. 协议（stdout，每行一个 JSON）

```jsonc
{"v":1,"event":"ready","engine":"OpenAI","input_pdf":"...","output_dir":"..."}
{"v":1,"event":"stage","stage":"Parse Page Layout","label":"分析页面版面","progress":0.0}
{"v":1,"event":"progress","stage":"Translate Paragraphs","label":"翻译正文","progress":42.5,"detail":"12/30"}
{"v":1,"event":"log","level":"warning","message":"..."}
{"v":1,"event":"result","dual_pdf":"/path/a.dual.pdf","mono_pdf":"/path/a.mono.pdf","seconds":24.1}
{"v":1,"event":"failed","kind":"RetryError","message":"谷歌翻译接口返回 429…"}
```

任务通过 0600 权限的临时 JSON 文件传入，API Key 不出现在命令行参数里。

## 4. 安装与运行时

引擎安装在 `~/Library/Application Support/PaperReader/Engines/pdf2zh-venv`，不进入仓库：

1. **首次启动自动后台静默安装**：主窗口加载后，`PDFTranslationEngineManager` 会检查引擎状态；若尚未就绪且未设置 `PAPERREADER_DISABLE_AUTO_ENGINE_INSTALL=1`，自动在后台静默安装（单飞去重，关闭设置页不中断，安装期间全文翻译自动回退基础排版路径，失败不弹窗打扰用户，在「设置 → 翻译」可查看进度或手动重试）。
2. **免装 Python / uv 自动引导**：优先复用托管目录 `Engines/bin/uv` 或本机已安装的 `uv` / `python3.12`；若系统完全无 Python/uv，客户端自动下载独立 `uv` 二进制至 `Engines/bin/uv`（主通道 GitHub Releases 附 `.sha256` 校验，失败自动回退清华/阿里云 PyPI Simple 镜像 wheel + `#sha256` 校验），随后通过 `uv venv --python 3.12` 创建虚拟环境（必要时回退 `UV_PYTHON_INSTALL_MIRROR=https://registry.npmmirror.com/-/binary/python-build-standalone`）。
3. **安装依赖与国内镜像回退**：安装 `requirements.txt`（`pdf2zh-next==2.8.2`、`bitstring<5`），默认源失败时自动依次回退清华与阿里云 PyPI 镜像。
4. **下载版面模型与字体**：ModelScope → HF-Mirror → HuggingFace 依次回退，并用 SHA3-256 校验。
5. **写入就绪标记**：全部自检完成后写入 `.paperreader-engine-ready` 标记文件，`status()` 据此秒级返回「已就绪」。

已知上游坑：`bitstring 5.x` 移除了 `BitStream`，不锁版本会在新环境直接 `ImportError`。

## 5. 翻译服务映射

「设置 → 翻译 → 默认翻译方式」支持三档：

| 应用内选项 | sidecar 引擎 | 说明 |
| --- | --- | --- |
| 谷歌翻译 | `GoogleSettings` | 免费接口，无需配置；高频调用会被 429 限流，部分地区需代理 |
| 微软翻译 | 本地桥接 (`_BingWebTranslator` / `_AzureTranslator`) | 默认走 `cn.bing.com` 国内接口免密钥可用；选填 Azure F0 密钥后可走官方 v3 接口，VPN 内外均稳定 |
| LLM | `OpenAISettings` | 复用「本地 API 与模型」里的 Base URL / 模型名 / Keychain 中的 Key |

选择 LLM 时，设置页可直接点「从模型档案导入…」：读取已配置档案的 Base URL、模型名与温度，
并把密钥从模型账号复制到翻译专用账号（`PaperReader.Translation / translation-llm-api-key`），
不需要重新输入一遍。

## 6. 输出

- `<标题>（双语对照）.pdf`：原文与译文左右并排，默认主产物。
- `<标题>（纯译文）.pdf`：仅译文页，作为附属附件一并导入。

两份文件都作为 `supplementary` 附件保存，原文 PDF 不变。

## 7. 已知限制

- **谷歌免费接口限流**：连续翻译会返回 429。已把错误翻译成可执行的中文提示，建议改用 LLM。
- **扫描件**：无文本层时上游需要 OCR 兜底，目前未开启 `auto_enable_ocr_workaround`。
- **首次安装耗时**：依赖 + 模型约数百 MB，取决于网络，通常 2–5 分钟。
- **磁盘**：单篇翻译的中间产物在临时目录，结束后整体删除；上游若残留 `*.decompressed.pdf` 会被清理。

## 8. 许可证

BabelDOC 与 PDFMathTranslate-next 均为 **AGPL-3.0**。

本仓库与发布产物仅包含协议适配脚本，**不内置、不复制也不分发上游 BabelDOC 二进制或源码**；客户端首次启动后会在后台自动引导并在用户本机安装至 `~/Library/Application Support/PaperReader/Engines/pdf2zh-venv`。

## 9. 排障

| 现象 | 排查 |
| --- | --- |
| 设置页显示「未安装」或「安装失败」 | 首次启动自动安装可能因离线中断；联网后在「设置 → 翻译」点「重试安装」或「安装高质量排版引擎」即可（无需手动装 Python / uv） |
| 希望禁用启动自动安装 | 启动前设置环境变量 `PAPERREADER_DISABLE_AUTO_ENGINE_INSTALL=1` |
| 显示「需要修复」 | 运行时存在但缺标记文件，重新安装即可 |
| 翻译报 429 | 谷歌接口限流，改用 LLM 或稍后重试 |
| 翻译报 401 | Keychain 中的 Key 与「本地 API 与模型」不一致 |
| 长时间停在「下载版面模型」 | 检查 ModelScope / HF-Mirror 连通性，或手动预热后重试 |

手动验证（不依赖 UI）：

```bash
PAPERREADER_ENGINE_E2E=1 swift run --disable-sandbox PaperReaderSmokeTests
```
