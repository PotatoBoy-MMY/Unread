# 不读论文 Connector

这是一个可单独安装的 Chrome 扩展，用来把当前页面识别到的 PDF 论文保存到 macOS 客户端，并支持像 Zotero Connector 一样快速选择保存文件夹。

## 安装

1. 打开 Chrome 的 `chrome://extensions/`。
2. 打开“开发者模式”。
3. 选择“加载已解压的扩展程序”。
4. 选择本目录：`ChromeExtension/PaperReaderConnector`。

> 若代码更新后扩展界面未刷新，请前往 `chrome://extensions/` 点击对应扩展卡片右下角的刷新按钮（↻）重新加载。

## 使用

1. 先启动“不读论文”客户端。
2. 在论文详情页、arXiv abstract 页或 PDF 页面点击扩展按钮。
3. 在「保存到」下拉框中直接搜索并选择目标文件夹（默认会自动选中上一次保存所使用的文件夹；若该文件夹已被删除或上次保存在根目录，则回退为「全部论文」）。
4. 点击“保存论文”完成下载与入库；保存后在弹窗未关闭前切换「保存到」文件夹，可即时将该论文移动到新文件夹并更新默认记忆。

## 本地服务接口

扩展默认连接 `http://127.0.0.1:23192`，主要接口如下：

- `GET /connector/ping`：检测本机客户端连通性。
- `GET /connector/folders`：获取扁平化的层级文件夹列表及上一次保存使用的 `lastFolderID`。
- `POST /connector/savePaper`：提交页面元数据、PDF 地址与目标 `folderID`，由客户端完成下载、入库及记住本次保存文件夹。
- `POST /connector/assignFolder`：在保存后即时切换已入库论文的文件夹归属，并同步更新最近使用的文件夹记忆。
