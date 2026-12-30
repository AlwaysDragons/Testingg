import SwiftUI
import WatchConnectivity

// Apple Watch companion: today at a glance, habit taps, quick capture (dictation) and check-in.
// Everything goes through the iPhone app (WatchConnectivity), which holds the Supabase session.

@main
struct ForgeWatchApp: App {
    @State private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.snapshot?.line ?? "Open Forge on your iPhone to sync.").font(.footnote)
                            if let s = model.snapshot {
                                Text("\(s.dueToday) due · \(s.overdue) overdue · \(s.habitsLeft) habits left")
                                    .font(.caption2).foregroundStyle(.secondary)
                                // Optional fields (newer iPhone builds); day-old data isn't shown as today's.
                                if !s.isStale(at: Date()), let e = s.nextEvent(at: Date()) {
                                    Label(e.title, systemImage: "calendar").font(.caption2).lineLimit(1)
                                }
                                if let g = s.gymToday(at: Date()) {
                                    Label(g.trainedToday ? "Workout done" : g.isTrainingDay ? (g.focus.map { "\($0) day" } ?? "Gym day") : "Rest day",
                                          systemImage: "dumbbell").font(.caption2).lineLimit(1)
                                }
                                // Money shows nothing while it's Face ID-locked on the phone (the snapshot has no money then).
                                if let b = WatchGlanceText.budget(s.money, at: Date()) {
                                    Label(b, systemImage: "creditcard").font(.caption2).lineLimit(1)
                                }
                                if let p = WatchGlanceText.payday(s.paycheck, updated: s.updated, at: Date()) {
                                    Label(p, systemImage: "dollarsign.circle").font(.caption2).lineLimit(1)
                                }
                                if let u = WatchGlanceText.updated(s.updated, at: Date()) {
                                    Text(u).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if let habits = model.snapshot?.habits, !habits.isEmpty {
                        Section("Habits") {
                            ForEach(habits) { h in
                                let done = model.isDone(h)
                                Button { model.logHabit(h.id) } label: {
                                    Label(h.title, systemImage: done ? "checkmark.circle.fill" : "circle")
                                }
                                .disabled(done)
                                .accessibilityValue(done ? "Done today" : "Not done")
                            }
                        }
                    }
                    Section {
                        NavigationLink { CaptureView(model: model) } label: { Label("Capture", systemImage: "plus") }
                        NavigationLink { CheckinView(model: model) } label: { Label("Check in", systemImage: "sun.horizon") }
                    }
                    if let status = model.status { Text(status).font(.caption2).foregroundStyle(.secondary) }
                }
                .navigationTitle("Forge")
            }
            .onAppear { model.activate() }
        }
    }
}

@Observable
final class WatchModel: NSObject, WCSessionDelegate {
    var snapshot: WidgetSnapshot?
    var done: Set<String> = []
    var status: String?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        apply(WCSession.default.receivedApplicationContext)
    }

    /// Done today, ignoring a "done" flag from a snapshot written on an earlier day. Same rule as the widgets
    /// (Monday-start weeks for weekly habits, a widget tap counts until the phone rewrites the snapshot).
    func isDone(_ h: WidgetSnapshot.Habit) -> Bool {
        if done.contains(h.id) { return true }
        guard let s = snapshot else { return false }
        return h.isDone(at: Date(), snapshotUpdated: s.updated)
    }

    func logHabit(_ id: String) {
        done.insert(id)   // optimistic; undone if the phone can't log it
        send(["action": "logHabit", "id": id]) { [weak self] ok in if !ok { self?.done.remove(id) } }
    }

    func capture(_ text: String, completion: @escaping (Bool) -> Void = { _ in }) {
        send(["action": "capture", "text": text], completion: completion)
    }

    func checkin(mood: Int, energy: Int, completion: @escaping (Bool) -> Void = { _ in }) {
        send(["action": "checkin", "mood": mood, "energy": energy], completion: completion)
    }

    private func send(_ message: [String: Any], completion: @escaping (Bool) -> Void = { _ in }) {
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            status = "Open Forge on your iPhone and try again."
            completion(false)
            return
        }
        WCSession.default.sendMessage(message, replyHandler: { reply in
            let ok = reply["ok"] as? Bool ?? false
            let summary = reply["summary"] as? String
            DispatchQueue.main.async { self.status = ok ? (summary ?? "Done") : (reply["error"] as? String ?? "Couldn't do that."); completion(ok) }
        }, errorHandler: { _ in
            DispatchQueue.main.async { self.status = "Couldn't reach your iPhone."; completion(false) }
        })
    }

    private func apply(_ context: [String: Any]) {
        guard let data = context["snapshot"] as? Data else { return }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        if let s = try? d.decode(WidgetSnapshot.self, from: data) {
            snapshot = s
            done = []
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        DispatchQueue.main.async { self.apply(context) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        DispatchQueue.main.async { self.apply(applicationContext) }
    }
}

struct CaptureView: View {
    let model: WatchModel
    @State private var text = ""
    @State private var saving = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            TextField("Say or type it", text: $text)
            Button(saving ? "Saving…" : "Save") {
                saving = true
                // Close only once the phone has it; on failure the text stays so nothing is lost.
                model.capture(text) { ok in
                    saving = false
                    failed = !ok
                    if ok { dismiss() }
                }
            }
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            if failed, let status = model.status {
                Text(status).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Capture")
    }
}

struct CheckinView: View {
    let model: WatchModel
    @State private var mood = 3
    @State private var energy = 3
    @State private var saving = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Stepper("Mood \(mood)", value: $mood, in: 1...5)
                    .accessibilityValue("\(mood) of 5")
                Stepper("Energy \(energy)", value: $energy, in: 1...5)
                    .accessibilityValue("\(energy) of 5")
                Button(saving ? "Saving…" : "Save") {
                    saving = true
                    // Close only once the phone has it, like Capture: a failed check-in used to vanish silently.
                    model.checkin(mood: mood, energy: energy) { ok in
                        saving = false
                        failed = !ok
                        if ok { dismiss() }
                    }
                }
                .disabled(saving)
                if failed, let status = model.status {
                    Text(status).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Check in")
    }
}
