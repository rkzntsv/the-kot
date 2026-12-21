import Foundation

/// Optional trace of the decisions, for troubleshooting. Off by default because it records typed words.
/// Enable: `defaults write local.layoutswitcher debugLog -bool true`, then restart the app.
/// Output: ~/Library/Logs/TheKot.log (the previous 5 MB go to TheKot.old.log).
/// Lines starting with "⚑" mark likely mistakes: undone fixes, manual fixes, Backspace right after a fix.
/// Tests write to their own file via the THEKOT_LOG environment variable.
enum DebugLog {
    private static let customPath = ProcessInfo.processInfo.environment["THEKOT_LOG"]
    static let isEnabled = customPath != nil || UserDefaults.standard.bool(forKey: "debugLog")

    private static let maxSize = 5_000_000
    private static let url = customPath.map(URL.init(fileURLWithPath:))
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/TheKot.log")
    private static var handle: FileHandle? = isEnabled ? open() : nil
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    static func write(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        append("\(formatter.string(from: Date())) \(message())\n")
    }

    /// A likely mistake worth reviewing.
    static func flag(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        append("\(formatter.string(from: Date())) ⚑ \(message())\n")
    }

    private static func append(_ line: String) {
        guard let current = handle else { return }
        current.write(Data(line.utf8))
        if let size = try? current.offset(), size > maxSize {
            try? current.close()
            let old = url.deletingLastPathComponent().appendingPathComponent("TheKot.old.log")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: url, to: old)
            handle = open()
        }
    }

    private static func open() -> FileHandle? {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        return handle
    }
}
