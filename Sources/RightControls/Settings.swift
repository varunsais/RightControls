import Foundation

enum MaximizeMode: String, CaseIterable {
    case fillScreen = "fill"
    case nativeFullScreen = "fullscreen"

    var title: String {
        switch self {
        case .fillScreen: return "Fill Screen (Windows-style)"
        case .nativeFullScreen: return "macOS Fullscreen"
        }
    }
}

enum ButtonStyle: String, CaseIterable {
    case coloredWindows = "coloredWindows"
    case windows = "windows"
    case dots = "dots"

    var title: String {
        switch self {
        case .coloredWindows: return "Colored Icons (—  □  ✕)"
        case .windows: return "Monochrome Icons (—  □  ✕)"
        case .dots: return "macOS Dots"
        }
    }
}

enum RightOffsetPreset: Int, CaseIterable {
    case flushRight = 8
    case shift48 = 56
    case shift96 = 104
    case shift144 = 152

    var title: String {
        switch self {
        case .flushRight: return "Flush Right (Default)"
        case .shift48: return "Shifted Left 48px"
        case .shift96: return "Shifted Left 96px"
        case .shift144: return "Shifted Left 144px"
        }
    }
}

@MainActor
final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    static let browserBundleIDs: Set<String> = [
        "com.brave.Browser",
        "com.brave.Browser.beta",
        "com.brave.Browser.nightly",
        "com.vivaldi.Vivaldi",
        "com.vivaldi.Vivaldi.snapshot",
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.apple.Safari",
        "org.mozilla.firefox",
        "com.microsoft.edgemac",
        "company.thebrowser.Browser",
        "app.zen-browser.zen",
        "com.operasoftware.Opera"
    ]

    var isEnabled: Bool {
        get { defaults.object(forKey: "isEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "isEnabled"); notifyChange() }
    }

    var hideLeftDots: Bool {
        get { defaults.object(forKey: "hideLeftDots") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "hideLeftDots"); notifyChange() }
    }

    var autoColorMatch: Bool {
        get { defaults.object(forKey: "autoColorMatch") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoColorMatch"); notifyChange() }
    }

    var browsersOnly: Bool {
        get { defaults.object(forKey: "browsersOnly") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "browsersOnly"); notifyChange() }
    }

    var dockAboveTitlebar: Bool {
        get { defaults.object(forKey: "dockAboveTitlebar") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "dockAboveTitlebar"); notifyChange() }
    }

    var maximizeMode: MaximizeMode {
        get {
            guard let raw = defaults.string(forKey: "maximizeMode"),
                  let mode = MaximizeMode(rawValue: raw) else {
                return .fillScreen
            }
            return mode
        }
        set { defaults.set(newValue.rawValue, forKey: "maximizeMode"); notifyChange() }
    }

    var buttonStyle: ButtonStyle {
        get {
            guard let raw = defaults.string(forKey: "buttonStyle"),
                  let style = ButtonStyle(rawValue: raw) else {
                return .coloredWindows
            }
            return style
        }
        set { defaults.set(newValue.rawValue, forKey: "buttonStyle"); notifyChange() }
    }

    var rightOffset: RightOffsetPreset {
        get {
            let raw = defaults.object(forKey: "rightOffset") as? Int ?? RightOffsetPreset.flushRight.rawValue
            return RightOffsetPreset(rawValue: raw) ?? .flushRight
        }
        set { defaults.set(newValue.rawValue, forKey: "rightOffset"); notifyChange() }
    }

    var onChange: (() -> Void)?

    private init() {}

    private func notifyChange() {
        onChange?()
    }
}
