import Foundation

/// Resolves YouTube channels (by UC channel ID, @handle, URL, or display name) and fetches their
/// recent episodes directly from YouTube's public XML RSS feed (replaces server.ts /api/youtube/channel/feed).
public final class YouTubeChannelFeedService: Sendable {
    private let loader: any HTTPDataLoader
    private let timeoutSeconds: TimeInterval
    private let maxEpisodes: Int

    private static let knownChannelIDs: [String: String] = [
        "chillhop": "UCOxqgCwgOqC2lMqC5PYz_Dg",
        "chillhop-music": "UCOxqgCwgOqC2lMqC5PYz_Dg",
        "chillhopmusic": "UCOxqgCwgOqC2lMqC5PYz_Dg",
        "lofi-girl": "UCSJ4gkVC6NrvII8umztf0Ow",
        "lofigirl": "UCSJ4gkVC6NrvII8umztf0Ow"
    ]

    public init(
        loader: any HTTPDataLoader = URLSessionHTTPDataLoader(),
        timeoutSeconds: TimeInterval = 4.0,
        maxEpisodes: Int = 10
    ) {
        self.loader = loader
        self.timeoutSeconds = timeoutSeconds
        self.maxEpisodes = maxEpisodes
    }

    public func resolveChannelFeed(
        query rawQueryInput: String,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async throws -> SubscribedChannel {
        let rawQuery = rawQueryInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawQuery.isEmpty else {
            throw YouTubeServiceError.emptyChannelQuery
        }

        let cleanName = Self.normalizeChannelQuery(rawQuery)
        let displayTitle = cleanName.hasPrefix("@") ? String(cleanName.dropFirst()) : cleanName
        let slug = Self.slugify(displayTitle)

        var channelId = Self.resolveStaticChannelID(cleanName: cleanName, slug: slug)

        // If not a direct UC... ID or known channel, attempt live @handle / channel page HTML resolution
        if !Self.isCanonicalChannelID(channelId) {
            if let liveID = await resolveLiveChannelID(rawQuery: rawQuery, cleanName: cleanName) {
                channelId = liveID
            }
        }

        var resolvedName = displayTitle
        var resolvedHandle = cleanName.hasPrefix("@")
            ? cleanName
            : "@\(displayTitle.replacingOccurrences(of: " ", with: ""))"
        var avatarUrl = ""
        var episodes: [ChannelEpisode] = []

        // Attempt A: Public YouTube XML RSS feed
        if Self.isCanonicalChannelID(channelId),
           let encodedID = channelId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let rssURL = URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(encodedID)") {
            var request = URLRequest(url: rssURL, timeoutInterval: timeoutSeconds)
            request.httpMethod = "GET"
            request.setValue("application/atom+xml, application/xml, text/xml", forHTTPHeaderField: "Accept")

            if let (data, response) = try? await loader.data(for: request),
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode) {
                let parsed = YouTubeRSSParser.parse(
                    data: data,
                    channelId: channelId,
                    fallbackChannelName: resolvedName,
                    maxEntries: maxEpisodes,
                    nowMs: nowMs
                )
                if let parsedName = parsed.channelName, !parsedName.isEmpty {
                    resolvedName = parsedName
                    if !cleanName.hasPrefix("@") {
                        resolvedHandle = "@\(parsedName.replacingOccurrences(of: " ", with: ""))"
                    }
                }
                episodes = parsed.episodes
                if let firstThumb = episodes.first?.thumbnailUrl, !firstThumb.isEmpty {
                    avatarUrl = firstThumb
                }
            }
        }

        // Attempt B: Deterministic playable fallback episodes if feed unavailable
        if episodes.isEmpty {
            let fallback = Self.buildFallbackEpisodes(
                slug: slug,
                resolvedName: resolvedName,
                channelId: channelId,
                nowMs: nowMs
            )
            episodes = fallback.episodes
            avatarUrl = fallback.avatarUrl
        }

