import AppKit
import ApplicationServices

final class TrackedWindow {
    let id: CGWindowID
    let pid: pid_t
    let element: AXUIElement
    let bundleID: String?
    /// Standard, resizable window (a candidate for tiling).
    let isTileable: Bool

    init(id: CGWindowID, pid: pid_t, element: AXUIElement, bundleID: String?, isTileable: Bool) {
        self.id = id
        self.pid = pid
        self.element = element
        self.bundleID = bundleID
        self.isTileable = isTileable
    }

    var isFullscreen: Bool { element.value("AXFullScreen") as Bool? ?? false }
}

protocol WindowTrackerDelegate: AnyObject {
    /// Windows appeared, disappeared, were minimized, hidden, or the space changed.
    /// `settle` is a suggested delay before re-laying out (animations in flight).
    func windowsChanged(settle: TimeInterval)
    /// A window was moved or resized while the mouse button was down.
    func windowDraggedByUser(_ id: CGWindowID)
}

/// Keeps an up-to-date set of windows for every regular app, using one
/// AXObserver per app. Purely event driven: no polling.
final class WindowTracker {
    weak var delegate: WindowTrackerDelegate?
    private(set) var windows: [CGWindowID: TrackedWindow] = [:]

    private var apps: [pid_t: AppWatcher] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        func on(_ name: Notification.Name, _ handler: @escaping (NSRunningApplication?) -> Void) {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                handler(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
            })
        }
        on(NSWorkspace.didLaunchApplicationNotification) { [weak self] app in
            guard let app else { return }
            // Freshly launched apps often reject AX calls for a moment.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.watch(app); self?.sync(pid: app.processIdentifier) }
        }
        on(NSWorkspace.didTerminateApplicationNotification) { [weak self] app in
            guard let self, let pid = app?.processIdentifier else { return }
            self.apps.removeValue(forKey: pid)?.invalidate()
            self.windows = self.windows.filter { $0.value.pid != pid }
            self.delegate?.windowsChanged(settle: 0)
        }
        on(NSWorkspace.didActivateApplicationNotification) { [weak self] app in
            DebugLog.log("app activated: \(app?.localizedName ?? "?") spaces now \(Spaces.currentSpaceIDs())")
            guard let self, let app, self.apps[app.processIdentifier] == nil else { return }
            self.watch(app)
            self.sync(pid: app.processIdentifier)
        }
        on(NSWorkspace.didHideApplicationNotification) { [weak self] _ in self?.delegate?.windowsChanged(settle: 0.1) }
        on(NSWorkspace.didUnhideApplicationNotification) { [weak self] _ in self?.delegate?.windowsChanged(settle: 0.1) }
        // Wait for the Space swipe animation to finish before touching anything.
        on(NSWorkspace.activeSpaceDidChangeNotification) { [weak self] _ in DebugLog.log("SPACE CHANGED → current \(Spaces.currentSpaceIDs()), front app \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
            self?.scanAll(settle: 0.5) }

        scanAll()
    }

    func stop() {
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        apps.values.forEach { $0.invalidate() }
        apps.removeAll()
        windows.removeAll()
    }

    /// Full rescan of every regular app.
    func scanAll(settle: TimeInterval = 0.05) {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != ownPID
        }
        let alive = Set(running.map(\.processIdentifier))
        for pid in apps.keys where !alive.contains(pid) { apps.removeValue(forKey: pid)?.invalidate() }
        for app in running where apps[app.processIdentifier] == nil { watch(app) }
        for pid in apps.keys { sync(pid: pid, notify: false) }
        delegate?.windowsChanged(settle: settle)
    }

    private func watch(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular, app.processIdentifier != ownPID,
              apps[app.processIdentifier] == nil,
              let watcher = AppWatcher(app: app, refcon: Unmanaged.passUnretained(self).toOpaque()) else { return }
        apps[app.processIdentifier] = watcher
    }

    /// Reconciles our window list for one app with what AX reports.
    func sync(pid: pid_t, notify: Bool = true) {
        guard let watcher = apps[pid] else { return }
        let elements: [AXUIElement] = watcher.appElement.value(kAXWindowsAttribute) ?? []
        for element in elements {
            guard let id = element.windowID, windows[id] == nil else { continue }
            let subrole: String? = element.value(kAXSubroleAttribute)
            let role: String? = element.value(kAXRoleAttribute)
            let tileable = role == kAXWindowRole && subrole == kAXStandardWindowSubrole
                && element.isSettable(kAXSizeAttribute) && element.isSettable(kAXPositionAttribute)
            windows[id] = TrackedWindow(id: id, pid: pid, element: element,
                                        bundleID: watcher.bundleID, isTileable: tileable)
            watcher.observe(window: element)
        }
        // Drop windows that no longer exist anywhere (AX only lists the
        // current space, so absence from `elements` alone means nothing).
        let existing = Self.allWindowIDs()
        windows = windows.filter { $0.value.pid != pid || existing.contains($0.key) }
        if notify { delegate?.windowsChanged(settle: 0.05) }
    }

    fileprivate func handle(_ notification: String, element: AXUIElement) {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        switch notification {
        case kAXWindowCreatedNotification:
            // Give the app time to finish configuring the window (subrole etc.).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.sync(pid: pid) }
        case kAXUIElementDestroyedNotification:
            if let id = windows.first(where: { CFEqual($0.value.element, element) })?.key {
                windows.removeValue(forKey: id)
                delegate?.windowsChanged(settle: 0)
            }
        case kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification:
            delegate?.windowsChanged(settle: 0.35)
        case kAXWindowMovedNotification, kAXWindowResizedNotification:
            guard NSEvent.pressedMouseButtons & 1 != 0,
                  let id = windows.first(where: { CFEqual($0.value.element, element) })?.key else { return }
            delegate?.windowDraggedByUser(id)
        default:
            break
        }
    }

    /// Every window number known to the window server, on any space.
    static func allWindowIDs() -> Set<CGWindowID> {
        windowIDs(options: [.optionAll, .excludeDesktopElements])
    }

    /// Window numbers visible right now (current space, not minimized/hidden).
    static func onScreenWindowIDs() -> Set<CGWindowID> {
        windowIDs(options: [.optionOnScreenOnly, .excludeDesktopElements])
    }

    private static func windowIDs(options: CGWindowListOption) -> Set<CGWindowID> {
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        var ids = Set<CGWindowID>()
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            if let n = info[kCGWindowNumber as String] as? CGWindowID { ids.insert(n) }
        }
        return ids
    }
}

private let axCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    Unmanaged<WindowTracker>.fromOpaque(refcon).takeUnretainedValue().handle(notification as String, element: element)
}

/// AX observer for one application.
private final class AppWatcher {
    let appElement: AXUIElement
    let bundleID: String?
    private let observer: AXObserver
    private let refcon: UnsafeMutableRawPointer

    init?(app: NSRunningApplication, refcon: UnsafeMutableRawPointer) {
        let pid = app.processIdentifier
        var observer: AXObserver?
        guard AXObserverCreate(pid, axCallback, &observer) == .success, let observer else { return nil }
        self.observer = observer
        self.refcon = refcon
        self.bundleID = app.bundleIdentifier
        appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5) // never hang on a frozen app

        let added = AXObserverAddNotification(observer, appElement, kAXWindowCreatedNotification as CFString, refcon)
        guard added == .success else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    func observe(window: AXUIElement) {
        for name in [kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification,
                     kAXWindowDeminiaturizedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification] {
            AXObserverAddNotification(observer, window, name as CFString, refcon)
        }
    }

    func invalidate() {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}
