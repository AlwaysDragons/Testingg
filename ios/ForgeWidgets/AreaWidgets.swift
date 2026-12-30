import AppIntents
import SwiftUI
import WidgetKit

// Home Screen widgets for Lawn Bros, Nutrition, YMCA pay and Gym. Money, customers and health numbers
// are marked privacySensitive, so they're redacted when the phone is locked (StandBy, Lock Screen).

// MARK: - Lawn Bros (leads or today's jobs)

enum LawnBrosFocus: String, AppEnum {
    case leads, jobs
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Show"
    static let caseDisplayRepresentations: [LawnBrosFocus: DisplayRepresentation] = [.leads: "Leads", .jobs: "Today's jobs"]
}

struct LawnBrosWidgetConfig: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Lawn Bros"
    static let description = IntentDescription("Show open leads or today's jobs.")
    @Parameter(title: "Show", default: .leads) var show: LawnBrosFocus
    init() {}
}

struct LawnBrosWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "ForgeLawnBros", intent: LawnBrosWidgetConfig.self, provider: Phase3IntentProvider<LawnBrosWidgetConfig>()) { entry in
            LawnBrosWidgetView(snapshot: entry.snapshot, now: entry.date, focus: entry.config.show)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: entry.config.show == .leads ? "forge://lawnbros/leads" : "forge://lawnbros"))
        }
        .configurationDisplayName("Lawn Bros")
        .description("Open leads or today's jobs. Tap one to open it.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct LawnBrosWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date
    var focus: LawnBrosFocus = .leads

    private var accent: Color { p3Accent(snapshot.areas.first { $0.name.caseInsensitiveCompare("Lawn Bros") == .orderedSame }?.accentHex ?? "#3FA56B") }

    var body: some View {
        if snapshot.isBlank3 {
            BlankState(title: "Lawn Bros", snapshot: snapshot)
        } else if focus == .jobs, snapshot.lawnBros != nil, snapshot.isDayStale(at: now) {
            // "Today's jobs" written on an earlier day are that day's jobs: don't show them as today's.
            VStack(alignment: .leading, spacing: 4) {
                WGlyphHeader(title: "Lawn Bros", symbol: "leaf.fill", tint: accent)
                Spacer(minLength: 0)
                Text("Open Forge to refresh").font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let lb = snapshot.lawnBros {
            let leadCount = lb.openLeads + lb.newQuotes
            let jobsLeft = lb.jobsToday.filter { !$0.done }.count
            VStack(alignment: .leading, spacing: 6) {
                WGlyphHeader(title: "Lawn Bros", symbol: "leaf.fill", tint: accent)
                if family == .systemSmall {
                    Spacer(minLength: 0)
                    Text(focus == .leads ? "\(leadCount)" : "\(jobsLeft)")
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                    Text(focus == .leads ? (leadCount == 1 ? "open lead" : "open leads") : WidgetPlural.word(jobsLeft, "job") + " left today")
                        .font(.caption).foregroundStyle(.secondary)
                } else if focus == .leads {
                    Text(leadCount == 0 ? "No open leads" : "\(leadCount) open \(leadCount == 1 ? "lead" : "leads")").font(.headline)
                    ForEach(lb.leads.prefix(family == .systemLarge ? 6 : 2)) { l in
                        Link(destination: WidgetDeepLinkURL.lead(l)) {
                            HStack {
                                Text(l.name).font(.subheadline).privacySensitive()
                                Text(l.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 0)
                                if l.isQuote { Image(systemName: "globe").font(.caption2).foregroundStyle(.secondary) }
                            }
                        }
                    }
                } else {
                    Text(lb.jobsToday.isEmpty ? "No jobs today" : "\(lb.jobsToday.count) \(lb.jobsToday.count == 1 ? "job" : "jobs") today").font(.headline)
                    ForEach(lb.jobsToday.prefix(family == .systemLarge ? 6 : 2)) { j in
                        Link(destination: WidgetDeepLinkURL.make("lawnbros", "job", j.id)) {
                            HStack {
                                Image(systemName: j.done ? "checkmark.circle.fill" : "circle").foregroundStyle(j.done ? accent : .secondary)
                                Text(j.time ?? "Any time").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                Text(j.customer).font(.subheadline).privacySensitive()
                                Text(j.service).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                if family == .systemSmall {
                    UpdatedLine(snapshot: snapshot, now: now)
                } else {
                    WStrip(text: focus == .leads ? (lb.newQuotes > 0 ? WidgetPlural.count(lb.newQuotes, "new website quote") : "Tap a lead to open it")
                                                 : WidgetPlural.word(jobsLeft, "job") + " left today",
                           snapshot: snapshot, now: now)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                WGlyphHeader(title: "Lawn Bros", symbol: "leaf.fill", tint: accent)
                Spacer(minLength: 0)
                Text("Sign in to Lawn Bros in Forge").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// forge:// URLs for widget rows (keys can hold spaces and "|", so they're escaped).
enum WidgetDeepLinkURL {
    static func make(_ host: String, _ path: String...) -> URL {
        let escaped = path.map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? $0 }
        return URL(string: "forge://\(host)" + escaped.map { "/" + $0 }.joined()) ?? URL(string: "forge://home")!
    }
    static func lead(_ l: WidgetSnapshot.LawnBrosGlance.Lead) -> URL { make("lawnbros", l.isQuote ? "quote" : "lead", l.id) }
}

// MARK: - Nutrition (water ring + add water)

struct NutritionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeNutrition", provider: Phase3Provider()) { entry in
            NutritionWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://nutrition"))
        }
        .configurationDisplayName("Water and nutrition")
        .description("Today's water with one-tap add, plus protein and calories.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

enum WaterText {
    static func amount(_ ml: Double, imperial: Bool) -> String {
        imperial ? "\(Int((ml / 29.5735).rounded())) fl oz" : "\(Int(ml.rounded())) ml"
    }
    /// One tap's amount: a glass (250 ml / 8 fl oz).
    static func glassMl(imperial: Bool) -> Int { imperial ? 237 : 250 }
    static func glassLabel(imperial: Bool) -> String { imperial ? "+8 fl oz" : "+250 ml" }
}

struct NutritionWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    private let water = Color(.sRGB, red: 0.31, green: 0.70, blue: 0.85, opacity: 1)

    var body: some View {
        if snapshot.isBlank3 {
            BlankState(title: "Water", snapshot: snapshot)
        } else {
            let n = snapshot.nutrition
            let imperial = n?.imperial ?? false
            let ml = snapshot.waterToday(at: now) ?? 0   // nil = no Nutrition area yet (or locked): the ring shows "–"
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    WGlyphHeader(title: "Water", symbol: "drop.fill", tint: water)
                    Spacer(minLength: 0)
                    ring(ml: ml, goal: n?.waterGoalMl)
                    Button(intent: AddWaterIntent(amountMl: WaterText.glassMl(imperial: imperial),
                                                  actionId: snapshot.dailyActionId("water", [String(Int(ml))], now: now))) {
                        Label(WaterText.glassLabel(imperial: imperial), systemImage: "plus").font(.caption.weight(.semibold))
                    }
                    .tint(water)
                }
                if family == .systemMedium {
                    VStack(alignment: .leading, spacing: 8) {
                        stat("Protein", n?.proteinG, n?.proteinGoalG, unit: "g", sameDay: n.map { Calendar.current.isDate($0.day, inSameDayAs: now) } ?? false)
                        stat("Calories", n?.calories, n?.caloriesGoal, unit: "kcal", sameDay: n.map { Calendar.current.isDate($0.day, inSameDayAs: now) } ?? false)
                        Spacer(minLength: 0)
                        UpdatedLine(snapshot: snapshot, now: now)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func ring(ml: Double, goal: Double?) -> some View {
        let imperial = snapshot.nutrition?.imperial ?? false
        HStack(spacing: 8) {
            if let goal, goal > 0 {
                Gauge(value: min(ml, goal), in: 0...goal) { EmptyView() }
                    .gaugeStyle(.accessoryCircularCapacity).tint(water).frame(width: 36, height: 36).privacySensitive()
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(snapshot.nutrition == nil ? "–" : WaterText.amount(ml, imperial: imperial))
                    .font(.system(.headline, design: .rounded)).monospacedDigit().privacySensitive().lineLimit(1).minimumScaleFactor(0.7)
                if let goal, goal > 0 { Text("of \(WaterText.amount(goal, imperial: imperial))").font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }

    private func stat(_ label: String, _ value: Double?, _ goal: Double?, unit: String, sameDay: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            let v = sameDay ? (value ?? 0) : 0
            Text(goal.map { "\(Int(v.rounded())) / \(Int($0.rounded())) \(unit)" } ?? "\(Int(v.rounded())) \(unit)")
                .font(.subheadline).monospacedDigit().privacySensitive()
        }
    }
}

// MARK: - YMCA pay (current shift + next paycheck)

struct PayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeYMCAPay", provider: Phase3Provider()) { entry in
            PayWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://pay"))
        }
        .configurationDisplayName("YMCA pay")
        .description("The shift you're on, pay earned so far, and your next paycheck.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct PayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        if snapshot.isBlank3 {
            BlankState(title: "YMCA pay", snapshot: snapshot)
        } else {
            HStack(alignment: .top, spacing: 16) {
                shiftBlock.frame(maxWidth: .infinity, alignment: .leading)
                if family == .systemMedium { paycheckBlock.frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }

    @ViewBuilder
    private var shiftBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            WGlyphHeader(title: "YMCA shift", symbol: "figure.pool.swim", tint: LAStyle.shiftTint)
            Spacer(minLength: 0)
            if let cs = snapshot.currentShift(at: now) {
                let s = cs.shift
                if cs.inProgress {
                    Text(money3(ShiftEarnings.earned(pay: s.pay, start: s.start, end: s.end, at: now)))
                        .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit().privacySensitive()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text("earned of \(money3(s.pay))").font(.caption).foregroundStyle(.secondary).privacySensitive().lineLimit(1)
                    ProgressView(timerInterval: s.start...s.end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .tint(LAStyle.shiftTint)
                    Text("\(s.jobName) · until \(s.end.formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text(s.jobName).font(.headline).lineLimit(1)
                    Text(startText(s)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text("\(money3(s.pay)) est.").font(.caption).foregroundStyle(.secondary).privacySensitive()
                }
            } else {
                Text(snapshot.shifts == nil ? "Allow Calendar in Forge → YMCA pay"
                     : snapshot.isStale(at: now) ? "Open Forge to refresh" : "No shift in the next day")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
        }
    }

    private func startText(_ s: WidgetSnapshot.ShiftWindow) -> String {
        let t = s.start.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDate(s.start, inSameDayAs: now) ? "Starts \(t)" : "Tomorrow \(t)"
    }

    @ViewBuilder
    private var paycheckBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            WGlyphHeader(title: "Next paycheck", symbol: "dollarsign", tint: WTint.money)
            Spacer(minLength: 0)
            if let p = snapshot.paycheck, p.date >= Calendar.current.startOfDay(for: now), !snapshot.isStale(at: now) {
                Text(money3(p.gross)).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit().privacySensitive()
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(Calendar.current.isDate(p.date, inSameDayAs: now) ? "today" : "on \(p.date.formatted(.dateTime.month(.abbreviated).day()))")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                // No paycheck at all means no Calendar access (or no YMCA pay set up), not old data.
                Text(snapshot.paycheck == nil ? "Set up YMCA pay in Forge" : "Open Forge to refresh")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            UpdatedLine(snapshot: snapshot, now: now)
        }
    }
}

// MARK: - Gym week (workouts this week)

struct GymWeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeGymWeek", provider: Phase3Provider()) { entry in
            GymWeekView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://gym"))
        }
        .configurationDisplayName("Gym week")
        .description("Workouts this week against your target, and today's plan.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct GymWeekView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        if snapshot.isBlank3 {
            BlankState(title: "Gym", snapshot: snapshot)
        } else if let w = snapshot.workoutsThisWeek(at: now) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    WGlyphHeader(title: "Gym", symbol: "dumbbell.fill", tint: WTint.gym)
                    Spacer(minLength: 0)
                    if let target = w.target, target > 0 {
                        Gauge(value: Double(min(w.done, target)), in: 0...Double(target)) {
                            EmptyView()
                        } currentValueLabel: { Text("\(w.done)").monospacedDigit() }
                            .gaugeStyle(.accessoryCircularCapacity).tint(WTint.gym)
                        Text("\(w.done) of \(target) this week").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("\(w.done)").font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                        Text("this week").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if family == .systemMedium, let g = snapshot.gymToday(at: now) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Today").font(.caption).foregroundStyle(.secondary)
                        Text(g.trainedToday ? "Done" : g.isTrainingDay ? (g.focus.map { "\($0) day" } ?? "Gym day") : "Rest day").font(.headline)
                        if let t = g.doneTitle { Text(t).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                        Spacer(minLength: 0)
                        UpdatedLine(snapshot: snapshot, now: now)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                WGlyphHeader(title: "Gym", symbol: "dumbbell.fill", tint: WTint.gym)
                Spacer(minLength: 0)
                Text(snapshot.gym == nil ? "Connect Hevy in Forge" : "Open Forge to refresh").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
