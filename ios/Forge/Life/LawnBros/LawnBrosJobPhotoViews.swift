import PhotosUI
import SwiftUI
import UIKit

// Lawn Bros quick camera (same feel as "Snap food"): before / after photos of a job, or up to 15 quote photos plus a
// short video of a lead. Every shot is kept the moment it's taken (Photos + the upload queue); Done adds an
// optional note and lets the queue upload. Grids pair Before and After side by side. Store: LBJobPhotoStore.

/// What the camera is for.
enum LBCameraMode: Hashable, Identifiable {
    /// Before / after; the job it starts on (nil = "No job").
    case job(LBJob?)
    /// Quote photos / video for a lead or customer.
    case quote(LBQuoteSubjectInfo)

    var id: String {
        switch self {
        case .job(let j): return "job:" + (j?.id ?? "none")
        case .quote(let s): return "quote:" + s.source.rawValue + ":" + s.ref
        }
    }
    var isQuote: Bool { if case .quote = self { return true } else { return false } }
}

// MARK: - Camera

struct LBJobCameraFlow: View {
    let mode: LBCameraMode
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var camera = FoodCamera()
    @State private var status: FoodCameraScreen.Status = .starting
    @State private var hasFlash = false
    @State private var flashOn = false
    @State private var capturing = false
    @State private var job: LBJob?
    @State private var noJob = false
    @State private var kind: LBPhotoKind = .before
    @State private var taken: [UUID] = []
    @State private var lastThumb: UIImage?
    @State private var problem: String?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showVideo = false
    @State private var showNote = false
    @State private var note = ""
    @State private var started = false
    @MainActor private var photos: LBJobPhotoStore { LBJobPhotoStore.shared }
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    private var subject: LBPhotoSubject {
        switch mode {
        case .quote(let s): return s.photoSubject
        case .job:
            if noJob { return .unassigned }
            return job.map(LBJobPhotoLogic.subject) ?? .unassigned
        }
    }

