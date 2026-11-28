import AppKit

enum BubbleStyle: String, CaseIterable {
    /// Blurred material, soft top sheen, hairline border.
    case classic
    /// Liquid Glass tinted with the system accent color.
    case tinted
    /// Solid fill, hairline border.
    case flat
    /// Clear Liquid Glass.
    case clear
    /// Regular Liquid Glass.
    case system

    var name: String { rawValue.capitalized }
    var isGlass: Bool { self == .tinted || self == .clear || self == .system }
}

/// The on-screen capsule. One reusable panel; while typing only the capsule
/// inside it is resized, so each key costs a short frame animation.
final class KeystrokeBubble {
    /// Called when the bubble fades out on its own after the idle delay.
    var onAutoHide: (() -> Void)?

    private var panel: NSPanel?
    /// What gets moved and resized: the glass view itself, or a shadow host
    /// around the classic/flat surface. Glass must not sit under a layer that
    /// casts a shadow, or it can't sample what is behind the window.
    private var container: NSView?
    private var surface: NSView?
    private var flatMask: CAShapeLayer?
    private var border: CAShapeLayer?
    private var sheen: CAGradientLayer?
    private let label = NSTextField(labelWithString: "")
    private var hideWork: DispatchWorkItem?
    private var isShown = false

    /// Room around the capsule inside the panel, for the shadow.
    private let margin: CGFloat = 24

    // MARK: - Public

