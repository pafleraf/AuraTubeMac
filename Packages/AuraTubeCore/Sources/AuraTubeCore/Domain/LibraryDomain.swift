import Foundation

public struct QueueReorderResult: Sendable, Equatable {
    public let queue: [Track]
    public let currentIndex: Int
}

public struct QueueRemovalResult: Sendable, Equatable {
    public let queue: [Track]
    public let currentIndex: Int
    public let removedCurrent: Bool
    public let error: String?
}

public struct QueueAppendResult: Sendable, Equatable {
    public let queue: [Track]
    public let addedTracks: [Track]
}

public struct FilteredQueueTrack: Sendable, Equatable, Identifiable {
    public var id: String { "\(realIdx)-\(track.videoId)" }
    public let track: Track
    public let realIdx: Int
}

public struct PlaylistCreationResult: Sendable, Equatable {
    public let playlists: [Playlist]
    public let created: Playlist
}

public struct PlaylistAddTrackResult: Sendable, Equatable {
    public let playlists: [Playlist]
    public let alreadyExists: Bool
    public let playlistName: String
}

public struct UnseenEpisodeCounts: Sendable, Equatable {
    public let counts: [String: Int]
    public let total: Int
}

public enum LibraryDomain {
    public static let historyCap = 60
    public static let maxDailyListeningDays = 90

