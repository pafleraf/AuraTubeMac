import Foundation

public struct LibrarySnapshot: Sendable, Equatable {
    public var playlists: [Playlist]
    public var queue: [Track]
    public var currentIndex: Int
    public var savedPositions: [String: Int]
    public var subscriptions: [SubscribedChannel]
    public var history: [HistoryItem]

    public init(
        playlists: [Playlist],
        queue: [Track],
        currentIndex: Int = 0,
        savedPositions: [String: Int],
        subscriptions: [SubscribedChannel],
        history: [HistoryItem]
    ) {
        self.playlists = playlists
        self.queue = queue
        self.currentIndex = currentIndex
        self.savedPositions = savedPositions
        self.subscriptions = subscriptions
        self.history = history
    }
}

public struct AuraTubeLibraryBackup: Codable, Sendable, Equatable {
    public var app: String
    public var version: Int
    public var exportedAt: Int64
    public var playlists: [Playlist]
    public var savedQueue: [Track]
    public var savedPositions: [String: Int]
    public var subscriptions: [SubscribedChannel]
    public var history: [HistoryItem]

    public init(
        app: String = AuraTubeInfo.backupAppId,
        version: Int = AuraTubeInfo.backupSchemaVersion,
        exportedAt: Int64,
        playlists: [Playlist],
        savedQueue: [Track],
        savedPositions: [String: Int],
        subscriptions: [SubscribedChannel],
        history: [HistoryItem]
    ) {
        self.app = app
        self.version = version
        self.exportedAt = exportedAt
        self.playlists = playlists
        self.savedQueue = savedQueue
        self.savedPositions = savedPositions
        self.subscriptions = subscriptions
        self.history = history
    }
}

public enum BackupImportMode: String, Sendable, Equatable, CaseIterable {
    case merge
    case replace
}

public enum LibraryBackupError: LocalizedError, Sendable, Equatable {
    case invalidJSON
    case invalidFormat
    case emptyBackup

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "El archivo seleccionado no es un JSON válido."
        case .invalidFormat:
            return "El archivo JSON no tiene un formato de copia de seguridad de AudioWave / AuraTube."
        case .emptyBackup:
            return "El archivo JSON no contiene listas de reproducción ni pistas compatibles con AudioWave."
        }
    }
}

public struct LibraryBackupApplyResult: Sendable, Equatable {
    public let snapshot: LibrarySnapshot
    public let selectedPlaylistId: String?
    public let summaryMessage: String
}

public enum LibraryBackupService {
    public static func createBackupPayload(
        from snapshot: LibrarySnapshot,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> AuraTubeLibraryBackup {
        AuraTubeLibraryBackup(
            app: AuraTubeInfo.backupAppId,
            version: AuraTubeInfo.backupSchemaVersion,
            exportedAt: nowMs,
            playlists: snapshot.playlists,
            savedQueue: snapshot.queue,
            savedPositions: snapshot.savedPositions,
            subscriptions: snapshot.subscriptions,
            history: snapshot.history
        )
    }

    public static func encodeBackupJSON(_ backup: AuraTubeLibraryBackup) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(backup)
    }

