import AppKit
import ApplicationServices
import Carbon
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let monitor = KeyboardMonitor()
    private let settings = Settings.shared
    private let hud = HUD()
    private let updater = Updater()
    private let appLayouts = AppLayouts()
    private var statusItem: NSStatusItem!
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        // Otherwise AppKit enables every item with an action and ignores isEnabled.
        menu.autoenablesItems = false
        statusItem.menu = menu

        monitor.onLayoutChanged = { [weak self] in
            DispatchQueue.main.async { self?.updateTitle() }
        }
        monitor.onToggleAutoSwitch = { [weak self] in self?.toggleAutoSwitch(announce: true) }
        monitor.onToggleSwitchWhileTyping = { [weak self] in self?.toggleSwitchWhileTyping(announce: true) }
        monitor.onToggleFixTypos = { [weak self] in self?.toggleFixTypos(announce: true) }
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateTitle() }
        }

        updater.onChange = { [weak self] in self?.updaterChanged() }
        appLayouts.onLayoutChanged = { [weak self] in self?.updateTitle() }
        appLayouts.start()

        updateTitle()
        startMonitor(prompt: true)
        updater.start()
    }

    /// "About" sits at the top of the menu. While a new version waits, it says so; the window then shows
    /// what changed and installs it. Updates are installed only from there.
    private func addUpdateItemsOnTop(to menu: NSMenu) {
        var title = "О программе"
        if case .available = updater.state { title += " — доступно обновление" }
        menu.addItem(item(title, #selector(showAbout)))
        menu.addItem(.separator())
    }

    private lazy var about = AboutWindow(updater: updater)

    @objc private func showAbout() {
        about.show()
    }

    private func updaterChanged() {
        updateTitle()
        about.updaterChanged()
    }

    private func startMonitor(prompt: Bool) {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        if AXIsProcessTrustedWithOptions(options), monitor.start() {
            permissionTimer?.invalidate()
            permissionTimer = nil
            updateTitle()
            return
        }
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.startMonitor(prompt: false) }
        }
    }

    /// Current layout in the menu bar, as letters ("EN") or a flag; dimmed while automatic switching is off.
    private func updateTitle() {
        guard let button = statusItem.button else { return }
        let dimmed = monitor.isRunning && !settings.autoSwitchEnabled
        let title = monitor.isRunning ? indicator(for: monitor.currentLanguage) : "⌨︎ !"
        let color: NSColor = dimmed ? .tertiaryLabelColor : .labelColor
        button.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.menuBarFont(ofSize: 0),
            .foregroundColor: color,
        ])
        // Text color does not apply to emoji, so a flag is dimmed as a whole.
        button.alphaValue = dimmed && settings.showFlags ? 0.4 : 1
        button.toolTip = settings.autoSwitchEnabled ? "Автопереключение включено" : "Автопереключение выключено"

        if case .available(let release) = updater.state {
            updateBadge.isHidden = false
            button.toolTip! += "\nДоступна версия \(release.version)"
        } else {
            updateBadge.isHidden = true
        }
        if updateBadge.superview !== button {
            button.addSubview(updateBadge)
            // Buttons are flipped (y grows down), so the top edge is y = 0 there.
            let top = button.isFlipped ? 1 : button.bounds.maxY - 7
            updateBadge.frame = NSRect(x: button.bounds.maxX - 7, y: top, width: 6, height: 6)
            updateBadge.autoresizingMask = button.isFlipped ? [.minXMargin, .maxYMargin] : [.minXMargin, .minYMargin]
        }
    }

    /// Orange dot in the top-right corner of the menu bar item while an update is waiting.
    private lazy var updateBadge: NSView = {
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        dot.layer?.cornerRadius = 3
        dot.isHidden = true
        return dot
    }()

    private func indicator(for language: String?) -> String {
        guard let language else { return "??" }
        if settings.showFlags, let flag = Self.flags[language] { return flag }
        return language.uppercased()
    }

    private static let flags = ["ru": "🇷🇺", "en": "🇺🇸"]

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        addUpdateItemsOnTop(to: menu)

        if !monitor.isRunning {
            menu.addItem(item("Нет доступа — открыть настройки…", #selector(openAccessibilitySettings)))
            menu.addItem(.separator())
        }

        let auto = item("Автопереключение раскладки", #selector(toggleAutoSwitchFromMenu), key: "a", modifiers: [.control, .option])
        auto.state = settings.autoSwitchEnabled ? .on : .off
        menu.addItem(auto)

        let whileTyping = item("Переключать во время набора", #selector(toggleSwitchWhileTypingFromMenu), key: "t", modifiers: [.control, .option])
        whileTyping.state = settings.switchWhileTyping ? .on : .off
        whileTyping.isEnabled = settings.autoSwitchEnabled
        menu.addItem(whileTyping)

        let typos = item("Узнавать слова с опечатками", #selector(toggleFixTyposFromMenu), key: "o", modifiers: [.control, .option])
        typos.state = settings.fixTypos ? .on : .off
        typos.isEnabled = settings.autoSwitchEnabled
        menu.addItem(typos)

        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier {
            let excluded = item("Не переключать в «\(app.localizedName ?? id)»", #selector(toggleExcludedApp(_:)))
            excluded.representedObject = id
            excluded.state = settings.isExcluded(id) ? .on : .off
            menu.addItem(excluded)
            menu.addItem(appLayoutItem(id: id, name: app.localizedName ?? id))
        }

        menu.addItem(.separator())
        menu.addItem(hintItem("Исправить слово или выделенный текст", shortcut: "⌥ Option"))

        // Shown only when there is something in them: empty lists with "(0)" look like a broken feature.
        if !settings.learnedWords.isEmpty {
            menu.addItem(wordListItem(
                "Выученные слова", words: settings.learnedWords,
                hint: "Слова, исправленные через Option. Нажми на слово, чтобы забыть его.",
                remove: #selector(forgetLearnedWord(_:)), removeAll: #selector(clearLearnedWords)
            ))
        }
        if !settings.exceptions.isEmpty {
            menu.addItem(wordListItem(
                "Исключения", words: settings.exceptions,
                hint: "Слова, автозамену которых ты отменил. Нажми на слово, чтобы снова исправлять его.",
                remove: #selector(removeException(_:)), removeAll: #selector(clearExceptions)
            ))
        }

        let indicatorMenu = NSMenu()
        for (title, flags) in [("Буквами: EN / RU", false), ("Флагами: 🇺🇸 / 🇷🇺", true)] {
            let option = item(title, #selector(setIndicatorStyle(_:)))
            option.representedObject = flags
            option.state = settings.showFlags == flags ? .on : .off
            indicatorMenu.addItem(option)
        }
        let indicatorItem = NSMenuItem(title: "Показывать раскладку", action: nil, keyEquivalent: "")
        indicatorItem.submenu = indicatorMenu
        menu.addItem(indicatorItem)

        let login = item("Запускать при входе в систему", #selector(toggleLaunchAtLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(item("Выйти", #selector(quit), key: "q"))
    }

    /// "Раскладка в «VS Code»": the last used one, or always English / Russian there.
    private func appLayoutItem(id: String, name: String) -> NSMenuItem {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let pinned = settings.pinnedLayout(for: id)
        let remember = item("Запоминать раскладку во всех программах", #selector(toggleRememberLayoutInApps))
        remember.state = settings.rememberLayoutInApps ? .on : .off
        let options: [(String, String?)] = [
            (settings.rememberLayoutInApps ? "Как в прошлый раз" : "Не менять", nil),
            ("Всегда английская", "en"),
            ("Всегда русская", "ru"),
        ]
        for (title, language) in options {
            let option = item(title, #selector(setAppLayout(_:)))
            option.representedObject = [id, language ?? ""]
            option.state = pinned == language ? .on : .off
            submenu.addItem(option)
        }
        submenu.addItem(.separator())
        submenu.addItem(remember)
        let parent = NSMenuItem(title: "Раскладка в «\(name)»", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    @objc private func setAppLayout(_ sender: NSMenuItem) {
        guard let values = sender.representedObject as? [String], values.count == 2 else { return }
        settings.setPinnedLayout(values[1].isEmpty ? nil : values[1], for: values[0])
    }

    @objc private func toggleRememberLayoutInApps() {
        settings.rememberLayoutInApps.toggle()
    }

    private func item(_ title: String, _ action: Selector, key: String = "", modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    /// Submenu with a word list: clicking a word removes it.
    private func wordListItem(_ title: String, words: Set<String>, hint: String, remove: Selector, removeAll: Selector) -> NSMenuItem {
        let parent = NSMenuItem(title: "\(title) (\(words.count))", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let note = NSMenuItem(title: hint, action: nil, keyEquivalent: "")
        note.isEnabled = false
        submenu.addItem(note)
        submenu.addItem(.separator())

        if words.isEmpty {
            let empty = NSMenuItem(title: "Пока пусто", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            submenu.addItem(empty)
        } else {
            for word in words.sorted() {
                let wordItem = item(word, remove)
                wordItem.representedObject = word
                submenu.addItem(wordItem)
            }
            submenu.addItem(.separator())
            submenu.addItem(item("Удалить все", removeAll))
        }
        parent.submenu = submenu
        return parent
    }

    /// Informational item with a shortcut at the right edge, where key equivalents like ⌘Q are drawn.
    /// A real key equivalent can't be a lone modifier, so the row is a custom view that stretches to the menu width.
    private func hintItem(_ title: String, shortcut: String) -> NSMenuItem {
        // Measured from the system menu: titles start 29 pt from the menu edge, key equivalents end 17 pt before it.
        let leading: CGFloat = 29, trailing: CGFloat = 17, gap: CGFloat = 40, height: CGFloat = 24
        let font = NSFont.menuFont(ofSize: 0)

        func label(_ text: String) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.font = font
            field.textColor = .disabledControlTextColor
            field.translatesAutoresizingMaskIntoConstraints = false
            return field
        }
        let titleLabel = label(title)
        let shortcutLabel = label(shortcut)

        let width = leading + titleLabel.intrinsicContentSize.width + gap + shortcutLabel.intrinsicContentSize.width + trailing
        let view = NSView(frame: NSRect(x: 0, y: 0, width: ceil(width), height: height))
        view.autoresizingMask = [.width]
        view.addSubview(titleLabel)
        view.addSubview(shortcutLabel)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: leading),
            titleLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            shortcutLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -trailing),
            shortcutLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            shortcutLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: gap),
        ])

        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.view = view
        item.isEnabled = false
        return item
    }

    @objc private func toggleAutoSwitchFromMenu() {
        toggleAutoSwitch(announce: false)
    }

    @objc private func toggleSwitchWhileTypingFromMenu() {
        toggleSwitchWhileTyping(announce: false)
    }

    private func toggleAutoSwitch(announce: Bool) {
        settings.autoSwitchEnabled.toggle()
        monitor.resetAll()
        updateTitle()
        guard announce else { return }
        if settings.autoSwitchEnabled {
            hud.show("Автопереключение включено", symbol: "keyboard.badge.ellipsis")
        } else {
            hud.show("Автопереключение выключено", symbol: "keyboard")
        }
    }

    private func toggleSwitchWhileTyping(announce: Bool) {
        settings.switchWhileTyping.toggle()
        monitor.resetAll()
        guard announce else { return }
        let state = settings.switchWhileTyping ? "включено" : "выключено"
        let note = settings.autoSwitchEnabled ? "" : "\n(автопереключение выключено)"
        hud.show("Во время набора: \(state)\(note)", symbol: settings.switchWhileTyping ? "text.cursor" : "space")
    }

    @objc private func setIndicatorStyle(_ sender: NSMenuItem) {
        guard let flags = sender.representedObject as? Bool else { return }
        settings.showFlags = flags
        updateTitle()
    }

    @objc private func toggleFixTyposFromMenu() {
        toggleFixTypos(announce: false)
    }

    private func toggleFixTypos(announce: Bool) {
        settings.fixTypos.toggle()
        guard announce else { return }
        let state = settings.fixTypos ? "включено" : "выключено"
        let note = settings.autoSwitchEnabled ? "" : "\n(автопереключение выключено)"
        hud.show("Слова с опечатками: \(state)\(note)", symbol: settings.fixTypos ? "text.badge.checkmark" : "text.badge.xmark")
    }

    @objc private func toggleExcludedApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        settings.setExcluded(id, !settings.isExcluded(id))
    }

    @objc private func clearExceptions() {
        settings.clearExceptions()
    }

    @objc private func clearLearnedWords() {
        settings.clearLearnedWords()
    }

    @objc private func forgetLearnedWord(_ sender: NSMenuItem) {
        guard let word = sender.representedObject as? String else { return }
        settings.forget(word)
    }

    @objc private func removeException(_ sender: NSMenuItem) {
        guard let word = sender.representedObject as? String else { return }
        settings.removeException(word)
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try registerLoginItem()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Не удалось включить запуск при входе"
            alert.informativeText = "Включите the kot вручную: Системные настройки → Основные → Объекты входа.\n\n\(error.localizedDescription)"
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    private func registerLoginItem() throws {
        do {
            try SMAppService.mainApp.register()
        } catch {
            // A registration left for another path of the app (an old name or folder) has the same bundle id and blocks
            // a new one with "Operation not permitted"; drop it and register again.
            try? SMAppService.mainApp.unregister()
            try SMAppService.mainApp.register()
        }
    }

    @objc private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
