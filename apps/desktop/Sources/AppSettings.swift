import AppKit

@MainActor
enum AppSettings {
    static let changed = Notification.Name("r6.appSettingsChanged")
    static let editorFontChanged = Notification.Name("r6.editorFontChanged")
    private static let nightKey = "r6.nightTheme"
    private static let motionKey = "r6.editor.motion"
    private static let systemScrollbarsKey = "r6.useSystemScrollbars"
    private static let fontKey = "r6.editor.font"

    private(set) static var paragraphFonts = ParagraphFonts(
        EditorFont(stored: UserDefaults.standard.dictionary(forKey: fontKey))
    )

    static var editorFont: EditorFont {
        get { paragraphFonts.setting }
        set {
            guard newValue != editorFont else { return }
            paragraphFonts = ParagraphFonts(newValue)
            if newValue == EditorFont() {
                UserDefaults.standard.removeObject(forKey: fontKey)
            } else {
                UserDefaults.standard.set(newValue.stored, forKey: fontKey)
            }
            NotificationCenter.default.post(name: editorFontChanged, object: nil)
        }
    }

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

    static var useSystemScrollbars = UserDefaults.standard.bool(forKey: systemScrollbarsKey) {
        didSet {
            guard useSystemScrollbars != oldValue else { return }
            UserDefaults.standard.set(useSystemScrollbars, forKey: systemScrollbarsKey)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    static func applyAppearance() {
        NSApp.appearance = nightTheme ? NSAppearance(named: .darkAqua) : nil
    }
}
