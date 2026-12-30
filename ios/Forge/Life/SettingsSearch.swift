import Foundation

/// Settings search: every settings page with the words people use for it ("dark mode" → Appearance,
/// "packages" → Orders and packages). Pure; the view maps a destination to its page.
enum SettingsSearch {
    enum Destination: String, CaseIterable, Sendable {
        case cloud, areas, features, reminders, calendar, training, apiKeys, memory, connector, voice, siri, gmail, orders, liveActivities, appearance, junk, concerts
        case money, pay
    }

    struct Entry: Identifiable, Equatable, Sendable {
        let id: Destination
        let title: String
        let symbol: String
        let keywords: [String]
    }

    static let entries: [Entry] = [
        Entry(id: .cloud, title: "Cloud sync", symbol: "icloud", keywords: ["account", "sign in", "sign out", "supabase", "email", "login"]),
        Entry(id: .areas, title: "Areas", symbol: "square.grid.2x2", keywords: ["home", "widgets", "pin", "hide", "reorder", "cards"]),
        Entry(id: .features, title: "Features", symbol: "switch.2", keywords: ["turn on", "enable", "habits", "focus", "journal", "insights", "nudges"]),
        Entry(id: .reminders, title: "Reminders and notifications", symbol: "bell",
              keywords: ["alerts", "quiet hours", "briefing", "apple reminders", "notify", "push"]),
        Entry(id: .calendar, title: "Calendar", symbol: "calendar", keywords: ["events", "calendars", "schedule", "shifts"]),
        Entry(id: .training, title: "Hevy and Apple Health", symbol: "figure.strengthtraining.traditional",
              keywords: ["gym", "workouts", "health", "sleep", "hrv", "steps", "training days", "weekly goal"]),
        Entry(id: .apiKeys, title: "API keys", symbol: "key", keywords: ["claude", "anthropic", "hevy key", "usps"]),
        Entry(id: .memory, title: "Memory", symbol: "brain", keywords: ["assistant", "facts", "remember", "forget"]),
        Entry(id: .connector, title: "Use Forge in Claude", symbol: "link", keywords: ["mcp", "connector", "claude app"]),
        Entry(id: .voice, title: "Voice mode", symbol: "waveform", keywords: ["speak", "talk", "voice", "read aloud", "read replies"]),
        Entry(id: .siri, title: "Siri and Shortcuts", symbol: "mic", keywords: ["shortcuts", "action button", "voice"]),
        Entry(id: .gmail, title: "Gmail", symbol: "envelope", keywords: ["email", "mail", "google", "inbox", "scan", "receipts", "bills"]),
        Entry(id: .orders, title: "Orders and packages", symbol: "shippingbox",
              keywords: ["packages", "tracking", "usps", "delivery", "shipping", "amazon"]),
        Entry(id: .liveActivities, title: "Live Activities", symbol: "platter.filled.bottom.iphone",
              keywords: ["lock screen", "dynamic island", "shift", "packages", "route day", "next event", "next up", "job timer", "focus", "workout"]),
        Entry(id: .appearance, title: "Appearance", symbol: "paintbrush",
              keywords: ["dark mode", "light mode", "theme", "background", "accent", "color", "haptics", "vibration"]),
        Entry(id: .junk, title: "Review junk", symbol: "trash", keywords: ["test", "clean up", "delete", "leads"]),
        Entry(id: .money, title: "Money", symbol: "creditcard",
              keywords: ["budget", "expenses", "spending", "subscriptions", "savings", "goals", "currency", "finance"]),
        Entry(id: .pay, title: "YMCA pay", symbol: "dollarsign.circle",
              keywords: ["paycheck", "payday", "wage", "hourly rate", "job", "shifts", "take-home", "income", "work"]),
        Entry(id: .concerts, title: "Concerts", symbol: "music.mic", keywords: ["shows", "music", "claude duet", "tickets", "bands", "songs"]),
    ]

    /// Entries whose title or keywords contain every word typed, title matches first. Calendar only when it's on.
    static func matches(_ query: String, calendarOn: Bool = true) -> [Entry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let pool = entries.filter { calendarOn || $0.id != .calendar }
        let hits = pool.filter { e in
            let text = ([e.title] + e.keywords).joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        let inTitle = hits.filter { e in words.allSatisfy { e.title.lowercased().contains($0) } }
        return inTitle + hits.filter { !inTitle.contains($0) }
    }
}
