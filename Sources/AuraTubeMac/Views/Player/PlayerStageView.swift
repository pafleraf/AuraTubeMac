import SwiftUI
import AuraTubeCore

/// Left column of the AuraTube split layout: ambient aura, hero artwork, metadata, scrubber, transport, and utility bar.
struct PlayerStageView: View {
    let store: AppStore

    @State private var isDraggingScrubber = false
    @State private var dragScrubSeconds: Double = 0
    @State private var isMorePopoverPresented = false

    private var playback: PlaybackEngine { store.playback }
    private var currentTrack: Track? { store.currentTrack }
    private var effectiveDuration: Double { playback.effectiveDuration }
    private var displayedTime: Double { isDraggingScrubber ? dragScrubSeconds : playback.currentTime }
    private var isLongTrack: Bool { effectiveDuration > 1200 }

    var body: some View {
        ZStack {
            // Ambient blurred artwork aura behind the player card
            ambientAuraBackground

            VStack(spacing: 0) {
                Spacer(minLength: 8)

                // 1. Hero Artwork, Track Title, Author & Action Pills
                heroSection

                Spacer(minLength: 14)

                // 2. Scrubber & Transport Controls
                scrubberSection
                    .padding(.bottom, 14)

                transportSection
                    .padding(.bottom, 14)

                volumeSection
                    .padding(.bottom, 14)

                Divider()
                    .opacity(0.6)

                // 3. Footer Utility Bar (Queue, Sleep Timer Badge, More Options)
                utilityFooterBar
                    .padding(.top, 12)
            }
            .padding(20)
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Sections

    @ViewBuilder
    private var ambientAuraBackground: some View {
        if let track = currentTrack,
           !track.isLocalVgmTrack,
           let url = URL(string: track.thumbnailUrl),
           url.scheme == "https" || url.scheme == "http" {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 56)
                        .opacity(0.24)
                        .scaleEffect(1.25)
                        .allowsHitTesting(false)
                }
            }
        } else if currentTrack?.isLocalVgmTrack == true {
            RadialGradient(
                colors: [Color.accentColor.opacity(0.22), .clear],
                center: .top,
                startRadius: 20,
                endRadius: 340
            )
            .allowsHitTesting(false)
        }
    }

    private var heroSection: some View {
        VStack(spacing: 14) {
            if let track = currentTrack {
                TrackArtworkView(track: track, size: 210, cornerRadius: 18)
                    .shadow(color: .black.opacity(0.28), radius: 18, y: 10)

                VStack(spacing: 5) {
                    Text(track.title)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(track.author)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)

                if let chips = track.vgmMetadata?.chips, !chips.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(chips.prefix(3)), id: \.self) { chip in
                            Text(chip)
                                .font(.caption2.monospaced().weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(Color.accentColor.opacity(0.16))
                                )
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }

                // Save to Playlist & Follow Channel Row
                HStack(spacing: 10) {
                    Button {
                        store.trackForAddToPlaylistModal = track
                    } label: {
                        Label("Guardar", systemImage: "text.badge.plus")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                    if !track.isLocalVgmTrack {
                        Button {
                            Task { await store.toggleSubscribeCurrentTrack() }
                        } label: {
                            HStack(spacing: 5) {
                                if store.isSubscribingChannel {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: store.isCurrentAuthorSubscribed ? "checkmark.circle.fill" : "plus.circle")
                                }
                                Text(store.isCurrentAuthorSubscribed ? "Siguiendo" : "Seguir canal")
                            }
                            .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .tint(store.isCurrentAuthorSubscribed ? Color.accentColor : .primary)
                        .controlSize(.regular)
                        .disabled(store.isSubscribingChannel)
                    }
                }
            } else {
                ContentUnavailableView(
                    "Sin pista activa",
                    systemImage: "waveform",
                    description: Text("Añade un enlace de YouTube o un archivo .vgm/.vgz desde (+).")
                )
            }
        }
    }

    private var scrubberSection: some View {
        VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { min(displayedTime, effectiveDuration) },
                    set: { newValue in
                        dragScrubSeconds = newValue
                    }
                ),
                in: 0...max(1, effectiveDuration),
                onEditingChanged: { editing in
                    isDraggingScrubber = editing
                    if !editing {
                        playback.seek(to: dragScrubSeconds)
                    }
                }
            )
            .tint(Color.accentColor)

            HStack {
                Text(TimeFormatting.formatDuration(displayedTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer()

                if playback.isBuffering {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Cargando…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(playback.activeEngineBadge)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                Text(TimeFormatting.formatDuration(effectiveDuration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var transportSection: some View {
        HStack(spacing: 18) {
            if isLongTrack {
                Button {
                    playback.seek(by: -10)
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.title3)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Retroceder 10 segundos")
            }

            Button {
                playback.previousTrack()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title2)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .help("Pista anterior")

            Button {
                playback.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 58, height: 58)
                        .shadow(color: Color.accentColor.opacity(0.35), radius: 10, y: 4)

                    if playback.isBuffering {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.black)
                    } else {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Color.black.opacity(0.9))
                            .offset(x: playback.isPlaying ? 0 : 1.5)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(playback.isPlaying ? "Pausar (Espacio)" : "Reproducir (Espacio)")

            Button {
                playback.nextTrack()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .help("Siguiente pista")

            if isLongTrack {
                Button {
                    playback.seek(by: 10)
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.title3)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Adelantar 10 segundos")
            }
        }
    }

    private var volumeSection: some View {
        HStack(spacing: 8) {
            Button {
                playback.toggleMute()
            } label: {
                Image(systemName: volumeIconName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
            }
            .buttonStyle(.plain)
            .help(playback.isMuted ? "Activar sonido" : "Silenciar")

            Slider(
                value: Binding(
                    get: { playback.isMuted ? 0 : playback.volume },
                    set: { playback.setVolume($0) }
                ),
                in: 0...1
            )
            .controlSize(.mini)
            .frame(maxWidth: 160)

            if playback.compressorSettings.enabled {
                let db = playback.liveGainReductionDb
                let meterText = (playback.isPlaying && db < -0.05)
                    ? String(format: "DSP %.1f dB", db)
                    : (playback.usesRealCoreAudioDSP ? "DSP activo" : "Nivelado")
                HStack(spacing: 4) {
                    Image(systemName: "waveform.path.ecg")
                    Text(meterText)
                        .monospacedDigit()
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                .help(
                    playback.usesRealCoreAudioDSP
                        ? "Compresor Core Audio real (\(playback.compressorSettings.preset.label))"
                        : "Normalización de volumen (\(playback.compressorSettings.preset.label))"
                )
            }
        }
    }

    private var volumeIconName: String {
        if playback.isMuted || playback.volume <= 0.01 { return "speaker.slash.fill" }
        if playback.volume < 0.45 { return "speaker.wave.1.fill" }
        if playback.volume < 0.8 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private var utilityFooterBar: some View {
        HStack(spacing: 10) {
            Button {
                store.isQueueSheetPresented = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet")
                    Text("Cola")
                    Text("\(store.state.queue.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.bordered)

            Spacer()

            if let remaining = playback.sleepRemainingSec {
                let mins = max(1, Int(ceil(Double(remaining) / 60.0)))
                HStack(spacing: 4) {
                    Image(systemName: "moon.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("\(mins) min")
                        .monospacedDigit()
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .help("Temporizador de apagado activo")
            } else if playback.sleepOnTrackEnd {
                HStack(spacing: 4) {
                    Image(systemName: "moon.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("Fin pista")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            }

            Button {
                isMorePopoverPresented.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "ellipsis.circle")
                    Text("Más")
                }
                .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.bordered)
            .popover(isPresented: $isMorePopoverPresented, arrowEdge: .top) {
                playbackOptionsPopover
            }
        }
    }

    private var playbackOptionsPopover: some View {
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
                                .font(.caption.monospacedDigit().weight(selected ? .bold : .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? Color.accentColor : Color.primary.opacity(0.08))
                                )
                                .foregroundStyle(selected ? Color.black : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            // 2. Sleep Timer
            VStack(alignment: .leading, spacing: 8) {
                Label("Temporizador de apagado", systemImage: "moon.zzz")
                    .font(.subheadline.weight(.semibold))

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(SleepTimerOption.standardOptions, id: \.self) { option in
                        let active = isSleepOptionActive(option)
                        Button {
                            playback.selectSleepOption(option)
                        } label: {
                            Text(option.label)
                                .font(.caption.weight(active ? .bold : .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(active ? Color.accentColor : Color.primary.opacity(0.08))
                                )
                                .foregroundStyle(active ? Color.black : Color.primary)
                        }
                        .buttonStyle(.plain)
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
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(playback.repeatMode != .off ? Color.accentColor : Color.primary.opacity(0.08))
                        )
                        .foregroundStyle(playback.repeatMode != .off ? Color.black : Color.primary)
                }
                .buttonStyle(.plain)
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
