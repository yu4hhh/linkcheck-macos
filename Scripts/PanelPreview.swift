import AppKit
import SwiftUI

@main
struct PanelPreview {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let defaults = UserDefaults(suiteName: "linkcheck.preview")!
        defaults.removePersistentDomain(forName: "linkcheck.preview")
        defaults.set(AppLanguage.chinese.rawValue, forKey: AppSettings.Key.language)
        let settings = AppSettings(defaults: defaults)
        let outputDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("docs/screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let blocked = [
            Target.apple: ProbeResult.http(200, milliseconds: 20),
            Target.cloudflare: ProbeResult.http(204, milliseconds: 30),
            Target.chatGPT: ProbeResult.http(200, milliseconds: 800),
            Target.claude: ProbeResult.http(302, milliseconds: 900),
            Target.gemini: ProbeResult.http(200, milliseconds: 500),
            Target.antigravity: ProbeResult.antigravity(httpCode: 401, milliseconds: 2671,
                                                        regionBlocked: true, regionChecked: true)
        ]
        var healthy = blocked
        healthy[.antigravity] = .antigravity(httpCode: 401, milliseconds: 2671,
                                             regionBlocked: false, regionChecked: true)

        // Render the action without requiring Clash Verge on the build machine.
        settings.nodeFixMode = .command
        settings.nodeFixCommand = ":"
        render(snapshot: Snapshot(results: healthy, date: .now), settings: settings,
               appearance: .aqua, name: "panel-light.png", to: outputDirectory)
        render(snapshot: Snapshot(results: healthy, date: .now), settings: settings,
               appearance: .darkAqua, name: "panel-dark.png", to: outputDirectory)
        render(snapshot: Snapshot(results: blocked, date: .now), settings: settings,
               appearance: .aqua, name: "panel-blocked-light.png", to: outputDirectory)
        render(snapshot: Snapshot(results: blocked, date: .now), settings: settings,
               appearance: .darkAqua, name: "panel-blocked-dark.png", to: outputDirectory)

        let switchedModel = PanelModel()
        switchedModel.loc = settings.loc
        switchedModel.state = .online(Snapshot(results: blocked, date: .now), refreshing: false)
        switchedModel.switchNote = "已切换到：🇺🇸美国圣何塞07-1.0倍（约 0.42 MB/s）"
        render(model: switchedModel, settings: settings, appearance: .aqua,
               name: "preview-switched.png", to: outputDirectory)

        let switchingModel = PanelModel()
        switchingModel.loc = settings.loc
        switchingModel.state = .online(Snapshot(results: blocked, date: .now), refreshing: false)
        switchingModel.switching = true
        switchingModel.switchProgress = "正在扫描并切换节点，约 1–2 分钟…"
        render(model: switchingModel, settings: settings, appearance: .aqua,
               name: "preview-switching.png", to: outputDirectory)
    }

    @MainActor
    private static func render(snapshot: Snapshot, settings: AppSettings,
                               appearance: NSAppearance.Name, name: String,
                               to directory: URL) {
        let model = PanelModel()
        model.loc = settings.loc
        model.state = .online(snapshot, refreshing: false)
        render(model: model, settings: settings, appearance: appearance, name: name, to: directory)
    }

    @MainActor
    private static func render(model: PanelModel, settings: AppSettings,
                               appearance: NSAppearance.Name, name: String,
                               to directory: URL) {
        let view = LinkPanel(model: model, settings: settings, refresh: {}, switchNode: {},
                             openSettings: {}, quit: {})
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: appearance)
        let size = host.fittingSize
        host.setFrameSize(size)
        host.layoutSubtreeIfNeeded()
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            fatalError("Unable to allocate \(name)")
        }
        host.cacheDisplay(in: host.bounds, to: image)
        guard let png = image.representation(using: .png, properties: [:]) else {
            fatalError("Unable to encode \(name)")
        }
        try! png.write(to: directory.appendingPathComponent(name))
        print("Rendered \(name): \(size)")
    }
}
