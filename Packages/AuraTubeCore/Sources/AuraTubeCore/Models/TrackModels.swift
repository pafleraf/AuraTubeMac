import Foundation

public struct VgmMetadata: Codable, Sendable, Equatable, Hashable {
    public var gameTitle: String?
    public var systemName: String?
    public var chips: [String]
    public var releaseDate: String?
    public var vgmVersion: String?
    public var loopSamples: Int?
    public var fileName: String?
    public var notes: String?

    public init(
        gameTitle: String? = nil,
        systemName: String? = nil,
        chips: [String] = [],
        releaseDate: String? = nil,
        vgmVersion: String? = nil,
        loopSamples: Int? = nil,
        fileName: String? = nil,
        notes: String? = nil
    ) {
        self.gameTitle = gameTitle
        self.systemName = systemName
        self.chips = chips
        self.releaseDate = releaseDate
        self.vgmVersion = vgmVersion
        self.loopSamples = loopSamples
        self.fileName = fileName
        self.notes = notes
    }
}

public enum TrackSourceMode: String, Codable, Sendable, Equatable, Hashable {
    case direct
    case proxy
    case synth
}

public struct Track: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { videoId }

    public var videoId: String
    public var url: String
    public var title: String
    public var author: String
    public var channelId: String?
    public var durationSeconds: Double
    public var thumbnailUrl: String
    public var audioStreamUrl: String?
    public var sourceMode: TrackSourceMode?
    public var addedAt: Int64
    public var lastPosition: Double?
    public var publishedAt: Int64?
    public var isLocalVgm: Bool?
    public var vgmMetadata: VgmMetadata?

    public init(
        videoId: String,
        url: String,
        title: String,
        author: String,
        channelId: String? = nil,
        durationSeconds: Double,
        thumbnailUrl: String,
        audioStreamUrl: String? = nil,
        sourceMode: TrackSourceMode? = nil,
        addedAt: Int64,
        lastPosition: Double? = nil,
        publishedAt: Int64? = nil,
        isLocalVgm: Bool? = nil,
        vgmMetadata: VgmMetadata? = nil
    ) {
        self.videoId = videoId
        self.url = url
        self.title = title
        self.author = author
        self.channelId = channelId
        self.durationSeconds = durationSeconds
        self.thumbnailUrl = thumbnailUrl
        self.audioStreamUrl = audioStreamUrl
        self.sourceMode = sourceMode
        self.addedAt = addedAt
        self.lastPosition = lastPosition
        self.publishedAt = publishedAt
        self.isLocalVgm = isLocalVgm
        self.vgmMetadata = vgmMetadata
    }

    public var isLocalVgmTrack: Bool {
        isLocalVgm == true
    }

    private enum CodingKeys: String, CodingKey {
        case videoId, url, title, author, channelId, durationSeconds, thumbnailUrl
        case audioStreamUrl, sourceMode, addedAt, lastPosition, publishedAt, isLocalVgm, vgmMetadata
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.videoId = try c.decode(String.self, forKey: .videoId)
        self.url = try c.decode(String.self, forKey: .url)
        self.title = try c.decode(String.self, forKey: .title)
        self.author = try c.decode(String.self, forKey: .author)
        self.channelId = try c.decodeIfPresent(String.self, forKey: .channelId)
        self.durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 240
        self.thumbnailUrl = try c.decodeIfPresent(String.self, forKey: .thumbnailUrl) ?? ""
        self.audioStreamUrl = try c.decodeIfPresent(String.self, forKey: .audioStreamUrl)
        self.sourceMode = try c.decodeIfPresent(TrackSourceMode.self, forKey: .sourceMode)
        self.addedAt = Self.decodeTimestamp(from: c, forKey: .addedAt) ?? Int64(Date().timeIntervalSince1970 * 1000)
        self.lastPosition = try c.decodeIfPresent(Double.self, forKey: .lastPosition)
        self.publishedAt = Self.decodeTimestamp(from: c, forKey: .publishedAt)
        self.isLocalVgm = try c.decodeIfPresent(Bool.self, forKey: .isLocalVgm)
        self.vgmMetadata = try c.decodeIfPresent(VgmMetadata.self, forKey: .vgmMetadata)
    }

    static func decodeTimestamp<K: CodingKey>(
        from container: KeyedDecodingContainer<K>,
        forKey key: K
    ) -> Int64? {
        if let intVal = try? container.decodeIfPresent(Int64.self, forKey: key) {
            return intVal
        }
        if let doubleVal = try? container.decodeIfPresent(Double.self, forKey: key), doubleVal.isFinite {
            return Int64(doubleVal)
        }
        return nil
    }
}

