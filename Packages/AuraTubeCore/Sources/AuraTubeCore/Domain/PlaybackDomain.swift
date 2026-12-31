import Foundation

public enum ResolvedAudioSource: Sendable, Equatable {
    case resolved(source: String, adapter: PlaybackAdapterKind)
    case unavailable(reason: String)
}

public struct NextTrackResolution: Sendable, Equatable {
    public let nextIndex: Int?
    public let shouldStop: Bool

    public init(nextIndex: Int?, shouldStop: Bool) {
        self.nextIndex = nextIndex
        self.shouldStop = shouldStop
    }
}

public enum PrevTrackAction: Sendable, Equatable {
    case restart
    case switchTo(Int)
    case noop
}

public struct EffectiveThemeState: Sendable, Equatable {
    public let isDarkTheme: Bool
    public let isScheduledNightNow: Bool
    public let isNightDimActive: Bool
    public let isPureOledActive: Bool
    public let themeColorHex: String

    public init(
        isDarkTheme: Bool,
        isScheduledNightNow: Bool,
        isNightDimActive: Bool,
        isPureOledActive: Bool,
        themeColorHex: String
    ) {
        self.isDarkTheme = isDarkTheme
        self.isScheduledNightNow = isScheduledNightNow
        self.isNightDimActive = isNightDimActive
        self.isPureOledActive = isPureOledActive
        self.themeColorHex = themeColorHex
    }
}

public enum PlaybackDomain {
    public static func resolveTrackAudioSource(_ track: Track) -> ResolvedAudioSource {
        if track.isLocalVgmTrack {
            guard let streamUrl = track.audioStreamUrl,
                  !streamUrl.isEmpty,
                  (streamUrl.hasPrefix("file://") || streamUrl.hasPrefix("blob:")) else {
                return .unavailable(
                    reason: "El archivo local VGM/VGZ pertenece a una sesión anterior. Vuelve a cargarlo desde (+) o arrástralo a la cola."
                )
            }
            return .resolved(source: streamUrl, adapter: .localVgm)
        }

        if track.sourceMode == .direct,
           let streamUrl = track.audioStreamUrl,
           (streamUrl.hasPrefix("https://") || streamUrl.hasPrefix("http://")) {
            return .resolved(source: streamUrl, adapter: .directHTTPStream)
        }

        return .resolved(source: track.videoId, adapter: .youtubeWebBridge)
    }

    public static func resolveNextTrackIndex(
        currentIndex: Int,
        queueLength: Int,
        repeatMode: RepeatMode
    ) -> NextTrackResolution {
        guard queueLength > 0 else {
            return NextTrackResolution(nextIndex: nil, shouldStop: true)
        }
        if currentIndex < queueLength - 1 {
            return NextTrackResolution(nextIndex: currentIndex + 1, shouldStop: false)
        }
        if repeatMode == .all {
            return NextTrackResolution(nextIndex: 0, shouldStop: false)
        }
        return NextTrackResolution(nextIndex: nil, shouldStop: true)
    }

    public static func resolvePrevTrackAction(
        currentIndex: Int,
        queueLength: Int,
        currentTimeSec: Double,
        repeatMode: RepeatMode
    ) -> PrevTrackAction {
        if currentTimeSec > 4 {
            return .restart
        }
        if currentIndex > 0 {
            return .switchTo(currentIndex - 1)
        }
        if repeatMode == .all && queueLength > 0 {
            return .switchTo(queueLength - 1)
        }
        return .noop
    }

    public static func nextRepeatMode(after current: RepeatMode) -> RepeatMode {
        switch current {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    public static func isHourWithinSchedule(
        currentHour: Int,
        startHour: Int,
        endHour: Int
    ) -> Bool {
        if startHour == endHour { return true }
        if startHour > endHour {
            return currentHour >= startHour || currentHour < endHour
        }
        return currentHour >= startHour && currentHour < endHour
    }

    public static func computeEffectiveThemeState(
        themeMode: ThemeMode,
        systemPrefersDark: Bool,
        nightDim: NightDimSettings,
        currentHour: Int
    ) -> EffectiveThemeState {
        let isDarkTheme = themeMode == .dark || (themeMode == .system && systemPrefersDark)
        let isScheduledNightNow = isHourWithinSchedule(
            currentHour: currentHour,
            startHour: nightDim.startHour,
            endHour: nightDim.endHour
        )
        let isNightDimActive =
            isDarkTheme &&
            (nightDim.mode == .forced || (nightDim.mode == .auto && isScheduledNightNow))
        let isPureOledActive = isDarkTheme && isNightDimActive && nightDim.pureOledBlack
        let themeColorHex = isPureOledActive ? "#000000" : (isDarkTheme ? "#090A0F" : "#F1F5F9")

        return EffectiveThemeState(
            isDarkTheme: isDarkTheme,
            isScheduledNightNow: isScheduledNightNow,
            isNightDimActive: isNightDimActive,
            isPureOledActive: isPureOledActive,
            themeColorHex: themeColorHex
        )
    }

    /// Heuristic loudness normalization factor (0.55...1.0) for the YouTube IFrame bridge
    /// based on track metadata, duration, and dynamic compressor settings.
    public static func computeTrackNormalizationScale(
        track: Track?,
        settings: DynamicCompressorSettings
    ) -> Double {
        guard settings.enabled, let track else { return 1.0 }

        let combined = "\(track.title) \(track.author)".lowercased()
        var rawTargetGain = 0.84

        let loudKeywords = [
            "remix", "official", "clip", "festival", "live", "bass",
            "metal", "electronic", "trap", "rock", "pop", "ncs", "monstercat"
        ]
        let quietKeywords = [
            "podcast", "charla", "entrevista", "audiolibro", "whisper", "asmr",
            "ambient", "rain", "sleep", "relax", "lofi", "chillhop", "piano"
        ]

        if loudKeywords.contains(where: { combined.contains($0) }) {
            rawTargetGain = 0.72
        } else if quietKeywords.contains(where: { combined.contains($0) }) {
            rawTargetGain = 0.96
        } else if track.durationSeconds > 1200 {
            rawTargetGain = 0.88
        }

        let ratioFactor: Double = settings.ratio >= 10 ? 0.92 : (settings.ratio >= 5 ? 0.96 : 1.0)
        let makeupFactor = pow(10.0, (settings.makeupGainDb - 2.5) / 40.0)
        return max(0.55, min(1.0, rawTargetGain * ratioFactor * makeupFactor))
    }
}
