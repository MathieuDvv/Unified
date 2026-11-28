import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Register new features here.
    private let modules: [Module] = [
        ScreenCornersModule(),
        TilingModule(),
        KeepAwakeModule(),
        KeystrokesModule(),
    ]

    private static let defaultSymbol = "square.split.3x1"

    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateIcon()
        NotificationCenter.default.addObserver(forName: ModuleEvents.statusDidChange, object: nil, queue: .main) {
            [weak self] _ in self?.updateIcon()
        }

        for module in modules where module.isEnabled { module.start() }
        for module in modules {
            guard let spec = module.toggleHotkey else { continue }
            HotkeyCenter.shared.register(named: "toggle-\(module.id)", default: spec) { [weak self] in
                self?.toggle(module)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        for module in modules where module.isEnabled { module.stop() }
    }

    // Rebuilt on every open so items always reflect current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for module in modules {
            menu.addItem(.header(module.title))
            menu.addItem(ActionItem("Enabled", checked: module.isEnabled) { [weak self] in
                self?.toggle(module)
            })
            if module.isEnabled {
                module.menuItems().forEach(menu.addItem)
            }
            menu.addItem(.separator())
        }

        let loginEnabled = SMAppService.mainApp.status == .enabled
        menu.addItem(ActionItem("Launch at Login", checked: loginEnabled) {
            do {
                if loginEnabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
            } catch {
                NSLog("Unified: launch at login failed: %@", error.localizedDescription)
            }
        })
        menu.addItem(ActionItem("Quit Unified", key: "q") { NSApp.terminate(nil) })
    }

    private func toggle(_ module: Module) {
        if module.isEnabled { module.stop() } else { module.start() }
        module.isEnabled.toggle()
        updateIcon()
    }

    /// The first enabled module asking for attention picks the icon.
    private func updateIcon() {
        let symbol = modules.lazy.filter(\.isEnabled).compactMap(\.statusSymbol).first ?? Self.defaultSymbol
        statusItem?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Unified")
    }
}
