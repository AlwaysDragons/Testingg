import SwiftUI

// Lawn Bros weather check: one row on Today and in Route day with the day's rain chance during
// work hours, a warning like "Rain likely 2–5 PM (70%)", and for a rainy day an offer to move the
// open jobs to the next dry day (always confirmed first; uses the normal job save).

/// Moves a day's open jobs (same save as editing a job).
@MainActor
enum LBWeatherActions {
    @discardableResult
    static func moveJobs(from day: String, to: String) async -> Int {
        let lb = LawnBrosStore.shared
        let moves = LBWeatherLogic.moved(lb.jobs, from: day, to: to)
        for j in moves { await lb.saveJob(j) }
        if !moves.isEmpty { DS.Haptics.success() }
        return moves.count
    }
}

/// A List section for one day's weather. On Today (`showUpcoming`) it also flags the next rainy day with jobs.
struct LBWeatherSection: View {
    let day: String
    let accent: Color
    var showUpcoming = false

    @State private var showForecast = false
    @State private var pendingMove: LBWeatherMove?
    @MainActor private var weather: LBWeatherStore { LBWeatherStore.shared }
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        Section {
            if let f = weather.forecast, f.days.contains(where: { $0.day == day }) || f.hours.contains(where: { $0.day == day }) {
                Button { showForecast = true } label: { summaryRow(f) }
                    .buttonStyle(.plain)
                if let move = rainyMove(f, day: day) {
                    moveButton(move)
                }
                if showUpcoming, let up = LBWeatherLogic.upcomingRainyDayWithJobs(lb.jobs, forecast: f, today: day),
                   up.day != day, let move = rainyMove(f, day: up.day) {
                    moveButton(move)
                }
            } else if weather.forecast != nil {
                Text("No forecast for \(LawnBrosLogic.dayLabel(day)) yet. Forecasts cover 7 days.")
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            } else if weather.failed {
                Button { Task { await weather.refresh(force: true) } } label: {
                    ListRow(title: "Weather unavailable", subtitle: "Tap to try again", symbol: "cloud", accent: DS.Palette.secondary)
                }
                .buttonStyle(.plain)
            } else {
                ListRow(title: "Checking the weather", symbol: "cloud", accent: DS.Palette.secondary)
            }
        }
        .listRowBackground(DS.Palette.surface)
        .task { await weather.refresh() }
        .sheet(isPresented: $showForecast) { LBWeatherForecastSheet(accent: accent).tint(accent) }
        .confirmationDialog(pendingMove?.title ?? "", isPresented: Binding(get: { pendingMove != nil }, set: { if !$0 { pendingMove = nil } }),
                            titleVisibility: .visible, presenting: pendingMove) { m in
            Button("Move jobs") { Task { await LBWeatherActions.moveJobs(from: m.from, to: m.to) } }
        } message: { m in
            Text("Customers aren't told automatically. Text them from each job if you need to.")
        }
    }

    private func summaryRow(_ f: LBWeatherForecast) -> some View {
        let d = f.days.first { $0.day == day }
        let hours = LBWeatherLogic.workHours(f, day: day)
        let window = LBWeatherLogic.mainRainWindow(f, day: day)
        let maxChance = hours.map(\.rainChance).max() ?? d?.rainChance ?? 0
        let title = [LBWeatherLogic.tempText(d?.highF), LBWeatherLogic.conditionText(d?.code)].filter { !$0.isEmpty }.joined(separator: " · ")
        var sub: String
        if let window {
            sub = LBWeatherLogic.warningText(window)
            let hit = LBWeatherLogic.jobsInWindow(LawnBrosLogic.jobs(on: day, lb.jobs).filter(\.isOpen), window: window).count
            if hit > 0 { sub += " · \(hit) job\(hit == 1 ? "" : "s") then" }
        } else if maxChance < 30 {
            sub = "Dry during work hours"
        } else {
            sub = "Rain chance up to \(maxChance)% during work hours"
        }
        return ListRow(title: title.nilIfEmpty ?? LawnBrosLogic.dayLabel(day),
                       subtitle: sub,
                       symbol: LBWeatherLogic.symbol(d?.code),
                       accent: window != nil ? DS.Palette.warning : DS.Palette.secondary) {
            LBRainBars(hours: hours, accent: accent)
        }
        .accessibilityHint("Shows the 7-day forecast")
    }

    private func rainyMove(_ f: LBWeatherForecast, day d: String) -> LBWeatherMove? {
        guard LBWeatherLogic.isRainy(f, day: d) else { return nil }
        let n = LBWeatherLogic.moved(lb.jobs, from: d, to: d).count
        guard n > 0, let dry = LBWeatherLogic.nextDryDay(after: d, in: f) else { return nil }
        return LBWeatherMove(from: d, to: dry, count: n)
    }

    private func moveButton(_ m: LBWeatherMove) -> some View {
        Button { pendingMove = m } label: {
            ListRow(title: "Rain \(LawnBrosLogic.dayLabel(m.from).lowercasedFirstIfDay) with \(m.count) job\(m.count == 1 ? "" : "s")",
                    subtitle: "Move to \(LawnBrosLogic.dayLabel(m.to)), the next dry day",
                    symbol: "calendar.badge.clock", accent: DS.Palette.warning)
        }
        .buttonStyle(.plain)
    }
}

/// A suggested move of one day's open jobs.
struct LBWeatherMove: Hashable, Identifiable {
    var from: String
    var to: String
    var count: Int
    var id: String { from + ">" + to }
    var title: String {
        "Move \(count) job\(count == 1 ? "" : "s") from \(LawnBrosLogic.dayLabel(from)) to \(LawnBrosLogic.dayLabel(to))?"
    }
}

