import Foundation
import Observation
import Photos
import UIKit

/// Lawn Bros job photos (`lb_job_photos` + the private `lb-job-photos` bucket): the rows, and the upload queue on this
/// phone. A photo is safe the moment it's taken: it goes to Photos (when allowed) and into the queue folder
/// (file protection until first unlock, so it can still upload while locked) before anything is sent. The queue uploads oldest first, keeps going after a
/// failure only for other photos, and waits with a growing delay (5 s ... 10 min) before retrying one; it never
/// drops a photo it couldn't send. Until migration 39 is applied the table and bucket are missing: `available`
/// goes false and the photos stay queued here.
@Observable
@MainActor
final class LBJobPhotoStore {
    static let shared = LBJobPhotoStore()

    private(set) var photos: [LBJobPhoto] = []
    private(set) var queue: [LBPendingPhoto] = []
    private(set) var loaded = false
    /// False while the table / bucket don't exist yet (migration not applied).
    private(set) var available = true
    private(set) var lastError: String?
    private(set) var flushing = false
    /// Also save to the Photos app (on by default; the user asked for copies on the phone).
    var saveToPhotos: Bool = UserDefaults.standard.object(forKey: "lawnbros.photos.saveToPhotos") as? Bool ?? true {
        didSet { UserDefaults.standard.set(saveToPhotos, forKey: "lawnbros.photos.saveToPhotos") }
    }
    /// File them in a "Lawn Bros" album too. Albums need full Photos access, so this is opt-in.
    var useAlbum: Bool = UserDefaults.standard.bool(forKey: "lawnbros.photos.album") {
        didSet { UserDefaults.standard.set(useAlbum, forKey: "lawnbros.photos.album") }
    }

    @ObservationIgnored private var repo: LifeRepository?
    @ObservationIgnored private var signed: [String: (url: URL, at: Date)] = [:]
    @ObservationIgnored private var generation = 0
    /// A flush was asked for while one was running (a camera session just ended): run another pass after it.
    @ObservationIgnored private var again = false
    @ObservationIgnored private var againForced = false
    /// Wakes the queue when the next failed photo is due for a retry (it used to wait for the next app launch).
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?

