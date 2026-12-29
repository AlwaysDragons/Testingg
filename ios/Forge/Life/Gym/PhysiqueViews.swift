import SwiftUI
import PhotosUI
import Charts

/// Progress photos for the physique goal: saved only in this app's Documents folder with complete file
/// protection, never uploaded. The list of photos is a small JSON index next to them.
@MainActor
@Observable
final class PhysiquePhotoStore {
    struct Photo: Codable, Identifiable, Equatable {
        var id: UUID
        var date: Date
        var file: String
    }

    private(set) var photos: [Photo] = []

    init() { photos = Self.loadIndex() }

    private static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("physique-photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private static var indexURL: URL { dir.appendingPathComponent("index.json") }

    private static func loadIndex() -> [Photo] {
        guard let data = try? Data(contentsOf: indexURL), let list = try? JSONDecoder().decode([Photo].self, from: data) else { return [] }
        return list.sorted { $0.date < $1.date }
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(photos) else { return }
        try? data.write(to: Self.indexURL, options: [.atomic, .completeFileProtection])
    }

    func url(_ p: Photo) -> URL { Self.dir.appendingPathComponent(p.file) }

    @discardableResult
    func add(_ jpeg: Data, date: Date = Date()) -> Bool {
        let p = Photo(id: UUID(), date: date, file: UUID().uuidString.lowercased() + ".jpg")
        guard (try? jpeg.write(to: url(p), options: [.atomic, .completeFileProtection])) != nil else { return false }
        photos.append(p)
        photos.sort { $0.date < $1.date }
        saveIndex()
        return true
    }

    func delete(_ p: Photo) {
        try? FileManager.default.removeItem(at: url(p))
        photos.removeAll { $0.id == p.id }
        saveIndex()
    }
}

/// Bodyweight readings from every existing source: Apple Health, stored "bodyweight"/"weight" metrics, and
/// "weight" body measurements.
@MainActor
enum PhysiqueData {
    static func weighIns(model: AppModel, store: LifeStore, measurements: MeasurementStore) -> [PhysiqueMath.WeighIn] {
        let health = model.health.bodyMassKg.map { PhysiqueMath.WeighIn(date: $0.date, kg: $0.value) }
        let metrics = store.metrics.filter { $0.name == "bodyweight" || $0.name == "weight" }.compactMap { m in
            PhysiqueMath.kg(m.value, unit: m.unit).map { PhysiqueMath.WeighIn(date: m.recordedAt, kg: $0) }
        }
        let measured = measurements.measurements.filter { $0.type == "weight" }.compactMap { m in
            PhysiqueMath.kg(m.value, unit: m.unit).map { PhysiqueMath.WeighIn(date: m.recordedAt, kg: $0) }
        }
        return PhysiqueMath.merge([health, metrics, measured])
    }
}

/// One row linking to the physique goal (Gym Today tab and Health overview). Says when a weigh-in is due.
struct PhysiqueLinkRow: View {
    @Environment(AppModel.self) private var model
    @Environment(LifeStore.self) private var store
    @Environment(MeasurementStore.self) private var measurements
    let accent: Color

    var body: some View {
        let points = PhysiqueData.weighIns(model: model, store: store, measurements: measurements)
        let goal = PhysiqueGoal.load()
        NavigationLink { PhysiqueGoalView(accent: accent) } label: {
            ListRow(title: "Physique goal", subtitle: subtitle(points, goal), symbol: "figure.stand", accent: accent)
        }
    }

    private func subtitle(_ points: [PhysiqueMath.WeighIn], _ goal: PhysiqueGoal?) -> String {
        if PhysiqueMath.weighInDue(last: points.last?.date) { return "Weigh-in due" }
        guard let goal, let target = goal.targetKg,
              let p = PhysiqueMath.progress(points: points, target: target, by: goal.targetDate) else { return "Set a target weight" }
        return PhysiqueGoalView.statusText(p.status)
    }
}

/// Goal, weekly-average trend, rate vs needed rate, projection, weekly weigh-in and local progress photos.
struct PhysiqueGoalView: View {
    @Environment(AppModel.self) private var model
    @Environment(LifeStore.self) private var store
    @Environment(MeasurementStore.self) private var measurements
    let accent: Color
    @State private var goal: PhysiqueGoal?
    @State private var photos = PhysiquePhotoStore()
    @State private var showSettings = false
    @State private var showWeighIn = false
    /// The week tapped on the trend chart (its value shows above the chart).
    @State private var pickedWeek: Date?

