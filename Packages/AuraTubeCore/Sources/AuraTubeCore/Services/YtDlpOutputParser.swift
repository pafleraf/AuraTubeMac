import Foundation

public enum YtDlpParserError: LocalizedError, Sendable, Equatable {
    case invalidJSON
    case noCompatibleAVPlayerFormat

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "La salida de yt-dlp no contenía JSON válido."
        case .noCompatibleAVPlayerFormat:
            return "No se encontró ningún stream de audio compatible con Core Audio (AAC/M4A o HLS)."
        }
    }
}

private struct RawYtDlpInfo: Decodable {
    let id: String?
    let title: String?
    let uploader: String?
    let channel: String?
    let duration: Double?
    let isLive: Bool?
    let url: String?
    let manifestUrl: String?
    let ext: String?
    let acodec: String?
    let abr: Double?
    let tbr: Double?
    let httpHeaders: [String: String]?
    let formats: [RawYtDlpFormat]?

    private enum CodingKeys: String, CodingKey {
        case id, title, uploader, channel, duration, url, ext, acodec, abr, tbr, formats
        case isLive = "is_live"
        case manifestUrl = "manifest_url"
        case httpHeaders = "http_headers"
    }
}

private struct RawYtDlpFormat: Decodable {
    let formatId: String?
    let url: String?
    let manifestUrl: String?
    let ext: String?
    let vcodec: String?
    let acodec: String?
    let abr: Double?
    let tbr: Double?
    let protocolName: String?
    let httpHeaders: [String: String]?

    private enum CodingKeys: String, CodingKey {
        case url, ext, vcodec, acodec, abr, tbr
        case formatId = "format_id"
        case manifestUrl = "manifest_url"
        case protocolName = "protocol"
        case httpHeaders = "http_headers"
    }
}

/// Parses `yt-dlp --dump-single-json` output and picks the highest-quality stream
/// natively playable by macOS AVPlayer (M4A/AAC audio-only, MP4+AAC, or HLS for livestreams).
public enum YtDlpOutputParser {
    public static func parse(
        jsonData: Data,
        fallbackVideoId: String,
        now: Date = Date()
    ) throws -> YtDlpResolvedStream {
        guard let info = try? JSONDecoder().decode(RawYtDlpInfo.self, from: jsonData) else {
            throw YtDlpParserError.invalidJSON
        }

        let videoId = info.id ?? fallbackVideoId
        let isLive = info.isLive == true
        let author = info.channel ?? info.uploader
        let topHeaders = info.httpHeaders ?? [:]

        // 1. Live streams: prefer HLS (.m3u8) manifest playable directly by AVPlayer
        if isLive {
            if let hls = pickHLSFormat(from: info) {
                return YtDlpResolvedStream(
                    videoId: videoId,
                    streamURL: hls.url,
                    httpHeaders: hls.headers.isEmpty ? topHeaders : hls.headers,
                    codec: "HLS",
                    bitrateKbps: max(64, hls.bitrateKbps),
                    durationSeconds: nil,
                    isLive: true,
                    title: info.title,
                    author: author,
                    resolvedAt: now,
                    ttlSeconds: 2 * 3600
                )
            }
        }

        // 2. VOD: prefer audio-only M4A / MP4A (AAC) sorted by highest bitrate
        if let formats = info.formats, !formats.isEmpty {
            let audioOnlyAAC = formats.compactMap { fmt -> (URL, [String: String], Int, String)? in
                guard let urlStr = fmt.url, let url = URL(string: urlStr) else { return nil }
                guard isAudioOnly(fmt), isAVPlayerCompatibleAudio(fmt) else { return nil }
                let kbps = Int((fmt.abr ?? fmt.tbr ?? 128).rounded())
                let codec = readableCodec(fmt.acodec, fallback: "AAC")
                return (url, fmt.httpHeaders ?? topHeaders, max(48, kbps), codec)
            }
            .sorted { $0.2 > $1.2 }

            if let best = audioOnlyAAC.first {
                return YtDlpResolvedStream(
                    videoId: videoId,
                    streamURL: best.0,
                    httpHeaders: best.1,
                    codec: best.3,
                    bitrateKbps: best.2,
                    durationSeconds: info.duration,
                    isLive: false,
                    title: info.title,
                    author: author,
                    resolvedAt: now
                )
            }

            // 3. Fallback: HLS format if available for VOD (some restricted videos serve HLS)
            if let hls = pickHLSFormat(from: info) {
                return YtDlpResolvedStream(
                    videoId: videoId,
                    streamURL: hls.url,
                    httpHeaders: hls.headers.isEmpty ? topHeaders : hls.headers,
                    codec: "HLS",
                    bitrateKbps: max(96, hls.bitrateKbps),
                    durationSeconds: info.duration,
                    isLive: isLive,
                    title: info.title,
                    author: author,
                    resolvedAt: now
                )
            }

            // 4. Fallback: progressive MP4 with AAC audio
            let muxedMP4 = formats.compactMap { fmt -> (URL, [String: String], Int, String)? in
                guard let urlStr = fmt.url, let url = URL(string: urlStr) else { return nil }
                let ext = (fmt.ext ?? "").lowercased()
                let acodec = (fmt.acodec ?? "").lowercased()
                guard (ext == "mp4" || ext == "m4a"), !acodec.isEmpty, acodec != "none" else { return nil }
                let kbps = Int((fmt.abr ?? 128).rounded())
                return (url, fmt.httpHeaders ?? topHeaders, max(64, kbps), readableCodec(fmt.acodec, fallback: "AAC"))
            }
            .sorted { $0.2 > $1.2 }

            if let bestMuxed = muxedMP4.first {
                return YtDlpResolvedStream(
                    videoId: videoId,
                    streamURL: bestMuxed.0,
                    httpHeaders: bestMuxed.1,
                    codec: bestMuxed.3,
                    bitrateKbps: bestMuxed.2,
                    durationSeconds: info.duration,
                    isLive: isLive,
                    title: info.title,
                    author: author,
                    resolvedAt: now
                )
            }
        }

        // 5. Direct top-level URL (when yt-dlp already resolved a single format)
        if let directStr = info.url, let directURL = URL(string: directStr) {
            let ext = (info.ext ?? "").lowercased()
            let acodec = (info.acodec ?? "").lowercased()
            if ext == "m4a" || ext == "mp4" || ext == "m3u8" || acodec.hasPrefix("mp4a") || acodec.contains("aac") {
                let kbps = Int((info.abr ?? info.tbr ?? 128).rounded())
                return YtDlpResolvedStream(
                    videoId: videoId,
                    streamURL: directURL,
                    httpHeaders: topHeaders,
                    codec: readableCodec(info.acodec, fallback: ext == "m3u8" ? "HLS" : "AAC"),
                    bitrateKbps: max(64, kbps),
                    durationSeconds: info.duration,
                    isLive: isLive,
                    title: info.title,
                    author: author,
                    resolvedAt: now
                )
            }
        }

        throw YtDlpParserError.noCompatibleAVPlayerFormat
    }

