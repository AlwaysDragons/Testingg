import Foundation

/// Spots likely junk (stray test entries like a to-do called "g", "test" or "asdf") so you can
/// review them. It only suggests: nothing is deleted unless you pick it and confirm.
enum JunkDetector {
    /// Throwaway words people type to try something out.
    static let words: Set<String> = ["test", "tests", "testing", "test item", "test task", "asdf", "asdfg", "asdfgh", "qwerty",
                                     "xxx", "zzz", "foo", "bar", "foobar", "tmp", "temp", "delete", "delete me", "untitled",
                                     "new item", "abc", "123", "1234", "12345", "lorem ipsum", "blah", "hjkl", "sdf", "dfg"]

    static func isJunk(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.count <= 2 { return true }                       // "g", "aa", "", "?"
        if words.contains(t) { return true }
        if let first = t.first, t.allSatisfy({ $0 == first }) { return true }   // "aaaa", "...."
        return false
    }

    /// Junk-looking items, oldest first. Done or not: a stray test item can be ticked off and still clutter history.
    static func items(_ items: [Item]) -> [Item] {
        items.filter { isJunk($0.title) }.sorted { $0.createdAt < $1.createdAt }
    }
}