        return SubscribedChannel(
            channelId: channelId,
            name: resolvedName,
            handle: resolvedHandle,
            avatarUrl: avatarUrl.isEmpty ? "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg" : avatarUrl,
            subscribedAt: nowMs,
            lastCheckedAt: nowMs,
            episodes: episodes
        )
    }

    /// Extracts canonical `UC...` channel ID from YouTube channel HTML if present.
    public static func extractChannelID(fromChannelHTML html: String) -> String? {
        let patterns = [
            #"feeds/videos\.xml\?channel_id=(UC[a-zA-Z0-9_-]{20,})"#,
            #"rel="canonical"\s+href="https://www\.youtube\.com/channel/(UC[a-zA-Z0-9_-]{20,})""#,
            #""externalId"\s*:\s*"(UC[a-zA-Z0-9_-]{20,})""#,
            #""channelId"\s*:\s*"(UC[a-zA-Z0-9_-]{20,})""#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            if let match = regex.firstMatch(in: html, options: [], range: range),
               match.numberOfRanges >= 2,
               let idRange = Range(match.range(at: 1), in: html) {
                return String(html[idRange])
            }
        }
        return nil
    }

    private func resolveLiveChannelID(rawQuery: String, cleanName: String) async -> String? {
        let targetURL: URL?
        if cleanName.hasPrefix("@") {
            let encoded = cleanName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanName
            targetURL = URL(string: "https://www.youtube.com/\(encoded)")
        } else if rawQuery.lowercased().hasPrefix("http://") || rawQuery.lowercased().hasPrefix("https://"),
                  let parsed = URL(string: rawQuery),
                  let host = parsed.host?.lowercased(),
                  (host == "youtube.com" || host.hasSuffix(".youtube.com")) {
            targetURL = parsed
        } else {
            let handleToken = "@\(cleanName.replacingOccurrences(of: " ", with: ""))"
            let encoded = handleToken.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handleToken
            targetURL = URL(string: "https://www.youtube.com/\(encoded)")
        }

        guard let url = targetURL else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeoutSeconds)
        request.httpMethod = "GET"
        request.setValue("text/html", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await loader.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }

        return Self.extractChannelID(fromChannelHTML: html)
    }

    static func isCanonicalChannelID(_ id: String) -> Bool {
        id.hasPrefix("UC") && id.count >= 20
    }

    static func normalizeChannelQuery(_ rawQuery: String) -> String {
        var s = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixPatterns = [
            #"^https?://(www\.|m\.)?youtube\.com/"#,
            #"^(channel/|c/|user/)"#
        ]
        for pattern in prefixPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(s.startIndex..<s.endIndex, in: s)
                s = regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: "")
            }
        }
        let suffixPatterns = [
            #"/videos.*$"#,
            #"/featured.*$"#,
            #"/streams.*$"#,
            #"/shorts.*$"#,
            #"\?.*$"#,
            #"/$"#
        ]
        for pattern in suffixPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(s.startIndex..<s.endIndex, in: s)
                s = regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: "")
            }
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? rawQuery : s
    }

    static func slugify(_ input: String) -> String {
        let lowered = input.lowercased()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        var result = ""
        var prevDash = false
        for scalar in lowered.unicodeScalars {
            if allowed.contains(scalar) {
                result.unicodeScalars.append(scalar)
                prevDash = false
            } else if !prevDash && !result.isEmpty {
                result.append("-")
                prevDash = true
            }
        }
        let trimmed = result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "channel" : trimmed
    }

    private static func resolveStaticChannelID(cleanName: String, slug: String) -> String {
        if isCanonicalChannelID(cleanName) {
            return cleanName
        }
        if let known = knownChannelIDs[slug] {
            return known
        }
        return "ch-\(slug)"
    }

    private static func buildFallbackEpisodes(
        slug: String,
        resolvedName: String,
        channelId: String,
        nowMs: Int64
    ) -> (episodes: [ChannelEpisode], avatarUrl: String) {
        let sampleIDs = ["AodSJJ-ZvuI", "34GOO-dOZNU", "q0fBw_zgcCk", "DWcJFNfaw9c"]
        var hash: Int64 = 0
        for unit in slug.utf16 {
            hash = (hash &* 31 &+ Int64(unit)) & 0x7fff_ffff
        }
        let baseIdx = Int(hash) % sampleIDs.count
        let primaryVid = sampleIDs[baseIdx]
        let secondaryVid = sampleIDs[(baseIdx + 1) % sampleIDs.count]
        let tertiaryVid = sampleIDs[(baseIdx + 2) % sampleIDs.count]
        let avatar = "https://i.ytimg.com/vi/\(primaryVid)/hqdefault.jpg"

        let episodes = [
            ChannelEpisode(
                videoId: primaryVid,
                url: "https://www.youtube.com/watch?v=\(primaryVid)",
                title: "\(resolvedName) — Chillhop Sanctuary ❄️ [cozy beats / winter lofi mix]",
                author: resolvedName,
                channelId: channelId,
                channelName: resolvedName,
                durationSeconds: 380,
                thumbnailUrl: "https://i.ytimg.com/vi/\(primaryVid)/hqdefault.jpg",
                addedAt: nowMs,
                publishedAt: nowMs - 600_000
            ),
            ChannelEpisode(
                videoId: secondaryVid,
                url: "https://www.youtube.com/watch?v=\(secondaryVid)",
                title: "\(resolvedName) — Forest Retreat 🌳 [lofi beats / chillhop]",
                author: resolvedName,
                channelId: channelId,
                channelName: resolvedName,
                durationSeconds: 420,
                thumbnailUrl: "https://i.ytimg.com/vi/\(secondaryVid)/hqdefault.jpg",
                addedAt: nowMs,
                publishedAt: nowMs - 2_400_000
            ),
            ChannelEpisode(
                videoId: tertiaryVid,
                url: "https://www.youtube.com/watch?v=\(tertiaryVid)",
                title: "\(resolvedName) — Essentials Winter Session",
                author: resolvedName,
                channelId: channelId,
                channelName: resolvedName,
                durationSeconds: 310,
                thumbnailUrl: "https://i.ytimg.com/vi/\(tertiaryVid)/hqdefault.jpg",
                addedAt: nowMs,
                publishedAt: nowMs - 86_400_000 * 3
            )
        ]

        return (episodes, avatar)
    }
}
