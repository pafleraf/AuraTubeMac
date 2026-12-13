import AudioToolbox
import AVFoundation
import Foundation
import AuraTubeCore

/// Native Core Audio playback adapter for local `.vgm`/`.vgz` files using
/// `AVAudioEngine` -> `AVAudioUnitTimePitch` -> `AVAudioUnitEffect(DynamicsProcessor)` -> `mainMixerNode`.
@MainActor
final class VGMAudioEngineAdapter: AudioPlaybackAdapter {
    let kind: PlaybackAdapterKind = .localVgm
    private(set) var state: AdapterPlaybackState = .idle

    var onStateChange: ((AdapterPlaybackState) -> Void)?
    var onProgress: ((PlaybackProgress) -> Void)?

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let timePitchNode = AVAudioUnitTimePitch()
    private let compressorNode: AVAudioUnitEffect

    private var isEngineConfigured = false
    private var fullSamples: [Float] = []
    private var sampleRate: Double = VGMParser.sampleRate
    private var audioFormat: AVAudioFormat
    private var durationSeconds: TimeInterval = 0
    private var startFrameOffset: Int = 0
    private var pausedPositionSeconds: TimeInterval = 0
    private var playbackGeneration: Int = 0

    private var desiredRate: Double = 1.0
    private var desiredVolume: Double = 1.0
    private var desiredMuted: Bool = false
    private var compressorSettings: DynamicCompressorSettings = .default

    private var progressTask: Task<Void, Never>?

    init() {
        let desc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_DynamicsProcessor,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        self.compressorNode = AVAudioUnitEffect(audioComponentDescription: desc)
        self.audioFormat = AVAudioFormat(
            standardFormatWithSampleRate: VGMParser.sampleRate,
            channels: 1
        )!
    }

    func updateCompressorSettings(_ settings: DynamicCompressorSettings) {
        compressorSettings = settings
        applyCompressorSettings()
    }

    func currentGainReductionDb() -> Double {
        guard compressorSettings.enabled, state == .playing else { return 0.0 }
        var amount: AudioUnitParameterValue = 0
        guard AudioUnitGetParameter(
            compressorNode.audioUnit,
            kDynamicsProcessorParam_CompressionAmount,
            kAudioUnitScope_Global,
            0,
            &amount
        ) == noErr else {
            return 0.0
        }
        let db = abs(Double(amount))
        return db > 0.05 ? -db : 0.0
    }

    func load(sourceIdentifier: String, startAt seconds: TimeInterval, autoPlay: Bool) async throws {
        stopProgressLoop()
        playbackGeneration += 1
        playerNode.stop()
        updateState(.loading)

        guard let fileURL = URL(string: sourceIdentifier), fileURL.isFileURL else {
            let msg = "La ruta del archivo local VGM/VGZ no es válida."
            updateState(.failed(msg))
            throw VGMParserError.fileTooSmall(sourceIdentifier)
        }

        let parsed: ParsedVGMFile
        do {
            parsed = try await Task.detached(priority: .userInitiated) {
                let data = try Data(contentsOf: fileURL)
                return try VGMParser.parse(
                    data: data,
                    fileName: fileURL.lastPathComponent,
                    cachedFileURL: fileURL
                )
            }.value
        } catch {
            updateState(.failed(error.localizedDescription))
            throw error
        }

        fullSamples = parsed.pcmSamples
        sampleRate = parsed.sampleRate
        durationSeconds = Double(fullSamples.count) / sampleRate
        audioFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!

        configureEngineIfNeeded()
        applyAudioParameters()
        applyCompressorSettings()

        let clampedStart = max(0, min(seconds, max(0, durationSeconds - 0.1)))
        pausedPositionSeconds = clampedStart
        onProgress?(PlaybackProgress(currentTime: clampedStart, duration: durationSeconds))

        if autoPlay {
            try scheduleAndPlay(from: clampedStart)
        } else {
            updateState(.paused)
        }
    }

    func play() async {
        guard !fullSamples.isEmpty else { return }
        if state == .playing { return }
        do {
            try scheduleAndPlay(from: pausedPositionSeconds)
        } catch {
            updateState(.failed("No se pudo iniciar la reproducción VGM: \(error.localizedDescription)"))
        }
    }

    func pause() async {
        guard state == .playing else { return }
        pausedPositionSeconds = currentPlaybackSeconds()
        playbackGeneration += 1
        playerNode.stop()
        stopProgressLoop()
        updateState(.paused)
        onProgress?(PlaybackProgress(currentTime: pausedPositionSeconds, duration: durationSeconds))
    }

    func stop() async {
        playbackGeneration += 1
        playerNode.stop()
        stopProgressLoop()
        pausedPositionSeconds = 0
        startFrameOffset = 0
        updateState(.idle)
    }

    func seek(to seconds: TimeInterval) async {
        guard !fullSamples.isEmpty else { return }
        let clamped = max(0, min(seconds, max(0, durationSeconds - 0.05)))
        let wasPlaying = (state == .playing)
        pausedPositionSeconds = clamped
        playbackGeneration += 1
        playerNode.stop()
        stopProgressLoop()
        onProgress?(PlaybackProgress(currentTime: clamped, duration: durationSeconds))

        if wasPlaying {
            try? scheduleAndPlay(from: clamped)
        }
    }