    func show(_ text: String, hideAfter: TimeInterval) {
        let panel = self.panel ?? makePanel()
        label.stringValue = text
        let wasShown = isShown
        isShown = true
        let target = capsuleFrame(in: panel)

        if wasShown {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ctx.allowsImplicitAnimation = true
                setCapsule(target)
            }
        } else {
            placePanel(panel) // the Dock or screen may have changed since last time
            let target = capsuleFrame(in: panel)
            let shrink = target.height * 0.15
            setCapsule(target.insetBy(dx: shrink, dy: shrink))
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.35, 0.4, 1) // light overshoot
                ctx.allowsImplicitAnimation = true
                panel.animator().alphaValue = 1
                setCapsule(target)
            }
        }

        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.hide(animated: true)
            self?.onAutoHide?()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hideAfter, execute: work)
    }

    func hide(animated: Bool) {
        hideWork?.cancel()
        guard let panel, isShown else { return }
        isShown = false
        guard animated, let current = container?.frame else { panel.orderOut(nil); return }
        let shrink = current.height * 0.1
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            ctx.allowsImplicitAnimation = true
            panel.animator().alphaValue = 0
            setCapsule(current.insetBy(dx: shrink, dy: shrink))
        }, completionHandler: { [weak self] in
            if self?.isShown == false { panel.orderOut(nil) } // typing may have resumed
        })
    }

    /// Rebuilds the surface after a style, theme, size or position change.
    func restyle() {
        guard panel != nil else { return }
        buildSurface()
    }

    // MARK: - Geometry

    private var fontSize: CGFloat { CGFloat(Prefs.keystrokesFontSize) }
    private var padH: CGFloat { round(fontSize * 0.9) }
    private var padV: CGFloat { round(fontSize * 0.5) }

    /// The label's real drawing size, including NSTextField's internal inset
    /// (measuring the bare string clips the last character).
    private var textSize: CGSize {
        let size = label.cell?.cellSize ?? label.attributedStringValue.size()
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    private func capsuleFrame(in panel: NSPanel) -> CGRect {
        let textSize = self.textSize
        let height = textSize.height + padV * 2
        let width = min(max(textSize.width + padH * 2, height), panel.frame.width - margin * 2)
        let x: CGFloat
        switch Prefs.keystrokesPosition {
        case "left": x = margin
        case "right": x = panel.frame.width - margin - width
        default: x = (panel.frame.width - width) / 2
        }
        return CGRect(x: x, y: (panel.frame.height - height) / 2, width: width, height: height)
    }

    private func setCapsule(_ frame: CGRect) {
        guard let container, let surface else { return }
        container.frame = frame
        let bounds = CGRect(origin: .zero, size: frame.size)
        let radius = frame.height / 2
        let path = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)

        if #available(macOS 26.0, *), let glass = surface as? NSGlassEffectView {
            glass.cornerRadius = radius
        } else {
            surface.frame = bounds
            container.layer?.shadowPath = path
            flatMask?.path = path
            flatMask?.frame = bounds
            if let border {
                border.frame = bounds
                border.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius - 0.5,
                                     cornerHeight: radius - 0.5, transform: nil)
            }
            if let sheen {
                sheen.frame = bounds
                (sheen.mask as? CAShapeLayer)?.path = path
            }
            if let material = surface as? NSVisualEffectView { material.maskImage = Self.capsuleMask(height: frame.height) }
        }

        let size = textSize
        // Centered at its natural width; during the pop-in the capsule is
        // briefly smaller, and the text simply overflows into the padding.
        label.frame = CGRect(x: (frame.width - size.width) / 2, y: (frame.height - size.height) / 2,
                             width: size.width, height: size.height)
    }

    /// A strip along the bottom of the screen, vertically centered on the Dock
    /// bar ("at Dock level"). Middle sits just above the Dock so it never
    /// covers the icons; Left and Right sit beside it.
    private func placePanel(_ panel: NSPanel) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.frame
        let height = fontSize * 2.6 + margin * 2
        let width = frame.width - 32 + margin * 2 // 16 pt from the screen edges
        let dock = Self.dockFrame(on: screen)

        let centerY: CGFloat
        if let dock, Prefs.keystrokesPosition != "middle" {
            centerY = dock.midY
        } else if let dock {
            centerY = dock.maxY + 8 + fontSize * 1.3
        } else {
            centerY = max(frame.minY, screen.visibleFrame.minY) + 16 + fontSize * 1.3 // Dock hidden or on a side
        }
        panel.setFrame(CGRect(x: frame.minX + 16 - margin, y: centerY - height / 2, width: width, height: height),
                       display: false)
    }

    /// The Dock bar's rectangle in Cocoa coordinates, when it is at the
    /// bottom of `screen` and visible. Read from the Dock's accessibility tree.
    private static func dockFrame(on screen: NSScreen) -> CGRect? {
        guard screen.visibleFrame.minY - screen.frame.minY > 4,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return nil
        }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        let children: [AXUIElement] = app.value(kAXChildrenAttribute) ?? []
        guard let list = children.first(where: { ($0.value(kAXRoleAttribute) as String?) == kAXListRole }),
              let axFrame = list.frame else {
            // Fall back to the band the Dock reserves.
            return CGRect(x: screen.frame.minX, y: screen.frame.minY,
                          width: screen.frame.width, height: screen.visibleFrame.minY - screen.frame.minY)
        }
        return ScreenGeometry.flip(axFrame)
    }

    // MARK: - Building

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the capsule draws its own, shaped shadow
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.contentView = NSView()

        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        label.alignment = .center
        self.panel = panel
        buildSurface()
        return panel
    }

    private func buildSurface() {
        guard let panel, let root = panel.contentView else { return }
        let style = BubbleStyle(rawValue: Prefs.keystrokesStyle) ?? .classic
        let dark: Bool = switch Prefs.keystrokesTheme {
        case "dark": true
        case "light": false
        default: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        placePanel(panel)

        container?.removeFromSuperview()
        label.removeFromSuperview()
        border = nil
        sheen = nil
        flatMask = nil

        label.font = .systemFont(ofSize: fontSize, weight: .medium)
        label.textColor = style == .tinted ? .white : .labelColor

        if #available(macOS 26.0, *), style.isGlass {
            let glass = NSGlassEffectView()
            glass.style = style == .clear ? .clear : .regular
            if style == .tinted { glass.tintColor = NSColor.controlAccentColor.withAlphaComponent(0.7) }
            let content = NSView()
            content.addSubview(label)
            glass.contentView = content
            root.addSubview(glass)
            container = glass
            surface = glass
        } else {
            let host = NSView()
            host.wantsLayer = true
            host.layer?.shadowColor = NSColor.black.cgColor
            host.layer?.shadowOpacity = dark ? 0.35 : 0.16
            host.layer?.shadowRadius = 10
            host.layer?.shadowOffset = CGSize(width: 0, height: -3)

            let surface: NSView
            if style == .flat || style.isGlass { // glass styles fall back to a fill before macOS 26
                surface = NSView()
                surface.wantsLayer = true
                let fill: NSColor = style == .flat
                    ? (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.98, alpha: 1))
                    : NSColor.controlAccentColor.withAlphaComponent(0.9)
                surface.layer?.backgroundColor = fill.cgColor
                let mask = CAShapeLayer()
                surface.layer?.mask = mask
                flatMask = mask
            } else {
                let material = NSVisualEffectView()
                material.material = dark ? .hudWindow : .popover
                material.blendingMode = .behindWindow
                material.state = .active
                material.wantsLayer = true
                surface = material
                // Classic: gentle light-from-above sheen over the blur.
                let sheen = CAGradientLayer()
                sheen.colors = [NSColor.white.withAlphaComponent(dark ? 0.10 : 0.40).cgColor, NSColor.clear.cgColor]
                sheen.startPoint = CGPoint(x: 0.5, y: 1)
                sheen.endPoint = CGPoint(x: 0.5, y: 0.4)
                sheen.mask = CAShapeLayer()
                surface.layer?.addSublayer(sheen)
                self.sheen = sheen
            }
            let border = CAShapeLayer()
            border.fillColor = nil
            border.lineWidth = 1
            border.strokeColor = (dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.08)).cgColor
            surface.layer?.addSublayer(border)
            self.border = border
            surface.addSubview(label)
            host.addSubview(surface)
            root.addSubview(host)
            container = host
            self.surface = surface
        }
        if isShown { setCapsule(capsuleFrame(in: panel)) }
    }

    /// Stretchable capsule for clipping blur views (layer masks don't clip
    /// behind-window blur reliably).
    private static func capsuleMask(height: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: height, height: height), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: height / 2, yRadius: height / 2).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: height / 2, left: height / 2, bottom: height / 2, right: height / 2)
        image.resizingMode = .stretch
        return image
    }
}
