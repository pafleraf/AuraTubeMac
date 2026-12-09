import Foundation
import Observation
import AuraTubeCore

struct AppToastMessage: Equatable, Identifiable {
    let id = UUID()
    let text: String
    let isError: Bool
}

/// Root observable application state container for AuraTube macOS.
/// Coordinates Library, Persistence, Network services, Dual PlaybackEngine, and Backup.
@MainActor
@Observable
final class AppStore {
    let appName: String = AuraTubeInfo.appName
    let coreVersion: String = AuraTubeInfo.coreVersion
    let persistence: LocalPersistenceStore
    let metadataService: YouTubeMetadataService
    let channelFeedService: YouTubeChannelFeedService
    let networkMonitor: NetworkMonitor
    let playback: PlaybackEngine

    var state: PersistedAppState
    var selectedPlaylistId: String?
    var isResolvingURL: Bool = false
    var isParsingVGM: Bool = false
    var isSubscribingChannel: Bool = false
    var isRefreshingFeed: Bool = false
    var toast: AppToastMessage?
    var statusMessage: String = "Fase 3 lista · Motor dual (YouTube WKWebView + VGM AVAudioEngine) y Now Playing activos"

    private var saveTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    init(
        persistence: LocalPersistenceStore = LocalPersistenceStore(),
        metadataService: YouTubeMetadataService = YouTubeMetadataService(),
        channelFeedService: YouTubeChannelFeedService = YouTubeChannelFeedService(),
        networkMonitor: NetworkMonitor = NetworkMonitor(),
        playback: PlaybackEngine = PlaybackEngine()
    ) {
        self.persistence = persistence
        self.metadataService = metadataService
        self.channelFeedService = channelFeedService
        self.networkMonitor = networkMonitor
        self.playback = playback

        let loaded = persistence.loadState()
        self.state = loaded
        self.selectedPlaylistId = loaded.playlists.first?.id

        attachPlaybackCallbacks()
    }

    var isOnline: Bool {
        networkMonitor.isOnline
    }

    var currentTrack: Track? {
        guard !state.queue.isEmpty else { return nil }
        let idx = max(0, min(state.currentIndex, state.queue.count - 1))
        return state.queue[idx]
    }

