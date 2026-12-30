import SwiftUI
import WidgetKit

// The Home Screen widgets' share of the Live Activity look (LiveActivityStyle.swift): a small accent
// glyph + name at the top left, the existing bold number / headline, and on medium and large sizes a
// separated bottom strip with a short status and a chevron (the widget deep links). Data unchanged.

/// One accent per widget kind, matching the Live Activities.
enum WTint {
    static let today = Color(.sRGB, red: 0.36, green: 0.55, blue: 1.0, opacity: 1)
    static let calendar = LAStyle.eventTint
    static let gym = Color(.sRGB, red: 0.95, green: 0.55, blue: 0.20, opacity: 1)
    static let money = Color(.sRGB, red: 0.20, green: 0.62, blue: 0.40, opacity: 1)
    static let habits = Color(.sRGB, red: 0.55, green: 0.45, blue: 0.95, opacity: 1)
    static let tasks = Color(.sRGB, red: 0.36, green: 0.55, blue: 1.0, opacity: 1)
    static let concerts = Color(.sRGB, red: 0.85, green: 0.35, blue: 0.55, opacity: 1)
}

/// Glyph on a small accent tile + the widget's name in the accent, with an optional trailing note.
struct WGlyphHeader: View {
    let title: String
    let symbol: String
    let tint: Color
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 17, height: 17)
                .background(tint, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .widgetAccentable()
                .accessibilityHidden(true)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
            if let trailing {
                Spacer(minLength: 4)
                Text(trailing).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The bottom strip: a hairline, then "Updated 2h ago" once the data is an hour old (else `text`) and a
/// chevron. Medium / large only; small widgets keep UpdatedLine.
struct WStrip: View {
    let text: String
    let snapshot: WidgetSnapshot
    let now: Date

    private var status: String {
        if !snapshot.isBlank3 && snapshot.isAging(at: now) {
            return "Updated \(snapshot.updated.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))"
        }
        return text
    }

    var body: some View {
        VStack(spacing: 5) {
            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5).accessibilityHidden(true)
            HStack(spacing: 4) {
                Text(status).font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }
}
