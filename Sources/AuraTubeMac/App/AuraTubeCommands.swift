import SwiftUI
import AuraTubeCore

/// Native macOS menu bar commands and keyboard shortcuts for AuraTube.
struct AuraTubeCommands: Commands {
    let store: AppStore

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Añadir enlace de YouTube…") {
                store.isAddContentPopoverPresented = true
            }
            .keyboardShortcut("n", modifiers: [.command])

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

        CommandMenu("Biblioteca") {
            Button("Mostrar cola de reproducción") {
                store.isQueueSheetPresented.toggle()
            }
            .keyboardShortcut("l", modifiers: [.command])

            Divider()

            Button("Ver Biblioteca (Listas e Historial)") {
                store.rightActiveTab = .library
            }
            .keyboardShortcut("1", modifiers: [.command])

            Button("Ver Canales") {
                store.rightActiveTab = .channels
            }
            .keyboardShortcut("2", modifiers: [.command])

            Divider()

            Button("Actualizar feeds de canales") {
                Task { await store.refreshAllChannelFeeds() }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        }
    }
}
