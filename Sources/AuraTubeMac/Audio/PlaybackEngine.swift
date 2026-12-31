import Foundation
import Observation
import AuraTubeCore

/// Unified multi-adapter playback orchestrator coordinating:
/// 1. Native YouTube (`yt-dlp` + `AVPlayer` + `CoreAudioDynamicsTap` DSP)
/// 2. Fallback YouTube (`WKWebView` + IFrame API in permanent offscreen window)
/// 3. Native VGM/VGZ (`AVAudioEngine` + `DynamicsProcessor` DSP)
/// Plus Sleep Timer (5s fade-out), live dB gain reduction telemetry, daily stats, and macOS Now Playing.
@MainActor
@Observable
final class PlaybackEngine {
    struct Callbacks {
        var currentQueue: () -> [Track]
        var currentIndex: () -> Int
        var setCurrentIndex: (Int) -> Void
        var savedPosition: (String) -> Int?
        var saveTrackPosition: (String, Int) -> Void
        var recordHistory: (Track, Double) -> Void
        var markEpisodeSeen: (String) -> Void
        var addDailyListeningSeconds: (String, Int) -> Void
        var persistSettings: (
            _ playbackRate: Double,
            _ repeatMode: RepeatMode,
            _ compressor: DynamicCompressorSettings,
            _ youtubeEngineMode: YouTubeEngineMode,
            _ ytDlpCustomPath: String?
        ) -> Void
        var notify: (String, Bool) -> Void
    }

    let ytDlpResolver: YtDlpResolver
    let nativeYouTubeAdapter: YouTubeNativeAVPlayerAdapter
    let youtubeAdapter: YouTubeWKBridgeAdapter
    let directHTTPAdapter: DirectAudioStreamAdapter
    let vgmAdapter: VGMAudioEngineAdapter

    private(set) var isPlaying: Bool = false
    private(set) var isBuffering: Bool = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var activeAdapterKind: PlaybackAdapterKind?
    private(set) var audioQuality: AudioQualityEstimate = .fromYouTubeQuality("hd1080")
    private(set) var liveGainReductionDb: Double = 0.0
    private(set) var ytDlpStatus: YtDlpStatus = .notFound
    private(set) var isCheckingYtDlp: Bool = false

    var volume: Double = 1.0
    var isMuted: Bool = false
    var playbackRate: Double = 1.0
    var repeatMode: RepeatMode = .off
    var compressorSettings: DynamicCompressorSettings = .default
    var youtubeEngineMode: YouTubeEngineMode = .auto
    var ytDlpCustomPath: String?

    // Sleep Timer state
    private(set) var sleepRemainingSec: Int?
    private(set) var sleepOnTrackEnd: Bool = false

    private var callbacks: Callbacks?
    private var nowPlayingController: NowPlayingController?
    private var loadedTrackID: String?
    private var lastSavedSec: Int = -1
    private var trackRampScale: Double = 1.0
    private var playbackSessionID: Int = 0
    private var activeStartPosition: TimeInterval = 0

    private var startTask: Task<Void, Never>?
    private var rampTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var listeningStatsTask: Task<Void, Never>?
    private var telemetryTask: Task<Void, Never>?
    private var pendingStatsDateKey: String = TimeFormatting.localDateKey()
    private var pendingStatsSeconds: Int = 0

    init(
        ytDlpResolver: YtDlpResolver = YtDlpResolver(),
        youtubeAdapter: YouTubeWKBridgeAdapter = YouTubeWKBridgeAdapter(),
        directHTTPAdapter: DirectAudioStreamAdapter = DirectAudioStreamAdapter(),
        vgmAdapter: VGMAudioEngineAdapter = VGMAudioEngineAdapter()
    ) {
        self.ytDlpResolver = ytDlpResolver
        self.nativeYouTubeAdapter = YouTubeNativeAVPlayerAdapter(resolver: ytDlpResolver)
        self.youtubeAdapter = youtubeAdapter
        self.directHTTPAdapter = directHTTPAdapter
        self.vgmAdapter = vgmAdapter
        wireAdapters()
    }

