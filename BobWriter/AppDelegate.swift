import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = NoteStore()
    private var windowController: NotesWindowController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        windowController = NotesWindowController(store: store)
        windowController.showWindow(nil)
        NSApp.activate()
        Task {
            await store.load()
            windowController.notesDidLoad()
        }
    }

    // Closing the window quits, like Notepad.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillResignActive(_ notification: Notification) { store.saveNow() }

    func applicationWillTerminate(_ notification: Notification) { windowController.flush() }

    // MARK: Menu

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appMenu = submenu(in: main, title: "BobWriter")
        appMenu.addItem(withTitle: "About BobWriter", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide BobWriter", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit BobWriter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // These actions go to the first responder; NotesWindowController picks them up via the responder chain.
        let file = submenu(in: main, title: "File")
        file.addItem(withTitle: "New Note", action: #selector(NotesWindowController.newNote(_:)), keyEquivalent: "n")
        file.addItem(.separator())
        file.addItem(withTitle: "Import Text Files…", action: #selector(NotesWindowController.importNotes(_:)), keyEquivalent: "o")
        file.addItem(withTitle: "Export Note…", action: #selector(NotesWindowController.exportNote(_:)), keyEquivalent: "e")
        let exportAll = file.addItem(withTitle: "Export All Notes…", action: #selector(NotesWindowController.exportAllNotes(_:)), keyEquivalent: "e")
        exportAll.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(.separator())
        file.addItem(withTitle: "Delete Note", action: #selector(NotesWindowController.deleteNote(_:)), keyEquivalent: "")
        file.addItem(.separator())
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let edit = submenu(in: main, title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Search Notes", action: #selector(NotesWindowController.focusSearch(_:)), keyEquivalent: "f")

        let window = submenu(in: main, title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window

        return main
    }

    private func submenu(in menu: NSMenu, title: String) -> NSMenu {
        let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        item.submenu = sub
        return sub
    }
}
