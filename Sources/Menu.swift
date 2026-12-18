import AppKit
import Combine
import SwiftUI

@MainActor
final class PanelModel: ObservableObject {
    @Published var state = Monitor.State.checking
    @Published var switching = false
    @Published var switchNote: String?
    @Published var switchProgress = ""
    @Published var loc: Localizer = .chinese

    var snapshot: Snapshot? {
        if case let .online(result, _) = state { return result }
        return nil
    }

    var canRefresh: Bool {
        if case .online(_, refreshing: false) = state { return true }
        return false
    }

    var footer: String {
        switch state {
        case .checking, .online(_, refreshing: true):
            return loc.t("正在检测…", "Checking…")
        case let .online(result, refreshing: false):
            let time = result.date.formatted(.dateTime.hour().minute().second())
            return loc.t("更新于 \(time)", "Updated \(time)")
        case .noPath:
            return loc.t("等待网络恢复", "Waiting for network")
        case .sleeping:
            return loc.t("已暂停", "Paused")
        }
    }

    var internet: (signal: Signal, text: String, detail: String) {
        switch state {
        case .checking:
            return (.pending, loc.t("检测中", "Checking"),
                    loc.t("正在检查两个公网地址", "Checking two public endpoints"))
        case .noPath:
            return (.failed, loc.t("网络未连接", "No network"),
                    loc.t("macOS 当前没有可用网络路径", "macOS reports no available network path"))
        case .sleeping:
            return (.pending, loc.t("已暂停", "Paused"),
                    loc.t("Mac 唤醒后重新检测", "Checks again after the Mac wakes"))
        case let .online(result, _):
            let passing = result.passingControls
            let total = Target.controls.count
            let detail = loc.t("\(passing) / \(total) 个公网地址通过",
                              "\(passing) / \(total) public endpoints passed")
            switch passing {
            case 0:
                return (.limited, loc.t("公网未确认", "Public internet unconfirmed"), detail)
            case total:
                return (.good, loc.t("互联网可达", "Internet reachable"), detail)
            default:
                return (.limited, loc.t("互联网可达", "Internet reachable"), detail)
            }
        }
    }

    func platform(_ target: Target) -> (signal: Signal, text: String, detail: String) {
        if let result = snapshot?.results[target] { return result.display(loc) }
        switch state {
        case .noPath: return (.pending, loc.t("等待网络", "Waiting for network"), "")
        case .sleeping: return (.pending, loc.t("已暂停", "Paused"), "")
        default: return (.pending, loc.t("检测中", "Checking"), "")
        }
    }

    func statusSymbol(platforms: [Target]) -> String {
        switch internet.signal {
        case .pending: return "ellipsis.circle"
        case .failed: return "bolt.horizontal.circle"
        case .limited: return "exclamationmark.circle"
        case .good:
            return platforms.allSatisfy { platform($0).signal == .good }
                ? "checkmark.circle" : "exclamationmark.circle"
        }
    }

    var statusSymbol: String { statusSymbol(platforms: Target.platforms) }
}

