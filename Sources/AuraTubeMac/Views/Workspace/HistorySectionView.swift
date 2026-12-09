import SwiftUI
import AuraTubeCore

/// Listening History section with 7-day Swift Charts overview, search filter, and resume-from-position rows.
struct HistorySectionView: View {
    let store: AppStore

    @State private var searchQuery = ""
    @State private var showClearConfirmation = false

    private var filteredHistory: [HistoryItem] {
        LibraryDomain.filterHistoryItems(store.state.history, query: searchQuery)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Historial de escucha", systemImage: "clock.arrow.circlepath")
                    .font(.headline)

                Text("(\(store.state.history.count))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer()

                if !store.state.history.isEmpty {
                    Button(role: .destructive) {
                        showClearConfirmation = true
                    } label: {
                        Text("Borrar historial")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            // 7-day native Swift Charts summary
            ListeningHistoryChartView(
                dailyListeningSeconds: store.state.dailyListeningSeconds,
                history: store.state.history
            )

            // Search bar
            if !store.state.history.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Buscar en el historial…", text: $searchQuery)
                        .textFieldStyle(.plain)
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if filteredHistory.isEmpty {
                Text(searchQuery.isEmpty ? "Todavía no hay pistas reproducidas." : "Sin coincidencias en el historial.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else {
                LazyVStack(spacing: 4) {
                    ForEach(filteredHistory) { item in
                        historyRow(item)
                    }
                }
            }
        }
        .confirmationDialog(
            "¿Borrar todo el historial de escucha?",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Borrar historial", role: .destructive) {
                store.clearHistory()
            }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private func historyRow(_ item: HistoryItem) -> some View {
        let savedSec = store.state.savedPositions[item.track.videoId] ?? item.lastPosition

        return HStack(spacing: 10) {
            TrackArtworkView(track: item.track, size: 40, cornerRadius: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.track.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(item.track.author).lineLimit(1)
                    Text("·")
                    Text(TimeFormatting.formatRelativeTime(timestampMs: item.playedAt))
                    if savedSec > 5 {
                        Text("· Reanudar \(TimeFormatting.formatDuration(Double(savedSec)))")
                            .monospacedDigit()
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                Button {
                    store.enqueueSingleTrack(item.track)
                } label: {
                    Image(systemName: "text.append")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Añadir a la cola")

                Button {
                    store.trackForAddToPlaylistModal = item.track
                } label: {
                    Image(systemName: "text.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Guardar en lista")

                Button {
                    store.deleteHistoryItem(id: item.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Eliminar del historial")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.playSpecificTrack(item.track, resumeSec: TimeInterval(savedSec))
        }
    }
}
