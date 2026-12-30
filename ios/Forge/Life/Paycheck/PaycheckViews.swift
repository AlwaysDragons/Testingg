import EventKit
import SwiftUI
import UIKit

// YMCA pay: the next paycheck from Calendar shifts, the one after, and recent ones.
// Gross pay only (rate × hours); a take-home figure shows only if the user enters a %.

/// The YMCA pay screen. Push it from anywhere (Home ••• menu, `PaycheckCard`).
struct PaycheckView: View {
    @Environment(CalendarService.self) private var calendarService
    @Environment(\.openURL) private var openURL
    @State private var showSettings = false
    @AppStorage(PaySettings.storageKey) private var settingsRaw = ""
    @MainActor private var pay: PaycheckStore { PaycheckStore.shared }

    private var hasAnyShift: Bool {
        !(pay.next?.shifts.isEmpty ?? true) || !(pay.following?.shifts.isEmpty ?? true) || pay.recent.contains { !$0.shifts.isEmpty }
    }

    var body: some View {
        List {
            if !pay.authorized {
                Section { accessState }.listRowBackground(DS.Palette.surface)
            } else if !hasAnyShift {
                Section { noShiftsState }.listRowBackground(DS.Palette.surface)
            } else {
                if let hint = PayHint.unmatched(pay.unmatchedCount, settings: pay.settings) {
                    Section {
                        Button { showSettings = true } label: {
                            ListRow(title: hint, subtitle: "Add a word from their titles, or count them as a job", symbol: "questionmark.circle")
                        }
                        .accessibilityHint("Opens pay settings")
                    }
                    .listRowBackground(DS.Palette.surface)
                }
                if let next = pay.next { nextSection(next) }
                if let following = pay.following { followingSection(following) }
                // Last two paid and the next two (projected ones faded), same Calendar estimates.
                PayTrendSection(bars: PayTrend.bars(recent: pay.recent, next: pay.next, following: pay.following, now: Date()))
                if !pay.recent.isEmpty { recentSection }
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("YMCA pay")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Pay settings")
            }
        }
        .sheet(isPresented: $showSettings) { PaycheckSettingsSheet() }
        .onAppear { pay.reload() }
        .onChange(of: settingsRaw) { _, _ in
            // Settings written elsewhere (same key) are picked up here.
            let s = PaySettings.decode(settingsRaw)
            if s != pay.settings { pay.settings = s }
        }
        .refreshable { pay.reload() }
    }

    // MARK: Empty states

