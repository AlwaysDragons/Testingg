import SwiftUI

// Gym, Nutrition, Habits and People widgets. Pure views over snapshots; `WidgetHost` wires data and intents.

// MARK: - Gym

struct GymWidgetBody: View {
    let snapshot: GymSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.gym.availableActions
    /// "next" leads with the next workout, "week" with this week's count.
    var metric: String? = nil
    var now = Date()
    let send: (WidgetIntent) -> Void

    private var title: String { snapshot.trainedToday ? "Trained today" : "\(snapshot.focus.display) day" }
    private var weekText: String { "\(snapshot.thisWeek)" + (snapshot.target.map { "/\($0)" } ?? "") }

    var body: some View {
        ForgeWidgetShell(kind: .gym, accent: accent, size: size, urgency: snapshot.urgency,
                         urgencyText: snapshot.urgencyText) {
            switch size {
            case .small: small
            case .wide: wide
            case .large: large
            }
        } actions: {
            actionRow
        }
    }

    @ViewBuilder private var small: some View {
        if metric == "week" {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                DSNumber(value: weekText, unit: "this week", size: .large, color: accent)
                Text(title).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(title).font(DS.Typo.number).dsLineLimit(1)
                Text(snapshot.reason).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                Text(weekText + " this week").font(DS.Typo.caption.weight(.semibold)).foregroundStyle(accent)
            }
        }
    }

    private var wide: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(title).font(DS.Typo.number).dsLineLimit(1)
                    Text(snapshot.reason).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                }
                Spacer(minLength: DS.Space.s)
                DSNumber(value: weekText, unit: "wk", size: .medium, color: accent)
            }
            DSWeekDots(days: DSWeekDots.week(done: snapshot.weekDone, today: snapshot.todayIndex), color: accent)
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            wide
            HStack(spacing: DS.Space.m) {
                ForEach(GymSnapshot.splits, id: \.self) { c in
                    let d = snapshot.daysSince[c] ?? nil
                    WidgetStat(value: d.map { "\($0)" } ?? "Never", unit: d == nil ? nil : "d", label: "since " + c.display.lowercased(),
                               color: (d ?? 99) >= 7 ? DS.Palette.warning : DS.Palette.primary)
                }
            }
            if let last = snapshot.lastTitle, let date = snapshot.lastDate {
                WidgetRowText(title: "Last: " + last, detail: Summaries.relative(date, now: now).capitalizedFirst)
            }
        }
    }

    @ViewBuilder private var actionRow: some View {
        let compact = size == .small
        HStack(spacing: DS.Space.s) {
            if actions.contains(.startWorkout), !snapshot.trainedToday {
                WidgetActionButton(title: "Start", symbol: ForgeWidgetAction.startWorkout.symbol, accent: accent, compact: compact, prominent: true) {
                    send(.action(.startWorkout))
                }
            }
            if actions.contains(.swapDay), !compact {
                WidgetActionButton(title: "Swap", symbol: ForgeWidgetAction.swapDay.symbol, accent: accent) { send(.action(.swapDay)) }
            }
            if actions.contains(.askCoach), size == .large {
                WidgetActionButton(title: "Ask coach", symbol: ForgeWidgetAction.askCoach.symbol, accent: accent) { send(.action(.askCoach)) }
            }
        }
    }
}

// MARK: - Nutrition

