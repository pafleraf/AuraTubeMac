import AVFoundation
import Foundation
import AuraTubeCore

/// Native macOS YouTube audio adapter powered by `yt-dlp` + `AVPlayer` + `CoreAudioDynamicsTapController`.
/// Streams M4A/AAC & HLS natively in Core Audio with real DynamicsProcessor DSP, pitch-preserving speed,
/// and automatic transparent refresh when YouTube stream URLs expire (~6 hours).
@MainActor
final class YouTubeNativeAVPlayerAdapter: AudioPlaybackAdapter {
    let kind: PlaybackAdapterKind = .youtubeNativeAVPlayer
    private(set) var state: AdapterPlaybackState = .idle
    private(set) var lastResolvedStream: YtDlpResolvedStream?

    var onStateChange: ((AdapterPlaybackState) -> Void)?
    var onProgress: ((PlaybackProgress) -> Void)?
    var onQualityChange: ((AudioQualityEstimate) -> Void)?

    let resolver: YtDlpResolver
    private let dynamicsTap: CoreAudioDynamicsTapController

    private var player: AVPlayer?
    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?

    private var loadTask: Task<Void, Never>?
    private var activeVideoId: String = ""
    private var loadGeneration: Int = 0
    private var lastKnownTime: TimeInterval = 0
    private var lastKnownDuration: TimeInterval = 0
    private var didAttemptRefreshForCurrentLoad: Bool = false

    private var desiredPlaying: Bool = false
    private var desiredRate: Double = 1.0
    private var desiredVolume: Double = 1.0
    private var desiredMuted: Bool = false

    init(
        resolver: YtDlpResolver = YtDlpResolver(),
        initialCompressor: DynamicCompressorSettings = .default
    ) {
        self.resolver = resolver
        self.dynamicsTap = CoreAudioDynamicsTapController(initialSettings: initialCompressor)
    }

    func updateCompressorSettings(_ settings: DynamicCompressorSettings) {
        dynamicsTap.updateSettings(settings)
    }

    func currentGainReductionDb() -> Double {
        guard state == .playing else { return 0.0 }
        return dynamicsTap.currentGainReductionDb()
    }

    func load(sourceIdentifier: String, startAt seconds: TimeInterval, autoPlay: Bool) async throws {
        loadTask?.cancel()
        cleanupPlayer()

        loadGeneration += 1
        let gen = loadGeneration
        activeVideoId = sourceIdentifier
        lastKnownTime = max(0, seconds)
        lastKnownDuration = 0
        desiredPlaying = autoPlay
        didAttemptRefreshForCurrentLoad = false
        updateState(.loading)

        let resolved = try await resolver.resolveStream(for: sourceIdentifier, forceRefresh: false)
        guard loadGeneration == gen else { return }

        lastResolvedStream = resolved
        reportQuality(for: resolved)
        if let dur = resolved.durationSeconds, dur > 0 {
            lastKnownDuration = dur
            onProgress?(PlaybackProgress(currentTime: lastKnownTime, duration: dur))
        }

        await configurePlayer(with: resolved, startAt: seconds, autoPlay: autoPlay, generation: gen)
    }

    func play() async {
        desiredPlaying = true
        guard let player else {
            if !activeVideoId.isEmpty {
                try? await load(sourceIdentifier: activeVideoId, startAt: lastKnownTime, autoPlay: true)
            }
            return
        }

        // If the cached YouTube URL expired while paused overnight, transparently re-extract and resume!
        if let stream = lastResolvedStream, stream.isExpired(), !activeVideoId.isEmpty {
            await refreshExpiredStream(resumeAt: lastKnownTime, autoPlay: true)
            return
        }

        player.playImmediately(atRate: Float(desiredRate))
        updateState(.playing)
    }

    func pause() async {
        desiredPlaying = false
        player?.pause()
        updateState(.paused)
    }

    func stop() async {
        loadTask?.cancel()
        loadGeneration += 1
        desiredPlaying = false
        cleanupPlayer()
        updateState(.idle)
    }

    func seek(to seconds: TimeInterval) async {
        let clamped = max(0, seconds)
        lastKnownTime = clamped
        guard let player else { return }
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        onProgress?(PlaybackProgress(currentTime: clamped, duration: lastKnownDuration))
    }

    func setPlaybackRate(_ rate: Double) async {
        desiredRate = max(0.5, min(2.0, rate))
        if desiredPlaying, let player, player.timeControlStatus != .paused {
            player.rate = Float(desiredRate)
        }
    }

    func setVolume(_ volume: Double) async {
        desiredVolume = max(0, min(1, volume))
        player?.volume = Float(desiredVolume)
    }

    func setMuted(_ muted: Bool) async {
        desiredMuted = muted
        player?.isMuted = muted
    }

    // MARK: - AVPlayer & DSP Setup