    private var photoCount: Int {
        taken.filter { id in photos.queue.first { $0.id == id }?.kind != .quoteVideo }.count
    }
    private var full: Bool { !LBJobPhotoLogic.canAdd(taken: photoCount, quote: mode.isQuote) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if status == .running {
                FoodCameraPreview(session: camera.session).ignoresSafeArea().accessibilityHidden(true)
            } else if status != .starting {
                unavailableMessage
            } else {
                ProgressView().tint(.white)
            }
            VStack(spacing: DS.Space.s) {
                topBar
                Spacer()
                if let problem {
                    Text(problem)
                        .font(DS.Typo.caption).foregroundStyle(.white).multilineTextAlignment(.center)
                        .padding(.horizontal, DS.Space.m).padding(.vertical, DS.Space.s)
                        .background(Color.black.opacity(0.55), in: Capsule())
                        .accessibilityAddTraits(.updatesFrequently)
                }
                if case .job = mode { kindToggle }
                bottomBar
            }
            .padding(.horizontal, DS.Space.l)
            .padding(.vertical, DS.Space.m)
        }
        .statusBarHidden()
        .task {
            if !started {
                started = true
                if case .job(let j) = mode { job = j; noJob = j == nil }
            }
            await startCamera()
        }
        .onDisappear { camera.stop() }
        .onChange(of: pickerItems) { loadPicked() }
        .sheet(isPresented: $showNote) { noteSheet }
        .fullScreenCover(isPresented: $showVideo, onDismiss: { Task { await startCamera() } }) {
            LBVideoRecorder(maxSeconds: LBJobPhotoLogic.maxVideoSeconds) { url in
                showVideo = false
                if let url, let id = photos.add(videoAt: url, subject: subject) {
                    taken.append(id)
                    DS.Haptics.success()
                    problem = "Video saved."
                } else if url != nil {
                    DS.Haptics.warning()
                    problem = "The video couldn't be saved. Try again."
                }
            }
            .ignoresSafeArea()
        }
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

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: DS.Space.s) {
            roundButton(symbol: "xmark", label: taken.isEmpty ? "Close" : "Done") { finish(askNote: false) }
            Spacer(minLength: 0)
            subjectChip
            Spacer(minLength: 0)
            if status == .running, hasFlash {
                roundButton(symbol: flashOn ? "bolt.fill" : "bolt.slash.fill", label: flashOn ? "Flash on" : "Flash off") {
                    DS.Haptics.selection()
                    flashOn.toggle()
                }
            } else {
                Color.clear.frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
            }
        }
    }

    @ViewBuilder private var subjectChip: some View {
        switch mode {
        case .quote(let s):
            chipLabel(s.name.isEmpty ? "Quote photos" : s.name, symbol: "dollarsign.circle")
                .accessibilityLabel("Quote photos for \(s.name)")
        case .job:
            Menu {
                Button { noJob = true; job = nil } label: { Label("No job", systemImage: noJob ? "checkmark" : "minus.circle") }
                ForEach(LBJobPhotoLogic.pickable(lb.jobs, today: lb.today)) { j in
                    Button {
                        job = j; noJob = false
                    } label: {
                        Label(LBJobPhotoLogic.label(j) + " · " + LawnBrosLogic.dayLabel(j.date),
                              systemImage: (!noJob && job?.id == j.id) ? "checkmark" : "calendar")
                    }
                }
            } label: {
                chipLabel(noJob || job == nil ? "No job" : LBJobPhotoLogic.label(job!), symbol: "chevron.down")
            }
            .accessibilityLabel("Job: " + (noJob || job == nil ? "No job" : LBJobPhotoLogic.label(job!)))
            .accessibilityHint("Choose which job these photos are for")
        }
    }

    private func chipLabel(_ text: String, symbol: String) -> some View {
        HStack(spacing: DS.Space.xs) {
            Text(text).lineLimit(1)
            Image(systemName: symbol).imageScale(.small)
        }
        .font(DS.Typo.caption.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, DS.Space.m)
        .frame(minHeight: DS.Layout.minTouch)
        .background(Color.black.opacity(0.45), in: Capsule())
    }

    // MARK: Bottom

    private var kindToggle: some View {
        HStack(spacing: 0) {
            ForEach([LBPhotoKind.before, .after], id: \.self) { k in
                Button {
                    DS.Haptics.selection()
                    kind = k
                } label: {
                    Text(k.label)
                        .font(DS.Typo.caption.weight(.semibold))
                        .foregroundStyle(kind == k ? Color.black : Color.white)
                        .frame(minWidth: 88, minHeight: 36)
                        .background(kind == k ? Color.white : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(kind == k ? .isSelected : [])
            }
        }
        .padding(DS.Space.xxs)
        .background(Color.black.opacity(0.45), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Photo type")
    }

    private var bottomBar: some View {
        HStack {
            leftControl
            Spacer()
            shutter
            Spacer()
            Button { finish(askNote: true) } label: {
                Text("Done")
                    .font(DS.Typo.bodyEmphasis)
                    .foregroundStyle(taken.isEmpty ? Color.white.opacity(0.4) : Color.black)
                    .frame(width: 64, height: 52)
                    .background(taken.isEmpty ? Color.white.opacity(0.15) : Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(taken.isEmpty)
            .accessibilityLabel("Done, \(taken.count) saved")
        }
    }

    /// Last shot with the count; quote mode adds the video button. Library pick when there's no camera.
    @ViewBuilder private var leftControl: some View {
        HStack(spacing: DS.Space.s) {
            ZStack(alignment: .topTrailing) {
                if let lastThumb {
                    Image(uiImage: lastThumb).resizable().scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                } else {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: max(1, remaining), matching: .images) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.title3.weight(DS.symbolWeight)).foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(Color.white.opacity(0.18), in: Circle())
                    }
                    .accessibilityLabel("Choose from photos")
                }
                if !taken.isEmpty {
                    Text(LBJobPhotoLogic.countLabel(photoCount, quote: mode.isQuote))
                        .font(DS.Typo.micro.weight(.bold)).monospacedDigit()
                        .foregroundStyle(.black)
                        .padding(.horizontal, DS.Space.xs).padding(.vertical, DS.Space.xxs)
                        .background(Color.white, in: Capsule())
                        .offset(x: 8, y: -8)
                        .accessibilityLabel("\(photoCount) photo\(photoCount == 1 ? "" : "s") saved")
                }
            }
            if mode.isQuote, UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    camera.stop()
                    showVideo = true
                } label: {
                    Image(systemName: "video")
                        .font(.title3.weight(DS.symbolWeight)).foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Color.white.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Record a video, up to a minute")
            }
        }
    }

    private var remaining: Int { mode.isQuote ? max(0, LBJobPhotoLogic.maxQuotePhotos - photoCount) : 20 }

    private var shutter: some View {
        Button { takePhoto() } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 78, height: 78)
                Circle().fill(.white).frame(width: 64, height: 64).scaleEffect(capturing ? 0.85 : 1)
            }
            .animation(DS.Motion.quick, value: capturing)
        }
        .buttonStyle(.plain)
        .disabled(status != .running || capturing || full)
        .opacity(status == .running && !full ? 1 : 0.4)
        .accessibilityLabel(mode.isQuote ? "Take quote photo" : "Take \(kind.label.lowercased()) photo")
    }

    private func roundButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold)).foregroundStyle(.white)
                .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                .background(Color.black.opacity(0.35), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    @ViewBuilder private var unavailableMessage: some View {
        VStack(spacing: DS.Space.m) {
            Image(systemName: status == .denied ? "camera.badge.ellipsis" : "camera")
                .font(.largeTitle.weight(DS.symbolWeight)).foregroundStyle(Color.white.opacity(0.8))
            Text(status == .denied ? "Camera access is off" : status == .unavailable ? "No camera on this device" : "The camera didn't start")
                .font(DS.Typo.headline).foregroundStyle(.white)
            Text(status == .denied ? "Turn on Camera for Forge in Settings, or pick photos instead." : "Pick photos from your library instead.")
                .font(DS.Typo.caption).foregroundStyle(Color.white.opacity(0.75)).multilineTextAlignment(.center)
            if status == .denied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.dsSecondary(DSArea.lawnBros.color, size: .small))
            }
        }
        .padding(DS.Space.xl)
    }

    // MARK: Actions

    private var currentKind: LBPhotoKind {
        if case .quote = mode { return .quote }
        return kind
    }

    private func keep(_ image: UIImage) -> Bool {
        guard !full else {
            problem = "That's \(LBJobPhotoLogic.maxQuotePhotos) photos, the most for one quote. Tap Done."
            return false
        }
        guard let id = photos.add(image: image, subject: subject, kind: currentKind) else { return false }
        taken.append(id)
        lastThumb = LBJobPhotoStore.jpeg(image, longEdge: 200, quality: 0.6).flatMap(UIImage.init(data:))
        return true
    }

    private func takePhoto() {
        guard !capturing, !full else { return }
        capturing = true
        problem = nil
        DS.Haptics.tap()
        Task {
            let data = await camera.capture(flash: flashOn)
            capturing = false
            if let data, let image = UIImage(data: data), keep(image) {
                if full { problem = "That's \(LBJobPhotoLogic.maxQuotePhotos) photos, the most for one quote. Tap Done." }
            } else if problem == nil {
                DS.Haptics.warning()
                problem = "The photo didn't take. Try again, or pick one from Photos."
            }
        }
    }

    private func loadPicked() {
        let items = pickerItems
        guard !items.isEmpty else { return }
        pickerItems = []
        problem = nil
        Task {
            var failed = 0
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data), keep(image) { continue }
                failed += 1
            }
            if failed > 0 && problem == nil {
                DS.Haptics.warning()
                problem = failed == 1 ? "One photo couldn't be opened. If it's in iCloud, wait for it to download." : "\(failed) photos couldn't be opened."
            }
        }
    }

    /// Done (with an optional note) or close: the photos are already kept; they're released to upload.
    private func finish(askNote: Bool) {
        if taken.isEmpty { dismiss(); return }
        if askNote { showNote = true; return }
        let ids = taken
        Task { await photos.finishSession(ids, note: nil) }
        DS.Haptics.success()
        dismiss()
    }

    private var noteHint: String { mode.isQuote ? "Backyard too, gate code, slope…" : "What was done, anything to remember" }

    private var noteSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Note (optional)", text: $note, prompt: Text.dsPrompt(noteHint), axis: .vertical)
                        .lineLimit(2...5)
                } footer: {
                    Text(photos.saveToPhotos ? "\(taken.count) saved to Photos and to Lawn Bros. They upload in the background, even if you lose signal." : "\(taken.count) saved to Lawn Bros. They upload in the background, even if you lose signal.")
                }
            }
            .navigationTitle(mode.isQuote ? "Quote photos" : (noJob || job == nil ? "Photos" : LBJobPhotoLogic.label(job!)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back") { showNote = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let ids = taken, n = note
                        showNote = false
                        Task { await photos.finishSession(ids, note: n) }
                        DS.Haptics.success()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// The system camera in video mode, capped at `maxSeconds` (iOS 17-safe; the in-app camera does photos).
struct LBVideoRecorder: UIViewControllerRepresentable {
    let maxSeconds: Double
    /// Called once with the recorded file (nil when cancelled); the caller closes the recorder.
    let onDone: (URL?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.mediaTypes = ["public.movie"]
        c.cameraCaptureMode = .video
        c.videoMaximumDuration = maxSeconds
        c.videoQuality = .typeMedium
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: LBVideoRecorder
        init(_ parent: LBVideoRecorder) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.onDone(info[.mediaURL] as? URL)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onDone(nil)
        }
    }
}

// MARK: - Thumbnails and grids

/// One photo or video: local file while queued, else a signed URL. Shows an upload mark while queued.
struct LBPhotoThumb: View {
    let item: LBPhotoItem
    var size: CGFloat? = nil
    @State private var image: UIImage?
    @State private var failed = false
    @MainActor private var photos: LBJobPhotoStore { LBJobPhotoStore.shared }

    var body: some View {
        // A square: fixed when `size` is set, else as wide as the space. The picture fills it and is clipped.
        DS.Palette.raised
            .frame(width: size, height: size)
            .aspectRatio(1, contentMode: .fit)
            .overlay { content }
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if item.isPending {
                    Image(systemName: "icloud.and.arrow.up")
                        .font(DS.Typo.micro).foregroundStyle(.white)
                        .padding(DS.Space.xs).background(Color.black.opacity(0.5), in: Circle())
                        .padding(DS.Space.xs)
                        .accessibilityLabel("Waiting to upload")
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.kind.label + " " + (item.subject.label ?? "") + ", " + item.takenAt.formatted(date: .abbreviated, time: .shortened))
            .task(id: item.id) { await load() }
    }

    @ViewBuilder private var content: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if item.kind.isVideo {
                Image(systemName: "video").font(.title3.weight(DS.symbolWeight)).foregroundStyle(DS.Palette.secondary)
            } else if failed {
                Image(systemName: "photo").foregroundStyle(DS.Palette.secondary)
            } else {
                ProgressView()
            }
            if item.kind.isVideo, image != nil {
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white).shadow(radius: 2)
            }
        }
    }

    private func load() async {
        guard image == nil, !item.kind.isVideo else { return }
        guard let url = await photos.url(for: item) else { failed = true; return }
        if url.isFileURL {
            image = UIImage(contentsOfFile: url.path)
        } else if let loaded = try? await URLSession.shared.data(from: url) {
            image = UIImage(data: loaded.0)
        }
        failed = image == nil
    }
}