    var body: some View {
        let lbs = model.useLbs
        let points = PhysiqueData.weighIns(model: model, store: store, measurements: measurements)
        List {
            if PhysiqueMath.weighInDue(last: points.last?.date) {
                Section {
                    Button { showWeighIn = true } label: {
                        ListRow(title: "Weekly weigh-in", subtitle: points.last.map { "Last \($0.date.formatted(.dateTime.month(.abbreviated).day()))" } ?? "No weigh-ins yet",
                                symbol: "scalemass", accent: accent)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(DS.Palette.surface)
            }
            summary(points, lbs: lbs)
            trend(points, lbs: lbs)
            photosSection
            Section {
                Button("Goal settings", systemImage: "slider.horizontal.3") { showSettings = true }
                if !PhysiqueMath.weighInDue(last: points.last?.date) {
                    Button("Log a weigh-in", systemImage: "scalemass") { showWeighIn = true }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Physique goal")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { goal = PhysiqueGoal.load() }
        .sheet(isPresented: $showSettings) {
            PhysiqueGoalSettingsSheet(existing: goal, latestKg: points.last?.kg, lbs: lbs) { saved in goal = saved }
        }
        .sheet(isPresented: $showWeighIn) {
            WeighInSheet(lastKg: points.last?.kg, lbs: lbs, photos: photos)
        }
    }

    // MARK: Summary

    @ViewBuilder
    private func summary(_ points: [PhysiqueMath.WeighIn], lbs: Bool) -> some View {
        let unit = lbs ? "lb" : "kg"
        Section {
            if let goal, let target = goal.targetKg, let p = PhysiqueMath.progress(points: points, target: target, by: goal.targetDate) {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("\(Self.w(p.currentKg, lbs)) \(unit)").font(DS.Typo.largeNumber)
                    Text("Goal \(Self.w(target, lbs)) \(unit) by \(goal.targetDate.formatted(date: .abbreviated, time: .omitted))")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    Text(Self.statusText(p.status)).font(DS.Typo.caption).foregroundStyle(color(p.status))
                }
                .padding(.vertical, DS.Space.xs)
                ListRow(title: "Rate", subtitle: "Last 4 weeks", symbol: "chart.line.uptrend.xyaxis", accent: accent) {
                    RowValue(text: p.ratePerWeek.map { Self.rate($0, lbs) } ?? "Not enough data")
                }
                ListRow(title: "Needed", subtitle: "To hit the goal on time", symbol: "target", accent: accent) {
                    RowValue(text: p.neededPerWeek.map { Self.rate($0, lbs) } ?? "Date passed")
                }
                ListRow(title: "Projected", subtitle: "At the current rate", symbol: "calendar", accent: accent) {
                    RowValue(text: p.projectedDate.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Not moving toward goal")
                }
                if let start = goal.startKg {
                    ListRow(title: "Since start", subtitle: goal.startDate.map { $0.formatted(date: .abbreviated, time: .omitted) }, symbol: "flag", accent: accent) {
                        RowValue(text: Self.signed(p.currentKg - start, lbs) + " " + unit)
                    }
                }
                if let bmi = PhysiqueMath.bmi(kg: p.currentKg, heightCm: goal.heightCm) {
                    ListRow(title: "BMI", symbol: "ruler", accent: accent) { RowValue(text: String(format: "%.1f", bmi)) }
                }
                if !goal.note.isEmpty {
                    Text(goal.note).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            } else if points.isEmpty {
                Text("No bodyweight yet. Log a weigh-in, or let Apple Health share your weight.")
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            } else {
                Button("Set a target weight", systemImage: "target") { showSettings = true }
            }
        } header: { SectionHeader(title: "Goal") }
        .listRowBackground(DS.Palette.surface)
    }

    // MARK: Trend

    @ViewBuilder
    private func trend(_ points: [PhysiqueMath.WeighIn], lbs: Bool) -> some View {
        let weeks = Array(PhysiqueMath.weeklyAverages(points).suffix(26))
        if weeks.count >= 2 {
            Section {
                trendReadout(weeks, lbs: lbs)
                Chart {
                    ForEach(weeks) { wk in
                        LineMark(x: .value("Week", wk.weekStart), y: .value("Weight", Fmt.weightValue(wk.kg, lbs: lbs)))
                            .foregroundStyle(accent)
                            .interpolationMethod(.monotone)
                    }
                    if let pick = weeks.first(where: { $0.weekStart == pickedWeek }) {
                        PointMark(x: .value("Week", pick.weekStart), y: .value("Weight", Fmt.weightValue(pick.kg, lbs: lbs)))
                            .foregroundStyle(accent)
                            .symbolSize(80)
                    }
                    if let target = goal?.targetKg {
                        RuleMark(y: .value("Goal", Fmt.weightValue(target, lbs: lbs)))
                            .foregroundStyle(DS.Palette.secondary.opacity(0.4))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.12))
                        AxisValueLabel(format: .dateTime.month(.abbreviated))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(DS.Palette.secondary.opacity(0.12))
                        AxisValueLabel()
                    }
                }
                .frame(height: 180)
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        // Tap a week to read its average; a tap doesn't stop the page from scrolling.
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .gesture(SpatialTapGesture().onEnded { v in
                                guard let frame = proxy.plotFrame else { return }
                                if let d: Date = proxy.value(atX: v.location.x - geo[frame].origin.x) {
                                    pickedWeek = weeks.min { abs($0.weekStart.timeIntervalSince(d)) < abs($1.weekStart.timeIntervalSince(d)) }?.weekStart
                                    DS.Haptics.selection()
                                }
                            })
                    }
                }
                .padding(.vertical, DS.Space.s)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Weekly average bodyweight")
                .accessibilityValue(weeks.last.map { "Latest week \(Self.w($0.kg, lbs)) \(lbs ? "lb" : "kg")" } ?? "")
            } header: { SectionHeader(title: "Weekly average (\(lbs ? "lb" : "kg"))") }
            .listRowBackground(DS.Palette.surface)
        } else if weeks.count == 1 {
            Section {
                Text("The trend line starts after a second week of weigh-ins.")
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            } header: { SectionHeader(title: "Weekly average (\(lbs ? "lb" : "kg"))") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    /// "182.4 lb · week of Dec 14" for the tapped week, else a hint.
    private func trendReadout(_ weeks: [PhysiqueMath.WeekAverage], lbs: Bool) -> some View {
        HStack {
            if let pick = weeks.first(where: { $0.weekStart == pickedWeek }) {
                Text("\(Self.w(pick.kg, lbs)) \(lbs ? "lb" : "kg")").font(DS.Typo.bodyEmphasis).monospacedDigit()
                Text("week of " + pick.weekStart.formatted(.dateTime.month(.abbreviated).day()))
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                Spacer()
                Button { pickedWeek = nil } label: { Image(systemName: "xmark").font(DS.Typo.caption) }
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.Palette.secondary)
                    .frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch)
                    .accessibilityLabel("Clear selection")
            } else {
                Text("Tap a week to see its average").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                Spacer()
            }
        }
        .frame(minHeight: DS.Layout.minTouch)
    }

    // MARK: Photos

    @ViewBuilder
    private var photosSection: some View {
        if let first = photos.photos.first {
            let last = photos.photos.last ?? first
            Section {
                HStack(spacing: DS.Space.s) {
                    photoTile(first, label: "First")
                    if last.id != first.id { photoTile(last, label: "Latest") }
                }
                .padding(.vertical, DS.Space.xs)
                NavigationLink { PhysiquePhotoGrid(photos: photos) } label: {
                    ListRow(title: "All photos", subtitle: "\(photos.photos.count) on this device", symbol: "photo.on.rectangle", accent: accent)
                }
            } header: { SectionHeader(title: "Progress photos") } footer: {
                Text("Photos stay on this device and are never uploaded.")
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    private func photoTile(_ p: PhysiquePhotoStore.Photo, label: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            PhysiquePhotoImage(url: photos.url(p))
                .frame(maxWidth: .infinity)
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            Text("\(label) · \(p.date.formatted(.dateTime.month(.abbreviated).day().year()))")
                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
        }
    }

    // MARK: Formatting

    static func w(_ kg: Double, _ lbs: Bool) -> String { String(format: "%.1f", Fmt.weightValue(kg, lbs: lbs)) }

    static func signed(_ kg: Double, _ lbs: Bool) -> String {
        let v = Fmt.weightValue(kg, lbs: lbs)
        return (v > 0 ? "+" : "") + String(format: "%.1f", v)
    }

    static func rate(_ kgPerWeek: Double, _ lbs: Bool) -> String { signed(kgPerWeek, lbs) + (lbs ? " lb/wk" : " kg/wk") }

    static func statusText(_ s: PhysiqueMath.Status) -> String {
        switch s {
        case .reached: return "Goal reached"
        case .ahead: return "Ahead of schedule"
        case .onTrack: return "On track"
        case .behind: return "Behind schedule"
        case .notEnoughData: return "Weigh in for a few weeks to see a trend"
        }
    }

    private func color(_ s: PhysiqueMath.Status) -> Color {
        switch s {
        case .reached, .ahead, .onTrack: return DS.Palette.positive
        case .behind: return DS.Palette.warning
        case .notEnoughData: return DS.Palette.secondary
        }
    }
}

/// A photo from a local file, decoded off the main thread.
struct PhysiquePhotoImage: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            DS.Palette.raised
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .clipped()
        .task(id: url) {
            let u = url
            image = await Task.detached { () -> UIImage? in
                guard let data = try? Data(contentsOf: u) else { return nil }
                return UIImage(data: data)
            }.value
        }
        .accessibilityLabel("Progress photo")
    }
}

/// Every progress photo, oldest first, in a two-column grid. Long-press to delete.
struct PhysiquePhotoGrid: View {
    let photos: PhysiquePhotoStore
    @State private var pendingDelete: PhysiquePhotoStore.Photo?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: DS.Space.s), GridItem(.flexible(), spacing: DS.Space.s)], spacing: DS.Space.s) {
                ForEach(photos.photos) { p in
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        PhysiquePhotoImage(url: photos.url(p))
                            .frame(height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                        Text(p.date.formatted(date: .abbreviated, time: .omitted)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    .contextMenu {
                        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = p }
                    }
                }
            }
            .padding(DS.Space.m)
        }
        .dsScreen()
        .navigationTitle("Progress photos")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this photo?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let p = pendingDelete { photos.delete(p) }; pendingDelete = nil }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
    }
}