    func notify(_ text: String, isError: Bool = false) {
        toastTask?.cancel()
        toast = AppToastMessage(text: text, isError: isError)
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func scheduleSave(debounceNanoseconds: UInt64 = 300_000_000) {
        saveTask?.cancel()
        let snapshot = state
        let store = persistence
        saveTask = Task {
            try? await Task.sleep(nanoseconds: debounceNanoseconds)
            guard !Task.isCancelled else { return }
            try? store.saveState(snapshot)
        }
    }

    func saveImmediately() {
        saveTask?.cancel()
        playback.flushDailyListeningStats()
        try? persistence.saveState(state)
    }

    func resolveTrack(from urlOrID: String) async throws -> Track {
        isResolvingURL = true
        defer { isResolvingURL = false }
        return try await metadataService.resolveTrack(from: urlOrID)
    }

    func importVGMFiles(urls: [URL], playImmediately: Bool = true) async {
        let vgmURLs = urls.filter { ["vgm", "vgz"].contains($0.pathExtension.lowercased()) }
        guard !vgmURLs.isEmpty else {
            notify("Selecciona un archivo con extensión .vgm o .vgz", isError: true)
            return
        }

        isParsingVGM = true
        defer { isParsingVGM = false }

        let cacheDir = persistence.vgmCacheDirectoryURL
        do {
            let parsedTracks: [Track] = try await Task.detached(priority: .userInitiated) {
                var results: [Track] = []
                for url in vgmURLs {
                    let didAccess = url.startAccessingSecurityScopedResource()
                    defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
                    let parsed = try VGMParser.importAndCacheFile(from: url, cacheDirectoryURL: cacheDir)
                    results.append(parsed.track)
                }
                return results
            }.value

            guard let first = parsedTracks.first else { return }
            if playImmediately {
                state.queue = LibraryDomain.prependTracksToQueue(state.queue, incoming: parsedTracks)
                state.currentIndex = 0
                scheduleSave()
                playback.startTrack(first, autoPlay: true, resumePosition: 0)
                notify(
                    parsedTracks.count == 1
                        ? "Reproduciendo: \(first.title)"
                        : "\(parsedTracks.count) pistas VGM cargadas"
                )
            } else {
                let res = LibraryDomain.appendTracksToQueue(state.queue, incoming: parsedTracks, replaceExisting: true)
                state.queue = res.queue
                scheduleSave()
                notify(
                    parsedTracks.count == 1
                        ? "Añadido a la cola: \(first.title)"
                        : "\(parsedTracks.count) archivos VGM añadidos a la cola"
                )
            }
        } catch {
            notify(error.localizedDescription, isError: true)
        }
    }

    @discardableResult
    func subscribeToChannel(query: String) async throws -> (channel: SubscribedChannel, alreadySubscribed: Bool) {
        isSubscribingChannel = true
        defer { isSubscribingChannel = false }

        let resolved = try await channelFeedService.resolveChannelFeed(query: query)
        let exists = state.subscriptions.contains {
            $0.channelId == resolved.channelId ||
            $0.name.lowercased() == resolved.name.lowercased()
        }
        if exists {
            return (resolved, true)
        }
        state.subscriptions.insert(resolved, at: 0)
        scheduleSave()
        return (resolved, false)
    }

    func refreshAllChannelFeeds() async {
        guard !state.subscriptions.isEmpty else { return }
        isRefreshingFeed = true
        defer { isRefreshingFeed = false }

        let currentSubs = state.subscriptions
        let feedService = channelFeedService
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        let updated: [SubscribedChannel] = await withTaskGroup(of: (Int, SubscribedChannel).self) { group in
            for (idx, sub) in currentSubs.enumerated() {
                group.addTask {
                    let query = sub.channelId.hasPrefix("UC") ? sub.channelId : (sub.handle.isEmpty ? sub.name : sub.handle)
                    guard let latest = try? await feedService.resolveChannelFeed(query: query, nowMs: nowMs) else {
                        return (idx, sub)
                    }
                    let existingIDs = Set(sub.episodes.map(\.videoId))
                    var mergedEpisodes = sub.episodes
                    for ep in latest.episodes.reversed() where !existingIDs.contains(ep.videoId) {
                        mergedEpisodes.insert(ep, at: 0)
                    }
                    var next = sub
                    next.lastCheckedAt = nowMs
                    next.episodes = mergedEpisodes
                    return (idx, next)
                }
            }

            var ordered = currentSubs
            for await (idx, sub) in group {
                ordered[idx] = sub
            }
            return ordered
        }

        state.subscriptions = updated
        scheduleSave()
    }

    func importLibraryBackup(_ backup: AuraTubeLibraryBackup, mode: BackupImportMode) -> String {
        let result = LibraryBackupService.applyBackup(
            to: state.librarySnapshot,
            backup: backup,
            mode: mode
        )
        state.apply(snapshot: result.snapshot)
        if let playlistId = result.selectedPlaylistId {
            selectedPlaylistId = playlistId
        }
        saveImmediately()
        return result.summaryMessage
    }

    private func attachPlaybackCallbacks() {
        playback.attach(
            initialPlaybackRate: state.playbackRate,
            initialRepeatMode: state.repeatMode,
            initialCompressor: state.compressorSettings,
            callbacks: .init(
                currentQueue: { [weak self] in self?.state.queue ?? [] },
                currentIndex: { [weak self] in self?.state.currentIndex ?? 0 },
                setCurrentIndex: { [weak self] idx in
                    self?.state.currentIndex = idx
                    self?.scheduleSave()
                },
                savedPosition: { [weak self] vid in self?.state.savedPositions[vid] },
                saveTrackPosition: { [weak self] vid, sec in
                    guard let self else { return }
                    if self.state.savedPositions[vid] != sec {
                        self.state.savedPositions[vid] = sec
                        self.scheduleSave(debounceNanoseconds: 400_000_000)
                    }
                },
                recordHistory: { [weak self] track, pos in
                    guard let self else { return }
                    self.state.seenEpisodes[track.videoId] = true
                    self.state.history = LibraryDomain.recordTrackInHistory(
                        self.state.history,
                        track: track,
                        positionSec: pos
                    )
                    self.scheduleSave()
                },
                markEpisodeSeen: { [weak self] vid in
                    guard let self else { return }
                    if self.state.seenEpisodes[vid] != true {
                        self.state.seenEpisodes[vid] = true
                        self.scheduleSave()
                    }
                },
                addDailyListeningSeconds: { [weak self] dateKey, delta in
                    guard let self, delta > 0 else { return }
                    var updated = self.state.dailyListeningSeconds
                    updated[dateKey] = (updated[dateKey] ?? 0) + delta
                    self.state.dailyListeningSeconds = LibraryDomain.pruneDailyListeningRecord(updated)
                    self.scheduleSave(debounceNanoseconds: 500_000_000)
                },
                persistSettings: { [weak self] rate, repeatMode, compressor in
                    guard let self else { return }
                    self.state.playbackRate = rate
                    self.state.repeatMode = repeatMode
                    self.state.compressorSettings = compressor
                    self.scheduleSave(debounceNanoseconds: 150_000_000)
                },
                notify: { [weak self] text, isError in
                    self?.notify(text, isError: isError)
                }
            )
        )
    }
}
