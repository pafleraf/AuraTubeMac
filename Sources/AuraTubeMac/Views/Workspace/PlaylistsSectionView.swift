import SwiftUI
import AuraTubeCore

/// Dedicated macOS HIG Playlist detail view opened directly from the Sidebar.
/// Features a hero playlist header, native `List` with drag & drop `.onMove` reordering,
/// toolbar `.searchable` filtering, progressive hover actions, and native `.contextMenu`.
struct PlaylistsSectionView: View {
    let store: AppStore
    let playlist: Playlist
    let searchQuery: String

    @State private var selectedVideoId: String?
    @State private var hoveredVideoId: String?
    @State private var showDeleteConfirmation: Bool = false

    private var filteredTracks: [(index: Int, track: Track)] {
        let enumerated = Array(playlist.tracks.enumerated()).map { (index: $0.offset, track: $0.element) }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return enumerated }
        let needle = trimmed.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return enumerated.filter { entry in
            entry.track.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle) ||
            entry.track.author.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle)
        }
    }

    private var totalDurationSeconds: Double {
        playlist.tracks.reduce(0) { $0 + max(0, $1.durationSeconds) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Native Playlist Hero Header
            HStack(alignment: .center, spacing: 16) {
                if let leadTrack = playlist.tracks.first {
                    TrackArtworkView(track: leadTrack, size: 78, cornerRadius: 12)
                        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 78, height: 78)
                        .overlay {
                            Image(systemName: "music.note.list")
                                .font(.title)
                                .foregroundStyle(Color.accentColor)
                        }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("LISTA DE REPRODUCCIÓN")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Text(playlist.name)
                        .font(.title2.weight(.bold))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if !playlist.description.isEmpty {
                            Text(playlist.description)
                                .lineLimit(1)
                            Text("·")
                        }
                        Text("\(playlist.tracks.count) \(playlist.tracks.count == 1 ? "pista" : "pistas")")
                            .monospacedDigit()
                        if totalDurationSeconds > 0 {
                            Text("·")
                            Text(TimeFormatting.formatDuration(totalDurationSeconds))
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        store.playEntirePlaylist(playlist, startIndex: 0)
                    } label: {
                        Label("Reproducir", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(playlist.tracks.isEmpty)

                    Menu {
                        Button(role: .destructive) {
                            showDeleteConfirmation = true
                        } label: {
                            Label("Eliminar lista…", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 28)
                    .help("Opciones de la lista")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            // Native Reorderable Track List
            if playlist.tracks.isEmpty {
                ContentUnavailableView(
                    "Lista vacía",
                    systemImage: "music.note.list",
                    description: Text("Usa \"Guardar en lista\" en cualquier pista o episodio para añadirlo aquí.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredTracks.isEmpty {
                ContentUnavailableView.search(text: searchQuery)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let canReorder = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                List(selection: $selectedVideoId) {
                    ForEach(filteredTracks, id: \.track.videoId) { entry in
                        trackRow(index: entry.index, track: entry.track)
                            .tag(entry.track.videoId)
                    }
                    .onMove { source, destination in
                        guard canReorder else { return }
                        store.movePlaylistTrackOffsets(playlistId: playlist.id, from: source, to: destination)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .onKeyPress(.return) {
                    if let selectedVideoId,
                       let match = filteredTracks.first(where: { $0.track.videoId == selectedVideoId }) {
                        store.playEntirePlaylist(playlist, startIndex: match.index)
                        return .handled
                    }
                    return .ignored
                }
            }
        }
        .confirmationDialog(
            "¿Eliminar lista \"\(playlist.name)\"?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Eliminar lista", role: .destructive) {
                store.deletePlaylist(id: playlist.id)
            }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private func trackRow(index: Int, track: Track) -> some View {
        let isCurrent = store.currentTrack?.videoId == track.videoId
        let isHovered = hoveredVideoId == track.videoId

        return HStack(spacing: 12) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 24, alignment: .trailing)

            TrackArtworkView(track: track, size: 38, cornerRadius: 7)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(.black.opacity(0.45))
                        Image(systemName: store.playback.isPlaying ? "waveform" : "pause.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(1)

                Text(track.author)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button {
                    store.enqueueSingleTrack(track)
                } label: {
                    Label("Cola", systemImage: "text.append")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Añadir pista a la cola")

                Menu {
                    trackContextMenu(index: index, track: track)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24)
                .help("Más opciones")
            }
            .fixedSize()
            .opacity(isHovered ? 1 : 0)
            .allowsHitTesting(isHovered)

            Text(TimeFormatting.formatDuration(track.durationSeconds))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
        }
        .frame(minHeight: 42)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredVideoId = hovering ? track.videoId : (hoveredVideoId == track.videoId ? nil : hoveredVideoId)
        }
        .onTapGesture(count: 2) {
            store.playEntirePlaylist(playlist, startIndex: index)
        }
        .onTapGesture(count: 1) {
            selectedVideoId = track.videoId
            store.playEntirePlaylist(playlist, startIndex: index)
        }
        .contextMenu {
            trackContextMenu(index: index, track: track)
        }
    }

    @ViewBuilder
    private func trackContextMenu(index: Int, track: Track) -> some View {
        Button {
            store.playEntirePlaylist(playlist, startIndex: index)
        } label: {
            Label("Reproducir desde aquí", systemImage: "play.fill")
        }

        Button {
            store.enqueueSingleTrack(track)
        } label: {
            Label("Añadir a la cola", systemImage: "text.append")
        }

        Button {
            store.trackForAddToPlaylistModal = track
        } label: {
            Label("Añadir a otra lista…", systemImage: "text.badge.plus")
        }

        Divider()

        Button(role: .destructive) {
            store.removeTrackFromPlaylist(playlistId: playlist.id, videoId: track.videoId)
        } label: {
            Label("Quitar de esta lista", systemImage: "minus.circle")
        }
    }
}