    func attach(
        initialPlaybackRate: Double,
        initialRepeatMode: RepeatMode,
        initialCompressor: DynamicCompressorSettings,
        initialEngineMode: YouTubeEngineMode,
        initialYtDlpPath: String?,
        callbacks: Callbacks
    ) {
        self.callbacks = callbacks
        self.playbackRate = PlaybackSpeedOptions.sanitized(initialPlaybackRate)
        self.repeatMode = initialRepeatMode
        self.compressorSettings = initialCompressor
        self.youtubeEngineMode = initialEngineMode
        self.ytDlpCustomPath = initialYtDlpPath

        nativeYouTubeAdapter.updateCompressorSettings(initialCompressor)
        directHTTPAdapter.updateCompressorSettings(initialCompressor)
        vgmAdapter.updateCompressorSettings(initialCompressor)

        self.nowPlayingController = NowPlayingController(
            handlers: .init(
                onPlay: { [weak self] in self?.playOrResume() },
                onPause: { [weak self] in self?.pause() },
                onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
                onNextTrack: { [weak self] in self?.nextTrack() },
                onPrevTrack: { [weak self] in self?.previousTrack() },
                onSeekAbsolute: { [weak self] sec in self?.seek(to: sec) },
                onSeekByDelta: { [weak self] delta in self?.seek(by: delta) }
            )
        )

        if let track = currentTrack {
            duration = max(1, track.durationSeconds)
            currentTime = Double(callbacks.savedPosition(track.videoId) ?? 0)
            syncNowPlaying()
        }

        Task {
            await ytDlpResolver.setCustomPath(initialYtDlpPath)
            await refreshYtDlpStatus()
        }
    }

    var currentTrack: Track? {
        guard let callbacks else { return nil }
        let queue = callbacks.currentQueue()
        guard !queue.isEmpty else { return nil }
        let idx = max(0, min(callbacks.currentIndex(), queue.count - 1))
        return queue[idx]
    }

    var effectiveDuration: TimeInterval {
        if duration > 0 { return duration }
        return max(1, currentTrack?.durationSeconds ?? 240)
    }

    var progressPercent: Double {
        let dur = effectiveDuration
        guard dur > 0 else { return 0 }
        return min(1.0, max(0.0, currentTime / dur))
    }

    var activeEngineBadge: String {
        if currentTrack?.isLocalVgmTrack == true || activeAdapterKind == .localVgm {
            return "VGM · PCM 44.1 kHz"
        }
        switch activeAdapterKind {
        case .youtubeNativeAVPlayer:
            return "Nativo · \(audioQuality.codec) \(audioQuality.bitrateKbps) kbps"
        case .youtubeWebBridge:
            return "WebView · \(audioQuality.codec) \(audioQuality.bitrateKbps) kbps"
        case .directHTTPStream:
            return "Zophar · Core Audio directo"
        case .localVgm:
            return "VGM · PCM 44.1 kHz"
        case nil:
            return ytDlpStatus.isAvailable && youtubeEngineMode != .webViewOnly
                ? "Nativo (yt-dlp)"
                : "WebView"
        }
    }

    var usesRealCoreAudioDSP: Bool {
        activeAdapterKind == .youtubeNativeAVPlayer
            || activeAdapterKind == .directHTTPStream
            || activeAdapterKind == .localVgm
    }

    private var activeAdapter: (any AudioPlaybackAdapter)? {
        switch activeAdapterKind {
        case .youtubeNativeAVPlayer: return nativeYouTubeAdapter
        case .youtubeWebBridge: return youtubeAdapter
        case .directHTTPStream: return directHTTPAdapter
        case .localVgm: return vgmAdapter
        case nil: return nil
        }
    }

    // MARK: - Engine Configuration & yt-dlp Diagnostics

    func refreshYtDlpStatus() async {
        isCheckingYtDlp = true
        defer { isCheckingYtDlp = false }
        ytDlpStatus = await ytDlpResolver.detectStatus()
    }

    func setYouTubeEngineMode(_ mode: YouTubeEngineMode) {
        youtubeEngineMode = mode
        persistSettings()
        callbacks?.notify("Motor YouTube: \(mode.label)", false)
    }

    func setYtDlpCustomPath(_ path: String?) async {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        ytDlpCustomPath = (trimmed?.isEmpty == false) ? trimmed : nil
        await ytDlpResolver.setCustomPath(ytDlpCustomPath)
        await ytDlpResolver.clearCache()
        await refreshYtDlpStatus()
        persistSettings()
    }

