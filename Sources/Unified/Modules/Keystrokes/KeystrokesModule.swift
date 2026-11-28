import AppKit

/// Shows what you type in a bubble on screen (Inputter), for demos and
/// screen recordings. Plain typing builds up a line of text; shortcuts such
/// as ⌘⇧K are shown on their own. The bubble fades after a pause.
///
/// Privacy: nothing is stored or logged. Nothing is shown while a password
/// field has focus (native or web), and Privacy Mode pauses everything.
final class KeystrokesModule: Module {
    let id = "keystrokes"
    let title = "Keystrokes"
    let enabledByDefault = false
    let toggleHotkey: String? = "ctrl+alt+shift+i"

    private lazy var monitor = KeyMonitor { [weak self] event in self?.handle(event) }
    private lazy var bubble: KeystrokeBubble = {
        let bubble = KeystrokeBubble()
        bubble.onAutoHide = { [weak self] in self?.text = ""; self?.lastWasShortcut = false }
        return bubble
    }()
    private var text = ""
    private var lastWasShortcut = false
    private var permissionTimer: Timer?
    private var hotkey: UInt32?
    private var privacyMode = false { didSet { statusChanged() } }


    var statusSymbol: String? { privacyMode ? "keyboard.badge.eye" : nil }

    // MARK: - Module

    func start() {
        permissionTimer = Accessibility.whenTrusted { [weak self] in self?.monitor.start() }
        hotkey = HotkeyCenter.shared.register(named: "keystrokes-privacy", default: "ctrl+alt+shift+p") { [weak self] in
            self?.togglePrivacy()
        }
    }

    func stop() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        monitor.stop()
        if let hotkey { HotkeyCenter.shared.unregister(hotkey) }
        hotkey = nil
        hide(animated: false)
        privacyMode = false
    }

    func menuItems() -> [NSMenuItem] {
        [
            ActionItem("Privacy Mode", checked: privacyMode) { [weak self] in self?.togglePrivacy() },
            .choices("Position", options: [("Left", "left"), ("Middle", "middle"), ("Right", "right")],
                     current: Prefs.keystrokesPosition) { [weak self] in Prefs.keystrokesPosition = $0; self?.preview() },
            .choices("Style", options: BubbleStyle.allCases.map { ($0.name, $0.rawValue) },
                     current: Prefs.keystrokesStyle) { [weak self] in Prefs.keystrokesStyle = $0; self?.preview() },
            .choices("Theme", options: [("System", "system"), ("Dark", "dark"), ("Light", "light")],
                     current: Prefs.keystrokesTheme) { [weak self] in Prefs.keystrokesTheme = $0; self?.preview() },
            .choices("Text Size", options: [("Small", 13.0), ("Medium", 16.0), ("Large", 20.0), ("Huge", 26.0)],
                     current: Prefs.keystrokesFontSize) { [weak self] in Prefs.keystrokesFontSize = $0; self?.preview() },
            .choices("Max Characters", options: [12, 20, 30, 45].map { ("\($0)", $0) },
                     current: Prefs.keystrokesMaxCharacters) { Prefs.keystrokesMaxCharacters = $0 },
            .choices("Hide After", options: [("1 s", 1.0), ("1.5 s", 1.5), ("2 s", 2.0), ("3 s", 3.0), ("5 s", 5.0)],
                     current: Prefs.keystrokesHideAfter) { Prefs.keystrokesHideAfter = $0 },
        ]
    }

    private func togglePrivacy() {
        privacyMode.toggle()
        if privacyMode { hide(animated: false) }
    }

    // MARK: - Input

    private func handle(_ event: NSEvent) {
        guard !privacyMode else { return }
        guard !Self.isPasswordFieldFocused() else { hide(animated: false); return }

        let output = KeyFormatter.format(
            keyCode: event.keyCode, characters: event.characters ?? "",
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            modifiers: event.modifierFlags.intersection([.command, .control, .option, .shift]))

        switch output {
        case .ignore:
            return
        case .replace(let label):
            // Shortcuts and special keys stand alone (held keys just refresh
            // the same label) and clear sooner, like Inputter.
            text = label
            lastWasShortcut = true
            bubble.show(label, hideAfter: min(0.75, Prefs.keystrokesHideAfter))
        case .type(let typed):
            if lastWasShortcut { text = ""; lastWasShortcut = false }
            text += typed
            let limit = Prefs.keystrokesMaxCharacters
            if text.count > limit { text = String(text.suffix(limit)) } // latest keys win
            show(text)
        }
    }

    /// True while a password field has focus, in any app: native secure text
    /// fields and web `<input type="password">` both report the
    /// AXSecureTextField subrole (Safari, Chromium browsers like Dia, Electron).
    /// Fields that turn on macOS Secure Input never reach the key tap at all.
    private static func isPasswordFieldFocused() -> Bool {
        let system = AXUIElementCreateSystemWide()
        guard let focused = system.element(kAXFocusedUIElementAttribute) else { return false }
        return (focused.value(kAXSubroleAttribute) as String?) == kAXSecureTextFieldSubrole
    }

    // MARK: - Bubble

    /// Applies new settings and shows a sample bubble.
    private func preview() {
        bubble.restyle()
        bubble.show("Command ⌘ + K", hideAfter: Prefs.keystrokesHideAfter)
    }

    private func show(_ string: String) {
        bubble.show(string, hideAfter: Prefs.keystrokesHideAfter)
    }

    private func hide(animated: Bool) {
        text = ""
        lastWasShortcut = false
        bubble.hide(animated: animated)
    }
}
