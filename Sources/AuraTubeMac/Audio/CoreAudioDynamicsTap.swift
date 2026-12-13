import AudioToolbox
import AVFoundation
import Foundation
import MediaToolbox
import os
import AuraTubeCore

/// Thread-safe Core Audio DynamicsProcessor tap for `AVPlayerItem.audioMix`.
/// Runs Apple's native `kAudioUnitSubType_DynamicsProcessor` directly on streaming audio
/// and exposes real-time gain reduction telemetry in dB without blocking the audio render thread.
final class CoreAudioDynamicsTapController: @unchecked Sendable {
    private let state: TapSharedState

    init(initialSettings: DynamicCompressorSettings) {
        self.state = TapSharedState(settings: initialSettings)
    }

    func updateSettings(_ settings: DynamicCompressorSettings) {
        state.updateSettings(settings)
    }

    func currentGainReductionDb() -> Double {
        state.readGainReductionDb()
    }

    func buildAudioMix(for audioTrack: AVAssetTrack) -> AVMutableAudioMix? {
        let context = TapInstanceContext(shared: state)
        let unmanaged = Unmanaged.passRetained(context)

        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: unmanaged.toOpaque(),
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<TapInstanceContext>.fromOpaque(storage).release()
            },
            prepare: { tap, maxFrames, processingFormat in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let ctx = Unmanaged<TapInstanceContext>.fromOpaque(storage).takeUnretainedValue()
                ctx.prepareAudioUnit(maxFrames: UInt32(maxFrames), format: processingFormat.pointee)
            },
            unprepare: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let ctx = Unmanaged<TapInstanceContext>.fromOpaque(storage).takeUnretainedValue()
                ctx.unprepareAudioUnit()
            },
            process: { tap, numberFrames, flags, bufferListInOut, numberFramesOut, flagsOut in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let ctx = Unmanaged<TapInstanceContext>.fromOpaque(storage).takeUnretainedValue()
                ctx.process(
                    tap: tap,
                    numberFrames: numberFrames,
                    flags: flags,
                    bufferListInOut: bufferListInOut,
                    numberFramesOut: numberFramesOut,
                    flagsOut: flagsOut
                )
            }
        )

        var tapRef: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tapRef
        )

        guard status == noErr, let tap = tapRef else {
            unmanaged.release()
            return nil
        }

        let inputParams = AVMutableAudioMixInputParameters(track: audioTrack)
        inputParams.audioTapProcessor = tap

        let mix = AVMutableAudioMix()
        mix.inputParameters = [inputParams]
        return mix
    }
}

/// Shared parameter & telemetry bridge between MainActor/UI and real-time audio render thread.
private final class TapSharedState: @unchecked Sendable {
    private var lock = os_unfair_lock_s()
    private var settings: DynamicCompressorSettings
    private var settingsRevision: UInt64 = 1
    private var latestGainReductionDb: Double = 0.0

    init(settings: DynamicCompressorSettings) {
        self.settings = settings
    }

    func updateSettings(_ next: DynamicCompressorSettings) {
        os_unfair_lock_lock(&lock)
        settings = next
        settingsRevision &+= 1
        if !next.enabled {
            latestGainReductionDb = 0.0
        }
        os_unfair_lock_unlock(&lock)
    }

    func tryReadSettings() -> (settings: DynamicCompressorSettings, revision: UInt64)? {
        guard os_unfair_lock_trylock(&lock) else { return nil }
        let snapshot = (settings, settingsRevision)
        os_unfair_lock_unlock(&lock)
        return snapshot
    }

    func tryWriteGainReductionDb(_ db: Double) {
        guard os_unfair_lock_trylock(&lock) else { return }
        latestGainReductionDb = db
        os_unfair_lock_unlock(&lock)
    }

    func readGainReductionDb() -> Double {
        os_unfair_lock_lock(&lock)
        let val = latestGainReductionDb
        os_unfair_lock_unlock(&lock)
        return val
    }
}

private final class TapInstanceContext: @unchecked Sendable {
    let shared: TapSharedState
    private var audioUnit: AudioUnit?
    private var currentTap: MTAudioProcessingTap?
    private var currentFlags: MTAudioProcessingTapFlags = 0
    private var currentFramesReceived: CMItemCount = 0
    private var sampleTime: Float64 = 0
    private var appliedRevision: UInt64 = 0
    private var cachedSettings: DynamicCompressorSettings = .default

    init(shared: TapSharedState) {
        self.shared = shared
        if let initial = shared.tryReadSettings() {
            self.cachedSettings = initial.settings
        }
    }

    deinit {
        unprepareAudioUnit()
    }

    func prepareAudioUnit(maxFrames: UInt32, format: AudioStreamBasicDescription) {
        unprepareAudioUnit()

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_DynamicsProcessor,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )

        guard let comp = AudioComponentFindNext(nil, &desc) else { return }
        var au: AudioUnit?
        guard AudioComponentInstanceNew(comp, &au) == noErr, let unit = au else { return }

