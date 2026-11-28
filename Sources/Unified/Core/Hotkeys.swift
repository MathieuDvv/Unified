import Carbon.HIToolbox
import Foundation

/// A key + modifiers combination, parsed from strings like "alt+shift+space".
struct KeyCombo: Hashable {
    let keyCode: UInt32
    let modifiers: UInt32 // Carbon modifier mask

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init?(_ spec: String) {
        var mods: UInt32 = 0
        var key: UInt32?
        for raw in spec.lowercased().split(separator: "+") {
            let part = raw.trimmingCharacters(in: .whitespaces)
            switch part {
            case "cmd", "command": mods |= UInt32(cmdKey)
            case "alt", "opt", "option": mods |= UInt32(optionKey)
            case "ctrl", "control": mods |= UInt32(controlKey)
            case "shift": mods |= UInt32(shiftKey)
            default:
                // Characters follow the active keyboard layout (AZERTY, QWERTZ...);
                // named keys and the US table are the fallback.
                guard let code = (part.count == 1 ? KeyCombo.layoutKeyCodes()[part] : nil) ?? KeyCombo.keyCodes[part]
                else { return nil }
                key = code
            }
        }
        guard let key else { return nil }
        self.init(keyCode: key, modifiers: mods)
    }

    /// Character -> key code for the current keyboard layout.
    private static func layoutKeyCodes() -> [String: UInt32] {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var map: [String: UInt32] = [:]
        data.withUnsafeBytes { buffer in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in UInt16(0)..<128 {
                var deadKeys: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &chars)
                guard status == noErr, length == 1 else { continue }
                let key = String(utf16CodeUnits: chars, count: 1).lowercased()
                if map[key] == nil, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { map[key] = UInt32(code) }
            }
        }
        return map
    }

    private static let keyCodes: [String: UInt32] = {
        var map: [String: UInt32] = [
            "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
            "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
            "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18,
            "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20,
            "[": 0x21, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29,
            "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E, ".": 0x2F, "`": 0x32,
            "return": 0x24, "enter": 0x24, "tab": 0x30, "space": 0x31, "delete": 0x33, "escape": 0x35,
            "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E,
        ]
        let fKeys: [UInt32] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]
        for (i, code) in fKeys.enumerated() { map["f\(i + 1)"] = code }
        return map
    }()
}

/// Global hotkeys through Carbon's RegisterEventHotKey: no Accessibility
/// permission, no event tap, near-zero cost.
final class HotkeyCenter {
    static let shared = HotkeyCenter()

    private struct Entry {
        let ref: EventHotKeyRef
        let action: () -> Void
    }

    private var entries: [UInt32: Entry] = [:]
    private var nextID: UInt32 = 1
    private var handlerInstalled = false

    /// Registers `action` for `combo`. Returns a token for `unregister`.
    @discardableResult
    func register(_ combo: KeyCombo, action: @escaping () -> Void) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x554E4946), id: id) // 'UNIF'
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            NSLog("Unified: hotkey registration failed (%d) for key %u", status, combo.keyCode)
            return nil
        }
        entries[id] = Entry(ref: ref, action: action)
        return id
    }

    /// Registers a named shortcut: `defaultSpec` unless the user overrode
    /// `name` in the `hotkeys` preference ("none" disables it).
    @discardableResult
    func register(named name: String, default defaultSpec: String, action: @escaping () -> Void) -> UInt32? {
        let spec = Prefs.hotkeyOverrides[name] ?? defaultSpec
        guard spec.lowercased() != "none" else { return nil }
        guard let combo = KeyCombo(spec) else {
            NSLog("Unified: invalid hotkey %@ for %@", spec, name)
            return nil
        }
        return register(combo, action: action)
    }

    func unregister(_ token: UInt32) {
        guard let entry = entries.removeValue(forKey: token) else { return }
        UnregisterEventHotKey(entry.ref)
    }

    fileprivate func fire(_ id: UInt32) {
        entries[id]?.action()
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            if status == noErr {
                HotkeyCenter.shared.fire(hotKeyID.id)
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
