import AppKit

@MainActor
enum AppSettings {
    static let changed = Notification.Name("r6.appSettingsChanged")
    private static let nightKey = "r6.nightTheme"
    private static let motionKey = "r6.editor.motion"

    static var nightTheme = UserDefaults.standard.bool(forKey: nightKey) {
        didSet {
            UserDefaults.standard.set(nightTheme, forKey: nightKey)
            applyAppearance()
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    // Caret and row animations consult this on every edit, including in standalone documents.
    static var editorMotion = UserDefaults.standard.object(forKey: motionKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(editorMotion, forKey: motionKey)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    static func applyAppearance() {
        NSApp.appearance = nightTheme ? NSAppearance(named: .darkAqua) : nil
    }
}
