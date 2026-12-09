import SwiftUI
import AuraTubeCore

/// Channel Subscriptions & Episodes panel inside the Right Column Workspace.
struct ChannelsPanelView: View {
    let store: AppStore

    @State private var channelQuery: String = ""

    var body: some View {
        VStack(spacing: 0) {
            // Subscribe input + Refresh bar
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

                    Button {
                        Task { await store.refreshAllChannelFeeds() }
                    } label: {
                        if store.isRefreshingFeed {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isRefreshingFeed || store.state.subscriptions.isEmpty)
                    .help("Actualizar feeds RSS de todos los canales")
                }

                // Channel filter pills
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
            .padding(14)

            Divider()

            // Episodes List
            if store.displayedChannelEpisodes.isEmpty {
                ContentUnavailableView(
                    "Sin episodios disponibles",
                    systemImage: "dot.radiowaves.left.and.right",
                    description: Text("Suscríbete a un canal de YouTube arriba o actualiza los feeds.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(store.displayedChannelEpisodes) { episode in
                            episodeRow(episode)
                        }
                    }
                    .padding(14)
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
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule().fill(selected ? Color.black.opacity(0.2) : Color.accentColor)
                        )
                        .foregroundStyle(selected ? Color.black : Color.black)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.07))
            )
            .foregroundStyle(selected ? Color.black : Color.primary)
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

        return HStack(spacing: 12) {
            TrackArtworkView(track: episode.asTrack, size: 46, cornerRadius: 9)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if isNew {
                        Text("NUEVO")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.accentColor))
                            .foregroundStyle(.black)
                    }
                    Text(episode.title)
                        .font(.subheadline.weight(isCurrent ? .semibold : .medium))
                        .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(episode.channelName).lineLimit(1)
                    Text("·")
                    Text(TimeFormatting.formatRelativeTime(timestampMs: episode.publishedAt))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                Button {
                    store.enqueueSingleTrack(episode.asTrack, duplicateMsg: "El episodio ya está en la cola")
                } label: {
                    Image(systemName: "text.append")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Añadir a la cola")

                Button {
                    store.trackForAddToPlaylistModal = episode.asTrack
                } label: {
                    Image(systemName: "text.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Guardar en lista")

                Button {
                    store.deleteChannelEpisode(channelId: episode.channelId, videoId: episode.videoId)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Quitar del feed")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isCurrent ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.playSpecificTrack(episode.asTrack, resumeSec: 0)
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
