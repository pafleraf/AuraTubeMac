import SwiftUI
import AuraTubeCore

/// Sheet to add a Track to an existing Playlist or create a new Playlist containing that Track.
struct AddToPlaylistSheet: View {
    let store: AppStore
    let track: Track
    let onDismiss: () -> Void

    @State private var newPlaylistName: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                TrackArtworkView(track: track, size: 48, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Guardar en lista")
                        .font(.headline)
                    Text(track.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Divider()

            if store.state.playlists.isEmpty {
                Text("Aún no tienes listas creadas. Crea la primera abajo.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(store.state.playlists) { playlist in
                            let alreadyIn = playlist.tracks.contains { $0.videoId == track.videoId }
                            Button {
                                store.addTrackToPlaylist(playlistId: playlist.id, track: track)
                                onDismiss()
                            } label: {
                                HStack {
                                    Image(systemName: alreadyIn ? "checkmark.circle.fill" : "music.note.list")
                                        .foregroundStyle(alreadyIn ? Color.accentColor : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(playlist.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text("\(playlist.tracks.count) pistas")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if alreadyIn {
                                        Text("Añadida")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color.primary.opacity(0.05))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("O crear una lista nueva")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField("Nombre de la lista...", text: $newPlaylistName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(createAndClose)

                    Button("Crear y guardar", action: createAndClose)
                        .buttonStyle(.borderedProminent)
                        .disabled(newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func createAndClose() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.createPlaylistWithTrack(name: trimmed, track: track)
        onDismiss()
    }
}
