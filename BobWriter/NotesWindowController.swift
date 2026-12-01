import AppKit
import UniformTypeIdentifiers

/// The one window: a searchable note list on the left, a plain-text editor on the right.
@MainActor
final class NotesWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource,
                                   NSTableViewDelegate, NSTextViewDelegate, NSMenuItemValidation,
                                   NSMenuDelegate {
    private let store: NoteStore
    /// The notes currently shown in the list (filtered by search).
    private var results: [Note] = []
    /// The note open in the editor. It can be hidden from the list by a search.
    private var currentID: UUID?
    /// Set while the list is changed by code, so selection callbacks don't treat it as a click.
    private var isSyncingSelection = false

    private let searchField = NSSearchField()
    private let addButton = NSButton()
    private let tableView = NoteTableView()
    private let editorScroll = NSTextView.scrollableTextView()
    private var textView: NSTextView { editorScroll.documentView as! NSTextView }

    init(store: NoteStore) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.minSize = NSSize(width: 480, height: 300)
        super.init(window: window)

        window.delegate = self
        window.contentView = makeContent()
        window.center()
        window.setFrameAutosaveName("MainWindow")
        configureEditor()
        show(nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Setup

    private func makeContent() -> NSView {
        searchField.placeholderString = "Search"
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(searchChanged(_:))

        addButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Note")
        addButton.isBordered = false
        addButton.toolTip = "New Note (⌘N)"
        addButton.target = self
        addButton.action = #selector(newNote(_:))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 44
        tableView.style = .sourceList
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.onDelete = { [weak self] in self?.deleteNote(nil) }
        tableView.onReturn = { [weak self] in
            guard let self, self.currentID != nil else { return }
            self.window?.makeFirstResponder(self.textView)
        }

        let tableScroll = NSScrollView()
        tableScroll.documentView = tableView
        tableScroll.hasVerticalScroller = true
        tableScroll.drawsBackground = false

        // Right-click menu, built fresh each time in menuNeedsUpdate. It is also set on the
        // scroll view so clicks in the empty area below the last note get it too.
        let contextMenu = NSMenu()
        contextMenu.delegate = self
        tableView.menu = contextMenu
        tableScroll.menu = contextMenu

        let sidebar = NSView()
        for view in [searchField, addButton, tableScroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview(view)
        }
        let initialWidth = sidebar.widthAnchor.constraint(equalToConstant: 250)
        initialWidth.priority = .defaultLow
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 8),
            searchField.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: addButton.leadingAnchor, constant: -6),
            addButton.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -8),
            addButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            tableScroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            tableScroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            tableScroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            tableScroll.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            sidebar.widthAnchor.constraint(greaterThanOrEqualToConstant: 180),
            initialWidth,
        ])

        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(sidebar)
        split.addArrangedSubview(editorScroll)
        // When the window resizes, the editor grows and the sidebar keeps its width.
        split.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 0)
        split.setHoldingPriority(NSLayoutConstraint.Priority(250), forSubviewAt: 1)
        split.autosaveName = "MainSplit"
        return split
    }

    private func configureEditor() {
        let tv = textView
        tv.delegate = self
        // Plain text, nothing clever: no rich text, no images, no smart replacements.
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.font = .systemFont(ofSize: 14)
        tv.textColor = .textColor
        tv.textContainerInset = NSSize(width: 10, height: 12)
    }

    // MARK: Lifecycle

    func notesDidLoad() {
        reloadList()
        if let first = results.first {
            show(first.id)
            reloadList()
            window?.makeFirstResponder(textView)
        } else {
            newNote(nil)
        }
    }

    /// Saves everything; call before quitting.
    func flush() {
        if let id = currentID { store.deleteIfBlank(id) }
        store.saveNow()
    }

    // MARK: Showing notes

    /// Opens a note in the editor (or clears it for nil).
    private func show(_ id: UUID?) {
        let previous = currentID
        currentID = id
        if let previous, previous != id { store.deleteIfBlank(previous) }
        store.saveNow()

        let note = id.flatMap(store.note)
        textView.string = note?.text ?? ""
        textView.isEditable = note != nil
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollToBeginningOfDocument(nil)
        window?.undoManager?.removeAllActions()
        updateTitle()
    }

    private func updateTitle() {
        window?.title = currentID.flatMap(store.note)?.title ?? "BobWriter"
    }

    /// Rebuilds the list from the store and selects the open note again.
    private func reloadList() {
        results = store.search(searchField.stringValue)
        isSyncingSelection = true
        tableView.reloadData()
        if let id = currentID, let row = results.firstIndex(where: { $0.id == id }) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
        isSyncingSelection = false
    }

    // MARK: Actions

    @objc func newNote(_ sender: Any?) {
        searchField.stringValue = ""
        show(store.create())
        reloadList()
        tableView.scrollRowToVisible(0)
        window?.makeFirstResponder(textView)
    }

    @objc func deleteNote(_ sender: Any?) {
        if let id = currentID { confirmDelete(id) }
    }

    @objc private func deleteClickedNote(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { confirmDelete(id) }
    }

    private func confirmDelete(_ id: UUID) {
        guard let window, let note = store.note(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete “\(note.title)”?"
        alert.informativeText = "This can’t be undone."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let row = self.results.firstIndex { $0.id == id } ?? 0
            self.store.delete(id)
            if id == self.currentID {
                // The open note was deleted: open its neighbour in the list.
                self.currentID = nil
                self.results = self.store.search(self.searchField.stringValue)
                self.show(self.results.isEmpty ? nil : self.results[min(row, self.results.count - 1)].id)
            }
            self.reloadList()
        }
    }

    @objc func importNotes(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            self.store.importFiles(panel.urls)
            self.searchField.stringValue = ""
            if let newest = self.store.notes.first { self.show(newest.id) }
            self.reloadList()
            self.tableView.scrollRowToVisible(0)
        }
    }

    @objc func exportNote(_ sender: Any?) {
        if let id = currentID { export(id) }
    }

    @objc private func exportClickedNote(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { export(id) }
    }

    private func export(_ id: UUID) {
        store.saveNow()
        guard let window, let note = store.note(id) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = note.exportName + ".txt"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(note.text.utf8).write(to: url, options: .atomic)
            } catch {
                window.presentError(error)
            }
        }
    }

    @objc func exportAllNotes(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Notes will be saved as .txt files in a new “BobWriter Notes” folder."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self, let parent = panel.url else { return }
            do {
                let folder = try self.store.exportAll(into: parent)
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            } catch {
                window.presentError(error)
            }
        }
    }

    @objc func focusSearch(_ sender: Any?) {
        window?.makeFirstResponder(searchField)
    }

    @objc private func searchChanged(_ sender: Any?) {
        reloadList()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(exportNote(_:)), #selector(deleteNote(_:)):
            return currentID != nil
        case #selector(exportAllNotes(_:)):
            return !store.notes.isEmpty
        default:
            return true
        }
    }

    // MARK: Right-click menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(menuItem("New Note", #selector(newNote(_:))))

        let row = tableView.clickedRow
        guard row >= 0, row < results.count else { return }
        let id = results[row].id
        menu.addItem(.separator())
        menu.addItem(menuItem("Export Note…", #selector(exportClickedNote(_:)), for: id))
        menu.addItem(menuItem("Delete Note", #selector(deleteClickedNote(_:)), for: id))
    }

    private func menuItem(_ title: String, _ action: Selector, for id: UUID? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = id
        return item
    }

    // MARK: Editor

    func textDidChange(_ notification: Notification) {
        guard let id = currentID else { return }
        store.update(id, text: textView.string)
        updateTitle()
        if searchField.stringValue.isEmpty, results.first?.id == id, let note = store.note(id) {
            // Common case: the note is already at the top, so only that row needs redrawing.
            results[0] = note
            tableView.reloadData(forRowIndexes: IndexSet(integer: 0), columnIndexes: IndexSet(integer: 0))
        } else {
            reloadList()
        }
    }

    // MARK: List

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: NoteCell.reuseID, owner: nil) as? NoteCell ?? NoteCell()
        cell.configure(with: results[row])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        let row = tableView.selectedRow
        guard row >= 0, results[row].id != currentID else { return }
        show(results[row].id)
        // Opening a note may have removed the previous blank one.
        reloadList()
    }
}

/// A table that reports Delete and Return key presses.
private final class NoteTableView: NSTableView {
    var onDelete: (() -> Void)?
    var onReturn: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: onDelete?()   // Backspace, forward Delete
        case 36, 76: onReturn?()    // Return, keypad Enter
        default: super.keyDown(with: event)
        }
    }
}

private final class NoteCell: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("NoteCell")

    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.reuseID

        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor
        for label in [title, detail] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let stack = NSStackView(views: [title, detail])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(with note: Note) {
        let lines = note.firstLines(2)
        title.stringValue = lines.first ?? "New Note"
        let date = Calendar.current.isDateInToday(note.modified)
            ? note.modified.formatted(date: .omitted, time: .shortened)
            : note.modified.formatted(date: .numeric, time: .omitted)
        detail.stringValue = "\(date)   \(lines.count > 1 ? lines[1] : "No additional text")"
    }
}