/// Goal settings: target weight and date, height, start weight, note. Empty fields stay empty.
struct PhysiqueGoalSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let existing: PhysiqueGoal?
    let latestKg: Double?
    let lbs: Bool
    var onSave: (PhysiqueGoal) -> Void

    @State private var target = ""
    @State private var date = PhysiqueGoal.defaultTargetDate
    @State private var height = ""
    @State private var start = ""
    @State private var note = ""
    @State private var loaded = false

    private var unit: String { lbs ? "lb" : "kg" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Target weight (\(unit))", $target)
                    DatePicker("Target date", selection: $date, displayedComponents: .date)
                } footer: { Text("Default target date is Dec 31, 2026.") }
                .listRowBackground(DS.Palette.surface)
                Section {
                    field("Start weight (\(unit))", $start)
                    field(lbs ? "Height (in)" : "Height (cm)", $height)
                    TextField("Goal note", text: $note, prompt: Text.dsPrompt("Goal note (optional)"), axis: .vertical)
                } footer: {
                    Text(latestKg == nil ? "Start weight is empty until you have a weigh-in." : "Start weight starts at your latest weigh-in.")
                }
                .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Goal settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!valid) }
            }
            .onAppear(perform: load)
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        TextField(label, text: text, prompt: Text.dsPrompt(label)).keyboardType(.decimalPad)
    }

    /// Anything typed must be a valid number.
    private var valid: Bool {
        [target, height, start].allSatisfy { s in
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.isEmpty || t.positiveNumber != nil
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let fmt: (Double) -> String = { String(format: "%.1f", $0) }
        if let g = existing {
            target = g.targetKg.map { fmt(Fmt.weightValue($0, lbs: lbs)) } ?? ""
            date = g.targetDate
            height = g.heightCm.map { fmt(lbs ? $0 / 2.54 : $0) } ?? ""
            start = g.startKg.map { fmt(Fmt.weightValue($0, lbs: lbs)) } ?? ""
            note = g.note
        } else if let latestKg {
            start = fmt(Fmt.weightValue(latestKg, lbs: lbs))
        }
    }

    private func toKg(_ s: String) -> Double? {
        s.trimmingCharacters(in: .whitespaces).positiveNumber.map { lbs ? $0 / Fmt.kgToLb : $0 }
    }

    private func save() {
        let startKg = toKg(start)
        let heightCm = height.trimmingCharacters(in: .whitespaces).positiveNumber.map { lbs ? $0 * 2.54 : $0 }
        var startDate = existing?.startDate
        if startKg != nil && (startDate == nil || startKg != existing?.startKg) { startDate = Date() }
        let g = PhysiqueGoal(targetKg: toKg(target), targetDate: date, heightCm: heightCm, startKg: startKg,
                             startDate: startKg == nil ? nil : startDate, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        g.save()
        onSave(g)
        DS.Haptics.success()
        dismiss()
    }
}

/// Weekly weigh-in: bodyweight (saved as a "weight" measurement) and an optional progress photo kept on this device.
struct WeighInSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MeasurementStore.self) private var measurements
    let lastKg: Double?
    let lbs: Bool
    let photos: PhysiquePhotoStore

    @State private var value = ""
    @State private var item: PhotosPickerItem?
    @State private var photo: Data?
    @State private var saving = false
    @State private var valueSaved = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Weight (\(lbs ? "lb" : "kg"))", text: $value, prompt: Text.dsPrompt("Weight (\(lbs ? "lb" : "kg"))"))
                        .keyboardType(.decimalPad)
                    PhotosPicker(selection: $item, matching: .images) {
                        Label(photo != nil ? "Photo added" : "Add progress photo", systemImage: photo != nil ? "checkmark" : "camera")
                    }
                } footer: {
                    Text("Progress photos stay on this device and are never uploaded.")
                }
                .listRowBackground(DS.Palette.surface)
                if let error {
                    Section { Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Weigh-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!canSave) }
            }
            .onChange(of: item) { _, new in Task { await loadPhoto(new) } }
        }
    }

    private var canSave: Bool { !saving && (value.trimmingCharacters(in: .whitespaces).positiveNumber != nil || photo != nil) }

    /// Saves the weight first (retry-safe: never twice), then the photo locally.
    private func save() {
        guard canSave else { return }
        saving = true
        error = nil
        Task {
            if !valueSaved, let v = value.trimmingCharacters(in: .whitespaces).positiveNumber {
                guard await measurements.add(type: "weight", value: v, unit: lbs ? "lb" : "kg", photo: nil) else {
                    error = measurements.lastError ?? "Couldn't save the weight. Check your connection."
                    saving = false
                    return
                }
                valueSaved = true
            }
            if let photo, !photos.add(photo) {
                error = "Couldn't save the photo on this device."
                saving = false
                return
            }
            saving = false
            DS.Haptics.success()
            dismiss()
        }
    }

    private func loadPhoto(_ new: PhotosPickerItem?) async {
        guard let data = try? await new?.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
        photo = img.jpegData(compressionQuality: 0.7)
    }
}
