import Testing
@testable import AuraTubeCore

@Suite("AuraTubeCore Smoke Tests")
struct AuraTubeCoreSmokeTests {
    @Test("Core metadata matches AudioWave display name and backup v2 schema")
    func coreMetadata() {
        #expect(AuraTubeInfo.appName == "AudioWave")
        #expect(AuraTubeInfo.backupAppId == "AuraTube")
        #expect(AuraTubeInfo.backupSchemaVersion == 2)
    }

    @Test("PlaybackProgress clamps negative values to zero")
    func playbackProgressClamping() {
        let progress = PlaybackProgress(currentTime: -5, duration: -10)
        #expect(progress.currentTime == 0)
        #expect(progress.duration == 0)
    }
}
