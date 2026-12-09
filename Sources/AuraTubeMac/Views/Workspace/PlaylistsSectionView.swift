import SwiftUI
import AuraTubeCore

/// Playlists section inside the unified Biblioteca view.
struct PlaylistsSectionView: View {
    let store: AppStore

    @State private var isCreatingPlaylist = false
    @State private var newPlaylistName = ""
    @State private var playlistPendingDeletion: Playlist?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Section Header
            HStack {
                Label("Listas de reproducción", systemImage: "music.note.list")
                    .font(.headline)
                Spacer()
                Button {
                    isCreatingPlaylist.toggle()
                } label: {
                    Label("Nueva lista", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if isCreatingPlaylist {
                HStack(spacing: 8) {
                    TextField("Nombre de la nueva lista…", text: $newPlaylistName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(submitNewPlaylist)
                    Button("Crear", action: submitNewPlaylist)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancelar") {
                        newPlaylistName = ""
                        isCreatingPlaylist = false
                    }
                    .controlSize(.small)
                }
            }

            // Horizontal Playlist Selector Pills
            if store.state.playlists.isEmpty {
                Text("No hay listas todavía. Crea una o guarda tu cola actual.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.state.playlists) { playlist in
                            let isSelected = store.activePlaylist?.id == playlist.id
                            Button {
                                store.selectedPlaylistId = playlist.id
                            } label: {
                                HStack(spacing: 6) {
                                    Text(playlist.name)
                                        .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                        .lineLimit(1)
                                    Text("\(playlist.tracks.count)")
                                        .font(.caption2.monospacedDigit())
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(
                                            Capsule().fill(isSelected ? Color.black.opacity(0.18) : Color.primary.opacity(0.08))
                                        )
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.06))
                                )
                                .foregroundStyle(isSelected ? Color.black : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Active Playlist Detail Card
                if let active = store.activePlaylist {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(active.name)
                                    .font(.subheadline.weight(.semibold))
                                if !active.description.isEmpty {
                                    Text(active.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer()

                            Button {
                                store.playEntirePlaylist(active, startIndex: 0)
                            } label: {
                                Label("Reproducir", systemImage: "play.fill")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(active.tracks.isEmpty)

                            Button(role: .destructive) {
                                playlistPendingDeletion = active
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Eliminar lista")
                        }

                        if active.tracks.isEmpty {
                            Text("Esta lista está vacía. Usa el botón \"Guardar\" en cualquier pista para añadirla aquí.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        } else {
                            LazyVStack(spacing: 4) {
                                ForEach(Array(active.tracks.enumerated()), id: \.element.videoId) { idx, track in
                                    playlistTrackRow(playlist: active, index: idx, track: track)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.primary.opacity(0.035))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                            )
                    )
                }
            }
        }
        .confirmationDialog(
            "¿Eliminar lista \"\(playlistPendingDeletion?.name ?? "")\"?",
            isPresented: Binding(
                get: { playlistPendingDeletion != nil },
                set: { if !$0 { playlistPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Eliminar lista", role: .destructive) {
                if let pl = playlistPendingDeletion {
                    store.deletePlaylist(id: pl.id)
                }
                playlistPendingDeletion = nil
            }
            Button("Cancelar", role: .cancel) {
                playlistPendingDeletion = nil
            }
        }
    }

    private func playlistTrackRow(playlist: Playlist, index: Int, track: Track) -> some View {
        let isCurrent = store.currentTrack?.videoId == track.videoId

        return HStack(spacing: 10) {
            TrackArtworkView(track: track, size: 38, cornerRadius: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text(track.author).lineLimit(1)
                    Text("·")
                    Text(TimeFormatting.formatDuration(track.durationSeconds)).monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 4) {
                if index > 0 {
                    Button {
                        store.reorderPlaylistTrack(playlistId: playlist.id, fromIndex: index, toIndex: index - 1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .help("Subir")
                }

                if index < playlist.tracks.count - 1 {
                    Button {
                        store.reorderPlaylistTrack(playlistId: playlist.id, fromIndex: index, toIndex: index + 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .help("Bajar")
                }

                Button {
                    store.enqueueSingleTrack(track)
                } label: {
                    Image(systemName: "text.append")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Añadir a la cola")

                Button {
                    store.removeTrackFromPlaylist(playlistId: playlist.id, videoId: track.videoId)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Quitar de la lista")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isCurrent ? Color.accentColor.opacity(0.10) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.playEntirePlaylist(playlist, startIndex: index)
        }
    }

    private func submitNewPlaylist() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.createPlaylist(name: trimmed)
        newPlaylistName = ""
        isCreatingPlaylist = false
    }
}
