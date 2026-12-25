import SwiftUI

/// The briefing's detail ("- Calendar: Learn and Play 8-11 AM") as tidy rows: an icon, a bold label and the text.
struct BriefingDetailRow: Equatable, Identifiable {
    var id: Int
    var symbol: String
    var label: String?
    var text: String

    /// Pure parsing: one row per non-empty line, list markers removed, "Label: text" split when the label is short.
    static func parse(_ detail: String?, max: Int = 4) -> [BriefingDetailRow] {
        guard let detail else { return [] }
        let lines = detail.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { l -> String in
                var l = l
                while let f = l.first, "-•*–".contains(f) { l = String(l.dropFirst()).trimmingCharacters(in: .whitespaces) }
                return l
            }
            .filter { !$0.isEmpty }
        return lines.prefix(max).enumerated().map { i, line in
            var label: String?
            var text = line
            if let colon = line.firstIndex(of: ":") {
                let head = line[..<colon].trimmingCharacters(in: .whitespaces)
                let tail = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                // "8:00" is a time, not a label: labels are short words and the colon isn't followed by a digit.
                if !head.isEmpty, head.count <= 22, !tail.isEmpty, !(tail.first?.isNumber ?? false), !(head.last?.isNumber ?? false) {
                    label = head; text = tail
                }
            }
            if let t = text.last, t == "." { text.removeLast() }
            return BriefingDetailRow(id: i, symbol: symbol(for: (label ?? line).lowercased()), label: label, text: text)
        }
    }

    static func symbol(for s: String) -> String {
        if s.contains("calendar") || s.contains("event") || s.contains("schedule") { return "calendar" }
        if s.contains("overdue") || s.contains("behind") || s.contains("late") { return "exclamationmark.circle" }
        if s.contains("gym") || s.contains("workout") || s.contains("lift") || s.contains("training") { return "dumbbell" }
        if s.contains("reminder") { return "bell" }
        if s.contains("pay") || s.contains("money") || s.contains("$") { return "dollarsign.circle" }
        if s.contains("friend") || s.contains("birthday") || s.contains("catch") { return "person" }
        if s.contains("lawn") || s.contains("lead") || s.contains("quote") || s.contains("job") { return "leaf" }
        if s.contains("yesterday") || s.contains("done") || s.contains("win") || s.contains("streak") { return "checkmark.circle" }
        return "circle.fill"
    }
}

struct BriefingDetailList: View {
    let rows: [BriefingDetailRow]
    var accent: Color = DS.Palette.accent

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                    Image(systemName: row.symbol)
                        .font(row.symbol == "circle.fill" ? .system(size: 6) : DS.Typo.caption)
                        .foregroundStyle(row.symbol == "exclamationmark.circle" ? DS.Palette.warning : accent)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    (row.label.map { Text($0).font(DS.Typo.caption.weight(.semibold)).foregroundColor(DS.Palette.primary) + Text("  ") } ?? Text(""))
                        + Text(row.text).font(DS.Typo.caption).foregroundColor(DS.Palette.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, DS.Space.xxs)
    }
}

#Preview("Light") {
    BriefingDetailList(rows: BriefingDetailRow.parse("- Calendar: Learn and Play 8:00-11:00; free after.\n- Overdue: pressure washing push, Poo Crew offer text.\n- Nothing logged yesterday."))
        .padding().dsScreen().preferredColorScheme(.light)
}

#Preview("Dark") {
    BriefingDetailList(rows: BriefingDetailRow.parse("- Gym: legs, 36 days since\n- Reminders: 7 overdue"))
        .padding().dsScreen().preferredColorScheme(.dark)
}
