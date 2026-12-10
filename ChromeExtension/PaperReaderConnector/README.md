# 不读论文 Connector

这是一个可单独安装的 Chrome 扩展原型，用来把当前页面识别到的 PDF 论文保存到 macOS 客户端。

## 安装

1. 打开 Chrome 的 `chrome://extensions/`。
2. 打开“开发者模式”。
3. 选择“加载已解压的扩展程序”。
4. 选择本目录：`ChromeExtension/PaperReaderConnector`。

## 使用

1. 先启动“不读论文”客户端。
2. 在论文详情页、arXiv abstract 页或 PDF 页面点击扩展按钮。
3. 点击“保存论文”。

扩展会把页面元数据和 PDF 地址发送到 `http://127.0.0.1:23192/connector/savePaper`，实际下载、落盘和入库由客户端完成。
