import AppKit
import SwiftUI

@main
struct SettingsPreview {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let suite = "linkcheck.preview.settings"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set(AppLanguage.chinese.rawValue, forKey: AppSettings.Key.language)
        let settings = AppSettings(defaults: defaults)
        let outputDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("docs/screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        for (filename, appearance) in [("settings-light.png", NSAppearance.Name.aqua),
                                       ("settings-dark.png", .darkAqua)] {
            let view = SettingsView(settings: settings, diagnostics: { "LinkCheck preview diagnostics" },
                                    versionOverride: "0.3.0")
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: appearance)
            let size = host.fittingSize
            host.setFrameSize(size)
            host.layoutSubtreeIfNeeded()
            guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                fatalError("Unable to render \(filename)")
            }
            host.cacheDisplay(in: host.bounds, to: image)
            guard let png = image.representation(using: .png, properties: [:]) else {
                fatalError("Unable to encode \(filename)")
            }
            try! png.write(to: outputDirectory.appendingPathComponent(filename))
            print("Rendered \(filename): \(size)")
        }
    }
}