struct NutritionWidgetBody: View {
    let snapshot: NutritionSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.nutrition.availableActions
    var metric: String? = nil
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: .nutrition, accent: accent, size: size) {
            switch size {
            case .small: small
            case .wide: wide
            case .large: large
            }
        } actions: {
            actionRow
        }
    }

    private func ring(_ t: Nutrition.Target, side: CGFloat) -> some View {
        let p = NutritionGoals.progress(today: t.today, goal: t.goal)
        let text = snapshot.text(t)
        return VStack(spacing: DS.Space.xs) {
            DSRing(progress: p.fraction, color: p.isMet ? DS.Palette.positive : accent, size: side,
                   accessibilityText: "\(t.label) \(text.value) of \(text.goal)") {
                if p.isMet {
                    Image(systemName: "checkmark").font(DS.Typo.caption.weight(.bold)).foregroundStyle(DS.Palette.positive)
                } else {
                    Text(text.value).font(DS.Typo.micro).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).padding(DS.Space.xs)
                }
            }
            Text(t.label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var small: some View {
        if let t = snapshot.lead(metric) {
            let text = snapshot.text(t)
            HStack(spacing: DS.Space.sm) {
                DSRing(progress: NutritionGoals.progress(today: t.today, goal: t.goal).fraction, color: accent, size: 44)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    DSNumber(value: text.value, unit: text.unit, size: .medium)
                    Text("of " + text.goal).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                }
            }
        }
    }

    private var rings: some View {
        HStack(alignment: .top) { ForEach(snapshot.targets) { ring($0, side: size == .large ? 56 : 48) } }
    }

    private var wide: some View { rings }

    private var large: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            rings
            if actions.contains(.repeatMeal) {
                ForEach(snapshot.meals.prefix(3)) { meal in
                    HStack(spacing: DS.Space.s) {
                        WidgetRowText(title: meal.note, detail: meal.detail)
                        Button("Repeat") { DS.Haptics.tap(); send(.action(.repeatMeal, target: meal.id.uuidString)) }
                            .buttonStyle(DSButtonStyle(kind: .quiet, color: accent, size: .small, fullWidth: false))
                            .accessibilityLabel("Repeat \(meal.note)")
                    }
                }
            }
        }
    }

    @ViewBuilder private var actionRow: some View {
        HStack(spacing: DS.Space.s) {
            if actions.contains(.water) {
                let amounts = WaterAmount.quickAmounts(imperial: snapshot.imperial)
                ForEach(size == .small ? Array(amounts.dropFirst().prefix(1)) : amounts, id: \.label) { q in
                    Button {
                        DS.Haptics.tap()
                        send(.action(.water, value: q.ml))
                    } label: {
                        Text(size == .small ? q.label : q.label.replacingOccurrences(of: " fl oz", with: " oz")).lineLimit(1)
                    }
                    .buttonStyle(DSButtonStyle(kind: .secondary, color: accent, size: .small, fullWidth: true))
                    .accessibilityLabel("Add " + String(q.label.dropFirst()) + " water")
                }
            }
            NutritionSnapButton(accent: accent, style: size == .large ? .widget : .widgetCompact)
            if actions.contains(.logMeal), size == .large {
                WidgetActionButton(title: "Log meal", symbol: ForgeWidgetAction.logMeal.symbol, accent: accent, compact: true) { send(.action(.logMeal)) }
            }
        }
    }
}

// MARK: - Habits

struct HabitsWidgetBody: View {
    let snapshot: HabitsSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.habits.availableActions
    /// Habits checked in place (shown done until the streaks reload).
    var done: Set<UUID> = []
    let send: (WidgetIntent) -> Void

    private func isDone(_ h: HabitsSnapshot.Habit) -> Bool { h.doneToday || done.contains(h.id) }
    private var doneCount: Int { snapshot.habits.filter(isDone).count }

    var body: some View {
        ForgeWidgetShell(kind: .habits, accent: accent, size: size) {
            switch size {
            case .small: small
            case .wide: list(limit: 3, grid: false)
            case .large: list(limit: 6, grid: true)
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.sm) {
                DSRing(progress: Double(doneCount) / Double(max(1, snapshot.habits.count)), color: accent, size: 40)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    DSNumber(value: "\(doneCount)", unit: "/\(snapshot.habits.count)", size: .medium)
                    if snapshot.bestStreak > 0 {
                        Text("\(snapshot.bestStreak)-day streak").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                }
            }
            if let next = snapshot.habits.first(where: { !isDone($0) }) { row(next, grid: false) }
        }
    }

    private func list(limit: Int, grid: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            ForEach(snapshot.habits.prefix(limit)) { row($0, grid: grid) }
            if snapshot.habits.count > limit {
                Text("\(snapshot.habits.count - limit) more").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        }
    }

