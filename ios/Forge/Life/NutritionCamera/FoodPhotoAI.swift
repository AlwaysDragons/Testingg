import Foundation
import UIKit

/// Sends a food photo to Claude and returns the raw reply text (parsed by `FoodPhotoEstimate.parse`).
/// No server change: with the user's own Claude key (Settings → API keys) it calls the Messages API
/// directly, so nothing lands in chat history and no tools run. Without a key on this device it asks
/// the assistant endpoint (which accepts photos) in a dedicated "Food photos" chat, told to reply with
/// JSON only and call no tools. Its device actions are ignored.
enum FoodPhotoAI {
    enum Failure: Error, Equatable {
        case notSetUp
    }

    static let threadKey = "foodPhoto.threadId"

    @MainActor
    static func estimate(jpeg: Data, claudeKey: String, model: String, supabase: SupabaseClient?) async throws -> String {
        let key = claudeKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { return try await direct(jpeg: jpeg, apiKey: key, model: model) }
        guard let supabase else { throw Failure.notSetUp }
        let thread = await foodThread(supabase)
        let reply = try await AgentClient(supabase: supabase).send(FoodPhotoEstimate.instruction, threadId: thread, image: jpeg)
        return reply.reply
    }

    /// The Messages API with an image block. Same headers and error shape as `ClaudeClient`.
    static func direct(jpeg: Data, apiKey: String, model: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 800,
            "system": "You estimate nutrition from food photos. You reply with a single JSON object only.",
            "messages": [[
                "role": "user",
                "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]],
                    ["type": "text", "text": FoodPhotoEstimate.instruction],
                ] as [[String: Any]],
            ]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw APIError.http(code, String(decoding: data, as: UTF8.self)) }
        struct Response: Decodable {
            struct Block: Decodable { let type: String; let text: String? }
            let content: [Block]
        }
        let text = try JSONDecoder().decode(Response.self, from: data).content.compactMap(\.text).joined(separator: "\n")
        guard !text.isEmpty else { throw APIError.badResponse }
        return text
    }

    /// A chat thread just for food photos, so estimates don't fill the main chat. Created once; nil
    /// (the default chat) if threads aren't available on this server.
    @MainActor
    static func foodThread(_ supabase: SupabaseClient) async -> UUID? {
        if let s = UserDefaults.standard.string(forKey: threadKey), let id = UUID(uuidString: s) { return id }
        let id = UUID()
        do {
            let _: ChatThread = try await LifeRepository(client: supabase).insert("chat_threads", [
                "id": .of(id), "title": .string("Food photos"),
            ])
        } catch {
            return nil
        }
        UserDefaults.standard.set(id.uuidString, forKey: threadKey)
        return id
    }

    /// A short message for a failed request.
    @MainActor
    static func friendly(_ error: Error) -> String {
        if let f = error as? Failure, f == .notSetUp { return "Add your Claude key in Settings → API keys, or sign in, to estimate from a photo." }
        if case APIError.http(let code, _) = error, code == 401 { return "Your Claude API key was rejected. Check it in Settings → API keys." }
        return ChatStore.friendly(error)
    }

    /// The photo scaled to at most 1568 px on the long side (what Claude reads at full detail), as JPEG.
    static func jpeg(_ data: Data) -> Data? {
        guard let img = UIImage(data: data) else { return nil }
        return jpeg(img)
    }

    static func jpeg(_ img: UIImage) -> Data? {
        let long = max(img.size.width, img.size.height)
        guard long > 0 else { return nil }
        let scale = min(1, 1568 / long)
        let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        return scaled.jpegData(compressionQuality: 0.7)
    }
}
