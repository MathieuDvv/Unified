import Foundation

/// Opt-in diagnostics, written to ~/Library/Logs/Unified.log.
/// Turn on with:  defaults write app.unified.Unified debug -bool true
/// (read at launch). Off by default and free when off.
enum DebugLog {
    static let isEnabled = UserDefaults.standard.bool(forKey: "debug")

    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Unified.log")
    private static let handle: FileHandle? = {
        guard isEnabled else { return nil }
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
        return handle
    }()
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func log(_ message: @autoclosure () -> String) {
        guard isEnabled, let handle else { return }
        let line = "\(formatter.string(from: Date())) \(message())\n"
        handle.write(Data(line.utf8))
    }
}
