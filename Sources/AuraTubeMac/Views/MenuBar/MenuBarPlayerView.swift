import AppKit
import SwiftUI
import AuraTubeCore

/// Compact macOS MenuBarExtra mini-player allowing instant playback control even when the main window is closed or hidden.
struct MenuBarPlayerView: View {
    let store: AppStore
    @Environment(\.openWindow) private var openWindow

    private var playback: PlaybackEngine { store.playback }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let track = store.currentTrack {
                HStack(spacing: 10) {
                    TrackArtworkView(track: track, size: 46, cornerRadius: 9)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(track.author)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                // Compact progress bar
                VStack(spacing: 4) {
                    ProgressView(value: playback.progressPercent)
                        .tint(Color.accentColor)
                    HStack {
                        Text(TimeFormatting.formatDuration(playback.currentTime))
                        Spacer()
                        if let rem = playback.sleepRemainingSec {
                            Label("\(max(1, Int(ceil(Double(rem) / 60.0)))) min", systemImage: "moon.fill")
                                .foregroundStyle(Color.accentColor)
                            Spacer()
                        } else if playback.sleepOnTrackEnd {
                            Label("Fin pista", systemImage: "moon.fill")
                                .foregroundStyle(Color.accentColor)
                            Spacer()
                        }
                        Text(TimeFormatting.formatDuration(playback.effectiveDuration))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                // Compact Transport Row
                HStack(spacing: 16) {
                    Spacer()

                    Button {
                        playback.previousTrack()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.title3)
                    }
                    .buttonStyle(.plain)

                    Button {
                        playback.togglePlayPause()
                    } label: {
                        Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)

                    Button {
                        playback.nextTrack()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.title3)
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
            } else {
                Text("Sin pista activa en AudioWave")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(spacing: 4) {
                menuActionButton(title: "Pegar enlace de YouTube y reproducir", systemImage: "doc.on.clipboard") {
                    Task { _ = await store.pasteAndPlayFromClipboard() }
                }

                menuActionButton(title: "Abrir ventana de AudioWave", systemImage: "macwindow") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }

                Divider()
                    .padding(.vertical, 2)

                menuActionButton(title: "Salir de AudioWave", systemImage: "power") {
                    store.saveImmediately()
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(14)
        .frame(width: 290)
        .preferredColorScheme(store.preferredColorScheme)
    }

    private func menuActionButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .frame(width: 16)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.subheadline)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
