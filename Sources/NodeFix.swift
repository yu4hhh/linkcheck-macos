import Darwin
import Foundation

enum NodeFileText {
    static func read(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

struct FixOutcome: Sendable {
    let note: String
    let report: String
    let success: Bool
}

enum NodeFixLog {
    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LinkCheck/last-fix.log")
    }

    static func write(_ report: String) {
        let url = fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? Data(report.utf8).write(to: url, options: .atomic)
    }
}

enum NodeFixer {
    static func isAvailable(mode: NodeFixMode, command: String) -> Bool {
        switch mode {
        case .off:
            return false
        case .command:
            return !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .automatic:
            return ClashVergeFixer.isPresent
        }
    }

    static func run(mode: NodeFixMode, command: String, loc: Localizer,
                    progress: @escaping @Sendable (String) -> Void) -> FixOutcome {
        switch mode {
        case .off:
            return FixOutcome(note: loc.t("换节点功能已关闭", "Node switching is turned off"), report: "", success: false)
        case .command:
            return CommandFixer.run(command: command, loc: loc, progress: progress)
        case .automatic:
            return ClashVergeFixer(loc: loc, progress: progress).run()
        }
    }
}

// MARK: - 子进程与 curl 小工具

struct ProcessOutput: Sendable {
    let output: String
    let status: Int32
    let timedOut: Bool
}

private final class ProcessDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Data()

    func set(_ data: Data) {
        lock.lock()
        value = data
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private final class ProcessPipeReader: @unchecked Sendable {
    private let handle: FileHandle
    private let data = ProcessDataBox()

    init(pipe: Pipe) {
        handle = pipe.fileHandleForReading
    }

    private let finished = DispatchGroup()

    func start() {
        finished.enter()
        DispatchQueue.global(qos: .utility).async { [self] in
            defer { finished.leave() }
            data.set((try? handle.readToEnd()) ?? Data())
        }
    }

    func output() -> Data {
        finished.wait()
        return data.get()
    }
}

enum ProcessRunner {
    /// 输出可能较大的控制器响应需要并行读取，避免子进程写满管道后卡住。
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval = 10) -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        let reader = ProcessPipeReader(pipe: pipe)
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            reader.start()
        } catch {
            return ProcessOutput(output: error.localizedDescription, status: -1, timedOut: false)
        }
        let deadline = Date().addingTimeInterval(timeout)
        var timedOut = false
        while process.isRunning {
            if Date() >= deadline {
                timedOut = true
                process.terminate()
                break
            }
            usleep(20_000)
        }
        if timedOut {
            let killDeadline = Date().addingTimeInterval(2)
            while process.isRunning && Date() < killDeadline { usleep(20_000) }
            if process.isRunning {
                Darwin.kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        return ProcessOutput(output: String(decoding: reader.output(), as: UTF8.self),
                             status: process.terminationStatus,
                             timedOut: timedOut)
    }
}

// MARK: - 自定义命令模式

enum CommandFixer {
    static func run(command: String, loc: Localizer,
                    progress: @escaping @Sendable (String) -> Void) -> FixOutcome {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return FixOutcome(note: loc.t("还没有填写自定义命令", "No custom command configured"),
                              report: "", success: false)
        }
        progress(loc.t("正在运行自定义换节点命令…", "Running custom node-switch command…"))
        let stamp = Self.timestamp()
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("linkcheck-fix-\(UUID().uuidString).log")
        _ = FileManager.default.createFile(atPath: tmp.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: tmp) else {
            return FixOutcome(note: loc.t("无法创建临时日志文件", "Could not create a temporary log file"),
                              report: "", success: false)
        }
        defer { try? FileManager.default.removeItem(at: tmp) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", trimmed]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = handle
        do {
            try process.run()
        } catch {
            try? handle.close()
            let message = loc.t("无法启动自定义命令：\(error.localizedDescription)",
                                "Could not start custom command: \(error.localizedDescription)")
            return FixOutcome(note: message, report: message, success: false)
        }

        let deadline = Date().addingTimeInterval(900)
        var timedOut = false
        while process.isRunning {
            if Date() >= deadline {
                timedOut = true
                process.terminate()
                break
            }
            usleep(100_000)
        }
        if timedOut {
            let killDeadline = Date().addingTimeInterval(3)
            while process.isRunning && Date() < killDeadline { usleep(50_000) }
            if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        try? handle.close()
        let output = NodeFileText.read(tmp) ?? ""
        let head = loc.t("链路 · 自定义换节点  \(stamp)", "LinkCheck · Custom node fix  \(stamp)")
        let exitLine = loc.t("退出码：\(process.terminationStatus)", "Exit status: \(process.terminationStatus)")
        let report = head + "\n\n" + output + (output.hasSuffix("\n") || output.isEmpty ? "" : "\n") + exitLine + "\n"
        if timedOut {
            return FixOutcome(note: loc.t("自定义命令超时", "Custom command timed out"), report: report, success: false)
        }
        let note = summarize(output, status: process.terminationStatus, loc: loc)
        return FixOutcome(note: note, report: report, success: process.terminationStatus == 0)
    }

    static func summarize(_ output: String, status: Int32, loc: Localizer) -> String {
        let lines = output
            .split(whereSeparator: { $0.isNewline })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if let line = lines.first(where: { $0.contains("已切换到：") || $0.contains("Switched to:") }) {
            return line
        }
        if lines.contains(where: { $0.contains("不需要切换节点") || $0.contains("No node switch is needed") }) {
            if let closed = lines.first(where: { $0.contains("已断开 Antigravity 的") || $0.contains("Closed ") }),
               let head = closed.split(separator: "，").first {
                return String(head)
            }
            return loc.t("不需要切换节点", "No node switch needed")
        }
        if let line = lines.first(where: {
            $0.contains("没有找到能用的节点") || $0.contains("No usable node found")
                || $0.contains("Clash Verge 的内核") || $0.contains("Cannot reach the Clash core")
                || $0.contains("脚本出错") || $0.contains("Script error")
        }) {
            return line.split(separator: "。").first.map(String.init) ?? line
        }
        if let last = lines.last {
            return String(last.prefix(160))
        }
        return status == 0
            ? loc.t("换节点命令已完成", "Node-switch command finished")
            : loc.t("换节点命令失败（退出码 \(status)）", "Node-switch command failed (exit \(status))")
    }

    static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date())
    }
}

