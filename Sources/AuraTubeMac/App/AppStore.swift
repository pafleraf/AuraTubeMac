import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers
import AuraTubeCore

enum SidebarDestination: Hashable, Sendable {
    case nowPlaying
    case channels
    case history
    case zophar
    case playlist(String)
}

struct AppToastMessage: Equatable, Identifiable {
    let id = UUID()
    let text: String
    let isError: Bool
}

/// Root observable application state container for AuraTube macOS.
/// Coordinates Library, Persistence, Network services, Dual PlaybackEngine, Backup, and SwiftUI views.
@MainActor
@Observable
final class AppStore {
    let appName: String = AuraTubeInfo.appName
    let coreVersion: String = AuraTubeInfo.coreVersion
    let persistence: LocalPersistenceStore
    let metadataService: YouTubeMetadataService
    let channelFeedService: YouTubeChannelFeedService
    let zopharService: ZopharMusicService
    let zopharBrowser: ZopharBrowserState = ZopharBrowserState()
    let networkMonitor: NetworkMonitor
    let playback: PlaybackEngine

    var state: PersistedAppState

    // Workspace & Navigation state (Apple HIG NavigationSplitView + Inspector)
    var selectedDestination: SidebarDestination? = .nowPlaying
    var selectedChannelFilter: String = "all"
    var channelEpisodeOrder: [String] = []
    var toolbarSearchText: String = ""

    // Popovers, inspector, sheets & async indicators
    var isAddContentPopoverPresented: Bool = false
    var isQueueInspectorPresented: Bool = false
    var isImmersiveFocusMode: Bool = false
    var isNewPlaylistSheetPresented: Bool = false
    var trackForAddToPlaylistModal: Track?
    var isResolvingURL: Bool = false
    var isParsingVGM: Bool = false
    var isSubscribingChannel: Bool = false
    var isRefreshingFeed: Bool = false
    var isImportingZopharArchive: Bool = false
    var toast: AppToastMessage?
    var activeArtworkPalette: ArtworkPalette = .fallback

    // Legacy compatibility helpers
    var selectedPlaylistId: String? {
        get {
            if case .playlist(let id) = selectedDestination { return id }
            return state.playlists.first?.id
        }
        set {
            if let id = newValue {
                selectedDestination = .playlist(id)
            }
        }
    }

    private var saveTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    init(
        persistence: LocalPersistenceStore = LocalPersistenceStore(),
        metadataService: YouTubeMetadataService = YouTubeMetadataService(),
        channelFeedService: YouTubeChannelFeedService = YouTubeChannelFeedService(),
        zopharService: ZopharMusicService = ZopharMusicService(),
        networkMonitor: NetworkMonitor = NetworkMonitor(),
        playback: PlaybackEngine = PlaybackEngine()
    ) {
        self.persistence = persistence
        self.metadataService = metadataService
        self.channelFeedService = channelFeedService
        self.zopharService = zopharService
        self.networkMonitor = networkMonitor
        self.playback = playback

        let loaded = persistence.loadState()
        self.state = loaded
        self.selectedDestination = .nowPlaying

        attachPlaybackCallbacks()
    }

    // MARK: - Computed Properties

    var isOnline: Bool {
        networkMonitor.isOnline
    }