/// Flat wire-compatible representation of TypeScript `ChannelEpisode extends Track`.
public struct ChannelEpisode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { videoId }

    public var videoId: String
    public var url: String
    public var title: String
    public var author: String
    public var channelId: String
    public var channelName: String
    public var durationSeconds: Double
    public var thumbnailUrl: String
    public var audioStreamUrl: String?
    public var sourceMode: TrackSourceMode?
    public var addedAt: Int64
    public var lastPosition: Double?
    public var publishedAt: Int64
    public var isLocalVgm: Bool?
    public var vgmMetadata: VgmMetadata?

    public init(
        videoId: String,
        url: String,
        title: String,
        author: String,
        channelId: String,
        channelName: String,
        durationSeconds: Double,
        thumbnailUrl: String,
        audioStreamUrl: String? = nil,
        sourceMode: TrackSourceMode? = nil,
        addedAt: Int64,
        lastPosition: Double? = nil,
        publishedAt: Int64,
        isLocalVgm: Bool? = nil,
        vgmMetadata: VgmMetadata? = nil
    ) {
        self.videoId = videoId
        self.url = url
        self.title = title
        self.author = author
        self.channelId = channelId
        self.channelName = channelName
        self.durationSeconds = durationSeconds
        self.thumbnailUrl = thumbnailUrl
        self.audioStreamUrl = audioStreamUrl
        self.sourceMode = sourceMode
        self.addedAt = addedAt
        self.lastPosition = lastPosition
        self.publishedAt = publishedAt
        self.isLocalVgm = isLocalVgm
        self.vgmMetadata = vgmMetadata
    }

    public var asTrack: Track {
        Track(
            videoId: videoId,
            url: url,
            title: title,
            author: author,
            channelId: channelId,
            durationSeconds: durationSeconds,
            thumbnailUrl: thumbnailUrl,
            audioStreamUrl: audioStreamUrl,
            sourceMode: sourceMode,
            addedAt: addedAt,
            lastPosition: lastPosition,
            publishedAt: publishedAt,
            isLocalVgm: isLocalVgm,
            vgmMetadata: vgmMetadata
        )
    }

    private enum CodingKeys: String, CodingKey {
        case videoId, url, title, author, channelId, channelName, durationSeconds, thumbnailUrl
        case audioStreamUrl, sourceMode, addedAt, lastPosition, publishedAt, isLocalVgm, vgmMetadata
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.videoId = try c.decode(String.self, forKey: .videoId)
        self.url = try c.decode(String.self, forKey: .url)
        self.title = try c.decode(String.self, forKey: .title)
        self.author = try c.decode(String.self, forKey: .author)
        self.channelId = try c.decode(String.self, forKey: .channelId)
        self.channelName = try c.decodeIfPresent(String.self, forKey: .channelName) ?? author
        self.durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 360
        self.thumbnailUrl = try c.decodeIfPresent(String.self, forKey: .thumbnailUrl) ?? ""
        self.audioStreamUrl = try c.decodeIfPresent(String.self, forKey: .audioStreamUrl)
        self.sourceMode = try c.decodeIfPresent(TrackSourceMode.self, forKey: .sourceMode)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        self.addedAt = Track.decodeTimestamp(from: c, forKey: .addedAt) ?? nowMs
        self.lastPosition = try c.decodeIfPresent(Double.self, forKey: .lastPosition)
        self.publishedAt = Track.decodeTimestamp(from: c, forKey: .publishedAt) ?? nowMs
        self.isLocalVgm = try c.decodeIfPresent(Bool.self, forKey: .isLocalVgm)
        self.vgmMetadata = try c.decodeIfPresent(VgmMetadata.self, forKey: .vgmMetadata)
    }
}

public struct SubscribedChannel: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { channelId }

    public var channelId: String
    public var name: String
    public var handle: String
    public var avatarUrl: String
    public var subscribedAt: Int64
    public var lastCheckedAt: Int64
    public var episodes: [ChannelEpisode]

    public init(
        channelId: String,
        name: String,
        handle: String,
        avatarUrl: String,
        subscribedAt: Int64,
        lastCheckedAt: Int64,
        episodes: [ChannelEpisode]
    ) {
        self.channelId = channelId
        self.name = name
        self.handle = handle
        self.avatarUrl = avatarUrl
        self.subscribedAt = subscribedAt
        self.lastCheckedAt = lastCheckedAt
        self.episodes = episodes
    }

    private enum CodingKeys: String, CodingKey {
        case channelId, name, handle, avatarUrl, subscribedAt, lastCheckedAt, episodes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        self.channelId = try c.decode(String.self, forKey: .channelId)
        self.name = try c.decode(String.self, forKey: .name)
        self.handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? "@\(name.replacingOccurrences(of: " ", with: ""))"
        self.avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl) ?? ""
        self.subscribedAt = Track.decodeTimestamp(from: c, forKey: .subscribedAt) ?? nowMs
        self.lastCheckedAt = Track.decodeTimestamp(from: c, forKey: .lastCheckedAt) ?? nowMs
        self.episodes = try c.decodeIfPresent([ChannelEpisode].self, forKey: .episodes) ?? []
    }
}

