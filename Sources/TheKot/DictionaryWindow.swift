import AppKit

/// "Dictionary" window: learned words and exceptions in one list each, with search, adding and removing.
/// Same look as the About window.
@MainActor
final class DictionaryWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private enum List: Int {
        case learned
        case exceptions
    }

    private let settings = Settings.shared
    private var window: NSWindow?
    private var tabs: NSSegmentedControl?
    private var hint: NSTextField?
    private var search: NSSearchField?
    private var table: NSTableView?
    private var empty: NSTextField?
    private var editButtons: NSSegmentedControl?
    private var removeAllButton: NSButton?
    private var list: List = .learned
    private var words: [String] = []

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        tabs = nil
        hint = nil
        search = nil
        table = nil
        empty = nil
        editButtons = nil
        removeAllButton = nil
    }

    /// Words are learned while typing in other apps: show the fresh list on coming back.
    func windowDidBecomeKey(_ notification: Notification) {
        reload()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 580),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        window.title = "Словарь"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 380, height: 420)
        window.delegate = self

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 72).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 72).isActive = true

        let name = NSTextField(labelWithString: "Словарь")
        name.font = .systemFont(ofSize: 22, weight: .semibold)

        let tabs = NSSegmentedControl(labels: ["Выученные", "Исключения"], trackingMode: .selectOne,
                                      target: self, action: #selector(switchList))
        tabs.selectedSegment = list.rawValue
        tabs.segmentDistribution = .fillEqually
        self.tabs = tabs

        let hint = NSTextField(wrappingLabelWithString: "")
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center
        hint.preferredMaxLayoutWidth = 380
        self.hint = hint

        let top = NSStackView(views: [icon, name, hint, tabs])
        top.orientation = .vertical
        top.alignment = .centerX
        top.spacing = 6
        top.setCustomSpacing(10, after: icon)
        top.setCustomSpacing(16, after: hint)

        let search = NSSearchField()
        search.placeholderString = "Поиск"
        search.delegate = self
        self.search = search

        let table = WordTable()
        table.onDelete = { [weak self] in self?.removeSelected() }
        table.headerView = nil
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.style = .plain
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("word"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        self.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let empty = NSTextField(labelWithString: "")
        empty.textColor = .tertiaryLabelColor
        empty.alignment = .center
        self.empty = empty

        let editButtons = NSSegmentedControl(images: [
            NSImage(systemSymbolName: "plus", accessibilityDescription: "Добавить")!,
            NSImage(systemSymbolName: "minus", accessibilityDescription: "Удалить")!,
        ], trackingMode: .momentary, target: self, action: #selector(editButtonPressed(_:)))
        editButtons.segmentStyle = .smallSquare
        self.editButtons = editButtons

        let removeAll = NSButton(title: "Удалить все", target: self, action: #selector(removeAll))
        removeAll.bezelStyle = .rounded
        self.removeAllButton = removeAll

        let content = NSView()
        for view in [top, search, scroll, empty, editButtons, removeAll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            tabs.widthAnchor.constraint(equalToConstant: 280),
            search.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 18),
            search.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            search.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            editButtons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
            editButtons.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            removeAll.centerYAnchor.constraint(equalTo: editButtons.centerYAnchor),
            removeAll.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            editButtons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        window.contentView = content
        window.center()
        return window
    }

    // MARK: - Data

    private var allWords: Set<String> {
        list == .learned ? settings.learnedWords : settings.exceptions
    }

    private func reload() {
        guard let table else { return }
        let query = search?.stringValue.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        let selected = Set(table.selectedRowIndexes.compactMap { $0 < words.count ? words[$0] : nil })
        words = allWords.filter { query.isEmpty || $0.contains(query) }.sorted()
        table.reloadData()
        table.selectRowIndexes(IndexSet(words.indices.filter { selected.contains(words[$0]) }), byExtendingSelection: false)

        tabs?.setLabel("Выученные (\(settings.learnedWords.count))", forSegment: List.learned.rawValue)
        tabs?.setLabel("Исключения (\(settings.exceptions.count))", forSegment: List.exceptions.rawValue)
        hint?.stringValue = list == .learned
            ? "Слова, которые вы исправили через Option."
            : "Слова, исправление которых вы отменили."
        empty?.stringValue = allWords.isEmpty ? "Пока пусто" : (words.isEmpty ? "Ничего не найдено" : "")
        empty?.isHidden = !words.isEmpty
        removeAllButton?.isEnabled = !allWords.isEmpty
        updateButtons()
    }

    private func updateButtons() {
        editButtons?.setEnabled(table?.selectedRowIndexes.isEmpty == false, forSegment: 1)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        words.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = id
            let label = NSTextField(labelWithString: "")
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        cell.textField?.stringValue = words[row]
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
    }

    func controlTextDidChange(_ obj: Notification) {
        reload()
    }

    // MARK: - Actions

    @objc private func switchList() {
        list = List(rawValue: tabs?.selectedSegment ?? 0) ?? .learned
        search?.stringValue = ""
        reload()
    }

    @objc private func editButtonPressed(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 { add() } else { removeSelected() }
    }

    private func add() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = list == .learned ? "Добавить слово в выученные" : "Добавить слово в исключения"
        alert.informativeText = list == .learned
            ? "Набранное в другой раскладке, оно будет исправляться само."
            : "Это слово не будет исправляться."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Слово"
        alert.accessoryView = field
        alert.addButton(withTitle: "Добавить")
        alert.addButton(withTitle: "Отменить")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { self?.addWord(field.stringValue) }
        }
    }

    private func addWord(_ text: String) {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard word.count >= 2, word.allSatisfy({ $0.isLetter || $0 == "-" }) else {
            NSSound.beep()
            return
        }
        if list == .learned { settings.learn(word) } else { settings.addException(word) }
        search?.stringValue = ""
        reload()
        if let row = words.firstIndex(of: word) {
            table?.selectRowIndexes([row], byExtendingSelection: false)
            table?.scrollRowToVisible(row)
        }
    }

    private func removeSelected() {
        guard let table, !table.selectedRowIndexes.isEmpty else { return }
        for row in table.selectedRowIndexes where row < words.count {
            if list == .learned { settings.forget(words[row]) } else { settings.removeException(words[row]) }
        }
        reload()
    }

    @objc private func removeAll() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = list == .learned ? "Удалить все выученные слова?" : "Удалить все исключения?"
        alert.informativeText = "Отменить это будет нельзя."
        alert.addButton(withTitle: "Удалить")
        alert.addButton(withTitle: "Отменить")
        alert.buttons[0].hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.list == .learned { self.settings.clearLearnedWords() } else { self.settings.clearExceptions() }
                self.reload()
            }
        }
    }
}

/// Backspace and Delete remove the selected words.
private final class WordTable: NSTableView {
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { onDelete?() } else { super.keyDown(with: event) }
    }
}
