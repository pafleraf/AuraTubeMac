import SwiftUI
import AuraTubeCore

/// Immersive macOS HIG "En reproducción" stage:
/// Edge-to-edge multi-layer artwork ambient aura, scalable hero artwork, live graphical Core Audio DSP
/// gain-reduction meter, VGM synth chip tags, Focus Mode toggle, and native contextual actions.
struct PlayerStageView: View {
    let store: AppStore

    @State private var isOptionsPopoverPresented = false

    private var playback: PlaybackEngine { store.playback }
    private var currentTrack: Track? { store.currentTrack }
    private var isFocusMode: Bool { store.isImmersiveFocusMode }

    var body: some View {
        ZStack {
            ambientAuraBackdrop

            VStack(spacing: 0) {
                topImmersiveStrip
                    .padding(.horizontal, 20)
                    .padding(.top, 14)

                Spacer(minLength: 16)

                if let track = currentTrack {
                    heroStage(for: track)
                        .padding(.horizontal, 28)
                } else {
                    emptyStage
                }

                Spacer(minLength: 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    // MARK: - Multi-layer Edge-to-Edge Ambient Artwork Aura (HIG Background Extension)

    @ViewBuilder
    private var ambientAuraBackdrop: some View {
        ZStack {
            if let track = currentTrack,
               !track.isLocalVgmTrack,
               let url = URL(string: track.thumbnailUrl),
               url.scheme == "https" || url.scheme == "http" {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 72)
                            .saturation(1.3)
                            .opacity(0.28)
                            .scaleEffect(1.28)
                            .transition(.opacity.animation(.easeInOut(duration: 0.45)))
                    }
                }
                .allowsHitTesting(false)
            } else if currentTrack?.isLocalVgmTrack == true {
                RadialGradient(
                    colors: [
                        Color.accentColor.opacity(0.26),
                        Color.accentColor.opacity(0.08),
                        Color.clear
                    ],
                    center: .init(x: 0.5, y: 0.35),
                    startRadius: 24,
                    endRadius: 420
                )
                .allowsHitTesting(false)
            } else {
                RadialGradient(
                    colors: [Color.accentColor.opacity(0.10), Color.clear],
                    center: .init(x: 0.5, y: 0.35),
                    startRadius: 20,
                    endRadius: 360
                )
                .allowsHitTesting(false)
            }

            // Soft edge vignette keeping typography crisp across Light and Dark macOS appearances
            RadialGradient(
                colors: [
                    Color.clear,
                    Color(nsColor: .windowBackgroundColor).opacity(0.75)
                ],
                center: .init(x: 0.5, y: 0.42),
                startRadius: 120,
                endRadius: 560
            )
            .allowsHitTesting(false)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    // MARK: - Top Immersive Strip

    private var topImmersiveStrip: some View {
        HStack {
            if let track = currentTrack {
                Label(
                    track.isLocalVgmTrack ? "Sintetizador VGM nativo" : playback.activeEngineBadge,
                    systemImage: track.isLocalVgmTrack ? "cpu" : "waveform"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.thinMaterial, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
            }

            Spacer()

            Button {
                store.isImmersiveFocusMode.toggle()
            } label: {
                Label(
                    isFocusMode ? "Salir de enfoque" : "Modo enfoque",
                    systemImage: isFocusMode
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right"
                )
                .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(isFocusMode ? Color.accentColor : .primary)
            .help(isFocusMode ? "Mostrar barra lateral (⌥⌘F)" : "Ocultar paneles laterales para escucha inmersiva (⌥⌘F)")
        }
    }

    // MARK: - Center Hero Stage

    private func heroStage(for track: Track) -> some View {
        let artworkSize: CGFloat = isFocusMode ? 286 : 236

        return VStack(spacing: 20) {
            // Hero artwork with subtle ambient shadow
            ZStack {
                if !track.isLocalVgmTrack,
                   let url = URL(string: track.thumbnailUrl),
                   url.scheme == "https" || url.scheme == "http" {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(width: artworkSize * 0.92, height: artworkSize * 0.92)
                                .blur(radius: 34)
                                .opacity(0.42)
                                .offset(y: 16)
                                .allowsHitTesting(false)
                        }
                    }
                }

                TrackArtworkView(track: track, size: artworkSize, cornerRadius: 20)
                    .shadow(color: .black.opacity(0.32), radius: 24, y: 14)
                    .animation(.snappy(duration: 0.25), value: isFocusMode)
            }

            // Title & Author
            VStack(spacing: 6) {
                Text(track.title)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: 540)

                Text(track.author)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            // Metadata Pills: VGM Chips + Live Core Audio DSP Reduction Meter
            HStack(spacing: 8) {
                if let chips = track.vgmMetadata?.chips, !chips.isEmpty {
                    ForEach(Array(chips.prefix(3)), id: \.self) { chip in
                        Text(chip)
                            .font(.caption.monospaced().weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                            .foregroundStyle(Color.accentColor)
                    }
                }

                if playback.compressorSettings.enabled {
                    liveDspMeterPill
                }

                if let remaining = playback.sleepRemainingSec {
                    let mins = max(1, Int(ceil(Double(remaining) / 60.0)))
                    Label("\(mins) min", systemImage: "moon.fill")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.thinMaterial, in: Capsule())
                } else if playback.sleepOnTrackEnd {
                    Label("Fin de pista", systemImage: "moon.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.thinMaterial, in: Capsule())
                }
            }

            // Contextual Native Action Bar
            HStack(spacing: 10) {
                Button {
                    store.trackForAddToPlaylistModal = track
                } label: {
                    Label("Guardar en lista", systemImage: "text.badge.plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                if !track.isLocalVgmTrack {
                    if store.isCurrentAuthorSubscribed {
                        Button {
                            Task { await store.toggleSubscribeCurrentTrack() }
                        } label: {
                            Label("Siguiendo", systemImage: "checkmark.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                        .disabled(store.isSubscribingChannel)
                    } else {
                        Button {
                            Task { await store.toggleSubscribeCurrentTrack() }
                        } label: {
                            HStack(spacing: 5) {
                                if store.isSubscribingChannel {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "plus.circle")
                                }
                                Text("Seguir canal")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(store.isSubscribingChannel)
                    }
                }

                Button {
                    isOptionsPopoverPresented.toggle()
                } label: {
                    Label("Opciones", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .popover(isPresented: $isOptionsPopoverPresented, arrowEdge: .bottom) {
                    PlaybackOptionsPopoverView(store: store)
                }
            }
            .padding(.top, 2)
        }
    }

    private var liveDspMeterPill: some View {
        let db = playback.liveGainReductionDb
        let activeReduction = playback.isPlaying && db < -0.05
        let normalizedFill = activeReduction ? min(1.0, abs(db) / 10.0) : 0.0

        return HStack(spacing: 7) {
            Image(systemName: "waveform.path.ecg")
            Text(
                activeReduction
                    ? String(format: "DSP %.1f dB", db)
                    : (playback.usesRealCoreAudioDSP ? "DSP activo" : "Nivelado")
            )
            .monospacedDigit()

            if playback.usesRealCoreAudioDSP {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.12))
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: max(0, proxy.size.width * normalizedFill))
                            .animation(.linear(duration: 0.12), value: normalizedFill)
                    }
                }
                .frame(width: 44, height: 5)
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.thinMaterial, in: Capsule())
        .overlay(
            Capsule().strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 0.75)
        )
        .help(
            playback.usesRealCoreAudioDSP
                ? "Compresor dinámico Core Audio en tiempo real (\(playback.compressorSettings.preset.label))"
                : "Normalizador de volumen (\(playback.compressorSettings.preset.label))"
        )
    }

    private var emptyStage: some View {
        ContentUnavailableView {
            Label("Nada reproduciéndose", systemImage: "waveform.circle")
        } description: {
            Text("Pega un enlace de YouTube o suelta archivos .vgm / .vgz en la ventana para empezar.")
        } actions: {
            Button {
                store.isAddContentPopoverPresented = true
            } label: {
                Label("Añadir enlace o VGM", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }
}