    func setPlaybackRate(_ rate: Double) async {
        desiredRate = max(0.5, min(2.0, rate))
        timePitchNode.rate = Float(desiredRate)
        timePitchNode.pitch = 0
    }

    func setVolume(_ volume: Double) async {
        desiredVolume = max(0, min(1, volume))
        applyVolume()
    }

    func setMuted(_ muted: Bool) async {
        desiredMuted = muted
        applyVolume()
    }

    // MARK: - Private Core Audio Setup

    private func configureEngineIfNeeded() {
        guard !isEngineConfigured else { return }
        engine.attach(playerNode)
        engine.attach(timePitchNode)
        engine.attach(compressorNode)

        engine.connect(playerNode, to: timePitchNode, format: audioFormat)
        engine.connect(timePitchNode, to: compressorNode, format: audioFormat)
        engine.connect(compressorNode, to: engine.mainMixerNode, format: audioFormat)
        isEngineConfigured = true
    }

    private func applyAudioParameters() {
        timePitchNode.rate = Float(desiredRate)
        timePitchNode.pitch = 0
        applyVolume()
    }

    private func applyVolume() {
        engine.mainMixerNode.outputVolume = desiredMuted ? 0.0 : Float(desiredVolume)
    }

    private func applyCompressorSettings() {
        compressorNode.bypass = !compressorSettings.enabled
        guard compressorSettings.enabled else { return }

        let au = compressorNode.audioUnit
        // Map AuraTube compressor settings onto Apple's native DynamicsProcessor AudioUnit
        let threshold = AudioUnitParameterValue(max(-40, min(20, compressorSettings.thresholdDb)))
        let headRoom = AudioUnitParameterValue(max(0.1, min(40, 40.0 / max(1.0, compressorSettings.ratio))))
        let attack = AudioUnitParameterValue(max(0.0001, min(0.2, compressorSettings.attackMs / 1000.0)))
        let release = AudioUnitParameterValue(max(0.01, min(3.0, compressorSettings.releaseMs / 1000.0)))
        let makeup = AudioUnitParameterValue(max(-40, min(40, compressorSettings.makeupGainDb)))

        AudioUnitSetParameter(au, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, threshold, 0)
        AudioUnitSetParameter(au, kDynamicsProcessorParam_HeadRoom, kAudioUnitScope_Global, 0, headRoom, 0)
        AudioUnitSetParameter(au, kDynamicsProcessorParam_AttackTime, kAudioUnitScope_Global, 0, attack, 0)
        AudioUnitSetParameter(au, kDynamicsProcessorParam_ReleaseTime, kAudioUnitScope_Global, 0, release, 0)
        AudioUnitSetParameter(au, kDynamicsProcessorParam_OverallGain, kAudioUnitScope_Global, 0, makeup, 0)
    }

    private func scheduleAndPlay(from seconds: TimeInterval) throws {
        if !engine.isRunning {
            try engine.start()
        }

        let startFrame = max(0, min(fullSamples.count - 1, Int(seconds * sampleRate)))
        let remainingFrames = fullSamples.count - startFrame
        guard remainingFrames > 0,
              let buffer = AVAudioPCMBuffer(
                  pcmFormat: audioFormat,
                  frameCapacity: AVAudioFrameCount(remainingFrames)
              ) else {
            updateState(.ended)
            return
        }

        buffer.frameLength = AVAudioFrameCount(remainingFrames)
        if let channelData = buffer.floatChannelData?[0] {
            fullSamples.withUnsafeBufferPointer { src in
                if let base = src.baseAddress {
                    channelData.update(from: base.advanced(by: startFrame), count: remainingFrames)
                }
            }
        }

        playbackGeneration += 1
        let activeGeneration = playbackGeneration
        startFrameOffset = startFrame

        playerNode.stop()
        Self.scheduleBuffer(buffer, on: playerNode) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.playbackGeneration == activeGeneration else { return }
                self.stopProgressLoop()
                self.pausedPositionSeconds = self.durationSeconds
                self.onProgress?(PlaybackProgress(currentTime: self.durationSeconds, duration: self.durationSeconds))
                self.updateState(.ended)
            }
        }

        playerNode.play()
        updateState(.playing)
        startProgressLoop()
    }

    private func currentPlaybackSeconds() -> TimeInterval {
        guard let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime) else {
            return pausedPositionSeconds
        }
        let elapsedFrames = Double(startFrameOffset) + Double(playerTime.sampleTime)
        return max(0, min(durationSeconds, elapsedFrames / sampleRate))
    }

    private func startProgressLoop() {
        stopProgressLoop()
        progressTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled, self.state == .playing else { break }
                let now = self.currentPlaybackSeconds()
                self.pausedPositionSeconds = now
                self.onProgress?(PlaybackProgress(currentTime: now, duration: self.durationSeconds))
            }
        }
    }

    private func stopProgressLoop() {
        progressTask?.cancel()
        progressTask = nil
    }

    nonisolated private static func scheduleBuffer(
        _ buffer: AVAudioPCMBuffer,
        on playerNode: AVAudioPlayerNode,
        completion: @escaping @Sendable () -> Void
    ) {
        playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
            completion()
        }
    }

    private func updateState(_ next: AdapterPlaybackState) {
        state = next
        onStateChange?(next)
    }
}