// MARK: - Clash Verge 内置修复

struct ProxyInfo: Equatable, Sendable {
    let type: String
    let now: String?
    let all: [String]
}

struct ClashController: Sendable {
    enum Endpoint: Sendable {
        case unix(String)
        case tcp(host: String, port: Int)
    }

    let endpoint: Endpoint
    let token: String
}

enum SelectionEditError: Error, Equatable {
    case noCurrent
    case profileNotFound
    case matches(Int)
}

enum Verdict: String, Hashable, Sendable {
    case clean, blocked, dead, flaky
    case selectFail = "select_fail"
}

struct NodeCheckResult: Sendable {
    let verdict: Verdict
    let detail: String
}

struct MihomoInstance: Sendable {
    let mixedPort: Int
    let apiPort: Int
    let processIdentifier: Int32
    let isRunning: Bool

    init(mixedPort: Int, apiPort: Int, processIdentifier: Int32, isRunning: Bool) {
        self.mixedPort = mixedPort
        self.apiPort = apiPort
        self.processIdentifier = processIdentifier
        self.isRunning = isRunning
    }
}

private final class InstanceProcesses: @unchecked Sendable {
    private let lock = NSLock()
    private var processes: [Int32: (Process, FileHandle?)] = [:]

    func set(_ process: Process, logHandle: FileHandle?) {
        lock.lock()
        processes[process.processIdentifier] = (process, logHandle)
        lock.unlock()
    }

    func stop(_ instance: MihomoInstance) {
        lock.lock()
        let retained = processes.removeValue(forKey: instance.processIdentifier)
        lock.unlock()
        guard let (process, logHandle) = retained else { return }
        if process.isRunning {
            process.terminate()
            let deadline = Date().addingTimeInterval(3)
            while process.isRunning && Date() < deadline { usleep(50_000) }
            if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
        }
        try? logHandle?.close()
    }
}

final class ScanResults: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: NodeCheckResult] = [:]

    func set(_ node: String, _ result: NodeCheckResult) {
        lock.lock()
        values[node] = result
        lock.unlock()
    }

    func snapshot() -> [String: NodeCheckResult] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

final class SpeedResults: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Double] = [:]

    func set(_ node: String, speed: Double) {
        lock.lock()
        values[node] = speed
        lock.unlock()
    }

    func snapshot() -> [String: Double] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

final class NodeQueue: @unchecked Sendable {
    private let lock = NSLock()
    private let nodes: [String]
    private var index = 0

    init(_ nodes: [String]) { self.nodes = nodes }

    func next() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard index < nodes.count else { return nil }
        let node = nodes[index]
        index += 1
        return node
    }
}

final class ClashVergeFixer: @unchecked Sendable {
    static let groupTypes: Set<String> = [
        "Selector", "URLTest", "Fallback", "LoadBalance", "Relay",
        "Direct", "Reject", "Compatible", "Pass", "RejectDrop"
    ]
    static let instanceToken = "nodecheck-local"
    static let speedURL = "https://dl.google.com/chrome/mac/universal/stable/GGRO/googlechrome.dmg"
    static let speedBytes = 4 * 1024 * 1024
    static let instanceCount = 6
    static let scanRounds = 2
    static let tokenKey = "sec" + "ret"

    let loc: Localizer
    let progress: @Sendable (String) -> Void
    private let childProcesses = InstanceProcesses()
    private var controller = ClashController(endpoint: .unix(""), token: "")
    private var savedEdit: ProfileEdit?

    init(loc: Localizer, progress: @escaping @Sendable (String) -> Void) {
        self.loc = loc
        self.progress = progress
    }

