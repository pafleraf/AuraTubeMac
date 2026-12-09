import Foundation
import Observation
import AuraTubeCore

/// Root observable application state container for AuraTube macOS.
/// Coordinates Library, Persistence, Network services, Backup, and upcoming PlaybackEngine.
@MainActor
@Observable
final class AppStore {
    let appName: String = AuraTubeInfo.appName
    let coreVersion: String = AuraTubeInfo.coreVersion
    let persistence: LocalPersistenceStore
    let metadataService: YouTubeMetadataService
    let channelFeedService: YouTubeChannelFeedService
    let networkMonitor: NetworkMonitor

    var state: PersistedAppState
    var selectedPlaylistId: String?
    var isResolvingURL: Bool = false
    var isSubscribingChannel: Bool = false
    var isRefreshingFeed: Bool = false
    var statusMessage: String = "Fase 2 lista · Servicios nativos de YouTube y NWPathMonitor activos"

    private var saveTask: Task<Void, Never>?

    init(
        persistence: LocalPersistenceStore = LocalPersistenceStore(),
        metadataService: YouTubeMetadataService = YouTubeMetadataService(),
        channelFeedService: YouTubeChannelFeedService = YouTubeChannelFeedService(),
        networkMonitor: NetworkMonitor = NetworkMonitor()
    ) {
        self.persistence = persistence
        self.metadataService = metadataService
        self.channelFeedService = channelFeedService
        self.networkMonitor = networkMonitor

        let loaded = persistence.loadState()
        self.state = loaded
        self.selectedPlaylistId = loaded.playlists.first?.id
    }

    var isOnline: Bool {
        networkMonitor.isOnline
    }

    var currentTrack: Track? {
        guard !state.queue.isEmpty else { return nil }
        let idx = max(0, min(state.currentIndex, state.queue.count - 1))
        return state.queue[idx]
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
        try? persistence.saveState(state)
    }

    func resolveTrack(from urlOrID: String) async throws -> Track {
        isResolvingURL = true
        defer { isResolvingURL = false }
        return try await metadataService.resolveTrack(from: urlOrID)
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
}
