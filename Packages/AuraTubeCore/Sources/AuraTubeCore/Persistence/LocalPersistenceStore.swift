import Foundation

/// Full persisted application state stored locally in ~/Library/Application Support/AudioWave/state.json.
public struct PersistedAppState: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var queue: [Track]
    public var currentIndex: Int
    public var playlists: [Playlist]
    public var history: [HistoryItem]
    public var savedPositions: [String: Int]
    public var dailyListeningSeconds: [String: Int]
    public var subscriptions: [SubscribedChannel]
    public var seenEpisodes: [String: Bool]
    public var lastConnectionAt: Int64
    public var playbackRate: Double
    public var repeatMode: RepeatMode
    public var themeMode: ThemeMode
    public var nightDimSettings: NightDimSettings
    public var compressorSettings: DynamicCompressorSettings
    public var youtubeEngineMode: YouTubeEngineMode
    public var ytDlpCustomPath: String?

    public init(
        schemaVersion: Int = 2,
        queue: [Track],
        currentIndex: Int,
        playlists: [Playlist],
        history: [HistoryItem],
        savedPositions: [String: Int],
        dailyListeningSeconds: [String: Int],
        subscriptions: [SubscribedChannel],
        seenEpisodes: [String: Bool],
        lastConnectionAt: Int64,
        playbackRate: Double = 1.0,
        repeatMode: RepeatMode = .off,
        themeMode: ThemeMode = .system,
        nightDimSettings: NightDimSettings = NightDimSettings(),
        compressorSettings: DynamicCompressorSettings = .default,
        youtubeEngineMode: YouTubeEngineMode = .auto,
        ytDlpCustomPath: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.queue = queue
        self.currentIndex = currentIndex
        self.playlists = playlists
        self.history = history
        self.savedPositions = savedPositions
        self.dailyListeningSeconds = dailyListeningSeconds
        self.subscriptions = subscriptions
        self.seenEpisodes = seenEpisodes
        self.lastConnectionAt = lastConnectionAt
        self.playbackRate = playbackRate
        self.repeatMode = repeatMode
        self.themeMode = themeMode
        self.nightDimSettings = nightDimSettings
        self.compressorSettings = compressorSettings
        self.youtubeEngineMode = youtubeEngineMode
        self.ytDlpCustomPath = ytDlpCustomPath
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, queue, currentIndex, playlists, history, savedPositions
        case dailyListeningSeconds, subscriptions, seenEpisodes, lastConnectionAt
        case playbackRate, repeatMode, themeMode, nightDimSettings, compressorSettings
        case youtubeEngineMode, ytDlpCustomPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.queue = try c.decodeIfPresent([Track].self, forKey: .queue) ?? []
        self.currentIndex = try c.decodeIfPresent(Int.self, forKey: .currentIndex) ?? 0
        self.playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        self.history = try c.decodeIfPresent([HistoryItem].self, forKey: .history) ?? []
        self.savedPositions = try c.decodeIfPresent([String: Int].self, forKey: .savedPositions) ?? [:]
        self.dailyListeningSeconds = try c.decodeIfPresent([String: Int].self, forKey: .dailyListeningSeconds) ?? [:]
        self.subscriptions = try c.decodeIfPresent([SubscribedChannel].self, forKey: .subscriptions) ?? []
        self.seenEpisodes = try c.decodeIfPresent([String: Bool].self, forKey: .seenEpisodes) ?? [:]
        self.lastConnectionAt = try c.decodeIfPresent(Int64.self, forKey: .lastConnectionAt) ?? (nowMs - 12 * 3_600_000)
        self.playbackRate = try c.decodeIfPresent(Double.self, forKey: .playbackRate) ?? 1.0
        self.repeatMode = try c.decodeIfPresent(RepeatMode.self, forKey: .repeatMode) ?? .off
        self.themeMode = try c.decodeIfPresent(ThemeMode.self, forKey: .themeMode) ?? .system
        self.nightDimSettings = try c.decodeIfPresent(NightDimSettings.self, forKey: .nightDimSettings) ?? NightDimSettings()
        self.compressorSettings = try c.decodeIfPresent(DynamicCompressorSettings.self, forKey: .compressorSettings) ?? .default
        self.youtubeEngineMode = try c.decodeIfPresent(YouTubeEngineMode.self, forKey: .youtubeEngineMode) ?? .auto
        self.ytDlpCustomPath = try c.decodeIfPresent(String.self, forKey: .ytDlpCustomPath)
    }

    public static func initialDefault(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> PersistedAppState {
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let tracks = DefaultSeedContent.suggestedTracks(nowMs: nowMs)
        let initialHistory: [HistoryItem] = tracks.first.map {
            [
                HistoryItem(
                    id: "hist-initial-1",
                    track: $0,
                    playedAt: nowMs - 1_800_000,
                    lastPosition: 45
                )
            ]
        } ?? []

        return PersistedAppState(
            queue: tracks,
            currentIndex: 0,
            playlists: DefaultSeedContent.defaultPlaylists(nowMs: nowMs),
            history: initialHistory,
            savedPositions: [:],
            dailyListeningSeconds: [:],
            subscriptions: DefaultSeedContent.subscribedChannels(nowMs: nowMs),
            seenEpisodes: [
                "5qap5aO4i9A": true,
                "DWcJFNfaw9c": true
            ],
            lastConnectionAt: nowMs - 12 * 3_600_000,
            playbackRate: 1.0,
            repeatMode: .off,
            themeMode: .system,
            nightDimSettings: NightDimSettings(),
            compressorSettings: .default
        )
    }

    public var librarySnapshot: LibrarySnapshot {
        LibrarySnapshot(
            playlists: playlists,
            queue: queue,
            currentIndex: currentIndex,
            savedPositions: savedPositions,
            subscriptions: subscriptions,
            history: history
        )
    }

    public mutating func apply(snapshot: LibrarySnapshot) {
        self.playlists = snapshot.playlists
        self.queue = snapshot.queue
        self.currentIndex = max(0, min(snapshot.currentIndex, max(0, snapshot.queue.count - 1)))
        self.savedPositions = snapshot.savedPositions
        self.subscriptions = snapshot.subscriptions
        self.history = Array(snapshot.history.prefix(LibraryDomain.historyCap))
    }
}

