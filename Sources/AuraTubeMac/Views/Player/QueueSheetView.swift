import SwiftUI
import AuraTubeCore

/// Queue management sheet with accent-insensitive search, Drag & Drop reordering, Save as Playlist, and VGM drop zone.
struct QueueSheetView: View {
    let store: AppStore
    let onDismiss: () -> Void

    @State private var searchQuery: String = ""
    @State private var isDropTargeted: Bool = false

    private var filteredEntries: [FilteredQueueTrack] {
        LibraryDomain.filterQueueTracks(store.state.queue, query: searchQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "list.bullet")
                    .foregroundStyle(.secondary)
                Text("Cola de reproducción")
                    .font(.headline)
                Text("(\(store.state.queue.count))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer()

                if !store.state.queue.isEmpty {
                    Button {
                        store.saveQueueAsPlaylist()
                    } label: {
                        Label("Guardar como lista", systemImage: "folder.badge.plus")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                }

                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            // Search Bar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filtrar cola por título o canal…", text: $searchQuery)
                    .textFieldStyle(.plain)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            // Queue List
            if filteredEntries.isEmpty {
                ContentUnavailableView.search(text: searchQuery)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let canReorder = searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
                List {
                    ForEach(filteredEntries) { entry in
                        queueRow(entry)
                    }
                    .onMove { source, destination in
                        guard canReorder else { return }
                        store.moveQueueOffsets(from: source, to: destination)
                    }
                }
                .listStyle(.inset)
            }

            // VGM Drop Hint Footer
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.doc")
                    .font(.caption)
                Text("Arrastra archivos .vgm o .vgz aquí para añadirlos a la cola")
                    .font(.caption)
            }
            .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(isDropTargeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03))
        }
        .frame(width: 540, height: 520)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: isDropTargeted ? 2 : 0)
        )
        .dropDestination(for: URL.self) { urls, _ in
            Task {
                await store.importVGMFiles(urls: urls, playImmediately: false)
            }
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    private func queueRow(_ entry: FilteredQueueTrack) -> some View {
        let isCurrent = entry.realIdx == store.state.currentIndex
        let savedSec = store.state.savedPositions[entry.track.videoId]

        return HStack(spacing: 12) {
            TrackArtworkView(track: entry.track, size: 42, cornerRadius: 8)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.black.opacity(0.45))
                        Image(systemName: store.playback.isPlaying ? "waveform" : "pause.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    }
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.track.title)
                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(entry.track.author)
                        .lineLimit(1)
                    Text("·")
                    Text(TimeFormatting.formatDuration(entry.track.durationSeconds))
                        .monospacedDigit()
                    if let savedSec, savedSec > 5 {
                        Text("· \(TimeFormatting.formatDuration(Double(savedSec)))")
                            .monospacedDigit()
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                store.trackForAddToPlaylistModal = entry.track
            } label: {
                Image(systemName: "text.badge.plus")
            }
            .buttonStyle(.borderless)
            .help("Añadir a una lista")

            Button {
                store.removeQueueTrack(at: entry.realIdx)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Quitar de la cola")
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture {
            store.playback.playTrack(at: entry.realIdx, autoPlay: true)
        }
    }
}
