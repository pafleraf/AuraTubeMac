import AppKit
import Foundation
import MediaPlayer
import AuraTubeCore

/// Bridges AuraTube playback state with macOS Control Center, Lock Screen, AirPods, and keyboard media keys.
@MainActor
final class NowPlayingController {
    struct Handlers {
        var onPlay: () -> Void
        var onPause: () -> Void
        var onTogglePlayPause: () -> Void
        var onNextTrack: () -> Void
        var onPrevTrack: () -> Void
        var onSeekAbsolute: (TimeInterval) -> Void
        var onSeekByDelta: (TimeInterval) -> Void
    }

    private let handlers: Handlers
    private var artworkDataCache: [String: Data] = [:]
    private var artworkTask: Task<Void, Never>?
    private var lastTrackID: String?
    private var currentArtwork: MPMediaItemArtwork?

    init(handlers: Handlers) {
        self.handlers = handlers
        configureRemoteCommands()
    }

    deinit {
        artworkTask?.cancel()
    }

    func update(
        track: Track?,
        isPlaying: Bool,
        currentTime: TimeInterval,
        duration: TimeInterval,
        playbackRate: Double
    ) {
        let center = MPNowPlayingInfoCenter.default()

        guard let track else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            lastTrackID = nil
            currentArtwork = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.author,
            MPMediaItemPropertyAlbumTitle: AuraTubeInfo.appName,
            MPMediaItemPropertyPlaybackDuration: max(1, duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, currentTime),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: playbackRate
        ]

        if let currentArtwork {
            info[MPMediaItemPropertyArtwork] = currentArtwork
        }

        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused

        if lastTrackID != track.videoId {
            lastTrackID = track.videoId
            loadArtworkIfNeeded(for: track)
        }
    }

    private func loadArtworkIfNeeded(for track: Track) {
        artworkTask?.cancel()
        currentArtwork = nil

        if let cached = artworkDataCache[track.thumbnailUrl],
           let artwork = Self.makeArtwork(from: cached) {
            currentArtwork = artwork
            applyArtworkToNowPlaying(artwork)
            return
        }

        guard !track.thumbnailUrl.isEmpty,
              let url = URL(string: track.thumbnailUrl),
              url.scheme == "https" || url.scheme == "http" else {
            return
        }

        let thumbKey = track.thumbnailUrl
        let expectedVideoID = track.videoId

        artworkTask = Task { @MainActor [weak self] in
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !Task.isCancelled,
                  let self,
                  self.lastTrackID == expectedVideoID,
                  let artwork = Self.makeArtwork(from: data) else {
                return
            }
            if self.artworkDataCache.count > 64 {
                self.artworkDataCache.removeAll(keepingCapacity: true)
            }
            self.artworkDataCache[thumbKey] = data
            self.currentArtwork = artwork
            self.applyArtworkToNowPlaying(artwork)
        }
    }

    private func applyArtworkToNowPlaying(_ artwork: MPMediaItemArtwork) {
        let center = MPNowPlayingInfoCenter.default()
        var info = center.nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyArtwork] = artwork
        center.nowPlayingInfo = info
    }

    private static func makeArtwork(from imageData: Data) -> MPMediaItemArtwork? {
        guard let img = NSImage(data: imageData) else { return nil }
        let size = img.size
        guard size.width > 0 && size.height > 0 else { return nil }
        return MPMediaItemArtwork(boundsSize: size) { _ in
            NSImage(data: imageData) ?? NSImage(size: size)
        }
    }

    private func configureRemoteCommands() {
        let commandCenter = MPRemoteCommandCenter.shared()

        commandCenter.playCommand.isEnabled = true
        commandCenter.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers.onPlay() }
            return .success
        }

        commandCenter.pauseCommand.isEnabled = true
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers.onPause() }
            return .success
        }

        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers.onTogglePlayPause() }
            return .success
        }

        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers.onNextTrack() }
            return .success
        }

        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.handlers.onPrevTrack() }
            return .success
        }

        commandCenter.changePlaybackPositionCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let targetSec = posEvent.positionTime
            Task { @MainActor [weak self] in self?.handlers.onSeekAbsolute(targetSec) }
            return .success
        }

        commandCenter.skipBackwardCommand.isEnabled = true
        commandCenter.skipBackwardCommand.preferredIntervals = [10]
        commandCenter.skipBackwardCommand.addTarget { [weak self] event in
            let offset = (event as? MPSkipIntervalCommandEvent)?.interval ?? 10
            Task { @MainActor [weak self] in self?.handlers.onSeekByDelta(-offset) }
            return .success
        }

        commandCenter.skipForwardCommand.isEnabled = true
        commandCenter.skipForwardCommand.preferredIntervals = [10]
        commandCenter.skipForwardCommand.addTarget { [weak self] event in
            let offset = (event as? MPSkipIntervalCommandEvent)?.interval ?? 10
            Task { @MainActor [weak self] in self?.handlers.onSeekByDelta(offset) }
            return .success
        }
    }
}