    private static func isAudioOnly(_ fmt: RawYtDlpFormat) -> Bool {
        let vcodec = (fmt.vcodec ?? "none").lowercased()
        let acodec = (fmt.acodec ?? "none").lowercased()
        return (vcodec == "none" || vcodec.isEmpty) && acodec != "none" && !acodec.isEmpty
    }

    private static func isAVPlayerCompatibleAudio(_ fmt: RawYtDlpFormat) -> Bool {
        let ext = (fmt.ext ?? "").lowercased()
        let acodec = (fmt.acodec ?? "").lowercased()
        let proto = (fmt.protocolName ?? "").lowercased()
        if proto.contains("m3u8") { return true }
        if ext == "m4a" || ext == "mp4" || ext == "aac" || ext == "mp3" { return true }
        if acodec.hasPrefix("mp4a") || acodec.contains("aac") || acodec == "mp3" { return true }
        return false
    }

    private static func pickHLSFormat(from info: RawYtDlpInfo) -> (url: URL, headers: [String: String], bitrateKbps: Int)? {
        if let manifestStr = info.manifestUrl, let manifestURL = URL(string: manifestStr) {
            return (manifestURL, info.httpHeaders ?? [:], 128)
        }
        guard let formats = info.formats else { return nil }
        let hlsCandidates = formats.compactMap { fmt -> (URL, [String: String], Int, Bool)? in
            let proto = (fmt.protocolName ?? "").lowercased()
            let ext = (fmt.ext ?? "").lowercased()
            guard proto.contains("m3u8") || ext == "m3u8" else { return nil }
            guard let urlStr = fmt.manifestUrl ?? fmt.url, let url = URL(string: urlStr) else { return nil }
            let audioOnly = isAudioOnly(fmt)
            let kbps = Int((fmt.abr ?? fmt.tbr ?? 128).rounded())
            return (url, fmt.httpHeaders ?? [:], max(64, kbps), audioOnly)
        }
        .sorted { lhs, rhs in
            if lhs.3 != rhs.3 { return lhs.3 && !rhs.3 } // audio-only HLS first
            return lhs.2 < rhs.2 // lower bandwidth HLS for audio-first playback
        }

        guard let best = hlsCandidates.first else { return nil }
        return (best.0, best.1, best.2)
    }

    private static func readableCodec(_ raw: String?, fallback: String) -> String {
        let c = (raw ?? "").lowercased()
        if c.hasPrefix("mp4a.40.5") { return "HE-AAC" }
        if c.hasPrefix("mp4a") || c.contains("aac") { return "AAC" }
        if c.contains("mp3") { return "MP3" }
        return fallback
    }
}
