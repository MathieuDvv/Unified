import AppKit

/// Cosmetic overlay: black rounded screen corners and a black menu bar that
/// blends the notch away. Single screen by design (the built-in display, or
/// the main one when there is none).
///
/// Cost: five tiny layer-backed windows with solid fills. No drawing loop,
/// no timers; it only rebuilds when the screen configuration changes.
final class ScreenCornersModule: Module {
    let id = "corners"
    let title = "Screen Corners"
    let toggleHotkey: String? = "ctrl+alt+shift+b"

    private var windows: [NSWindow] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let wallpaper = MenuBarWallpaper()
    private var pendingWallpaperSync: DispatchWorkItem?

    func start() {
        rebuild()
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping () -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in handler() }))
        }
        on(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.rebuild() }
        // Each Space can have its own wallpaper; re-check after switching,
        // after wake, and when the wallpaper is changed.
        on(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in
            self?.scheduleWallpaperSync()
        }
        on(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { [weak self] in
            self?.scheduleWallpaperSync()
        }
        on(DistributedNotificationCenter.default(), Notification.Name("com.apple.desktop")) { [weak self] in
            self?.scheduleWallpaperSync()
        }
    }

    func stop() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers.removeAll()
        pendingWallpaperSync?.cancel()
        if let screen = targetScreen { wallpaper.restore(on: screen) }
        tearDown()
    }

    /// Black-strip wallpaper while the black bar and white text are both on,
    /// the original otherwise. Debounced: macOS reports a wallpaper change
    /// about a second late, and acting on the stale value would fight it.
    private func scheduleWallpaperSync(after delay: TimeInterval = 0.6) {
        pendingWallpaperSync?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let screen = self.targetScreen else { return }
            if Prefs.blackMenuBar && Prefs.whiteMenuBarText {
                self.wallpaper.apply(on: screen, barHeight: Self.menuBarHeight(of: screen))
            } else {
                self.wallpaper.restore(on: screen)
            }
        }
        pendingWallpaperSync = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func menuItems() -> [NSMenuItem] {
        [
            ActionItem("Black Menu Bar", checked: Prefs.blackMenuBar) { [weak self] in
                Prefs.blackMenuBar.toggle(); self?.rebuild()
            },
            ActionItem("White Menu Bar Text", checked: Prefs.whiteMenuBarText) { [weak self] in
                Prefs.whiteMenuBarText.toggle(); self?.scheduleWallpaperSync(after: 0)
            },
            ActionItem("Corners Below Menu Bar", checked: Prefs.cornersBelowMenuBar) { [weak self] in
                Prefs.cornersBelowMenuBar.toggle(); self?.rebuild()
            },
            .choices("Corner Radius", options: [6, 8, 10, 12, 16, 20, 24].map { ("\(Int($0)) pt", Double($0)) },
                     current: Prefs.cornerRadius) { [weak self] value in
                Prefs.cornerRadius = value; self?.rebuild()
            },
            ActionItem("Hide from Screenshots", checked: Prefs.hideCornersFromCapture) { [weak self] in
                Prefs.hideCornersFromCapture.toggle(); self?.rebuild()
            },
        ]
    }

    // MARK: - Overlay windows

    private var targetScreen: NSScreen? {
        // Prefer the notched built-in display.
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func rebuild() {
        DebugLog.log("CORNERS rebuild")
        tearDown()
        guard let screen = targetScreen else { return }
        let frame = screen.frame
        let menuBarHeight = Self.menuBarHeight(of: screen)
        let radius = CGFloat(Prefs.cornerRadius)

        if Prefs.blackMenuBar {
            // Just below the menu bar's own level: menu bar items stay on
            // top, while app windows and the desktop stay underneath.
            let bar = CGRect(x: frame.minX, y: frame.maxY - menuBarHeight, width: frame.width, height: menuBarHeight)
            windows.append(makeWindow(bar, level: CGWindowLevelForKey(.mainMenuWindow) - 1, view: SolidView()))
        }

        if radius > 0 {
            let top = Prefs.cornersBelowMenuBar ? frame.maxY - menuBarHeight : frame.maxY
            let level = CGWindowLevelForKey(.overlayWindow)
            for corner in Corner.allCases {
                let x = corner.isLeft ? frame.minX : frame.maxX - radius
                let y = corner.isTop ? top - radius : frame.minY
                let rect = CGRect(x: x, y: y, width: radius, height: radius)
                windows.append(makeWindow(rect, level: level, view: CornerView(corner: corner, radius: radius)))
            }
        }
        windows.forEach { $0.orderFrontRegardless() }
        scheduleWallpaperSync()
    }

    private func tearDown() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    private func makeWindow(_ rect: CGRect, level: CGWindowLevel, view: NSView) -> NSWindow {
        let window = OverlayWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: Int(level))
        // All desktops, never in Mission Control/Cmd-Tab. Not in
        // full-screen spaces (no fullScreenAuxiliary), where it would cover content.
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.sharingType = Prefs.hideCornersFromCapture ? .none : .readOnly
        window.animationBehavior = .none
        window.contentView = view
        window.setFrame(rect, display: false)
        return window
    }

    private static func menuBarHeight(of screen: NSScreen) -> CGFloat {
        let fromVisible = screen.frame.maxY - screen.visibleFrame.maxY
        if fromVisible > 0 { return fromVisible }
        // Menu bar set to auto-hide: fall back to the notch height or the bar thickness.
        return max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
    }
}

enum Corner: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    var isTop: Bool { self == .topLeft || self == .topRight }
}

/// Borderless window AppKit won't push out of the menu bar area.
private final class OverlayWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Exact #000000 (all channels zero, opaque), rather than AppKit's
/// grey-scale black, so no color conversion can lift it above zero.
private let pureBlack = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

/// Plain black layer; no backing bitmap needed.
private final class SolidView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = pureBlack
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// Black square with a quarter circle cut out toward the screen center.
private final class CornerView: NSView {
    init(corner: Corner, radius: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: radius, height: radius))
        wantsLayer = true
        let shape = CAShapeLayer()
        let path = CGMutablePath()
        path.addRect(bounds)
        let center = CGPoint(x: corner.isLeft ? radius : 0, y: corner.isTop ? 0 : radius)
        path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        shape.path = path
        shape.fillRule = .evenOdd
        shape.fillColor = pureBlack
        shape.frame = bounds
        layer?.addSublayer(shape)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
