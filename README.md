# bobwriter
Just a simple notes app without any formatting and other shenanigans. (mac notes apps are making me cry)

## Features
- Plain text only. No formatting, no Markdown, no images, no smart quotes.
- A flat list of notes, newest first. The first line is the title.
- Saves automatically as you type, and when you switch away or quit.
- Search filters notes as you type (⌘F).
- Works offline with no account. Notes stay on this Mac.
- Import `.txt` files (⌘O). Export the current note (⌘E) or all notes as a folder (⇧⌘E).

## Build
Needs only the Xcode Command Line Tools (`xcode-select --install`). Full Xcode isn't required. macOS 14+.

    ./build.sh             # builds build/BobWriter.app
    ./build.sh --install   # also copies it to /Applications

## Where notes live
`~/Library/Containers/com.lahmakas.BobWriter/Data/Library/Application Support/BobWriter/Notes/`
Each note is a `<uuid>.txt` file.

## Layout
- `BobWriter/main.swift`: starts the app.
- `BobWriter/AppDelegate.swift`: app lifecycle and the menu bar.
- `BobWriter/NotesWindowController.swift`: the window, note list, search and editor.
- `BobWriter/NoteStore.swift`: loads, saves, searches, imports and exports notes.
- `BobWriter/Note.swift`: the note model.
