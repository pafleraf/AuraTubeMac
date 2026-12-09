import Foundation
import Testing
@testable import AuraTubeCore

private struct IntegrationMockLoader: HTTPDataLoader {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        if url.path == "/oembed" {
            let json = """
            {
              "title": "Midnight Coding Lofi",
              "author_name": "Aura FM",
              "thumbnail_url": "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"
            }
            """.data(using: .utf8)!
            return (json, response)
        }
        return (Data(), response)
    }
}

@Suite("End-to-End Integration Workflow Tests")
struct IntegrationWorkflowTests {
    @Test("Full session: resolve YouTube, import .vgz, save state, export JSON v2, and restore cleanly")
    func fullSessionRoundTrip() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("auratube-e2e-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let storeA = LocalPersistenceStore(baseDirectoryURL: tempRoot.appendingPathComponent("profileA"))
        try storeA.ensureDirectoriesExist()
        var stateA = storeA.loadState()

        // 1. Resolve a YouTube URL via oEmbed and prepend to queue
        let metadata = YouTubeMetadataService(loader: IntegrationMockLoader())
        let ytTrack = try await metadata.resolveTrack(from: "https://youtu.be/dQw4w9WgXcQ", nowMs: 2_000_000)
        stateA.queue = LibraryDomain.prependTracksToQueue(stateA.queue, incoming: [ytTrack])
        stateA.currentIndex = 0
        stateA.savedPositions[ytTrack.videoId] = 142
        stateA.history = LibraryDomain.recordTrackInHistory(stateA.history, track: ytTrack, positionSec: 142, nowMs: 2_000_500)

        // 2. Import a real GZIP-compressed .vgz file and verify dual-adapter routing
        var rawVgm = [UInt8](repeating: 0, count: 0x45)
        rawVgm[0] = 0x56; rawVgm[1] = 0x67; rawVgm[2] = 0x6d; rawVgm[3] = 0x20 // "Vgm "
        rawVgm[0x08] = 0x50; rawVgm[0x09] = 0x01 // v1.50
        rawVgm[0x18] = 0x44; rawVgm[0x19] = 0xac // 44100 samples
        rawVgm[0x34] = 0x0c // data offset 0x40
        rawVgm[0x40] = 0x62; rawVgm[0x41] = 0x66 // wait + EOF
        let vgzBytes = try VGMParser.gzip(Data(rawVgm))
        let vgzSource = tempRoot.appendingPathComponent("stage1.vgz")
        try vgzBytes.write(to: vgzSource)

        let parsedVgm = try VGMParser.importAndCacheFile(from: vgzSource, cacheDirectoryURL: storeA.vgmCacheDirectoryURL)
        let appended = LibraryDomain.appendTracksToQueue(stateA.queue, incoming: [parsedVgm.track], replaceExisting: true)
        stateA.queue = appended.queue

        // Verify both adapters resolve accurately
        #expect(PlaybackDomain.resolveTrackAudioSource(ytTrack) == .resolved(source: "dQw4w9WgXcQ", adapter: .youtubeWebBridge))
        if case .resolved(let src, let adapter) = PlaybackDomain.resolveTrackAudioSource(parsedVgm.track) {
            #expect(adapter == .localVgm)
            #expect(src.hasPrefix("file://"))
        } else {
            Issue.record("Expected local VGM track to resolve to .localVgm adapter")
        }

        // 3. Create playlist, persist state, export JSON v2 backup, and restore on a fresh profile
        let plRes = LibraryDomain.createPlaylistEntry(in: stateA.playlists, name: "E2E Mix", description: "Integration", tracks: [ytTrack, parsedVgm.track], nowMs: 2_001_000)
        stateA.playlists = plRes.playlists
        try storeA.saveState(stateA)

        let backupURL = tempRoot.appendingPathComponent("auratube-backup-e2e.json")
        try storeA.exportBackup(from: stateA, to: backupURL)

        let storeB = LocalPersistenceStore(baseDirectoryURL: tempRoot.appendingPathComponent("profileB"))
        var stateB = storeB.loadState()
        let imported = try storeB.importBackup(from: backupURL)
        let applied = LibraryBackupService.applyBackup(to: stateB.librarySnapshot, backup: imported, mode: .replace)
        stateB.apply(snapshot: applied.snapshot)
        try storeB.saveState(stateB)

        let reloadedB = storeB.loadState()
        #expect(reloadedB.queue.first?.videoId == "dQw4w9WgXcQ")
        #expect(reloadedB.savedPositions["dQw4w9WgXcQ"] == 142)
        #expect(reloadedB.playlists.contains { $0.name == "E2E Mix" && $0.tracks.count == 2 })
        #expect(reloadedB.history.first?.track.title == "Midnight Coding Lofi")
    }
}