public struct Playlist: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var description: String
    public var createdAt: Int64
    public var tracks: [Track]

    public init(
        id: String,
        name: String,
        description: String,
        createdAt: Int64,
        tracks: [Track]
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.createdAt = createdAt
        self.tracks = tracks
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, createdAt, tracks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.createdAt = Track.decodeTimestamp(from: c, forKey: .createdAt) ?? nowMs
        self.tracks = try c.decodeIfPresent([Track].self, forKey: .tracks) ?? []
    }
}

public struct HistoryItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var track: Track
    public var playedAt: Int64
    public var lastPosition: Int

    public init(
        id: String,
        track: Track,
        playedAt: Int64,
        lastPosition: Int
    ) {
        self.id = id
        self.track = track
        self.playedAt = playedAt
        self.lastPosition = lastPosition
    }

    private enum CodingKeys: String, CodingKey {
        case id, track, playedAt, lastPosition
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        self.id = try c.decode(String.self, forKey: .id)
        self.track = try c.decode(Track.self, forKey: .track)
        self.playedAt = Track.decodeTimestamp(from: c, forKey: .playedAt) ?? nowMs
        if let intPos = try? c.decodeIfPresent(Int.self, forKey: .lastPosition) {
            self.lastPosition = intPos
        } else if let doublePos = try? c.decodeIfPresent(Double.self, forKey: .lastPosition), doublePos.isFinite {
            self.lastPosition = Int(floor(doublePos))
        } else {
            self.lastPosition = 0
        }
    }
}

public enum RepeatMode: String, Codable, Sendable, Equatable, CaseIterable {
    case off
    case all
    case one
}

public enum ActiveWorkspaceTab: String, Codable, Sendable, Equatable, CaseIterable {
    case library
    case channels
}