/// Before and After side by side, then the rest.
struct LBPhotoGroupGrid: View {
    let group: LBPhotoGroup
    var onOpen: (LBPhotoItem) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            ForEach(group.pairs) { pair in
                HStack(spacing: DS.Space.s) {
                    cell(pair.before, label: "Before")
                    cell(pair.after, label: "After")
                }
            }
            if !group.others.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: DS.Space.s)], spacing: DS.Space.s) {
                    ForEach(group.others) { item in
                        Button { onOpen(item) } label: { LBPhotoThumb(item: item) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, DS.Space.xs)
    }

    @ViewBuilder private func cell(_ item: LBPhotoItem?, label: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            if let item {
                Button { onOpen(item) } label: { LBPhotoThumb(item: item) }.buttonStyle(.plain)
            } else {
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .strokeBorder(DS.Palette.hairline, style: StrokeStyle(lineWidth: 1, dash: [4]))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { Text("No \(label.lowercased()) yet").font(DS.Typo.micro).foregroundStyle(DS.Palette.secondary) }
                    .accessibilityLabel("No \(label.lowercased()) photo yet")
            }
            Text(label).font(DS.Typo.micro).foregroundStyle(DS.Palette.secondary).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }
}

/// One photo, large, with its note; delete from here.
struct LBPhotoViewer: View {
    let item: LBPhotoItem
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @MainActor private var photos: LBJobPhotoStore { LBJobPhotoStore.shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    LBPhotoThumb(item: item)
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text(item.kind.label + (item.subject.label.map { " · " + $0 } ?? "")).font(DS.Typo.bodyEmphasis)
                        Text(item.takenAt.formatted(date: .abbreviated, time: .shortened)
                             + (item.isPending ? " · waiting to upload" : item.savedToComputer ? " · saved to your computer" : ""))
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        if let n = item.note, !n.isEmpty { Text(n).font(DS.Typo.body) }
                    }
                }
                .padding(DS.Space.m)
            }
            .dsScreen()
            .navigationTitle(item.kind.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                }
            }
            .confirmationDialog("Delete this from Lawn Bros? The copy in your Photos app stays.", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { if await photos.delete(item) { dismiss() } } }
            }
        }
    }
}