private extension String {
    /// "Today" → "today", "Tomorrow" → "tomorrow"; dates like "Fri, Dec 26" get "on " in front.
    var lowercasedFirstIfDay: String {
        if self == "Today" || self == "Tomorrow" || self == "Yesterday" { return lowercased() }
        return "on " + self
    }
}

/// Tiny bars: rain chance per work hour (7 AM to 7 PM).
struct LBRainBars: View {
    let hours: [LBWeatherHour]
    let accent: Color

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(hours, id: \.hour) { h in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(h.rainChance >= LBWeatherLogic.rainThreshold ? accent : DS.Palette.secondary.opacity(DS.Chart.trackOpacity + 0.2))
                    .frame(width: 3, height: max(2, 22 * CGFloat(h.rainChance) / 100))
            }
        }
        .frame(height: 22, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

// MARK: - 7-day forecast

struct LBWeatherForecastSheet: View {
    let accent: Color
    @State private var selected: String?
    @State private var pendingMove: LBWeatherMove?
    @MainActor private var weather: LBWeatherStore { LBWeatherStore.shared }
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            List {
                if let f = weather.forecast {
                    let day = selected ?? f.days.first?.day ?? lb.today
                    Section {
                        ForEach(f.days, id: \.day) { d in dayRow(d, f: f, isSelected: d.day == day) }
                    } header: { SectionHeader(title: "7 days") }
                    .listRowBackground(DS.Palette.surface)

                    let hours = LBWeatherLogic.workHours(f, day: day)
                    if !hours.isEmpty {
                        Section {
                            ForEach(hours, id: \.hour) { h in
                                ListRow(title: LBWeatherLogic.hourLabel(h.hour),
                                        subtitle: [LBWeatherLogic.tempText(h.tempF), LBWeatherLogic.conditionText(h.code)].filter { !$0.isEmpty }.joined(separator: " · ").nilIfEmpty,
                                        symbol: LBWeatherLogic.symbol(h.code),
                                        accent: h.rainChance >= LBWeatherLogic.rainThreshold ? DS.Palette.warning : DS.Palette.secondary) {
                                    RowValue(text: "\(h.rainChance)%", color: h.rainChance >= LBWeatherLogic.rainThreshold ? DS.Palette.warning : DS.Palette.secondary)
                                }
                            }
                        } header: { SectionHeader(title: "Work hours, " + LawnBrosLogic.dayLabel(day)) } footer: {
                            if let w = LBWeatherLogic.mainRainWindow(f, day: day) { Text(LBWeatherLogic.warningText(w)) }
                        }
                        .listRowBackground(DS.Palette.surface)
                    }
                } else {
                    EmptyState(symbol: "cloud", title: "No forecast yet", message: weather.failed ? "Couldn't reach the weather service. Pull to try again." : "Loading the forecast.")
                        .listRowBackground(Color.clear)
                }
            }
            .refreshable { await weather.refresh(force: true) }
            .task { await weather.refresh() }
            .lbSheet("Weather")
            .safeAreaInset(edge: .bottom) {
                if let f = weather.forecast {
                    Text(footer(f)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        .frame(maxWidth: .infinity).padding(.bottom, DS.Space.s)
                }
            }
            .confirmationDialog(pendingMove?.title ?? "", isPresented: Binding(get: { pendingMove != nil }, set: { if !$0 { pendingMove = nil } }),
                                titleVisibility: .visible, presenting: pendingMove) { m in
                Button("Move jobs") { Task { await LBWeatherActions.moveJobs(from: m.from, to: m.to) } }
            } message: { _ in
                Text("Customers aren't told automatically. Text them from each job if you need to.")
            }
        }
    }

    private func footer(_ f: LBWeatherForecast) -> String {
        let place = weather.placeLabel.nilIfEmpty ?? "your area"
        let mins = max(0, Int(Date().timeIntervalSince(f.fetchedAt) / 60))
        return "Open-Meteo · \(place) · updated \(mins < 1 ? "just now" : "\(mins)m ago")"
    }

    private func dayRow(_ d: LBWeatherDay, f: LBWeatherForecast, isSelected: Bool) -> some View {
        let jobs = LBWeatherLogic.moved(lb.jobs, from: d.day, to: d.day).count
        let rainy = LBWeatherLogic.isRainy(f, day: d.day)
        let dry = rainy ? LBWeatherLogic.nextDryDay(after: d.day, in: f) : nil
        var sub = [LBWeatherLogic.conditionText(d.code), "\(d.rainChance)% rain"].filter { !$0.isEmpty }
        if jobs > 0 { sub.append("\(jobs) job\(jobs == 1 ? "" : "s")") }
        return Button {
            selected = d.day
        } label: {
            ListRow(title: LawnBrosLogic.dayLabel(d.day), subtitle: sub.joined(separator: " · "),
                    symbol: LBWeatherLogic.symbol(d.code),
                    accent: isSelected ? accent : (rainy ? DS.Palette.warning : DS.Palette.secondary)) {
                RowValue(text: [LBWeatherLogic.tempText(d.highF), LBWeatherLogic.tempText(d.lowF)].filter { !$0.isEmpty }.joined(separator: " / "))
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if rainy && jobs > 0, let dry {
                Button("Move jobs to \(LawnBrosLogic.dayLabel(dry))", systemImage: "calendar.badge.clock") {
                    pendingMove = LBWeatherMove(from: d.day, to: dry, count: jobs)
                }
            }
        }
        .swipeActions(edge: .trailing) {
            if rainy && jobs > 0, let dry {
                Button("Move to \(LawnBrosLogic.dayLabel(dry))") { pendingMove = LBWeatherMove(from: d.day, to: dry, count: jobs) }
                    .tint(DS.Palette.warning)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
