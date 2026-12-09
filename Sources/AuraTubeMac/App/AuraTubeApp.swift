import SwiftUI
import AuraTubeCore

@main
struct AuraTubeApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup(AuraTubeInfo.appName, id: "main") {
            ContentView(store: store)
                .frame(minWidth: 860, minHeight: 580)
                .onOpenURL { url in
                    store.handleIncomingURLs([url])
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.saveImmediately()
                }
        }
        .defaultSize(width: 1140, height: 740)
        .commands {
            AuraTubeCommands(store: store)
        }

        Settings {
            SettingsView(store: store)
        }

        MenuBarExtra {
            MenuBarPlayerView(store: store)
        } label: {
            Image(systemName: store.playback.isPlaying ? "waveform.circle.fill" : "opticaldisc")
        }
        .menuBarExtraStyle(.window)
    }
}
