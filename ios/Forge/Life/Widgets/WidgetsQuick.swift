import SwiftUI

// Check-in, Quick add, Assistant, and the two kept from the first Home (Focus, Inbox).

// MARK: - Check-in

struct CheckinWidgetBody: View {
    let snapshot: CheckinSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.checkin.availableActions
    let send: (WidgetIntent) -> Void

    static let moodSymbols = ["cloud.rain", "cloud", "cloud.sun", "sun.min", "sun.max"]
    static let moodWords = ["Very low", "Low", "Okay", "Good", "Great"]
    static let energySymbols = ["battery.0percent", "battery.25percent", "battery.50percent", "battery.75percent", "battery.100percent"]
    static let energyWords = ["Drained", "Tired", "Steady", "Good", "Energized"]

    var body: some View {
        ForgeWidgetShell(kind: .checkin, title: snapshot.title, accent: accent, size: size) {
            if snapshot.isDone {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Label("Logged", systemImage: "checkmark.circle.fill").font(DS.Typo.bodyEmphasis).foregroundStyle(DS.Palette.positive)
                    Text(summary).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                }
            } else if size == .small {
                // One question at a time on the small widget: mood, then energy.
                if snapshot.mood == nil, actions.contains(.mood) {
                    scale("Mood", Self.moodSymbols, Self.moodWords, selected: nil, action: .mood)
                } else {
                    scale("Energy", Self.energySymbols, Self.energyWords, selected: snapshot.energy, action: .energy)
                }
            } else {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    if actions.contains(.mood) { scale("Mood", Self.moodSymbols, Self.moodWords, selected: snapshot.mood, action: .mood) }
                    if actions.contains(.energy) { scale("Energy", Self.energySymbols, Self.energyWords, selected: snapshot.energy, action: .energy) }
                }
            }
        }
    }

    private var summary: String {
        [snapshot.mood.map { "Mood " + Self.moodWords[max(0, min(4, $0 - 1))].lowercased() },
         snapshot.energy.map { "energy " + Self.energyWords[max(0, min(4, $0 - 1))].lowercased() }].compactMap { $0 }.joined(separator: ", ")
    }

    private func scale(_ title: String, _ symbols: [String], _ words: [String], selected: Int?, action: ForgeWidgetAction) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(title).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { n in
                    Button {
                        DS.Haptics.selection()
                        send(.action(action, value: Double(n)))
                    } label: {
                        Image(systemName: symbols[n - 1])
                            .font(DS.Typo.bodyEmphasis)
                            .foregroundStyle(selected == n ? accent : DS.Palette.secondary)
                            .frame(maxWidth: .infinity, minHeight: DS.Layout.minTouch)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(title) \(words[n - 1])")
                    .accessibilityAddTraits(selected == n ? .isSelected : [])
                }
            }
        }
    }
}

// MARK: - Quick add

struct QuickAddWidgetBody: View {
    let size: ForgeWidgetSize
    let accent: Color
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: .quickAdd, accent: accent, size: size) {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Button { DS.Haptics.tap(); send(.open) } label: {
                    HStack {
                        Text(size == .small ? "Add anything" : "Type or say anything")
                            .font(DS.Typo.body).foregroundStyle(DS.Palette.tertiary).dsLineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "mic").foregroundStyle(accent)
                    }
                    .padding(.horizontal, DS.Space.sm)
                    .frame(minHeight: DS.Layout.minTouch)
                    .background(DS.Palette.raised, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Quick add")
                .accessibilityHint("Type or say a task, reminder, expense or note")
                if size != .small {
                    Text("\"Remind me Friday 9am to call mom\", \"spent 12 on lunch\"")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                }
            }
        }
    }
}

// MARK: - Assistant

/// One suggestion from the existing `next_action` task (cached for a few hours so Home doesn't call
/// the assistant on every visit).
struct AssistantSuggestion: Codable, Equatable, Sendable {
    var title: String
    var why: String
    var itemId: UUID?
    var area: String?
    var minutes: Int?
    var fetchedAt: Date
}