public enum DefaultSeedContent {
    public static func suggestedTracks(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> [Track] {
        [
            Track(
                videoId: "AodSJJ-ZvuI",
                url: "https://www.youtube.com/watch?v=AodSJJ-ZvuI",
                title: "Chillhop Sanctuary ❄️ [cozy beats / winter lofi mix]",
                author: "Chillhop Music",
                channelId: "UCOxqgCwgOqC2lMqC5PYz_Dg",
                durationSeconds: 3600,
                thumbnailUrl: "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg",
                addedAt: nowMs - 1_800_000
            ),
            Track(
                videoId: "34GOO-dOZNU",
                url: "https://www.youtube.com/watch?v=34GOO-dOZNU",
                title: "Forest Retreat 🌳 [lofi beats / chillhop x planet wild]",
                author: "Chillhop Music",
                channelId: "UCOxqgCwgOqC2lMqC5PYz_Dg",
                durationSeconds: 3600,
                thumbnailUrl: "https://i.ytimg.com/vi/34GOO-dOZNU/hqdefault.jpg",
                addedAt: nowMs - 3_600_000
            ),
            Track(
                videoId: "q0fBw_zgcCk",
                url: "https://www.youtube.com/watch?v=q0fBw_zgcCk",
                title: "Days are getting shorter, jackets are getting thicker, and Essentials Winter 2026 drops December 1❄️",
                author: "Chillhop Music",
                channelId: "UCOxqgCwgOqC2lMqC5PYz_Dg",
                durationSeconds: 60,
                thumbnailUrl: "https://i.ytimg.com/vi/q0fBw_zgcCk/hqdefault.jpg",
                addedAt: nowMs - 7_200_000
            ),
            Track(
                videoId: "jfKfPfyJRdk",
                url: "https://www.youtube.com/watch?v=jfKfPfyJRdk",
                title: "lofi hip hop radio — beats to relax/study to",
                author: "Lofi Girl",
                channelId: "UCSJ4gkVC6NrvII8umztf0Ow",
                durationSeconds: 360,
                thumbnailUrl: "https://i.ytimg.com/vi/jfKfPfyJRdk/hqdefault.jpg",
                addedAt: nowMs - 10_800_000
            )
        ]
    }

    public static func defaultPlaylists(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> [Playlist] {
        let tracks = suggestedTracks(nowMs: nowMs)
        return [
            Playlist(
                id: "pl-default-focus",
                name: "Sesiones Deep Focus",
                description: "Audio continuo para concentración con pantalla apagada",
                createdAt: nowMs - 86_400_000,
                tracks: Array(tracks.prefix(2))
            )
        ]
    }

    public static func subscribedChannels(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> [SubscribedChannel] {
        [
            SubscribedChannel(
                channelId: "UCOxqgCwgOqC2lMqC5PYz_Dg",
                name: "Chillhop Music",
                handle: "@ChillhopMusic",
                avatarUrl: "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg",
                subscribedAt: nowMs - 86_400_000 * 5,
                lastCheckedAt: nowMs - 3_600_000 * 4,
                episodes: [
                    ChannelEpisode(
                        videoId: "AodSJJ-ZvuI",
                        url: "https://www.youtube.com/watch?v=AodSJJ-ZvuI",
                        title: "Chillhop Sanctuary ❄️ [cozy beats / winter lofi mix]",
                        author: "Chillhop Music",
                        channelId: "UCOxqgCwgOqC2lMqC5PYz_Dg",
                        channelName: "Chillhop Music",
                        durationSeconds: 3600,
                        thumbnailUrl: "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg",
                        addedAt: nowMs - 1_800_000,
                        publishedAt: nowMs - 1_800_000
                    ),
                    ChannelEpisode(
                        videoId: "q0fBw_zgcCk",
                        url: "https://www.youtube.com/watch?v=q0fBw_zgcCk",
                        title: "Days are getting shorter, jackets are getting thicker, and Essentials Winter 2026 drops December 1❄️",
                        author: "Chillhop Music",
                        channelId: "UCOxqgCwgOqC2lMqC5PYz_Dg",
                        channelName: "Chillhop Music",
                        durationSeconds: 60,
                        thumbnailUrl: "https://i.ytimg.com/vi/q0fBw_zgcCk/hqdefault.jpg",
                        addedAt: nowMs - 3_200_000,
                        publishedAt: nowMs - 3_200_000
                    ),
                    ChannelEpisode(
                        videoId: "34GOO-dOZNU",
                        url: "https://www.youtube.com/watch?v=34GOO-dOZNU",
                        title: "Forest Retreat 🌳 [lofi beats / chillhop x planet wild]",
                        author: "Chillhop Music",
                        channelId: "UCOxqgCwgOqC2lMqC5PYz_Dg",
                        channelName: "Chillhop Music",
                        durationSeconds: 3600,
                        thumbnailUrl: "https://i.ytimg.com/vi/34GOO-dOZNU/hqdefault.jpg",
                        addedAt: nowMs - 86_400_000 * 2,
                        publishedAt: nowMs - 86_400_000 * 2
                    )
                ]
            ),
            SubscribedChannel(
                channelId: "UCSJ4gkVC6NrvII8umztf0Ow",
                name: "Lofi Girl",
                handle: "@LofiGirl",
                avatarUrl: "https://i.ytimg.com/vi/jfKfPfyJRdk/hqdefault.jpg",
                subscribedAt: nowMs - 86_400_000 * 3,
                lastCheckedAt: nowMs - 3_600_000 * 5,
                episodes: [
                    ChannelEpisode(
                        videoId: "jfKfPfyJRdk",
                        url: "https://www.youtube.com/watch?v=jfKfPfyJRdk",
                        title: "lofi hip hop radio — beats to relax/study to",
                        author: "Lofi Girl",
                        channelId: "UCSJ4gkVC6NrvII8umztf0Ow",
                        channelName: "Lofi Girl",
                        durationSeconds: 360,
                        thumbnailUrl: "https://i.ytimg.com/vi/jfKfPfyJRdk/hqdefault.jpg",
                        addedAt: nowMs - 5_400_000,
                        publishedAt: nowMs - 5_400_000
                    ),
                    ChannelEpisode(
                        videoId: "4xDzrJKXOOY",
                        url: "https://www.youtube.com/watch?v=4xDzrJKXOOY",
                        title: "synthwave radio — chill & retro beats to code/game to",
                        author: "Lofi Girl",
                        channelId: "UCSJ4gkVC6NrvII8umztf0Ow",
                        channelName: "Lofi Girl",
                        durationSeconds: 390,
                        thumbnailUrl: "https://i.ytimg.com/vi/4xDzrJKXOOY/hqdefault.jpg",
                        addedAt: nowMs - 86_400_000 * 2,
                        publishedAt: nowMs - 86_400_000 * 2
                    )
                ]
            )
        ]
    }
}

public enum TimeFormatting {
    public static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(floor(seconds))
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    public static func formatRelativeTime(timestampMs: Int64, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> String {
        let diffSec = max(0, Int((nowMs - timestampMs) / 1000))
        if diffSec < 60 { return "Hace unos segundos" }
        let diffMin = diffSec / 60
        if diffMin < 60 { return "Hace \(diffMin) min" }
        let diffHr = diffMin / 60
        if diffHr < 24 { return "Hace \(diffHr) h" }
        let diffDays = diffHr / 24
        return "Hace \(diffDays) d"
    }

    public static func localDateKey(for date: Date = Date(), calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }
}
