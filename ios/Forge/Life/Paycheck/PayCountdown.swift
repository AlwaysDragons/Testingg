import Foundation

/// Round 8: how far off payday is and how much of the period's pay is already earned (pure, no pay rules).
enum PayCountdown {
    /// Whole calendar days from today to payday (0 = today, negative once it has passed).
    static func days(to payday: Date, now: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: payday)).day ?? 0
    }

    /// "Payday today", "Tomorrow", "In 3 days", "Paid" once it has passed.
    static func text(to payday: Date, now: Date, calendar: Calendar = .current) -> String {
        let d = days(to: payday, now: now, calendar: calendar)
        switch d {
        case ..<0: return "Paid"
        case 0: return "Payday today"
        case 1: return "Tomorrow"
        default: return "In \(d) days"
        }
    }

    /// Earned ÷ projected for the progress bar, nil when there's nothing projected (or bad numbers).
    static func earnedFraction(earned: Double, projected: Double) -> Double? {
        guard projected > 0, projected.isFinite, earned.isFinite else { return nil }
        return min(1, max(0, earned / projected))
    }
}
