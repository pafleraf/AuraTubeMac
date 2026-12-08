import Foundation
import Testing
@testable import AuraTubeCore

private func makeLibraryTrack(
    _ id: String,
    title: String? = nil,
    author: String? = nil
) -> Track {
    Track(
        videoId: id,
        url: "https://www.youtube.com/watch?v=\(id)",
        title: title ?? "Track \(id)",
        author: author ?? "Channel \(id)",
        durationSeconds: 180,
        thumbnailUrl: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg",
        addedAt: 1000
    )
}

@Suite("LibraryDomain Tests")
struct LibraryDomainTests {
    @Test("Reorders queue tracks while keeping currentIndex aligned to active track")
    func reorderQueue() {
        let q = [makeLibraryTrack("a"), makeLibraryTrack("b"), makeLibraryTrack("c"), makeLibraryTrack("d")]

        let movedActive = LibraryDomain.reorderQueue(q, currentIndex: 1, fromIndex: 1, toIndex: 3)
        #expect(movedActive.queue.map(\.videoId) == ["a", "c", "d", "b"])
        #expect(movedActive.currentIndex == 3)

        let movedBeforeToAfter = LibraryDomain.reorderQueue(q, currentIndex: 1, fromIndex: 0, toIndex: 2)
        #expect(movedBeforeToAfter.queue.map(\.videoId) == ["b", "c", "a", "d"])
        #expect(movedBeforeToAfter.currentIndex == 0)

        let movedAfterToBefore = LibraryDomain.reorderQueue(q, currentIndex: 1, fromIndex: 3, toIndex: 0)
        #expect(movedAfterToBefore.queue.map(\.videoId) == ["d", "a", "b", "c"])
        #expect(movedAfterToBefore.currentIndex == 2)
    }

    @Test("Prevents removing last track and adjusts currentIndex on removal")
    func removeFromQueue() {
        let single = [makeLibraryTrack("only")]
        let denied = LibraryDomain.removeTrackFromQueue(single, currentIndex: 0, at: 0)
        #expect(denied.queue.count == 1)
        #expect(denied.removedCurrent == false)
        #expect(denied.error?.contains("al menos una pista") == true)

        let q = [makeLibraryTrack("a"), makeLibraryTrack("b"), makeLibraryTrack("c")]
        let remBefore = LibraryDomain.removeTrackFromQueue(q, currentIndex: 2, at: 0)
        #expect(remBefore.queue.map(\.videoId) == ["b", "c"])
        #expect(remBefore.currentIndex == 1)
        #expect(remBefore.removedCurrent == false)

        let remCurrent = LibraryDomain.removeTrackFromQueue(q, currentIndex: 2, at: 2)
        #expect(remCurrent.queue.map(\.videoId) == ["a", "b"])
        #expect(remCurrent.currentIndex == 1)
        #expect(remCurrent.removedCurrent == true)
    }

    @Test("Prepends, appends with deduplication, and filters queue accent-insensitively")
    func prependAppendAndFilterQueue() {
        let initial = [makeLibraryTrack("a"), makeLibraryTrack("b")]
        let prepended = LibraryDomain.prependTracksToQueue(
            initial,
            incoming: [makeLibraryTrack("b", title: "Updated B"), makeLibraryTrack("c")]
        )
        #expect(prepended.map(\.videoId) == ["b", "c", "a"])
        #expect(prepended[0].title == "Updated B")

        let appended = LibraryDomain.appendTracksToQueue(
            initial,
            incoming: [makeLibraryTrack("a", title: "Refreshed A"), makeLibraryTrack("d")],
            replaceExisting: true
        )
        #expect(appended.queue.map(\.videoId) == ["a", "b", "d"])
        #expect(appended.queue[0].title == "Refreshed A")
        #expect(appended.addedTracks.map(\.videoId) == ["d"])

        let accentedQueue = [
            makeLibraryTrack("1", title: "Música Clásica Nocturna", author: "Estudio Ámbar"),
            makeLibraryTrack("2", title: "Synthwave Drive", author: "Retro FM")
        ]
        #expect(LibraryDomain.filterQueueTracks(accentedQueue, query: "musica clasica").map(\.realIdx) == [0])
        #expect(LibraryDomain.filterQueueTracks(accentedQueue, query: "ambar").map(\.realIdx) == [0])
        #expect(LibraryDomain.filterQueueTracks(accentedQueue, query: "").map(\.realIdx) == [0, 1])
    }

