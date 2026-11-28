import AppKit
import CryptoKit

/// Forces white menu bar text while the black bar is on.
///
/// macOS picks the menu bar's text color from the *wallpaper* behind it and
/// ignores windows such as our black bar, so on a bright wallpaper the text
/// goes black-on-black. No API sets it directly. The reliable workaround
/// (also used by TopNotch): show a copy of the wallpaper whose menu bar strip
/// is painted black, and macOS switches the text to white.
///
/// - Copies live in ~/Library/Application Support/Unified/Wallpapers and are
///   cached per original + screen size, so switching back is instant.
/// - The original is remembered for each copy and put back when the feature,
///   the black bar or the module is turned off, or Unified quits.
/// - Wallpapers macOS draws itself (dynamic, aerial/video) can't be copied
///   and are left untouched.
final class MenuBarWallpaper {
    private let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Unified/Wallpapers")
    /// Copy file name -> original wallpaper path, so any copy can be undone.
    @Pref("corners.wallpaperOriginals") private var originals: [String: String] = [:]

    /// Makes sure the screen shows a black-strip copy of its wallpaper.
    func apply(on screen: NSScreen, barHeight: CGFloat) {
        let workspace = NSWorkspace.shared
        guard let current = workspace.desktopImageURL(for: screen) else { return }
        if isOurs(current) { return } // already applied (this Space)
        guard let copy = makeCopy(of: current, for: screen, barHeight: barHeight) else { return }
        do {
            try workspace.setDesktopImageURL(copy, for: screen, options: [
                .allowClipping: true,
                .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
            ])
            DebugLog.log("menu bar wallpaper applied for \(current.lastPathComponent)")
        } catch {
            NSLog("Unified: could not set wallpaper: %@", error.localizedDescription)
        }
    }

    /// Puts the original wallpaper back if the screen shows one of our copies.
    func restore(on screen: NSScreen) {
        let workspace = NSWorkspace.shared
        guard let current = workspace.desktopImageURL(for: screen), isOurs(current),
              let originalPath = originals[current.lastPathComponent],
              FileManager.default.fileExists(atPath: originalPath) else { return }
        try? workspace.setDesktopImageURL(URL(fileURLWithPath: originalPath), for: screen, options: [
            .allowClipping: true,
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
        ])
        DebugLog.log("menu bar wallpaper restored to \(originalPath)")
    }

    private func isOurs(_ url: URL) -> Bool {
        url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
    }

    /// Renders the wallpaper the way macOS shows it (aspect fill, centered)
    /// at the screen's pixel size, with the menu bar strip painted black.
    private func makeCopy(of original: URL, for screen: NSScreen, barHeight: CGFloat) -> URL? {
        let scale = screen.backingScaleFactor
        let width = Int(screen.frame.width * scale), height = Int(screen.frame.height * scale)
        let modified = (try? original.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = "\(original.path)|\(modified)|\(width)x\(height)|\(barHeight)"
        let digest = SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let file = folder.appendingPathComponent("menubar-\(digest).png")

        if !FileManager.default.fileExists(atPath: file.path) {
            guard let image = NSImage(contentsOf: original),
                  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
                return nil
            }
            let source = image.representations.first.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? image.size
            guard source.width > 0, source.height > 0 else { return nil }

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let fill = max(CGFloat(width) / source.width, CGFloat(height) / source.height)
            let drawn = CGSize(width: source.width * fill, height: source.height * fill)
            image.draw(in: CGRect(x: (CGFloat(width) - drawn.width) / 2, y: (CGFloat(height) - drawn.height) / 2,
                                  width: drawn.width, height: drawn.height))
            NSColor.black.setFill()
            CGRect(x: 0, y: CGFloat(height) - barHeight * scale, width: CGFloat(width), height: barHeight * scale).fill()
            NSGraphicsContext.restoreGraphicsState()

            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
                try png.write(to: file)
            } catch {
                NSLog("Unified: could not write wallpaper copy: %@", error.localizedDescription)
                return nil
            }
        }
        originals[file.lastPathComponent] = original.path
        pruneCache(keeping: file)
        return file
    }

    /// Keeps the folder small: the newest few copies stay (other Spaces may
    /// still show them), older ones go.
    private func pruneCache(keeping file: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentAccessDateKey]) else { return }
        let sorted = files.filter { $0 != file }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate) ?? .distantPast
            return a > b
        }
        for old in sorted.dropFirst(7) {
            try? fm.removeItem(at: old)
            originals.removeValue(forKey: old.lastPathComponent)
        }
    }
}
