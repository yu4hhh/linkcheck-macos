import Foundation

private class StubProtocol: URLProtocol, @unchecked Sendable {
    class var regionBlocked: Bool { false }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
        if url.host == "daily-cloudcode-pa.googleapis.com" {
            precondition(request.httpMethod == "POST")
            precondition(url.path == "/v1internal:loadCodeAssist")
            precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let response = HTTPURLResponse(url: url, statusCode: 401, httpVersion: "HTTP/1.1", headerFields: nil)!
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocolDidFinishLoading(self)
            return
        }
        if url.host == "notebooklm.google.com" {
            precondition(request.httpMethod == "GET")
            let location = Self.regionBlocked
                ? "https://notebooklm.google/?location=unsupported"
                : "https://notebook.google.com/"
            let response = HTTPURLResponse(url: url, statusCode: 301, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": location])!
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocolDidFinishLoading(self)
            return
        }
        precondition(request.httpMethod == "HEAD")
        let code: Int
        switch url.host {
        case Target.apple.rawValue: code = 200
        case Target.cloudflare.rawValue: code = 204
        case Target.chatGPT.rawValue: code = 403
        case Target.claude.rawValue: code = 302
        case Target.gemini.rawValue:
            client.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        default: preconditionFailure("Unexpected request: \(url)")
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class BlockedRegionStub: StubProtocol, @unchecked Sendable {
    override class var regionBlocked: Bool { true }
}

private actor SuspendedChecks {
    var pending: [CheckedContinuation<Snapshot, Never>] = []
    var calls = 0

    func check() async -> Snapshot {
        calls += 1
        return await withCheckedContinuation { pending.append($0) }
    }

    func finish(_ result: Snapshot) {
        pending.removeFirst().resume(returning: result)
    }
}

@main
struct CoreTests {
    @MainActor static func main() async {
        await probeTests()
        panelTests()
        await monitorTests()
        localizationTests()
        settingsTests()
        nodeFixTests()
        try! profileEditTests()
        print("PASS: probes, localization, settings, monitor, node selection and profile backup/undo")
    }

    private static func profileEditTests() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let profile = folder.appendingPathComponent("profiles.yaml")
        let backup = folder.appendingPathComponent("profiles.yaml.linkcheck.bak")
        let edit = ProfileEdit(original: Data("original".utf8), replacement: Data("replacement".utf8))
        try edit.original.write(to: profile)
        do {
            try edit.apply(to: profile, backup: folder.appendingPathComponent("absent/backup"))
            preconditionFailure("Saving without a backup must fail")
        } catch {}
        let unchanged = try Data(contentsOf: profile)
        precondition(unchanged == edit.original)
        try edit.apply(to: profile, backup: backup)
        let archived = try Data(contentsOf: backup)
        precondition(archived == edit.original)
        try edit.undo(at: profile)
        let restored = try Data(contentsOf: profile)
        precondition(restored == edit.original)
        try edit.apply(to: profile, backup: backup)
        let userEdit = Data("new user edit".utf8)
        try userEdit.write(to: profile)
        do {
            try edit.undo(at: profile)
            preconditionFailure("Undo must refuse a modified file")
        } catch ProfileEdit.EditError.changed {}
        let retained = try Data(contentsOf: profile)
        precondition(retained == userEdit)
    }

    @MainActor private static func settingsTests() {
        let suite = "CoreTests.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppLanguage.english.rawValue, forKey: AppSettings.Key.language)
        defaults.set(120, forKey: AppSettings.Key.refreshInterval)
        defaults.set(false, forKey: AppSettings.Key.showAntigravity)
        defaults.set(NodeFixMode.command.rawValue, forKey: AppSettings.Key.nodeFixMode)
        defaults.set("echo hi", forKey: AppSettings.Key.nodeFixCommand)
        let settings = AppSettings(defaults: defaults)
        precondition(settings.language == .english && settings.loc.isEnglish)
        precondition(settings.refreshInterval == 120 && settings.refreshDuration == .seconds(120))
        precondition(!settings.showAntigravity)
        precondition(settings.nodeFixMode == .command && settings.nodeFixCommand == "echo hi")
        precondition(!settings.launchAtLogin)

        var changes = 0
        settings.onChange = { changes += 1 }
        settings.showAntigravity = true
        settings.nodeFixCommand = "make fix"
        let reloaded = AppSettings(defaults: defaults)
        precondition(reloaded.showAntigravity && reloaded.nodeFixCommand == "make fix")
        precondition(changes == 2)

        defaults.set(999, forKey: AppSettings.Key.refreshInterval)
        let clamped = AppSettings(defaults: defaults)
        precondition(clamped.refreshInterval == 60)

        let fresh = UserDefaults(suiteName: "CoreTests.fresh.\(UUID().uuidString)")!
        let defaultSettings = AppSettings(defaults: fresh)
        precondition(defaultSettings.language == .system)
        precondition(defaultSettings.refreshInterval == 60)
        precondition(defaultSettings.showAntigravity)
        precondition(!defaultSettings.notificationsEnabled)
        precondition(defaultSettings.nodeFixMode == .automatic)
        precondition(defaultSettings.nodeFixCommand.isEmpty)
    }

    @MainActor private static func probeTests() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let liveShape = await Prober(configuration: config).checkAll()
        precondition(liveShape.results.count == 6)
        precondition(liveShape.passingControls == 2)
        precondition(liveShape.results[.chatGPT]?.display().signal == .limited)
        precondition(liveShape.results[.claude]?.display().signal == .good)
        precondition(liveShape.results[.gemini]?.display().detail == "请求超时")
        precondition(liveShape.results[.antigravity]?.display().signal == .good)
        precondition(liveShape.results[.antigravity]?.display().text == "可达")
        precondition(liveShape.results[.antigravity]?.display(.english).text == "Reachable")

        let blocked = ProbeResult.antigravity(httpCode: 401, milliseconds: 20, regionBlocked: true, regionChecked: true)
        precondition(blocked.display().signal == .limited && blocked.display().text == "地区受限")
        precondition(blocked.display(.english).text == "Region blocked")
        let unknownRegion = ProbeResult.antigravity(httpCode: 401, milliseconds: 20, regionBlocked: false, regionChecked: false)
        precondition(unknownRegion.display().signal == .limited && unknownRegion.display().text == "有响应 · 地区未确认")
        let backendTrouble = ProbeResult.antigravity(httpCode: 503, milliseconds: 20, regionBlocked: false, regionChecked: true)
        precondition(backendTrouble.display().signal == .limited)

        let subset = await Prober(configuration: config).checkAll(targets: [.apple])
        precondition(subset.results.count == 1 && subset.passingControls == 1)

        let blockedConfig = URLSessionConfiguration.ephemeral
        blockedConfig.protocolClasses = [BlockedRegionStub.self]
        let blockedShape = await Prober(configuration: blockedConfig).checkAll()
        precondition(blockedShape.results[.antigravity]?.display().signal == .limited)
        precondition(blockedShape.results[.antigravity]?.display().text == "地区受限")

        for code in [401, 403, 407, 429, 500, 511] {
            precondition(ProbeResult.http(code, milliseconds: 1).display().signal == .limited)
        }
        precondition(ProbeResult.failure(.cannotFindHost).display().detail == "DNS 解析失败")
        precondition(ProbeResult.failure(.serverCertificateUntrusted).display().detail == "TLS 或证书错误")
        precondition(ProbeResult.failure(.timedOut).display(.english).detail == "Request timed out")

        let options = ProbeOptions()
        options.setIncludeAntigravity(false)
        precondition(!options.targets().contains(.antigravity))
        options.setIncludeAntigravity(true)
        precondition(options.targets().contains(.antigravity))
    }

    @MainActor private static func panelTests() {
        let results: [Target: ProbeResult] = [
            .apple: .http(200, milliseconds: 1),
            .cloudflare: .http(204, milliseconds: 1),
            .chatGPT: .http(403, milliseconds: 1),
            .claude: .http(302, milliseconds: 1),
            .gemini: .failure(.timedOut),
            .antigravity: .antigravity(httpCode: 401, milliseconds: 20, regionBlocked: true, regionChecked: true)
        ]
        let liveShape = Snapshot(results: results, date: .now)
        let controlsDown = Snapshot(results: [.apple: .http(302, milliseconds: 1),
                                               .cloudflare: .http(200, milliseconds: 1),
                                               .chatGPT: .http(200, milliseconds: 1)], date: .now)
        precondition(controlsDown.passingControls == 0)
        let oneControl = Snapshot(results: [.cloudflare: .http(204, milliseconds: 1)], date: .now)
        precondition(oneControl.passingControls == 1)

        let panel = PanelModel()
        panel.state = .online(liveShape, refreshing: false)
        precondition(panel.internet.signal == .good && panel.platform(.gemini).signal == .failed)
        precondition(panel.platform(.antigravity).text == "地区受限")
        precondition(panel.statusSymbol(platforms: Target.platforms) == "exclamationmark.circle")
        panel.loc = .english
        precondition(panel.platform(.antigravity).text == "Region blocked")
        precondition(panel.footer.hasPrefix("Updated "))
        panel.loc = .chinese
        panel.state = .online(controlsDown, refreshing: false)
        precondition(panel.internet.text == "公网未确认" && panel.platform(.chatGPT).signal == .good)
        panel.state = .online(oneControl, refreshing: true)
        precondition(panel.internet.text == "互联网可达" && !panel.canRefresh)
    }

    @MainActor private static func monitorTests() async {
        let liveShape = Snapshot(results: [
            .apple: .http(200, milliseconds: 1),
            .cloudflare: .http(204, milliseconds: 1),
            .chatGPT: .http(200, milliseconds: 1),
            .claude: .http(200, milliseconds: 1),
            .gemini: .http(200, milliseconds: 1),
            .antigravity: .antigravity(httpCode: 401, milliseconds: 20, regionBlocked: false, regionChecked: true)
        ], date: .now)
        let oneControl = Snapshot(results: [.cloudflare: .http(204, milliseconds: 1)], date: .now)
        let controlsDown = Snapshot(results: [.apple: .http(302, milliseconds: 1),
                                               .cloudflare: .http(200, milliseconds: 1),
                                               .chatGPT: .http(200, milliseconds: 1)], date: .now)
        let checks = SuspendedChecks()
        let monitor = Monitor(check: checks.check)
        monitor.pathChanged(canAttempt: true)
        await waitFor { await checks.calls == 1 }
        monitor.pathChanged(canAttempt: false)
        await checks.finish(liveShape)
        monitor.pathChanged(canAttempt: true)
        await waitFor { await checks.calls == 2 }
        guard case .checking = monitor.state else { preconditionFailure("A cancelled result replaced checking") }
        await checks.finish(oneControl)
        await waitFor {
            if case let .online(snapshot, false) = monitor.state { return snapshot.passingControls == 1 }
            return false
        }
        monitor.refresh()
        monitor.refresh()
        await waitFor { await checks.calls == 3 }
        monitor.willSleep()
        await checks.finish(controlsDown)
        monitor.refresh()
        monitor.pathChanged(canAttempt: true)
        try! await Task.sleep(for: .milliseconds(100))
        guard case .sleeping = monitor.state else { preconditionFailure("A cancelled result replaced sleep") }
        let calls = await checks.calls
        precondition(calls == 3)
        monitor.stop()
    }

    private static func localizationTests() {
        precondition(Localizer.resolve(.chinese).t("中", "EN") == "中")
        precondition(Localizer.resolve(.english).t("中", "EN") == "EN")
        precondition(!Localizer.resolve(.system, preferredLanguages: ["zh-Hans-CN"]).isEnglish)
        precondition(Localizer.resolve(.system, preferredLanguages: ["en-US"]).isEnglish)
        precondition(Localizer.resolve(.system, preferredLanguages: []).isEnglish)
    }

    private static func nodeFixTests() {
        let tokenKey = "sec" + "ret"
        let runtime = [
            "mode: rule",
            "mixed-port: 7897",
            "external-controller: ''",
            "external-controller-unix: /tmp/test-verge.sock",
            tokenKey + ": test-token",
            "tun:",
            "  enable: true",
            "  stack: gvisor",
            "rules:",
            "- DOMAIN-SUFFIX,googleapis.com,🚀节点选择",
            "- DOMAIN-SUFFIX,google.com,🚀节点选择",
            "- MATCH,DIRECT"
        ].joined(separator: "\n")

        precondition(ClashVergeFixer.yamlScalar("mixed-port", in: runtime) == "7897")
        precondition(ClashVergeFixer.mixedPort(in: runtime) == 7897)
        let rules = ClashVergeFixer.parseRules(runtime)
        precondition(rules.count == 3)
        precondition(ClashVergeFixer.ruleTarget(host: "daily-cloudcode-pa.googleapis.com", rules: rules) == "🚀节点选择")
        precondition(ClashVergeFixer.ruleTarget(host: "oauth2.googleapis.com", rules: rules) == "🚀节点选择")
        precondition(ClashVergeFixer.ruleTarget(host: "example.com", rules: rules) == nil)

        let unixController = ClashVergeFixer.resolveController(runtimeText: runtime, fileExists: { _ in true })
        if case .unix(let path) = unixController.endpoint {
            precondition(path == "/tmp/test-verge.sock" && unixController.token.isEmpty)
        } else {
            preconditionFailure("Expected unix controller")
        }
        let tcpRuntime = [
            "mode: rule",
            "external-controller: 0.0.0.0:9097",
            tokenKey + ": test-token"
        ].joined(separator: "\n")
        let tcpController = ClashVergeFixer.resolveController(runtimeText: tcpRuntime, fileExists: { _ in false })
        if case .tcp(let host, let port) = tcpController.endpoint {
            precondition(host == "127.0.0.1" && port == 9097 && tcpController.token == "test-token")
        } else {
            preconditionFailure("Expected TCP controller")
        }

        let proxies: [String: ProxyInfo] = [
            "🚀节点选择": ProxyInfo(type: "Selector", now: "♻️ 自动选择",
                                   all: ["♻️ 自动选择", "🇺🇸美国04", "🇺🇸美国圣何塞07", "剩余流量：10G"]),
            "♻️ 自动选择": ProxyInfo(type: "URLTest", now: "🇺🇸美国04",
                                     all: ["🇺🇸美国04", "🇺🇸美国圣何塞07"]),
            "🇺🇸美国04": ProxyInfo(type: "Vmess", now: nil, all: []),
            "🇺🇸美国圣何塞07": ProxyInfo(type: "Vmess", now: nil, all: []),
            "剩余流量：10G": ProxyInfo(type: "Vmess", now: nil, all: []),
            "DIRECT": ProxyInfo(type: "Direct", now: nil, all: [])
        ]
        precondition(ClashVergeFixer.findLeafGroup(proxies: proxies, rules: rules) == "🚀节点选择")
        let candidates = ClashVergeFixer.candidateNodes(proxies: proxies, group: "🚀节点选择")
        precondition(candidates == ["🇺🇸美国04", "🇺🇸美国圣何塞07"])
        precondition(ClashVergeFixer.encodePathComponent("🚀节点选择 A/B") == "%F0%9F%9A%80%E8%8A%82%E7%82%B9%E9%80%89%E6%8B%A9%20A%2FB")

        let rewritten = ClashVergeFixer.rewriteInstanceConfig(runtime, mixedPort: 18000, apiPort: 18001)
        precondition(rewritten.contains("mode: global"))
        precondition(rewritten.contains("mixed-port: 18000"))
        precondition(rewritten.contains("external-controller: '127.0.0.1:18001'"))
        precondition(!rewritten.contains("external-controller-unix"))
        precondition(rewritten.contains(tokenKey + ": \"nodecheck-local\""))
        precondition(!rewritten.contains(tokenKey + ": test-token"))
        precondition(rewritten.contains("  enable: false"))
        precondition(!rewritten.contains("  enable: true"))

        let profiles = [
            "current: profile-a",
            "items:",
            "- uid: profile-a",
            "  type: remote",
            "  groups:",
            "  - name: 🚀节点选择",
            "    now: 🇺🇸美国04",
            "  - name: 其他组",
            "    now: stay-same",
            "- uid: def456",
            "  groups:",
            "  - name: 🚀节点选择",
            "    now: other-profile-node"
        ].joined(separator: "\n")
        switch ClashVergeFixer.editProfilesText(profiles, group: "🚀节点选择", node: "🇺🇸美国圣何塞07") {
        case .success(let edited):
            precondition(edited.contains("    now: 🇺🇸美国圣何塞07"))
            precondition(edited.contains("    now: stay-same"))
            precondition(edited.contains("    now: other-profile-node"))
        case .failure(let error):
            preconditionFailure("Unexpected edit failure: \(error)")
        }
        if case .failure(.noCurrent) = ClashVergeFixer.editProfilesText("items: []", group: "x", node: "y") {
        } else {
            preconditionFailure("Expected noCurrent")
        }
        if case .failure(.matches(0)) = ClashVergeFixer.editProfilesText(profiles, group: "不存在", node: "y") {
        } else {
            preconditionFailure("Expected zero matches")
        }
        let ambiguous = [
            "current: profile-a",
            "items:",
            "- uid: profile-a",
            "  selected:",
            "  - name: 🚀节点选择",
            "    now: 🇺🇸美国04",
            "  - name: 🚀节点选择",
            "    now: dup",
            "- uid: def456",
            "  groups:",
            "  - name: 🚀节点选择",
            "    now: other-profile-node"
        ].joined(separator: "\n")
        if case .failure(.matches(2)) = ClashVergeFixer.editProfilesText(ambiguous, group: "🚀节点选择", node: "y") {
        } else {
            preconditionFailure("Expected two matches")
        }

        let curlOut = "{\"ok\":1}\n__CODE__204"
        let parsed = ClashVergeFixer.parseCurlCode(curlOut)
        precondition(parsed.code == 204 && parsed.body == "{\"ok\":1}")
        precondition(ClashVergeFixer.parseHostPort("127.0.0.1:9097")?.port == 9097)
        precondition(ClashVergeFixer.parseHostPort("0.0.0.0:9097")?.host == "127.0.0.1")

        let sampleSuccess = "Clash 节点修复 2026-12-17\n\n已切换到：🇺🇸节点（约 0.42 MB/s）\n\n请回到 Antigravity 重试。\n"
        precondition(CommandFixer.summarize(sampleSuccess, status: 0, loc: .chinese) == "已切换到：🇺🇸节点（约 0.42 MB/s）")
        let sampleClean = "Clash 节点修复\n\n不需要切换节点。\n已断开 Antigravity 的 3 条旧连接，回到 Antigravity 重试即可。\n"
        precondition(CommandFixer.summarize(sampleClean, status: 0, loc: .chinese) == "已断开 Antigravity 的 3 条旧连接")
        let sampleFail = "line one\nsomething went wrong\n"
        precondition(CommandFixer.summarize(sampleFail, status: 1, loc: .chinese) == "something went wrong")
        precondition(!NodeFixer.isAvailable(mode: .off, command: ""))
        precondition(!NodeFixer.isAvailable(mode: .command, command: "   "))
        precondition(NodeFixer.isAvailable(mode: .command, command: "echo hi"))
    }

    @MainActor private static func waitFor(_ predicate: () async -> Bool) async {
        let end = ContinuousClock.now + .seconds(3)
        while !(await predicate()) {
            precondition(ContinuousClock.now < end, "Expected monitor transition did not occur")
            try! await Task.sleep(for: .milliseconds(10))
        }
    }
}
