import SwiftUI
import AuraTubeCore

/// Non-modal macOS right `.inspector` for managing the playback queue alongside Library, Channels, or Now Playing.
/// Supports keyboard selection, native drag & drop reordering, progressive hover actions, context menus, and VGM file drops.
struct QueueInspectorView: View {
    let store: AppStore

    @State private var localSearchQuery: String = ""
    @State private var hoveredVideoId: String?
    @State private var selectedEntryId: String?
    @State private var isDropTargeted: Bool = false

    private var effectiveQuery: String {
        let local = localSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !local.isEmpty { return local }
        if store.selectedDestination == .nowPlaying {
            return store.toolbarSearchText
        }
        return ""
    }

    private var filteredEntries: [FilteredQueueTrack] {
        LibraryDomain.filterQueueTracks(store.state.queue, query: effectiveQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Inspector Header
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("A continuación")
                        .font(.headline)
                    Text("\(store.state.queue.count) \(store.state.queue.count == 1 ? "pista" : "pistas") en cola")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !store.state.queue.isEmpty {
                    Button {
                        store.saveQueueAsPlaylist()
                    } label: {
                        Label("Guardar", systemImage: "folder.badge.plus")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Guardar la cola actual como lista de reproducción")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if store.state.queue.count > 6 {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Filtrar cola…", text: $localSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                    if !localSearchQuery.isEmpty {
                        Button {
                            localSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }

            Divider()

            // Native Queue List
            if store.state.queue.isEmpty {
                ContentUnavailableView(
                    "Cola vacía",
                    systemImage: "list.bullet",
                    description: Text("Añade pistas de YouTube o arrastra archivos .vgm/.vgz aquí.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredEntries.isEmpty {
                ContentUnavailableView.search(text: effectiveQuery)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let canReorder = effectiveQuery.trimmingCharacters(in: .whitespaces).isEmpty
                List(selection: $selectedEntryId) {
                    ForEach(filteredEntries) { entry in
                        queueRow(entry)
                            .tag(entry.id)
                    }
                    .onMove { source, destination in
                        guard canReorder else { return }
                        store.moveQueueOffsets(from: source, to: destination)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            // VGM Drop Footer
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.doc")
                    .font(.caption)
                Text("Arrastra .vgm / .vgz aquí para encolar")
                    .font(.caption)
            }
            .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(isDropTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: isDropTargeted ? 2 : 0)
                .padding(2)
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
        let isHovered = hoveredVideoId == entry.id
        let savedSec = store.state.savedPositions[entry.track.videoId]

        return HStack(spacing: 10) {
            TrackArtworkView(track: entry.track, size: 38, cornerRadius: 7)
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
                Text(entry.track.title)
                    .font(.callout.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(1)

                HStack(spacing: 4) {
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

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Button {
                    store.trackForAddToPlaylistModal = entry.track
                } label: {
                    Image(systemName: "text.badge.plus")
                        .font(.caption)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Guardar pista en una lista")

                Button {
                    store.removeQueueTrack(at: entry.realIdx)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Quitar pista de la cola")
            }
            .fixedSize()
            .opacity(isHovered ? 1 : 0)
            .allowsHitTesting(isHovered)
        }
        .frame(minHeight: 42)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredVideoId = hovering ? entry.id : (hoveredVideoId == entry.id ? nil : hoveredVideoId)
        }
        .onTapGesture {
            store.playback.playTrack(at: entry.realIdx, autoPlay: true)
        }
        .contextMenu {
            Button {
                store.playback.playTrack(at: entry.realIdx, autoPlay: true)
            } label: {
                Label("Reproducir ahora", systemImage: "play.fill")
            }

            Button {
                store.trackForAddToPlaylistModal = entry.track
            } label: {
                Label("Guardar en lista…", systemImage: "text.badge.plus")
            }

            Divider()

            Button(role: .destructive) {
                store.removeQueueTrack(at: entry.realIdx)
            } label: {
                Label("Quitar de la cola", systemImage: "trash")
            }
        }
    }
}
