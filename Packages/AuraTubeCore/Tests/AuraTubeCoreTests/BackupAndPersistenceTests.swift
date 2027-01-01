import Foundation
import Testing
@testable import AuraTubeCore

private func makeBackupTrack(_ id: String) -> Track {
    Track(
        videoId: id,
        url: "https://www.youtube.com/watch?v=\(id)",
        title: "Track \(id)",
        author: "Channel \(id)",
        durationSeconds: 180,
        thumbnailUrl: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg",
        addedAt: 1000
    )
}

@Suite("Backup v2 Compatibility & LocalPersistenceStore Tests")
struct BackupAndPersistenceTests {
    @Test("Exports, parses, merges, and replaces JSON library backups preserving local position precedence")
    func backupRoundTripMergeAndReplace() throws {
        let localPlaylist = Playlist(
            id: "pl-1",
            name: "Focus",
            description: "",
            createdAt: 100,
            tracks: [makeBackupTrack("local-a")]
        )
        let current = LibrarySnapshot(
            playlists: [localPlaylist],
            queue: [makeBackupTrack("local-a")],
            currentIndex: 0,
            savedPositions: ["local-a": 120],
            subscriptions: [],
            history: []
        )

        let incomingSnapshot = LibrarySnapshot(
            playlists: [
                Playlist(
                    id: "pl-1",
                    name: "Focus",
                    description: "",
                    createdAt: 100,
                    tracks: [makeBackupTrack("local-a"), makeBackupTrack("remote-b")]
                )
            ],
            queue: [makeBackupTrack("remote-b")],
            savedPositions: ["local-a": 30, "remote-b": 45],
            subscriptions: [],
            history: [
                HistoryItem(
                    id: "h-remote-1",
                    track: makeBackupTrack("remote-b"),
                    playedAt: 8500,
                    lastPosition: 45
                )
            ]
        )

        let payload = LibraryBackupService.createBackupPayload(from: incomingSnapshot, nowMs: 9000)
        let encoded = try LibraryBackupService.encodeBackupJSON(payload)
        let parsed = try LibraryBackupService.parseBackupJSON(encoded)

        #expect(parsed.app == "AuraTube")
        #expect(parsed.version == 2)
        #expect(parsed.exportedAt == 9000)

        let merged = LibraryBackupService.applyBackup(to: current, backup: parsed, mode: .merge)
        #expect(merged.snapshot.playlists[0].tracks.map(\.videoId) == ["local-a", "remote-b"])
        #expect(merged.snapshot.queue.map(\.videoId) == ["local-a", "remote-b"])
        #expect(merged.snapshot.savedPositions["local-a"] == 120)
        #expect(merged.snapshot.savedPositions["remote-b"] == 45)
        #expect(merged.snapshot.history.map(\.track.videoId) == ["remote-b"])

        let replaced = LibraryBackupService.applyBackup(to: current, backup: parsed, mode: .replace)
        #expect(replaced.snapshot.queue.map(\.videoId) == ["remote-b"])
        #expect(replaced.snapshot.savedPositions["local-a"] == 30)
        #expect(replaced.selectedPlaylistId == "pl-1")
    }

