# 原生界面预览 / Native UI previews

在 macOS 的图形会话中，从项目根目录运行 `make previews`。两个可复现的截图工具分别在 `Scripts/PanelPreview.swift` 和 `Scripts/SettingsPreview.swift`；它们使用示例数据，不运行修复或访问订阅。

输出目录 `docs/screenshots/` 包含浅色和深色面板、地区受限面板与设置页。`make icon` 生成 `Resources/AppIcon.icns` 和 `docs/icon-1024.png`。这些预览已在本机 macOS 的 0.3 源码上生成；它们使用示例数据，不代表真实登录项授权、通知送达或 Clash 重启已经验收。

Run `make previews` from the project root in a macOS graphical session to render light and dark native panels with sample data. Preview generation is not a live network or node-switch test.