    @Test("Creates playlists, prevents duplicates, and reorders tracks")
    func playlistsOperations() {
        let t1 = makeLibraryTrack("1")
        let t2 = makeLibraryTrack("2")
        let createdRes = LibraryDomain.createPlaylistEntry(in: [], name: "Focus", description: "Desc", tracks: [t1], nowMs: 5000)
        #expect(createdRes.created.id == "pl-5000")

        let dup = LibraryDomain.addTrackToPlaylistEntry(in: createdRes.playlists, playlistId: createdRes.created.id, track: t1)
        #expect(dup.alreadyExists == true)
        #expect(dup.playlists[0].tracks.count == 1)

        let added = LibraryDomain.addTrackToPlaylistEntry(in: createdRes.playlists, playlistId: createdRes.created.id, track: t2)
        #expect(added.alreadyExists == false)
        #expect(added.playlists[0].tracks.map(\.videoId) == ["1", "2"])

        let reordered = LibraryDomain.reorderPlaylistTracks(in: added.playlists, playlistId: createdRes.created.id, fromIndex: 1, toIndex: 0)
        #expect(reordered[0].tracks.map(\.videoId) == ["2", "1"])
    }

    @Test("Records history with deduplication, 60-item cap, filtering, and reordering")
    func historyOperations() {
        var history: [HistoryItem] = []
        for i in 0..<65 {
            history = LibraryDomain.recordTrackInHistory(
                history,
                track: makeLibraryTrack("v\(i)"),
                positionSec: Double(i * 10),
                nowMs: Int64(1000 + i)
            )
        }
        #expect(history.count == 60)
        #expect(history[0].track.videoId == "v64")

        history = LibraryDomain.recordTrackInHistory(
            history,
            track: makeLibraryTrack("v10"),
            positionSec: 99.8,
            nowMs: 9999
        )
        #expect(history.count == 60)
        #expect(history[0].track.videoId == "v10")
        #expect(history[0].lastPosition == 99)

        let filtered = LibraryDomain.filterHistoryItems(history, query: "Track v10")
        #expect(filtered.count == 1)

        let firstId = history[0].id
        let secondId = history[1].id
        let swapped = LibraryDomain.reorderHistoryItems(history, sourceId: firstId, targetId: secondId)
        #expect(swapped[0].id == secondId)
        #expect(swapped[1].id == firstId)
    }

    @Test("Counts unseen episodes, sorts unseen first, and marks episodes seen")
    func channelEpisodeVisibility() {
        let epOld = ChannelEpisode(
            videoId: "ep1",
            url: "https://www.youtube.com/watch?v=ep1",
            title: "Track ep1",
            author: "Canal Uno",
            channelId: "ch1",
            channelName: "Canal Uno",
            durationSeconds: 180,
            thumbnailUrl: "",
            addedAt: 1000,
            publishedAt: 1000
        )
        let epNew = ChannelEpisode(
            videoId: "ep2",
            url: "https://www.youtube.com/watch?v=ep2",
            title: "Track ep2",
            author: "Canal Uno",
            channelId: "ch1",
            channelName: "Canal Uno",
            durationSeconds: 180,
            thumbnailUrl: "",
            addedAt: 1000,
            publishedAt: 5000
        )
        let ch1 = SubscribedChannel(
            channelId: "ch1",
            name: "Canal Uno",
            handle: "@canaluno",
            avatarUrl: "",
            subscribedAt: 500,
            lastCheckedAt: 5000,
            episodes: [epOld, epNew]
        )

        let seen = ["ep1": true]
        #expect(LibraryDomain.isEpisodeUnseen(epOld, seenEpisodes: seen, lastConnectionAt: 3000) == false)
        #expect(LibraryDomain.isEpisodeUnseen(epNew, seenEpisodes: seen, lastConnectionAt: 3000) == true)

        let counts = LibraryDomain.countNewEpisodes(subscriptions: [ch1], seenEpisodes: seen, lastConnectionAt: 3000)
        #expect(counts.total == 1)
        #expect(counts.counts["ch1"] == 1)

        let feed = LibraryDomain.getDisplayedChannelEpisodes(
            subscriptions: [ch1],
            selectedChannelFilter: "all",
            channelEpisodeOrder: [],
            seenEpisodes: seen,
            lastConnectionAt: 3000
        )
        #expect(feed.map(\.videoId) == ["ep2", "ep1"])

        let updatedSeen = LibraryDomain.markChannelEpisodesSeen(
            subscriptions: [ch1],
            seenEpisodes: seen,
            selectedChannelFilter: "ch1"
        )
        #expect(LibraryDomain.countNewEpisodes(subscriptions: [ch1], seenEpisodes: updatedSeen, lastConnectionAt: 3000).total == 0)
    }

    @Test("Prunes daily listening record to the most recent 90 valid days")
    func prunesDailyListening() {
        var rawRecord: [String: Int] = ["invalid-key": 500, "2026-01-05": -10]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let baseDate = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!

        for i in 0..<120 {
            let date = calendar.date(byAdding: .day, value: i, to: baseDate)!
            let key = TimeFormatting.localDateKey(for: date, calendar: calendar)
            rawRecord[key] = (i + 1) * 60
        }

        let pruned = LibraryDomain.pruneDailyListeningRecord(rawRecord, maxDays: 90)
        let keys = pruned.keys.sorted()
        #expect(keys.count == 90)
        #expect(pruned["2026-01-01"] == nil)
        #expect(pruned["invalid-key"] == nil)
        #expect(pruned[keys.last!] == 120 * 60)
    }
}
