import AppKit

/// "About" window: what the app does, the installed version, a link to the project, updates (checked each time
/// the window opens; a found version is installed from here) and the change history of all versions, loaded
/// from GitHub Releases.
/// A regular window, so it can stay open while typing.
@MainActor
final class AboutWindow: NSObject, NSWindowDelegate {
    private let updater: Updater
    private var window: NSWindow?
    private var historyView: NSTextView?
    private var updateLabel: NSTextField?
    private var updateButton: NSButton?
    /// Result of the last check or failed install, shown in the update row.
    private var updateMessage: String?

    init(updater: Updater) {
        self.updater = updater
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        checkForUpdates()
        loadHistory()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        historyView = nil
        updateLabel = nil
        updateButton = nil
        updateMessage = nil
    }

    /// The updater found, started or finished something: refresh the row, and the history once a new version appears.
    func updaterChanged() {
        guard window != nil else { return }
        refreshUpdateRow()
        if case .available = updater.state { loadHistory() }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 580),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        window.title = "О программе"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 380, height: 420)
        window.delegate = self

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 72).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 72).isActive = true

        let name = NSTextField(labelWithString: Updater.appName)
        name.font = .systemFont(ofSize: 22, weight: .semibold)

        let version = NSTextField(labelWithString: "Версия \(Updater.currentVersion)")
        version.textColor = .secondaryLabelColor

        let summary = NSTextField(wrappingLabelWithString: "Следит за раскладкой, как кот за мышью,\nисправляет текст, набранный не на том языке.")
        summary.alignment = .center
        summary.preferredMaxLayoutWidth = 380

        var header: [NSView] = [icon, name, version, summary]
        if let url = updater.projectURL {
            let link = NSButton(title: url.host.map { $0 + url.path } ?? url.absoluteString,
                                target: self, action: #selector(openProject))
            link.isBordered = false
            link.contentTintColor = .linkColor
            link.refusesFirstResponder = true
            header.append(link)
        }

        if updater.isConfigured {
            let label = NSTextField(labelWithString: "")
            label.textColor = .secondaryLabelColor
            let button = NSButton(title: "Установить", target: self, action: #selector(install))
            button.bezelStyle = .rounded
            let row = NSStackView(views: [label, button])
            row.spacing = 10
            header.append(row)
            updateLabel = label
            updateButton = button
        }

        let historyTitle = NSTextField(labelWithString: "История изменений")
        historyTitle.font = .systemFont(ofSize: 13, weight: .semibold)

        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.textContainerInset = NSSize(width: 8, height: 8)
        historyView = text

        let top = NSStackView(views: header)
        top.orientation = .vertical
        top.alignment = .centerX
        top.spacing = 6
        top.setCustomSpacing(10, after: icon)
        top.setCustomSpacing(12, after: version)

        let content = NSView()
        for view in [top, historyTitle, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            historyTitle.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 18),
            historyTitle.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.topAnchor.constraint(equalTo: historyTitle.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        window.contentView = content
        window.center()
        return window
    }

    private func refreshUpdateRow() {
        guard let updateLabel, let updateButton else { return }
        updateLabel.font = .systemFont(ofSize: 13)
        updateLabel.textColor = .secondaryLabelColor
        // The button is only for installing a found version.
        updateButton.isHidden = true
        updateButton.keyEquivalent = ""
        switch updater.state {
        case .checking:
            updateLabel.stringValue = "Проверяю обновления…"
        case .installing:
            updateLabel.stringValue = "Устанавливаю… Приложение перезапустится."
        case .available(let release):
            updateLabel.stringValue = updateMessage ?? "Доступна версия \(release.version)"
            updateLabel.font = .systemFont(ofSize: 13, weight: .semibold)
            updateLabel.textColor = updateMessage == nil ? .systemOrange : .systemRed
            updateButton.isHidden = false
            updateButton.keyEquivalent = "\r"
        case .idle:
            updateLabel.stringValue = updateMessage ?? ""
        }
    }

    /// Every time the window opens: there is no separate button for it.
    private func checkForUpdates() {
        updateMessage = nil
        if case .idle = updater.state {
            Task {
                let message = await updater.check()
                if case .available = updater.state {} else { updateMessage = message }
                refreshUpdateRow()
            }
        }
        refreshUpdateRow()
    }

    @objc private func install() {
        guard case .available(let release) = updater.state else { return }
        updateMessage = nil
        Task {
            if let error = await updater.install(release) {
                updateMessage = error
                refreshUpdateRow()
            }
        }
        refreshUpdateRow()
    }

    @objc private func openProject() {
        if let url = updater.projectURL { NSWorkspace.shared.open(url) }
    }

    private func loadHistory() {
        guard let historyView else { return }
        if historyView.string.isEmpty { set("Загрузка…", in: historyView) }
        Task {
            guard let entries = await updater.history() else {
                if self.historyView?.string == "Загрузка…" {
                    set("Не удалось загрузить историю изменений. Проверьте подключение к интернету.", in: historyView)
                }
                return
            }
            self.historyView?.textStorage?.setAttributedString(Self.format(entries))
        }
    }

    private func set(_ message: String, in view: NSTextView) {
        view.textStorage?.setAttributedString(NSAttributedString(string: message, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
    }

    private static func format(_ entries: [Updater.HistoryEntry]) -> NSAttributedString {
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "ru_RU")
        dates.dateFormat = "d MMMM yyyy"
        let result = NSMutableAttributedString()
        for (index, entry) in entries.enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n")) }
            var title = "Версия \(entry.version)"
            if entry.version == Updater.currentVersion { title += " (установлена)" }
            if Updater.isVersion(entry.version, newerThan: Updater.currentVersion) { title += " (новая)" }
            result.append(NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor,
            ]))
            if let date = entry.date {
                result.append(NSAttributedString(string: "  ·  " + dates.string(from: date), attributes: [
                    .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
                ]))
            }
            result.append(NSAttributedString(string: "\n" + entry.notes + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor,
            ]))
        }
        return result
    }
}
