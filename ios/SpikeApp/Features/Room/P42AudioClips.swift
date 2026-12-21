import Foundation

/// Allowlisted synthetic demonstrations. No filesystem lookup by caller-supplied
/// path and no search of private recordings. Nil lets the caller explicitly label
/// a separately synthesized demonstration, or offer reading if no voice exists.
enum P42AudioClips {
    private static let listening: [String: String] = [
        "find the book": "find-book",
        "yes! that's the book": "yes-book",
        "that's a book": "thats-a-book",
        "that's a cup": "thats-a-cup",
        "that's a desk": "thats-a-desk",
        "put the book on the desk": "put-book",
        "the book is on the desk": "book-is-on-desk",
        "on the desk": "on-desk",
        // R2: distinct versioned voice only for whole-word cards. Sentence and
        // article phrases keep the original Sam voice.
        "cup": "word-cup-kristin-r2-v1",
        "book": "word-book-kristin-r2-v1",
        "desk": "word-desk-kristin-r2-v1",
    ]
    private static let p41Words: [String: RoomLine] = ["a book": .book, "a desk": .desk, "a cup": .cup]

    static func data(for text: String, bundle: Bundle = .main) -> Data? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "’", with: "'")
            .lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        if let existing = p41Words[key] { return existing.bytes(bundle: bundle) }
        guard let name = listening[key], let url = bundle.url(forResource: name, withExtension: "m4a",
                subdirectory: "Courses/p420-listening") else { return nil }
        return try? Data(contentsOf: url)
    }
}
