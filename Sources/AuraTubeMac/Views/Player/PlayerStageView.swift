import SwiftUI
import AuraTubeCore

/// Propuesta B ("Escenario Editorial & Halo Hero"):
/// Immersive macOS HIG "En reproducción" view featuring real chromatic palette extraction,
/// directional blurred artwork ambiance, a large hero cover with living halo & specular glass rim,
/// editorial typography, expanded Core Audio DSP glass telemetry card, and integrated Next-Up card.
struct PlayerStageView: View {
    let store: AppStore

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isOptionsPopoverPresented = false
    @State private var haloExpanded = false

    private var playback: PlaybackEngine { store.playback }
    private var currentTrack: Track? { store.currentTrack }
    private var isFocusMode: Bool { store.isImmersiveFocusMode }
    private var palette: ArtworkPalette { store.activeArtworkPalette }
    private var dynamicAccent: Color { palette.accentColor(for: colorScheme) }

    var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width >= 680

            ZStack {
                directionalChromaticBackdrop(size: geo.size)

                VStack(spacing: 0) {
                    topImmersiveStrip
                        .padding(.horizontal, 24)
                        .padding(.top, 14)

                    if let track = currentTrack {
                        if isWide {
                            Spacer(minLength: 12)
                            editorialSplitStage(for: track, availableSize: geo.size)
                                .padding(.horizontal, isFocusMode ? 44 : 28)
                            Spacer(minLength: 18)
                        } else {
                            ScrollView {
                                stackedEditorialStage(for: track, availableWidth: geo.size.width)
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 20)
                            }
                        }
                    } else {
                        Spacer()
                        emptyStage
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .animation(.easeInOut(duration: 0.65), value: palette)
        .onAppear {
            updateHaloAnimation()
        }
        .onChange(of: playback.isPlaying) { _, _ in
            updateHaloAnimation()
        }
    }

    // MARK: - Directional Chromatic Backdrop (Extracted Real Image Palette + Blurred Artwork)

    @ViewBuilder
    private func directionalChromaticBackdrop(size: CGSize) -> some View {
        let primaryOpacity: Double = colorScheme == .dark ? 0.44 : 0.24
        let secondaryOpacity: Double = colorScheme == .dark ? 0.30 : 0.16
        let artworkOpacity: Double = colorScheme == .dark ? 0.22 : 0.11

        ZStack {
            // Subtle blurred artwork texture for true organic color bleed
            if let track = currentTrack,
               !track.isLocalVgmTrack,
               let url = URL(string: track.thumbnailUrl),
               url.scheme == "https" || url.scheme == "http" {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: size.width, height: size.height)
                            .blur(radius: 85)
                            .saturation(1.45)
                            .opacity(artworkOpacity)
                            .scaleEffect(1.25)
                            .transition(.opacity.animation(.easeInOut(duration: 0.55)))
                    }
                }
                .allowsHitTesting(false)
            }

            // Primary chromatic orb anchoring the left hero artwork side
            Circle()
                .fill(palette.primaryColor)
                .frame(width: max(420, size.width * 0.58), height: max(420, size.width * 0.58))
                .blur(radius: 110)
                .opacity(primaryOpacity)
                .scaleEffect(haloExpanded ? 1.09 : 0.98)
                .offset(x: -size.width * 0.22, y: -size.height * 0.10)
                .allowsHitTesting(false)

            // Secondary complementary orb for dual-tone chromatic depth
            Circle()
                .fill(palette.secondaryColor)
                .frame(width: max(360, size.width * 0.46), height: max(360, size.width * 0.46))
                .blur(radius: 105)
                .opacity(secondaryOpacity)
                .scaleEffect(haloExpanded ? 0.96 : 1.06)
                .offset(x: -size.width * 0.04, y: size.height * 0.26)
                .allowsHitTesting(false)

