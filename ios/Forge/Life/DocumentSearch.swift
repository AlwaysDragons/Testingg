import Foundation

/// "Where is my passport?": filters documents by title, category, where it is and notes. Pure.
enum DocumentSearch {
    static func filter(_ docs: [LifeDocument], query: String) -> [LifeDocument] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return docs }
        return docs.filter { d in
            let text = [d.title, d.category, d.locationNote, d.notes].compactMap { $0 }.joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }
}
