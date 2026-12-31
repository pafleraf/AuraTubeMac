import SwiftUI
import AuraTubeCore

/// Dedicated macOS HIG Listening History view with 7-day Swift Charts summary,
/// unified toolbar `.searchable` filtering, native `List`, progressive hover actions, and `.contextMenu`.
struct HistorySectionView: View {
    let store: AppStore
    let searchQuery: String

    @State private var selectedItemId: String?
    @State private var hoveredItemId: String?
    @State private var showClearConfirmation = false

    private var filteredHistory: [HistoryItem] {
        LibraryDomain.filterHistoryItems(store.state.history, query: searchQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Summary & Swift Charts Header
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Actividad reciente")
                            .font(.headline)
                        Text("\(store.state.history.count) \(store.state.history.count == 1 ? "pista registrada" : "pistas registradas")")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if !store.state.history.isEmpty {
                        Button(role: .destructive) {
                            showClearConfirmation = true
                        } label: {
                            Label("Borrar historial", systemImage: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                ListeningHistoryChartView(
                    dailyListeningSeconds: store.state.dailyListeningSeconds,
                    history: store.state.history
                )
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            // Native macOS History List
            if store.state.history.isEmpty {
                ContentUnavailableView(
                    "Sin historial todavía",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Las pistas que reproduzcas aparecerán aquí con tu punto de reanudación guardado.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredHistory.isEmpty {
                ContentUnavailableView.search(text: searchQuery)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedItemId) {
                    ForEach(filteredHistory) { item in
                        historyRow(item)
                            .tag(item.id)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .onKeyPress(.return) {
                    if let selectedItemId,
                       let item = filteredHistory.first(where: { $0.id == selectedItemId }) {
                        let savedSec = store.state.savedPositions[item.track.videoId] ?? item.lastPosition
                        store.playSpecificTrack(item.track, resumeSec: TimeInterval(savedSec))
                        return .handled
                    }
                    return .ignored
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
        let isHovered = hoveredItemId == item.id
        let isCurrent = store.currentTrack?.videoId == item.track.videoId

        return HStack(spacing: 12) {
            TrackArtworkView(track: item.track, size: 40, cornerRadius: 8)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.black.opacity(0.45))
                        Image(systemName: store.playback.isPlaying ? "waveform" : "pause.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.track.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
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

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button {
                    store.enqueueSingleTrack(item.track)
                } label: {
                    Label("Cola", systemImage: "text.append")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Añadir pista a la cola")

                Button {
                    store.trackForAddToPlaylistModal = item.track
                } label: {
                    Label("Lista", systemImage: "text.badge.plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Guardar pista en una lista")

                Menu {
                    historyContextMenu(item: item, savedSec: savedSec)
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
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredItemId = hovering ? item.id : (hoveredItemId == item.id ? nil : hoveredItemId)
        }
        .onTapGesture(count: 2) {
            store.playSpecificTrack(item.track, resumeSec: TimeInterval(savedSec))
        }
        .onTapGesture(count: 1) {
            selectedItemId = item.id
            store.playSpecificTrack(item.track, resumeSec: TimeInterval(savedSec))
        }
        .contextMenu {
            historyContextMenu(item: item, savedSec: savedSec)
        }
    }

    @ViewBuilder
    private func historyContextMenu(item: HistoryItem, savedSec: Int) -> some View {
        Button {
            store.playSpecificTrack(item.track, resumeSec: TimeInterval(savedSec))
        } label: {
            Label(
                savedSec > 5 ? "Reanudar reproducción" : "Reproducir desde el principio",
                systemImage: "play.fill"
            )
        }

        if savedSec > 5 {
            Button {
                store.playSpecificTrack(item.track, resumeSec: 0)
            } label: {
                Label("Reproducir desde el principio", systemImage: "backward.end")
            }
        }

        Button {
            store.enqueueSingleTrack(item.track)
        } label: {
            Label("Añadir a la cola", systemImage: "text.append")
        }

        Button {
            store.trackForAddToPlaylistModal = item.track
        } label: {
            Label("Guardar en lista…", systemImage: "text.badge.plus")
        }

        Divider()

        Button(role: .destructive) {
            store.deleteHistoryItem(id: item.id)
        } label: {
            Label("Eliminar del historial", systemImage: "trash")
        }
    }
}
