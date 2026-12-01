import Foundation

/// Keeps every note in memory and mirrors each one to `<uuid>.txt` in Application Support.
/// Edits are written to disk after a short pause in typing, and immediately when the app
/// goes to the background or the editor closes.
@MainActor
final class NoteStore {
    /// Most recently modified first.
    private(set) var notes: [Note] = []

    private let directory: URL
    private var dirty: Set<UUID> = []
    private var saveTask: Task<Void, Never>?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("BobWriter/Notes", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: Loading

    /// Reads all notes off the main thread so the first frame isn't blocked.
    func load() async {
        let dir = directory
        let loaded = await Task.detached(priority: .userInitiated) { NoteStore.readAll(from: dir) }.value
        // Keep anything created while loading was in flight.
        let existing = Set(notes.map(\.id))
        notes = (notes + loaded.filter { !existing.contains($0.id) }).sorted { $0.modified > $1.modified }
    }

    nonisolated private static func readAll(from dir: URL) -> [Note] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles
        )) ?? []
        return urls.compactMap { url in
            guard url.pathExtension == "txt",
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let text = try? String(contentsOf: url, encoding: .utf8)
            else { return nil }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            return Note(id: id, text: text, modified: modified)
        }
    }

    // MARK: Queries

    func note(_ id: UUID) -> Note? {
        notes.first { $0.id == id }
    }

    func search(_ query: String) -> [Note] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return notes }
        return notes.filter { $0.text.localizedStandardContains(q) }
    }

    // MARK: Mutations

    @discardableResult
    func create(text: String = "") -> UUID {
        let note = Note(id: UUID(), text: text, modified: .now)
        notes.insert(note, at: 0)
        if !text.isEmpty { markDirty(note.id) }
        return note.id
    }

    func update(_ id: UUID, text: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }), notes[i].text != text else { return }
        var note = notes[i]
        note.text = text
        note.modified = .now
        if i == 0 {
            notes[0] = note
        } else {
            notes.remove(at: i)
            notes.insert(note, at: 0)
        }
        markDirty(id)
    }

    func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        dirty.remove(id)
        try? FileManager.default.removeItem(at: fileURL(for: id))
    }

    func deleteIfBlank(_ id: UUID) {
        guard let note = note(id) else { return }
        if note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { delete(id) }
    }

    /// Imports .txt files as new notes. Returns how many were imported.
    @discardableResult
    func importFiles(_ urls: [URL]) -> Int {
        var count = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // UTF-8 first; Latin-1 accepts any byte sequence, so it's a safe fallback.
            guard let text = (try? String(contentsOf: url, encoding: .utf8))
                    ?? (try? String(contentsOf: url, encoding: .isoLatin1))
            else { continue }
            create(text: text)
            count += 1
        }
        saveNow()
        return count
    }

    /// Writes every note into a new "BobWriter Notes" folder inside `parent`. Returns the folder.
    func exportAll(into parent: URL) throws -> URL {
        saveNow()
        let fm = FileManager.default
        var folder = parent.appendingPathComponent("BobWriter Notes", isDirectory: true)
        var n = 2
        while fm.fileExists(atPath: folder.path) {
            folder = parent.appendingPathComponent("BobWriter Notes \(n)", isDirectory: true)
            n += 1
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        var used = Set<String>()
        for note in notes {
            // Notes with the same title get " 2", " 3", ... appended.
            var name = note.exportName
            var i = 2
            while used.contains(name.lowercased()) {
                name = "\(note.exportName) \(i)"
                i += 1
            }
            used.insert(name.lowercased())
            try Data(note.text.utf8).write(to: folder.appendingPathComponent(name).appendingPathExtension("txt"))
        }
        return folder
    }

    // MARK: Persistence

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        for id in dirty {
            guard let note = note(id) else { continue }
            try? Data(note.text.utf8).write(to: fileURL(for: id), options: .atomic)
        }
        dirty.removeAll()
    }

    private func markDirty(_ id: UUID) {
        dirty.insert(id)
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    private func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("txt")
    }
}