    // MARK: - Transport Controls

    func startTrack(_ track: Track, autoPlay: Bool = true, resumePosition: TimeInterval? = nil) {
        callbacks?.markEpisodeSeen(track.videoId)

        let resolution = PlaybackDomain.resolveTrackAudioSource(track)
        switch resolution {
        case .unavailable(let reason):
            callbacks?.notify(reason, true)
            isPlaying = false
            isBuffering = false
            return

        case .resolved(let source, let baseKind):
            startTask?.cancel()
            playbackSessionID += 1
            let sessionID = playbackSessionID

            let saved = callbacks?.savedPosition(track.videoId) ?? 0
            let startPos = resumePosition ?? Double(saved)
            activeStartPosition = startPos
            lastSavedSec = -1
            loadedTrackID = track.videoId
            currentTime = startPos
            duration = max(1, track.durationSeconds)
            isBuffering = autoPlay
            isPlaying = autoPlay
            liveGainReductionDb = 0.0

            startTask = Task {
                // Stop all adapters cleanly before starting the chosen one
                await stopAllAdapters()
                guard playbackSessionID == sessionID, !Task.isCancelled else { return }

                if baseKind == .localVgm {
                    await launchAdapter(
                        vgmAdapter,
                        kind: .localVgm,
                        source: source,
                        track: track,
                        startPos: startPos,
                        autoPlay: autoPlay,
                        sessionID: sessionID
                    )
                    return
                }

                if baseKind == .directHTTPStream {
                    await launchAdapter(
                        directHTTPAdapter,
                        kind: .directHTTPStream,
                        source: source,
                        track: track,
                        startPos: startPos,
                        autoPlay: autoPlay,
                        sessionID: sessionID
                    )
                    return
                }

                // YouTube Track routing: Auto / NativeOnly / WebViewOnly
                switch youtubeEngineMode {
                case .webViewOnly:
                    await launchAdapter(
                        youtubeAdapter,
                        kind: .youtubeWebBridge,
                        source: source,
                        track: track,
                        startPos: startPos,
                        autoPlay: autoPlay,
                        sessionID: sessionID
                    )

                case .nativeOnly:
                    await launchAdapter(
                        nativeYouTubeAdapter,
                        kind: .youtubeNativeAVPlayer,
                        source: source,
                        track: track,
                        startPos: startPos,
                        autoPlay: autoPlay,
                        sessionID: sessionID
                    )

                case .auto:
                    if !ytDlpStatus.isAvailable {
                        // Quick re-check once in case user just installed yt-dlp via Homebrew
                        await refreshYtDlpStatus()
                    }
                    guard playbackSessionID == sessionID, !Task.isCancelled else { return }

                    if ytDlpStatus.isAvailable {
                        let ok = await launchAdapter(
                            nativeYouTubeAdapter,
                            kind: .youtubeNativeAVPlayer,
                            source: source,
                            track: track,
                            startPos: startPos,
                            autoPlay: autoPlay,
                            sessionID: sessionID,
                            suppressErrorNotification: true
                        )
                        if !ok && playbackSessionID == sessionID && !Task.isCancelled {
                            await fallbackToWebView(
                                source: source,
                                track: track,
                                startPos: startPos,
                                autoPlay: autoPlay,
                                sessionID: sessionID
                            )
                        }
                    } else {
                        await launchAdapter(
                            youtubeAdapter,
                            kind: .youtubeWebBridge,
                            source: source,
                            track: track,
                            startPos: startPos,
                            autoPlay: autoPlay,
                            sessionID: sessionID
                        )
                    }
                }
            }
        }
    }