        var streamFormat = format
        let fmtSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        _ = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &streamFormat, fmtSize)
        _ = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &streamFormat, fmtSize)

        var maxFramesPerSlice = maxFrames
        _ = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_MaximumFramesPerSlice,
            kAudioUnitScope_Global,
            0,
            &maxFramesPerSlice,
            UInt32(MemoryLayout<UInt32>.size)
        )

        var renderCallback = AURenderCallbackStruct(
            inputProc: { inRefCon, _, _, _, inNumberFrames, ioData in
                guard let ioData else { return noErr }
                let ctx = Unmanaged<TapInstanceContext>.fromOpaque(inRefCon).takeUnretainedValue()
                guard let tap = ctx.currentTap else { return noErr }
                var framesOut: CMItemCount = 0
                var flagsOut: MTAudioProcessingTapFlags = 0
                let err = MTAudioProcessingTapGetSourceAudio(
                    tap,
                    CMItemCount(inNumberFrames),
                    ioData,
                    &flagsOut,
                    nil,
                    &framesOut
                )
                ctx.currentFramesReceived = framesOut
                ctx.currentFlags = flagsOut
                return err
            },
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )

        _ = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input,
            0,
            &renderCallback,
            UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        )

        guard AudioUnitInitialize(unit) == noErr else {
            AudioComponentInstanceDispose(unit)
            return
        }

        audioUnit = unit
        sampleTime = 0
        appliedRevision = 0
        if let latest = shared.tryReadSettings() {
            cachedSettings = latest.settings
            appliedRevision = latest.revision
            applyParameters(cachedSettings, to: unit)
        }
    }

    func unprepareAudioUnit() {
        if let unit = audioUnit {
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            audioUnit = nil
        }
        shared.tryWriteGainReductionDb(0.0)
    }

    func process(
        tap: MTAudioProcessingTap,
        numberFrames: CMItemCount,
        flags: MTAudioProcessingTapFlags,
        bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
        numberFramesOut: UnsafeMutablePointer<CMItemCount>,
        flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>
    ) {
        if let latest = shared.tryReadSettings(), latest.revision != appliedRevision {
            cachedSettings = latest.settings
            appliedRevision = latest.revision
            if let unit = audioUnit {
                applyParameters(cachedSettings, to: unit)
            }
        }

        // Bypass cleanly with zero DSP overhead when normalizer is off or AudioUnit unavailable
        guard cachedSettings.enabled, let unit = audioUnit else {
            _ = MTAudioProcessingTapGetSourceAudio(
                tap,
                numberFrames,
                bufferListInOut,
                flagsOut,
                nil,
                numberFramesOut
            )
            shared.tryWriteGainReductionDb(0.0)
            return
        }

        currentTap = tap
        currentFramesReceived = 0
        currentFlags = 0

        var actionFlags = AudioUnitRenderActionFlags(rawValue: 0)
        var timeStamp = AudioTimeStamp()
        timeStamp.mSampleTime = sampleTime
        timeStamp.mFlags = .sampleTimeValid

        let status = AudioUnitRender(
            unit,
            &actionFlags,
            &timeStamp,
            0,
            UInt32(numberFrames),
            bufferListInOut
        )

        currentTap = nil

        if status == noErr {
            numberFramesOut.pointee = currentFramesReceived
            flagsOut.pointee = currentFlags
            sampleTime += Float64(currentFramesReceived)

            var compressionAmount: AudioUnitParameterValue = 0
            if AudioUnitGetParameter(
                unit,
                kDynamicsProcessorParam_CompressionAmount,
                kAudioUnitScope_Global,
                0,
                &compressionAmount
            ) == noErr {
                let db = abs(Double(compressionAmount))
                shared.tryWriteGainReductionDb(db > 0.05 ? -db : 0.0)
            }
        } else {
            // Safe passthrough fallback if render ever reports an error
            _ = MTAudioProcessingTapGetSourceAudio(
                tap,
                numberFrames,
                bufferListInOut,
                flagsOut,
                nil,
                numberFramesOut
            )
        }
    }

    private func applyParameters(_ s: DynamicCompressorSettings, to unit: AudioUnit) {
        let threshold = AudioUnitParameterValue(max(-40, min(20, s.thresholdDb)))
        let headRoom = AudioUnitParameterValue(max(0.1, min(40, 40.0 / max(1.0, s.ratio))))
        let attack = AudioUnitParameterValue(max(0.0001, min(0.2, s.attackMs / 1000.0)))
        let release = AudioUnitParameterValue(max(0.01, min(3.0, s.releaseMs / 1000.0)))
        let makeup = AudioUnitParameterValue(max(-40, min(40, s.makeupGainDb)))

        AudioUnitSetParameter(unit, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, threshold, 0)
        AudioUnitSetParameter(unit, kDynamicsProcessorParam_HeadRoom, kAudioUnitScope_Global, 0, headRoom, 0)
        AudioUnitSetParameter(unit, kDynamicsProcessorParam_AttackTime, kAudioUnitScope_Global, 0, attack, 0)
        AudioUnitSetParameter(unit, kDynamicsProcessorParam_ReleaseTime, kAudioUnitScope_Global, 0, release, 0)
        AudioUnitSetParameter(unit, kDynamicsProcessorParam_OverallGain, kAudioUnitScope_Global, 0, makeup, 0)
    }
}
