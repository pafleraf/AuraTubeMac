import Foundation
import Testing
@testable import AuraTubeCore

private struct MockHTTPDataLoader: HTTPDataLoader {
    let handler: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await handler(request)
    }

    static func httpResponse(url: URL, statusCode: Int = 200) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: nil
        )!
    }
}

private let sampleAtomFeedXML = """
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns:media="http://search.yahoo.com/mrss/" xmlns="http://www.w3.org/2005/Atom">
  <title>Chillhop Music</title>
  <author>
    <name>Chillhop Music</name>
  </author>
  <entry>
    <yt:videoId>AodSJJ-ZvuI</yt:videoId>
    <title>Winter Beats &amp; Cozy &quot;Lofi&quot; Mix &#39;26</title>
    <author>
      <name>Chillhop Music</name>
    </author>
    <published>2026-12-01T18:30:00+00:00</published>
    <media:group>
      <media:thumbnail url="https://i.ytimg.com/vi/AodSJJ-ZvuI/maxresdefault.jpg" width="1280" height="720"/>
    </media:group>
  </entry>
  <entry>
    <yt:videoId>34GOO-dOZNU</yt:videoId>
    <title>Forest Retreat</title>
    <author>
      <name>Chillhop Music</name>
    </author>
    <published>2026-11-28T10:00:00.500Z</published>
  </entry>
</feed>
"""

@Suite("YouTube Network Services Tests")
struct YouTubeServicesTests {
    @Test("Resolves YouTube track metadata via oEmbed JSON")
    func oEmbedSuccess() async throws {
        let loader = MockHTTPDataLoader { request in
            let url = try #require(request.url)
            #expect(url.host == "www.youtube.com")
            #expect(url.path == "/oembed")

            let payload = """
            {
              "title": "Chillhop Essentials Winter",
              "author_name": "Chillhop Music",
              "thumbnail_url": "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg"
            }
            """.data(using: .utf8)!
            return (payload, MockHTTPDataLoader.httpResponse(url: url, statusCode: 200))
        }

        let service = YouTubeMetadataService(loader: loader)
        let track = try await service.resolveTrack(
            from: "https://youtu.be/AodSJJ-ZvuI?si=abc",
            nowMs: 500_000
        )

        #expect(track.videoId == "AodSJJ-ZvuI")
        #expect(track.url == "https://www.youtube.com/watch?v=AodSJJ-ZvuI")
        #expect(track.title == "Chillhop Essentials Winter")
        #expect(track.author == "Chillhop Music")
        #expect(track.thumbnailUrl == "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg")
        #expect(track.addedAt == 500_000)
    }

    @Test("Falls back cleanly when oEmbed fails or returns non-200")
    func oEmbedFallback() async throws {
        let loader = MockHTTPDataLoader { request in
            let url = try #require(request.url)
            return (Data(), MockHTTPDataLoader.httpResponse(url: url, statusCode: 503))
        }

        let service = YouTubeMetadataService(loader: loader)
        let track = try await service.resolveTrack(from: "34GOO-dOZNU", nowMs: 1234)

        #expect(track.videoId == "34GOO-dOZNU")
        #expect(track.title == "Sesión de Audio YouTube (34GOO-dOZNU)")
        #expect(track.author == "YouTube Audio Stream")
        #expect(track.thumbnailUrl == "https://i.ytimg.com/vi/34GOO-dOZNU/hqdefault.jpg")
    }

    @Test("Rejects invalid YouTube URLs before hitting network")
    func oEmbedInvalidURL() async {
        let loader = MockHTTPDataLoader { _ in
            Issue.record("Should not perform network call for invalid URL")
            throw URLError(.cancelled)
        }
        let service = YouTubeMetadataService(loader: loader)
        await #expect(throws: YouTubeServiceError.invalidVideoURL) {
            _ = try await service.resolveTrack(from: "https://example.com/not-youtube")
        }
    }

    @Test("Parses YouTube Atom RSS XML with entities, thumbnails, and ISO8601 dates")
    func rssXMLParser() {
        let data = Data(sampleAtomFeedXML.utf8)
        let parsed = YouTubeRSSParser.parse(
            data: data,
            channelId: "UCOxqgCwgOqC2lMqC5PYz_Dg",
            fallbackChannelName: "Fallback",
            maxEntries: 6,
            nowMs: 9_000_000
        )

        #expect(parsed.channelName == "Chillhop Music")
        #expect(parsed.episodes.count == 2)
        #expect(parsed.episodes[0].videoId == "AodSJJ-ZvuI")
        #expect(parsed.episodes[0].title == #"Winter Beats & Cozy "Lofi" Mix '26"#)
        #expect(parsed.episodes[0].thumbnailUrl == "https://i.ytimg.com/vi/AodSJJ-ZvuI/maxresdefault.jpg")
        #expect(parsed.episodes[0].publishedAt == 1_796_149_800_000)

        #expect(parsed.episodes[1].videoId == "34GOO-dOZNU")
        #expect(parsed.episodes[1].thumbnailUrl == "https://i.ytimg.com/vi/34GOO-dOZNU/hqdefault.jpg")
    }

    @Test("Resolves @handle channel page HTML to UC channel ID and fetches its RSS feed")
    func channelHandleResolutionAndFeed() async throws {
        let targetChannelID = "UC1234567890abcdefghij12"
        let loader = MockHTTPDataLoader { request in
            let url = try #require(request.url)
            if url.path == "/@RetroSynthFM" {
                let html = """
                <html><head>
                  <link rel="canonical" href="https://www.youtube.com/channel/\(targetChannelID)">
                </head></html>
                """.data(using: .utf8)!
                return (html, MockHTTPDataLoader.httpResponse(url: url, statusCode: 200))
            }
            if url.path == "/feeds/videos.xml",
               url.query?.contains(targetChannelID) == true {
                return (Data(sampleAtomFeedXML.utf8), MockHTTPDataLoader.httpResponse(url: url, statusCode: 200))
            }
            return (Data(), MockHTTPDataLoader.httpResponse(url: url, statusCode: 404))
        }

        let service = YouTubeChannelFeedService(loader: loader)
        let channel = try await service.resolveChannelFeed(query: "https://www.youtube.com/@RetroSynthFM/videos", nowMs: 777_000)

        #expect(channel.channelId == targetChannelID)
        #expect(channel.name == "Chillhop Music")
        #expect(channel.handle == "@RetroSynthFM")
        #expect(channel.episodes.count == 2)
        #expect(channel.episodes[0].videoId == "AodSJJ-ZvuI")
    }

    @Test("Falls back to deterministic playable episodes when offline or channel unresolved")
    func channelFeedFallback() async throws {
        let loader = MockHTTPDataLoader { _ in
            throw URLError(.notConnectedToInternet)
        }
        let service = YouTubeChannelFeedService(loader: loader)
        let channel = try await service.resolveChannelFeed(query: "Mi Canal Offline", nowMs: 888_000)

        #expect(channel.channelId == "ch-mi-canal-offline")
        #expect(channel.name == "Mi Canal Offline")
        #expect(channel.handle == "@MiCanalOffline")
        #expect(channel.episodes.count == 3)
        #expect(!channel.avatarUrl.isEmpty)
    }

    @Test("Rejects empty channel queries")
    func emptyChannelQuery() async {
        let service = YouTubeChannelFeedService()
        await #expect(throws: YouTubeServiceError.emptyChannelQuery) {
            _ = try await service.resolveChannelFeed(query: "   ")
        }
    }
}
