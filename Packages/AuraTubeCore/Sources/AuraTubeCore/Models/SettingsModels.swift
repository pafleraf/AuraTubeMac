import Foundation

public enum ThemeMode: String, Codable, Sendable, Equatable, CaseIterable {
    case light
    case dark
    case system
}

public enum YouTubeEngineMode: String, Codable, Sendable, Equatable, CaseIterable {
    case auto
    case nativeOnly
    case webViewOnly

    public var label: String {
        switch self {
        case .auto: return "Automático"
        case .nativeOnly: return "Solo nativo"
        case .webViewOnly: return "Solo WebView"
        }
    }

    public var description: String {
        switch self {
        case .auto:
            return "Usa el motor nativo (yt-dlp + Core Audio DSP) y recurre a WebView automáticamente si falta yt-dlp o falla la extracción."
        case .nativeOnly:
            return "Exige el motor nativo con yt-dlp y compresor DSP real. No usa WebView."
        case .webViewOnly:
            return "Usa siempre el puente WKWebView con YouTube IFrame API (sin yt-dlp)."
        }
    }
}

public struct YtDlpResolvedStream: Codable, Sendable, Equatable {
    public let videoId: String
    public let streamURL: URL
    public let httpHeaders: [String: String]
    public let codec: String
    public let bitrateKbps: Int
    public let durationSeconds: Double?
    public let isLive: Bool
    public let title: String?
    public let author: String?
    public let resolvedAt: Date
    public let expiresAt: Date

    public init(
        videoId: String,
        streamURL: URL,
        httpHeaders: [String: String] = [:],
        codec: String,
        bitrateKbps: Int,
        durationSeconds: Double?,
        isLive: Bool,
        title: String? = nil,
        author: String? = nil,
        resolvedAt: Date = Date(),
        ttlSeconds: TimeInterval = 4 * 3600
    ) {
        self.videoId = videoId
        self.streamURL = streamURL
        self.httpHeaders = httpHeaders
        self.codec = codec
        self.bitrateKbps = bitrateKbps
        self.durationSeconds = durationSeconds
        self.isLive = isLive
        self.title = title
        self.author = author
        self.resolvedAt = resolvedAt
        self.expiresAt = resolvedAt.addingTimeInterval(ttlSeconds)
    }

    public func isExpired(at now: Date = Date()) -> Bool {
        now >= expiresAt
    }
}

public enum NightDimMode: String, Codable, Sendable, Equatable, CaseIterable {
    case auto
    case forced
    case off
}

public struct NightDimSettings: Codable, Sendable, Equatable {
    public var mode: NightDimMode
    public var startHour: Int
    public var endHour: Int
    public var dimLevelPct: Int
    public var pureOledBlack: Bool

    public init(
        mode: NightDimMode = .auto,
        startHour: Int = 21,
        endHour: Int = 7,
        dimLevelPct: Int = 35,
        pureOledBlack: Bool = false
    ) {
        self.mode = mode
        self.startHour = startHour
        self.endHour = endHour
        self.dimLevelPct = dimLevelPct
        self.pureOledBlack = pureOledBlack
    }
}

public enum DynamicCompressorPreset: String, Codable, Sendable, Equatable, CaseIterable {
    case soft
    case balanced
    case broadcast

    public var label: String {
        switch self {
        case .soft: return "Suave"
        case .balanced: return "Normalizado"
        case .broadcast: return "Estudio / Noche"
        }
    }

    public var description: String {
        switch self {
        case .soft:
            return "Domina picos repentinos manteniendo la dinámica musical natural"
        case .balanced:
            return "Equilibra voces, podcasts y canciones de YouTube con distinto volumen"
        case .broadcast:
            return "Compresión intensa para escuchar a bajo volumen sin perder detalles"
        }
    }