    @discardableResult
    private func launchAdapter(
        _ target: any AudioPlaybackAdapter,
        kind: PlaybackAdapterKind,
        source: String,
        track: Track,
        startPos: TimeInterval,
        autoPlay: Bool,
        sessionID: Int,
        suppressErrorNotification: Bool = false
    ) async -> Bool {
        activeAdapterKind = kind
        await target.setPlaybackRate(playbackRate)
        await target.setMuted(isMuted)

        if kind == .youtubeWebBridge {
            startCrossTrackRampIfNeeded(autoPlay: autoPlay)
        } else {
            trackRampScale = 1.0
            nativeYouTubeAdapter.updateCompressorSettings(compressorSettings)
            directHTTPAdapter.updateCompressorSettings(compressorSettings)
            vgmAdapter.updateCompressorSettings(compressorSettings)
        }
        await applyEffectiveVolumes()

        do {
            try await target.load(sourceIdentifier: source, startAt: startPos, autoPlay: autoPlay)
            guard playbackSessionID == sessionID, !Task.isCancelled else { return false }
            if autoPlay {
                callbacks?.recordHistory(track, startPos)
                startListeningStatsLoop()
                startSleepCountdownIfNeeded()
                startTelemetryLoopIfNeeded()
            } else {
                stopListeningStatsLoop()
                stopTelemetryLoop()
            }
            syncNowPlaying()
            return true
        } catch {
            guard playbackSessionID == sessionID, !Task.isCancelled else { return false }
            if !suppressErrorNotification {
                isPlaying = false
                isBuffering = false
                callbacks?.notify(error.localizedDescription, true)
            }
            return false
        }
    }

    private func fallbackToWebView(
        source: String,
        track: Track,
        startPos: TimeInterval,
        autoPlay: Bool,
        sessionID: Int
    ) async {
        await nativeYouTubeAdapter.stop()
        guard playbackSessionID == sessionID, !Task.isCancelled else { return }
        _ = await launchAdapter(
            youtubeAdapter,
            kind: .youtubeWebBridge,
            source: source,
            track: track,
            startPos: startPos,
            autoPlay: autoPlay,
            sessionID: sessionID,
            suppressErrorNotification: false
        )
    }

    private func stopAllAdapters() async {
        await nativeYouTubeAdapter.stop()
        await youtubeAdapter.stop()
        await directHTTPAdapter.stop()
        await vgmAdapter.stop()
    }