    public static func parseBackupJSON(
        _ data: Data,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> AuraTubeLibraryBackup {
        let rawObj: Any
        do {
            rawObj = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw LibraryBackupError.invalidJSON
        }

        guard let dict = rawObj as? [String: Any] else {
            throw LibraryBackupError.invalidFormat
        }

        let decoder = JSONDecoder()

        let hasPlaylistsArray = dict["playlists"] is [Any]
        let playlists: [Playlist]
        if let playlistsRaw = dict["playlists"] as? [Any] {
            let plData = try JSONSerialization.data(withJSONObject: playlistsRaw)
            playlists = (try? decoder.decode([Playlist].self, from: plData)) ?? []
        } else {
            playlists = []
        }

        let savedQueue: [Track]
        if let queueRaw = (dict["savedQueue"] as? [Any]) ?? (dict["queue"] as? [Any]) {
            let qData = try JSONSerialization.data(withJSONObject: queueRaw)
            savedQueue = (try? decoder.decode([Track].self, from: qData)) ?? []
        } else {
            savedQueue = []
        }

        if !hasPlaylistsArray && savedQueue.isEmpty {
            throw LibraryBackupError.emptyBackup
        }

        var savedPositions: [String: Int] = [:]
        if let posDict = dict["savedPositions"] as? [String: Any] {
            for (k, v) in posDict {
                if let intVal = v as? Int {
                    savedPositions[k] = intVal
                } else if let numVal = v as? NSNumber {
                    savedPositions[k] = Int(floor(numVal.doubleValue))
                }
            }
        }

        let subscriptions: [SubscribedChannel]
        if let subsRaw = dict["subscriptions"] as? [Any] {
            let sData = try JSONSerialization.data(withJSONObject: subsRaw)
            subscriptions = (try? decoder.decode([SubscribedChannel].self, from: sData)) ?? []
        } else {
            subscriptions = []
        }

        let history: [HistoryItem]
        if let histRaw = dict["history"] as? [Any] {
            let hData = try JSONSerialization.data(withJSONObject: histRaw)
            history = (try? decoder.decode([HistoryItem].self, from: hData)) ?? []
        } else {
            history = []
        }

        let exportedAt: Int64
        if let num = dict["exportedAt"] as? NSNumber {
            exportedAt = num.int64Value
        } else if let num = dict["updatedAt"] as? NSNumber {
            exportedAt = num.int64Value
        } else {
            exportedAt = nowMs
        }

        let version = (dict["version"] as? NSNumber)?.intValue ?? AuraTubeInfo.backupSchemaVersion

        return AuraTubeLibraryBackup(
            app: AuraTubeInfo.backupAppId,
            version: version,
            exportedAt: exportedAt,
            playlists: playlists,
            savedQueue: savedQueue,
            savedPositions: savedPositions,
            subscriptions: subscriptions,
            history: history
        )
    }

    public static func parseBackupJSON(
        _ rawString: String,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> AuraTubeLibraryBackup {
        guard let data = rawString.data(using: .utf8) else {
            throw LibraryBackupError.invalidJSON
        }
        return try parseBackupJSON(data, nowMs: nowMs)
    }

    public static func applyBackup(
        to current: LibrarySnapshot,
        backup: AuraTubeLibraryBackup,
        mode: BackupImportMode
    ) -> LibraryBackupApplyResult {
        if mode == .replace {
            let nextSnapshot = LibrarySnapshot(
                playlists: backup.playlists.isEmpty ? current.playlists : backup.playlists,
                queue: backup.savedQueue.isEmpty ? current.queue : backup.savedQueue,
                currentIndex: backup.savedQueue.isEmpty ? current.currentIndex : 0,
                savedPositions: backup.savedPositions,
                subscriptions: backup.subscriptions.isEmpty ? current.subscriptions : backup.subscriptions,
                history: backup.history.isEmpty
                    ? current.history
                    : Array(backup.history.prefix(LibraryDomain.historyCap))
            )
            return LibraryBackupApplyResult(
                snapshot: nextSnapshot,
                selectedPlaylistId: backup.playlists.first?.id,
                summaryMessage: "Biblioteca restaurada desde archivo JSON (\(backup.playlists.count) listas y \(backup.savedQueue.count) pistas)"
            )
        }

        // Merge playlists without duplicating tracks
        var mergedPlaylists = current.playlists
        for remotePl in backup.playlists {
            if let existingIdx = mergedPlaylists.firstIndex(where: {
                $0.id == remotePl.id || $0.name.lowercased() == remotePl.name.lowercased()
            }) {
                let currentTracks = mergedPlaylists[existingIdx].tracks
                let seenIds = Set(currentTracks.map(\.videoId))
                let newTracks = remotePl.tracks.filter { !seenIds.contains($0.videoId) }
                mergedPlaylists[existingIdx].tracks = currentTracks + newTracks
            } else {
                mergedPlaylists.append(remotePl)
            }
        }

        // Merge Queue
        let existingQueueIds = Set(current.queue.map(\.videoId))
        let mergedQueue = current.queue + backup.savedQueue.filter { !existingQueueIds.contains($0.videoId) }

        // Merge saved positions (local progress takes precedence over imported progress)
        var mergedPositions = backup.savedPositions
        for (k, v) in current.savedPositions {
            mergedPositions[k] = v
        }

        // Merge Channel Subscriptions
        let existingSubIds = Set(current.subscriptions.map(\.channelId))
        let mergedSubscriptions =
            current.subscriptions + backup.subscriptions.filter { !existingSubIds.contains($0.channelId) }

        // Merge History without duplicating videoId, capped at 60
        let existingHistoryVideoIds = Set(current.history.map(\.track.videoId))
        let mergedHistory = Array(
            (current.history + backup.history.filter { !existingHistoryVideoIds.contains($0.track.videoId) })
                .prefix(LibraryDomain.historyCap)
        )

        let nextSnapshot = LibrarySnapshot(
            playlists: mergedPlaylists,
            queue: mergedQueue,
            currentIndex: current.currentIndex,
            savedPositions: mergedPositions,
            subscriptions: mergedSubscriptions,
            history: mergedHistory
        )

        return LibraryBackupApplyResult(
            snapshot: nextSnapshot,
            selectedPlaylistId: nil,
            summaryMessage: "Archivo JSON fusionado (\(backup.playlists.count) listas y \(backup.savedQueue.count) pistas procesadas)"
        )
    }
}