    var preferredColorScheme: ColorScheme? {
        switch state.themeMode {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    var currentTrack: Track? {
        guard !state.queue.isEmpty else { return nil }
        let idx = max(0, min(state.currentIndex, state.queue.count - 1))
        return state.queue[idx]
    }

    var nextUpTrack: Track? {
        guard state.queue.count > 1 else { return nil }
        let nextIdx = state.currentIndex + 1
        if nextIdx < state.queue.count {
            return state.queue[nextIdx]
        }
        if playback.repeatMode == .all {
            return state.queue.first
        }
        return nil
    }

    func refreshActiveArtworkPalette() async {
        let track = currentTrack
        let extracted = await ArtworkPaletteExtractor.shared.palette(for: track)
        if currentTrack?.videoId == track?.videoId {
            activeArtworkPalette = extracted
        }
    }

    var activePlaylist: Playlist? {
        if let selectedPlaylistId, let found = state.playlists.first(where: { $0.id == selectedPlaylistId }) {
            return found
        }
        return state.playlists.first
    }

    var newCountByChannel: UnseenEpisodeCounts {
        LibraryDomain.countNewEpisodes(
            subscriptions: state.subscriptions,
            seenEpisodes: state.seenEpisodes,
            lastConnectionAt: state.lastConnectionAt
        )
    }

    var displayedChannelEpisodes: [ChannelEpisode] {
        LibraryDomain.getDisplayedChannelEpisodes(
            subscriptions: state.subscriptions,
            selectedChannelFilter: selectedChannelFilter,
            channelEpisodeOrder: channelEpisodeOrder,
            seenEpisodes: state.seenEpisodes,
            lastConnectionAt: state.lastConnectionAt
        )
    }

    var isCurrentAuthorSubscribed: Bool {
        guard let currentTrack else { return false }
        return state.subscriptions.contains { ch in
            ch.name.lowercased() == currentTrack.author.lowercased() ||
            (currentTrack.channelId != nil && ch.channelId == currentTrack.channelId)
        }
    }

    func isEpisodeNew(_ episode: ChannelEpisode) -> Bool {
        LibraryDomain.isEpisodeUnseen(
            episode,
            seenEpisodes: state.seenEpisodes,
            lastConnectionAt: state.lastConnectionAt
        )
    }

    // MARK: - Notifications & Persistence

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

    func setThemeMode(_ mode: ThemeMode) {
        state.themeMode = mode
        scheduleSave(debounceNanoseconds: 50_000_000)
        switch mode {
        case .light: notify("Tema claro activado")
        case .dark: notify("Tema oscuro activado")
        case .system: notify("Tema automático según macOS")
        }
    }

    // MARK: - Media Import (YouTube & Local VGM/VGZ)

    func resolveTrack(from urlOrID: String) async throws -> Track {
        isResolvingURL = true
        defer { isResolvingURL = false }
        return try await metadataService.resolveTrack(from: urlOrID)
    }

    @discardableResult
    func addYouTubeURL(_ rawURL: String, playImmediately: Bool = true) async -> Bool {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            notify("Introduce o pega un enlace de YouTube válido", isError: true)
            return false
        }
        guard YouTubeIDExtractor.extract(from: trimmed) != nil else {
            notify("Enlace no reconocido. Usa una dirección de youtube.com o youtu.be", isError: true)
            return false
        }

        do {
            let track = try await resolveTrack(from: trimmed)
            isAddContentPopoverPresented = false
            if playImmediately {
                state.queue = LibraryDomain.prependTracksToQueue(state.queue, incoming: [track])
                state.currentIndex = 0
                scheduleSave()
                playback.startTrack(track, autoPlay: true, resumePosition: 0)
                notify("Reproduciendo: \(track.title)")
            } else {
                enqueueSingleTrack(track, duplicateMsg: "La pista ya está en la cola")
            }
            return true
        } catch {
            notify(error.localizedDescription, isError: true)
            return false
        }
    }

    @discardableResult
    func pasteAndPlayFromClipboard() async -> Bool {
        guard let raw = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            notify("El portapapeles está vacío", isError: true)
            return false
        }
        guard YouTubeIDExtractor.extract(from: raw) != nil else {
            notify("El texto del portapapeles no es un enlace de YouTube válido", isError: true)
            return false
        }
        return await addYouTubeURL(raw, playImmediately: true)
    }