    @Test("Parses raw AuraTube Web JSON v2 backup with flat ChannelEpisode and legacy queue key")
    func webWireCompatibility() throws {
        let webJson = """
        {
          "app": "AuraTube",
          "version": 2,
          "updatedAt": 1733690000000,
          "playlists": [
            {
              "id": "pl-web-1",
              "name": "Web Mix",
              "description": "Exported from browser",
              "createdAt": 1733680000000,
              "tracks": [
                {
                  "videoId": "AodSJJ-ZvuI",
                  "url": "https://www.youtube.com/watch?v=AodSJJ-ZvuI",
                  "title": "Chillhop Sanctuary",
                  "author": "Chillhop Music",
                  "durationSeconds": 3600,
                  "thumbnailUrl": "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg",
                  "addedAt": 1733680000000
                }
              ]
            }
          ],
          "queue": [
            {
              "videoId": "AodSJJ-ZvuI",
              "url": "https://www.youtube.com/watch?v=AodSJJ-ZvuI",
              "title": "Chillhop Sanctuary",
              "author": "Chillhop Music",
              "durationSeconds": 3600,
              "thumbnailUrl": "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg",
              "addedAt": 1733680000000
            }
          ],
          "savedPositions": { "AodSJJ-ZvuI": 88.9 },
          "subscriptions": [
            {
              "channelId": "UCOxqgCwgOqC2lMqC5PYz_Dg",
              "name": "Chillhop Music",
              "handle": "@ChillhopMusic",
              "avatarUrl": "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg",
              "subscribedAt": 1733600000000,
              "lastCheckedAt": 1733685000000,
              "episodes": [
                {
                  "videoId": "AodSJJ-ZvuI",
                  "url": "https://www.youtube.com/watch?v=AodSJJ-ZvuI",
                  "title": "Chillhop Sanctuary",
                  "author": "Chillhop Music",
                  "channelId": "UCOxqgCwgOqC2lMqC5PYz_Dg",
                  "channelName": "Chillhop Music",
                  "durationSeconds": 3600,
                  "thumbnailUrl": "https://i.ytimg.com/vi/AodSJJ-ZvuI/hqdefault.jpg",
                  "addedAt": 1733680000000,
                  "publishedAt": 1733680000000
                }
              ]
            }
          ],
          "history": []
        }
        """

        let parsed = try LibraryBackupService.parseBackupJSON(webJson)
        #expect(parsed.exportedAt == 1_733_690_000_000)
        #expect(parsed.playlists.count == 1)
        #expect(parsed.savedQueue.count == 1)
        #expect(parsed.savedPositions["AodSJJ-ZvuI"] == 88)
        #expect(parsed.subscriptions.first?.episodes.first?.channelName == "Chillhop Music")

        #expect(throws: LibraryBackupError.invalidJSON) {
            try LibraryBackupService.parseBackupJSON("not-json")
        }
        #expect(throws: LibraryBackupError.invalidFormat) {
            try LibraryBackupService.parseBackupJSON("[1, 2, 3]")
        }
        #expect(throws: LibraryBackupError.emptyBackup) {
            try LibraryBackupService.parseBackupJSON(#"{"app":"AuraTube"}"#)
        }
    }

    @Test("LocalPersistenceStore saves and loads state atomically and enforces invariants")
    func localPersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("auratube-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LocalPersistenceStore(baseDirectoryURL: tempDir)
        var state = PersistedAppState.initialDefault()
        state.playbackRate = 1.5
        state.themeMode = .dark
        state.compressorSettings = DynamicCompressorSettings.withPreset(.broadcast, enabled: true)
        state.savedPositions["AodSJJ-ZvuI"] = 321

        try store.saveState(state)
        let loaded = store.loadState()

        #expect(loaded.playbackRate == 1.5)
        #expect(loaded.themeMode == .dark)
        #expect(loaded.compressorSettings.enabled == true)
        #expect(loaded.compressorSettings.preset == .broadcast)
        #expect(loaded.savedPositions["AodSJJ-ZvuI"] == 321)

        // Export and re-import backup file via store
        let backupFile = tempDir.appendingPathComponent("audiowave-backup-test.json")
        try store.exportBackup(from: loaded, to: backupFile)
        let imported = try store.importBackup(from: backupFile)
        #expect(imported.app == "AuraTube")
        #expect(imported.savedQueue.count == loaded.queue.count)
    }

    @Test("Migrates legacy AuraTube Application Support folder to AudioWave preserving state and VGM cache")
    func legacyAuraTubeToAudioWaveMigration() throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("audiowave-migration-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let legacyDir = sandbox.appendingPathComponent("AuraTube", isDirectory: true)
        let newDir = sandbox.appendingPathComponent("AudioWave", isDirectory: true)
        let legacyStore = LocalPersistenceStore(baseDirectoryURL: legacyDir)
        try legacyStore.ensureDirectoriesExist()

        let legacyVgmFile = legacyStore.vgmCacheDirectoryURL.appendingPathComponent("green_hill.vgz")
        try Data([0x1F, 0x8B, 0x08]).write(to: legacyVgmFile)

        var legacyState = PersistedAppState.initialDefault()
        legacyState.playbackRate = 1.25
        let vgmTrack = Track(
            videoId: "local-vgm-1",
            url: legacyVgmFile.absoluteString,
            title: "Green Hill Zone",
            author: "Masato Nakamura",
            durationSeconds: 150,
            thumbnailUrl: "",
            audioStreamUrl: legacyVgmFile.absoluteString,
            addedAt: 2000,
            isLocalVgm: true
        )
        legacyState.queue = [vgmTrack]
        try legacyStore.saveState(legacyState)

        LocalPersistenceStore.migrateLegacyDirectoryIfNeeded(from: legacyDir, to: newDir)

        let migratedStore = LocalPersistenceStore(baseDirectoryURL: newDir)
        let migratedState = migratedStore.loadState()
        #expect(migratedState.playbackRate == 1.25)
        #expect(migratedState.queue.count == 1)

        let expectedNewVgmFile = migratedStore.vgmCacheDirectoryURL.appendingPathComponent("green_hill.vgz")
        #expect(FileManager.default.fileExists(atPath: expectedNewVgmFile.path))
        #expect(migratedState.queue.first?.audioStreamUrl == expectedNewVgmFile.absoluteString)
        // Legacy folder remains intact as a safety backup
        #expect(FileManager.default.fileExists(atPath: legacyStore.stateFileURL.path))
    }
}
