import SwiftUI
import AuraTubeCore

@main
struct AuraTubeApp: App {
    @NSApplicationDelegateAdaptor(AuraTubeAppDelegate.self) private var appDelegate
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup(AuraTubeInfo.appName, id: "main") {
            MainWindowContainer(store: store, appDelegate: appDelegate)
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

private struct MainWindowContainer: View {
    let store: AppStore
    let appDelegate: AuraTubeAppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ContentView(store: store)
            .onAppear {
                appDelegate.onReopenMainWindow = {
                    openWindow(id: "main")
                }
            }
    }
}
