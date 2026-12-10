# macOS 打包与自动发布说明

本项目以 SwiftPM 为主工程入口。发布脚本会构建 `PaperReader` release 可执行文件，组装为用户提供双击/拖曳安装的 `不读论文.app` 与 `.dmg` 镜像。

## 自动构建与 GitHub Release（推荐）

仓库已配置 `.github/workflows/release.yml`：

1. 推送形如 `v0.2.0` 的语义化版本标签（或在 GitHub Actions 页面手动触发 `workflow_dispatch`）。
2. 工作流将在 `macos-15` Runner 上依次执行：
   - `swift run PaperReaderSmokeTests` 冒烟门禁；
   - `VERSION=<version> CREATE_DMG=1 CREATE_ZIP=0 scripts/package_macos_app.sh` 打包 `.dmg`；
   - 静默挂载 `.dmg` 校验 `不读论文.app` 内部可执行文件及 `CFBundleShortVersionString`；
   - 生成 `SHA256SUMS.txt` 并自动发布至 GitHub Releases。

客户端启动后会自动查询 `PotatoBoy-MMY/Unread` 的最新正式 Release。当云端版本高于本地版本时，侧边栏底部将显示「下载更新」胶囊按钮，点击后会在应用内完成下载、SHA-256 与签名校验，并在确认重启后无感替换当前 `.app`。

## 本地手动打包

```bash
VERSION=0.1.0 CREATE_DMG=1 scripts/package_macos_app.sh
```

默认输出：

- `dist/macos/不读论文.app`
- `dist/macos/PaperReader-macos-0.1.0-<arch>.dmg`（内含 `不读论文.app` 与 `Applications` 快捷方式）

未设置 `CODE_SIGN_IDENTITY` 时，脚本默认使用 ad-hoc 签名；若需公开发布且避免 Gatekeeper 拦截，可配置 Apple Developer ID 签名与公证凭证：

```bash
CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARYTOOL_PROFILE="paperreader-notary" \
VERSION=0.1.0 \
CREATE_DMG=1 \
scripts/package_macos_app.sh
```

`NOTARYTOOL_PROFILE` 需要提前写入本机 Keychain：

```bash
xcrun notarytool store-credentials paperreader-notary --apple-id "<apple-id>" --team-id "<team-id>" --password "<app-specific-password>"
```

任何情况下都不得把 Apple ID、Team Secret 或应用专用密码写入仓库或文档。