    func openVGMFilePanel(playImmediately: Bool = true) {
        let panel = NSOpenPanel()
        panel.title = "Seleccionar archivos de música retro (.vgm / .vgz)"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK {
            let urls = panel.urls
            Task {
                await importVGMFiles(urls: urls, playImmediately: playImmediately)
            }
        }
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
            isAddContentPopoverPresented = false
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

    // MARK: - Queue Operations

    func playSpecificTrack(_ track: Track, resumeSec: TimeInterval = 0) {
        if let existingIdx = state.queue.firstIndex(where: { $0.videoId == track.videoId }) {
            state.currentIndex = existingIdx
        } else {
            state.queue = LibraryDomain.prependTracksToQueue(state.queue, incoming: [track])
            state.currentIndex = 0
        }
        scheduleSave()
        playback.startTrack(track, autoPlay: true, resumePosition: resumeSec)
        notify("Reproduciendo: \(track.title)")
    }

    @discardableResult
    func enqueueSingleTrack(_ track: Track, duplicateMsg: String = "El vídeo ya está en la cola") -> Bool {
        state.seenEpisodes[track.videoId] = true
        if state.queue.contains(where: { $0.videoId == track.videoId }) {
            notify(duplicateMsg)
            return false
        }
        state.queue.append(track)
        scheduleSave()
        notify("Añadido a la cola: \(track.title)")
        return true
    }

    func reorderQueue(fromIndex: Int, toIndex: Int) {
        let res = LibraryDomain.reorderQueue(state.queue, currentIndex: state.currentIndex, fromIndex: fromIndex, toIndex: toIndex)
        state.queue = res.queue
        state.currentIndex = res.currentIndex
        scheduleSave()
    }

    func moveQueueOffsets(from source: IndexSet, to destination: Int) {
        guard let fromIdx = source.first else { return }
        let targetIdx = destination > fromIdx ? destination - 1 : destination
        reorderQueue(fromIndex: fromIdx, toIndex: targetIdx)
    }

    func removeQueueTrack(at index: Int) {
        let res = LibraryDomain.removeTrackFromQueue(state.queue, currentIndex: state.currentIndex, at: index)
        if let error = res.error {
            notify(error, isError: true)
            return
        }
        let wasPlaying = playback.isPlaying
        state.queue = res.queue
        state.currentIndex = res.currentIndex
        scheduleSave()
        if res.removedCurrent, let nextTrack = currentTrack {
            playback.startTrack(nextTrack, autoPlay: wasPlaying, resumePosition: 0)
        }
    }

    func saveQueueAsPlaylist() {
        guard !state.queue.isEmpty else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "dd MMM"
        let dateLabel = formatter.string(from: Date())
        let res = LibraryDomain.createPlaylistEntry(
            in: state.playlists,
            name: "Cola guardada (\(dateLabel))",
            description: "\(state.queue.count) pistas de audio",
            tracks: state.queue
        )
        state.playlists = res.playlists
        selectedDestination = .playlist(res.created.id)
        scheduleSave()
        notify("Cola guardada como lista \"\(res.created.name)\"")
    }

    // MARK: - Playlists Operations

    func createPlaylist(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let res = LibraryDomain.createPlaylistEntry(
            in: state.playlists,
            name: trimmed,
            description: "Lista personalizada"
        )
        state.playlists = res.playlists
        selectedDestination = .playlist(res.created.id)
        scheduleSave()
        notify("Lista \"\(trimmed)\" creada")
    }

    func createPlaylistWithTrack(name: String, description: String = "Lista personalizada", track: Track) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let res = LibraryDomain.createPlaylistEntry(
            in: state.playlists,
            name: trimmed,
            description: description,
            tracks: [track]
        )
        state.playlists = res.playlists
        selectedPlaylistId = res.created.id
        scheduleSave()
        notify("Lista \"\(trimmed)\" creada con 1 pista")
    }

    func addTrackToPlaylist(playlistId: String, track: Track) {
        let res = LibraryDomain.addTrackToPlaylistEntry(in: state.playlists, playlistId: playlistId, track: track)
        state.playlists = res.playlists
        scheduleSave()
        if res.alreadyExists {
            notify("\"\(track.title)\" ya está en \(res.playlistName)")
        } else if !res.playlistName.isEmpty {
            notify("Añadido a \(res.playlistName)")
        }
    }

    func playEntirePlaylist(_ playlist: Playlist, startIndex: Int = 0) {
        guard !playlist.tracks.isEmpty else {
            notify("Esta lista aún no tiene pistas", isError: true)
            return
        }
        let safeIndex = max(0, min(startIndex, playlist.tracks.count - 1))
        let target = playlist.tracks[safeIndex]
        state.queue = playlist.tracks
        state.currentIndex = safeIndex
        scheduleSave()
        playback.startTrack(target, autoPlay: true, resumePosition: 0)
        notify("Reproduciendo lista: \(playlist.name)")
    }

    func deletePlaylist(id: String) {
        state.playlists.removeAll { $0.id == id }
        if case .playlist(let currentId) = selectedDestination, currentId == id {
            selectedDestination = state.playlists.first.map { .playlist($0.id) } ?? .nowPlaying
        }
        scheduleSave()
        notify("Lista eliminada")
    }

    func removeTrackFromPlaylist(playlistId: String, videoId: String) {
        state.playlists = state.playlists.map { pl in
            guard pl.id == playlistId else { return pl }
            var updated = pl
            updated.tracks.removeAll { $0.videoId == videoId }
            return updated
        }
        scheduleSave()
        notify("Pista eliminada de la lista")
    }

    func reorderPlaylistTrack(playlistId: String, fromIndex: Int, toIndex: Int) {
        state.playlists = LibraryDomain.reorderPlaylistTracks(
            in: state.playlists,
            playlistId: playlistId,
            fromIndex: fromIndex,
            toIndex: toIndex
        )
        scheduleSave()
    }