    public var defaultParameters: DynamicCompressorSettings {
        switch self {
        case .soft:
            return DynamicCompressorSettings(
                enabled: false,
                preset: .soft,
                thresholdDb: -18,
                ratio: 3,
                kneeDb: 24,
                attackMs: 12,
                releaseMs: 250,
                makeupGainDb: 1.5
            )
        case .balanced:
            return DynamicCompressorSettings(
                enabled: false,
                preset: .balanced,
                thresholdDb: -24,
                ratio: 6,
                kneeDb: 30,
                attackMs: 5,
                releaseMs: 200,
                makeupGainDb: 3.0
            )
        case .broadcast:
            return DynamicCompressorSettings(
                enabled: false,
                preset: .broadcast,
                thresholdDb: -32,
                ratio: 12,
                kneeDb: 35,
                attackMs: 3,
                releaseMs: 160,
                makeupGainDb: 4.5
            )
        }
    }
}

public struct DynamicCompressorSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var preset: DynamicCompressorPreset
    public var thresholdDb: Double
    public var ratio: Double
    public var kneeDb: Double
    public var attackMs: Double
    public var releaseMs: Double
    public var makeupGainDb: Double

    public init(
        enabled: Bool = false,
        preset: DynamicCompressorPreset = .balanced,
        thresholdDb: Double = -24,
        ratio: Double = 6,
        kneeDb: Double = 30,
        attackMs: Double = 5,
        releaseMs: Double = 200,
        makeupGainDb: Double = 3.0
    ) {
        self.enabled = enabled
        self.preset = preset
        self.thresholdDb = thresholdDb
        self.ratio = ratio
        self.kneeDb = kneeDb
        self.attackMs = attackMs
        self.releaseMs = releaseMs
        self.makeupGainDb = makeupGainDb
    }

    public static var `default`: DynamicCompressorSettings {
        DynamicCompressorPreset.balanced.defaultParameters
    }

    public static func withPreset(_ preset: DynamicCompressorPreset, enabled: Bool) -> DynamicCompressorSettings {
        var settings = preset.defaultParameters
        settings.enabled = enabled
        return settings
    }
}

public enum SleepTimerOption: Sendable, Equatable, Hashable {
    case off
    case minutes(Int)
    case endOfTrack

    public var label: String {
        switch self {
        case .off: return "Apagado"
        case .minutes(let m): return "\(m) min"
        case .endOfTrack: return "Fin de pista"
        }
    }

    public static let standardOptions: [SleepTimerOption] = [
        .off,
        .minutes(15),
        .minutes(30),
        .minutes(45),
        .minutes(60),
        .endOfTrack
    ]
}

public enum PlaybackSpeedOptions {
    public static let all: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    public static func sanitized(_ rate: Double) -> Double {
        all.contains(rate) ? rate : 1.0
    }
}

public struct AudioQualityEstimate: Codable, Sendable, Equatable {
    public enum TierLabel: String, Codable, Sendable, Equatable {
        case hq = "HQ"
        case standard = "Estándar"
        case saver = "Ahorro"
    }

    public var bitrateKbps: Int
    public var codec: String
    public var tierLabel: TierLabel
    public var rawQuality: String

    public init(bitrateKbps: Int, codec: String, tierLabel: TierLabel, rawQuality: String) {
        self.bitrateKbps = bitrateKbps
        self.codec = codec
        self.tierLabel = tierLabel
        self.rawQuality = rawQuality
    }

    public static func fromYouTubeQuality(_ rawQuality: String?) -> AudioQualityEstimate {
        let q = (rawQuality ?? "").lowercased()
        if q == "small" || q == "tiny" {
            return AudioQualityEstimate(
                bitrateKbps: 64,
                codec: "HE-AAC",
                tierLabel: .saver,
                rawQuality: q.isEmpty ? "small" : q
            )
        }
        if q == "medium" || q == "large" {
            return AudioQualityEstimate(
                bitrateKbps: 128,
                codec: "AAC",
                tierLabel: .standard,
                rawQuality: q
            )
        }
        return AudioQualityEstimate(
            bitrateKbps: 160,
            codec: "Opus",
            tierLabel: .hq,
            rawQuality: q.isEmpty ? "hd1080" : q
        )
    }
}
