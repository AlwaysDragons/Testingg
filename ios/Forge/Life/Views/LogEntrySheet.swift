import PhotosUI
import SwiftUI
import UIKit

/// Log a note, a number with a unit and/or a photo (kept on this device). A number is also saved as a metric, so it shows up in Charts.
/// With `editing`, edits or deletes an existing log (its note and date; a number already charted stays as it is).
struct LogEntrySheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let area: Area
    var editing: LogEntry? = nil

    @State private var note = ""
    @State private var number = ""
    @State private var unit = ""
    @State private var metricName = ""
    @State private var date = Date()
    @State private var saving = false
    @State private var confirmDelete = false
    @State private var loaded = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var photo: Data?

    private var parsed: Double? { Double(number.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }
    private var trimmedNote: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// "Waist size" → "waist_size": the stored metric name.
    private var metricKey: String {
        let base = metricName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return base.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: "_")
    }
    /// Names already charted in this area, to pick from.
    private var knownMetrics: [String] { Array(Set(store.metrics(in: area).filter { $0.source == "manual" }.map(\.name))).sorted() }

    private var canSave: Bool {
        if saving { return false }
        if editing != nil { return !trimmedNote.isEmpty && (trimmedNote != (editing?.note ?? "") || date != editing?.loggedAt) }
        if !number.isEmpty { return parsed != nil && !metricKey.isEmpty }
        return !trimmedNote.isEmpty || photo != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Note") {
                    TextField("What happened?", text: $note, prompt: Text.dsPrompt("What happened?"), axis: .vertical)
                        .lineLimit(1...6)
                }
                .listRowBackground(DS.Palette.surface)
                if editing == nil {
                    Section {
                        HStack {
                            TextField("Number", text: $number, prompt: Text.dsPrompt("Number")).keyboardType(.decimalPad)
                            TextField("Unit", text: $unit, prompt: Text.dsPrompt("Unit"))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .multilineTextAlignment(.trailing)
                        }
                        if !number.isEmpty {
                            TextField("Chart name, e.g. Sleep quality", text: $metricName, prompt: Text.dsPrompt("Chart name, e.g. Sleep quality"))
                            if !knownMetrics.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: DS.Space.s) {
                                        ForEach(knownMetrics, id: \.self) { m in
                                            Button(MetricNames.name(m)) { pick(m) }
                                                .buttonStyle(.bordered)
                                        }
                                    }
                                }
                            }
                        }
                    } header: { Text("Number (optional)") } footer: { Text("Numbers show up in Charts.") }
                    .listRowBackground(DS.Palette.surface)
                    Section {
                        if let photo, let img = UIImage(data: photo) {
                            photoView(Image(uiImage: img))
                            Button("Remove photo", role: .destructive) { self.photo = nil; pickedItem = nil }
                        } else {
                            PhotosPicker(selection: $pickedItem, matching: .images) { Label("Add photo", systemImage: "photo") }
                        }
                    } footer: { Text("Photos stay on this device.") }
                    .listRowBackground(DS.Palette.surface)
                } else if let e = editing, let url = LogPhotos.url(for: e), let img = UIImage(contentsOfFile: url.path) {
                    Section { photoView(Image(uiImage: img)) }.listRowBackground(DS.Palette.surface)
                }
                Section {
                    DatePicker("When", selection: $date, in: ...Date())
                }
                .listRowBackground(DS.Palette.surface)
                if let e = store.lastError, saving == false, loaded {
                    Section { Text(e).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                }
                if editing != nil {
                    Section {
                        Button("Delete log", role: .destructive) { confirmDelete = true }
                    }
                    .listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle(editing == nil ? "Log" : "Edit log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!canSave) }
            }
            .confirmationDialog("Delete this log?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { delete() }
            }
            .onAppear(perform: load)
            .onChange(of: pickedItem) { _, new in Task { await loadPhoto(new) } }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() {
        guard !loaded else { return }
        if let e = editing {
            note = e.note ?? ""
            date = e.loggedAt
        }
        store.lastError = nil
        loaded = true
    }

    private func photoView(_ image: Image) -> some View {
        image.resizable().scaledToFit()
            .frame(maxHeight: 240)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            .accessibilityLabel("Photo")
    }

    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let data = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
        photo = img.jpegData(compressionQuality: 0.7)
    }

    /// Picks a known metric and prefills its last unit.
    private func pick(_ m: String) {
        metricName = MetricNames.name(m)
        if let u = store.metrics(in: area).filter({ $0.name == m }).max(by: { $0.recordedAt < $1.recordedAt })?.unit { unit = u }
    }

    private func save() {
        guard canSave else { return }
        saving = true
        let n = trimmedNote, at = date, area = area
        Task {
            var ok = true
            if let e = editing {
                ok = await store.perform { try await $0.patch("logs", id: e.id, ["note": .string(n), "logged_at": .of(at)]) }
                await store.reload(["logs"])
            } else {
                var data: JSONValue = .emptyObject
                if let v = parsed, !metricKey.isEmpty {
                    let key = metricKey
                    let u = unit.trimmingCharacters(in: .whitespaces)
                    ok = await store.perform { try await $0.addMetric(areaId: area.id, name: key, value: v, unit: u.isEmpty ? nil : u, at: at) }
                    await store.reload(["metrics"])
                    data = JSONValue.emptyObject.setting("metric", .string(key)).setting("value", .number(v)).setting("unit", u.isEmpty ? .null : .string(u))
                    if ok { number = "" }   // a retry won't chart it twice
                }
                var photoName: String?
                if ok, let photo {
                    photoName = LogPhotos.save(photo)
                    if let photoName { data = data.setting(LogPhotos.key, .string(photoName)) }
                    else { store.lastError = "Couldn't save the photo on this device."; ok = false }
                }
                if ok {
                    let text = n.isEmpty ? nil : n
                    ok = await store.perform { try await $0.addLog(areaId: area.id, note: text, data: data, at: at) }
                    await store.reload(["logs"])
                    if !ok { LogPhotos.remove(photoName) }   // no orphaned file
                }
            }
            saving = false
            if ok { DS.Haptics.success(); dismiss() }
        }
    }

    private func delete() {
        guard let e = editing else { return }
        Task {
            let ok = await store.perform { try await $0.deleteLog(e.id) }
            await store.reload(["logs"])
            if ok { LogPhotos.remove(LogPhotos.name(e)); dismiss() }
        }
    }
}
