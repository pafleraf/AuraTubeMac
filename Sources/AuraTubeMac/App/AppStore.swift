import Foundation
import Observation
import AuraTubeCore

/// Root observable application state container for AuraTube macOS.
/// Coordinates Library, Persistence, Backup, and upcoming Playback/Network services.
@MainActor
@Observable
final class AppStore {
    let appName: String = AuraTubeInfo.appName
    let coreVersion: String = AuraTubeInfo.coreVersion
    let persistence: LocalPersistenceStore

    var state: PersistedAppState
    var selectedPlaylistId: String?
    var statusMessage: String = "Fase 1 lista · Dominio, persistencia local y backup JSON v2 activos"

    private var saveTask: Task<Void, Never>?

    init(persistence: LocalPersistenceStore = LocalPersistenceStore()) {
        self.persistence = persistence
        let loaded = persistence.loadState()
        self.state = loaded
        self.selectedPlaylistId = loaded.playlists.first?.id
    }

    var currentTrack: Track? {
        guard !state.queue.isEmpty else { return nil }
        let idx = max(0, min(state.currentIndex, state.queue.count - 1))
        return state.queue[idx]
    }

    func scheduleSave(debounceNanoseconds: UInt64 = 300_000_000) {
        saveTask?.cancel()
        let snapshot = state
        let store = persistence
        saveTask = Task {
            try? await Task.sleep(nanoseconds: debounceNanoseconds)
            guard !Task.isCancelled else { return }
            try? store.saveState(snapshot)
        }
    }

    func saveImmediately() {
        saveTask?.cancel()
        try? persistence.saveState(state)
    }

    func importLibraryBackup(_ backup: AuraTubeLibraryBackup, mode: BackupImportMode) -> String {
        let result = LibraryBackupService.applyBackup(
            to: state.librarySnapshot,
            backup: backup,
            mode: mode
        )
        state.apply(snapshot: result.snapshot)
        if let playlistId = result.selectedPlaylistId {
            selectedPlaylistId = playlistId
        }
        saveImmediately()
        return result.summaryMessage
    }
}
