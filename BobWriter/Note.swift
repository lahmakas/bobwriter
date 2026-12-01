import Foundation

struct Note: Identifiable, Equatable {
    let id: UUID
    var text: String
    var modified: Date

    /// First `count` non-blank lines, trimmed. Stops scanning early so big notes stay cheap.
    func firstLines(_ count: Int) -> [String] {
        var lines: [String] = []
        text.enumerateLines { line, stop in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { lines.append(String(trimmed.prefix(200))) }
            if lines.count == count { stop = true }
        }
        return lines
    }

    var title: String { firstLines(1).first ?? "New Note" }

    /// A filesystem-safe name (without extension) derived from the title.
    var exportName: String {
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters)
        let cleaned = title.components(separatedBy: illegal).joined(separator: "-")
        let name = String(cleaned.prefix(60)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Note" : name
    }
}
