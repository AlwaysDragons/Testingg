import Foundation

// 30-second song previews from the iTunes Search API (free, no key, no sign-in). Claude Duet sends song titles
// (and a Spotify id when it has one), but Spotify previews are often missing, so the app looks each song up here
// once and saves the preview URL back into the show's songs.

enum ITunesPreview {
    /// https://itunes.apple.com/search?term=<artist song>&entity=song&limit=1
    static func searchURL(artist: String, song: String) -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/search")
        c?.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(song)".trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        // URLComponents leaves "+" alone, and the search API reads it as a space ("Florence + the Machine").
        let encoded = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c?.percentEncodedQuery = encoded
        return c?.url
    }

    private struct Response: Decodable {
        struct Result: Decodable { let previewUrl: String? }
        let results: [Result]?
    }

    /// The first https preview URL in a search response, or nil (no match, no preview, not JSON).
    static func previewURL(from data: Data) -> String? {
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return (r.results ?? []).compactMap { $0.previewUrl }.first(where: { $0.lowercased().hasPrefix("https://") })
    }

    /// Looks a song up. Nil when nothing was found or the network failed.
    static func lookup(artist: String, song: String, session: URLSession = .shared) async -> String? {
        guard let url = searchURL(artist: artist, song: song) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let result = try? await session.data(for: req),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return previewURL(from: result.0)
    }
}
