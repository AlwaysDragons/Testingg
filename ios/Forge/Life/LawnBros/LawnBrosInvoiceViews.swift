import PhotosUI
import SwiftUI
import UIKit

// Photo invoice / receipt for one job: before and after photos (camera or library, kept on this
// phone), the job's line(s) and price, paid or not, a note, then a one-page PDF or image to share.
// Nothing is sent from here: the share sheet is where the user picks Messages, Mail, etc.

extension LBInvoiceStore.Slot: Identifiable {
    var id: String { rawValue }
    var label: String { self == .before ? "Before" : "After" }
}

struct LBInvoiceSheet: View {
    let jobId: String
    let accent: Color

    @State private var loaded = false
    @State private var number = ""
    @State private var issued = ""
    @State private var lines: [LBInvoiceLine] = []
    @State private var paid = false
    @State private var note = ""
    @State private var before: UIImage?
    @State private var after: UIImage?
    @State private var photoVersion = 0

    @State private var cameraSlot: LBInvoiceStore.Slot?
    /// The slot the library picker fills (kept after the picker closes, until the photo loads).
    @State private var librarySlot: LBInvoiceStore.Slot?
    @State private var showLibrary = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var preview: UIImage?
    @State private var pdfURL: URL?
    @State private var imageURL: URL?
    @State private var photoError: String?

    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }
    @MainActor private var store: LBInvoiceStore { LBInvoiceStore.shared }

    private struct RenderKey: Equatable {
        var lines: [LBInvoiceLine]
        var paid: Bool
        var note: String
        var photos: Int
        var job: LBJob?
    }

    var body: some View {
        NavigationStack {
            if let job = lb.job(jobId) {
                content(job)
                    .lbSheet(paid ? "Receipt" : "Invoice")
                    .onAppear { load(job) }
                    .task(id: RenderKey(lines: lines, paid: paid, note: note, photos: photoVersion, job: job)) {
                        guard loaded else { return }
                        try? await Task.sleep(nanoseconds: 250_000_000)   // let typing settle
                        if Task.isCancelled { return }
                        saveRecord()
                        render(job)
                    }
            } else {
                EmptyState(symbol: "doc.text", title: "Job not found", message: "It may have been deleted on another device.")
                    .lbSheet("Invoice")
            }
        }
    }

    // MARK: Content

    private func content(_ job: LBJob) -> some View {
        List {
            Section {
                photoRow(.before, image: before)
                photoRow(.after, image: after)
            } header: { SectionHeader(title: "Photos") } footer: {
                if let photoError { Text(photoError).foregroundStyle(DS.Palette.critical) } else { Text("Photos stay on this phone.") }
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                ForEach($lines) { $l in
                    HStack(spacing: DS.Space.s) {
                        TextField("Item", text: $l.name)
                        TextField("0", value: $l.unitPrice, format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(maxWidth: 96)
                    }
                }
                .onDelete { lines.remove(atOffsets: $0) }
                Button { lines.append(LBInvoiceLine(name: "", unitPrice: 0)) } label: { Label("Add line", systemImage: "plus") }
            } header: { SectionHeader(title: "Lines") } footer: {
                Text("Total \(LBInvoiceLogic.money(LBInvoiceLogic.total(lines))). Changes here stay on the invoice; the job's price isn't changed.")
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                Toggle("Paid", isOn: $paid)
                TextField("Note (optional)", text: $note, axis: .vertical).lineLimit(1...4)
            } footer: {
                Text("\(number) · paid makes it a receipt.")
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                if let preview {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                        .accessibilityLabel("\(paid ? "Receipt" : "Invoice") preview")
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                if let pdfURL {
                    ShareLink(item: pdfURL) { Label("Share PDF", systemImage: "square.and.arrow.up") }
                        .buttonStyle(PrimaryButtonStyle(accent: accent))
                        .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.m, bottom: DS.Space.s, trailing: DS.Space.m))
                }
                if let imageURL {
                    ShareLink(item: imageURL) { Label("Share as image", systemImage: "photo") }
                }
            } header: { SectionHeader(title: "Preview") } footer: {
                Text("You choose where it goes. Nothing is sent automatically.")
            }
            .listRowBackground(DS.Palette.surface)
        }
        .fullScreenCover(item: $cameraSlot) { slot in
            LBInvoiceCamera { img in setPhoto(img, slot: slot, job: job) }
                .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showLibrary, selection: $pickedItem, matching: .images)
        .onChange(of: pickedItem) { _, item in
            guard let item, let slot = librarySlot else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    setPhoto(img, slot: slot, job: job)
                } else {
                    photoError = "Couldn't load that photo."
                }
                pickedItem = nil
            }
        }
    }

    private func photoRow(_ slot: LBInvoiceStore.Slot, image: UIImage?) -> some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take photo", systemImage: "camera") { cameraSlot = slot }
            }
            Button("Choose from library", systemImage: "photo.on.rectangle") { librarySlot = slot; showLibrary = true }
            if image != nil {
                Button("Remove", systemImage: "trash", role: .destructive) {
                    store.removePhoto(jobId, slot)
                    if slot == .before { before = nil } else { after = nil }
                    photoVersion += 1
                }
            }
        } label: {
            HStack(spacing: DS.Space.m) {
                ZStack {
                    DS.Palette.raised
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Image(systemName: "camera").fontWeight(DS.symbolWeight).foregroundStyle(DS.Palette.secondary)
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
                ListRow(title: slot.label, subtitle: image == nil ? "Add a photo" : "Tap to replace")
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(slot.label) photo, \(image == nil ? "none" : "added")")
    }

    // MARK: Actions

    private func load(_ job: LBJob) {
        guard !loaded else { return }
        let r = store.record(for: job, today: lb.today)
        number = r.number
        issued = r.issued
        lines = r.lines
        paid = r.paid
        note = r.note
        before = store.photo(jobId, .before)
        after = store.photo(jobId, .after)
        loaded = true
        render(job)
    }

    private func saveRecord() {
        store.save(LBInvoiceRecord(number: number, issued: issued, lines: lines, paid: paid, note: note), jobId: jobId)
    }

    private func setPhoto(_ img: UIImage, slot: LBInvoiceStore.Slot, job: LBJob) {
        photoError = nil
        guard store.setPhoto(img, jobId: jobId, slot: slot) else {
            photoError = "Couldn't save the photo on this phone."
            return
        }
        let saved = store.photo(jobId, slot)
        if slot == .before { before = saved } else { after = saved }
        photoVersion += 1
    }

    private func render(_ job: LBJob) {
        let record = LBInvoiceRecord(number: number, issued: issued, lines: lines, paid: paid, note: note)
        let doc = LBInvoiceLogic.document(job: job, record: record)
        let image = LBInvoiceRenderer.image(doc, before: before, after: after)
        let pdf = LBInvoiceRenderer.pdf(doc, before: before, after: after)
        preview = image
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LawnBrosInvoice", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pu = dir.appendingPathComponent(LBInvoiceLogic.fileName(doc, ext: "pdf"))
        let iu = dir.appendingPathComponent(LBInvoiceLogic.fileName(doc, ext: "jpg"))
        pdfURL = (try? pdf.write(to: pu, options: .atomic)) != nil ? pu : nil
        if let data = image.jpegData(compressionQuality: 0.85), (try? data.write(to: iu, options: .atomic)) != nil {
            imageURL = iu
        } else {
            imageURL = nil
        }
    }
}

// MARK: - Camera

/// The system camera, in the app (UIImagePickerController). Returns the photo, then closes.
struct LBInvoiceCamera: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage, close: { dismiss() }) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage) -> Void
        let close: () -> Void
        init(onImage: @escaping (UIImage) -> Void, close: @escaping () -> Void) {
            self.onImage = onImage
            self.close = close
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { onImage(img) }
            close()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { close() }
    }
}
