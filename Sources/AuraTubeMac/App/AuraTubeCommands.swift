import SwiftUI
import AuraTubeCore

/// Native macOS menu bar commands and keyboard shortcuts for AuraTube (Apple HIG).
struct AuraTubeCommands: Commands {
    let store: AppStore

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Añadir enlace de YouTube…") {
                store.isAddContentPopoverPresented = true
            }
            .keyboardShortcut("n", modifiers: [.command])

            Button("Nueva lista de reproducción…") {
                store.isNewPlaylistSheetPresented = true
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("Pegar enlace de YouTube y reproducir") {
                Task { _ = await store.pasteAndPlayFromClipboard() }
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])

            Button("Abrir archivo .vgm / .vgz…") {
                store.openVGMFilePanel(playImmediately: true)
            }
            .keyboardShortcut("o", modifiers: [.command])

            Divider()

            Button("Exportar copia de seguridad JSON…") {
                store.exportLibraryBackupWithPanel()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
        }

        CommandMenu("Reproducción") {
            Button(store.playback.isPlaying ? "Pausar" : "Reproducir") {
                store.playback.togglePlayPause()
            }
            .keyboardShortcut("p", modifiers: [.command])

            Button("Pista anterior") {
                store.playback.previousTrack()
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command])

            Button("Siguiente pista") {
                store.playback.nextTrack()
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command])

            Divider()

            Button("Retroceder 10 segundos") {
                store.playback.seek(by: -10)
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])

            Button("Adelantar 10 segundos") {
                store.playback.seek(by: 10)
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])

            Divider()

            Button("Cambiar modo de repetición") {
                store.playback.cycleRepeatMode()
            }
            .keyboardShortcut("r", modifiers: [.command])

            Button(store.playback.isMuted ? "Activar sonido" : "Silenciar") {
                store.playback.toggleMute()
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
        }

        CommandMenu("Visualización") {
            Button(store.isQueueInspectorPresented ? "Ocultar cola de reproducción" : "Mostrar cola de reproducción") {
                store.isQueueInspectorPresented.toggle()
            }
            .keyboardShortcut("l", modifiers: [.command])

            Button(store.isImmersiveFocusMode ? "Salir de modo enfoque" : "Modo enfoque inmersivo") {
                store.selectedDestination = .nowPlaying
                store.isImmersiveFocusMode.toggle()
            }
            .keyboardShortcut("f", modifiers: [.command, .option])

            Divider()

            Button("En reproducción") {
                store.selectedDestination = .nowPlaying
            }
            .keyboardShortcut("1", modifiers: [.command])

            Button("Canales") {
                store.selectedDestination = .channels
            }
            .keyboardShortcut("2", modifiers: [.command])

            Button("Historial") {
                store.selectedDestination = .history
            }
            .keyboardShortcut("3", modifiers: [.command])

            Button("Zophar Music (VGM/VGZ)") {
                store.selectedDestination = .zophar
            }
            .keyboardShortcut("4", modifiers: [.command])

            Divider()

            Button("Actualizar feeds de canales") {
                Task { await store.refreshAllChannelFeeds() }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        }
    }
}