struct LinkPanel: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var model: PanelModel
    @ObservedObject var settings: AppSettings
    let refresh: () -> Void
    let switchNode: () -> Void
    let openSettings: () -> Void
    let quit: () -> Void

    private var l: Localizer { settings.loc }

    private var visiblePlatforms: [Target] {
        Target.platforms.filter { $0 != .antigravity || settings.showAntigravity }
    }

    private var canFixNode: Bool {
        NodeFixer.isAvailable(mode: settings.nodeFixMode, command: settings.nodeFixCommand)
    }

    private var surface: Color {
        scheme == .dark ? Color(red: 0.098, green: 0.098, blue: 0.098) : .white
    }

    private var banner: Color {
        scheme == .dark ? Color(red: 0.10, green: 0.17, blue: 0.18)
            : Color(red: 0.91, green: 0.96, blue: 0.96)
    }

    var body: some View {
        let platforms = visiblePlatforms
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(l.t("链路", "LinkCheck")).font(.system(size: 16, weight: .bold))
                Spacer()
                Text(model.footer)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                mark(model.internet.signal, size: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.internet.text).font(.system(size: 15, weight: .semibold))
                    Text(model.internet.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .frame(minHeight: 58)
            .background(banner, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityElement(children: .combine)

            VStack(spacing: 0) {
                ForEach(platforms, id: \.self) { target in
                    if target != platforms.first { Divider() }
                    row(target)
                }
            }

            HStack(spacing: 10) {
                Button(action: refresh) {
                    Label(l.t("立即检测", "Check now"), systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!model.canRefresh)
                Spacer()
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                }
                .keyboardShortcut(",", modifiers: .command)
                .help(l.t("设置", "Settings"))
                .accessibilityLabel(l.t("设置", "Settings"))
                Button(l.t("退出", "Quit"), action: quit)
                    .keyboardShortcut("q", modifiers: .command)
            }
            .font(.system(size: 12, weight: .medium))
            .buttonStyle(.borderless)
            .foregroundStyle(.primary)
            .frame(height: 24)
        }
        .padding(16)
        .frame(width: 316)
        .fixedSize(horizontal: true, vertical: true)
        .background(surface)
    }

    private func row(_ target: Target) -> some View {
        let status = model.platform(target)
        let offersSwitch = target == .antigravity && canFixNode
            && (status.signal == .failed || status.signal == .limited)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if let url = target.siteURL { NSWorkspace.shared.open(url) }
            } label: {
                HStack(spacing: 9) {
                    mark(status.signal, size: 13).frame(width: 16)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(target.name).font(.system(size: 13, weight: .semibold))
                        Text(target.rawValue).foregroundStyle(.secondary).font(.system(size: 11))
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                    Spacer(minLength: 3)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(status.text).font(.system(size: 12, weight: .medium))
                        if !status.detail.isEmpty {
                            Text(status.detail).foregroundStyle(.secondary)
                                .font(.system(size: 11)).monospacedDigit()
                        }
                    }
                    .layoutPriority(1)
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .help(l.t("打开 \(target.name)", "Open \(target.name)"))

            if target == .antigravity && (model.switching || offersSwitch) {
                HStack(spacing: 8) {
                    if model.switching {
                        ProgressView().controlSize(.small)
                        Text(model.switchProgress.isEmpty
                             ? l.t("正在换节点…", "Switching node…")
                             : model.switchProgress)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else {
                        if let note = model.switchNote {
                            Text(note)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Button(action: switchNode) {
                            Label(l.t("换节点", "Switch node"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } else if target == .antigravity, !model.switching, let note = model.switchNote {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 2)
        .frame(minHeight: 45)
    }

    private func mark(_ signal: Signal, size: CGFloat) -> some View {
        let hex: UInt32 = switch (scheme, signal) {
        case (_, .pending): 0
        case (.dark, .good): 0x22b594
        case (.dark, .limited): 0xc88424
        case (.dark, .failed): 0xef5895
        case (_, .good): 0x008a7a
        case (_, .limited): 0xb16804
        case (_, .failed): 0xce3975
        }
        let color = hex == 0 ? Color.secondary : Color(
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255
        )
        return Image(systemName: signal.symbol)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}

@MainActor
final class MenuController: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private let model = PanelModel()
    private let probeOptions = ProbeOptions()
    private let prober = Prober()
    private lazy var monitor: Monitor = {
        let prober = self.prober
        let options = self.probeOptions
        return Monitor(check: { await prober.checkAll(targets: options.targets()) },
                       interval: self.settings.refreshDuration)
    }()
    private let popover = NSPopover()
    private var item: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var appliedShowAntigravity = true
    private var appliedRefreshInterval = 60
    private var lastStableSnapshot: Snapshot?

    func applicationDidFinishLaunching(_ notification: Notification) {
        probeOptions.setIncludeAntigravity(settings.showAntigravity)
        appliedShowAntigravity = settings.showAntigravity
        appliedRefreshInterval = settings.refreshInterval
        model.loc = settings.loc
        settings.onChange = { [weak self] in self?.settingsChanged() }

        if settings.notificationsEnabled {
            Task { [weak self] in
                let granted = await Notifier.shared.requestAuthorization()
                if !granted, let self { self.settings.notificationsEnabled = false }
            }
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.item = item
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: LinkPanel(
            model: model,
            settings: settings,
            refresh: { [weak self] in self?.monitor.refresh() },
            switchNode: { [weak self] in self?.switchNode() },
            openSettings: { [weak self] in self?.showSettings() },
            quit: { NSApp.terminate(nil) }
        ))
        monitor.onChange = { [weak self] state in
            guard let self else { return }
            self.model.state = state
            if case let .online(snapshot, refreshing) = state, !refreshing {
                self.handleSnapshot(snapshot)
            }
            self.updateIcon()
        }
        updateIcon()
        monitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
    }

    private func settingsChanged() {
        model.loc = settings.loc
        let showChanged = appliedShowAntigravity != settings.showAntigravity
        appliedShowAntigravity = settings.showAntigravity
        let intervalChanged = appliedRefreshInterval != settings.refreshInterval
        appliedRefreshInterval = settings.refreshInterval
        probeOptions.setIncludeAntigravity(settings.showAntigravity)
        if intervalChanged { monitor.updateInterval(settings.refreshDuration) }
        if showChanged { monitor.recheckNow() }
        settingsWindow?.title = settings.loc.t("链路设置", "LinkCheck Settings")
        updateIcon()
    }

    private func updateIcon() {
        let l = settings.loc
        let platforms = Target.platforms.filter { $0 != .antigravity || settings.showAntigravity }
        let description = l.t("链路：\(model.internet.text)", "LinkCheck: \(model.internet.text)")
        let image = NSImage(systemSymbolName: model.statusSymbol(platforms: platforms),
                            accessibilityDescription: description)
        image?.isTemplate = true
        item?.button?.image = image
        item?.button?.toolTip = description
        item?.button?.setAccessibilityLabel(description)
    }

    private func handleSnapshot(_ snapshot: Snapshot) {
        let previous = lastStableSnapshot
        lastStableSnapshot = snapshot
        guard settings.notificationsEnabled, let previous, previous.date != snapshot.date else { return }
        let l = settings.loc
        if previous.passingControls == Target.controls.count && snapshot.passingControls == 0 {
            Notifier.shared.notify(title: l.t("链路提醒", "LinkCheck alert"),
                                   body: l.t("互联网连接中断", "Internet connection lost"))
        }
        let platforms = Target.platforms.filter { $0 != .antigravity || settings.showAntigravity }
        for target in platforms {
            guard let old = previous.results[target]?.display(l).signal, old == .good,
                  let result = snapshot.results[target] else { continue }
            let current = result.display(l)
            if current.signal == .limited || current.signal == .failed {
                Notifier.shared.notify(title: "\(target.name) · \(current.text)", body: current.detail)
            }
        }
    }

    @objc private func togglePanel() {
        guard let button = item?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showSettings() {
        popover.performClose(nil)
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 640),
                                  styleMask: [.titled, .closable],
                                  backing: .buffered,
                                  defer: false)
            window.isReleasedWhenClosed = false
            window.title = settings.loc.t("链路设置", "LinkCheck Settings")
            window.contentViewController = NSHostingController(rootView: SettingsView(
                settings: settings,
                diagnostics: { [weak self] in self?.diagnosticsText() ?? "" }
            ))
            window.center()
            settingsWindow = window
        } else {
            settingsWindow?.title = settings.loc.t("链路设置", "LinkCheck Settings")
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func diagnosticsText() -> String {
        let l = settings.loc
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        var lines: [String] = []
        lines.append(l.t("链路 LinkCheck \(version) 诊断信息", "LinkCheck \(version) diagnostics"))
        lines.append(l.t("时间：\(ISO8601DateFormatter().string(from: Date()))",
                         "Time: \(ISO8601DateFormatter().string(from: Date()))"))
        lines.append(l.t("系统：macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
                         "OS: macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"))
        lines.append(l.t("刷新间隔：\(settings.refreshInterval) 秒", "Refresh interval: \(settings.refreshInterval)s"))
        lines.append(l.t("状态：\(model.footer)", "Status: \(model.footer)"))
        let net = model.internet
        lines.append(l.t("互联网：\(net.text)（\(net.detail)）", "Internet: \(net.text) (\(net.detail))"))
        for target in Target.platforms where target != .antigravity || settings.showAntigravity {
            let display = model.platform(target)
            lines.append("\(target.name) (\(target.rawValue)): \(display.text) — \(display.detail)")
        }
        lines.append(l.t("语言：\(settings.language.rawValue)", "Language: \(settings.language.rawValue)"))
        lines.append(l.t("显示 Antigravity：\(settings.showAntigravity ? "是" : "否")",
                         "Show Antigravity: \(settings.showAntigravity ? "yes" : "no")"))
        lines.append(l.t("通知：\(settings.notificationsEnabled ? "开" : "关")",
                         "Notifications: \(settings.notificationsEnabled ? "on" : "off")"))
        lines.append(l.t("换节点方式：\(settings.nodeFixMode.rawValue)",
                         "Node fix mode: \(settings.nodeFixMode.rawValue)"))
        return lines.joined(separator: "\n")
    }

    private func switchNode() {
        guard !model.switching else { return }
        let mode = settings.nodeFixMode
        let command = settings.nodeFixCommand
        guard NodeFixer.isAvailable(mode: mode, command: command) else { return }
        let loc = settings.loc
        model.switching = true
        model.switchNote = nil
        model.switchProgress = loc.t("准备换节点…", "Preparing to switch node…")
        let progress: @Sendable (String) -> Void = { [weak self] text in
            Task { @MainActor [weak self] in
                guard let self, self.model.switching else { return }
                self.model.switchProgress = text
            }
        }
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                NodeFixer.run(mode: mode, command: command, loc: loc, progress: progress)
            }.value
            self?.finishSwitch(outcome)
        }
    }

    private func finishSwitch(_ outcome: FixOutcome) {
        NodeFixLog.write(outcome.report)
        model.switching = false
        model.switchProgress = ""
        model.switchNote = outcome.note
        monitor.recheckNow()
    }
}