    func playTrack(at index: Int, autoPlay: Bool = true, resumePosition: TimeInterval? = nil) {
        guard let callbacks else { return }
        let queue = callbacks.currentQueue()
        guard index >= 0 && index < queue.count else { return }
        callbacks.setCurrentIndex(index)
        startTrack(queue[index], autoPlay: autoPlay, resumePosition: resumePosition)
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            playOrResume()
        }
    }

    func playOrResume() {
        guard let track = currentTrack else { return }
        if loadedTrackID != track.videoId || activeAdapter == nil {
            startTrack(track, autoPlay: true, resumePosition: currentTime)
            return
        }
        isPlaying = true
        callbacks?.recordHistory(track, currentTime)
        startListeningStatsLoop()
        startSleepCountdownIfNeeded()
        startTelemetryLoopIfNeeded()
        Task {
            await applyEffectiveVolumes()
            await activeAdapter?.play()
            syncNowPlaying()
        }
    }

    func pause() {
        isPlaying = false
        isBuffering = false
        stopListeningStatsLoop()
        stopSleepCountdownLoop()
        stopTelemetryLoop()
        Task {
            await activeAdapter?.pause()
            syncNowPlaying()
        }
    }

    func nextTrack() {
        guard let callbacks else { return }
        let queue = callbacks.currentQueue()
        let res = PlaybackDomain.resolveNextTrackIndex(
            currentIndex: callbacks.currentIndex(),
            queueLength: queue.count,
            repeatMode: repeatMode
        )
        if let nextIndex = res.nextIndex {
            playTrack(at: nextIndex, autoPlay: true, resumePosition: 0)
        } else if res.shouldStop {
            pause()
        }
    }

    func previousTrack() {
        guard let callbacks else { return }
        let queue = callbacks.currentQueue()
        let action = PlaybackDomain.resolvePrevTrackAction(
            currentIndex: callbacks.currentIndex(),
            queueLength: queue.count,
            currentTimeSec: currentTime,
            repeatMode: repeatMode
        )
        switch action {
        case .restart:
            seek(to: 0)
        case .switchTo(let targetIdx):
            playTrack(at: targetIdx, autoPlay: true, resumePosition: 0)
        case .noop:
            break
        }
    }

    func seek(to targetSeconds: TimeInterval) {
        let clamped = max(0, min(effectiveDuration, targetSeconds))
        currentTime = clamped
        Task {
            await activeAdapter?.seek(to: clamped)
            syncNowPlaying()
        }
    }

    func seek(by deltaSeconds: TimeInterval) {
        seek(to: currentTime + deltaSeconds)
    }

    // MARK: - Playback Options

    func setPlaybackRate(_ rate: Double) {
        let sanitized = PlaybackSpeedOptions.sanitized(rate)
        playbackRate = sanitized
        persistSettings()
        Task {
            await nativeYouTubeAdapter.setPlaybackRate(sanitized)
            await youtubeAdapter.setPlaybackRate(sanitized)
            await directHTTPAdapter.setPlaybackRate(sanitized)
            await vgmAdapter.setPlaybackRate(sanitized)
            syncNowPlaying()
        }
    }

    func cycleRepeatMode() {
        repeatMode = PlaybackDomain.nextRepeatMode(after: repeatMode)
        persistSettings()
        let label: String
        switch repeatMode {
        case .off: label = "Repetición desactivada"
        case .all: label = "Repetir toda la cola"
        case .one: label = "Repetir pista actual"
        }
        callbacks?.notify(label, false)
    }

    func setVolume(_ newVolume: Double) {
        volume = max(0, min(1, newVolume))
        if volume > 0 && isMuted {
            isMuted = false
        }
        Task {
            await nativeYouTubeAdapter.setMuted(isMuted)
            await youtubeAdapter.setMuted(isMuted)
            await directHTTPAdapter.setMuted(isMuted)
            await vgmAdapter.setMuted(isMuted)
            await applyEffectiveVolumes()
        }
    }

    func toggleMute() {
        isMuted.toggle()
        Task {
            await nativeYouTubeAdapter.setMuted(isMuted)
            await youtubeAdapter.setMuted(isMuted)
            await directHTTPAdapter.setMuted(isMuted)
            await vgmAdapter.setMuted(isMuted)
            await applyEffectiveVolumes()
        }
    }

    func updateCompressorSettings(_ next: DynamicCompressorSettings) {
        compressorSettings = next
        nativeYouTubeAdapter.updateCompressorSettings(next)
        directHTTPAdapter.updateCompressorSettings(next)
        vgmAdapter.updateCompressorSettings(next)
        persistSettings()
        if next.enabled && isPlaying {
            startTelemetryLoopIfNeeded()
        } else {
            stopTelemetryLoop()
        }
        Task {
            await applyEffectiveVolumes()
        }
    }

    // MARK: - Sleep Timer

    func selectSleepOption(_ option: SleepTimerOption) {
        switch option {
        case .off:
            sleepRemainingSec = nil
            sleepOnTrackEnd = false
            stopSleepCountdownLoop()
            Task { await applyEffectiveVolumes() }
            callbacks?.notify("Temporizador desactivado", false)

        case .endOfTrack:
            sleepRemainingSec = nil
            sleepOnTrackEnd = true
            stopSleepCountdownLoop()
            Task { await applyEffectiveVolumes() }
            callbacks?.notify("El audio se detendrá al finalizar la pista actual", false)

        case .minutes(let mins):
            sleepOnTrackEnd = false
            sleepRemainingSec = max(1, mins) * 60
            startSleepCountdownIfNeeded()
            callbacks?.notify("Apagado automático en \(mins) minutos", false)
        }
    }

    func flushDailyListeningStats() {
        guard pendingStatsSeconds > 0 else { return }
        let delta = pendingStatsSeconds
        let key = pendingStatsDateKey
        pendingStatsSeconds = 0
        pendingStatsDateKey = TimeFormatting.localDateKey()
        callbacks?.addDailyListeningSeconds(key, delta)
    }

    // MARK: - Internal Wiring & Helpers

    private func wireAdapters() {
        nativeYouTubeAdapter.onStateChange = { [weak self] nextState in
            guard let self, self.activeAdapterKind == .youtubeNativeAVPlayer else { return }
            self.handleAdapterStateChange(nextState, from: .youtubeNativeAVPlayer)
        }
        nativeYouTubeAdapter.onProgress = { [weak self] progress in
            guard let self, self.activeAdapterKind == .youtubeNativeAVPlayer else { return }
            self.handleAdapterProgress(progress)
        }
        nativeYouTubeAdapter.onQualityChange = { [weak self] estimate in
            guard let self, self.activeAdapterKind == .youtubeNativeAVPlayer else { return }
            self.audioQuality = estimate
        }

        youtubeAdapter.onStateChange = { [weak self] nextState in
            guard let self, self.activeAdapterKind == .youtubeWebBridge else { return }
            self.handleAdapterStateChange(nextState, from: .youtubeWebBridge)
        }
        youtubeAdapter.onProgress = { [weak self] progress in
            guard let self, self.activeAdapterKind == .youtubeWebBridge else { return }
            self.handleAdapterProgress(progress)
        }
        youtubeAdapter.onQualityChange = { [weak self] estimate in
            guard let self, self.activeAdapterKind == .youtubeWebBridge else { return }
            self.audioQuality = estimate
        }

        directHTTPAdapter.onStateChange = { [weak self] nextState in
            guard let self, self.activeAdapterKind == .directHTTPStream else { return }
            self.handleAdapterStateChange(nextState, from: .directHTTPStream)
        }
        directHTTPAdapter.onProgress = { [weak self] progress in
            guard let self, self.activeAdapterKind == .directHTTPStream else { return }
            self.handleAdapterProgress(progress)
        }

        vgmAdapter.onStateChange = { [weak self] nextState in
            guard let self, self.activeAdapterKind == .localVgm else { return }
            self.handleAdapterStateChange(nextState, from: .localVgm)
        }
        vgmAdapter.onProgress = { [weak self] progress in
            guard let self, self.activeAdapterKind == .localVgm else { return }
            self.handleAdapterProgress(progress)
        }
    }

    private func handleAdapterStateChange(_ nextState: AdapterPlaybackState, from kind: PlaybackAdapterKind) {
        switch nextState {
        case .idle:
            isBuffering = false
        case .loading:
            isBuffering = true
        case .playing:
            isBuffering = false
            isPlaying = true
            startListeningStatsLoop()
            startSleepCountdownIfNeeded()
            startTelemetryLoopIfNeeded()
            syncNowPlaying()
        case .paused:
            isBuffering = false
            isPlaying = false
            stopListeningStatsLoop()
            stopSleepCountdownLoop()
            stopTelemetryLoop()
            syncNowPlaying()
        case .ended:
            isBuffering = false
            handleTrackEnded()
        case .failed(let message):
            // Automatic silent fallback from native AVPlayer to WKWebView in `.auto` mode
            if kind == .youtubeNativeAVPlayer,
               youtubeEngineMode == .auto,
               let track = currentTrack,
               !track.isLocalVgmTrack {
                let sessionID = playbackSessionID
                let resumeAt = max(currentTime, activeStartPosition)
                Task {
                    await fallbackToWebView(
                        source: track.videoId,
                        track: track,
                        startPos: resumeAt,
                        autoPlay: true,
                        sessionID: sessionID
                    )
                }
                return
            }

            isBuffering = false
            isPlaying = false
            stopListeningStatsLoop()
            stopSleepCountdownLoop()
            stopTelemetryLoop()
            callbacks?.notify(message, true)
            syncNowPlaying()
        }
    }

    private func handleAdapterProgress(_ progress: PlaybackProgress) {
        isBuffering = false
        currentTime = progress.currentTime
        if progress.duration > 0 && progress.duration.isFinite {
            duration = progress.duration
        }

        let floored = Int(floor(progress.currentTime))
        if let track = currentTrack,
           floored > 2,
           floored % 4 == 0,
           lastSavedSec != floored {
            lastSavedSec = floored
            callbacks?.saveTrackPosition(track.videoId, floored)
        }

        syncNowPlaying()
    }

    private func handleTrackEnded() {
        if sleepOnTrackEnd {
            sleepOnTrackEnd = false
            pause()
            callbacks?.notify("Temporizador: reproducción detenida al finalizar la pista", false)
            return
        }
        if repeatMode == .one {
            seek(to: 0)
            playOrResume()
            return
        }
        nextTrack()
    }

    private func startCrossTrackRampIfNeeded(autoPlay: Bool) {
        rampTask?.cancel()
        guard compressorSettings.enabled, autoPlay else {
            trackRampScale = 1.0
            return
        }

        trackRampScale = 0.78
        rampTask = Task { @MainActor [weak self] in
            let totalFrames = 12
            for frame in 1...totalFrames {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, !Task.isCancelled else { return }
                self.trackRampScale = 0.78 + (0.22 * Double(frame)) / Double(totalFrames)
                await self.applyEffectiveVolumes()
            }
        }
    }

    private func applyEffectiveVolumes() async {
        let fadeScale: Double
        if let rem = sleepRemainingSec, rem <= 5 {
            fadeScale = max(0.05, Double(rem) / 5.0)
        } else {
            fadeScale = 1.0
        }

        let normScale = PlaybackDomain.computeTrackNormalizationScale(
            track: currentTrack,
            settings: compressorSettings
        ) * trackRampScale

        let webViewVolume = max(0, min(1, volume * fadeScale * normScale))
        let dspVolume = max(0, min(1, volume * fadeScale))

        await nativeYouTubeAdapter.setVolume(dspVolume)
        await youtubeAdapter.setVolume(webViewVolume)
        await directHTTPAdapter.setVolume(dspVolume)
        await vgmAdapter.setVolume(dspVolume)
    }

    private func startTelemetryLoopIfNeeded() {
        guard compressorSettings.enabled, isPlaying else {
            stopTelemetryLoop()
            return
        }
        guard telemetryTask == nil else { return }

        telemetryTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled, self.isPlaying, self.compressorSettings.enabled else { break }
                switch self.activeAdapterKind {
                case .youtubeNativeAVPlayer:
                    self.liveGainReductionDb = self.nativeYouTubeAdapter.currentGainReductionDb()
                case .directHTTPStream:
                    self.liveGainReductionDb = self.directHTTPAdapter.currentGainReductionDb()
                case .localVgm:
                    self.liveGainReductionDb = self.vgmAdapter.currentGainReductionDb()
                case .youtubeWebBridge:
                    let normScale = PlaybackDomain.computeTrackNormalizationScale(
                        track: self.currentTrack,
                        settings: self.compressorSettings
                    )
                    self.liveGainReductionDb = normScale < 0.99 ? (20.0 * log10(normScale)) : 0.0
                case nil:
                    self.liveGainReductionDb = 0.0
                }
            }
            self?.liveGainReductionDb = 0.0
            self?.telemetryTask = nil
        }
    }

    private func stopTelemetryLoop() {
        telemetryTask?.cancel()
        telemetryTask = nil
        liveGainReductionDb = 0.0
    }

    private func startSleepCountdownIfNeeded() {
        guard isPlaying, let rem = sleepRemainingSec, rem > 0 else { return }
        guard sleepTimerTask == nil else { return }

        sleepTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, self.isPlaying else { break }
                guard let currentRem = self.sleepRemainingSec else { break }

                if currentRem <= 1 {
                    self.sleepRemainingSec = nil
                    self.sleepTimerTask = nil
                    self.pause()
                    await self.applyEffectiveVolumes()
                    self.callbacks?.notify("Temporizador finalizado: reproducción pausada", false)
                    break
                } else {
                    self.sleepRemainingSec = currentRem - 1
                    if currentRem - 1 <= 5 {
                        await self.applyEffectiveVolumes()
                    }
                }
            }
            self?.sleepTimerTask = nil
        }
    }

    private func stopSleepCountdownLoop() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
    }

    private func startListeningStatsLoop() {
        guard listeningStatsTask == nil else { return }
        listeningStatsTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, self.isPlaying else { break }
                let todayKey = TimeFormatting.localDateKey()
                if self.pendingStatsDateKey != todayKey && self.pendingStatsSeconds > 0 {
                    self.flushDailyListeningStats()
                }
                self.pendingStatsDateKey = todayKey
                self.pendingStatsSeconds += 1
                if self.pendingStatsSeconds >= 30 {
                    self.flushDailyListeningStats()
                }
            }
            self?.listeningStatsTask = nil
        }
    }

    private func stopListeningStatsLoop() {
        listeningStatsTask?.cancel()
        listeningStatsTask = nil
        flushDailyListeningStats()
    }

    private func persistSettings() {
        callbacks?.persistSettings(
            playbackRate,
            repeatMode,
            compressorSettings,
            youtubeEngineMode,
            ytDlpCustomPath
        )
    }

    private func syncNowPlaying() {
        nowPlayingController?.update(
            track: currentTrack,
            isPlaying: isPlaying,
            currentTime: currentTime,
            duration: effectiveDuration,
            playbackRate: playbackRate
        )
    }
}