    @ViewBuilder private var accessState: some View {
        if EKEventStore.authorizationStatus(for: .event) == .denied || EKEventStore.authorizationStatus(for: .event) == .restricted {
            EmptyState(symbol: "calendar", title: "Calendar access is off",
                       message: "Forge estimates pay from the shifts in your Calendar. Turn on Full Access for Forge in Settings → Privacy → Calendars.",
                       actionTitle: "Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        } else {
            EmptyState(symbol: "calendar", title: "See your next paycheck",
                       message: "Forge reads your YMCA shifts from Calendar to estimate pay. It never changes your calendar.",
                       actionTitle: "Allow Calendar") {
                Task { _ = await calendarService.requestAccess(); pay.reload() }
            }
        }
    }

    private var noShiftsState: some View {
        let words = pay.settings.jobs.map { "\($0.name): " + $0.keywords.joined(separator: ", ") }.joined(separator: "\n")
        let scope = pay.settings.calendarId.flatMap { id in calendarService.calendars.first { $0.calendarIdentifier == id }?.title }
        return EmptyState(symbol: "magnifyingglass", title: "No shifts found",
                          message: "Shifts count when the event title has one of these words\(scope.map { " (in \($0))" } ?? ""):\n\(words)",
                          actionTitle: "Edit keywords") { showSettings = true }
    }

    // MARK: Sections

    private func nextSection(_ e: PaycheckEstimate) -> some View {
        let split = PaycheckLogic.split(e, at: Date())
        return Section {
            // Every shift ended: the total is earned. Otherwise it's a projection, with earned shown apart.
            StatView(value: PaycheckLogic.money(e.gross),
                     label: (split.isFinal ? "on " : "projected for ") + Self.dayLabel(e.payday),
                     secondary: (split.isFinal ? PaycheckLogic.summary(shifts: e.shifts.count, hours: e.hours)
                                 : "\(PaycheckLogic.money(split.earned)) earned · " + PaycheckLogic.statusLine(split)) + " · " + e.period.label())
            .padding(.vertical, DS.Space.s)
            // How far off payday is, and how much of it is already earned, at a glance.
            HStack(spacing: DS.Space.sm) {
                DSChip(PayCountdown.text(to: e.payday, now: Date()), symbol: "calendar", color: DS.Palette.positive)
                if !split.isFinal, let f = PayCountdown.earnedFraction(earned: split.earned, projected: split.projected) {
                    DSProgressBar(progress: f, color: DS.Palette.positive,
                                  accessibilityText: "\(PaycheckLogic.money(split.earned)) of \(PaycheckLogic.money(split.projected)) earned so far")
                }
            }
            .listRowSeparator(.hidden)
            if let takeHome = e.takeHome, let pct = pay.settings.takeHomePercent {
                ListRow(title: "About \(PaycheckLogic.money(takeHome)) take-home", subtitle: "At the \(pct.formatted(.number.precision(.fractionLength(0...1))))% you entered")
            }
            if pay.settings.weekendEarly, let friday = PaycheckLogic.earlyFriday(for: e.payday) {
                ListRow(title: "May arrive \(Self.dayLabel(friday))", subtitle: "Payday falls on a weekend", symbol: "calendar.badge.clock")
            }
            ForEach(pay.settings.jobs) { job in
                if let h = e.hoursByJob[job.id], h > 0 {
                    ListRow(title: job.name, subtitle: "\(PaycheckLogic.hoursText(h)) at \(PaycheckLogic.money(job.rate))/hr") {
                        RowValue(text: PaycheckLogic.money(h * job.rate))
                    }
                }
            }
            ForEach(e.shifts) { PayShiftRow(shift: $0, job: pay.settings.job(id: $0.jobId)) }
        } header: {
            SectionHeader(title: "Next paycheck", prominent: true)
        } footer: {
            Text("Gross pay from your Calendar shifts (rate × hours). Taxes and deductions aren't included.")
        }
        .listRowBackground(DS.Palette.surface)
    }

    private func followingSection(_ e: PaycheckEstimate) -> some View {
        let now = Date()
        // Only shifts that have ended are earned; in-progress and scheduled ones are projected.
        let split = PaycheckLogic.split(e, at: now)
        return Section {
            ListRow(title: "\(PaycheckLogic.money(split.earned)) earned",
                    subtitle: PaycheckLogic.statusLine(split) + (split.isFinal ? " · \(PaycheckLogic.hoursText(e.hours))" : " · \(PaycheckLogic.money(split.projected)) projected")) {
                RowValue(text: PaycheckLogic.money(split.projected))
            }
            ForEach(e.shifts) { PayShiftRow(shift: $0, job: pay.settings.job(id: $0.jobId), now: now) }
        } header: {
            SectionHeader(title: "Then \(Self.dayLabel(e.payday)) · \(e.period.label())")
        }
        .listRowBackground(DS.Palette.surface)
    }

    private var recentSection: some View {
        Section {
            ForEach(pay.recent) { e in
                NavigationLink { PaycheckDetailView(estimate: e) } label: {
                    ListRow(title: "Paid \(Self.dayLabel(e.payday))", subtitle: "\(e.period.label()) · " + PaycheckLogic.summary(shifts: e.shifts.count, hours: e.hours)) {
                        RowValue(text: PaycheckLogic.money(e.gross))
                    }
                }
            }
        } header: {
            SectionHeader(title: "Recent")
        } footer: {
            Text("Estimated from the shifts in your Calendar, not your pay stub.")
        }
        .listRowBackground(DS.Palette.surface)
    }

    /// "Wed, Dec 31".
    static func dayLabel(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
}

/// One past paycheck's shifts.
struct PaycheckDetailView: View {
    let estimate: PaycheckEstimate
    @MainActor private var pay: PaycheckStore { PaycheckStore.shared }

    var body: some View {
        List {
            Section {
                StatView(value: PaycheckLogic.money(estimate.gross), label: "on \(PaycheckView.dayLabel(estimate.payday))",
                         secondary: PaycheckLogic.summary(shifts: estimate.shifts.count, hours: estimate.hours))
                .padding(.vertical, DS.Space.s)
            }
            .listRowBackground(DS.Palette.surface)
            if !estimate.shifts.isEmpty {
                Section {
                    ForEach(estimate.shifts) { PayShiftRow(shift: $0, job: pay.settings.job(id: $0.jobId)) }
                } header: { SectionHeader(title: "Shifts") }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(estimate.period.label())
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A shift: day, time range, job and hours, with its pay.
struct PayShiftRow: View {
    let shift: PayShift
    let job: PayJob?
    var now: Date = Date()

    var body: some View {
        let time = "\(ReminderDates.clock(shift.start))–\(ReminderDates.clock(shift.end))"
        // A checkmark only once the shift has ended; one under way says "in progress".
        let state = PaycheckLogic.state(of: shift, at: now)
        let note: [String] = state == .inProgress ? ["in progress"] : state == .scheduled ? ["scheduled"] : []
        let parts = [time, job?.name ?? shift.title, PaycheckLogic.hoursText(shift.hours)] + note
        ListRow(title: PaycheckView.dayLabel(shift.start), subtitle: parts.joined(separator: " · "),
                symbol: state == .earned ? "checkmark.circle" : state == .inProgress ? "timer" : "clock", accent: DS.Palette.secondary) {
            RowValue(text: PaycheckLogic.money(shift.pay))
        }
    }
}

// MARK: - Settings

/// Rates, keywords, calendar, unpaid break, take-home % and the weekend note.
struct PaycheckSettingsSheet: View {
    @Environment(CalendarService.self) private var calendarService
    @Environment(\.dismiss) private var dismiss
    @State private var draft = PaycheckStore.shared.settings
    /// Keyword fields' raw text by job id (unset = the saved keywords).
    @State private var keywordText: [String: String] = [:]
    /// Rate fields' raw text by job id. Plain text, parsed on Save: a currency-formatted field only commits
    /// when it loses focus, so a rate typed just before tapping Save used to be dropped.
    @State private var rateText: [String: String] = [:]
    @State private var takeHomeText = PaycheckStore.shared.settings.takeHomePercent.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? ""

    var body: some View {
        NavigationStack {
            Form {
                ForEach($draft.jobs) { $job in
                    Section {
                        TextField("Job name", text: $job.name)
                        HStack {
                            Text("Hourly rate")
                            Spacer()
                            Text("$").foregroundStyle(DS.Palette.secondary)
                            TextField("Rate", text: Binding(
                                get: { rateText[job.id] ?? PayRateText.field(job.rate) },
                                set: { rateText[job.id] = $0 }))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 120)
                                .accessibilityLabel("Hourly rate in dollars")
                        }
                        // Edited as free text (so typing a comma isn't eaten), parsed on Save.
                        TextField("Keywords, comma separated", text: Binding(
                            get: { keywordText[job.id] ?? job.keywords.joined(separator: ", ") },
                            set: { keywordText[job.id] = $0 }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text(job.name.isEmpty ? "Job" : job.name)
                    } footer: {
                        Text("A calendar event counts as this job when its title contains one of these words.")
                    }
                }

                Section {
                    Picker("Calendar", selection: $draft.calendarId) {
                        Text("All calendars").tag(String?.none)
                        ForEach(calendarService.calendars, id: \.calendarIdentifier) { c in
                            Text(c.title).tag(Optional(c.calendarIdentifier))
                        }
                    }
                    if draft.calendarId != nil {
                        Picker("Other events count as", selection: $draft.fallbackJobId) {
                            Text("Ignore them").tag(String?.none)
                            ForEach(draft.jobs) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                } header: {
                    Text("Shifts calendar")
                } footer: {
                    Text(calendarService.authorized ? "Limit to the calendar your shifts are in, e.g. YMCA or Work." : "Allow Calendar access on the YMCA pay screen to pick a calendar.")
                }

                Section {
                    Stepper(value: $draft.breakMinutes, in: 0...120, step: 5) {
                        HStack {
                            Text("Unpaid break")
                            Spacer()
                            Text(draft.breakMinutes == 0 ? "None" : "\(draft.breakMinutes) min").foregroundStyle(DS.Palette.secondary)
                        }
                    }
                    HStack {
                        Text("Take-home")
                        Spacer()
                        TextField("Not set", text: $takeHomeText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                        Text("%").foregroundStyle(DS.Palette.secondary)
                    }
                    Toggle("Weekend paydays may come Friday", isOn: $draft.weekendEarly)
                } header: {
                    Text("Pay")
                } footer: {
                    Text("Break minutes come off every shift. Take-home is optional: enter the share of gross you usually keep (from a pay stub) to see an estimate. Forge never guesses taxes.")
                }

                Section {
                    Button("Reset to YMCA defaults", role: .destructive) {
                        draft = PaySettings()
                        keywordText = [:]
                        rateText = [:]
                        takeHomeText = ""
                    }
                }
            }
            .navigationTitle("Pay settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var s = draft
                        // "85", "85%", "85,5": the same reading as every other amount in the app.
                        let pct = AmountText.number(takeHomeText.replacingOccurrences(of: "%", with: ""))
                        s.takeHomePercent = pct.flatMap { $0 > 0 && $0 <= 100 ? $0 : nil }
                        s.jobs = s.jobs.map { job in
                            var j = job
                            j.rate = PayRateText.parse(rateText[job.id], current: job.rate)
                            if let text = keywordText[job.id] { j.keywords = Self.keywords(text) }
                            return j
                        }
                        PaycheckStore.shared.settings = s
                        dismiss()
                    }
                }
            }
        }
    }
}

extension PaycheckSettingsSheet {
    /// "Lifeguard, Pool ,," → ["lifeguard", "pool"].
    static func keywords(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }
}

// MARK: - Home card

/// Self-contained card for Home: one hero number ("$412.50 on Dec 31") and one line ("6 shifts · 27 hrs").
/// Taps through to the YMCA pay screen. Shows nothing without Calendar access, so it never shows a made-up $0.
struct PaycheckCard: View {
    @MainActor private var pay: PaycheckStore { PaycheckStore.shared }

    var body: some View {
        if pay.authorized, let e = pay.next {
            let split = PaycheckLogic.split(e, at: Date())
            NavigationLink { PaycheckView() } label: {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Label("YMCA pay", systemImage: "dollarsign.circle")
                        .font(DS.Typo.caption)
                        .foregroundStyle(DS.Palette.secondary)
                    Text("\(PaycheckLogic.money(e.gross))\(split.isFinal ? "" : " projected") on \(e.payday.formatted(.dateTime.month(.abbreviated).day()))")
                        .font(DS.Typo.hero)
                        .foregroundStyle(DS.Palette.primary)
                        .dsLineLimit(2)   // wraps at large text sizes instead of shrinking the date away
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                    Text(PaycheckLogic.earnedVsProjected(split) ?? PaycheckLogic.summary(shifts: e.shifts.count, hours: e.hours))
                        .font(DS.Typo.caption)
                        .foregroundStyle(DS.Palette.secondary)
                        .dsLineLimit(1)
                }
                .dsCard()
            }
            .buttonStyle(PressableCardStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens YMCA pay")
        }
    }
}

/// A ••• menu / settings entry to the YMCA pay screen.
struct PaycheckEntryLink: View {
    var body: some View {
        NavigationLink { PaycheckView() } label: { Label("YMCA pay", systemImage: "dollarsign.circle") }
    }
}

#Preview("YMCA pay") {
    NavigationStack { PaycheckView() }.environment(CalendarService())
}

#Preview("Card, dark") {
    NavigationStack { PaycheckCard().padding() }.preferredColorScheme(.dark)
}
