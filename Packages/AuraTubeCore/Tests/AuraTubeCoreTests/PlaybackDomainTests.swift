import Testing
@testable import AuraTubeCore

private func makePlaybackTrack(
    videoId: String = "dQw4w9WgXcQ",
    title: String = "Sample Track",
    author: String = "Sample Channel",
    durationSeconds: Double = 212,
    audioStreamUrl: String? = nil,
    isLocalVgm: Bool? = nil
) -> Track {
    Track(
        videoId: videoId,
        url: "https://www.youtube.com/watch?v=\(videoId)",
        title: title,
        author: author,
        durationSeconds: durationSeconds,
        thumbnailUrl: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg",
        audioStreamUrl: audioStreamUrl,
        addedAt: 1000,
        isLocalVgm: isLocalVgm
    )
}

@Suite("PlaybackDomain Tests")
struct PlaybackDomainTests {
    @Test("Two-adapter audio source resolution for YouTube and local VGM tracks")
    func audioSourceResolution() {
        let ytTrack = makePlaybackTrack()
        #expect(
            PlaybackDomain.resolveTrackAudioSource(ytTrack) ==
            .resolved(source: "dQw4w9WgXcQ", adapter: .youtubeWebBridge)
        )

        let localFileVgm = makePlaybackTrack(
            videoId: "vgm-sonic",
            audioStreamUrl: "file:///Users/test/Library/Application%20Support/AuraTube/VGM/sonic.vgz",
            isLocalVgm: true
        )
        #expect(
            PlaybackDomain.resolveTrackAudioSource(localFileVgm) ==
            .resolved(
                source: "file:///Users/test/Library/Application%20Support/AuraTube/VGM/sonic.vgz",
                adapter: .localVgm
            )
        )

        let staleVgm = makePlaybackTrack(
            videoId: "vgm-stale",
            audioStreamUrl: nil,
            isLocalVgm: true
        )
        if case .unavailable(let reason) = PlaybackDomain.resolveTrackAudioSource(staleVgm) {
            #expect(reason.contains("sesión anterior"))
        } else {
            Issue.record("Expected stale local VGM track to be unavailable")
        }
    }

    @Test("Resolves next track index across repeat modes")
    func nextTrackIndex() {
        #expect(PlaybackDomain.resolveNextTrackIndex(currentIndex: 0, queueLength: 3, repeatMode: .off) == NextTrackResolution(nextIndex: 1, shouldStop: false))
        #expect(PlaybackDomain.resolveNextTrackIndex(currentIndex: 2, queueLength: 3, repeatMode: .off) == NextTrackResolution(nextIndex: nil, shouldStop: true))
        #expect(PlaybackDomain.resolveNextTrackIndex(currentIndex: 2, queueLength: 3, repeatMode: .all) == NextTrackResolution(nextIndex: 0, shouldStop: false))
        #expect(PlaybackDomain.resolveNextTrackIndex(currentIndex: 0, queueLength: 0, repeatMode: .all) == NextTrackResolution(nextIndex: nil, shouldStop: true))
    }

    @Test("Resolves previous track action: restart past 4s, step back, or wrap on repeat-all")
    func prevTrackAction() {
        #expect(PlaybackDomain.resolvePrevTrackAction(currentIndex: 1, queueLength: 3, currentTimeSec: 5.2, repeatMode: .off) == .restart)
        #expect(PlaybackDomain.resolvePrevTrackAction(currentIndex: 2, queueLength: 3, currentTimeSec: 2.0, repeatMode: .off) == .switchTo(1))
        #expect(PlaybackDomain.resolvePrevTrackAction(currentIndex: 0, queueLength: 3, currentTimeSec: 1.0, repeatMode: .all) == .switchTo(2))
        #expect(PlaybackDomain.resolvePrevTrackAction(currentIndex: 0, queueLength: 3, currentTimeSec: 1.0, repeatMode: .off) == .noop)
    }

    @Test("Cycles RepeatMode in canonical order: off -> all -> one -> off")
    func repeatModeCycle() {
        #expect(PlaybackDomain.nextRepeatMode(after: .off) == .all)
        #expect(PlaybackDomain.nextRepeatMode(after: .all) == .one)
        #expect(PlaybackDomain.nextRepeatMode(after: .one) == .off)
    }

    @Test("Evaluates overnight and same-day nocturnal schedules and effective theme state")
    func nocturnalScheduleAndTheme() {
        #expect(PlaybackDomain.isHourWithinSchedule(currentHour: 22, startHour: 20, endHour: 7) == true)
        #expect(PlaybackDomain.isHourWithinSchedule(currentHour: 3, startHour: 20, endHour: 7) == true)
        #expect(PlaybackDomain.isHourWithinSchedule(currentHour: 14, startHour: 20, endHour: 7) == false)
        #expect(PlaybackDomain.isHourWithinSchedule(currentHour: 7, startHour: 20, endHour: 7) == false)
        #expect(PlaybackDomain.isHourWithinSchedule(currentHour: 3, startHour: 1, endHour: 6) == true)
        #expect(PlaybackDomain.isHourWithinSchedule(currentHour: 23, startHour: 1, endHour: 6) == false)

        let night = NightDimSettings(mode: .auto, startHour: 20, endHour: 7, dimLevelPct: 40, pureOledBlack: true)
        let light = PlaybackDomain.computeEffectiveThemeState(themeMode: .light, systemPrefersDark: true, nightDim: night, currentHour: 23)
        #expect(light.isDarkTheme == false)
        #expect(light.themeColorHex == "#F1F5F9")

        let oledNight = PlaybackDomain.computeEffectiveThemeState(themeMode: .dark, systemPrefersDark: false, nightDim: night, currentHour: 23)
        #expect(oledNight.isDarkTheme == true)
        #expect(oledNight.isPureOledActive == true)
        #expect(oledNight.themeColorHex == "#000000")

        let daytimeDark = PlaybackDomain.computeEffectiveThemeState(themeMode: .dark, systemPrefersDark: false, nightDim: night, currentHour: 13)
        #expect(daytimeDark.isNightDimActive == false)
        #expect(daytimeDark.themeColorHex == "#090A0F")
    }

    @Test("Normalizes loud commercial music more aggressively than quiet podcasts")
    func loudnessNormalization() {
        let enabledBalanced = DynamicCompressorSettings.withPreset(.balanced, enabled: true)
        let disabled = DynamicCompressorSettings.withPreset(.balanced, enabled: false)

        let loud = makePlaybackTrack(title: "Official Electronic Bass Remix", author: "Monstercat")
        let quiet = makePlaybackTrack(title: "Entrevista Podcast Nocturno", author: "Charla FM")

        #expect(PlaybackDomain.computeTrackNormalizationScale(track: loud, settings: disabled) == 1.0)
        let loudScale = PlaybackDomain.computeTrackNormalizationScale(track: loud, settings: enabledBalanced)
        let quietScale = PlaybackDomain.computeTrackNormalizationScale(track: quiet, settings: enabledBalanced)

        #expect(loudScale >= 0.55)
        #expect(quietScale <= 1.0)
        #expect(loudScale < quietScale)
    }

    @Test("Formats durations cleanly for short and hour-long tracks")
    func durationFormatting() {
        #expect(TimeFormatting.formatDuration(0) == "00:00")
        #expect(TimeFormatting.formatDuration(65) == "01:05")
        #expect(TimeFormatting.formatDuration(3661) == "1:01:01")
        #expect(TimeFormatting.formatDuration(-5) == "00:00")
    }
}
