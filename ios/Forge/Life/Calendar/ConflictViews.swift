import EventKit
import SwiftUI

// Conflict banners: reminders during a shift / class / event (Today and Reminders), and the Lawn Bros
// job editor's warning. Nothing moves until you confirm; a move can be undone for 10 seconds.

/// Calendar blocks read straight from EventKit (every event calendar, so a hidden YMCA calendar still counts).
@MainActor
enum ConflictSources {
    static func blocks(from start: Date, to end: Date) -> [ConflictBlock] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let settings = PaycheckStore.shared.settings
        var seen = Set<String>()
        return PayCalendar.events(from: start, to: end, calendarId: nil).compactMap { e -> ConflictBlock? in
            guard !e.isAllDay, !e.isCancelled, e.end > e.start, seen.insert(e.id).inserted else { return nil }
            let isShift = PaycheckLogic.job(forTitle: e.title, jobs: settings.jobs) != nil
                || (settings.calendarId != nil && PaycheckLogic.job(for: e, settings: settings) != nil)
            // An event marked "free" (a birthday, a reminder-style hold) doesn't block time unless it's a shift.
            if e.isFree && !isShift { return nil }
            return ConflictBlock(id: e.id, title: e.title, start: e.start, end: e.end, kind: ConflictChecker.kind(title: e.title, isShift: isShift))
        }
    }

    /// The next `days` days from now.
    static func upcoming(days: Int = 7, now: Date = Date()) -> [ConflictBlock] {
        let end = Calendar.current.date(byAdding: .day, value: days, to: now) ?? now.addingTimeInterval(Double(days) * 86_400)
        return blocks(from: now.addingTimeInterval(-6 * 3600), to: end)
    }
}

/// "Moved" choices hidden with "Keep as is" (this device).
enum ConflictDismissals {
    private static let storageKey = "conflicts.dismissed"
    static func key(_ c: ScheduleConflict) -> String { c.block.id + "|" + c.reminderIds.map(\.uuidString).sorted().joined(separator: ",") }
    static func all(_ d: UserDefaults = .standard) -> Set<String> { Set(d.stringArray(forKey: storageKey) ?? []) }
    static func dismiss(_ c: ScheduleConflict, _ d: UserDefaults = .standard) {
        var s = all(d)
        s.insert(key(c))
        d.set(Array(s), forKey: storageKey)
    }
}

/// "4 reminders during YMCA shift (Sat 8 AM–12 PM)" with one tap to move them all to the first free time after.
struct ConflictBannerSection: View {
    @Environment(LifeStore.self) private var store
    /// Reminders this screen shows (locked areas already left out).
    let reminders: [Reminder]
    @State private var conflicts: [ScheduleConflict] = []
    @State private var blocks: [ConflictBlock] = []
    @State private var confirming: ScheduleConflict?
    @State private var lastMove: [ConflictChecker.Move] = []
    @State private var undoTimer: Task<Void, Never>?
    @State private var refresh = 0

    private var key: String {
        let open = reminders.filter { !$0.isDone }
        let stamp = open.map { "\($0.id.uuidString.prefix(4))\(Int($0.remindAt?.timeIntervalSince1970 ?? 0))" }.joined()
        return "\(open.count)|\(stamp.hashValue)|\(refresh)"
    }

