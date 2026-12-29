import AppKit

@MainActor
enum AppSettings {
    static let changed = Notification.Name("r6.appSettingsChanged")
    static let editorFontChanged = Notification.Name("r6.editorFontChanged")
    private static let appearanceKey = "r6.appearanceMode"
    private static let nightKey = "r6.nightTheme"
    private static let motionKey = "r6.editor.motion"
    private static let systemScrollbarsKey = "r6.useSystemScrollbars"
    private static let fontKey = "r6.editor.font"

    private static let replacementsKey = "r6.editor.inputReplacements"
    private static var replacements = InputReplacements.load(UserDefaults.standard.data(forKey: replacementsKey))

    static var inputReplacements: InputReplacements {
        get { replacements }
        set {
            guard newValue != replacements, newValue.validationError == nil,
                  let data = try? JSONEncoder().encode(newValue) else { return }
            replacements = newValue
            if newValue == InputReplacements() {
                UserDefaults.standard.removeObject(forKey: replacementsKey)
            } else {
                UserDefaults.standard.set(data, forKey: replacementsKey)
            }
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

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

    enum AppearanceMode: String, CaseIterable {
        case system, light, dark

        var title: String {
            switch self {
            case .system: "시스템"
            case .light: "라이트"
            case .dark: "다크"
            }
        }
    }

    // Night writing overrides the appearance without replacing the user's previous mode.
    static var appearanceMode: AppearanceMode {
        get {
            if nightTheme { return .dark }
            let stored = UserDefaults.standard.string(forKey: appearanceKey)
            return stored.flatMap(AppearanceMode.init(rawValue:)) ?? .system
        }
        set {
            guard nightTheme || newValue != appearanceMode else { return }
            if newValue == .system {
                UserDefaults.standard.removeObject(forKey: appearanceKey)
            } else {
                UserDefaults.standard.set(newValue.rawValue, forKey: appearanceKey)
            }
            if nightTheme { nightTheme = false }
            else { appearanceChanged() }
        }
    }

    static var nightTheme = UserDefaults.standard.bool(forKey: nightKey) {
        didSet {
            UserDefaults.standard.set(nightTheme, forKey: nightKey)
            appearanceChanged()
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
        switch appearanceMode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private static func appearanceChanged() {
        applyAppearance()
        NotificationCenter.default.post(name: changed, object: nil)
    }
}
