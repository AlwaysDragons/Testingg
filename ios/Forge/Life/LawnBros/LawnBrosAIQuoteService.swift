import AVFoundation
import Foundation
import UIKit

/// Sends a lead's quote photos (up to 8, spread across the session) plus frames pulled from the latest quote video
/// (5, on this phone) to the ai-agent function (`mode: lawnbros_quote`) and returns its quote. Pictures go at
/// 1024 px; nothing is stored by the request and nothing is sent to the customer.
enum LBAIQuoteService {
    enum Failure: Error { case notSignedIn, noPictures, server(String) }

    @MainActor
    static func quote(for subject: LBQuoteSubjectInfo, store: LBJobPhotoStore, supabase: SupabaseClient?) async throws -> LBAIQuote {
        guard let supabase else { throw Failure.notSignedIn }
        let items = store.items(for: subject.photoSubject)
        let photos = items.filter { $0.kind == .quote }.sorted { $0.takenAt < $1.takenAt }
        var images: [Data] = []
        for i in LBJobPhotoLogic.spreadPicks(count: photos.count) {
            if let d = await store.data(for: photos[i]), let img = UIImage(data: d), let small = small(img) { images.append(small) }
        }
        var frames: [Data] = []
        if let video = items.filter({ $0.kind == .quoteVideo }).max(by: { $0.takenAt < $1.takenAt }),
           let url = await store.localVideoURL(for: video) {
            frames = await videoFrames(url)
        }
        guard !(images.isEmpty && frames.isEmpty) else { throw Failure.noPictures }
        let all = images + frames
        let lead = LBAIQuoteLogic.leadParams(subject, photoCount: images.count, videoFrames: frames.count, today: LawnBrosLogic.day(Date()))
        let body: [String: JSONValue] = [
            "mode": .string("lawnbros_quote"),
            "params": .object(["lead": .object(lead)]),
            "images": .array(all.map { .object(["media_type": .string("image/jpeg"), "data": .string($0.base64EncodedString())]) }),
        ]
        let data: Data
        do {
            data = try await supabase.invoke("ai-agent", body: try JSONEncoder().encode(body), timeout: 150, headers: AgentClient.keyHeader)
        } catch APIError.http(_, let text) {
            struct Err: Decodable { var error: String? }
            let code = (try? JSONDecoder().decode(Err.self, from: Data(text.utf8)))?.error ?? ""
            throw Failure.server(code)
        }
        struct Reply: Decodable { var quote: LBAIQuote }
        return try LifeCoding.decoder.decode(Reply.self, from: data).quote
    }

    /// Short words for any failure.
    static func friendly(_ error: Error) -> String {
        switch error {
        case Failure.notSignedIn: return "Sign in (Settings → Cloud sync) to get an AI quote."
        case Failure.noPictures: return "Take a quote photo or video first."
        case Failure.server(let code): return LBAIQuoteLogic.friendly(code: code)
        default: return LBAIQuoteLogic.friendly(code: "")
        }
    }

    static func small(_ img: UIImage) -> Data? {
        LBJobPhotoStore.jpeg(img, longEdge: LBJobPhotoLogic.aiLongEdge, quality: 0.7)
    }

    /// Frames spread across the video, as small JPEGs.
    static func videoFrames(_ url: URL) async -> [Data] {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return [] }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: LBJobPhotoLogic.aiLongEdge, height: LBJobPhotoLogic.aiLongEdge)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        var out: [Data] = []
        for t in LBJobPhotoLogic.frameTimes(duration: duration.seconds) {
            guard let frame = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { continue }
            if let d = small(UIImage(cgImage: frame.image)) { out.append(d) }
        }
        return out
    }
}
