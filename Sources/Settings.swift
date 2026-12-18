import Combine
import Foundation
import ServiceManagement

enum AppLanguage: String, CaseIterable, Hashable, Identifiable, Sendable {
    case system, chinese, english

    var id: String { rawValue }
}

struct Localizer: Equatable, Sendable {
    let isEnglish: Bool

    static let chinese = Localizer(isEnglish: false)
    static let english = Localizer(isEnglish: true)

    func t(_ zh: String, _ en: String) -> String { isEnglish ? en : zh }

    static func resolve(_ language: AppLanguage, preferredLanguages: [String] = Locale.preferredLanguages) -> Localizer {
        switch language {
        case .chinese: return .chinese
        case .english: return .english
        case .system:
            let first = preferredLanguages.first?.lowercased() ?? "en"
            return first.hasPrefix("zh") ? .chinese : .english
        }
    }
}

enum NodeFixMode: String, CaseIterable, Hashable, Identifiable, Sendable {
    case automatic, command, off

    var id: String { rawValue }
}

@MainActor
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func set(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            if service.status != .enabled { try service.register() }
        } else if service.status == .enabled {
            try service.unregister()
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    enum Key {
        static let language = "settings.language"
        static let refreshInterval = "settings.refreshInterval"
        static let showAntigravity = "settings.showAntigravity"
        static let notificationsEnabled = "settings.notificationsEnabled"
        static let nodeFixMode = "settings.nodeFixMode"
        static let nodeFixCommand = "settings.nodeFixCommand"
    }

    static let refreshChoices = [30, 60, 120, 300]

    private let defaults: UserDefaults
    var onChange: (() -> Void)?

    @Published var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Key.language)
            onChange?()
        }
    }

    @Published var refreshInterval: Int {
        didSet {
            defaults.set(refreshInterval, forKey: Key.refreshInterval)
            onChange?()
        }
    }

    @Published var showAntigravity: Bool {
        didSet {
            defaults.set(showAntigravity, forKey: Key.showAntigravity)
            onChange?()
        }
    }

    @Published var notificationsEnabled: Bool {
        didSet {
            defaults.set(notificationsEnabled, forKey: Key.notificationsEnabled)
            onChange?()
        }
    }

    @Published var nodeFixMode: NodeFixMode {
        didSet {
            defaults.set(nodeFixMode.rawValue, forKey: Key.nodeFixMode)
            onChange?()
        }
    }

    @Published var nodeFixCommand: String {
        didSet {
            defaults.set(nodeFixCommand, forKey: Key.nodeFixCommand)
            onChange?()
        }
    }

    @Published var launchAtLogin: Bool {
        didSet { onChange?() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedInterval = defaults.object(forKey: Key.refreshInterval) as? Int ?? 60
        let storedMode = defaults.string(forKey: Key.nodeFixMode).flatMap(NodeFixMode.init(rawValue:)) ?? .automatic
        self.language = defaults.string(forKey: Key.language).flatMap(AppLanguage.init(rawValue:)) ?? .system
        self.refreshInterval = AppSettings.refreshChoices.contains(storedInterval) ? storedInterval : 60
        self.showAntigravity = defaults.object(forKey: Key.showAntigravity) as? Bool ?? true
        self.notificationsEnabled = defaults.bool(forKey: Key.notificationsEnabled)
        self.nodeFixMode = storedMode
        self.nodeFixCommand = defaults.string(forKey: Key.nodeFixCommand) ?? ""
        self.launchAtLogin = Bundle.main.bundleURL.pathExtension == "app" ? LaunchAtLogin.isEnabled : false
    }

    var loc: Localizer { Localizer.resolve(language) }

    var refreshDuration: Duration { .seconds(refreshInterval) }

    func setLaunchAtLogin(_ enabled: Bool) -> String? {
        do {
            try LaunchAtLogin.set(enabled)
            launchAtLogin = LaunchAtLogin.isEnabled
            return nil
        } catch {
            launchAtLogin = LaunchAtLogin.isEnabled
            return error.localizedDescription
        }
    }
}
