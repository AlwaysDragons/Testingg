import Foundation

/// "Where is my passport?": filters documents by title, category, where it is and notes (case and accents ignored). Pure.
enum DocumentSearch {
    static func filter(_ docs: [LifeDocument], query: String) -> [LifeDocument] {
        guard !GlobalSearch.words(query).isEmpty else { return docs }
        return docs.filter { d in
            GlobalSearch.matchesAll([d.title, d.category, d.locationNote, d.notes].compactMap { $0 }.joined(separator: " "), query: query)
        }
    }
}