    private func row(_ h: HabitsSnapshot.Habit, grid: Bool) -> some View {
        let checked = isDone(h)
        return HStack(spacing: DS.Space.s) {
            if actions.contains(.completeHabit) {
                WidgetCheckButton(isDone: checked, accent: accent, label: "Complete \(h.title)") {
                    guard !checked else { return }
                    send(.action(.completeHabit, target: h.id.uuidString))
                }
            }
            WidgetRowText(title: h.title, detail: h.streak > 0 ? "\(h.streak)-day streak" : nil)
            if grid {
                let days = h.last7.enumerated().map { i, d in
                    DSWeekDots.Day(id: i, label: "", state: (d || (i == 6 && checked)) ? .done : (i == 6 ? .upcoming : .missed), isToday: i == 6)
                }
                DSWeekDots(days: days, color: accent, showsLabels: false).frame(width: 128)
            }
        }
    }
}

// MARK: - People

struct PeopleWidgetBody: View {
    let snapshot: PeopleSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.people.availableActions
    var now = Date()
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: .people, title: snapshot.due.isEmpty ? nil : "Reach out", accent: accent, size: size) {
            switch size {
            case .small: small
            case .wide: list(limit: snapshot.birthday == nil ? 2 : 1)
            case .large: list(limit: 4)
            }
        }
    }

    private func since(_ r: PeopleSnapshot.Row) -> String {
        r.daysSince.map { "\($0) day\($0 == 1 ? "" : "s") since you talked" } ?? "Nothing logged yet"
    }

    // Small: a birthday in the next few days leads (it's time-bound), else the longest gap.
    @ViewBuilder private var small: some View {
        if let b = snapshot.birthday, snapshot.birthdaySoon || snapshot.due.isEmpty {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Label { Text(b.name).font(DS.Typo.number).dsLineLimit(1) } icon: {
                    Image(systemName: "gift").foregroundStyle(accent).accessibilityHidden(true)
                }
                Text("Birthday · " + b.when(now: now, calendar: .current))
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                if !snapshot.due.isEmpty {
                    Text("\(snapshot.due.count) to reach out to").font(DS.Typo.caption.weight(.semibold)).foregroundStyle(accent)
                }
            }
            .accessibilityElement(children: .combine)
        } else if let top = snapshot.due.first {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text(top.name).font(DS.Typo.number).dsLineLimit(1)
                Text(since(top)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                if snapshot.due.count > 1 {
                    Text("\(snapshot.due.count - 1) more").font(DS.Typo.caption.weight(.semibold)).foregroundStyle(accent)
                }
            }
        }
    }

    private func list(limit: Int) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            ForEach(snapshot.due.prefix(limit)) { r in
                HStack(spacing: DS.Space.s) {
                    WidgetRowText(title: r.name, detail: since(r))
                    if actions.contains(.logTime) { icon("person.2", "Log time with \(r.name)") { send(.action(.logTime, target: r.id.uuidString)) } }
                    if let phone = r.phone, !phone.isEmpty {
                        if actions.contains(.text) { icon("message", "Text \(r.name)") { send(.action(.text, target: r.id.uuidString)) } }
                        if actions.contains(.call) { icon("phone", "Call \(r.name)") { send(.action(.call, target: r.id.uuidString)) } }
                    }
                }
            }
            if snapshot.due.count > limit {
                Text("\(snapshot.due.count - limit) more to reach out to").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
            if let b = snapshot.birthday {
                HStack(spacing: DS.Space.s) {
                    Image(systemName: "gift").font(DS.Typo.secondary).foregroundStyle(accent).accessibilityHidden(true)
                    WidgetRowText(title: b.name + "'s birthday", detail: b.when(now: now, calendar: .current),
                                  detailColor: b.daysAway == 0 ? accent : DS.Palette.secondary)
                    if let phone = b.phone, !phone.isEmpty, actions.contains(.text) {
                        icon("message", "Text \(b.name)") { send(.action(.text, target: b.id.uuidString)) }
                    }
                }
            }
        }
    }

    private func icon(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button { DS.Haptics.tap(); action() } label: {
            Image(systemName: symbol)
                .font(DS.Typo.secondary.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                .background(accent.opacity(0.14), in: Circle().inset(by: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .padding(.vertical, -DS.Space.s)
        .accessibilityLabel(label)
    }
}

// MARK: - Previews

extension WidgetPreviewData {
    static let gym = GymSnapshot(focus: .legs, reason: "Legs skipped for 36 days", daysSince: [.push: 7, .pull: 5, .legs: 36],
                                 weekDone: [0, 2], todayIndex: 3, thisWeek: 2, target: 4, lastTitle: "Push A", lastDate: at(-60 * 24 * 2),
                                 trainedToday: false, swapped: false)

    static let nutrition = NutritionSnapshot(targets: [
        .init(metric: "water_ml", label: "Water", unit: "ml", goal: 1893, today: 1183),
        .init(metric: "protein_g", label: "Protein", unit: "g", goal: 160, today: 92),
        .init(metric: "calories", label: "Calories", unit: "kcal", goal: 2600, today: 1450),
    ], meals: [
        RecentMeals.Meal(id: UUID(), note: "Chicken bowl", proteinG: 45, calories: 650, loggedAt: at(-300)),
        RecentMeals.Meal(id: UUID(), note: "Protein shake", proteinG: 30, calories: 220, loggedAt: at(-900)),
    ], imperial: true)

    static let habits = HabitsSnapshot(habits: [
        .init(id: UUID(), title: "Stretch 10 min", doneToday: false, streak: 6, last7: [true, true, false, true, true, true, false]),
        .init(id: UUID(), title: "Read 20 pages", doneToday: false, streak: 0, last7: [false, true, false, false, true, false, false]),
        .init(id: UUID(), title: "No phone in bed", doneToday: true, streak: 12, last7: [true, true, true, true, true, true, true]),
    ])

    static let people = PeopleSnapshot(due: [
        .init(id: UUID(), name: "Mia", daysSince: 45, phone: "2055550103"),
        .init(id: UUID(), name: "Grandpa", daysSince: 31, phone: "2055550104"),
        .init(id: UUID(), name: "Jordan", daysSince: nil, phone: nil),
    ], total: 12, birthday: PeopleSnapshot.NextBirthday(id: UUID(), name: "Grandma", date: at(60 * 24 * 2), daysAway: 2, turns: 80, phone: "2055550105"))
}

#Preview("Gym light") {
    WidgetSizesPreview { GymWidgetBody(snapshot: WidgetPreviewData.gym, size: $0, accent: DSArea.gym.color) { _ in } }.preferredColorScheme(.light)
}

#Preview("Gym dark") {
    WidgetSizesPreview { GymWidgetBody(snapshot: WidgetPreviewData.gym, size: $0, accent: DSArea.gym.color) { _ in } }.preferredColorScheme(.dark)
}

#Preview("Nutrition light") {
    WidgetSizesPreview { NutritionWidgetBody(snapshot: WidgetPreviewData.nutrition, size: $0, accent: DSArea.nutrition.color) { _ in } }.preferredColorScheme(.light)
}

#Preview("Nutrition dark") {
    WidgetSizesPreview { NutritionWidgetBody(snapshot: WidgetPreviewData.nutrition, size: $0, accent: DSArea.nutrition.color) { _ in } }.preferredColorScheme(.dark)
}

#Preview("Habits light") {
    WidgetSizesPreview { HabitsWidgetBody(snapshot: WidgetPreviewData.habits, size: $0, accent: DSArea.habits.color) { _ in } }.preferredColorScheme(.light)
}

#Preview("Habits dark") {
    WidgetSizesPreview { HabitsWidgetBody(snapshot: WidgetPreviewData.habits, size: $0, accent: DSArea.habits.color) { _ in } }.preferredColorScheme(.dark)
}

#Preview("People light") {
    WidgetSizesPreview { PeopleWidgetBody(snapshot: WidgetPreviewData.people, size: $0, accent: DSArea.people.color) { _ in } }.preferredColorScheme(.light)
}

#Preview("People dark") {
    WidgetSizesPreview { PeopleWidgetBody(snapshot: WidgetPreviewData.people, size: $0, accent: DSArea.people.color) { _ in } }.preferredColorScheme(.dark)
}