/// Atomic file-based JSON store under ~/Library/Application Support/AudioWave/.
/// Automatically migrates legacy ~/Library/Application Support/AuraTube/ data on first launch.
public final class LocalPersistenceStore: Sendable {
    public let baseDirectoryURL: URL
    public let stateFileURL: URL
    public let vgmCacheDirectoryURL: URL

    public init(baseDirectoryURL: URL? = nil) {
        let root: URL
        if let custom = baseDirectoryURL {
            root = custom
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
            root = appSupport.appendingPathComponent("AudioWave", isDirectory: true)
            let legacyRoot = appSupport.appendingPathComponent("AuraTube", isDirectory: true)
            Self.migrateLegacyDirectoryIfNeeded(from: legacyRoot, to: root)
        }
        self.baseDirectoryURL = root
        self.stateFileURL = root.appendingPathComponent("state.json", isDirectory: false)
        self.vgmCacheDirectoryURL = root.appendingPathComponent("VGM", isDirectory: true)
    }

    /// Non-destructively copies legacy `AuraTube` Application Support data into `AudioWave` on first launch,
    /// rewriting local VGM cache file paths so cached `.vgm`/`.vgz` tracks continue playing seamlessly.
    public static func migrateLegacyDirectoryIfNeeded(from legacyRoot: URL, to newRoot: URL) {
        let fm = FileManager.default
        let newStateURL = newRoot.appendingPathComponent("state.json", isDirectory: false)
        let legacyStateURL = legacyRoot.appendingPathComponent("state.json", isDirectory: false)
        guard !fm.fileExists(atPath: newStateURL.path),
              fm.fileExists(atPath: legacyStateURL.path) else {
            return
        }

        do {
            try fm.createDirectory(at: newRoot, withIntermediateDirectories: true)

            // Copy cached VGM/VGZ files if present
            let legacyVGM = legacyRoot.appendingPathComponent("VGM", isDirectory: true)
            let newVGM = newRoot.appendingPathComponent("VGM", isDirectory: true)
            if fm.fileExists(atPath: legacyVGM.path) {
                if !fm.fileExists(atPath: newVGM.path) {
                    try fm.copyItem(at: legacyVGM, to: newVGM)
                } else if let items = try? fm.contentsOfDirectory(at: legacyVGM, includingPropertiesForKeys: nil) {
                    for item in items {
                        let dest = newVGM.appendingPathComponent(item.lastPathComponent)
                        if !fm.fileExists(atPath: dest.path) {
                            try? fm.copyItem(at: item, to: dest)
                        }
                    }
                }
            }

            // Copy state.json while updating any embedded legacy VGM cache URLs to the new directory
            if let rawText = try? String(contentsOf: legacyStateURL, encoding: .utf8) {
                let legacyAbs = legacyRoot.absoluteString
                let newAbs = newRoot.absoluteString
                let legacyPath = legacyRoot.path
                let newPath = newRoot.path
                let migratedText = rawText
                    .replacingOccurrences(of: legacyAbs, with: newAbs)
                    .replacingOccurrences(of: legacyPath, with: newPath)
                if let migratedData = migratedText.data(using: .utf8) {
                    try migratedData.write(to: newStateURL, options: [.atomic])
                } else {
                    try fm.copyItem(at: legacyStateURL, to: newStateURL)
                }
            } else {
                try fm.copyItem(at: legacyStateURL, to: newStateURL)
            }
        } catch {
            // Non-fatal: keep legacy directory untouched and let the app fall back cleanly
        }
    }

