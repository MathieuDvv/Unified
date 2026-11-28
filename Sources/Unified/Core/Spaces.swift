import CoreGraphics
import Foundation

/// Which Space a window is on, from the window server (SkyLight). These
/// calls are private but stable for years, and every macOS window manager
/// uses them; there is no public API for Spaces. They are looked up at
/// runtime, so if one ever disappears the app degrades gracefully instead of
/// failing to launch.
///
/// Why it matters: moving a window that lives on another Space makes macOS
/// jump to that Space. During a Space swipe, windows of both Spaces are
/// reported "on screen", so on-screen alone is not enough to decide what to
/// move.
enum Spaces {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopySpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle = skyLight, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    private static let mainConnection = symbol("SLSMainConnectionID", as: MainConnection.self)
    private static let copyManagedDisplaySpaces = symbol("SLSCopyManagedDisplaySpaces", as: CopyManagedDisplaySpaces.self)
    private static let copySpacesForWindows = symbol("SLSCopySpacesForWindows", as: CopySpacesForWindows.self)

    static var isAvailable: Bool {
        mainConnection != nil && copyManagedDisplaySpaces != nil && copySpacesForWindows != nil
    }

    /// The Space currently shown on each display.
    static func currentSpaceIDs() -> Set<UInt64> {
        guard let mainConnection, let copyManagedDisplaySpaces,
              let displays = copyManagedDisplaySpaces(mainConnection())?.takeRetainedValue() as? [[String: Any]]
        else { return [] }
        var ids = Set<UInt64>()
        for display in displays {
            if let current = display["Current Space"] as? [String: Any],
               let id = (current["ManagedSpaceID"] ?? current["id64"]) as? NSNumber {
                ids.insert(id.uint64Value)
            }
        }
        return ids
    }

    /// Spaces a window belongs to (empty if unknown).
    static func spaceIDs(of window: CGWindowID) -> Set<UInt64> {
        guard let mainConnection, let copySpacesForWindows,
              let spaces = copySpacesForWindows(mainConnection(), 0x7, [NSNumber(value: window)] as CFArray)?
                .takeRetainedValue() as? [NSNumber]
        else { return [] }
        return Set(spaces.map(\.uint64Value))
    }

    /// Windows from `ids` that are on a Space shown right now. Falls back to
    /// returning `ids` unchanged if the window server can't tell us.
    static func onCurrentSpace(_ ids: [CGWindowID]) -> Set<CGWindowID> {
        let current = currentSpaceIDs()
        guard isAvailable, !current.isEmpty else { return Set(ids) }
        return Set(ids.filter { !spaceIDs(of: $0).isDisjoint(with: current) })
    }
}
