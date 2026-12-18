# Changelog

## 0.3.0 — 2026-12-18 (local macOS acceptance passed)

- **Built-in node switching for Clash Verge Rev**: the 「换节点」 button no longer depends on files outside the app. It now uses a native Swift engine that checks the current exit, scans every node of the policy group with isolated mihomo cores, speed-tests clean nodes, switches, verifies, and persists the choice (backing up `profiles.yaml` to `profiles.yaml.linkcheck.bak` first).
- **Custom command mode** for other proxy clients: run any shell command, summarize its output in the panel, and save the full log to `~/Library/Application Support/LinkCheck/last-fix.log`.
- **Settings window**: language (System / 简体中文 / English), launch at login, refresh interval (30/60/120/300 s), show or hide the Antigravity probe, notifications when a status degrades, node-fix mode, copy diagnostics, open last node-fix log.
- **Row interaction**: click a platform row to open its website.
- **Packaging**: universal binary (arm64 + x86_64), app icon, GitHub Actions CI and release workflows, Apache 2.0 license, bilingual README.

## 0.2.0 — 2026-12-17

- Added Antigravity connectivity row: unauthenticated `loadCodeAssist` request (HTTP 401 = reachable) plus NotebookLM no-redirect region check.
- Added the 「换节点」 button under Antigravity when it reports region blocked or connection failed.
- Probe timeout raised to 8 s request / 10 s resource to tolerate the slow Antigravity endpoint.
- Expanded the core test suite.

## 0.1.0

- Initial menu bar monitor: internet controls (Apple, Cloudflare) and ChatGPT, Claude, Gemini public entry checks; 60-second polling; path-change and wake refresh; manual refresh (⌘R) and quit (⌘Q).
