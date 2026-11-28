import AppKit

/// Listen-only global keyboard tap, shared by any module that needs to see
/// key presses. It never blocks or changes events. It needs the Accessibility
/// permission Unified already has for tiling. macOS hides keys typed in
/// password fields (Secure Input) from every tap, this one included.
final class KeyMonitor {
    private let handler: (NSEvent) -> Void
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    init(handler: @escaping (NSEvent) -> Void) {
        self.handler = handler
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
                                          options: .listenOnly, eventsOfInterest: mask,
                                          callback: keyTapCallback, userInfo: refcon) else {
            NSLog("Unified: key event tap unavailable (Accessibility permission?)")
            return false
        }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    fileprivate func receive(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .keyDown:
            if let nsEvent = NSEvent(cgEvent: event) { handler(nsEvent) }
        default:
            break
        }
    }
}

private let keyTapCallback: CGEventTapCallBack = { _, type, event, refcon in
    if let refcon {
        Unmanaged<KeyMonitor>.fromOpaque(refcon).takeUnretainedValue().receive(type, event)
    }
    return Unmanaged.passUnretained(event)
}