    func movePlaylistTrackOffsets(playlistId: String, from source: IndexSet, to destination: Int) {
        guard let fromIdx = source.first else { return }
        let targetIdx = destination > fromIdx ? destination - 1 : destination
        reorderPlaylistTrack(playlistId: playlistId, fromIndex: fromIdx, toIndex: targetIdx)
    }

    // MARK: - Listening History Operations

    func deleteHistoryItem(id: String) {
        state.history.removeAll { $0.id == id }
        scheduleSave()
        notify("Pista eliminada del historial")
    }

    func clearHistory() {
        state.history = []
        scheduleSave()
        notify("Historial de escucha borrado")
    }

    // MARK: - Channel Subscriptions Operations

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
            notify("Ya estás suscrito a \(resolved.name)")
            selectedChannelFilter = resolved.channelId
            return (resolved, true)
        }
        state.subscriptions.insert(resolved, at: 0)
        selectedChannelFilter = resolved.channelId
        scheduleSave()
        notify("Suscrito a \(resolved.name) (\(resolved.episodes.count) episodios)")
        return (resolved, false)
    }

    func toggleSubscribeCurrentTrack() async {
        guard let currentTrack else { return }
        if isCurrentAuthorSubscribed {
            if let matched = state.subscriptions.first(where: {
                $0.name.lowercased() == currentTrack.author.lowercased() ||
                (currentTrack.channelId != nil && $0.channelId == currentTrack.channelId)
            }) {
                selectedChannelFilter = matched.channelId
                selectedDestination = .channels
            }
            return
        }
        do {
            let query = currentTrack.channelId ?? currentTrack.author
            _ = try await subscribeToChannel(query: query)
        } catch {
            notify(error.localizedDescription, isError: true)
        }
    }

    func unsubscribeChannel(channelId: String, name: String) {
        state.subscriptions.removeAll { $0.channelId == channelId }
        if selectedChannelFilter == channelId {
            selectedChannelFilter = "all"
        }
        scheduleSave()
        notify("Suscripción a \(name) cancelada")
    }

    func markAllEpisodesAsSeen() {
        state.seenEpisodes = LibraryDomain.markChannelEpisodesSeen(
            subscriptions: state.subscriptions,
            seenEpisodes: state.seenEpisodes,
            selectedChannelFilter: selectedChannelFilter
        )
        state.lastConnectionAt = Int64(Date().timeIntervalSince1970 * 1000)
        scheduleSave()
        notify("Todos los episodios marcados como vistos")
    }

    func deleteChannelEpisode(channelId: String, videoId: String) {
        state.subscriptions = state.subscriptions.map { ch in
            guard ch.channelId == channelId else { return ch }
            var updated = ch
            updated.episodes.removeAll { $0.videoId == videoId }
            return updated
        }
        channelEpisodeOrder.removeAll { $0 == videoId }
        scheduleSave()
        notify("Episodio eliminado del canal")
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
        notify("Feed de canales actualizado")
    }

    // MARK: - JSON Backup v2

    var lastBackupExportLabel: String?

    func exportLibraryBackupWithPanel() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let defaultName = "audiowave-backup-\(formatter.string(from: Date())).json"

        let panel = NSSavePanel()
        panel.title = "Exportar copia de seguridad de AudioWave"
        panel.nameFieldStringValue = defaultName
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        do {
            try persistence.exportBackup(from: state, to: destinationURL)
            let timeFmt = DateFormatter()
            timeFmt.locale = Locale(identifier: "es_ES")
            timeFmt.dateFormat = "HH:mm"
            lastBackupExportLabel = "\(destinationURL.lastPathComponent) (\(timeFmt.string(from: Date())))"
            notify("Copia exportada: \(state.playlists.count) listas y \(state.queue.count) pistas")
        } catch {
            notify("No se pudo exportar la copia: \(error.localizedDescription)", isError: true)
        }
    }

    func importLibraryBackupWithPanel(mode: BackupImportMode) {
        let panel = NSOpenPanel()
        panel.title = "Importar copia de seguridad JSON de AudioWave"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        guard panel.runModal() == .OK, let sourceURL = panel.url else { return }

        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        do {
            let backup = try persistence.importBackup(from: sourceURL)
            _ = importLibraryBackup(backup, mode: mode)
        } catch {
            notify(error.localizedDescription, isError: true)
        }
    }

    func revealDataFolderInFinder() {
        try? persistence.ensureDirectoriesExist()
        NSWorkspace.shared.open(persistence.baseDirectoryURL)
    }

    func handleIncomingURLs(_ urls: [URL]) {
        let vgmURLs = urls.filter { $0.isFileURL && ["vgm", "vgz"].contains($0.pathExtension.lowercased()) }
        if !vgmURLs.isEmpty {
            Task {
                await importVGMFiles(urls: vgmURLs, playImmediately: true)
            }
            return
        }

        if let firstWebURL = urls.first(where: { !$0.isFileURL }),
           YouTubeIDExtractor.extract(from: firstWebURL.absoluteString) != nil {
            Task {
                await addYouTubeURL(firstWebURL.absoluteString, playImmediately: true)
            }
        }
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
        notify(result.summaryMessage)
        return result.summaryMessage
    }

    func chooseYtDlpExecutableWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Seleccionar ejecutable yt-dlp"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.showsHiddenFiles = true

        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
        Task {
            await playback.setYtDlpCustomPath(selectedURL.path)
            if playback.ytDlpStatus.isAvailable {
                notify("yt-dlp configurado en \(selectedURL.lastPathComponent)")
            } else {
                notify("El archivo seleccionado no parece un ejecutable yt-dlp válido", isError: true)
            }
        }
    }

    func copyBrewInstallYtDlpCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("brew install yt-dlp", forType: .string)
        notify("Comando `brew install yt-dlp` copiado al portapapeles")
    }

    // MARK: - Zophar's Domain Music Actions

    func playZopharAlbum(_ game: ZopharGamePage, startIndex: Int = 0) {
        let tracks = game.makeAllDirectTracks()
        guard !tracks.isEmpty else {
            notify("Este juego no tiene pistas reproducibles disponibles", isError: true)
            return
        }
        let safeIndex = max(0, min(startIndex, tracks.count - 1))
        state.queue = tracks
        state.currentIndex = safeIndex
        scheduleSave()
        playback.startTrack(tracks[safeIndex], autoPlay: true, resumePosition: 0)
        notify("Reproduciendo: \(tracks[safeIndex].title)")
    }

    func saveZopharAlbumAsPlaylist(_ game: ZopharGamePage) {
        let tracks = game.makeAllDirectTracks()
        guard !tracks.isEmpty else {
            notify("Este juego no tiene pistas para guardar", isError: true)
            return
        }
        let res = LibraryDomain.createPlaylistEntry(
            in: state.playlists,
            name: "\(game.title) (\(game.consoleName))",
            description: "Zophar's Domain · \(tracks.count) pistas",
            tracks: tracks
        )
        state.playlists = res.playlists
        scheduleSave()
        notify("Álbum guardado como lista \"\(res.created.name)\"")
    }

    func importOriginalZopharVGM(_ game: ZopharGamePage) async {
        guard !isImportingZopharArchive else { return }
        isImportingZopharArchive = true
        defer { isImportingZopharArchive = false }

        do {
            let tracks = try await ZopharArchiveImporter.importOriginalVGMTracks(
                from: game,
                cacheDirectoryURL: persistence.vgmCacheDirectoryURL
            )
            guard let first = tracks.first else { return }
            state.queue = tracks
            state.currentIndex = 0
            scheduleSave()
            playback.startTrack(first, autoPlay: true, resumePosition: 0)
            notify("Importadas \(tracks.count) pistas VGM/VGZ originales de \(game.title)")
        } catch {
            notify(error.localizedDescription, isError: true)
        }
    }

    private func attachPlaybackCallbacks() {
        playback.attach(
            initialPlaybackRate: state.playbackRate,
            initialRepeatMode: state.repeatMode,
            initialCompressor: state.compressorSettings,
            initialEngineMode: state.youtubeEngineMode,
            initialYtDlpPath: state.ytDlpCustomPath,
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
                persistSettings: { [weak self] rate, repeatMode, compressor, engineMode, ytDlpPath in
                    guard let self else { return }
                    self.state.playbackRate = rate
                    self.state.repeatMode = repeatMode
                    self.state.compressorSettings = compressor
                    self.state.youtubeEngineMode = engineMode
                    self.state.ytDlpCustomPath = ytDlpPath
                    self.scheduleSave(debounceNanoseconds: 150_000_000)
                },
                notify: { [weak self] text, isError in
                    self?.notify(text, isError: isError)
                }
            )
        )
    }
}
