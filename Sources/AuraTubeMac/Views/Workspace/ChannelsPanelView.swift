import SwiftUI
import AuraTubeCore

/// Native macOS HIG Channels & Episodes view:
/// Channel filter strip, native `List` with keyboard selection, toolbar `.searchable` filtering,
/// progressive hover actions, native unseen indicator dot, and rich `.contextMenu`.
struct ChannelsPanelView: View {
    let store: AppStore
    let searchQuery: String

    @State private var channelQuery: String = ""
    @State private var selectedEpisodeId: String?
    @State private var hoveredEpisodeId: String?

    private var filteredEpisodes: [ChannelEpisode] {
        let base = store.displayedChannelEpisodes
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }
        let needle = trimmed.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return base.filter { ep in
            ep.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle) ||
            ep.channelName.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Subscribe input + Channel Filter Bar
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Suscribirse por nombre, @handle o URL del canal…", text: $channelQuery)
                        .textFieldStyle(.roundedBorder)
                        .disabled(store.isSubscribingChannel)
                        .onSubmit(submitSubscription)

                    Button(action: submitSubscription) {
                        HStack(spacing: 5) {
                            if store.isSubscribingChannel {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "plus")
                            }
                            Text("Seguir")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isSubscribingChannel || channelQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        channelFilterPill(
                            id: "all",
                            title: "Todos",
                            unseenCount: store.newCountByChannel.total,
                            canUnsubscribe: false
                        )

                        ForEach(store.state.subscriptions) { ch in
                            channelFilterPill(
                                id: ch.channelId,
                                title: ch.name,
                                unseenCount: store.newCountByChannel.counts[ch.channelId] ?? 0,
                                canUnsubscribe: true
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            Divider()

            // Native macOS Episodes List
            if store.displayedChannelEpisodes.isEmpty {
                ContentUnavailableView(
                    "Sin episodios disponibles",
                    systemImage: "dot.radiowaves.left.and.right",
                    description: Text("Suscríbete a un canal de YouTube arriba o pulsa Actualizar en la barra superior.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredEpisodes.isEmpty {
                ContentUnavailableView.search(text: searchQuery)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedEpisodeId) {
                    ForEach(filteredEpisodes) { episode in
                        episodeRow(episode)
                            .tag(episode.id)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .onKeyPress(.return) {
                    if let selectedEpisodeId,
                       let ep = filteredEpisodes.first(where: { $0.id == selectedEpisodeId }) {
                        store.playSpecificTrack(ep.asTrack, resumeSec: 0)
                        return .handled
                    }
                    return .ignored
                }
            }
        }
    }

    private func channelFilterPill(
        id: String,
        title: String,
        unseenCount: Int,
        canUnsubscribe: Bool
    ) -> some View {
        let selected = store.selectedChannelFilter == id

        return Button {
            store.selectedChannelFilter = id
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption.weight(selected ? .semibold : .medium))
                    .lineLimit(1)
                if unseenCount > 0 {
                    Text("\(unseenCount)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule().fill(selected ? Color.white.opacity(0.24) : Color.accentColor.opacity(0.18))
                        )
                        .foregroundStyle(selected ? Color.white : Color.accentColor)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.07))
            )
            .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if canUnsubscribe {
                Button("Dejar de seguir a \(title)", role: .destructive) {
                    store.unsubscribeChannel(channelId: id, name: title)
                }
            }
        }
    }

    private func episodeRow(_ episode: ChannelEpisode) -> some View {
        let isNew = store.isEpisodeNew(episode)
        let isCurrent = store.currentTrack?.videoId == episode.videoId
        let isHovered = hoveredEpisodeId == episode.id

        return HStack(spacing: 12) {
            // Native macOS unseen indicator dot
            Circle()
                .fill(isNew ? Color.accentColor : Color.clear)
                .frame(width: 7, height: 7)
                .help(isNew ? "Episodio nuevo" : "")

            TrackArtworkView(track: episode.asTrack, size: 42, cornerRadius: 8)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.black.opacity(0.42))
                        Image(systemName: store.playback.isPlaying ? "waveform" : "pause.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(episode.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(episode.channelName).lineLimit(1)
                    Text("·")
                    Text(TimeFormatting.formatRelativeTime(timestampMs: episode.publishedAt))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            // Stable layout (opacity-only hover) prevents vertical/horizontal row jitter
            HStack(spacing: 6) {
                Button {
                    store.enqueueSingleTrack(episode.asTrack, duplicateMsg: "El episodio ya está en la cola")
                } label: {
                    Label("Cola", systemImage: "text.append")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Añadir episodio a la cola")

                Button {
                    store.trackForAddToPlaylistModal = episode.asTrack
                } label: {
                    Label("Lista", systemImage: "text.badge.plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Guardar episodio en una lista")

                Menu {
                    episodeMenuItems(episode)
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
        .frame(minHeight: 46)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredEpisodeId = hovering ? episode.id : (hoveredEpisodeId == episode.id ? nil : hoveredEpisodeId)
        }
        .onTapGesture(count: 2) {
            store.playSpecificTrack(episode.asTrack, resumeSec: 0)
        }
        .onTapGesture(count: 1) {
            selectedEpisodeId = episode.id
            store.playSpecificTrack(episode.asTrack, resumeSec: 0)
        }
        .contextMenu {
            episodeMenuItems(episode)
        }
    }

    @ViewBuilder
    private func episodeMenuItems(_ episode: ChannelEpisode) -> some View {
        Button {
            store.playSpecificTrack(episode.asTrack, resumeSec: 0)
        } label: {
            Label("Reproducir ahora", systemImage: "play.fill")
        }

        Button {
            store.enqueueSingleTrack(episode.asTrack, duplicateMsg: "El episodio ya está en la cola")
        } label: {
            Label("Añadir a la cola", systemImage: "text.append")
        }

        Button {
            store.trackForAddToPlaylistModal = episode.asTrack
        } label: {
            Label("Guardar en lista…", systemImage: "text.badge.plus")
        }

        Divider()

        Button(role: .destructive) {
            store.deleteChannelEpisode(channelId: episode.channelId, videoId: episode.videoId)
        } label: {
            Label("Quitar del feed", systemImage: "trash")
        }
    }

    private func submitSubscription() {
        let query = channelQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        Task {
            do {
                _ = try await store.subscribeToChannel(query: query)
                channelQuery = ""
            } catch {
                store.notify(error.localizedDescription, isError: true)
            }
        }
    }
}
