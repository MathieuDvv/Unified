import AppKit

/// NSMenuItem that runs a closure. Keeps menu building declarative.
final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, checked: Bool = false, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}

extension NSMenuItem {
    /// Submenu of mutually exclusive choices.
    static func choices<T: Equatable>(_ title: String, options: [(String, T)], current: T,
                                      select: @escaping (T) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        for (label, value) in options {
            menu.addItem(ActionItem(label, checked: value == current) { select(value) })
        }
        item.submenu = menu
        return item
    }

    static func header(_ title: String) -> NSMenuItem {
        if #available(macOS 14.0, *) { return .sectionHeader(title: title) }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