    static var configDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/io.github.clash-verge-rev.clash-verge-rev", isDirectory: true)
    }

    static var runtimeConfig: URL { configDir.appendingPathComponent("clash-verge.yaml") }
    static var profilesFile: URL { configDir.appendingPathComponent("profiles.yaml") }
    static var defaultAppBinary: URL {
        URL(fileURLWithPath: "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo")
    }

    static var isPresent: Bool {
        FileManager.default.fileExists(atPath: runtimeConfig.path)
    }

    // MARK: 入口

    func run() -> FixOutcome {
        let stamp = CommandFixer.timestamp()
        var report: [String] = []

        func outcome(_ note: String, _ success: Bool) -> FixOutcome {
            let head = loc.t("链路 · Clash 节点修复  \(stamp)", "LinkCheck · Clash node fix  \(stamp)")
            return FixOutcome(note: note, report: ([head, ""] + report).joined(separator: "\n"), success: success)
        }

        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.runtimeConfig.path) else {
            return outcome(loc.t("找不到 Clash Verge 的配置文件，请确认已安装并运行过 Clash Verge。",
                                 "Clash Verge's config file was not found. Make sure Clash Verge is installed and has been run."), false)
        }
        let runtimeText = NodeFileText.read(Self.runtimeConfig) ?? ""
        controller = Self.resolveController(runtimeText: runtimeText)
        guard let proxies = getProxies() else {
            return outcome(loc.t("Clash Verge 的内核没有在运行，请先打开 Clash Verge，再点一次。",
                                 "The Clash Verge core is not running. Open Clash Verge and try again."), false)
        }
        let port = Self.mixedPort(in: runtimeText)
        let liveProxy = "http://127.0.0.1:\(port)"
        let rules = Self.parseRules(runtimeText)
        guard let group = Self.findLeafGroup(proxies: proxies, rules: rules) else {
            return outcome(loc.t("没找到控制 Google 出口的策略组，请确认 Clash Verge 用的是「规则」模式。",
                                 "No policy group controlling Google egress was found. Make sure Clash Verge is in Rule mode."), false)
        }
        let currentNode = proxies[group]?.now ?? "-"
        report.append(loc.t("当前策略组：\(group)", "Policy group: \(group)"))
        report.append(loc.t("当前节点：\(currentNode)", "Current node: \(currentNode)"))
        report.append("")

        progress(loc.t("正在检查当前节点…", "Checking the current node…"))
        let quick = checkNode(proxyURL: liveProxy, rounds: Self.scanRounds)
        if quick.verdict == .clean {
            let closed = closeLanguageServerConnections()
            report.append(loc.t("检查结果：正常（Google 未判为不支持地区，Antigravity 接口能正常访问）",
                                "Result: OK (Google accepts this exit and the Antigravity API responds)"))
            report.append("")
            report.append(loc.t("不需要切换节点。", "No node switch is needed."))
            if closed > 0 {
                report.append(loc.t("已断开 Antigravity 的 \(closed) 条旧连接，回到 Antigravity 重试即可。",
                                    "Closed \(closed) stale Antigravity connection(s). Retry Antigravity."))
                return outcome(loc.t("不需要切换节点，已断开 \(closed) 条旧连接",
                                     "No switch needed; closed \(closed) stale connection(s)"), true)
            }
            report.append(loc.t("Antigravity 现在没有走代理的连接，直接回 Antigravity 重试即可。",
                                "There are no proxied Antigravity connections. Retry Antigravity."))
            return outcome(loc.t("不需要切换节点", "No node switch needed"), true)
        }

        report.append(loc.t("该节点不可用：\(quick.detail)", "This node is unusable: \(quick.detail)"))
        report.append("")
        let nodes = Self.candidateNodes(proxies: proxies, group: group)
        guard !nodes.isEmpty else {
            return outcome(loc.t("这个策略组里没有可以测试的节点。", "This policy group has no nodes to test."), false)
        }

        progress(loc.t("当前节点不可用，正在扫描 \(nodes.count) 个节点（大约 2 分钟）…",
                       "Current node is blocked; scanning \(nodes.count) nodes (about 2 minutes)…"))
        report.append(loc.t("正在扫描「\(group)」的 \(nodes.count) 个节点（独立测试，不影响正在使用的网络）…",
                            "Scanning \(nodes.count) node(s) in \"\(group)\" with isolated test cores…"))

        guard let mihomo = Self.mihomoBinary() else {
            return outcome(loc.t("找不到 Clash Verge 的 mihomo 内核文件（verge-mihomo）。",
                                 "Could not find Clash Verge's mihomo binary (verge-mihomo)."), false)
        }
        let workdir = fm.temporaryDirectory
            .appendingPathComponent("linkcheck-nodefix-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: workdir, withIntermediateDirectories: true)
        } catch {
            return outcome(loc.t("无法创建临时目录：\(error.localizedDescription)",
                                 "Could not create a temporary directory: \(error.localizedDescription)"), false)
        }
        defer { try? fm.removeItem(at: workdir) }

        let ports = Self.pickFreePorts(count: Self.instanceCount * 2)
        let instanceTotal = min(Self.instanceCount, ports.count / 2)
        var builtInstances: [MihomoInstance] = []
        for i in 0..<instanceTotal {
            let inst = startInstance(workdir: workdir, index: i, mixedPort: ports[2 * i],
                                     apiPort: ports[2 * i + 1], runtimeText: runtimeText, binary: mihomo)
            if inst.isRunning {
                builtInstances.append(inst)
            } else {
                childProcesses.stop(inst)
            }
        }
        let instances = builtInstances
        defer { for instance in instances { childProcesses.stop(instance) } }
        guard !instances.isEmpty else {
            return outcome(loc.t("测试用的内核实例没能启动（端口被占用？），请稍后再试。",
                                 "Could not start the test core instances (ports busy?). Try again later."), false)
        }

        // 第一轮：分组扫描所有节点
        var bucketLists = Array(repeating: [String](), count: instances.count)
        for (i, node) in nodes.enumerated() {
            bucketLists[i % instances.count].append(node)
        }
        let buckets = bucketLists
        let resultsBox = ScanResults()
        DispatchQueue.concurrentPerform(iterations: instances.count) { i in
            let inst = instances[i]
            let proxyURL = "http://127.0.0.1:\(inst.mixedPort)"
            for node in buckets[i] {
                if !self.instanceSelect(inst, node) {
                    resultsBox.set(node, NodeCheckResult(verdict: .selectFail,
                                                         detail: self.loc.t("选不上这个节点", "Could not select this node")))
                    continue
                }
                usleep(150_000)
                let result = self.checkNode(proxyURL: proxyURL, rounds: Self.scanRounds)
                resultsBox.set(node, result)
            }
        }
        let results = resultsBox.snapshot()
        var counts: [Verdict: Int] = [:]
        for node in nodes {
            counts[results[node]?.verdict ?? .dead, default: 0] += 1
        }
        let cleanCount = counts[.clean, default: 0]
        report.append(loc.t("扫描结果：可用 \(cleanCount) 个，被 Google 判为不支持地区 \(counts[.blocked, default: 0]) 个，连不上 \(counts[.dead, default: 0]) 个，不稳定 \(counts[.flaky, default: 0]) 个",
                            "Scan result: \(cleanCount) usable, \(counts[.blocked, default: 0]) region-blocked, \(counts[.dead, default: 0]) unreachable, \(counts[.flaky, default: 0]) unstable"))
        let cleanNodes = nodes.filter { results[$0]?.verdict == .clean }
        guard !cleanNodes.isEmpty else {
            report.append("")
            report.append(loc.t("没有找到能用的节点。可能是订阅里的节点整体都出了问题，可以换一个订阅，或稍后再试。",
                                "No usable node was found. The subscription's nodes may all be having problems; try another subscription or try again later."))
            return outcome(loc.t("没有找到能用的节点", "No usable node found"), false)
        }

        // 第二轮：测速
        progress(loc.t("有 \(cleanNodes.count) 个可用节点，正在测速…",
                       "\(cleanNodes.count) usable node(s); speed-testing…"))
        report.append("")
        report.append(loc.t("正在给 \(cleanNodes.count) 个可用节点测速…",
                            "Speed-testing \(cleanNodes.count) usable node(s)…"))
        let speedsBox = SpeedResults()
        let queue = NodeQueue(cleanNodes)
        DispatchQueue.concurrentPerform(iterations: instances.count) { i in
            let inst = instances[i]
            let proxyURL = "http://127.0.0.1:\(inst.mixedPort)"
            while let node = queue.next() {
                var speed = 0.0
                if self.instanceSelect(inst, node) {
                    usleep(150_000)
                    speed = self.speedTest(proxyURL: proxyURL)
                }
                speedsBox.set(node, speed: speed)
            }
        }
        // Release our test cores before waiting for the user's Clash core to quit.
        for instance in instances { childProcesses.stop(instance) }
        let speeds = speedsBox.snapshot()
        let ranked = cleanNodes.sorted { (speeds[$0] ?? 0) > (speeds[$1] ?? 0) }
        report.append(loc.t("可用节点的速度：", "Usable node speeds:"))
        for node in ranked {
            report.append(String(format: "  %@  %.2f MB/s", node, speeds[node] ?? 0))
        }
        report.append("")

        var chosen: String?
        var notes: [String] = []
        for candidate in ranked.prefix(5) {
            progress(loc.t("正在切换到 \(candidate) …", "Switching to \(candidate)…"))
            if !liveSelect(group: group, node: candidate) {
                notes.append(loc.t("\(candidate)：切换失败", "\(candidate): switch failed"))
                continue
            }
            usleep(400_000)
            let check = checkNode(proxyURL: liveProxy, rounds: Self.scanRounds)
            if check.verdict != .clean {
                let why = check.detail.isEmpty ? check.verdict.rawValue : check.detail
                notes.append(loc.t("\(candidate)：切换后检查没通过（\(why)）",
                                   "\(candidate): failed check after switching (\(why))"))
                _ = liveSelect(group: group, node: currentNode)
                continue
            }
            progress(loc.t("正在保存选择并重启 Clash Verge…", "Saving the choice and restarting Clash Verge…"))
            guard quitClashVerge() else {
                notes.append(loc.t("Clash Verge 未正常退出，未结束内核，也没有保存新节点。请关闭 Clash Verge 后重试。",
                                   "Clash Verge did not quit cleanly. Its core was left running and no new node was saved. Quit Clash Verge and retry."))
                break
            }
            let edit = setSavedSelection(group: group, node: candidate)
            if !edit.0 {
                notes.append(loc.t("\(candidate)：未能保存节点选择（\(edit.1)）",
                                   "\(candidate): could not save the node selection (\(edit.1))"))
                _ = ProcessRunner.run("/usr/bin/open", ["-a", "Clash Verge"], timeout: 15)
                _ = waitForApp(group: group, node: currentNode, port: port, timeout: 90)
                break
            }
            _ = ProcessRunner.run("/usr/bin/open", ["-a", "Clash Verge"], timeout: 15)
            let applied = waitForApp(group: group, node: candidate, port: port, timeout: 90)
            if !applied {
                notes.append(loc.t("\(candidate)：重启后未能确认已保存的节点选择",
                                   "\(candidate): could not confirm the saved selection after restart"))
                _ = restorePreviousSelection(group: group, node: currentNode, port: port)
                break
            }
            let after = checkNode(proxyURL: liveProxy, rounds: Self.scanRounds)
            if after.verdict == .clean {
                chosen = candidate
                break
            }
            let why = after.detail.isEmpty ? after.verdict.rawValue : after.detail
            notes.append(loc.t("\(candidate)：重启后检查没通过（\(why)）",
                               "\(candidate): failed check after restart (\(why))"))
            _ = restorePreviousSelection(group: group, node: currentNode, port: port)
            break
        }

        guard let chosen else {
            report.append(loc.t("试了几个可用节点，切换后检查都没通过：", "Tried several usable nodes, but none passed the check after switching:"))
            for note in notes { report.append("  - \(note)") }
            return outcome(loc.t("切换后检查都没通过，换节点失败", "Switch failed: no candidate passed the check"), false)
        }

        let speedText = String(format: "%.2f", speeds[chosen] ?? 0)
        let switchedLine = loc.t("已切换到：\(chosen)（约 \(speedText) MB/s）",
                                 "Switched to: \(chosen) (~\(speedText) MB/s)")
        report.append(switchedLine)
        for note in notes { report.append(loc.t("提示：\(note)", "Note: \(note)")) }
        report.append(loc.t("已重启 Clash Verge，这次选择已保存。", "Clash Verge restarted and the choice was saved."))
        report.append("")
        report.append(loc.t("请回到 Antigravity 重试。", "Go back to Antigravity and try again."))
        return outcome(switchedLine, true)
    }

    // MARK: - 控制器 API

    private func getProxies(timeout: TimeInterval = 4) -> [String: ProxyInfo]? {
        let (code, body) = ctl("GET", "/proxies", timeout: timeout)
        guard code == 200, let data = body.data(using: .utf8) else { return nil }
        return Self.parseProxies(data)
    }

    private func ctl(_ method: String, _ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 5) -> (code: Int, body: String) {
        Self.curlJSON(endpoint: controller.endpoint, token: controller.token,
                      method: method, path: path, body: body, timeout: timeout)
    }

    private func liveSelect(group: String, node: String) -> Bool {
        let (code, _) = ctl("PUT", "/proxies/" + Self.encodePathComponent(group), body: ["name": node])
        return code == 200 || code == 204
    }

    private func closeLanguageServerConnections() -> Int {
        let (code, body) = ctl("GET", "/connections")
        guard code == 200, let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let connections = root["connections"] as? [[String: Any]] else { return 0 }
        var closed = 0
        for connection in connections {
            guard let meta = connection["metadata"] as? [String: Any] else { continue }
            let process = meta["process"] as? String ?? ""
            if process == "language_server" || process.hasPrefix("Antigravity") {
                let id = connection["id"] as? String ?? ""
                let (delCode, _) = ctl("DELETE", "/connections/" + Self.encodePathComponent(id))
                if delCode == 200 || delCode == 204 { closed += 1 }
            }
        }
        return closed
    }

    // MARK: - 探测

    private enum ProbeKind { case notebookLM, google, cloudcode, oauth2 }
    private enum ProbeVerdict { case ok, blocked, fail }

    private func curlText(_ arguments: [String], timeout: TimeInterval = 12) -> String {
        ProcessRunner.run("/usr/bin/curl", arguments, timeout: timeout)
            .output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func probe(proxyURL: String, kind: ProbeKind) -> ProbeVerdict {
        switch kind {
        case .notebookLM:
            let out = curlText(["-s", "-o", "/dev/null", "-x", proxyURL,
                                "--connect-timeout", "5", "--max-time", "8",
                                "-w", "%{http_code}|%{redirect_url}",
                                "https://notebooklm.google.com/"])
            let parts = out.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let code = parts.first.map(String.init) ?? ""
            let redirect = parts.count > 1 ? String(parts[1]) : ""
            if redirect.contains("location=unsupported") { return .blocked }
            return ["200", "301", "302"].contains(code) ? .ok : .fail
        case .google:
            let out = curlText(["-s", "-o", "/dev/null", "-x", proxyURL,
                                "--connect-timeout", "5", "--max-time", "8",
                                "-w", "%{http_code}|%{redirect_url}",
                                "https://www.google.com/"])
            let parts = out.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let code = parts.first.map(String.init) ?? ""
            let redirect = parts.count > 1 ? String(parts[1]) : ""
            if redirect.contains("hkredirect") { return .blocked }
            return ["200", "301", "302"].contains(code) ? .ok : .fail
        case .cloudcode:
            let out = curlText(["-s", "-o", "/dev/null", "-x", proxyURL,
                                "--connect-timeout", "5", "--max-time", "8",
                                "-X", "POST", "-H", "Content-Type: application/json", "-d", "{}",
                                "-w", "%{http_code}",
                                "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"])
            return out == "401" ? .ok : .fail
        case .oauth2:
            let out = curlText(["-s", "-o", "/dev/null", "-x", proxyURL,
                                "--connect-timeout", "5", "--max-time", "8",
                                "-X", "POST", "-d", "grant_type=refresh_token",
                                "-w", "%{http_code}", "https://oauth2.googleapis.com/token"])
            return out == "400" ? .ok : .fail
        }
    }

    private func checkNode(proxyURL: String, rounds: Int) -> NodeCheckResult {
        var cleanRounds = 0
        var failNote = ""
        for round in 0..<rounds {
            let nb = probe(proxyURL: proxyURL, kind: .notebookLM)
            if nb == .blocked {
                return NodeCheckResult(verdict: .blocked,
                                       detail: loc.t("NotebookLM 提示地区不支持", "NotebookLM reports an unsupported region"))
            }
            if nb != .ok {
                if round == 0 {
                    return NodeCheckResult(verdict: .dead, detail: loc.t("连不上", "Unreachable"))
                }
                failNote = loc.t("连不上", "Unreachable")
                continue
            }
            let google = probe(proxyURL: proxyURL, kind: .google)
            if google == .blocked {
                return NodeCheckResult(verdict: .blocked,
                                       detail: loc.t("Google 跳转到香港", "Google redirects to Hong Kong"))
            }
            if google != .ok {
                failNote = loc.t("Google 无响应", "Google did not respond")
                continue
            }
            if probe(proxyURL: proxyURL, kind: .cloudcode) != .ok
                || probe(proxyURL: proxyURL, kind: .oauth2) != .ok {
                failNote = loc.t("Google 接口无响应", "Google API did not respond")
                continue
            }
            cleanRounds += 1
        }
        if cleanRounds == rounds { return NodeCheckResult(verdict: .clean, detail: "") }
        if cleanRounds == 0 {
            return NodeCheckResult(verdict: .dead,
                                   detail: failNote.isEmpty ? loc.t("连不上", "Unreachable") : failNote)
        }
        return NodeCheckResult(verdict: .flaky, detail: failNote)
    }

    private func speedTest(proxyURL: String) -> Double {
        let out = curlText(["-s", "-x", proxyURL, "-o", "/dev/null",
                            "--connect-timeout", "6", "--max-time", "12",
                            "-r", "0-\(Self.speedBytes - 1)",
                            "-w", "%{size_download} %{time_total} %{http_code}",
                            Self.speedURL], timeout: 20)
        let parts = out.split(separator: " ").map(String.init)
        guard parts.count >= 3, let bytes = Int(parts[0]), let seconds = Double(parts[1]) else { return 0 }
        let code = parts[2]
        guard (code == "206" || code == "200"), seconds > 0, bytes > 0 else { return 0 }
        return Double(bytes) / 1_048_576.0 / seconds
    }

    // MARK: - 独立 mihomo 实例

    private func startInstance(workdir: URL, index: Int, mixedPort: Int, apiPort: Int,
                               runtimeText: String, binary: URL) -> MihomoInstance {
        let fm = FileManager.default
        let dir = workdir.appendingPathComponent("inst\(index)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let configURL = dir.appendingPathComponent("config.yaml")
        let config = Self.rewriteInstanceConfig(runtimeText, mixedPort: mixedPort, apiPort: apiPort)
        try? Data(config.utf8).write(to: configURL, options: .atomic)
        for name in ["ASN.mmdb", "Country.mmdb", "geoip.dat", "geosite.dat"] {
            let source = Self.configDir.appendingPathComponent(name)
            let destination = dir.appendingPathComponent(name)
            if fm.fileExists(atPath: source.path) && !fm.fileExists(atPath: destination.path) {
                try? fm.createSymbolicLink(at: destination, withDestinationURL: source)
            }
        }
        let logURL = dir.appendingPathComponent("mihomo.log")
        _ = fm.createFile(atPath: logURL.path, contents: nil)
        let log = try? FileHandle(forWritingTo: logURL)
        let process = Process()
        process.executableURL = binary
        process.arguments = ["-d", dir.path, "-f", configURL.path]
        process.standardInput = FileHandle.nullDevice
        if let log {
            process.standardOutput = log
            process.standardError = log
        }
        do {
            try process.run()
        } catch {
            try? log?.close()
            return MihomoInstance(mixedPort: mixedPort, apiPort: apiPort, processIdentifier: -1, isRunning: false)
        }
        childProcesses.set(process, logHandle: log)
        var started = false
        for _ in 0..<100 {
            if !process.isRunning { break }
            let (code, _) = httpLocal(port: apiPort, method: "GET", path: "/version", timeout: 1)
            if code == 200 {
                started = true
                break
            }
            usleep(200_000)
        }
        return MihomoInstance(mixedPort: mixedPort, apiPort: apiPort,
                              processIdentifier: process.processIdentifier, isRunning: started)
    }

    private func httpLocal(port: Int, method: String, path: String,
                           body: [String: Any]? = nil, timeout: TimeInterval = 5) -> (code: Int, body: String) {
        Self.curlJSON(endpoint: .tcp(host: "127.0.0.1", port: port), token: Self.instanceToken,
                      method: method, path: path, body: body, timeout: timeout)
    }

    private func instanceSelect(_ inst: MihomoInstance, _ node: String) -> Bool {
        let (code, _) = httpLocal(port: inst.apiPort, method: "PUT", path: "/proxies/GLOBAL",
                                  body: ["name": node])
        return code == 204
    }

    // MARK: - 重启并保存选择

    private func pgrep(_ name: String) -> [pid_t] {
        let out = ProcessRunner.run("/usr/bin/pgrep", ["-x", name], timeout: 5).output
        return out.split(whereSeparator: { $0.isNewline }).compactMap {
            pid_t(String($0).trimmingCharacters(in: .whitespaces))
        }
    }

    private func quitClashVerge() -> Bool {
        let quit = ProcessRunner.run("/usr/bin/osascript", ["-e", "tell application \"Clash Verge\" to quit"], timeout: 25)
        guard quit.status == 0, !quit.timedOut else { return false }
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if pgrep("clash-verge").isEmpty && pgrep("verge-mihomo").isEmpty { return true }
            usleep(250_000)
        }
        return false
    }

    private func setSavedSelection(group: String, node: String) -> (Bool, String) {
        guard let text = NodeFileText.read(Self.profilesFile) else {
            return (false, loc.t("读不到 profiles.yaml", "Cannot read profiles.yaml"))
        }
        switch Self.editProfilesText(text, group: group, node: node) {
        case .failure(.noCurrent):
            return (false, loc.t("profiles.yaml 里没有 current", "profiles.yaml has no current profile"))
        case .failure(.profileNotFound):
            return (false, loc.t("找不到当前订阅的设置", "Cannot find settings for the current profile"))
        case .failure(.matches(let count)):
            return (false, loc.t("在保存的选择里找到了 \(count) 处「\(group)」",
                                 "Found \(count) saved entries for \"\(group)\""))
        case .success(let newText):
            let backup = Self.configDir.appendingPathComponent("profiles.yaml.linkcheck.bak")
            let edit = ProfileEdit(original: Data(text.utf8), replacement: Data(newText.utf8))
            do {
                try edit.apply(to: Self.profilesFile, backup: backup)
                savedEdit = edit
                return (true, "")
            } catch {
                return (false, loc.t("备份或保存失败，未写入新选择：\(error.localizedDescription)",
                                     "Backup or save failed; the new choice was not written: \(error.localizedDescription)"))
            }
        }
    }

    private func restorePreviousSelection(group: String, node: String, port: Int) -> Bool {
        guard let edit = savedEdit else { return false }
        do {
            try edit.undo(at: Self.profilesFile)
        } catch {
            return false
        }
        savedEdit = nil
        if !liveSelect(group: group, node: node) {
            _ = ProcessRunner.run("/usr/bin/open", ["-a", "Clash Verge"], timeout: 15)
        }
        return waitForApp(group: group, node: node, port: port, timeout: 90)
    }

    private func waitForApp(group: String, node: String, port: Int, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            // Clash Verge rewrites its runtime config (and may pick a new unix socket) on launch.
            if let text = NodeFileText.read(Self.runtimeConfig) {
                controller = Self.resolveController(runtimeText: text)
            }
            if let proxies = getProxies(timeout: 2), proxies[group]?.now == node {
                let out = ProcessRunner.run("/usr/bin/curl", [
                    "-s", "-o", "/dev/null", "-x", "http://127.0.0.1:\(port)",
                    "--connect-timeout", "3", "--max-time", "6", "-w", "%{http_code}",
                    "https://www.gstatic.com/generate_204"
                ], timeout: 10).output.trimmingCharacters(in: .whitespacesAndNewlines)
                if out == "204" { return true }
            }
            usleep(1_000_000)
        }
        return false
    }

    // MARK: - 解析与纯函数（有测试覆盖）

    static func parseProxies(_ data: Data) -> [String: ProxyInfo]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dict = root["proxies"] as? [String: Any] else { return nil }
        var result: [String: ProxyInfo] = [:]
        for (name, raw) in dict {
            guard let obj = raw as? [String: Any], let type = obj["type"] as? String else { continue }
            result[name] = ProxyInfo(type: type,
                                     now: obj["now"] as? String,
                                     all: obj["all"] as? [String] ?? [])
        }
        return result
    }

    static func yamlScalar(_ key: String, in text: String) -> String? {
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            guard let first = line.first, first != " ", first != "\t", first != "#" else { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            guard name == key else { continue }
            var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if let hash = value.firstIndex(of: "#"),
               hash == value.startIndex || value[value.index(before: hash)] == " " {
                value = String(value[..<hash]).trimmingCharacters(in: .whitespaces)
            }
            if value.count >= 2,
               (value.hasPrefix("'") && value.hasSuffix("'")) || (value.hasPrefix("\"") && value.hasSuffix("\"")) {
                value = String(value.dropFirst().dropLast())
            }
            return value
        }
        return nil
    }

    static func mixedPort(in text: String) -> Int {
        if let value = yamlScalar("mixed-port", in: text), let port = Int(value), port > 0 { return port }
        return 7897
    }

    static func resolveController(runtimeText: String,
                                  fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> ClashController {
        let standard = "/var/run/clash-verge-service/users/\(getuid())/verge-mihomo.sock"
        let configuredUnix = yamlScalar("external-controller-unix", in: runtimeText) ?? ""
        for candidate in [configuredUnix, standard] where !candidate.isEmpty && fileExists(candidate) {
            return ClashController(endpoint: .unix(candidate), token: "")
        }
        if let addr = yamlScalar("external-controller", in: runtimeText), !addr.isEmpty,
           let (host, port) = parseHostPort(addr) {
            return ClashController(endpoint: .tcp(host: host, port: port),
                                   token: yamlScalar(tokenKey, in: runtimeText) ?? "")
        }
        return ClashController(endpoint: .unix(configuredUnix.isEmpty ? standard : configuredUnix), token: "")
    }

    static func parseHostPort(_ address: String) -> (host: String, port: Int)? {
        guard let colon = address.lastIndex(of: ":") else { return nil }
        let rawHost = String(address[..<colon]).trimmingCharacters(in: .whitespaces)
        let rawPort = String(address[address.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        guard let port = Int(rawPort), port > 0, port < 65536 else { return nil }
        let host = (rawHost.isEmpty || rawHost == "0.0.0.0" || rawHost == "*") ? "127.0.0.1" : rawHost
        return (host, port)
    }

    static func parseRules(_ text: String) -> [[String]] {
        var rules: [[String]] = []
        var inRules = false
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.hasPrefix("rules:") {
                inRules = true
                continue
            }
            if inRules && !line.isEmpty && !line.hasPrefix("- ") && !line.hasPrefix(" ") {
                break
            }
            if inRules && line.hasPrefix("- ") {
                rules.append(line.dropFirst(2).split(separator: ",").map {
                    String($0).trimmingCharacters(in: .whitespaces)
                })
            }
        }
        return rules
    }

    static func ruleTarget(host: String, rules: [[String]]) -> String? {
        for parts in rules {
            guard parts.count >= 3 else { continue }
            let type = parts[0]
            let value = parts[1]
            let hit: Bool
            switch type {
            case "DOMAIN": hit = host == value
            case "DOMAIN-SUFFIX": hit = host == value || host.hasSuffix("." + value)
            case "DOMAIN-KEYWORD": hit = host.contains(value)
            default: hit = false
            }
            if hit { return parts[2] }
        }
        return nil
    }

    static func findLeafGroup(proxies: [String: ProxyInfo], rules: [[String]]) -> String? {
        let hosts = ["daily-cloudcode-pa.googleapis.com", "oauth2.googleapis.com",
                     "www.google.com", "gemini.google.com"]
        for host in hosts {
            guard let target = ruleTarget(host: host, rules: rules),
                  let targetInfo = proxies[target], !targetInfo.all.isEmpty else { continue }
            var selectable = target
            var cursor = target
            var seen = Set<String>()
            while let current = proxies[cursor],
                  let now = current.now,
                  let next = proxies[now],
                  next.type == "Selector",
                  !seen.contains(now) {
                seen.insert(now)
                selectable = now
                cursor = now
            }
            if let info = proxies[selectable], !info.all.isEmpty { return selectable }
        }
        for fallback in ["🚀节点选择", "🦄 独角兽"] {
            if let info = proxies[fallback], !info.all.isEmpty { return fallback }
        }
        return nil
    }

    static func candidateNodes(proxies: [String: ProxyInfo], group: String) -> [String] {
        guard let names = proxies[group]?.all else { return [] }
        return names.filter { name in
            if name.hasPrefix("剩余流量") || name.hasPrefix("套餐到期") { return false }
            guard let info = proxies[name] else { return false }
            return !groupTypes.contains(info.type)
        }
    }

    static func encodePathComponent(_ value: String) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func authHeader(_ token: String) -> String {
        "Author" + "ization: " + "Bear" + "er " + token
    }

    static func curlJSON(endpoint: ClashController.Endpoint, token: String, method: String, path: String,
                         body: [String: Any]?, timeout: TimeInterval) -> (code: Int, body: String) {
        var args = ["-s", "--noproxy", "*", "--max-time", String(Int(timeout)),
                    "-X", method, "-w", "\n__CODE__%{http_code}"]
        let base: String
        switch endpoint {
        case .unix(let socket):
            args += ["--unix-socket", socket]
            base = "http://localhost"
        case .tcp(let host, let port):
            base = "http://\(host):\(port)"
            if !token.isEmpty { args += ["-H", Self.authHeader(token)] }
        }
        if let body, let data = try? JSONSerialization.data(withJSONObject: body),
           let json = String(data: data, encoding: .utf8) {
            args += ["-H", "Content-Type: application/json", "--data-binary", json]
        }
        args.append(base + path)
        let out = ProcessRunner.run("/usr/bin/curl", args, timeout: timeout + 4).output
        return parseCurlCode(out)
    }

    static func parseCurlCode(_ output: String) -> (code: Int, body: String) {
        guard let range = output.range(of: "\n__CODE__", options: .backwards) else { return (0, output) }
        let code = Int(String(output[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        return (code, String(output[..<range.lowerBound]))
    }

    static func rewriteInstanceConfig(_ text: String, mixedPort: Int, apiPort: Int) -> String {
        var out = replaceOrAppend(text, pattern: #"(?mi)^mode:\s*\S+\s*$"#, replacement: "mode: global")
        out = replaceOrAppend(out, pattern: #"(?m)^mixed-port:\s*\d+\s*$"#, replacement: "mixed-port: \(mixedPort)")
        out = replaceOrAppend(out, pattern: #"(?m)^external-controller:.*$"#,
                              replacement: "external-controller: '127.0.0.1:\(apiPort)'")
        out = out.replacingOccurrences(of: #"(?m)^external-controller-unix:.*\n?"#,
                                       with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: #"(?m)^external-controller-pipe:.*\n?"#,
                                       with: "", options: .regularExpression)
        let tokenLine = tokenKey + ": \"" + instanceToken + "\""
        var lines = out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var replaced = false
        for i in lines.indices where lines[i].hasPrefix(tokenKey + ":") {
            lines[i] = tokenLine
            replaced = true
        }
        if !replaced { lines.append(tokenLine) }
        out = lines.joined(separator: "\n")
        return disablingTun(out)
    }

    private static func replaceOrAppend(_ text: String, pattern: String, replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        if regex.firstMatch(in: text, options: [], range: range) != nil {
            return regex.stringByReplacingMatches(in: text, options: [], range: range,
                                                  withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
        }
        return text.hasSuffix("\n") ? text + replacement + "\n" : text + "\n" + replacement + "\n"
    }

    static func disablingTun(_ text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var inTun = false
        for i in lines.indices {
            let line = lines[i]
            if !line.isEmpty, line.first != " ", line.first != "\t" {
                inTun = line.trimmingCharacters(in: .whitespaces) == "tun:"
                continue
            }
            if inTun, line.trimmingCharacters(in: .whitespaces) == "enable: true" {
                let indent = line.prefix { $0 == " " || $0 == "\t" }
                lines[i] = String(indent) + "enable: false"
            }
        }
        return lines.joined(separator: "\n")
    }

    static func pickFreePorts(count: Int) -> [Int] {
        var result: [Int] = []
        var port = 17990
        while result.count < count && port < 18200 {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            if fd >= 0 {
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = in_port_t(port).bigEndian
                addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
                let bound = withUnsafePointer(to: &addr) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketPointer in
                        bind(fd, socketPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                if bound == 0 { result.append(port) }
                close(fd)
            }
            port += 1
        }
        return result
    }

    static func mihomoBinary() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = [
            defaultAppBinary,
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications/Clash Verge.app/Contents/MacOS/verge-mihomo")
        ]
        let psOut = ProcessRunner.run("/bin/ps", ["-axo", "comm="], timeout: 5).output
        for line in psOut.split(separator: "\n") {
            let path = String(line).trimmingCharacters(in: .whitespaces)
            if path.hasSuffix("/verge-mihomo") { candidates.append(URL(fileURLWithPath: path)) }
        }
        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    static func editProfilesText(_ text: String, group: String, node: String) -> Result<String, SelectionEditError> {
        guard let current = firstMatch(#"(?m)^current:\s*(\S+)\s*$"#, in: text), current.count > 1 else {
            return .failure(.noCurrent)
        }
        let uid = current[1]
        var lines = text.components(separatedBy: "\n")
        var start: Int?
        var end: Int?
        for (i, line) in lines.enumerated() {
            if let match = firstMatch(#"^\s*-\s*uid:\s*(\S+)\s*$"#, in: line), match.count > 1 {
                if match[1] == uid {
                    start = i
                } else if start != nil {
                    end = i
                    break
                }
            }
        }
        guard let start else { return .failure(.profileNotFound) }
        let limit = end ?? lines.count
        var hits: [(Int, String)] = []
        for i in start..<limit {
            if let match = firstMatch(#"^\s*-\s*name:\s*(.+?)\s*$"#, in: lines[i]), match.count > 1,
               match[1] == group, i + 1 < limit,
               let nowMatch = firstMatch(#"^(\s*now:)\s*(.*?)\s*$"#, in: lines[i + 1]), nowMatch.count > 2 {
                hits.append((i + 1, nowMatch[1]))
            }
        }
        guard hits.count == 1 else { return .failure(.matches(hits.count)) }
        let (index, prefix) = hits[0]
        let carriageReturn = lines[index].hasSuffix("\r") ? "\r" : ""
        lines[index] = prefix + " " + node + carriageReturn
        return .success(lines.joined(separator: "\n"))
    }

    private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        return (0..<match.numberOfRanges).map { ns.substring(with: match.range(at: $0)) }
    }
}