/// A job's photos inside its sheet: the pairs, and a button for the camera.
struct LBJobPhotosSection: View {
    let job: LBJob
    let accent: Color
    @State private var camera: LBCameraMode?
    @State private var viewing: LBPhotoItem?
    @MainActor private var photos: LBJobPhotoStore { LBJobPhotoStore.shared }

    var body: some View {
        let subject = LBJobPhotoLogic.subject(job)
        let group = photos.group(for: subject)
        Section {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                if let group { LBPhotoGroupGrid(group: group) { viewing = $0 } }
                Button { camera = .job(job) } label: {
                    Label(group == nil ? "Take before / after photos" : "Take more photos", systemImage: "camera")
                }
                .buttonStyle(.dsSecondary(accent, size: .small))
            }
            .fullScreenCover(item: $camera) { LBJobCameraFlow(mode: $0) }
            .sheet(item: $viewing) { LBPhotoViewer(item: $0) }
        } header: { SectionHeader(title: "Photos") } footer: {
            if let line = photos.queueLine { Text(line).font(DS.Typo.caption) }
        }
        .listRowBackground(DS.Palette.surface)
    }
}

/// Every job's photos, newest first (Lawn Bros → More → Job photos).
struct LBJobPhotosSheet: View {
    let accent: Color
    @Environment(LifeStore.self) private var store
    @State private var camera: LBCameraMode?
    @State private var viewing: LBPhotoItem?
    @MainActor private var photos: LBJobPhotoStore { LBJobPhotoStore.shared }
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        @Bindable var settings = photos
        let groups = photos.groups
        NavigationStack {
            List {
                if !photos.available {
                    Section {
                        Text("Photos are kept on this phone until the database update for job photos is applied, then they upload.")
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.warning)
                    }
                    .listRowBackground(DS.Palette.surface)
                } else if let e = photos.lastError {
                    Section {
                        Label(e, systemImage: "exclamationmark.icloud").font(DS.Typo.caption).foregroundStyle(DS.Palette.warning)
                    }
                    .listRowBackground(DS.Palette.surface)
                }
                if groups.isEmpty {
                    Section {
                        EmptyState(symbol: "camera", title: photos.loaded ? "No job photos yet" : "Loading photos",
                                   message: "Snap before and after photos of a job. They save to your phone and upload for your posting tasks.",
                                   actionTitle: "Take photos", action: { camera = .job(LBJobPhotoLogic.defaultJob(lb.jobs, today: lb.today)) })
                    }
                    .listRowBackground(DS.Palette.surface)
                }
                ForEach(groups) { g in
                    Section {
                        LBPhotoGroupGrid(group: g) { viewing = $0 }
                    } header: {
                        SectionHeader(title: [g.subject.label ?? "No job", g.subject.date.map { LawnBrosLogic.dayLabel($0) }].compactMap { $0 }.joined(separator: " · "))
                    }
                    .listRowBackground(DS.Palette.surface)
                }
                Section {
                    Toggle("Save to Photos", isOn: $settings.saveToPhotos)
                    Toggle("Put them in a \u{201C}Lawn Bros\u{201D} album", isOn: $settings.useAlbum)
                        .disabled(!settings.saveToPhotos)
                } footer: {
                    Text("Saving to Photos only adds pictures. The album needs full Photos access, which iOS asks for once when it's on.")
                }
                .listRowBackground(DS.Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .refreshable { await photos.reload(repo: store.repo) }
            .navigationTitle("Job photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Take photos", systemImage: "camera") { camera = .job(LBJobPhotoLogic.defaultJob(lb.jobs, today: lb.today)) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let line = photos.queueLine {
                    HStack(spacing: DS.Space.s) {
                        if photos.flushing { ProgressView().controlSize(.small) }
                        Text(line).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !photos.flushing && photos.available {
                            Button("Upload now") { Task { await photos.retryNow() } }
                                .font(DS.Typo.caption.weight(.semibold))
                                .frame(minHeight: DS.Layout.minTouch)
                                .accessibilityHint("Tries the photos saved on this phone again")
                        }
                    }
                    .padding(.horizontal, DS.Space.m).padding(.vertical, DS.Space.xs)
                    .frame(maxWidth: .infinity).background(.bar)
                    .accessibilityElement(children: .contain)
                }
            }
            .fullScreenCover(item: $camera) { LBJobCameraFlow(mode: $0) }
            .sheet(item: $viewing) { LBPhotoViewer(item: $0) }
        }
        .task { await photos.reload(repo: store.repo) }
    }
}