    init() {
        queue = LBJobPhotoLogic.releasingStale(Self.loadQueue())
        // Back in the app: try what's queued right away (the network may have come back while away).
        activeObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.flush(force: true) }
        }
        watchNetwork()
    }

    /// Offline → online: send what's queued without waiting out the retry delay.
    private func watchNetwork() {
        withObservationTracking {
            _ = NetworkStatus.shared.isOnline
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.watchNetwork()
                if NetworkStatus.shared.isOnline { await self.flush(force: true) }
            }
        }
    }

    /// Sleeps until the next queued photo is due, then flushes (replaces any earlier wait).
    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = nil
        guard repo != nil, let wait = LBJobPhotoLogic.nextRetry(queue) else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(min(wait, 600) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    /// "Upload now" (Job photos screen): tries everything queued right away.
    func retryNow() async { await flush(force: true) }

    // MARK: Loading

    /// Loads the last 500 photos and sends anything queued. Nil (signed out) clears the rows (the queue stays).
    func reload(repo: LifeRepository?) async {
        guard let repo else { photos = []; loaded = false; self.repo = nil; return }
        if self.repo?.client !== repo.client { photos = []; loaded = false; signed = [:] }
        self.repo = repo
        generation += 1
        let g = generation
        do {
            let rows: [LBJobPhoto] = try await repo.get(LBJobPhotoLogic.table, [
                "select": "*", "order": "taken_at.desc,id.asc", "limit": "500",
            ])
            guard g == generation, self.repo?.client === repo.client else { return }
            photos = rows
            available = true
            loaded = true
            lastError = nil
        } catch APIError.http(let code, _) where (400..<500).contains(code) && code != 401 {
            guard g == generation else { return }
            available = false
            loaded = true
        } catch where ChatStore.isCancellation(error) {
        } catch {
            guard g == generation else { return }
            lastError = PlainError.message(error)
            loaded = true
        }
        await flush()
    }

    func reload() async { await reload(repo: repo) }

    // MARK: Taking photos

    /// Saves one photo: to Photos (when on), then into the queue (held while the camera stays open).
    /// Returns false only when it couldn't even be kept on this phone.
    @discardableResult
    func add(image: UIImage, subject: LBPhotoSubject, kind: LBPhotoKind, held: Bool = true) -> UUID? {
        guard let jpeg = Self.uploadJPEG(image) else { return nil }
        let id = UUID()
        let file = id.uuidString.lowercased() + ".jpg"
        guard Self.write(jpeg, file: file) else { return nil }
        queue.append(LBPendingPhoto(id: id, subject: subject, kind: kind, takenAt: Date(), file: file, contentType: "image/jpeg", held: held))
        persist()
        if saveToPhotos { LBPhotoLibrary.save(imageData: jpeg, album: useAlbum) }
        return id
    }

    /// Keeps a recorded quote video (copied into the queue folder).
    @discardableResult
    func add(videoAt url: URL, subject: LBPhotoSubject, held: Bool = true) -> UUID? {
        let id = UUID()
        let ext = url.pathExtension.lowercased() == "mp4" ? "mp4" : "mov"
        let file = id.uuidString.lowercased() + "." + ext
        guard let dest = Self.fileURL(file) else { return nil }
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            try? (dest as NSURL).setResourceValue(URLFileProtection.completeUntilFirstUserAuthentication, forKey: .fileProtectionKey)
        } catch {
            return nil
        }
        queue.append(LBPendingPhoto(id: id, subject: subject, kind: .quoteVideo, takenAt: Date(), file: file,
                                    contentType: ext == "mp4" ? "video/mp4" : "video/quicktime", held: held))
        persist()
        if saveToPhotos { LBPhotoLibrary.save(videoAt: dest, album: useAlbum) }
        return id
    }

    /// Removes a photo taken in this camera session before it's sent (the Photos copy stays).
    func discard(_ id: UUID) {
        guard let i = queue.firstIndex(where: { $0.id == id && !$0.uploaded }) else { return }
        Self.removeFile(queue[i].file)
        queue.remove(at: i)
        persist()
    }

    /// The camera session ended: the note goes on its photos and they're released to upload.
    func finishSession(_ ids: [UUID], note: String?) async {
        let n = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        for i in queue.indices where ids.contains(queue[i].id) {
            queue[i].held = false
            if let n, !n.isEmpty { queue[i].note = String(n.prefix(2000)) }
        }
        persist()
        await flush()
    }

    // MARK: Upload queue

    /// Sends what's due, oldest first. A photo that fails waits (5 s, 10 s ... 10 min); the others still go.
    /// `force` skips the wait (connection back, app opened, "Upload now"). Asked while a pass is running, it runs
    /// another pass right after, so photos released mid-upload don't wait for the next launch.
    func flush(force: Bool = false) async {
        guard let repo else { return }
        guard !flushing else {
            again = true
            againForced = againForced || force
            return
        }
        flushing = true
        var forced = force
        var sentAny = false
        repeat {
            again = false
            sentAny = await flushPass(repo: repo, force: forced) || sentAny
            forced = againForced
            againForced = false
        } while again && self.repo?.client === repo.client
        flushing = false
        // Sent ones show from the table now (only re-read when something went up).
        if sentAny, let rows: [LBJobPhoto] = try? await repo.get(LBJobPhotoLogic.table, ["select": "*", "order": "taken_at.desc,id.asc", "limit": "500"]) {
            photos = rows
        }
        scheduleRetry()
    }

    /// One pass over what's due. True when at least one photo was sent.
    private func flushPass(repo: LifeRepository, force: Bool) async -> Bool {
        guard let uid = await repo.client.userId else { return false }
        // Offline: nothing would get through, and failing would only grow the retry wait.
        guard NetworkStatus.shared.isOnline else { return false }
        var sentAny = false
        for item in LBJobPhotoLogic.due(queue, ignoringWait: force) {
            guard queue.contains(where: { $0.id == item.id }) else { continue }
            let path = LBJobPhotoLogic.storagePath(userId: uid, item)
            do {
                if !item.uploaded {
                    guard let url = Self.fileURL(item.file), let data = try? Data(contentsOf: url) else {
                        drop(item.id)   // the file is gone (nothing left to send)
                        continue
                    }
                    try await repo.client.upload(bucket: LBJobPhotoLogic.bucket, path: path, data: data, contentType: item.contentType)
                    mark(item.id) { $0.uploaded = true }
                }
                try await repo.client.rest("POST", LBJobPhotoLogic.table,
                                           query: [.init(name: "on_conflict", value: "id")],
                                           body: try JSONEncoder().encode([LBJobPhotoLogic.row(item, path: path)]),
                                           prefer: "resolution=ignore-duplicates,return=minimal")
                drop(item.id)
                sentAny = true
                available = true
                lastError = nil
            } catch APIError.http(let code, _) where code == 400 || code == 404 {
                // Table or bucket missing (migration 39 not applied yet): keep everything queued and stop.
                available = false
                mark(item.id) { $0.attempts += 1; $0.lastTry = Date() }
                break
            } catch where ChatStore.isCancellation(error) {
                break
            } catch {
                mark(item.id) { $0.attempts += 1; $0.lastTry = Date() }
                lastError = "Some photos couldn't upload yet. They're saved on this phone and will retry."
            }
        }
        return sentAny
    }

    private func mark(_ id: UUID, _ change: (inout LBPendingPhoto) -> Void) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        var item = queue[i]
        change(&item)
        queue[i] = item
        persist()
    }

    /// Done with a queued item (sent, or its file is gone): its local file goes too, after the grid has the row.
    private func drop(_ id: UUID) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        let file = queue[i].file
        queue.remove(at: i)
        persist()
        // Keep the local copy a while so thumbnails don't flicker; it's cleaned on the next launch.
        Self.markSent(file)
    }

    var queueLine: String? { LBJobPhotoLogic.queueLine(queue, online: NetworkStatus.shared.isOnline, available: available) }

    // MARK: Showing

    /// Everything for the grid (uploaded + queued), newest job first.
    var groups: [LBPhotoGroup] { LBJobPhotoLogic.groups(photos: photos, pending: queue) }

    func group(for subject: LBPhotoSubject) -> LBPhotoGroup? { groups.first { $0.key == subject.groupKey } }

    /// The photos of one job / lead, newest first.
    func items(for subject: LBPhotoSubject) -> [LBPhotoItem] {
        let key = subject.groupKey
        var out = photos.filter { $0.subject.groupKey == key }.map(LBPhotoItem.init)
        let have = Set(out.map(\.id))
        out += queue.filter { $0.subject.groupKey == key && !have.contains($0.id) }.map(LBPhotoItem.init)
        return out.sorted { $0.takenAt > $1.takenAt }
    }

    func photo(_ id: UUID) -> LBJobPhoto? { photos.first { $0.id == id } }

    /// A URL to show a photo: its local file while queued (or just sent), else a signed URL (cached ~50 min).
    func url(for item: LBPhotoItem) async -> URL? {
        if let f = item.pendingFile, let u = Self.fileURL(f), FileManager.default.fileExists(atPath: u.path) { return u }
        if let u = Self.sentURL(item.id), FileManager.default.fileExists(atPath: u.path) { return u }
        guard let path = item.storagePath else { return nil }
        return await signedURL(path)
    }

    func signedURL(_ path: String) async -> URL? {
        if let s = signed[path], Date().timeIntervalSince(s.at) < 3000 { return s.url }
        guard let client = repo?.client, let url = try? await client.signedURL(bucket: LBJobPhotoLogic.bucket, path: path) else { return nil }
        signed[path] = (url, Date())
        return url
    }

    /// Local file (queued or recently sent) for the AI quote, else downloads through a signed URL.
    func data(for item: LBPhotoItem) async -> Data? {
        if let f = item.pendingFile, let u = Self.fileURL(f), let d = try? Data(contentsOf: u) { return d }
        if let u = Self.sentURL(item.id), let d = try? Data(contentsOf: u) { return d }
        guard let path = item.storagePath, let url = await signedURL(path) else { return nil }
        return try? await URLSession.shared.data(from: url).0
    }

    /// A local file URL for a video (queued, recently sent, or downloaded to a temporary file).
    func localVideoURL(for item: LBPhotoItem) async -> URL? {
        if let f = item.pendingFile, let u = Self.fileURL(f), FileManager.default.fileExists(atPath: u.path) { return u }
        if let u = Self.sentURL(item.id), FileManager.default.fileExists(atPath: u.path) { return u }
        guard let path = item.storagePath, let url = await signedURL(path),
              let download = try? await URLSession.shared.download(from: url) else { return nil }
        let tmp = download.0
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(item.id.uuidString + "." + ((path as NSString).pathExtension.nilIfEmpty ?? "mov"))
        try? FileManager.default.removeItem(at: dest)
        return (try? FileManager.default.moveItem(at: tmp, to: dest)) != nil ? dest : nil
    }

    /// Deletes a photo: its row first (so nothing points at a missing file), then the file. The Photos copy stays.
    func delete(_ item: LBPhotoItem) async -> Bool {
        if item.isPending {
            discard(item.id)
            return true
        }
        guard let repo else { return false }
        do {
            try await repo.delete(LBJobPhotoLogic.table, id: item.id)
        } catch {
            lastError = PlainError.message(error)
            return false
        }
        if let p = item.storagePath { try? await repo.client.removeObject(bucket: LBJobPhotoLogic.bucket, path: p) }
        photos.removeAll { $0.id == item.id }
        return true
    }

    // MARK: Files

    /// The photo scaled to 2000 px on the long side, as JPEG.
    nonisolated static func uploadJPEG(_ image: UIImage) -> Data? {
        jpeg(image, longEdge: LBJobPhotoLogic.uploadLongEdge, quality: 0.8)
    }

    nonisolated static func jpeg(_ image: UIImage, longEdge: Double, quality: CGFloat) -> Data? {
        let s = LBJobPhotoLogic.scaledSize(width: Double(image.size.width), height: Double(image.size.height), maxLong: longEdge)
        guard s.width > 0, s.height > 0 else { return nil }
        let size = CGSize(width: s.width, height: s.height)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return scaled.jpegData(compressionQuality: quality)
    }

    private static var folder: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("LawnBrosPhotoQueue", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func fileURL(_ file: String) -> URL? {
        guard !file.contains("/"), !file.isEmpty else { return nil }
        return folder?.appendingPathComponent(file)
    }

    private static func sentFolder() -> URL? {
        guard let dir = folder?.appendingPathComponent("sent", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A sent photo's local copy (kept until the next launch's cleanup, then shown through signed URLs).
    static func sentURL(_ id: UUID) -> URL? {
        guard let dir = sentFolder() else { return nil }
        let base = id.uuidString.lowercased()
        for ext in ["jpg", "mov", "mp4"] {
            let u = dir.appendingPathComponent(base + "." + ext)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    private static func markSent(_ file: String) {
        guard let from = fileURL(file), let dir = sentFolder() else { return }
        let to = dir.appendingPathComponent(file)
        try? FileManager.default.removeItem(at: to)
        try? FileManager.default.moveItem(at: from, to: to)
    }

    private static func write(_ data: Data, file: String) -> Bool {
        guard let u = fileURL(file) else { return false }
        return (try? data.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }

    private static func removeFile(_ file: String) {
        if let u = fileURL(file) { try? FileManager.default.removeItem(at: u) }
    }

    private static var queueFile: URL? { folder?.appendingPathComponent("queue.json") }

    private static func loadQueue() -> [LBPendingPhoto] {
        // Local copies of photos sent before this launch aren't needed any more.
        if let dir = sentFolder() { try? FileManager.default.removeItem(at: dir) }
        guard let u = queueFile, let data = try? Data(contentsOf: u) else { return [] }
        let list = (try? JSONDecoder().decode([LBPendingPhoto].self, from: data)) ?? []
        // Entries whose file is gone can't be sent.
        return list.filter { p in fileURL(p.file).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    }

    private func persist() {
        guard let u = Self.queueFile, let data = try? JSONEncoder().encode(queue) else { return }
        try? data.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// Saves to the Photos app. Add-only access by default (it can't read the library); with the album option on it
/// asks for full access once, to find or make the "Lawn Bros" album.
enum LBPhotoLibrary {
    static let albumName = "Lawn Bros"

    /// Holds a value set inside a Photos change block.
    private final class Box: @unchecked Sendable { var id: String? }

    static func save(imageData: Data, album: Bool) {
        Task {
            await perform(album: album) {
                let r = PHAssetCreationRequest.forAsset()
                r.addResource(with: .photo, data: imageData, options: nil)
                return r.placeholderForCreatedAsset
            }
        }
    }

    static func save(videoAt url: URL, album: Bool) {
        Task {
            await perform(album: album) { PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)?.placeholderForCreatedAsset }
        }
    }

    /// Runs one creation in a change block; adds it to the album when allowed. Failures are quiet: the photo is
    /// still in the app's queue.
    private static func perform(album: Bool, _ create: @escaping () -> PHObjectPlaceholder?) async {
        let level: PHAccessLevel = album ? .readWrite : .addOnly
        var status = PHPhotoLibrary.authorizationStatus(for: level)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: level) }
        guard status == .authorized || status == .limited else { return }
        let collection: PHAssetCollection? = album && status == .authorized ? await albumCollection() : nil
        try? await PHPhotoLibrary.shared().performChanges {
            guard let placeholder = create() else { return }
            if let collection, let req = PHAssetCollectionChangeRequest(for: collection) {
                req.addAssets([placeholder] as NSArray)
            }
        }
    }

    /// The "Lawn Bros" album, made the first time.
    private static func albumCollection() async -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", albumName)
        if let found = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject { return found }
        let box = Box()
        try? await PHPhotoLibrary.shared().performChanges {
            box.id = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName).placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let id = box.id else { return nil }
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }
}
