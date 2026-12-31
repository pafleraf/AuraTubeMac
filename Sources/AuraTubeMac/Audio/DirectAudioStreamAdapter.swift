import AVFoundation
import Foundation
import AuraTubeCore

/// Direct HTTP/HTTPS audio stream adapter (e.g., Zophar's Domain MP3 streams)
/// using `AVPlayer` + `CoreAudioDynamicsTapController` for real-time DynamicsProcessor DSP,
/// live dB gain-reduction telemetry, and pitch-preserving `.timeDomain` speed control.
@MainActor
final class DirectAudioStreamAdapter: AudioPlaybackAdapter {
    let kind: PlaybackAdapterKind = .directHTTPStream
    private(set) var state: AdapterPlaybackState = .idle

    var onStateChange: ((AdapterPlaybackState) -> Void)?
    var onProgress: ((PlaybackProgress) -> Void)?

    private let dynamicsTap: CoreAudioDynamicsTapController

    private var player: AVPlayer?
    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?

    private var loadGeneration: Int = 0
    private var activeURLString: String = ""
    private var lastKnownTime: TimeInterval = 0
    private var lastKnownDuration: TimeInterval = 0

    private var desiredPlaying: Bool = false
    private var desiredRate: Double = 1.0
    private var desiredVolume: Double = 1.0
    private var desiredMuted: Bool = false

    init(initialCompressor: DynamicCompressorSettings = .default) {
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
        cleanupPlayer()

        loadGeneration += 1
        let gen = loadGeneration
        activeURLString = sourceIdentifier
        lastKnownTime = max(0, seconds)
        lastKnownDuration = 0
        desiredPlaying = autoPlay
        updateState(.loading)

        guard let url = URL(string: sourceIdentifier),
              url.scheme == "https" || url.scheme == "http" else {
            let msg = "La URL de audio directo no es válida."
            updateState(.failed(msg))
            throw ZopharServiceError.invalidResponse
        }

        let headers: [String: String] = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        ]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain

        // Attach real Core Audio DynamicsProcessor tap
        if let audioTracks = try? await asset.loadTracks(withMediaType: .audio),
           let firstTrack = audioTracks.first,
           loadGeneration == gen,
           let mix = dynamicsTap.buildAudioMix(for: firstTrack) {
            item.audioMix = mix
        }

        guard loadGeneration == gen else { return }

        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        avPlayer.volume = Float(desiredVolume)
        avPlayer.isMuted = desiredMuted
        self.player = avPlayer

        statusObservation = Self.observeStatus(of: item) { [weak self] status, errorMessage in
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == gen else { return }
                switch status {
                case .readyToPlay:
                    let itemDur = item.duration.seconds
                    if itemDur.isFinite && itemDur > 0 {
                        self.lastKnownDuration = itemDur
                    }
                    if seconds > 1 {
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
                    self.desiredPlaying = false
                    self.updateState(.failed(errorMessage ?? "No se pudo reproducir el stream de Zophar."))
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
                guard let self, self.loadGeneration == gen else { return }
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
                guard let self, self.loadGeneration == gen else { return }
                self.desiredPlaying = false
                self.updateState(.failed(errText ?? "Se interrumpió la transmisión de audio."))
            }
        }

        timeObserverToken = Self.addPeriodicObserver(to: avPlayer) { [weak self] currentSec, durationSec in
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == gen else { return }
                if currentSec.isFinite && currentSec >= 0 {
                    self.lastKnownTime = currentSec
                }
                if durationSec.isFinite && durationSec > 0 {
                    self.lastKnownDuration = durationSec
                }
                self.onProgress?(PlaybackProgress(currentTime: self.lastKnownTime, duration: self.lastKnownDuration))
            }
        }
    }

    func play() async {
        desiredPlaying = true
        guard let player else {
            if !activeURLString.isEmpty {
                try? await load(sourceIdentifier: activeURLString, startAt: lastKnownTime, autoPlay: true)
            }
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