    private func configurePlayer(
        with resolved: YtDlpResolvedStream,
        startAt seconds: TimeInterval,
        autoPlay: Bool,
        generation: Int
    ) async {
        var assetOptions: [String: Any] = [:]
        if !resolved.httpHeaders.isEmpty {
            assetOptions["AVURLAssetHTTPHeaderFieldsKey"] = resolved.httpHeaders
        }

        let asset = AVURLAsset(url: resolved.streamURL, options: assetOptions)
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain

        // Attach real Core Audio DynamicsProcessor tap for VOD streams exposing an audio track
        if !resolved.isLive {
            if let audioTracks = try? await asset.loadTracks(withMediaType: .audio),
               let firstTrack = audioTracks.first,
               loadGeneration == generation,
               let mix = dynamicsTap.buildAudioMix(for: firstTrack) {
                item.audioMix = mix
            }
        }

        guard loadGeneration == generation else { return }

        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        avPlayer.volume = Float(desiredVolume)
        avPlayer.isMuted = desiredMuted
        self.player = avPlayer

        // Observe player item readiness / failure (nonisolated callback -> MainActor hop)
        statusObservation = Self.observeStatus(of: item) { [weak self] status, errorMessage in
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                switch status {
                case .readyToPlay:
                    let itemDur = item.duration.seconds
                    if itemDur.isFinite && itemDur > 0 {
                        self.lastKnownDuration = itemDur
                    }
                    if seconds > 1 && !resolved.isLive {
                        let target = CMTime(seconds: seconds, preferredTimescale: 600)
                        await avPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                    if self.desiredPlaying {
                        avPlayer.playImmediately(atRate: Float(self.desiredRate))
                        self.updateState(.playing)
                    } else {
                        avPlayer.pause()
                        self.updateState(.paused)
                    }

                case .failed:
                    await self.handlePlaybackFailure(
                        message: errorMessage ?? "Error de reproducción en AVPlayer.",
                        generation: generation
                    )

                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.desiredPlaying = false
                self.updateState(.ended)
            }
        }

        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let errText = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                await self.handlePlaybackFailure(
                    message: errText ?? "El stream de audio se interrumpió.",
                    generation: generation
                )
            }
        }

        timeObserverToken = Self.addPeriodicObserver(to: avPlayer) { [weak self] currentSec, durationSec in
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                if currentSec.isFinite && currentSec >= 0 {
                    self.lastKnownTime = currentSec
                }
                if durationSec.isFinite && durationSec > 0 {
                    self.lastKnownDuration = durationSec
                }
                let effectiveDur = self.lastKnownDuration > 0
                    ? self.lastKnownDuration
                    : (self.lastResolvedStream?.durationSeconds ?? 0)
                self.onProgress?(PlaybackProgress(currentTime: self.lastKnownTime, duration: effectiveDur))
            }
        }
    }

    private func handlePlaybackFailure(message: String, generation: Int) async {
        guard loadGeneration == generation else { return }
        // Attempt one transparent re-extraction (handles expired YouTube 403 stream URLs)
        if !didAttemptRefreshForCurrentLoad && !activeVideoId.isEmpty {
            didAttemptRefreshForCurrentLoad = true
            await refreshExpiredStream(resumeAt: lastKnownTime, autoPlay: desiredPlaying)
            return
        }
        desiredPlaying = false
        updateState(.failed(message))
    }

    private func refreshExpiredStream(resumeAt seconds: TimeInterval, autoPlay: Bool) async {
        let vid = activeVideoId
        guard !vid.isEmpty else { return }
        await resolver.invalidateCache(for: vid)

        let gen = loadGeneration
        cleanupPlayer()
        updateState(.loading)

        do {
            let fresh = try await resolver.resolveStream(for: vid, forceRefresh: true)
            guard loadGeneration == gen else { return }
            lastResolvedStream = fresh
            reportQuality(for: fresh)
            await configurePlayer(with: fresh, startAt: seconds, autoPlay: autoPlay, generation: gen)
        } catch {
            guard loadGeneration == gen else { return }
            desiredPlaying = false
            updateState(.failed(error.localizedDescription))
        }
    }

    private func reportQuality(for stream: YtDlpResolvedStream) {
        let tier: AudioQualityEstimate.TierLabel
        if stream.bitrateKbps >= 120 {
            tier = .hq
        } else if stream.bitrateKbps >= 80 {
            tier = .standard
        } else {
            tier = .saver
        }
        onQualityChange?(
            AudioQualityEstimate(
                bitrateKbps: stream.bitrateKbps,
                codec: stream.codec,
                tierLabel: tier,
                rawQuality: "native-\(stream.codec.lowercased())"
            )
        )
    }

    private func cleanupPlayer() {
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        if let failObserver {
            NotificationCenter.default.removeObserver(failObserver)
        }
        failObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private func updateState(_ next: AdapterPlaybackState) {
        state = next
        onStateChange?(next)
    }

    // MARK: - Swift 6 nonisolated Callback Helpers

    nonisolated private static func observeStatus(
        of item: AVPlayerItem,
        handler: @escaping @Sendable (AVPlayerItem.Status, String?) -> Void
    ) -> NSKeyValueObservation {
        item.observe(\.status, options: [.initial, .new]) { observedItem, _ in
            handler(observedItem.status, observedItem.error?.localizedDescription)
        }
    }

    nonisolated private static func addPeriodicObserver(
        to player: AVPlayer,
        handler: @escaping @Sendable (Double, Double) -> Void
    ) -> Any {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        return player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak player] time in
            let dur = player?.currentItem?.duration.seconds ?? 0
            handler(time.seconds, dur)
        }
    }
}
