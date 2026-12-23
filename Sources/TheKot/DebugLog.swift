import Foundation

/// Optional trace of the decisions, for troubleshooting. Off by default because it records typed words.
/// The files are readable by the owner only.
/// Enable: `defaults write local.layoutswitcher debugLog -bool true`, then restart the app.
/// Output: ~/Library/Logs/TheKot.log (the previous 5 MB go to TheKot.old.log).
/// Lines starting with "⚑" mark likely mistakes: undone fixes, manual fixes, Backspace right after a fix.
/// They are also kept in TheKot.flags.log with the sentence around them, the word in question in brackets.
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

    /// A likely mistake worth reviewing. Besides the trace, it goes to TheKot.flags.log together with the text
    /// around it, written once the sentence ends: the trace is rotated within hours, the flags file keeps weeks.
    static func flag(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        let line = "\(formatter.string(from: Date())) ⚑ \(message())"
        append(line + "\n")
        pendingFlags.append(PendingFlag(line: line, wordIndex: recentWords.count))
    }

    // MARK: - Sentence context

    private struct PendingFlag {
        let line: String
        /// Index in `recentWords` of the word the flag is about (it is still being typed when flagged).
        let wordIndex: Int
    }

    /// Words as shown on screen, approximately: without the typo fixes and capitalization.
    private static var recentWords: [String] = []
    private static var pendingFlags: [PendingFlag] = []
    private static let wordsBefore = 30
    private static let wordsAfter = 10
    private static let flagsMaxSize = 2_000_000
    private static let flagsURL = url.deletingPathExtension().appendingPathExtension("flags.log")
    private static var flagsHandle: FileHandle? = isEnabled ? open(flagsURL) : nil

    /// A word has been typed and will not change any more.
    static func shownWord(_ word: String) {
        guard isEnabled, !word.isEmpty else { return }
        recentWords.append(word)
        if let first = pendingFlags.first, recentWords.count - first.wordIndex > wordsAfter { endSentence() }
        if let last = word.last, ".!?…".contains(last) { endSentence() }
        if pendingFlags.isEmpty, recentWords.count > wordsBefore { recentWords.removeFirst(recentWords.count - wordsBefore) }
    }

    /// The word before the last one turned out different on screen ("шт english" → "in english").
    static func replaceLastShownWord(with word: String) {
        guard isEnabled, !recentWords.isEmpty else { return }
        recentWords[recentWords.count - 1] = word
    }

    /// Enter, a click or an app switch: the text that follows has nothing to do with this one.
    static func endSentence() {
        guard isEnabled else { return }
        for flag in pendingFlags {
            let words = recentWords.enumerated().map { $0.offset == flag.wordIndex ? "[\($0.element)]" : $0.element }
            let shown = words[max(0, flag.wordIndex - wordsBefore)...].joined(separator: " ")
            let context = flag.wordIndex < recentWords.count ? shown : shown + " [?]"
            appendFlag("\(flag.line)\n    \(context)\n")
        }
        pendingFlags = []
        recentWords = []
    }

    private static func appendFlag(_ text: String) {
        guard let current = flagsHandle else { return }
        current.write(Data(text.utf8))
        if let size = try? current.offset(), size > flagsMaxSize {
            try? current.close()
            rotate(flagsURL)
            flagsHandle = open(flagsURL)
        }
    }

    private static func append(_ line: String) {
        guard let current = handle else { return }
        current.write(Data(line.utf8))
        if let size = try? current.offset(), size > maxSize {
            try? current.close()
            rotate(url)
            handle = open()
        }
    }

    /// The previous file goes to "<name>.old.log".
    private static func rotate(_ file: URL) {
        let name = file.lastPathComponent.replacingOccurrences(of: ".log", with: "")
        let old = file.deletingLastPathComponent().appendingPathComponent("\(name).old.log")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: file, to: old)
    }

    private static func open(_ url: URL = url) -> FileHandle? {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        return handle
    }
}