struct AssistantWidgetBody: View {
    let suggestion: AssistantSuggestion?
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.assistant.availableActions
    var phase: WidgetPhase = .ready
    var retry: (() async -> Void)? = nil
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: .assistant, title: "Do this next", accent: accent, size: size, phase: phase, retry: retry) {
            if let s = suggestion {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(s.title).font(size == .small ? DS.Typo.bodyEmphasis : DS.Typo.number).dsLineLimit(size == .large ? 3 : 2)
                    Text(s.why).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(size == .large ? 5 : (size == .wide ? 2 : 3))
                    if size == .large, let m = s.minutes {
                        DSChip("\(m) min" + (s.area.map { " · " + $0 } ?? ""), symbol: "timer", color: accent)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Text("One suggestion from your calendar and tasks").font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary).dsLineLimit(3)
                    Button("Suggest") { DS.Haptics.tap(); send(.action(.askMore, target: "refresh")) }
                        .buttonStyle(DSButtonStyle(kind: .secondary, color: accent, size: .small, fullWidth: false))
                }
            }
        } actions: {
            if suggestion != nil {
                let compact = size == .small
                HStack(spacing: DS.Space.s) {
                    if actions.contains(.doIt) {
                        WidgetActionButton(title: "Do it", symbol: "checkmark", accent: accent, compact: compact, prominent: true) { send(.action(.doIt)) }
                    }
                    if actions.contains(.dismiss) {
                        WidgetActionButton(title: "Dismiss", symbol: "xmark", accent: accent, compact: compact) { send(.action(.dismiss)) }
                    }
                    if actions.contains(.askMore), !compact {
                        WidgetActionButton(title: "Ask more", symbol: "bubble.left", accent: accent) { send(.action(.askMore)) }
                    }
                }
            }
        }
    }
}

// MARK: - Focus and Inbox (from the first Home cards)

/// One number and one line, from the first Home's widget cards (`HomeWidget.card`).
struct HeroWidgetBody: View {
    let kind: ForgeWidgetKind
    let hero: Summaries.Hero
    let size: ForgeWidgetSize
    let accent: Color

    var body: some View {
        ForgeWidgetShell(kind: kind, accent: accent, size: size) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                DSNumber(value: hero.value, unit: size == .small ? nil : hero.label, size: .large)
                Text(size == .small ? (hero.secondary ?? hero.label) : (hero.secondary ?? ""))
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
            }
        }
    }
}

// MARK: - Previews

#Preview("Quick widgets light") {
    ScrollView {
        VStack(spacing: WidgetMetrics.spacing) {
            HStack(alignment: .top, spacing: WidgetMetrics.spacing) {
                CheckinWidgetBody(snapshot: .init(type: "morning", mood: nil, energy: nil), size: .small, accent: DSArea.health.color) { _ in }
                QuickAddWidgetBody(size: .small, accent: DS.Palette.accent) { _ in }
            }
            CheckinWidgetBody(snapshot: .init(type: "evening", mood: 4, energy: nil), size: .wide, accent: DSArea.health.color) { _ in }
            QuickAddWidgetBody(size: .wide, accent: DS.Palette.accent) { _ in }
            AssistantWidgetBody(suggestion: .init(title: "Reply to Dana about leaf cleanup", why: "Oldest lead, 52 hours waiting, and you're free until 2:30.",
                                                  itemId: nil, area: "Lawn Bros", minutes: 10, fetchedAt: Date()), size: .large, accent: DS.Palette.accent) { _ in }
        }
        .padding()
    }
    .dsScreen().preferredColorScheme(.light)
}

#Preview("Quick widgets dark") {
    ScrollView {
        VStack(spacing: WidgetMetrics.spacing) {
            HStack(alignment: .top, spacing: WidgetMetrics.spacing) {
                CheckinWidgetBody(snapshot: .init(type: "morning", mood: 4, energy: 3), size: .small, accent: DSArea.health.color) { _ in }
                AssistantWidgetBody(suggestion: nil, size: .small, accent: DS.Palette.accent) { _ in }
            }
            AssistantWidgetBody(suggestion: .init(title: "Stretch 10 min", why: "Habit not done yet and you have a 45 minute gap.",
                                                  itemId: nil, area: nil, minutes: nil, fetchedAt: Date()), size: .wide, accent: DS.Palette.accent) { _ in }
            HStack(alignment: .top, spacing: WidgetMetrics.spacing) {
                HeroWidgetBody(kind: .focus, hero: .init(value: "45m", label: "focus today", secondary: "Lawn Bros until 3 PM"), size: .small, accent: DS.Palette.accent)
                HeroWidgetBody(kind: .inbox, hero: .init(value: "3", label: "to file"), size: .small, accent: DSArea.tasks.color)
            }
        }
        .padding()
    }
    .dsScreen().preferredColorScheme(.dark)
}
