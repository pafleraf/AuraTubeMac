import Foundation

/// High-level hardware system / directory category on Zophar's Domain Music (`https://www.zophar.net/music`).
public struct ZopharSystem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { slug }

    public let slug: String
    public let name: String
    public let group: String
    public let isVgmNative: Bool
    public let pageURL: URL

    public init(
        slug: String,
        name: String,
        group: String,
        isVgmNative: Bool,
        pageURL: URL
    ) {
        self.slug = slug
        self.name = name
        self.group = group
        self.isVgmNative = isVgmNative
        self.pageURL = pageURL
    }

    /// Canonical set of Zophar system slugs whose original gamerips use VGM/VGZ or FM/PSG synth logs.
    public static let vgmNativeSlugs: Set<String> = [
        "sega-mega-drive-genesis",
        "sega-master-system-vgm",
        "sega-game-gear-sgc",
        "arcade",
        "msx2",
        "pc-8801",
        "pc-9801",
        "x68000",
        "fm-towns",
        "sharp-x1",
        "s98"
    ]
}

/// Summary row for a game entry inside a Zophar system directory or search results page.
public struct ZopharGameSummary: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(systemSlug)/\(slug)" }

    public let slug: String
    public let systemSlug: String
    public let systemDisplayName: String?
    public let title: String
    public let alternativeNames: String?
    public let thumbnailURL: URL?
    public let pageURL: URL

    public init(
        slug: String,
        systemSlug: String,
        systemDisplayName: String? = nil,
        title: String,
        alternativeNames: String? = nil,
        thumbnailURL: URL? = nil,
        pageURL: URL
    ) {
        self.slug = slug
        self.systemSlug = systemSlug
        self.systemDisplayName = systemDisplayName
        self.title = title
        self.alternativeNames = alternativeNames
        self.thumbnailURL = thumbnailURL
        self.pageURL = pageURL
    }

    /// Infers the larger cover URL from `thumbs_small` when listing games before opening detail.
    public var inferredLargeCoverURL: URL? {
        guard let thumbnailURL else { return nil }
        let upgraded = thumbnailURL.absoluteString.replacingOccurrences(of: "/thumbs_small/", with: "/thumbs_large/")
        return URL(string: upgraded) ?? thumbnailURL
    }
}

/// Paginated directory listing returned by a system page or search query.
public struct ZopharDirectoryPage: Sendable, Equatable {
    public let games: [ZopharGameSummary]
    public let currentPage: Int
    public let totalPages: Int

    public init(games: [ZopharGameSummary], currentPage: Int, totalPages: Int) {
        self.games = games
        self.currentPage = max(1, currentPage)
        self.totalPages = max(1, totalPages)
    }

    public var hasNextPage: Bool {
        currentPage < totalPages
    }
}

/// Single playable track entry scraped from a Zophar game page (`table#tracklist`).
public struct ZopharTrackEntry: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(trackNumber)-\(streamURL.absoluteString)" }

    public let trackNumber: Int
    public let title: String
    public let durationSeconds: Double
    public let streamURL: URL

    public init(
        trackNumber: Int,
        title: String,
        durationSeconds: Double,
        streamURL: URL
    ) {
        self.trackNumber = trackNumber
        self.title = title
        self.durationSeconds = durationSeconds
        self.streamURL = streamURL
    }
}

/// Full parsed game detail page from Zophar's Domain Music.
public struct ZopharGamePage: Codable, Sendable, Equatable, Hashable {
    public let slug: String
    public let systemSlug: String
    public let title: String
    public let consoleName: String
    public let releaseDate: String?
    public let developer: String?
    public let publisher: String?
    public let rippedBy: String?
    public let largeCoverURL: URL?
    public let pageURL: URL
    public let tracks: [ZopharTrackEntry]
    public let originalArchiveURL: URL?
    public let originalArchiveLabel: String?

    public init(
        slug: String,
        systemSlug: String,
        title: String,
        consoleName: String,
        releaseDate: String? = nil,
        developer: String? = nil,
        publisher: String? = nil,
        rippedBy: String? = nil,
        largeCoverURL: URL? = nil,
        pageURL: URL,
        tracks: [ZopharTrackEntry],
        originalArchiveURL: URL? = nil,
        originalArchiveLabel: String? = nil
    ) {
        self.slug = slug
        self.systemSlug = systemSlug
        self.title = title
        self.consoleName = consoleName
        self.releaseDate = releaseDate
        self.developer = developer
        self.publisher = publisher
        self.rippedBy = rippedBy
        self.largeCoverURL = largeCoverURL
        self.pageURL = pageURL
        self.tracks = tracks
        self.originalArchiveURL = originalArchiveURL
        self.originalArchiveLabel = originalArchiveLabel
    }

    /// Converts a Zophar track entry into a standard AuraTube `Track` ready for direct HTTP Core Audio DSP playback,
    /// playlists, listening history, and real cover-art color extraction.
    public func makeDirectTrack(
        for entry: ZopharTrackEntry,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Track {
        let displayTitle = "\(entry.title) — \(title)"
        let authorParts = [developer, consoleName].compactMap { val -> String? in
            guard let v = val?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
            return v
        }
        let author = authorParts.isEmpty ? "Zophar's Domain" : authorParts.joined(separator: " · ")

        return Track(
            videoId: "zophar-\(systemSlug)-\(slug)-\(entry.trackNumber)",
            url: pageURL.absoluteString,
            title: displayTitle,
            author: author,
            durationSeconds: max(1, entry.durationSeconds),
            thumbnailUrl: largeCoverURL?.absoluteString ?? "",
            audioStreamUrl: entry.streamURL.absoluteString,
            sourceMode: .direct,
            addedAt: nowMs,
            isLocalVgm: false,
            vgmMetadata: VgmMetadata(
                gameTitle: title,
                systemName: consoleName,
                chips: [],
                releaseDate: releaseDate,
                vgmVersion: nil,
                loopSamples: nil,
                fileName: entry.streamURL.lastPathComponent,
                notes: rippedBy.map { "Ripped by \($0)" }
            )
        )
    }

    public func makeAllDirectTracks(
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> [Track] {
        tracks.map { makeDirectTrack(for: $0, nowMs: nowMs) }
    }
}
