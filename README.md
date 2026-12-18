# 链路 · LinkCheck

macOS 菜单栏网络诊断工具。当一个 AI 网站打不开时，先看是公网连不上、站点返回了限制，还是只有 Antigravity 的地区检查异常。无需账号、API Key 或第三方库。 [English](#english)

## 版本与安装

| 版本 | 交付状态 | 换节点方式 |
| --- | --- | --- |
| 0.2.0 | 之前已在 Apple Silicon 上构建并实测；当前仓库不包含旧版 ZIP | 调用本机另行安装的 `ClashNodeTools/run.sh`，不是独立分发的修复器 |
| 0.3.0 | [已发布](https://github.com/yu4hhh/linkcheck-macos/releases/tag/v0.3.0)；本机 macOS 验收已通过，真实登录项、通知和 Clash 重启流程仍需单独验证 | 内置 Clash Verge Rev 修复器，也可选择自定义命令或关闭 |

下载最新版 [LinkCheck-macOS-universal.zip](https://github.com/yu4hhh/linkcheck-macos/releases/download/v0.3.0/LinkCheck-macOS-universal.zip)，解压后把「链路.app」拖到「应用程序」。应用没有 Dock 主窗口，打开后点击菜单栏图标。仅需监测时不用安装 Clash。构建使用临时签名，未经 Apple 公证；请仅安装可信来源的包。如果不能确认来源，请从源码构建，不要关闭系统安全保护。

使用你已有的 0.2 压缩包：解压，把「链路.app」拖到「应用程序」，打开后点击菜单栏图标。应用没有 Dock 主窗口。仅需监测时不用安装 Clash。构建使用临时签名，未经 Apple 公证；请仅安装可信来源的包。如果不能确认来源，请从源码构建，不要关闭系统安全保护。

## 面板怎么读

- **互联网**：并行检查 Apple 的 `captive.apple.com`（预期 200）和 Cloudflare 的 `cp.cloudflare.com`（预期 204）。两个都没通过，表示公网未确认，不一定是本地断网。
- **ChatGPT、Claude、Gemini**：向三个公开入口发送 HTTPS `HEAD`，不跟随重定向。面板显示原始状态码和耗时；403 或 429 表示服务器有响应，不等同于断网。
- **Antigravity**：并行检查未登录的 `loadCodeAssist` 接口和 NotebookLM 重定向。401 通常表示已连到接口；`location=unsupported` 是 Google 地区限制的**间接信号**，不是账户资格判定。所有绿色结果都不能保证登录成功、模型可用或配额充足。

**0.3 源码中的操作**：点击平台行打开网站；⌘R 立即检测；⌘, 打开设置。可选择跟随系统、中文或英文，修改检查间隔（30／60／120／300 秒），关闭 Antigravity 探测，开启登录启动或状态变差通知。通知默认关闭。设置里的「复制诊断」包含状态与设置摘要，不包含自定义命令文本。

## 换节点会改动什么？

定时检测不会切换节点。只有点击 Antigravity 行的「换节点」才会运行修复。

- **自动**：面向 macOS 上使用规则模式和默认配置结构的 Clash Verge Rev。读取本地运行配置，检查当前节点；若已正常，会尝试断开匹配的旧 Antigravity 连接。需要更换时，用临时 mihomo 内核测试策略组内的候选节点，向 Google 端点发请求并对可用节点测速。节点数量、超时和下载流量都会影响耗时。最终切换和重启可能短暂中断其他网络连接。
- **保存与回退**：使用控制器切换后，会请求 Clash Verge 正常退出；不强退。写回 `profiles.yaml` 前先备份为同目录的 `profiles.yaml.linkcheck.bak`。保存后重新打开并复查。若自动回退时发现文件已不再匹配本次写入的内容，保留现状，不用旧备份覆盖。发生错误时先查看日志并在 Clash 中确认实际选中的节点。
- **自定义命令**：由 `/bin/sh -c` 以当前用户的权限执行，只填写自己了解并信任的命令。可选择**关闭**，只保留监测。

最近一次修复日志位于 `~/Library/Application Support/LinkCheck/last-fix.log`。监测不保存历史，也不上传遥测。但探测目标会收到正常网络请求；修复日志可能包含节点名称或自定义脚本输出，配置备份可能包含订阅凭据。**不要将配置、备份或未经检查的原始日志上传 GitHub。**

## 从源码构建与验收

在 macOS 14+、安装 Swift 6 的 Xcode 或 Command Line Tools 后，从项目根目录运行：

```bash
make verify-release
```

该目标运行离线测试、生成浅色／深色原生 UI 预览、构建通用 ZIP，并在临时目录解压检查 App 的版本、图标、签名及 arm64／x86_64 两个架构。当前源码已在本机 macOS 上通过这套验收命令，但这不是完整的真实环境集成测试。成功后安装包和 `SHA256SUMS.txt` 位于 `dist/`；截图位于 `docs/screenshots/`。只做开发可分别运行 `make test`、`make run` 或 `make previews`。预览使用示例数据，不需要连接真实订阅。

GitHub [CI](.github/workflows/ci.yml) 使用同一验收目标。[发布工作流](.github/workflows/release.yml) 只会在版本标签与 App 版本一致、验收通过后创建 Release。首次公开发布前，还应在真实 Mac 上核对通知与登录项授权，并使用可恢复的 Clash 测试配置验证换节点和重启失败的情况。

## English

LinkCheck is a native macOS menu bar tool that distinguishes an unreachable network from a responding but restricted AI endpoint. It probes Apple and Cloudflare as internet controls and the public entry points of ChatGPT, Claude, Gemini and Antigravity. An unauthenticated 401 can confirm that the Antigravity backend responds. A NotebookLM redirect can suggest a regional restriction, but neither test establishes account eligibility or signed-in functionality.

**Release status:** 0.3.0 is available as [LinkCheck-macOS-universal.zip](https://github.com/yu4hhh/linkcheck-macos/releases/download/v0.3.0/LinkCheck-macOS-universal.zip). Its local macOS acceptance build has passed, while live login-item, notification and Clash restart flows still need separate validation. Builds are ad-hoc signed, not notarized. 0.2.0 was built and tested on Apple Silicon, but its old ZIP is not included in this source repository. If you already have `LinkCheck-macOS-arm64.zip`, unzip it, move `链路.app` to Applications and use its menu bar icon. Monitoring needs no proxy client; this older version’s switch button requires a separately installed local script.

The 0.3 source adds Chinese/English settings, configurable checks, launch at login, opt-in degradation alerts, browser shortcuts, diagnostics, and three node-switch modes: built-in Clash Verge Rev, a trusted custom shell command, or off. Periodic monitoring never switches nodes. Clicking the action can run multiple local test cores, download speed-test data, change the active proxy and briefly interrupt connections. The native fixer requests a normal quit, backs up `profiles.yaml` before writing and checks the choice again after restart. Inspect the latest local log and the actual selection if verification fails. Do not post proxy profiles, backups or unredacted logs in public issues.

**Build and verify:** run `make verify-release` on macOS 14+ with Swift 6. The current source passes this local acceptance command. On success, find the ZIP and SHA-256 checksum in `dist/`, and light/dark UI previews under `docs/screenshots/`. CI and tagged releases use the same check. The release check does not exercise real login-item approval, notification delivery, or the live Clash restart; validate those separately before distributing 0.3.

[Changelog](CHANGELOG.md) · [Apache License 2.0](LICENSE)
