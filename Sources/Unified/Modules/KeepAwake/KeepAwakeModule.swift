import AppKit
import IOKit.ps
import IOKit.pwr_mgt

/// Keeps the Mac awake (the core of Amphetamine): indefinitely, for a set
/// time, or while an app is running. Uses a single IOPM assertion, the same
/// mechanism as `caffeinate`, so there is nothing running between events.
final class KeepAwakeModule: Module {
    let id = "keepAwake"
    let title = "Keep Awake"

    private enum Session {
        case indefinite
        case until(Date)
        case whileRunning(pid_t, String)
    }

    private var session: Session?
    private var assertion: IOPMAssertionID = 0
    private var endTimer: Timer?
    private var appObserver: NSObjectProtocol?
    private var powerSource: CFRunLoopSource?
    private var hotkey: UInt32?

    var statusSymbol: String? { session == nil ? nil : "cup.and.saucer.fill" }

    // MARK: - Module

    func start() {
        hotkey = HotkeyCenter.shared.register(named: "keep-awake", default: "ctrl+alt+shift+a") { [weak self] in
            self?.toggleIndefinite()
        }
        if Prefs.keepAwakeAtLaunch { begin(.indefinite) }
    }

    func stop() {
        end()
        if let hotkey { HotkeyCenter.shared.unregister(hotkey) }
        hotkey = nil
    }

    func menuItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if let session {
            items.append(ActionItem("End Session (\(describe(session)))") { [weak self] in self?.end() })
        } else {
            items.append(ActionItem("Start Session") { [weak self] in self?.begin(.indefinite) })
        }

        let durations: [(String, TimeInterval)] = [
            ("15 Minutes", 900), ("30 Minutes", 1800), ("1 Hour", 3600),
            ("2 Hours", 7200), ("4 Hours", 14400), ("8 Hours", 28800),
        ]
        let forItem = NSMenuItem(title: "Start for…", action: nil, keyEquivalent: "")
        forItem.submenu = NSMenu()
        for (label, seconds) in durations {
            forItem.submenu?.addItem(ActionItem(label) { [weak self] in self?.begin(.until(Date().addingTimeInterval(seconds))) })
        }
        items.append(forItem)

        let whileItem = NSMenuItem(title: "Start While App Runs", action: nil, keyEquivalent: "")
        whileItem.submenu = NSMenu()
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
        for app in apps {
            let name = app.localizedName ?? app.bundleIdentifier ?? "App"
            let item = ActionItem(name) { [weak self] in self?.begin(.whileRunning(app.processIdentifier, name)) }
            item.image = app.icon.map { icon in
                let small = icon.copy() as! NSImage
                small.size = NSSize(width: 16, height: 16)
                return small
            }
            whileItem.submenu?.addItem(item)
        }
        items.append(whileItem)

        items += [
            ActionItem("Allow Display Sleep", checked: Prefs.keepAwakeAllowDisplaySleep) { [weak self] in
                Prefs.keepAwakeAllowDisplaySleep.toggle()
                if let session = self?.session { self?.begin(session) } // re-create with the new kind
            },
            .choices("End on Low Battery", options: [("Never", 0), ("10%", 10), ("20%", 20), ("30%", 30)],
                     current: Prefs.keepAwakeBatteryThreshold) { Prefs.keepAwakeBatteryThreshold = $0 },
            ActionItem("Start Session at Launch", checked: Prefs.keepAwakeAtLaunch) {
                Prefs.keepAwakeAtLaunch.toggle()
            },
        ]
        return items
    }

    // MARK: - Sessions

    private func toggleIndefinite() {
        if session == nil { begin(.indefinite) } else { end() }
    }

    private func begin(_ newSession: Session) {
        end(notify: false)
        let type = (Prefs.keepAwakeAllowDisplaySleep
            ? kIOPMAssertPreventUserIdleSystemSleep
            : kIOPMAssertPreventUserIdleDisplaySleep) as CFString
        guard IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          "Unified Keep Awake" as CFString, &assertion) == kIOReturnSuccess else {
            NSLog("Unified: could not create power assertion")
            return
        }
        session = newSession

        switch newSession {
        case .indefinite:
            break
        case .until(let date):
            let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in self?.end() }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common)
            endTimer = timer
        case .whileRunning(let pid, _):
            guard NSRunningApplication(processIdentifier: pid) != nil else { end(); return }
            appObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.processIdentifier == pid { self?.end() }
            }
        }
        watchBattery()
        statusChanged()
    }

    private func end(notify: Bool = true) {
        guard session != nil else { return }
        IOPMAssertionRelease(assertion)
        assertion = 0
        session = nil
        endTimer?.invalidate()
        endTimer = nil
        if let appObserver { NSWorkspace.shared.notificationCenter.removeObserver(appObserver) }
        appObserver = nil
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .defaultMode) }
        powerSource = nil
        if notify { statusChanged() }
    }

    private func describe(_ session: Session) -> String {
        switch session {
        case .indefinite:
            return "indefinitely"
        case .until(let date):
            let minutes = max(1, Int(date.timeIntervalSinceNow / 60))
            return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min left" : "\(minutes) min left"
        case .whileRunning(_, let name):
            return "while \(name) runs"
        }
    }

    // MARK: - Battery

    /// Event-driven: IOKit calls back whenever the power source changes.
    private func watchBattery() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<KeepAwakeModule>.fromOpaque(context).takeUnretainedValue().checkBattery()
        }, context)?.takeRetainedValue() else { return }
        powerSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        checkBattery()
    }

    private func checkBattery() {
        let threshold = Prefs.keepAwakeBatteryThreshold
        guard threshold > 0, session != nil,
              let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  desc[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
                  let level = desc[kIOPSCurrentCapacityKey] as? Int else { continue }
            if level <= threshold { end() }
        }
    }
}
