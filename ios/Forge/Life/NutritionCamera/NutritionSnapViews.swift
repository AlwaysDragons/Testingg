import PhotosUI
import SwiftUI
import UIKit

// "Snap food": an in-app camera (not the Camera app or the system picker), then an AI estimate of
// the meal that you check and edit before it's logged through the usual nutrition path.

/// The quick "Snap food" button. On the Nutrition page pass the area; on the Home widget leave it nil
/// (the Nutrition area is found, or created, when you log).
struct NutritionSnapButton: View {
    enum Style { case row, widget, widgetCompact }

    var area: Area? = nil
    var accent: Color
    var style: Style = .row
    @State private var showCamera = false

    var body: some View {
        Group {
            switch style {
            case .row:
                Button("Snap food", systemImage: "camera") { open() }
            case .widget, .widgetCompact:
                WidgetActionButton(title: "Snap food", symbol: "camera", accent: accent, compact: style == .widgetCompact) { showCamera = true }
            }
        }
        .fullScreenCover(isPresented: $showCamera) { NutritionSnapFlow(area: area) }
    }

    private func open() {
        DS.Haptics.tap()
        showCamera = true
    }
}

/// Camera → photo → estimate → edit → log.
struct NutritionSnapFlow: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(CloudSync.self) private var cloud
    @Environment(\.dismiss) private var dismiss
    var area: Area? = nil

    @State private var photo: UIImage?
    @State private var jpeg: Data?
    @State private var analyzing = false
    @State private var outcome: FoodPhotoEstimate.Outcome?
    @State private var aiError: String?
    @State private var base: FoodPhotoEstimate?
    @State private var portion: Double = 1
    @State private var name = ""
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var saving = false
    @State private var saveError: String?
    /// Metrics already written by an earlier attempt, so a retry after a failure doesn't log them twice.
    @State private var written: Set<String> = []
    @State private var analysis: Task<Void, Never>?
    /// Today's nutrition totals taken before this meal's first write (see `MealLoggedSummary`).
    @State private var totalsBefore: [Nutrition.Target]?
    /// Set once the meal is logged: a short confirmation shows, then the flow closes on its own.
    @State private var logged: (title: String, today: String?)?

    var body: some View {
        Group {
            if let photo {
                review(photo)
            } else {
                FoodCameraScreen(onPhoto: use, onClose: { dismiss() })
            }
        }
        .onDisappear { analysis?.cancel() }
    }

    // MARK: - Photo in

    private func use(_ image: UIImage) -> Bool {
        guard let data = FoodPhotoAI.jpeg(image) else { return false }
        photo = image
        jpeg = data
        analyze()
        return true
    }

    private func retake() {
        analysis?.cancel()
        analysis = nil
        analyzing = false
        photo = nil
        jpeg = nil
        outcome = nil
        aiError = nil
        base = nil
        portion = 1
        saveError = nil
        // A new photo is a new meal: nothing of it has been written yet.
        written = []
        totalsBefore = nil
    }

    private func analyze() {
        guard let jpeg else { return }
        analyzing = true
        outcome = nil
        aiError = nil
        base = nil
        analysis = Task {
            do {
                let text = try await FoodPhotoAI.estimate(jpeg: jpeg, claudeKey: model.claudeKey, model: model.aiModel, supabase: cloud.supabase)
                guard !Task.isCancelled else { return }
                apply(FoodPhotoEstimate.parse(text))
            } catch {
                guard !Task.isCancelled else { return }
                aiError = FoodPhotoAI.friendly(error)
                outcome = .unreadable
            }
            analyzing = false
        }
    }

    private func apply(_ result: FoodPhotoEstimate.Outcome) {
        outcome = result
        guard case .estimate(let e) = result else { DS.Haptics.warning(); return }
        DS.Haptics.success()
        base = e
        portion = 1
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = e.name }
        fillNumbers()
    }

    /// The estimate at the chosen portion, into the editable fields.
    private func fillNumbers() {
        guard let base else { return }
        let s = base.scaled(by: portion)
        calories = FoodPhotoEstimate.fieldText(s.calories)
        protein = FoodPhotoEstimate.fieldText(s.proteinG)
        carbs = FoodPhotoEstimate.fieldText(s.carbsG)
        fat = FoodPhotoEstimate.fieldText(s.fatG)
    }

    // MARK: - Review

    private func review(_ image: UIImage) -> some View {
        NavigationStack {
            if let logged {
                loggedView(logged)
            } else {
                reviewForm(image)
            }
        }
    }

    /// "Logged" with the meal and today's totals; closes by itself (or on Done).
    private func loggedView(_ l: (title: String, today: String?)) -> some View {
        VStack(spacing: DS.Space.s) {
            Image(systemName: "checkmark.circle.fill")
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(DSArea.nutrition.color)
                .accessibilityHidden(true)
            Text("Logged").font(DS.Typo.title)
            Text(l.title).font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary).multilineTextAlignment(.center)
            if let today = l.today {
                Text(today).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).multilineTextAlignment(.center)
            }
            Button("Done") { dismiss() }
                .buttonStyle(.dsSecondary(DSArea.nutrition.color, size: .small))
                .padding(.top, DS.Space.s)
        }
        .padding(DS.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dsScreen()
        .accessibilityElement(children: .contain)
    }

    private func reviewForm(_ image: UIImage) -> some View {
        Group {
            Form {
                Section {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                        .accessibilityLabel("Your food photo")
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                statusSection

                if base != nil {
                    Section {
                        Stepper(value: $portion, in: FoodPhotoEstimate.portionRange, step: FoodPhotoEstimate.portionStep) {
                            HStack {
                                Text("Portion")
                                Spacer()
                                Text(FoodPhotoEstimate.portionLabel(portion)).monospacedDigit().foregroundStyle(DS.Palette.secondary)
                            }
                        }
                        .onChange(of: portion) { fillNumbers() }
                    } footer: { Text("Ate half? Had two? The numbers below follow the portion.") }
                    .listRowBackground(DS.Palette.surface)
                }

                Section {
                    TextField("Meal", text: $name, prompt: Text.dsPrompt("What is it?"))
                } header: { Text(base != nil ? "Meal (estimate)" : "Meal") }
                .listRowBackground(DS.Palette.surface)

                Section {
                    numberField("Calories", unit: "kcal", text: $calories)
                    numberField("Protein", unit: "g", text: $protein)
                    numberField("Carbs", unit: "g", text: $carbs)
                    numberField("Fat", unit: "g", text: $fat)
                } footer: {
                    if base != nil { Text("Estimated by AI. Tap a number to change it before you log.") }
                }
                .listRowBackground(DS.Palette.surface)

                if let saveError {
                    Section { Text(saveError).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }
                        .listRowBackground(DS.Palette.surface)
                }

                Section {
                    Button("Log meal") { log() }
                        .buttonStyle(.dsPrimary(DSArea.nutrition.color))
                        .dsLoading(saving)
                        .disabled(saving || plan == nil)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Snap food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("Retake", systemImage: "camera") { retake() }.disabled(saving) }
            }
        }
    }

    @ViewBuilder private var statusSection: some View {
        if analyzing {
            Section {
                HStack(spacing: DS.Space.s) {
                    ProgressView()
                    Text("Estimating the meal…").foregroundStyle(DS.Palette.secondary)
                }
            }
            .listRowBackground(DS.Palette.surface)
        } else if let outcome {
            switch outcome {
            case .estimate(let e):
                Section {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text(e.name).font(DS.Typo.bodyEmphasis)
                        // Same "est. · source · confidence" line as typed foods.
                        FoodEstimateBadges(source: "Photo estimate", confidence: e.confidence.flatMap { FoodConfidence(rawValue: $0.rawValue) }, estimated: true)
                    }
                    ForEach(Array(e.items.enumerated()), id: \.offset) { _, item in
                        HStack {
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text(item.name)
                                if let p = item.portion { Text(p).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
                            }
                            Spacer()
                            if let k = item.calories {
                                Text("\(FoodPhotoEstimate.fieldText(k)) kcal").font(DS.Typo.caption).monospacedDigit().foregroundStyle(DS.Palette.secondary)
                            }
                        }
                    }
                } header: { Text("Estimate") } footer: {
                    Text([e.note, "An AI estimate from the photo. Check the numbers before you log."].compactMap { $0 }.joined(separator: " "))
                }
                .listRowBackground(DS.Palette.surface)
            case .notFood(let reason):
                Section {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text("No food found in that photo — enter it yourself").font(DS.Typo.bodyEmphasis)
                        if let reason { Text(reason).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
                    }
                }
                .listRowBackground(DS.Palette.surface)
            case .unreadable:
                Section {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text("Couldn't read that — enter it yourself").font(DS.Typo.bodyEmphasis)
                        if let aiError { Text(aiError).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
                    }
                    if jpeg != nil, aiError != nil {
                        Button("Try again") { analyze() }
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
    }

    private func numberField(_ label: String, unit: String, text: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, text: text, prompt: Text.dsPrompt("0"))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(maxWidth: 110)
            Text(unit).foregroundStyle(DS.Palette.secondary)
        }
    }

    // MARK: - Log

    private var plan: FoodPhotoLog.Plan? {
        FoodPhotoLog.plan(name: name, calories: calories.positiveNumber, protein: protein.positiveNumber,
                          carbs: carbs.positiveNumber, fat: fat.positiveNumber,
                          confidence: base?.confidence, aiEstimated: base != nil)
    }

    /// Protein and calories as metrics, then the meal log: the same writes as the Log nutrition sheet.
    private func log() {
        guard !saving, let plan else { return }
        guard cloud.isSignedIn else { saveError = "Sign in (Settings → Cloud sync) to log meals."; return }
        saving = true
        saveError = nil
        Task {
            var target: Area? = area.flatMap { store.area($0.id) } ?? area
            if target == nil { target = await store.nutritionArea() }
            guard let a = target else {
                saving = false
                saveError = store.lastError ?? "Couldn't open the Nutrition area. Try again."
                return
            }
            // Before the first write only: a retry must not count what the first try already saved.
            if totalsBefore == nil && written.isEmpty {
                totalsBefore = Nutrition.targets(config: a.config, metrics: store.metrics(in: a))
            }
            var ok = true
            for e in plan.metrics where ok && !written.contains(e.name) {
                // The write's own result: a reload failing right after a saved value must not re-log it on retry.
                if await store.addMetricChecked(to: a, name: e.name, value: e.value, unit: e.unit) { written.insert(e.name) } else { ok = false }
            }
            if ok { ok = await store.addLog(to: a, note: plan.note, data: plan.data) }
            saving = false
            if ok {
                DS.Haptics.success()
                let summary = (title: MealLoggedSummary.title(plan), today: MealLoggedSummary.today(before: totalsBefore ?? [], plan: plan))
                logged = summary
                UIAccessibility.post(notification: .announcement, argument: (["Logged " + summary.title, summary.today].compactMap { $0 }).joined(separator: ". "))
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                dismiss()
            } else {
                DS.Haptics.warning()
                saveError = store.lastError ?? "Couldn't log that. Try again."
            }
        }
    }
}

/// Full-screen live camera: big shutter, flash toggle, and a photo-library fallback. Handles denied
/// permission and devices without a camera (the Simulator) by offering the library instead.
struct FoodCameraScreen: View {
    /// False when the photo can't be used (it then says so and stays open).
    let onPhoto: (UIImage) -> Bool
    let onClose: () -> Void

    enum Status: Equatable { case starting, running, denied, unavailable, failed }

    @Environment(\.openURL) private var openURL
    @State private var camera = FoodCamera()
    @State private var status: Status = .starting
    @State private var hasFlash = false
    @State private var flashOn = false
    @State private var capturing = false
    @State private var pickerItem: PhotosPickerItem?
    /// A capture or photo that didn't work, shown above the shutter until the next try.
    @State private var problem: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if status == .running {
                FoodCameraPreview(session: camera.session)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            } else if status != .starting {
                unavailableMessage
            } else {
                ProgressView().tint(.white)
            }
            VStack {
                topBar
                Spacer()
                if let problem {
                    Text(problem)
                        .font(DS.Typo.caption)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, DS.Space.s)
                        .background(Color.black.opacity(0.55), in: Capsule())
                        .padding(.bottom, DS.Space.s)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                bottomBar
            }
            .padding(.horizontal, DS.Space.l)
            .padding(.vertical, DS.Space.m)
        }
        .statusBarHidden()
        .task { await startCamera() }
        .onDisappear { camera.stop() }
        .onChange(of: pickerItem) { loadPicked() }
    }

    private func startCamera() async {
        guard await FoodCamera.requestAccess() else { status = .denied; return }
        switch await camera.start() {
        case .ready(let flash):
            hasFlash = flash
            status = .running
        case .unavailable: status = .unavailable
        case .failed: status = .failed
        }
    }

    private var topBar: some View {
        HStack {
            roundButton(symbol: "xmark", label: "Close") { onClose() }
            Spacer()
            if status == .running, hasFlash {
                roundButton(symbol: flashOn ? "bolt.fill" : "bolt.slash.fill", label: flashOn ? "Flash on" : "Flash off") {
                    DS.Haptics.selection()
                    flashOn.toggle()
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack {
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Image(systemName: "photo.on.rectangle")
                    .font(.title3.weight(DS.symbolWeight))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(Color.white.opacity(0.18), in: Circle())
            }
            .accessibilityLabel("Choose from photos")
            Spacer()
            shutter
            Spacer()
            Color.clear.frame(width: 52, height: 52)
        }
    }

    private var shutter: some View {
        Button {
            takePhoto()
        } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 78, height: 78)
                Circle().fill(.white).frame(width: 64, height: 64).scaleEffect(capturing ? 0.85 : 1)
            }
            .animation(DS.Motion.quick, value: capturing)
        }
        .buttonStyle(.plain)
        .disabled(status != .running || capturing)
        .opacity(status == .running ? 1 : 0.4)
        .accessibilityLabel("Take photo")
    }

    private func roundButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                .background(Color.black.opacity(0.35), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    @ViewBuilder private var unavailableMessage: some View {
        VStack(spacing: DS.Space.m) {
            Image(systemName: status == .denied ? "camera.badge.ellipsis" : "camera")
                .font(.largeTitle.weight(DS.symbolWeight))
                .foregroundStyle(Color.white.opacity(0.8))
            Text(status == .denied ? "Camera access is off" : status == .unavailable ? "No camera on this device" : "The camera didn't start")
                .font(DS.Typo.headline)
                .foregroundStyle(.white)
            Text(status == .denied ? "Turn on Camera for Forge in Settings, or pick a photo instead." : "Pick a photo of your food instead.")
                .font(DS.Typo.caption)
                .foregroundStyle(Color.white.opacity(0.75))
                .multilineTextAlignment(.center)
            if status == .denied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.dsSecondary(DSArea.nutrition.color, size: .small))
            }
        }
        .padding(DS.Space.xl)
    }

    private func takePhoto() {
        guard !capturing else { return }
        capturing = true
        problem = nil
        DS.Haptics.tap()
        Task {
            let data = await camera.capture(flash: flashOn)
            capturing = false
            if let data, let image = UIImage(data: data), onPhoto(image) {
                camera.stop()
            } else {
                DS.Haptics.warning()
                problem = "The photo didn't take. Try again, or pick one from Photos."
            }
        }
    }

    private func loadPicked() {
        guard let item = pickerItem else { return }
        problem = nil
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            pickerItem = nil
            if let data, let image = UIImage(data: data), onPhoto(image) {
                camera.stop()
            } else {
                DS.Haptics.warning()
                problem = "Couldn't open that photo. If it's in iCloud, wait for it to download, or pick another."
            }
        }
    }
}
