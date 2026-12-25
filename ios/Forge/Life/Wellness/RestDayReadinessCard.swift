import SwiftUI

/// "Train hard / Train light / Rest day" card: score ring, verdict, the two biggest reasons in plain
/// words, what's missing, and a 1–5 check-in that asks only for what today doesn't have yet: energy comes
/// from (and is saved to) the morning check-in record through `EverydayStore`; soreness stays on this phone.
/// Shown on the Health page and under Gym → Progress → Readiness.
struct RestDayReadinessCard: View {
    @Environment(AppModel.self) private var model
    @Environment(EverydayStore.self) private var everyday
    let accent: Color
    @State private var showCheckIn = false
    /// Bumped after a check-in is saved so the score re-reads it.
    @State private var revision = 0

    var body: some View {
        let _ = revision
        let checkIn = model.todayCheckIn
        let missing = RestDayReadiness.missingFields(checkIn)
        let result = model.restDayReadiness
        let inputs = model.restDayInputs
        if result != nil || !model.health.isEmpty || model.hasHevy {
            Section {
                if let r = result {
                    let tone = ReadinessTone(score: r.score)
                    HStack(spacing: DS.Space.l) {
                        ZStack {
                            ProgressRing(progress: Double(r.score) / 100, accent: tone.color, lineWidth: 8, size: 64)
                            Text("\(r.score)").font(DS.Typo.bodyEmphasis).monospacedDigit()
                        }
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            Text(r.verdict.rawValue).font(DS.Typo.bodyEmphasis)
                            ForEach(r.topReasons) { f in
                                Text(f.reason).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(2)
                            }
                        }
                    }
                    .padding(.vertical, DS.Space.s)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Readiness \(r.score) of 100, \(r.verdict.rawValue). " + r.topReasons.map(\.reason).joined(separator: ". "))
                } else {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text("Not enough data for today's call").font(DS.Typo.bodyEmphasis)
                        Text("Add a quick check-in below, or get HRV, resting heart rate or sleep from Apple Health.")
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    .padding(.vertical, DS.Space.xs)
                }
                if !inputs.missing.isEmpty {
                    Text("Missing: " + inputs.missing.joined(separator: "; "))
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                Button { showCheckIn = true } label: {
                    ListRow(title: missing.soreness || missing.energy ? "How do you feel?" : "Check-in saved",
                            subtitle: checkInLine(checkIn), symbol: "slider.horizontal.3", accent: accent)
                }
                .buttonStyle(.plain)
            } header: { SectionHeader(title: "Train today?") }
            .listRowBackground(DS.Palette.surface)
            .sheet(isPresented: $showCheckIn) {
                // Only the missing fields are asked; with nothing missing, both can be changed.
                let askAll = !missing.soreness && !missing.energy
                ReadinessCheckInSheet(initial: checkIn, askSoreness: askAll || missing.soreness, askEnergy: askAll || missing.energy) { saved in
                    save(saved, askedEnergy: askAll || missing.energy)
                }
            }
        }
    }

    private func checkInLine(_ checkIn: RestDayReadiness.CheckIn?) -> String {
        guard let c = checkIn else { return "Soreness and energy, 1 to 5 (optional)" }
        var parts = [c.soreness.map { "Soreness \($0)/5" }, c.energy.map { "Energy \($0)/5" }].compactMap { $0 }
        if c.soreness == nil { parts.append("add soreness") } else if c.energy == nil { parts.append("add energy") }
        return parts.joined(separator: " · ")
    }

    /// Soreness on this phone; energy into this morning's check-in (one record). Signed out, energy stays on the phone.
    private func save(_ c: RestDayReadiness.CheckIn?, askedEnergy: Bool) {
        let local = RestDayReadiness.loadCheckIn()
        let soreness = c?.soreness ?? local?.soreness
        RestDayReadiness.saveCheckIn(.init(soreness: soreness, energy: local?.energy))
        revision += 1
        guard askedEnergy, let energy = c?.energy else { return }
        Task {
            let ok = await everyday.submitCheckin(type: "morning", mood: nil, energy: energy, wins: nil, notes: nil)
            if !ok { RestDayReadiness.saveCheckIn(.init(soreness: soreness, energy: energy)) }
            revision += 1
        }
    }
}

/// Two 1–5 sliders. Each can be left unset; nothing is guessed.
struct ReadinessCheckInSheet: View {
    @Environment(\.dismiss) private var dismiss
    let initial: RestDayReadiness.CheckIn?
    var askSoreness = true
    var askEnergy = true
    var onSave: (RestDayReadiness.CheckIn?) -> Void
    @State private var soreness: Double = 3
    @State private var energy: Double = 3
    @State private var rateSoreness = false
    @State private var rateEnergy = false

    var body: some View {
        NavigationStack {
            Form {
                if askSoreness {
                Section {
                    Toggle("Rate soreness", isOn: $rateSoreness)
                    if rateSoreness {
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            Text("Soreness \(Int(soreness)) of 5").font(DS.Typo.body).monospacedDigit()
                            Slider(value: $soreness, in: 1...5, step: 1) { Text("Soreness") } minimumValueLabel: {
                                Text("None").font(DS.Typo.caption)
                            } maximumValueLabel: { Text("Very").font(DS.Typo.caption) }
                        }
                    }
                } footer: { Text("1 = not sore, 5 = very sore. Saved on this phone for today.") }
                .listRowBackground(DS.Palette.surface)
                }
                if askEnergy {
                Section {
                    Toggle("Rate energy", isOn: $rateEnergy)
                    if rateEnergy {
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            Text("Energy \(Int(energy)) of 5").font(DS.Typo.body).monospacedDigit()
                            Slider(value: $energy, in: 1...5, step: 1) { Text("Energy") } minimumValueLabel: {
                                Text("Low").font(DS.Typo.caption)
                            } maximumValueLabel: { Text("High").font(DS.Typo.caption) }
                        }
                    }
                } footer: { Text("Saved to this morning's check-in.") }
                .listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("How do you feel?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let c = RestDayReadiness.CheckIn(soreness: rateSoreness ? Int(soreness) : nil, energy: rateEnergy ? Int(energy) : nil)
                        onSave(c.soreness == nil && c.energy == nil ? nil : c)
                        DS.Haptics.success()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let s = initial?.soreness { soreness = Double(s); rateSoreness = true }
                if let e = initial?.energy { energy = Double(e); rateEnergy = true }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
