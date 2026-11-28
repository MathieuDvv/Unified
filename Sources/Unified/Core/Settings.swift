import Foundation

/// Typed UserDefaults-backed preference.
@propertyWrapper
struct Pref<T> {
    let key: String
    let defaultValue: T

    init(wrappedValue: T, _ key: String) {
        self.key = key
        self.defaultValue = wrappedValue
    }

    var wrappedValue: T {
        get { UserDefaults.standard.object(forKey: key) as? T ?? defaultValue }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// All persisted settings live here so they are easy to find and document.
/// Change them from the menu, or from a terminal, e.g.:
///   defaults write app.unified.Unified corners.radius -float 14
enum Prefs {
    // Screen corners
    @Pref("corners.radius") static var cornerRadius: Double = 12
    @Pref("corners.blackMenuBar") static var blackMenuBar: Bool = true
    @Pref("corners.whiteMenuBarText") static var whiteMenuBarText: Bool = true
    @Pref("corners.belowMenuBar") static var cornersBelowMenuBar: Bool = true
    @Pref("corners.hideFromCapture") static var hideCornersFromCapture: Bool = true

    // Tiling
    @Pref("tiling.layout") static var layout: String = ThreeColumnLayout.id
    @Pref("tiling.gap") static var gap: Double = 5
    @Pref("tiling.newWindowsFirst") static var newWindowsFirst: Bool = true
    @Pref("tiling.ratios") static var ratios: [String: Double] = [:]
    @Pref("tiling.floatingApps") static var floatingApps: [String] = [
        "com.apple.systempreferences",
        "com.apple.ActivityMonitor",
        "com.apple.calculator",
    ]
    // Keep awake
    @Pref("keepAwake.allowDisplaySleep") static var keepAwakeAllowDisplaySleep: Bool = false
    @Pref("keepAwake.batteryThreshold") static var keepAwakeBatteryThreshold: Int = 20
    @Pref("keepAwake.atLaunch") static var keepAwakeAtLaunch: Bool = false

    // Keystrokes overlay
    @Pref("keystrokes.position") static var keystrokesPosition: String = "middle"
    @Pref("keystrokes.style") static var keystrokesStyle: String = "system"
    @Pref("keystrokes.theme") static var keystrokesTheme: String = "system"
    @Pref("keystrokes.fontSize") static var keystrokesFontSize: Double = 16
    @Pref("keystrokes.maxCharacters") static var keystrokesMaxCharacters: Int = 20
    @Pref("keystrokes.hideAfter") static var keystrokesHideAfter: Double = 1.5

    /// Optional hotkey overrides: action name -> "alt+shift+k".
    @Pref("hotkeys") static var hotkeyOverrides: [String: String] = [:]
}
