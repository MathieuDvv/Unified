import AppKit
import ApplicationServices

/// Automatic tiling window manager.
///
/// - Windows are kept in one ordered list; index 0 of each screen is "main".
/// - Layouts turn that order into frames (see Layouts.swift).
/// - Drag a window onto another to swap them; drag an edge to resize the main column.
final class TilingModule: Module, WindowTrackerDelegate {
    let id = "tiling"
    let title = "Tiling"

    private let tracker = WindowTracker()
    private var order: [CGWindowID] = []
    /// Windows floated with the hotkey (in addition to app rules / dialogs).
    private var manuallyFloated: Set<CGWindowID> = []
    private var slots: [CGWindowID: Slot] = [:]
    private var paused = false
    private var running = false

    private var hotkeyTokens: [UInt32] = []
    private var mouseUpMonitor: Any?
    private var draggedWindow: CGWindowID?
    private var pendingLayout: DispatchWorkItem?
    private var permissionTimer: Timer?

    /// Where a window was last placed, and in which group.
    private struct Slot {
        let frame: CGRect
        let index: Int
        let count: Int
        let area: CGRect
    }

    // MARK: - Module

    func start() {
        permissionTimer = Accessibility.whenTrusted { [weak self] in self?.begin() }
    }

    private func begin() {
        guard !running else { return }
        running = true
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
        tracker.delegate = self
        tracker.start()
        registerHotkeys()
        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            self?.mouseUp()
        }
    }

    func stop() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        guard running else { return }
        running = false
        tracker.stop()
        hotkeyTokens.forEach(HotkeyCenter.shared.unregister)
        hotkeyTokens.removeAll()
        if let mouseUpMonitor { NSEvent.removeMonitor(mouseUpMonitor) }
        mouseUpMonitor = nil
        pendingLayout?.cancel()
        order.removeAll()
        manuallyFloated.removeAll()
        slots.removeAll()
    }

    func menuItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if !Accessibility.isTrusted {
            items.append(ActionItem("Grant Accessibility Access…") { Accessibility.openSettings() })
        }
        items += [
            ActionItem("Paused", checked: paused) { [weak self] in self?.togglePaused() },
            .choices("Layout", options: allLayouts.map { ($0.name, $0.id) }, current: layout.id) { [weak self] id in
                self?.select(layout: id)
            },
            .choices("Gap", options: [0, 5, 8, 12, 16].map { ("\(Int($0)) pt", Double($0)) },
                     current: Prefs.gap) { [weak self] value in
                Prefs.gap = value; self?.layoutNow()
            },
            ActionItem("New Windows Become Main", checked: Prefs.newWindowsFirst) {
                Prefs.newWindowsFirst.toggle()
            },
        ]
        if let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let isFloating = Prefs.floatingApps.contains(bundleID)
            items.append(ActionItem("Always Float \(app.localizedName ?? bundleID)", checked: isFloating) { [weak self] in
                if isFloating { Prefs.floatingApps.removeAll { $0 == bundleID } } else { Prefs.floatingApps.append(bundleID) }
                self?.windowsChanged(settle: 0)
            })
        }
        items.append(ActionItem("Retile Now") { [weak self] in self?.tracker.scanAll() })
        return items
    }

    // MARK: - Layout state

    private var layout: Layout {
        allLayouts.first { $0.id == Prefs.layout } ?? allLayouts[0]
    }

    /// Main column share for `count` windows, remembered per layout and arrangement.
    private func ratio(count: Int) -> CGFloat {
        Prefs.ratios[layout.ratioKey(count: count)].map { CGFloat($0) } ?? layout.defaultRatio(count: count)
    }

    private func setRatio(_ value: CGFloat, count: Int) {
        Prefs.ratios[layout.ratioKey(count: count)] = Double(min(max(value, 0.15), 0.85))
    }

    /// Relative heights of windows inside a stack (default 1 = equal share).
    /// Session-only: window numbers change from one launch to the next.
    private var stackWeights: [CGWindowID: CGFloat] = [:]

    // MARK: - Tracker events

    func windowsChanged(settle: TimeInterval) {
        let known = tracker.windows
        manuallyFloated = manuallyFloated.filter { known[$0] != nil }
        stackWeights = stackWeights.filter { known[$0.key] != nil }
        let floatingApps = Set(Prefs.floatingApps)
        func floats(_ w: TrackedWindow) -> Bool {
            !w.isTileable || manuallyFloated.contains(w.id) || floatingApps.contains(w.bundleID ?? "")
        }
        order.removeAll { known[$0].map(floats) ?? true }
        let present = Set(order)
        let newWindows = known.values.filter { !present.contains($0.id) && !floats($0) }.sorted { $0.id < $1.id }
        for window in newWindows {
            if Prefs.newWindowsFirst { order.insert(window.id, at: 0) } else { order.append(window.id) }
        }
        scheduleLayout(after: settle)
    }

    func windowDraggedByUser(_ id: CGWindowID) {
        if order.contains(id) { draggedWindow = id }
    }

    private func scheduleLayout(after delay: TimeInterval) {
        pendingLayout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.layoutNow() }
        pendingLayout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(delay, 0.03), execute: work)
    }

    // MARK: - Applying layouts

    private func layoutNow() {
        pendingLayout?.cancel()
        guard running, !paused else { return }
        // On screen *and* on the Space being shown: during a Space swipe both
        // Spaces' windows count as on screen, and touching a window from the
        // other Space would make macOS jump back to it.
        let visible = WindowTracker.onScreenWindowIDs()
        let onScreen = order.filter { visible.contains($0) }
        let current = Spaces.onCurrentSpace(onScreen)
        let candidates = onScreen.filter { current.contains($0) }.compactMap { tracker.windows[$0] }.filter { !$0.isFullscreen }

        // Group windows by the screen holding their center.
        let screens = NSScreen.screens.map { (screen: $0, ax: ScreenGeometry.flip($0.frame)) }
        var groups: [Int: [TrackedWindow]] = [:]
        for window in candidates {
            guard let frame = window.element.frame else { continue }
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let index = screens.firstIndex { $0.ax.contains(center) } ?? 0
            groups[index, default: []].append(window)
        }

        let gap = CGFloat(Prefs.gap)
        var newSlots: [CGWindowID: Slot] = [:]
        for (screenIndex, windows) in groups where screenIndex < screens.count {
            let area = ScreenGeometry.flip(screens[screenIndex].screen.visibleFrame).insetBy(dx: gap / 2, dy: gap / 2)
            let frames = layout.frames(count: windows.count, in: area, ratio: ratio(count: windows.count),
                                       weights: windows.map { stackWeights[$0.id] ?? 1 })
            for (i, (window, rect)) in zip(windows, frames).enumerated() {
                let target = rect.insetBy(dx: gap / 2, dy: gap / 2).integral
                newSlots[window.id] = Slot(frame: target, index: i, count: windows.count, area: area)
                apply(target, to: window)
            }
        }
        slots = newSlots
        DebugLog.log("layout: \(candidates.count) tiled of \(onScreen.count) on screen, \(order.count) known")
    }

    private func apply(_ target: CGRect, to window: TrackedWindow) {
        if let current = window.element.frame,
           abs(current.minX - target.minX) < 1, abs(current.minY - target.minY) < 1,
           abs(current.width - target.width) < 1, abs(current.height - target.height) < 1 { return }

        // Apps with "enhanced UI" on (set by assistive tools) animate every
        // AX move; turn it off while we place the window.
        let app = AXUIElementCreateApplication(window.pid)
        let enhanced = app.value("AXEnhancedUserInterface") as Bool? ?? false
        if enhanced { app.set("AXEnhancedUserInterface", kCFBooleanFalse) }
        DebugLog.log("MOVE \(window.bundleID ?? "?") #\(window.id) spaces \(Spaces.spaceIDs(of: window.id)) current \(Spaces.currentSpaceIDs()) → \(target)")
        window.element.setFrame(target)
        if enhanced { app.set("AXEnhancedUserInterface", kCFBooleanTrue) }
    }

    // MARK: - Mouse placement

    private func mouseUp() {
        guard let id = draggedWindow else { return }
        draggedWindow = nil
        // Let the window server settle the final frame.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.handleDrop(id) }
    }

    private func handleDrop(_ id: CGWindowID) {
        guard let window = tracker.windows[id], let frame = window.element.frame, let slot = slots[id] else {
            layoutNow(); return
        }
        let widthChanged = abs(frame.width - slot.frame.width) > 2
        let heightChanged = abs(frame.height - slot.frame.height) > 2
        if widthChanged || heightChanged {
            // Measure in layout space: each tile is inset by half the gap.
            let gap = CGFloat(Prefs.gap)
            let outer = frame.insetBy(dx: -gap / 2, dy: -gap / 2)
            if widthChanged,
               let newRatio = layout.ratio(afterResizing: slot.index, count: slot.count, to: outer, in: slot.area) {
                setRatio(newRatio, count: slot.count)
            }
            if heightChanged { resizeInStack(id, slot: slot, to: outer.height) }
        } else {
            let mouse = NSEvent.mouseLocation
            let cursor = CGPoint(x: mouse.x, y: ScreenGeometry.primaryHeight - mouse.y)
            // Dropped over another tiled window: swap places. Anywhere else
            // (including another screen) the next layout pass handles it.
            if let target = slots.first(where: { $0.key != id && $0.value.frame.contains(cursor) })?.key {
                swapInOrder(id, target)
            }
        }
        layoutNow()
    }

    /// The user changed a stacked window's height: give it a weight that
    /// reproduces that height, scaling the rest of its column to fit.
    private func resizeInStack(_ id: CGWindowID, slot: Slot, to newHeight: CGFloat) {
        let gap = CGFloat(Prefs.gap)
        let column = slots.filter {
            $0.value.area == slot.area && abs($0.value.frame.minX - slot.frame.minX) < 2
                && abs($0.value.frame.width - slot.frame.width) < 2
        }
        guard column.count > 1 else { return } // a full-height column has nothing to trade with
        let total = column.values.reduce(0) { $0 + $1.frame.height + gap }
        let height = min(max(newHeight, total * 0.1), total * 0.9)
        let others = column.keys.filter { $0 != id }.reduce(0) { $0 + (stackWeights[$1] ?? 1) }
        stackWeights[id] = height / (total - height) * others
    }

    // MARK: - Commands

    private func registerHotkeys() {
        let commands: [(String, String, () -> Void)] = [
            ("cycle-layout", "alt+shift+space", { [weak self] in self?.cycleLayout() }),
            ("layout-three-column", "alt+shift+f", { [weak self] in self?.select(layout: ThreeColumnLayout.id) }),
            ("layout-tall", "alt+shift+a", { [weak self] in self?.select(layout: TallLayout.id) }),
            ("layout-fullscreen", "alt+shift+d", { [weak self] in self?.select(layout: FullscreenLayout.id) }),
            ("focus-next", "alt+shift+k", { [weak self] in self?.focus(offset: 1) }),
            ("focus-prev", "alt+shift+j", { [weak self] in self?.focus(offset: -1) }),
            ("focus-main", "alt+shift+m", { [weak self] in self?.focusMain() }),
            ("swap-next", "ctrl+alt+shift+k", { [weak self] in self?.swap(offset: 1) }),
            ("swap-prev", "ctrl+alt+shift+j", { [weak self] in self?.swap(offset: -1) }),
            ("swap-main", "alt+shift+return", { [weak self] in self?.swapMain() }),
            ("shrink-main", "alt+shift+h", { [weak self] in self?.adjustRatio(-0.05) }),
            ("expand-main", "alt+shift+l", { [weak self] in self?.adjustRatio(0.05) }),
            ("toggle-float", "alt+shift+t", { [weak self] in self?.toggleFloat() }),
            ("toggle-tiling", "ctrl+alt+shift+t", { [weak self] in self?.togglePaused() }),
            ("retile", "alt+shift+z", { [weak self] in self?.tracker.scanAll() }),
        ]
        for (name, spec, action) in commands {
            if let token = HotkeyCenter.shared.register(named: name, default: spec, action: action) { hotkeyTokens.append(token) }
        }
    }

    private func select(layout id: String) {
        Prefs.layout = id
        layoutNow()
    }

    private func cycleLayout() {
        let index = allLayouts.firstIndex { $0.id == layout.id } ?? 0
        select(layout: allLayouts[(index + 1) % allLayouts.count].id)
    }

    private func adjustRatio(_ delta: CGFloat) {
        let count = focusedWindowID().flatMap { slots[$0]?.count } ?? slots.values.first?.count ?? 3
        setRatio(ratio(count: count) + delta, count: count)
        layoutNow()
    }

    private func togglePaused() {
        paused.toggle()
        if !paused { tracker.scanAll() }
    }

    private func toggleFloat() {
        guard let id = focusedWindowID() else { return }
        if manuallyFloated.contains(id) {
            manuallyFloated.remove(id)
        } else if order.contains(id) {
            manuallyFloated.insert(id)
        }
        windowsChanged(settle: 0)
    }

    /// Tiled windows sharing the focused window's screen, in layout order.
    private func siblings(of id: CGWindowID?) -> [CGWindowID] {
        let area = id.flatMap { slots[$0]?.area } ?? slots.values.first?.area
        return slots.filter { $0.value.area == area }.sorted { $0.value.index < $1.value.index }.map(\.key)
    }

    private func focus(offset: Int) {
        let current = focusedWindowID()
        let list = siblings(of: current)
        guard !list.isEmpty else { return }
        guard let current, let i = list.firstIndex(of: current) else { raise(list[0]); return }
        raise(list[(i + offset + list.count) % list.count])
    }

    private func focusMain() {
        if let main = siblings(of: focusedWindowID()).first { raise(main) }
    }

    private func swap(offset: Int) {
        guard let current = focusedWindowID() else { return }
        let list = siblings(of: current)
        guard list.count > 1, let i = list.firstIndex(of: current) else { return }
        swapInOrder(current, list[(i + offset + list.count) % list.count])
        layoutNow()
    }

    private func swapMain() {
        guard let current = focusedWindowID() else { return }
        let list = siblings(of: current)
        guard list.count > 1 else { return }
        swapInOrder(current, current == list[0] ? list[1] : list[0])
        layoutNow()
    }

    private func swapInOrder(_ a: CGWindowID, _ b: CGWindowID) {
        guard let i = order.firstIndex(of: a), let j = order.firstIndex(of: b) else { return }
        order.swapAt(i, j)
    }

    private func focusedWindowID() -> CGWindowID? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return AXUIElementCreateApplication(app.processIdentifier).element(kAXFocusedWindowAttribute)?.windowID
    }

    private func raise(_ id: CGWindowID) {
        guard let window = tracker.windows[id] else { return }
        DebugLog.log("RAISE \(window.bundleID ?? "?") #\(id)")
        window.element.set(kAXMainAttribute, kCFBooleanTrue)
        AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: window.pid)?.activate()
    }
}
