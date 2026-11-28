import AppKit

/// A self-contained feature of Unified (corners, tiling, ...).
///
/// To add a feature: create a folder under `Modules/`, implement this protocol,
/// and append an instance to `AppDelegate.modules`. The app handles the
/// enable/disable toggle, persistence of that toggle, and the menu section.
protocol Module: AnyObject {
    /// Stable identifier, used for defaults keys (`module.<id>.enabled`).
    var id: String { get }
    /// Section title in the status menu.
    var title: String { get }
    /// Whether the module is on when the user never toggled it.
    var enabledByDefault: Bool { get }

    func start()
    func stop()

    /// Items shown under the module's section while it is enabled.
    /// Called every time the menu opens, so it can reflect live state.
    func menuItems() -> [NSMenuItem]

    /// SF Symbol to show in the menu bar instead of the default icon while
    /// this module wants attention (e.g. Keep Awake is active), or nil.
    /// Call `statusChanged()` after this value changes.
    var statusSymbol: String? { get }

    /// Default shortcut that turns the whole module on/off, or nil. Lives at
    /// the app level so it still works while the module is off. Override
    /// with the `toggle-<id>` hotkey name.
    var toggleHotkey: String? { get }
}

enum ModuleEvents {
    static let statusDidChange = Notification.Name("Unified.moduleStatusDidChange")
}

extension Module {
    var enabledByDefault: Bool { true }
    var statusSymbol: String? { nil }
    var toggleHotkey: String? { nil }

    func statusChanged() {
        NotificationCenter.default.post(name: ModuleEvents.statusDidChange, object: self)
    }

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "module.\(id).enabled") as? Bool ?? enabledByDefault }
        set { UserDefaults.standard.set(newValue, forKey: "module.\(id).enabled") }
    }
}