    static func normalizeSearchText(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    // MARK: - Queue Operations

    public static func reorderQueue(
        _ queue: [Track],
        currentIndex: Int,
        fromIndex: Int,
        toIndex: Int
    ) -> QueueReorderResult {
        guard fromIndex != toIndex,
              fromIndex >= 0,
              toIndex >= 0,
              fromIndex < queue.count,
              toIndex < queue.count else {
            return QueueReorderResult(queue: queue, currentIndex: currentIndex)
        }

        var nextQueue = queue
        let moved = nextQueue.remove(at: fromIndex)
        nextQueue.insert(moved, at: toIndex)

        var nextIndex = currentIndex
        if currentIndex == fromIndex {
            nextIndex = toIndex
        } else if fromIndex < currentIndex && toIndex >= currentIndex {
            nextIndex = currentIndex - 1
        } else if fromIndex > currentIndex && toIndex <= currentIndex {
            nextIndex = currentIndex + 1
        }

        return QueueReorderResult(queue: nextQueue, currentIndex: nextIndex)
    }

    public static func removeTrackFromQueue(
        _ queue: [Track],
        currentIndex: Int,
        at index: Int
    ) -> QueueRemovalResult {
        if queue.count <= 1 {
            return QueueRemovalResult(
                queue: queue,
                currentIndex: currentIndex,
                removedCurrent: false,
                error: "La cola debe mantener al menos una pista activa"
            )
        }
        guard index >= 0 && index < queue.count else {
            return QueueRemovalResult(
                queue: queue,
                currentIndex: currentIndex,
                removedCurrent: false,
                error: nil
            )
        }

        var nextQueue = queue
        nextQueue.remove(at: index)

        if index < currentIndex {
            return QueueRemovalResult(
                queue: nextQueue,
                currentIndex: max(0, currentIndex - 1),
                removedCurrent: false,
                error: nil
            )
        }
        if index == currentIndex {
            return QueueRemovalResult(
                queue: nextQueue,
                currentIndex: min(index, nextQueue.count - 1),
                removedCurrent: true,
                error: nil
            )
        }
        return QueueRemovalResult(
            queue: nextQueue,
            currentIndex: currentIndex,
            removedCurrent: false,
            error: nil
        )
    }

    public static func prependTracksToQueue(_ queue: [Track], incoming: [Track]) -> [Track] {
        let incomingIds = Set(incoming.map(\.videoId))
        return incoming + queue.filter { !incomingIds.contains($0.videoId) }
    }

    public static func appendTracksToQueue(
        _ queue: [Track],
        incoming: [Track],
        replaceExisting: Bool = false
    ) -> QueueAppendResult {
        var next = queue
        var addedTracks: [Track] = []
        for track in incoming {
            if let existingIdx = next.firstIndex(where: { $0.videoId == track.videoId }) {
                if replaceExisting {
                    next[existingIdx] = track
                }
            } else {
                next.append(track)
                addedTracks.append(track)
            }
        }
        return QueueAppendResult(queue: next, addedTracks: addedTracks)
    }

    public static func filterQueueTracks(_ queue: [Track], query: String) -> [FilteredQueueTrack] {
        let normQuery = normalizeSearchText(query)
        return queue.enumerated().compactMap { idx, track in
            if normQuery.isEmpty {
                return FilteredQueueTrack(track: track, realIdx: idx)
            }
            if normalizeSearchText(track.title).contains(normQuery) ||
                normalizeSearchText(track.author).contains(normQuery) {
                return FilteredQueueTrack(track: track, realIdx: idx)
            }
            return nil
        }
    }

    // MARK: - Playlists Operations

    public static func createPlaylistEntry(
        in playlists: [Playlist],
        name: String,
        description: String,
        tracks: [Track] = [],
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> PlaylistCreationResult {
        let created = Playlist(
            id: "pl-\(nowMs)",
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description,
            createdAt: nowMs,
            tracks: tracks
        )
        return PlaylistCreationResult(playlists: [created] + playlists, created: created)
    }

    public static func addTrackToPlaylistEntry(
        in playlists: [Playlist],
        playlistId: String,
        track: Track
    ) -> PlaylistAddTrackResult {
        var alreadyExists = false
        var playlistName = ""
        let next = playlists.map { pl -> Playlist in
            guard pl.id == playlistId else { return pl }
            playlistName = pl.name
            if pl.tracks.contains(where: { $0.videoId == track.videoId }) {
                alreadyExists = true
                return pl
            }
            var updated = pl
            updated.tracks.append(track)
            return updated
        }
        return PlaylistAddTrackResult(
            playlists: next,
            alreadyExists: alreadyExists,
            playlistName: playlistName
        )
    }

    public static func reorderPlaylistTracks(
        in playlists: [Playlist],
        playlistId: String,
        fromIndex: Int,
        toIndex: Int
    ) -> [Playlist] {
        playlists.map { pl in
            guard pl.id == playlistId,
                  fromIndex >= 0,
                  toIndex >= 0,
                  fromIndex < pl.tracks.count,
                  toIndex < pl.tracks.count,
                  fromIndex != toIndex else {
                return pl
            }
            var updated = pl
            let moved = updated.tracks.remove(at: fromIndex)
            updated.tracks.insert(moved, at: toIndex)
            return updated
        }
    }

    // MARK: - Listening History & Daily Stats

    public static func recordTrackInHistory(
        _ history: [HistoryItem],
        track: Track,
        positionSec: Double = 0,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> [HistoryItem] {
        let filtered = history.filter { $0.track.videoId != track.videoId }
        let entry = HistoryItem(
            id: "hist-\(track.videoId)-\(nowMs)",
            track: track,
            playedAt: nowMs,
            lastPosition: Int(floor(max(0, positionSec)))
        )
        return Array(([entry] + filtered).prefix(historyCap))
    }

    public static func reorderHistoryItems(
        _ history: [HistoryItem],
        sourceId: String,
        targetId: String
    ) -> [HistoryItem] {
        guard let realFrom = history.firstIndex(where: { $0.id == sourceId }),
              let realTo = history.firstIndex(where: { $0.id == targetId }),
              realFrom != realTo else {
            return history
        }
        var next = history
        let moved = next.remove(at: realFrom)
        next.insert(moved, at: realTo)
        return next
    }

    public static func filterHistoryItems(_ history: [HistoryItem], query: String) -> [HistoryItem] {
        let q = normalizeSearchText(query)
        guard !q.isEmpty else { return history }
        return history.filter {
            normalizeSearchText($0.track.title).contains(q) ||
            normalizeSearchText($0.track.author).contains(q)
        }
    }

    public static func pruneDailyListeningRecord(
        _ record: [String: Int],
        maxDays: Int = maxDailyListeningDays
    ) -> [String: Int] {
        let dateKeyPattern = #"^\d{4}-\d{2}-\d{2}$"#
        let valid = record.filter { key, val in
            val >= 0 && key.range(of: dateKeyPattern, options: .regularExpression) != nil
        }
        guard valid.count > maxDays else { return valid }
        let sortedKeys = valid.keys.sorted()
        let keptKeys = sortedKeys.suffix(maxDays)
        var pruned: [String: Int] = [:]
        pruned.reserveCapacity(keptKeys.count)
        for key in keptKeys {
            pruned[key] = valid[key]
        }
        return pruned
    }

    // MARK: - Channel Subscriptions & Episodes

    public static func isEpisodeUnseen(
        _ episode: ChannelEpisode,
        seenEpisodes: [String: Bool],
        lastConnectionAt: Int64
    ) -> Bool {
        if seenEpisodes[episode.videoId] == true {
            return false
        }
        return episode.publishedAt >= lastConnectionAt || seenEpisodes[episode.videoId] != true
    }

    public static func countNewEpisodes(
        subscriptions: [SubscribedChannel],
        seenEpisodes: [String: Bool],
        lastConnectionAt: Int64
    ) -> UnseenEpisodeCounts {
        var counts: [String: Int] = [:]
        var total = 0
        for ch in subscriptions {
            let count = ch.episodes.filter {
                isEpisodeUnseen($0, seenEpisodes: seenEpisodes, lastConnectionAt: lastConnectionAt)
            }.count
            counts[ch.channelId] = count
            total += count
        }
        return UnseenEpisodeCounts(counts: counts, total: total)
    }

    public static func getDisplayedChannelEpisodes(
        subscriptions: [SubscribedChannel],
        selectedChannelFilter: String,
        channelEpisodeOrder: [String],
        seenEpisodes: [String: Bool],
        lastConnectionAt: Int64
    ) -> [ChannelEpisode] {
        var all: [ChannelEpisode] = []
        for ch in subscriptions {
            if selectedChannelFilter != "all" && ch.channelId != selectedChannelFilter {
                continue
            }
            all.append(contentsOf: ch.episodes)
        }

        var orderMap: [String: Int] = [:]
        for (idx, vid) in channelEpisodeOrder.enumerated() {
            orderMap[vid] = idx
        }

        return all.sorted { a, b in
            let aOrder = orderMap[a.videoId]
            let bOrder = orderMap[b.videoId]
            if let aO = aOrder, let bO = bOrder { return aO < bO }
            if aOrder != nil { return true }
            if bOrder != nil { return false }

            let aNew = isEpisodeUnseen(a, seenEpisodes: seenEpisodes, lastConnectionAt: lastConnectionAt)
            let bNew = isEpisodeUnseen(b, seenEpisodes: seenEpisodes, lastConnectionAt: lastConnectionAt)
            if aNew != bNew { return aNew && !bNew }

            return a.publishedAt > b.publishedAt
        }
    }

    public static func markChannelEpisodesSeen(
        subscriptions: [SubscribedChannel],
        seenEpisodes: [String: Bool],
        selectedChannelFilter: String
    ) -> [String: Bool] {
        var updated = seenEpisodes
        for ch in subscriptions {
            if selectedChannelFilter != "all" && ch.channelId != selectedChannelFilter {
                continue
            }
            for ep in ch.episodes {
                updated[ep.videoId] = true
            }
        }
        return updated
    }
}
