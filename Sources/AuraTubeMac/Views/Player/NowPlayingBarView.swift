import SwiftUI
import AuraTubeCore

/// Persistent bottom macOS Now Playing bar (Apple HIG `.bar` material) providing instant playback,
/// scrubbing, volume, speed/sleep/repeat popover, and live Core Audio DSP gain-reduction telemetry.
struct NowPlayingBarView: View {
    let store: AppStore

    @Environment(\.colorScheme) private var colorScheme
    @State private var isDraggingScrubber = false
    @State private var dragScrubSeconds: Double = 0
    @State private var isOptionsPopoverPresented = false
    @State private var isHoveringTrackSummary = false

    private var playback: PlaybackEngine { store.playback }
    private var currentTrack: Track? { store.currentTrack }
    private var effectiveDuration: Double { playback.effectiveDuration }
    private var displayedTime: Double { isDraggingScrubber ? dragScrubSeconds : playback.currentTime }
    private var isLongTrack: Bool { effectiveDuration > 1200 }
    private var palette: ArtworkPalette { store.activeArtworkPalette }
    private var dynamicAccent: Color {
        currentTrack != nil && !palette.isDefault
            ? palette.accentColor(for: colorScheme)
            : Color.accentColor
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 16) {
                trackSummarySection
                    .frame(minWidth: 200, maxWidth: 280, alignment: .leading)

                Spacer(minLength: 8)

                centerTransportAndScrubber
                    .frame(minWidth: 280, maxWidth: 480)

                Spacer(minLength: 8)

                trailingUtilitySection
                    .frame(minWidth: 190, maxWidth: 270, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background {
            ZStack {
                Rectangle().fill(.bar)
                if currentTrack != nil && !palette.isDefault {
                    LinearGradient(
                        colors: [
                            palette.primaryColor.opacity(colorScheme == .dark ? 0.16 : 0.10),
                            Color.clear,
                            palette.secondaryColor.opacity(colorScheme == .dark ? 0.12 : 0.07)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .allowsHitTesting(false)
                }
            }
        }
        .animation(.easeInOut(duration: 0.65), value: palette)
    }

    // MARK: - Left: Active Track Mini Summary

    @ViewBuilder
    private var trackSummarySection: some View {
        if let track = currentTrack {
            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    store.selectedDestination = .nowPlaying
                }
            } label: {
                HStack(spacing: 11) {
                    TrackArtworkView(track: track, size: 44, cornerRadius: 8)
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            Text(track.author)
                                .lineLimit(1)
                            if playback.isBuffering {
                                Text("· Cargando…")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isHoveringTrackSummary ? Color.primary.opacity(0.06) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isHoveringTrackSummary = hovering
            }
            .help("Abrir vista inmersiva En reproducción (⌘1)")
        } else {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .frame(width: 44, height: 44)
                    .overlay {
                        Image(systemName: "waveform")
                            .foregroundStyle(.tertiary)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Sin pista activa")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("Pulsa + o ⌘N para añadir")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    // MARK: - Center: Transport Controls + Scrubber

    private var centerTransportAndScrubber: some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                if isLongTrack {
                    Button {
                        playback.seek(by: -10)
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Retroceder 10 s (⌥⌘←)")
                }

                Button {
                    playback.previousTrack()
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.body)
                }
                .buttonStyle(.borderless)
                .disabled(currentTrack == nil)
                .help("Pista anterior (⌘←)")

                Button {
                    playback.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(dynamicAccent)
                            .frame(width: 34, height: 34)

                        if playback.isBuffering {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.white)
                                .offset(x: playback.isPlaying ? 0 : 1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(currentTrack == nil)
                .help(playback.isPlaying ? "Pausar (⌘P)" : "Reproducir (⌘P)")

                Button {
                    playback.nextTrack()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.body)
                }
                .buttonStyle(.borderless)
                .disabled(currentTrack == nil)
                .help("Siguiente pista (⌘→)")

                if isLongTrack {
                    Button {
                        playback.seek(by: 10)
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Adelantar 10 s (⌥⌘→)")
                }

                // Compact Speed / Sleep / Repeat popover trigger
                Button {
                    isOptionsPopoverPresented.toggle()
                } label: {
                    HStack(spacing: 4) {
                        if playback.sleepRemainingSec != nil || playback.sleepOnTrackEnd {
                            Image(systemName: "moon.fill")
                                .foregroundStyle(Color.accentColor)
                        }
                        if playback.repeatMode != .off {
                            Image(systemName: playback.repeatMode == .one ? "repeat.1" : "repeat")
                                .foregroundStyle(Color.accentColor)
                        }
                        Text("\(formattedRate(playback.playbackRate))x")
                            .monospacedDigit()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(0.06))
                    )
                }
                .buttonStyle(.plain)
                .help("Velocidad, temporizador de apagado y repetición")
                .popover(isPresented: $isOptionsPopoverPresented, arrowEdge: .top) {
                    PlaybackOptionsPopoverView(store: store)
                }
            }

            // Interactive Scrubber
            HStack(spacing: 8) {
                Text(TimeFormatting.formatDuration(displayedTime))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 38, alignment: .trailing)

                Slider(
                    value: Binding(
                        get: { min(displayedTime, effectiveDuration) },
                        set: { dragScrubSeconds = $0 }
                    ),
                    in: 0...max(1, effectiveDuration),
                    onEditingChanged: { editing in
                        isDraggingScrubber = editing
                        if !editing {
                            playback.seek(to: dragScrubSeconds)
                        }
                    }
                )
                .controlSize(.mini)
                .tint(dynamicAccent)
                .disabled(currentTrack == nil)

                Text(TimeFormatting.formatDuration(effectiveDuration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 38, alignment: .leading)
            }
        }
    }

    // MARK: - Right: Live DSP Telemetry & Volume

    private var trailingUtilitySection: some View {
        HStack(spacing: 10) {
            if playback.compressorSettings.enabled {
                let db = playback.liveGainReductionDb
                let meterText = (playback.isPlaying && db < -0.05)
                    ? String(format: "DSP %.1f dB", db)
                    : (playback.usesRealCoreAudioDSP ? "DSP" : "Nivel")

                HStack(spacing: 4) {
                    Image(systemName: "waveform.path.ecg")
                    Text(meterText)
                        .monospacedDigit()
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(dynamicAccent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(dynamicAccent.opacity(0.15))
                )
                .help(
                    playback.usesRealCoreAudioDSP
                        ? "Compresor Core Audio real activo (\(playback.compressorSettings.preset.label)) · \(playback.activeEngineBadge)"
                        : "Normalizador activo (\(playback.compressorSettings.preset.label)) · \(playback.activeEngineBadge)"
                )
            }

            HStack(spacing: 6) {
                Button {
                    playback.toggleMute()
                } label: {
                    Image(systemName: volumeIconName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                }
                .buttonStyle(.plain)
                .help(playback.isMuted ? "Activar sonido (⌥⌘M)" : "Silenciar (⌥⌘M)")

                Slider(
                    value: Binding(
                        get: { playback.isMuted ? 0 : playback.volume },
                        set: { playback.setVolume($0) }
                    ),
                    in: 0...1
                )
                .controlSize(.mini)
                .frame(width: 86)
            }
        }
    }

    private var volumeIconName: String {
        if playback.isMuted || playback.volume <= 0.01 { return "speaker.slash.fill" }
        if playback.volume < 0.45 { return "speaker.wave.1.fill" }
        if playback.volume < 0.8 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func formattedRate(_ rate: Double) -> String {
        if rate.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", rate)
        }
        return String(format: "%g", rate)
    }
}

/// Shared HIG-compliant popover for playback rate, sleep timer, and repeat mode.
struct PlaybackOptionsPopoverView: View {
    let store: AppStore

    private var playback: PlaybackEngine { store.playback }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 1. Speed
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Velocidad", systemImage: "gauge.with.needle")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(formattedRate(playback.playbackRate))x")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(PlaybackSpeedOptions.all, id: \.self) { rate in
                        let selected = abs(playback.playbackRate - rate) < 0.01
                        Button {
                            playback.setPlaybackRate(rate)
                            store.notify("Velocidad ajustada a \(formattedRate(rate))x")
                        } label: {
                            Text("\(formattedRate(rate))x")
                                .font(.caption.monospacedDigit().weight(selected ? .semibold : .regular))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(selected ? Color.accentColor : Color.secondary.opacity(0.22))
                        .foregroundStyle(selected ? .white : .primary)
                        .controlSize(.small)
                    }
                }
            }

            Divider()

            // 2. Sleep Timer
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Temporizador de apagado", systemImage: "moon.zzz")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if let remaining = playback.sleepRemainingSec {
                        let mins = max(1, Int(ceil(Double(remaining) / 60.0)))
                        Text("\(mins) min")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    } else if playback.sleepOnTrackEnd {
                        Text("Fin de pista")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(SleepTimerOption.standardOptions, id: \.self) { option in
                        let active = isSleepOptionActive(option)
                        Button {
                            playback.selectSleepOption(option)
                        } label: {
                            Text(option.label)
                                .font(.caption.weight(active ? .semibold : .regular))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(active ? Color.accentColor : Color.secondary.opacity(0.22))
                        .foregroundStyle(active ? .white : .primary)
                        .controlSize(.small)
                    }
                }
            }

            Divider()

            // 3. Repeat Mode
            HStack {
                Label(
                    "Repetición",
                    systemImage: playback.repeatMode == .one ? "repeat.1" : "repeat"
                )
                .font(.subheadline.weight(.semibold))

                Spacer()

                Button {
                    playback.cycleRepeatMode()
                } label: {
                    Text(repeatModeLabel)
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(playback.repeatMode != .off ? Color.accentColor : Color.secondary.opacity(0.22))
                .foregroundStyle(playback.repeatMode != .off ? .white : .primary)
                .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 310)
    }

    private func isSleepOptionActive(_ option: SleepTimerOption) -> Bool {
        switch option {
        case .off:
            return playback.sleepRemainingSec == nil && !playback.sleepOnTrackEnd
        case .endOfTrack:
            return playback.sleepOnTrackEnd
        case .minutes:
            return false
        }
    }

    private var repeatModeLabel: String {
        switch playback.repeatMode {
        case .off: return "Desactivado"
        case .all: return "Repetir cola"
        case .one: return "Repetir pista"
        }
    }

    private func formattedRate(_ rate: Double) -> String {
        if rate.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", rate)
        }
        return String(format: "%g", rate)
    }
}
