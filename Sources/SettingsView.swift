import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    let diagnostics: () -> String
    var versionOverride: String? = nil

    @Environment(\.colorScheme) private var scheme
    @State private var launchAtLoginError: String?
    @State private var notificationsDenied = false
    @State private var copied = false

    private var l: Localizer { settings.loc }

    private var card: Color {
        scheme == .dark ? Color(red: 0.15, green: 0.15, blue: 0.16)
            : Color(red: 0.965, green: 0.97, blue: 0.975)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                generalSection
                platformsSection
                notificationsSection
                nodeFixSection
                diagnosticsSection
                footer
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 500, height: 640)
        .background(scheme == .dark ? Color(red: 0.11, green: 0.11, blue: 0.12) : Color.white)
        .onAppear {
            guard settings.notificationsEnabled else { return }
            Task { @MainActor in
                let granted = await Notifier.shared.requestAuthorization()
                notificationsDenied = !granted
                if !granted { settings.notificationsEnabled = false }
            }
        }
    }

    private var header: some View {
        let version = versionOverride ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")
        return VStack(alignment: .leading, spacing: 3) {
            Text(l.t("链路设置", "LinkCheck Settings")).font(.system(size: 20, weight: .bold))
            Text(l.t("版本 \(version) · 菜单栏 AI 链路监测", "Version \(version) · menu bar AI connectivity monitor"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10, content: content)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(card, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func caption(_ text: String, warning: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(warning ? Color.orange : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var generalSection: some View {
        section(l.t("通用", "General")) {
            HStack {
                Text(l.t("语言", "Language"))
                Spacer()
                Picker("", selection: $settings.language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(languageName(language)).tag(language)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 250)
            }

            HStack {
                Text(l.t("自动检测间隔", "Check interval"))
                Spacer()
                Picker("", selection: $settings.refreshInterval) {
                    ForEach(AppSettings.refreshChoices, id: \.self) { seconds in
                        Text(intervalName(seconds)).tag(seconds)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 140)
            }

            Toggle(l.t("登录时自动启动", "Launch at login"), isOn: Binding(
                get: { settings.launchAtLogin },
                set: { enabled in
                    if let error = settings.setLaunchAtLogin(enabled) {
                        launchAtLoginError = l.t("无法更改登录项：\(error)", "Could not change the login item: \(error)")
                    } else {
                        launchAtLoginError = nil
                    }
                }
            ))
            if let launchAtLoginError {
                caption(launchAtLoginError, warning: true)
            }
        }
    }

    private var platformsSection: some View {
        section(l.t("检测目标", "Targets")) {
            Toggle(l.t("显示 Antigravity 行", "Show Antigravity row"), isOn: $settings.showAntigravity)
            caption(l.t("关闭后不再请求 Antigravity 的接口，也不把它计入菜单栏状态。",
                        "When off, LinkCheck stops probing Antigravity and ignores it in the menu bar status."))
        }
    }

    private var notificationsSection: some View {
        section(l.t("通知", "Notifications")) {
            Toggle(l.t("状态变差时通知", "Notify when a status degrades"), isOn: Binding(
                get: { settings.notificationsEnabled },
                set: { enabled in
                    if enabled {
                        settings.notificationsEnabled = true
                        Task { @MainActor in
                            let granted = await Notifier.shared.requestAuthorization()
                            if !granted {
                                settings.notificationsEnabled = false
                                notificationsDenied = true
                            } else {
                                notificationsDenied = false
                            }
                        }
                    } else {
                        settings.notificationsEnabled = false
                        notificationsDenied = false
                    }
                }
            ))
            caption(l.t("某个 AI 平台从正常变为受限或失败，或互联网断开时发送系统通知；恢复时不打扰。",
                        "Sends a system notification when an AI platform turns limited or fails, or internet access drops. No alerts on recovery."))
            if notificationsDenied {
                caption(l.t("未获得通知权限，请在系统设置 › 通知 中允许「链路」。",
                            "Notifications are not allowed. Allow LinkCheck in System Settings › Notifications."),
                        warning: true)
            }
        }
    }

    private var nodeFixSection: some View {
        section(l.t("换节点", "Node switching")) {
            Picker("", selection: $settings.nodeFixMode) {
                Text(l.t("自动（Clash Verge）", "Automatic (Clash Verge)")).tag(NodeFixMode.automatic)
                Text(l.t("自定义命令", "Custom command")).tag(NodeFixMode.command)
                Text(l.t("关闭", "Off")).tag(NodeFixMode.off)
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            switch settings.nodeFixMode {
            case .automatic:
                caption(l.t("内置 Clash Verge Rev 修复：检查当前节点；被 Google 判为不支持地区或连不上时，用独立内核扫描该策略组的全部节点，挑干净且最快的切换并写回保存。仅支持 macOS 上的 Clash Verge Rev；保存选择前会把 profiles.yaml 备份为 profiles.yaml.linkcheck.bak。",
                            "Built-in Clash Verge Rev fix: checks the current node; if Google blocks its region or it is unreachable, isolated cores scan every node in the policy group, then the cleanest fastest one is selected and saved. Clash Verge Rev on macOS only; profiles.yaml is backed up to profiles.yaml.linkcheck.bak before saving."))
                if !NodeFixer.isAvailable(mode: .automatic, command: "") {
                    caption(l.t("未检测到 Clash Verge 的配置或应用，换节点按钮不会出现。",
                                "No Clash Verge config or app was found, so the switch-node button stays hidden."),
                            warning: true)
                }
            case .command:
                TextField(l.t("命令（由 /bin/sh -c 执行，例如脚本路径）",
                              "Command (run by /bin/sh -c, e.g. a script path)"),
                          text: $settings.nodeFixCommand)
                    .textFieldStyle(.roundedBorder)
                caption(l.t("输出写入 ~/Library/Application Support/LinkCheck/last-fix.log；面板显示摘要（识别「已切换到：」「不需要切换节点」等行，否则取最后一行）。",
                            "Output goes to ~/Library/Application Support/LinkCheck/last-fix.log; the panel summarizes it (recognizes lines like \"Switched to:\" / \"No node switch needed\", otherwise the last line)."))
                if settings.nodeFixCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    caption(l.t("请填写命令，否则换节点按钮不会出现。",
                                "Enter a command, otherwise the switch-node button stays hidden."),
                            warning: true)
                }
            case .off:
                caption(l.t("换节点按钮隐藏，只保留状态监测。",
                            "The switch-node button is hidden; monitoring only."))
            }
            caption(l.t("「换节点」按钮只在 Antigravity 行显示地区受限或连接失败时出现，点击后运行约 1–3 分钟，完成后自动重新检测。",
                        "The switch-node button appears under Antigravity only when it reports region blocked or connection failed. A run takes about 1–3 minutes and rechecks automatically when done."))
        }
    }

    private var diagnosticsSection: some View {
        section(l.t("诊断", "Diagnostics")) {
            HStack(spacing: 10) {
                Button(l.t("复制诊断信息", "Copy diagnostics")) {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(diagnostics(), forType: .string)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                }
                Button(l.t("打开最近一次换节点日志", "Open last node-fix log")) {
                    NSWorkspace.shared.activateFileViewerSelecting([NodeFixLog.fileURL])
                }
                .disabled(!FileManager.default.fileExists(atPath: NodeFixLog.fileURL.path))
                Spacer()
                if copied {
                    Label(l.t("已复制", "Copied"), systemImage: "checkmark")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            caption(l.t("复制的内容只包含当前各目标的状态和设置项，不包含命令内容、Cookie 或账号信息。",
                        "The copied text includes current target statuses and settings only — no command text, cookies or accounts."))
        }
    }

    private var footer: some View {
        Text(l.t("Apache 2.0 许可证 · 无遥测 · 无账号", "Apache 2.0 License · no telemetry · no account"))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private func languageName(_ language: AppLanguage) -> String {
        switch language {
        case .system: l.t("跟随系统", "System")
        case .chinese: "简体中文"
        case .english: "English"
        }
    }

    private func intervalName(_ seconds: Int) -> String {
        if seconds < 60 { return l.t("\(seconds) 秒", "\(seconds)s") }
        let minutes = seconds / 60
        return l.t("\(minutes) 分钟", "\(minutes) min")
    }
}