    public func ensureDirectoriesExist() throws {
        try FileManager.default.createDirectory(at: baseDirectoryURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vgmCacheDirectoryURL, withIntermediateDirectories: true)
    }

    public func loadState() -> PersistedAppState {
        guard FileManager.default.fileExists(atPath: stateFileURL.path),
              let data = try? Data(contentsOf: stateFileURL),
              var decoded = try? JSONDecoder().decode(PersistedAppState.self, from: data) else {
            return PersistedAppState.initialDefault()
        }

        // Enforce invariants on load
        if decoded.queue.isEmpty {
            decoded.queue = DefaultSeedContent.suggestedTracks()
        }
        decoded.currentIndex = max(0, min(decoded.currentIndex, decoded.queue.count - 1))
        decoded.history = Array(decoded.history.prefix(LibraryDomain.historyCap))
        decoded.dailyListeningSeconds = LibraryDomain.pruneDailyListeningRecord(decoded.dailyListeningSeconds)
        decoded.playbackRate = PlaybackSpeedOptions.sanitized(decoded.playbackRate)
        return decoded
    }

    public func saveState(_ state: PersistedAppState) throws {
        try ensureDirectoriesExist()
        var sanitized = state
        sanitized.history = Array(sanitized.history.prefix(LibraryDomain.historyCap))
        sanitized.dailyListeningSeconds = LibraryDomain.pruneDailyListeningRecord(sanitized.dailyListeningSeconds)
        sanitized.playbackRate = PlaybackSpeedOptions.sanitized(sanitized.playbackRate)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(sanitized)
        try data.write(to: stateFileURL, options: [.atomic])
    }

    public func exportBackup(from state: PersistedAppState, to destinationURL: URL) throws {
        let payload = LibraryBackupService.createBackupPayload(from: state.librarySnapshot)
        let data = try LibraryBackupService.encodeBackupJSON(payload)
        try data.write(to: destinationURL, options: [.atomic])
    }

    public func importBackup(from sourceURL: URL) throws -> AuraTubeLibraryBackup {
        let data = try Data(contentsOf: sourceURL)
        return try LibraryBackupService.parseBackupJSON(data)
    }
}
