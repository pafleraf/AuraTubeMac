import Foundation
import Testing
@testable import AuraTubeCore

@Suite("yt-dlp Parser & v1.0->v1.1 Migration Tests")
struct YtDlpAndMigrationTests {
    @Test("Selects highest-bitrate M4A/AAC audio-only stream over incompatible WebM/Opus")
    func selectsBestAACOverWebM() throws {
        let json = """
        {
          "id": "AodSJJ-ZvuI",
          "title": "Chillhop Sanctuary",
          "channel": "Chillhop Music",
          "duration": 3602,
          "is_live": false,
          "http_headers": { "User-Agent": "AuraTubeTest/1.1" },
          "formats": [
            {
              "format_id": "251",
              "url": "https://rr1.googlevideo.com/videoplayback?itag=251",
              "ext": "webm",
              "vcodec": "none",
              "acodec": "opus",
              "abr": 160
            },
            {
              "format_id": "139",
              "url": "https://rr1.googlevideo.com/videoplayback?itag=139",
              "ext": "m4a",
              "vcodec": "none",
              "acodec": "mp4a.40.5",
              "abr": 48
            },
            {
              "format_id": "140",
              "url": "https://rr1.googlevideo.com/videoplayback?itag=140",
              "ext": "m4a",
              "vcodec": "none",
              "acodec": "mp4a.40.2",
              "abr": 129.4
            }
          ]
        }
        """.data(using: .utf8)!

        let resolved = try YtDlpOutputParser.parse(jsonData: json, fallbackVideoId: "AodSJJ-ZvuI")
        #expect(resolved.videoId == "AodSJJ-ZvuI")
        #expect(resolved.streamURL.absoluteString.contains("itag=140"))
        #expect(resolved.codec == "AAC")
        #expect(resolved.bitrateKbps == 129)
        #expect(resolved.durationSeconds == 3602)
        #expect(resolved.isLive == false)
        #expect(resolved.httpHeaders["User-Agent"] == "AuraTubeTest/1.1")
    }

    @Test("Selects HLS manifest for YouTube livestreams")
    func selectsHLSForLiveStream() throws {
        let json = """
        {
          "id": "jfKfPfyJRdk",
          "title": "lofi hip hop radio",
          "channel": "Lofi Girl",
          "is_live": true,
          "manifest_url": "https://manifest.googlevideo.com/api/manifest/hls_variant/live.m3u8"
        }
        """.data(using: .utf8)!

        let resolved = try YtDlpOutputParser.parse(jsonData: json, fallbackVideoId: "jfKfPfyJRdk")
        #expect(resolved.isLive == true)
        #expect(resolved.codec == "HLS")
        #expect(resolved.streamURL.absoluteString.hasSuffix(".m3u8"))
        #expect(resolved.durationSeconds == nil)
    }

    @Test("Rejects invalid JSON or Opus-only payloads without AVPlayer formats")
    func rejectsIncompatiblePayloads() {
        #expect(throws: YtDlpParserError.invalidJSON) {
            _ = try YtDlpOutputParser.parse(jsonData: Data("broken".utf8), fallbackVideoId: "abc")
        }

        let opusOnly = """
        {
          "id": "abc",
          "formats": [
            { "format_id": "251", "url": "https://example.com/a.webm", "ext": "webm", "vcodec": "none", "acodec": "opus", "abr": 160 }
          ]
        }
        """.data(using: .utf8)!
        #expect(throws: YtDlpParserError.noCompatibleAVPlayerFormat) {
            _ = try YtDlpOutputParser.parse(jsonData: opusOnly, fallbackVideoId: "abc")
        }
    }

    @Test("Migrates v1.0.0 state.json cleanly without losing user library")
    func migratesLegacyStateJSON() throws {
        let v1StateJSON = """
        {
          "schemaVersion": 1,
          "queue": [
            {
              "videoId": "AodSJJ-ZvuI",
              "url": "https://www.youtube.com/watch?v=AodSJJ-ZvuI",
              "title": "Legacy Track",
              "author": "Chillhop",
              "durationSeconds": 3600,
              "thumbnailUrl": "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg",
              "addedAt": 1733680000000
            }
          ],
          "currentIndex": 0,
          "playlists": [],
          "history": [],
          "savedPositions": { "AodSJJ-ZvuI": 95 },
          "dailyListeningSeconds": {},
          "subscriptions": [],
          "seenEpisodes": {},
          "lastConnectionAt": 1733680000000,
          "playbackRate": 1.25,
          "repeatMode": "all",
          "themeMode": "dark",
          "nightDimSettings": { "mode": "auto", "startHour": 21, "endHour": 7, "dimLevelPct": 35, "pureOledBlack": false },
          "compressorSettings": { "enabled": true, "preset": "balanced", "thresholdDb": -24, "ratio": 6, "kneeDb": 30, "attackMs": 5, "releaseMs": 200, "makeupGainDb": 3 }
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(PersistedAppState.self, from: v1StateJSON)
        #expect(decoded.queue.count == 1)
        #expect(decoded.savedPositions["AodSJJ-ZvuI"] == 95)
        #expect(decoded.playbackRate == 1.25)
        #expect(decoded.youtubeEngineMode == .auto)
        #expect(decoded.ytDlpCustomPath == nil)
    }
}