            // Directional calming scrim so editorial typography on the right stays crisp in Light & Dark
            LinearGradient(
                colors: [
                    Color.clear,
                    Color(nsColor: .windowBackgroundColor).opacity(colorScheme == .dark ? 0.56 : 0.64)
                ],
                startPoint: .leading,
                endPoint: .trailing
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
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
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
            .tint(isFocusMode ? dynamicAccent : .primary)
            .help(isFocusMode ? "Mostrar barra lateral (⌥⌘F)" : "Ocultar paneles laterales para escucha inmersiva (⌥⌘F)")
        }
    }

    // MARK: - Wide Editorial Split Stage (Propuesta B)

    private func editorialSplitStage(for track: Track, availableSize: CGSize) -> some View {
        let maxByHeight = max(250, min(390, availableSize.height - 155))
        let maxByWidth = max(250, min(390, availableSize.width * (isFocusMode ? 0.42 : 0.39)))
        let artworkSize = min(maxByHeight, maxByWidth)

        return HStack(alignment: .center, spacing: isFocusMode ? 48 : 34) {
            heroArtworkWithHalo(for: track, size: artworkSize)
                .frame(maxWidth: .infinity)

            editorialRightColumn(for: track)
                .frame(maxWidth: 460, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: 980)
    }

    private func stackedEditorialStage(for track: Track, availableWidth: CGFloat) -> some View {
        let artworkSize = max(230, min(320, availableWidth - 80))
        return VStack(spacing: 26) {
            heroArtworkWithHalo(for: track, size: artworkSize)
            editorialRightColumn(for: track)
                .frame(maxWidth: 460, alignment: .leading)
        }
    }

    // MARK: - Left Column: Large Hero Artwork with Living Chromatic Halo & Glass Rim

    private func heroArtworkWithHalo(for track: Track, size: CGFloat) -> some View {
        ZStack {
            // Living colored halo cast directly from the extracted image palette
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [palette.primaryColor, palette.secondaryColor],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size * 0.96, height: size * 0.96)
                .blur(radius: 42)
                .opacity(colorScheme == .dark ? 0.62 : 0.38)
                .scaleEffect(haloExpanded ? 1.05 : 0.98)
                .offset(y: 14)
                .allowsHitTesting(false)

            // Blurred artwork shadow layer for exact color reflection underneath
            if !track.isLocalVgmTrack,
               let url = URL(string: track.thumbnailUrl),
               url.scheme == "https" || url.scheme == "http" {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: size * 0.90, height: size * 0.90)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .blur(radius: 26)
                            .opacity(colorScheme == .dark ? 0.45 : 0.25)
                            .offset(y: 18)
                            .allowsHitTesting(false)
                    }
                }
            }

            // Crisp Hero Artwork + Specular Glass Rim
            TrackArtworkView(track: track, size: size, cornerRadius: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(colorScheme == .dark ? 0.36 : 0.55),
                                    Color.white.opacity(0.08),
                                    Color.black.opacity(0.14)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.25
                        )
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.48 : 0.22), radius: 30, y: 18)
                .animation(.snappy(duration: 0.26), value: isFocusMode)
        }
    }

    // MARK: - Right Column: Editorial Metadata, Expanded DSP Card, Tinted Actions & Next Up

    private func editorialRightColumn(for track: Track) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            // Editorial Kicker + Large Title + Author
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(track.isLocalVgmTrack ? "SÍNTESIS RETRO HARDWARE" : "EN REPRODUCCIÓN AHORA")
                        .font(.caption.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(dynamicAccent)

                    if let remaining = playback.sleepRemainingSec {
                        let mins = max(1, Int(ceil(Double(remaining) / 60.0)))
                        Label("\(mins) min", systemImage: "moon.fill")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(dynamicAccent)
                    } else if playback.sleepOnTrackEnd {
                        Label("Fin pista", systemImage: "moon.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(dynamicAccent)
                    }
                }

                Text(track.title)
                    .font((isFocusMode ? Font.largeTitle : Font.title).weight(.bold))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                Text(track.author)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            // Expanded Translucent Core Audio DSP & Hardware Telemetry Card
            dspAndHardwareGlassCard(for: track)

            // Contextual Action Row tinted with Artwork Palette
            HStack(spacing: 10) {
                Button {
                    store.trackForAddToPlaylistModal = track
                } label: {
                    Label("Guardar en lista", systemImage: "text.badge.plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                if !track.isLocalVgmTrack {
                    if store.isCurrentAuthorSubscribed {
                        Button {
                            Task { await store.toggleSubscribeCurrentTrack() }
                        } label: {
                            Label("Siguiendo", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(dynamicAccent)
                        .controlSize(.large)
                        .disabled(store.isSubscribingChannel)
                    } else {
                        Button {
                            Task { await store.toggleSubscribeCurrentTrack() }
                        } label: {
                            HStack(spacing: 6) {
                                if store.isSubscribingChannel {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "plus.circle")
                                }
                                Text("Seguir canal")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(store.isSubscribingChannel)
                    }
                }

                Button {
                    isOptionsPopoverPresented.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .help("Velocidad, temporizador y repetición")
                .popover(isPresented: $isOptionsPopoverPresented, arrowEdge: .bottom) {
                    PlaybackOptionsPopoverView(store: store)
                }
            }

            // Integrated Translucent "A continuación" Strip
            if let nextTrack = store.nextUpTrack {
                nextUpGlassCard(nextTrack: nextTrack)
            }
        }
    }

    private func dspAndHardwareGlassCard(for track: Track) -> some View {
        let db = playback.liveGainReductionDb
        let activeReduction = playback.isPlaying && playback.compressorSettings.enabled && db < -0.05
        let normalizedFill = activeReduction ? min(1.0, abs(db) / 9.0) : 0.0

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg")
                    .foregroundStyle(dynamicAccent)

                Text(
                    playback.compressorSettings.enabled
                        ? "Compresor Core Audio (\(playback.compressorSettings.preset.label))"
                        : "Normalizador dinámico desactivado"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

                Spacer()

                if playback.compressorSettings.enabled {
                    Text(
                        activeReduction
                            ? String(format: "%.1f dB", db)
                            : (playback.isPlaying ? "0.0 dB" : "En pausa")
                    )
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(dynamicAccent)
                }
            }

            if playback.compressorSettings.enabled && playback.usesRealCoreAudioDSP {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.10))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [palette.primaryColor, dynamicAccent],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(0, proxy.size.width * normalizedFill))
                            .animation(.linear(duration: 0.12), value: normalizedFill)
                    }
                }
                .frame(height: 7)
            }

            if let chips = track.vgmMetadata?.chips, !chips.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(chips.prefix(4)), id: \.self) { chip in
                        Text(chip)
                            .font(.caption2.monospaced().weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(dynamicAccent.opacity(0.18)))
                            .foregroundStyle(dynamicAccent)
                    }
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(colorScheme == .dark ? 0.18 : 0.45), Color.primary.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }

    private func nextUpGlassCard(nextTrack: Track) -> some View {
        HStack(spacing: 12) {
            TrackArtworkView(track: nextTrack, size: 40, cornerRadius: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text("A continuación")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(nextTrack.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    store.isQueueInspectorPresented.toggle()
                }
            } label: {
                Text("Ver cola →")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(dynamicAccent)
            }
            .buttonStyle(.plain)
            .help("Mostrar u ocultar inspector de cola (⌘L)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.9)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            playback.nextTrack()
        }
        .help("Haz clic para saltar a la siguiente pista")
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

    private func updateHaloAnimation() {
        guard !reduceMotion, playback.isPlaying else {
            withAnimation(.easeOut(duration: 0.5)) {
                haloExpanded = false
            }
            return
        }
        withAnimation(.easeInOut(duration: 4.5).repeatForever(autoreverses: true)) {
            haloExpanded = true
        }
    }
}
