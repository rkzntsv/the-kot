import Foundation

final class Settings {
    static let shared = Settings()

    private let defaults = UserDefaults.standard

    private enum Key {
        static let autoSwitch = "autoSwitchEnabled"
        static let switchWhileTyping = "switchWhileTyping"
        static let fixTypos = "fixTypos"
        static let showFlags = "showFlags"
        static let exceptions = "exceptions"
        static let learnedWords = "learnedWords"
        static let excludedApps = "excludedApps"
        static let defaultsVersion = "defaultsVersion"
        static let rememberLayoutInApps = "rememberLayoutInApps"
        static let lastAppLayouts = "lastAppLayouts"
        static let pinnedAppLayouts = "pinnedAppLayouts"
    }

    /// Terminals and code editors: typing there is mostly commands and identifiers, not prose.
    private static let defaultExcludedApps: Set<String> = [
        // Terminals
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "org.alacritty", "net.kovidgoyal.kitty", "com.github.wez.wezterm",
        // Code editors
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92", // Cursor
        "com.exafunction.windsurf", "com.apple.dt.Xcode", "dev.zed.Zed", "com.sublimetext.4", "com.sublimetext.3",
        "com.google.android.studio",
        // JetBrains IDEs
        "com.jetbrains.intellij", "com.jetbrains.intellij.ce", "com.jetbrains.WebStorm", "com.jetbrains.pycharm",
        "com.jetbrains.pycharm.ce", "com.jetbrains.goland", "com.jetbrains.rider", "com.jetbrains.PhpStorm",
        "com.jetbrains.CLion", "com.jetbrains.datagrip", "com.jetbrains.rubymine", "com.jetbrains.rustrover",
        "com.jetbrains.fleet",
    ]
    private static let currentDefaultsVersion = 2

    private(set) var exceptions: Set<String>
    /// Words the user fixed by hand with Option; treated as real words from then on ("деплой", "kubernetes").
    private(set) var learnedWords: Set<String>
    private(set) var excludedApps: Set<String>

    init() {
        defaults.register(defaults: [
            Key.autoSwitch: true,
            Key.switchWhileTyping: true,
            Key.fixTypos: true,
            Key.rememberLayoutInApps: true,
            Key.excludedApps: Array(Self.defaultExcludedApps),
        ])
        exceptions = Set(defaults.stringArray(forKey: Key.exceptions) ?? [])
        learnedWords = Set(defaults.stringArray(forKey: Key.learnedWords) ?? [])
        excludedApps = Set(defaults.stringArray(forKey: Key.excludedApps) ?? [])

        // Users who already changed the list still get newly added editors.
        if defaults.integer(forKey: Key.defaultsVersion) < Self.currentDefaultsVersion {
            excludedApps.formUnion(Self.defaultExcludedApps)
            save(excludedApps, Key.excludedApps)
            defaults.set(Self.currentDefaultsVersion, forKey: Key.defaultsVersion)
        }
    }

    var autoSwitchEnabled: Bool {
        get { defaults.bool(forKey: Key.autoSwitch) }
        set { defaults.set(newValue, forKey: Key.autoSwitch) }
    }

    /// Switch as soon as the beginning of a word gives it away, not only after the space.
    var switchWhileTyping: Bool {
        get { defaults.bool(forKey: Key.switchWhileTyping) }
        set { defaults.set(newValue, forKey: Key.switchWhileTyping) }
    }

    /// Recognize words with a typo: "ghbdnt" is "привнет", one letter away from "привет".
    var fixTypos: Bool {
        get { defaults.bool(forKey: Key.fixTypos) }
        set { defaults.set(newValue, forKey: Key.fixTypos) }
    }

    /// Show the layout in the menu bar as a flag instead of letters (RU).
    var showFlags: Bool {
        get { defaults.bool(forKey: Key.showFlags) }
        set { defaults.set(newValue, forKey: Key.showFlags) }
    }

    // MARK: Exceptions

    /// Words the user reverted with an Option tap; they are never converted automatically again.
    func addException(_ word: String) {
        exceptions.insert(word.lowercased())
        save(exceptions, Key.exceptions)
    }

    func isException(_ word: String) -> Bool {
        exceptions.contains(word.lowercased())
    }

    func isExceptionPrefix(_ prefix: String) -> Bool {
        let prefix = prefix.lowercased()
        return exceptions.contains { $0.hasPrefix(prefix) }
    }

    func clearExceptions() {
        exceptions = []
        save(exceptions, Key.exceptions)
    }

    func removeException(_ word: String) {
        guard exceptions.remove(word.lowercased()) != nil else { return }
        save(exceptions, Key.exceptions)
    }

    // MARK: Learned words

    func learn(_ word: String) {
        learnedWords.insert(word.lowercased())
        save(learnedWords, Key.learnedWords)
    }

    func forget(_ word: String) {
        guard learnedWords.remove(word.lowercased()) != nil else { return }
        save(learnedWords, Key.learnedWords)
    }

    func isLearned(_ word: String) -> Bool {
        learnedWords.contains(word.lowercased())
    }

    func isLearnedPrefix(_ prefix: String) -> Bool {
        let prefix = prefix.lowercased()
        return learnedWords.contains { $0.hasPrefix(prefix) }
    }

    func clearLearnedWords() {
        learnedWords = []
        save(learnedWords, Key.learnedWords)
    }

    // MARK: Layout per app

    /// Switching to an app brings back the layout last used in it.
    var rememberLayoutInApps: Bool {
        get { defaults.bool(forKey: Key.rememberLayoutInApps) }
        set { defaults.set(newValue, forKey: Key.rememberLayoutInApps) }
    }

    func lastLayout(for bundleID: String) -> String? {
        (defaults.dictionary(forKey: Key.lastAppLayouts) as? [String: String])?[bundleID]
    }

    func setLastLayout(_ language: String, for bundleID: String) {
        var layouts = defaults.dictionary(forKey: Key.lastAppLayouts) as? [String: String] ?? [:]
        guard layouts[bundleID] != language else { return }
        layouts[bundleID] = language
        defaults.set(layouts, forKey: Key.lastAppLayouts)
    }

    /// A layout chosen for the app in the menu ("en", "ru"): always used there, whatever was used last.
    func pinnedLayout(for bundleID: String) -> String? {
        (defaults.dictionary(forKey: Key.pinnedAppLayouts) as? [String: String])?[bundleID]
    }

    func setPinnedLayout(_ language: String?, for bundleID: String) {
        var layouts = defaults.dictionary(forKey: Key.pinnedAppLayouts) as? [String: String] ?? [:]
        layouts[bundleID] = language
        defaults.set(layouts, forKey: Key.pinnedAppLayouts)
    }

    // MARK: Excluded apps

    func isExcluded(_ bundleID: String) -> Bool {
        excludedApps.contains(bundleID)
    }

    func setExcluded(_ bundleID: String, _ excluded: Bool) {
        if excluded { excludedApps.insert(bundleID) } else { excludedApps.remove(bundleID) }
        save(excludedApps, Key.excludedApps)
    }

    private func save(_ set: Set<String>, _ key: String) {
        defaults.set(Array(set).sorted(), forKey: key)
    }
}
