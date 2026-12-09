import Foundation

private struct YouTubeOEmbedResponse: Decodable {
    let title: String?
    let authorName: String?
    let authorUrl: String?
    let thumbnailUrl: String?

    private enum CodingKeys: String, CodingKey {
        case title
        case authorName = "author_name"
        case authorUrl = "author_url"
        case thumbnailUrl = "thumbnail_url"
    }
}

/// Resolves YouTube URLs / video IDs directly via YouTube's public oEmbed endpoint (replaces server.ts /api/youtube/info).
public final class YouTubeMetadataService: Sendable {
    private let loader: any HTTPDataLoader
    private let timeoutSeconds: TimeInterval

    public init(
        loader: any HTTPDataLoader = URLSessionHTTPDataLoader(),
        timeoutSeconds: TimeInterval = 3.0
    ) {
        self.loader = loader
        self.timeoutSeconds = timeoutSeconds
    }

    public func resolveTrack(
        from rawInput: String,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async throws -> Track {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let videoId = YouTubeIDExtractor.extract(from: trimmed) else {
            throw YouTubeServiceError.invalidVideoURL
        }

        let canonicalURL = "https://www.youtube.com/watch?v=\(videoId)"
        var title = ""
        var author = ""
        var thumbnailUrl = "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"
        let defaultDurationSeconds: Double = 240

        var components = URLComponents(string: "https://www.youtube.com/oembed")
        components?.queryItems = [
            URLQueryItem(name: "url", value: canonicalURL),
            URLQueryItem(name: "format", value: "json")
        ]

        if let oembedURL = components?.url {
            var request = URLRequest(url: oembedURL, timeoutInterval: timeoutSeconds)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")

            if let (data, response) = try? await loader.data(for: request),
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let decoded = try? JSONDecoder().decode(YouTubeOEmbedResponse.self, from: data) {
                if let t = decoded.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                    title = t
                }
                if let a = decoded.authorName?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty {
                    author = a
                }
                if let thumb = decoded.thumbnailUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !thumb.isEmpty {
                    thumbnailUrl = thumb
                }
            }
        }

        if title.isEmpty {
            title = "Sesión de Audio YouTube (\(videoId))"
        }
        if author.isEmpty {
            author = "YouTube Audio Stream"
        }

        return Track(
            videoId: videoId,
            url: canonicalURL,
            title: title,
            author: author,
            durationSeconds: defaultDurationSeconds,
            thumbnailUrl: thumbnailUrl,
            addedAt: nowMs
        )
    }
}