    var body: some View {
        Group {
            if let c = conflicts.first {
                let moves = ConflictChecker.movePlan(c, blocks: blocks)
                Section {
                    Button { confirming = c } label: {
                        ListRow(title: ConflictChecker.summary(c),
                                subtitle: moves.first.map { "Move all to " + ConflictChecker.whenText($0.to, sameDayAs: c.block.start) },
                                symbol: "exclamationmark.triangle", accent: DS.Palette.warning)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the changes first. Nothing moves until you confirm.")
                    .swipeActions { Button("Keep as is") { ConflictDismissals.dismiss(c); refresh += 1 } }
                    .contextMenu { Button("Keep as is", systemImage: "xmark") { ConflictDismissals.dismiss(c); refresh += 1 } }
                }
                .listRowBackground(DS.Palette.surface)
            }
            if !lastMove.isEmpty {
                Section {
                    Button { undo() } label: {
                        ListRow(title: "Moved " + SiriSpeech.count(lastMove.count, "reminder"), subtitle: "Tap to undo",
                                symbol: "arrow.uturn.backward", accent: DS.Palette.accent)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .task(id: key) { recompute() }
        .confirmationDialog(confirming.map { ConflictChecker.summary($0) } ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible, presenting: confirming) { c in
            let moves = ConflictChecker.movePlan(c, blocks: blocks)
            if let to = moves.first?.to {
                Button("Move all to " + ConflictChecker.whenText(to, sameDayAs: c.block.start)) { apply(moves) }
            }
            Button("Cancel", role: .cancel) { confirming = nil }
        } message: { c in
            Text(ConflictChecker.movePlan(c, blocks: blocks).map { m in
                "\(m.title): \(ConflictChecker.whenText(m.from, sameDayAs: c.block.start)) → \(ConflictChecker.whenText(m.to, sameDayAs: c.block.start))"
            }.joined(separator: "\n"))
        }
    }

    @MainActor
    private func recompute() {
        let now = Date()
        let b = ConflictSources.upcoming(now: now)
        let items = reminders.compactMap(ConflictChecker.candidate(reminder:)).filter { $0.start >= now }
        let hidden = ConflictDismissals.all()
        blocks = b
        conflicts = ConflictChecker.conflicts(items: items, events: b.filter { $0.end > now })
            .filter { !$0.reminderIds.isEmpty && !hidden.contains(ConflictDismissals.key($0)) }
    }

    @MainActor
    private func apply(_ moves: [ConflictChecker.Move]) {
        confirming = nil
        Task {
            await run(moves)
            DS.Haptics.success()
            lastMove = moves
            undoTimer?.cancel()
            undoTimer = Task {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if !Task.isCancelled { lastMove = [] }
            }
            refresh += 1
        }
    }

    @MainActor
    private func undo() {
        let back = ConflictChecker.undoPlan(lastMove)
        lastMove = []
        undoTimer?.cancel()
        Task { await run(back); DS.Haptics.tap(); refresh += 1 }
    }

    /// Writes each reminder's new time through the usual reminder update (it syncs to Apple Reminders).
    @MainActor
    private func run(_ moves: [ConflictChecker.Move]) async {
        for m in moves {
            guard let r = store.reminders.first(where: { $0.id == m.reminderId }) else { continue }
            await store.updateReminder(r, ["remind_at": .of(m.to)])
        }
    }
}

/// Lawn Bros job editor: the shift, class or event the job would overlap, plus rain in that window.
struct LBJobConflictSection: View {
    let jobId: String
    let day: Date
    let time: Date?
    let minutes: Int

    var body: some View {
        let warnings = lines()
        if !warnings.isEmpty {
            Section {
                ForEach(warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle")
                        .font(DS.Typo.body)
                        .foregroundStyle(DS.Palette.warning)
                }
            } footer: { Text("You can still save. Change the day or time to avoid it.") }
        }
    }

    @MainActor
    private func start() -> Date? {
        guard let time else { return nil }
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Calendar.current.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: day)
    }

    @MainActor
    private func lines() -> [String] {
        var out: [String] = []
        if let item = ConflictChecker.candidate(jobId: jobId, title: "Job", start: start(), minutes: minutes) {
            let dayStart = Calendar.current.startOfDay(for: day)
            let blocks = ConflictSources.blocks(from: dayStart, to: dayStart.addingTimeInterval(86_400 + 6 * 3600))
            for b in ConflictChecker.blocks(overlapping: item, in: blocks) {
                out.append("During " + ConflictChecker.blockLabel(b) + " (" + ConflictChecker.rangeText(b) + ")")
            }
            // Other Lawn Bros jobs at the same time.
            let others = LawnBrosStore.shared.jobs.filter { $0.id != jobId && $0.isActive && $0.status != "completed" && $0.date == LawnBrosLogic.day(day) }
            for j in others {
                guard let other = ConflictChecker.candidate(jobId: j.id, title: j.customer, start: LawnBrosLogic.start(of: j), minutes: j.duration),
                      ConflictChecker.overlaps(item.start, item.end, other.start, other.end) else { continue }
                out.append("Overlaps the \(j.customer.nilIfEmpty ?? "other") job at " + ConflictChecker.clock(other.start))
            }
        }
        if let f = LBWeatherStore.shared.forecast, let w = LBWeatherLogic.mainRainWindow(f, day: LawnBrosLogic.day(day)) {
            if let time {
                var probe = LBJob.new(date: LawnBrosLogic.day(day), time: LBQuoteBuilder.clock(time), assigned: [])
                probe.duration = minutes
                if !LBWeatherLogic.jobsInWindow([probe], window: w).isEmpty { out.append(LBWeatherLogic.warningText(w)) }
            } else if LBWeatherLogic.isRainy(f, day: LawnBrosLogic.day(day)) {
                out.append(LBWeatherLogic.warningText(w))
            }
        }
        return out
    }
}
